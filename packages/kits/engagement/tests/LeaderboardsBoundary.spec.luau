--!nocheck
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Loader = require("packages/framework/server/Loader.luau")
local LB = require(RS.Modules.Leaderboards.module)
local Period = require("packages/kits/engagement/Leaderboards/server/Period.luau")
local function boot(period, limit, shards)
	return StudWork.test.harness({
		modules = { LB },
		servers = { Leaderboards = Loader.defaultLoadServer(LB, nil, { bindNet = false }) },
		startTime = 1700049600,
		storeBudgets = { memoryUnits = { base = 1000000, perPlayer = 0 } },
		services = { UserService = StudWork.test.fakes.userService() },
		config = {
			Leaderboards = {
				refreshSeconds = 1,
				tieScanLimit = limit or 1000,
				boards = {
					race = {
						period = period,
						shards = shards or 1,
						tieBreak = "earliest",
						topN = 1,
						order = "asc",
					},
				},
			},
		},
	})
end
local function seed(h, period, userId, value, at, shards)
	local pair = {
		v = value,
		at = at,
		revision = { observedAt = at or 0, serverNonce = "fixture", sequence = userId },
	}
	if period == "allTime" then
		h:orderedStore("Leaderboards", "race").seed({ [tostring(userId)] = value })
		h.runtime.shared.forModule("Leaderboards").update("t/" .. userId, function()
			return { boards = { race = pair } }
		end)
	else
		local info = Period.of(period, h.clock, 0, "monday")
		pair.n = tostring(userId)
		-- Trusted preexisting rows from other servers; reads use the real budgeted facade.
		h:sortedMap("Leaderboards", `race/{info.id}/{userId % (shards or 1)}`)
			.set(tostring(userId), pair, 86400, value)
	end
end
describe("earliest boundary completeness on real providers", function()
	it("an ordered page-two failure retains the complete cache", function()
		local h = boot("allTime")
		seed(h, "allTime", 1, 10, 5)
		h.clock += 61
		expect(h:use(LB).refresh("race")).toBe(true)
		local before = h:use(LB).top("race").rows
		for id = 2, 150 do
			seed(h, "allTime", id, 10, 1)
		end
		local raw = h:orderedStore("Leaderboards", "race")
		local pages = raw.pages
		raw.pages = function(...)
			local result = pages(...)
			result.AdvanceToNextPageAsync = function()
				error("page advance unavailable")
			end
			return result
		end
		h.clock += 61
		expect(h:use(LB).refresh("race")).toBe(false)
		expect(h:use(LB).top("race").rows).toEqual(before)
	end)
	it("a repeated periodic cursor refuses a partial tie cache", function()
		local h = boot("daily")
		seed(h, "daily", 1, 10, 5)
		h.clock += 61
		expect(h:use(LB).refresh("race")).toBe(true)
		local before = h:use(LB).top("race").rows
		for id = 2, 250 do
			seed(h, "daily", id, 10, 1)
		end
		local info = Period.of("daily", h.clock, 0, "monday")
		local raw = h:sortedMap("Leaderboards", "race/" .. info.id .. "/0")
		local range = raw.range
		raw.range = function(direction, count, _lower, _upper)
			return range(direction, count, nil, nil)
		end
		h.clock += 61
		expect(h:use(LB).refresh("race")).toBe(false)
		expect(h:use(LB).top("race").rows).toEqual(before)
	end)
	for _, period in { "allTime", "daily", "weekly" } do
		it(
			period .. " drains >100 ties and orders a page-two earlier achiever before numeric userid",
			function()
				local h = boot(period)
				for id = 1, 150 do
					seed(h, period, id, 10, if id == 150 then 1 else 100)
				end
				h.clock += 61
				expect(h:use(LB).refresh("race")).toBe(true)
				expect(h:use(LB).top("race").rows[1].userId).toBe(150)
			end
		)
		it(period .. " cap and failed page retain an earlier complete cache", function()
			local h = boot(period, 100)
			seed(h, period, 1, 10, 5)
			h.clock += 61
			expect(h:use(LB).refresh("race")).toBe(true)
			local before = h:use(LB).top("race").rows
			for id = 2, 151 do
				seed(h, period, id, 10, 1)
			end
			h.clock += 61
			expect(h:use(LB).refresh("race")).toBe(false)
			expect(h:use(LB).top("race").rows).toEqual(before)
		end)
	end
	it("shard-local boundary ties are complete before global trim", function()
		local h = boot("daily", 1000, 2)
		for id = 1, 300 do
			seed(h, "daily", id, 10, if id == 300 then 1 else 100, 2)
		end
		h.clock += 61
		expect(h:use(LB).refresh("race")).toBe(true)
		expect(h:use(LB).top("race").rows[1].userId).toBe(300)
	end)
	it("rejects bad tie modes and more than 100 all-time earliest boards", function()
		local function invalid(boards)
			return StudWork.test.boot({ modules = { LB }, config = { Leaderboards = { boards = boards } } })
		end
		expect(invalid({ race = { tieBreak = "unknown" } })).toBeNil()
		local boards = {}
		for i = 1, 101 do
			boards["b" .. i] = { tieBreak = "earliest" }
		end
		expect(invalid(boards)).toBeNil()
	end)
end)
