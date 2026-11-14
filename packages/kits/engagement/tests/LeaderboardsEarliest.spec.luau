--!nocheck
local Pair = require("packages/kits/engagement/Leaderboards/server/Achievement.luau")
local function row(v, at, seq)
	return { v = v, at = at, revision = { observedAt = 100, serverNonce = "s", sequence = seq } }
end
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local StudWork = require(RS.Framework)
local LB = require(RS.Modules.Leaderboards.module)
local function boot(boards, extra)
	local opts = {
		modules = { LB },
		servers = { Leaderboards = Loader.defaultLoadServer(LB, nil, { bindNet = false }) },
		startTime = 1700049600,
		config = { Leaderboards = { boards = boards, refreshSeconds = 1, writeSeconds = 1 } },
		storeBudgets = { memoryUnits = { base = 1000000, perPlayer = 0 } },
		services = { UserService = StudWork.test.fakes.userService() },
	}
	for k, v in extra or {} do
		opts[k] = v
	end
	return Harness.new(opts)
end
describe("earliest real store integration", function()
	it(
		"stores immutable event time, no-op unchanged; earliest beats smaller userid in all periods",
		function()
			for _, period in { "allTime", "daily", "weekly" } do
				local h = boot({ score = { period = period, tieBreak = "earliest", topN = 1 } })
				local a, b = h:addPlayer({ userId = 9 }), h:addPlayer({ userId = 1 })
				local api = h:use(LB)
				api.submit(a, "score", 10)
				local first = h.runtime.data.view(a, "leaderboards")
				local meta = if period == "allTime" then first.achievements.score else first.periods.score
				expect(meta.at).toBe(h.clock)
				h:tick(2)
				api.submit(a, "score", 10)
				local after = h.runtime.data.view(a, "leaderboards")
				expect(if period == "allTime" then after.achievements.score else after.periods.score).toEqual(
					meta
				)
				api.submit(b, "score", 10)
				h:tick(3)
				expect(api.refresh("score")).toBe(true)
				expect(api.top("score").rows[1].userId).toBe(9)
			end
		end
	)
end)

describe("earliest achievement merge matrix", function()
	it("equal timed max/sum retain earliest time and greatest revision in both orders", function()
		for _, mode in { "max", "sum" } do
			for _, order in { "asc", "desc" } do
				local a, b = row(10, 1, 1), row(10, 2, 2)
				for _, pair in { { a, b }, { b, a } } do
					local got = Pair.merge(mode, order, pair[1], pair[2])
					expect(got.at).toBe(1)
					expect(got.revision.sequence).toBe(2)
				end
				for _, pair in { { row(10, nil, 1), a }, { a, row(10, nil, 1) } } do
					expect(Pair.merge(mode, order, pair[1], pair[2]).at).toBeNil()
				end
			end
		end
	end)
	it("set takes the whole greater revision pair, rejects conflicting same revision", function()
		local a, b = row(10, 1, 1), row(5, 2, 2)
		expect(Pair.merge("set", "asc", b, a)).toEqual(b)
		expect(Pair.merge("set", "desc", a, b)).toEqual(b)
		expect(function()
			Pair.merge("set", "asc", a, row(20, 3, 1))
		end).toThrow()
	end)
end)

describe("earliest stored pair integration matrix", function()
	local Period = require("packages/kits/engagement/Leaderboards/server/Period.luau")
	for _, period in { "allTime", "daily" } do
		for _, mode in { "max", "sum" } do
			for _, order in { "asc", "desc" } do
				for _, untimed in { "neither", "stored", "incoming" } do
					it(
						period
							.. mode
							.. order
							.. tostring(untimed)
							.. " equal arrival preserves time and revision fence",
						function()
							local h = boot({
								score = { period = period, mode = mode, order = order, tieBreak = "earliest" },
							})
							local old = {
								v = 10,
								at = if untimed == "stored" then nil else h.clock + 2,
								revision = { observedAt = h.clock + 2, serverNonce = "z", sequence = 99 },
							}
							local mapName
							if period == "allTime" then
								h:orderedStore("Leaderboards", "score").seed({ ["9"] = 10 })
								h.runtime.shared.forModule("Leaderboards").update("t/9", function()
									return { boards = { score = old } }
								end)
							else
								local info = Period.of(period, h.clock, 0, "monday")
								mapName = "score/" .. info.id .. "/0"
								old.n = "9"
								h:sortedMap("Leaderboards", mapName).set("9", old, 86400, 10)
							end
							local data
							if untimed == "incoming" then
								local info = Period.of(period, h.clock, 0, "monday")
								data = {
									_framework = { schemaVersion = 2, _owners = {} },
									_versions = { leaderboards = 1 },
									leaderboards = {
										values = { score = 10 },
										dirty = { score = true },
										periods = if info
											then { score = { id = info.id, value = 10 } }
											else {},
									},
								}
							end
							local p = h:addPlayer({ userId = 9, data = data })
							local eventAt = h.clock
							if untimed ~= "incoming" then
								h:use(LB).submit(p, "score", 10)
							end
							h:tick(3)
							local pair
							if period == "allTime" then
								pair =
									select(2, h.runtime.shared.forModule("Leaderboards").get("t/9")).boards.score
							else
								pair = h:sortedMap("Leaderboards", mapName).entries()[1].value
							end
							expect(pair.at).toBe(if untimed ~= "neither" then nil else eventAt)
							expect(pair.revision).toEqual(old.revision)
						end
					)
				end
			end
		end
	end
	it(
		"public/tx sums interleave without folding time, set no-ops and changed-return carry new pair",
		function()
			local h = boot({
				total = { mode = "sum", tieBreak = "earliest" },
				last = { mode = "set", tieBreak = "earliest" },
			})
			local p = h:addPlayer({ userId = 2 })
			local api = h:use(LB)
			api.submit(p, "total", 10)
			h.clock += 1
			h.runtime.data.runTx(p, function(tx)
				h.runtime.txApis[LB].submit(tx, "total", 5)
			end)
			expect(select(2, api.rank(p, "total"))).toBe(15)
			api.submit(p, "last", 10)
			local first = h.runtime.data.view(p, "leaderboards").achievements.last
			h.clock += 1
			api.submit(p, "last", 10)
			expect(h.runtime.data.view(p, "leaderboards").achievements.last).toEqual(first)
			api.submit(p, "last", 5)
			h.clock += 1
			api.submit(p, "last", 10)
			local returned = h.runtime.data.view(p, "leaderboards").achievements.last
			expect(returned.at > first.at).toBe(true)
			expect(Pair.compare(returned.revision, first.revision) > 0).toBe(true)
		end
	)
end)
