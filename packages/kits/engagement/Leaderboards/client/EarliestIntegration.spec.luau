--!nocheck
-- Real kit submissions -> server cache -> framework replication -> public client readers -> UI plan.
-- No seeded rows or replacement leaderboard provider: achievement times come from submit's clock.
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Leaderboards = require(RS.Modules.Leaderboards.module)
local State = require(script.Parent.State)
local Format = require("packages/ui/LeaderboardFormat.luau")

local function achievement(h, player, period)
	local section = h.runtime.data.view(player, "leaderboards")
	return if period == "allTime" then section.achievements.run else section.periods.run
end

local function presentation(h, player, expectedRows, updatedAt)
	local raw = h:state(player)
	expect(raw.loaded).toBe(true)
	expect(State.ids(raw)).toEqual({ "run" })
	local entry = State.entry(raw, "run")
	local rows = State.rows(raw, "run")
	local mine = State.mine(raw, "run")
	expect(entry.updatedAt).toBe(updatedAt)
	expect(rows).toEqual(expectedRows)
	expect(State.all(raw)[1]).toEqual({ id = "run", entry = entry, mine = mine })
	local before = table.clone(rows)
	local plan = Format.plan({
		rows = rows,
		format = "centiseconds",
		selfUserId = player.UserId,
		selfValue = if mine then mine.value else nil,
		selfRank = if mine then mine.rank else nil,
	})
	-- Equal values must keep the server's achievement order, NOT ascending numeric userId.
	expect(#plan.rows).toBe(2)
	expect(plan.rows[1].userId).toBe(9)
	expect(plan.rows[1].rank).toBe(1)
	expect(plan.rows[2].userId).toBe(1)
	expect(plan.rows[2].rank).toBe(2)
	expect(plan.rows[1].value).toBe("1:00.00")
	expect(plan.rows[2].value).toBe("1:00.00")
	expect(State.rows(raw, "run")).toEqual(before)
	expect(h:use(Leaderboards).top("run").rows).toEqual(expectedRows)
	return plan, mine
end

describe("earliest server to client centisecond integration", function()
	for _, period in { "allTime", "daily", "weekly" } do
		it(period .. " preserves achievement order, cached late join/rejoin and pinned self", function()
			local h, err = StudWork.test.harness({
				modules = { Leaderboards },
				startTime = 1700049600,
				config = {
					Leaderboards = {
						refreshSeconds = 1,
						writeSeconds = 1,
						boards = {
							run = {
								period = period,
								order = "asc",
								mode = "max",
								tieBreak = "earliest",
								topN = 2,
							},
						},
					},
				},
			})
			assert(h, err)
			local first = h:addPlayer({ userId = 9, name = "Earlier" })
			local second = h:addPlayer({ userId = 1, name = "Later" })
			local pinned = h:addPlayer({ userId = 5, name = "Pinned" })
			local api = h:use(Leaderboards)
			expect(api.submit(first, "run", 6000)).toBe(true)
			local firstAt = achievement(h, first, period).at
			expect(firstAt).toBe(h.clock)
			h:tick(2)
			expect(api.submit(second, "run", 6000)).toBe(true)
			expect(achievement(h, second, period).at > firstAt).toBe(true)
			expect(api.submit(pinned, "run", 360000)).toBe(true)
			h:tick(4)
			expect(api.refresh("run")).toBe(true)
			h:tick(1)
			local cached = api.top("run")
			expect(#cached.rows).toBe(2)
			expect(cached.rows[1].userId).toBe(9)
			expect(cached.rows[2].userId).toBe(1)
			-- Public rows remain the documented projection, without private achievement/revision fields.
			expect(cached.rows[1]).toEqual({ rank = 1, userId = 9, name = "Earlier", value = 6000 })
			local plan, mine = presentation(h, pinned, cached.rows, cached.updatedAt)
			expect(mine).toEqual({ value = 360000 })
			expect(plan.pinned).toEqual({ userId = 5, value = "60:00.00", isSelf = true, outside = true })
			local shown = presentation(h, first, cached.rows, cached.updatedAt)
			expect(shown.rows[1].isSelf).toBe(true)
			expect(shown.rows[2].isSelf).toBe(false)
			expect(shown.pinned).toBe(nil)
			-- No ticking/refreshing between these joins: all consumers receive the existing cache.
			local late = h:addPlayer({ userId = 7, name = "Late" })
			local latePlan, lateMine = presentation(h, late, cached.rows, cached.updatedAt)
			expect(lateMine).toBe(nil)
			expect(latePlan.pinned).toBe(nil)
			h:removePlayer(pinned)
			local rejoined = h:addPlayer({ userId = 5, name = "Pinned" })
			local rejoinedPlan, rejoinedMine = presentation(h, rejoined, cached.rows, cached.updatedAt)
			expect(rejoinedMine).toEqual(mine)
			expect(rejoinedPlan).toEqual(plan)
			h:removePlayer(first)
			local returned = h:addPlayer({ userId = 9, name = "Earlier" })
			expect(achievement(h, returned, period).at).toBe(firstAt)
			expect(presentation(h, returned, cached.rows, cached.updatedAt)).toEqual(shown)
		end)
	end
end)
