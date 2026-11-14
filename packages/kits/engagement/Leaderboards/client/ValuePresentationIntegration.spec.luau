--!nocheck
-- Existing-provider presentation path. Earliest achievement ordering is a separate kit integration.
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Leaderboards = require(RS.Modules.Leaderboards.module)
local State = require(script.Parent.State)
local Format = require("packages/ui/LeaderboardFormat.luau")

describe("real server to client centisecond presentation", function()
	it("reads replicated rows and pinned self without reordering the cached server projection", function()
		local h, err = StudWork.test.harness({
			modules = { Leaderboards },
			startTime = 1641643200,
			config = {
				Leaderboards = {
					boards = { run = { period = "daily", order = "asc", mode = "max", topN = 2 } },
				},
			},
		})
		assert(h, err)
		local a = h:addPlayer({ userId = 3, name = "First" })
		local b = h:addPlayer({ userId = 2, name = "Second" })
		local c = h:addPlayer({ userId = 1, name = "Pinned" })
		local api = h:use(Leaderboards)
		expect(api.submit(a, "run", 5999)).toBe(true)
		expect(api.submit(b, "run", 6000)).toBe(true)
		expect(api.submit(c, "run", 360000)).toBe(true)
		h:tick(70)
		local raw = h:state(c)
		local rows = State.rows(raw, "run")
		local mine = State.mine(raw, "run")
		local plan = Format.plan({
			rows = rows,
			format = "centiseconds",
			selfUserId = 1,
			selfValue = mine.value,
			selfRank = mine.rank,
		})
		expect(rows[1].userId).toBe(3)
		expect(rows[2].userId).toBe(2)
		expect(plan.rows[1].value).toBe("0:59.99")
		expect(plan.rows[2].value).toBe("1:00.00")
		expect(plan.pinned.value).toBe("60:00.00")
		local d = h:addPlayer({ userId = 4 })
		expect(State.rows(h:state(d), "run")).toEqual(rows)
		h:removePlayer(c)
		local rejoined = h:addPlayer({ userId = 1, name = "Pinned" })
		expect(State.rows(h:state(rejoined), "run")).toEqual(rows)
		expect(State.mine(h:state(rejoined), "run").value).toBe(360000)
	end)
end)
