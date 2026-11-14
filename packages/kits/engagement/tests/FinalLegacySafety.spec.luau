--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local LB = require(RS.Modules.Leaderboards.module)
local function boot(mode, order, tieBreak)
	return Harness.new({
		modules = { LB },
		servers = { Leaderboards = Loader.defaultLoadServer(LB, nil, { bindNet = false }) },
		startTime = 1700049600,
		config = {
			Leaderboards = {
				boards = {
					score = { mode = mode, order = order, tieBreak = tieBreak or "earliest", minValue = 1 },
				},
				refreshSeconds = 1,
				writeSeconds = 1,
			},
		},
		storeBudgets = { memoryUnits = { base = 1000000, perPlayer = 0 } },
	})
end

describe("legacy first-submit safety", function()
	for _, mode in { "max", "sum" } do
		for _, order in { "asc", "desc" } do
			for _, incoming in { 20, 100, 200 } do
				it(
					mode .. "/" .. order .. " first submit " .. incoming .. " preserves the winning pair",
					function()
						local h = boot(mode, order)
						local raw = h:orderedStore("Leaderboards", "score")
						raw.seed({ ["9"] = 100 })
						local p = h:addPlayer({ userId = 9 })
						local at = h.clock
						expect(h:use(LB).submit(p, "score", incoming)).toBe(true)
						h:tick(3)
						local _, record = h.runtime.shared.forModule("Leaderboards").get("t/9")
						local wins = if mode == "sum" or order == "desc"
							then incoming > 100
							else incoming < 100
						expect(record.boards.score.v).toBe(if wins then incoming else 100)
						expect(raw.get("9")).toBe(record.boards.score.v)
						if wins then
							expect(record.boards.score.at).toBe(at)
						else
							expect(record.boards.score.at).toBeNil()
						end
					end
				)
			end
		end
	end
	it("a failed legacy read defers without destroying the numeric best or restamping the job", function()
		local h = boot("max", "desc")
		local raw = h:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 100 })
		local get, fail = raw.get, true
		raw.get = function(...)
			if fail then
				error("legacy read offline")
			end
			return get(...)
		end
		local p = h:addPlayer({ userId = 9 })
		local at = h.clock
		expect(h:use(LB).submit(p, "score", 200)).toBe(true)
		h:tick(3)
		expect(get("9")).toBe(100)
		local _, missing = h.runtime.shared.forModule("Leaderboards").get("t/9")
		expect(missing).toBeNil()
		fail = false
		h:tick(5)
		local _, record = h.runtime.shared.forModule("Leaderboards").get("t/9")
		expect(record.boards.score.v).toBe(200)
		expect(record.boards.score.at).toBe(at)
		expect(get("9")).toBe(200)
	end)
	for _, case in { { "max", "desc", 100, 20 }, { "max", "asc", 20, 100 }, { "sum", "desc", 100, 20 } } do
		it(
			"control: existing userId route preserves " .. case[1] .. "/" .. case[2] .. " legacy winner",
			function()
				local h = boot(case[1], case[2], "userId")
				local raw = h:orderedStore("Leaderboards", "score")
				raw.seed({ ["9"] = case[3] })
				local p = h:addPlayer({ userId = 9 })
				h:use(LB).submit(p, "score", case[4])
				h:tick(3)
				expect(raw.get("9")).toBe(case[3])
			end
		)
		it(
			"preserves an untimed legacy winner on first " .. case[1] .. "/" .. case[2] .. " submit",
			function()
				local h = boot(case[1], case[2])
				local raw = h:orderedStore("Leaderboards", "score")
				raw.seed({ ["9"] = case[3] })
				local p = h:addPlayer({ userId = 9 })
				expect(h:use(LB).submit(p, "score", case[4])).toBe(true)
				h:tick(3)
				local _, record = h.runtime.shared.forModule("Leaderboards").get("t/9")
				local pair = record.boards.score
				local actual = raw.get("9")
				print(
					"LEGACY",
					case[1],
					case[2],
					"before",
					case[3],
					"submitted",
					case[4],
					"canonical",
					pair.v,
					"index",
					actual,
					"at",
					pair.at
				)
				expect(pair.v).toBe(case[3])
				expect(actual).toBe(case[3])
				expect(pair.at).toBeNil()
			end
		)
	end
	it("equal legacy numeric row stays untimed on first timed submit", function()
		local h = boot("max", "desc")
		h:orderedStore("Leaderboards", "score").seed({ ["9"] = 100 })
		local p = h:addPlayer({ userId = 9 })
		h:use(LB).submit(p, "score", 100)
		h:tick(3)
		local _, record = h.runtime.shared.forModule("Leaderboards").get("t/9")
		print("LEGACY equal", "v", record.boards.score.v, "at", record.boards.score.at)
		expect(record.boards.score.at).toBeNil()
	end)
end)
