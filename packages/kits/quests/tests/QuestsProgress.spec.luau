--!nocheck
--[[
	Quests progress batching (docs/framework/kits/quests.md, "Batching progress"): no save write per
	increment, the staggered fold, leave and shutdown folds, a completion folded on the next tick,
	amounts, progress from inside a game tx and from inside a reward handler, and increments to an
	ended period's slot quests dropped until the player's rotation.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StudWork = require(ReplicatedStorage:WaitForChild("Framework"))
local K = require("packages/kits/quests/tests/QuestsKit.luau")
local F = K.F
local Quests = K.Quests

-- counts the framework transactions (ctx.tx and ctx.data.update both run through runTx)
local function countTx(h)
	local counter = { n = 0 }
	local data = h.runtime.data
	local original = data.runTx
	data.runTx = function(...)
		counter.n += 1
		return original(...)
	end
	return counter
end

local function cfg(extra)
	local c = F.questsConfig()
	c.foldSeconds = 10
	for k, v in extra or {} do
		c[k] = v
	end
	return c
end

describe("Quests progress batching", function()
	it("writes nothing per increment: one fold per player per foldSeconds", function()
		local h, p, q = K.boot({ quests = cfg() })
		local tx = countTx(h)
		for _ = 1, 100 do
			q.progress(p, "jump", 0.01 + 0) -- floored to at least 1 each, capped at the target
		end
		for _ = 1, 50 do
			q.progress(p, "tutorial", 0) -- a bad amount: refused
		end
		expect(tx.n).toBe(0)
		expect(q.state(p, "d4").values).toEqual({ 10 })
		expect(q.state(p, "d4").status).toBe("complete") -- live values
		h:tick(1) -- the completion folds on the next tick: one tx
		expect(tx.n).toBe(1)
		-- non-completing progress waits for the player's fold phase
		q.progress(p, "coin", 1)
		q.progress(p, "coin", 1)
		local n = tx.n
		h:tick(10) -- the player's fold phase comes once in foldSeconds
		expect(tx.n).toBe(n + 1)
		h:tick(10)
		expect(tx.n).toBe(n + 1) -- nothing pending: no tx
	end)

	it("staggers the folds of different players over foldSeconds", function()
		local c = cfg()
		c.quests = {
			a = F.quest("daily", { F.counter("coin", 1000) }),
			b = F.quest("weekly", { F.counter("coin", 1000) }),
		}
		c.daily = { count = 1, rerollsPerSlot = 0 }
		c.weekly = { count = 1, rerollsPerSlot = 0 }
		c.chains = {}
		local h = K.harness({ quests = c })
		local q = h:use(Quests)
		local ps = {}
		for i = 1, 10 do
			ps[i] = h:addPlayer({ userId = i })
		end
		local tx = countTx(h)
		local perTick = {}
		for t = 1, 10 do
			for _, p in ps do
				q.progress(p, "coin", 1)
			end
			local before = tx.n
			h:tick(1)
			perTick[t] = tx.n - before
		end
		local total, max = 0, 0
		for _, n in perTick do
			total += n
			max = math.max(max, n)
		end
		expect(total).toBe(10) -- each player folded once in 10 s
		expect(max <= 2).toBe(true) -- spread, not all on one tick
	end)

	it("folds pending progress on leave and on shutdown", function()
		local store = StudWork.test.memoryStore()
		local h, p, q = K.boot({ quests = cfg(), store = store })
		q.progress(p, "coin", 2)
		h:removePlayer(p)
		local s = K.section(h, p)
		for _, slot in s.day.slots do
			if slot.q == "d1" then
				expect(slot.n).toEqual({ 2 })
			end
		end
		expect(s.week.slots).toBeTruthy()
		local p2 = h:addPlayer({ userId = 1 })
		q.progress(p2, "coin", 1)
		h:shutdown()
		expect(h:saved(p2).quests.prog.rep.n).toEqual({ 3 }) -- 2 before the rejoin + 1 (rep shares "coin")
	end)

	it("refuses bad amounts and floors the rest", function()
		local _, p, q = K.boot({ quests = cfg({ maxAmount = 100 }) })
		expect(q.progress(p, "jump", 0)).toBe(false)
		expect(q.progress(p, "jump", -1)).toBe(false)
		expect(q.progress(p, "jump", 0 / 0)).toBe(false)
		expect(q.progress(p, "jump", math.huge)).toBe(false)
		expect(q.progress(p, "jump", 101)).toBe(false)
		expect(q.progress(p, "jump", "3")).toBe(false)
		expect(q.progress(p, "nobody", 1)).toBe(false) -- nothing matched
		expect(q.progress(p, "jump", 2.9)).toBe(true)
		expect(q.state(p, "d4").values).toEqual({ 2 })
		expect(q.progress(p, "jump", 0.2)).toBe(true)
		expect(q.state(p, "d4").values).toEqual({ 3 })
	end)

	it(
		"fires Completed once, after the fold commits, and Progressed coalesced per replicateSeconds",
		function()
			local h, p, q = K.boot({ quests = cfg() })
			local completed, progressed = {}, {}
			q.signals.Completed:Connect(function(_, id)
				table.insert(completed, id)
			end)
			q.signals.Progressed:Connect(function(_, id, values)
				table.insert(progressed, id .. "=" .. table.concat(values, ","))
			end)
			for _ = 1, 4 do
				q.progress(p, "jump", 1)
			end
			expect(#progressed).toBe(0)
			h:tick(1)
			expect(progressed).toEqual({ "d4=4" })
			for _ = 1, 6 do
				q.progress(p, "jump", 1)
			end
			expect(#completed).toBe(0) -- not before the commit
			h:tick(1)
			expect(completed).toEqual({ "d4" })
			h:tick(5)
			expect(completed).toEqual({ "d4" })
			expect(q.progress(p, "jump", 1)).toBe(false) -- complete: nothing moves
		end
	)

	it("is safe inside a game tx and inside a reward handler; the completion lands next tick", function()
		local Probe = StudWork.defineModule({
			name = "TxProbe",
			version = "1.0.0",
			framework = "^1.7.0",
			optional = { Quests },
			data = { key = "txprobe", version = 1, default = { n = 0 } },
		})
		local probePart = {}
		local probeCtx
		probePart.init = function(ctx)
			probeCtx = ctx
			ctx.depsExt[Quests].registerReward("chain", function(_tx, player)
				ctx.deps[Quests].progress(player, "tutorial") -- from inside the claim tx
			end)
		end
		probePart.api = {
			buy = function(player)
				return probeCtx.tx(player, function(tx)
					probeCtx.section(tx).n += 1
					probeCtx.deps[Quests].progress(player, "jump", 10) -- inside the game's own tx
				end)
			end,
		}
		local c = cfg()
		c.quests.d3 = F.quest(
			"daily",
			{ F.counter("shop", 1) },
			{ weight = 2, reward = { F.custom("chain") } }
		)
		local h, p, q = K.boot({ quests = c, probes = { { ref = Probe, part = probePart } } })
		expect(h:use(Probe).buy(p)).toBe(true)
		expect(q.state(p, "d4").status).toBe("complete") -- live
		h:tick(1)
		q.progress(p, "shop")
		h:tick(1)
		expect(q.claim(p, "d3")).toBe(true) -- its handler progresses "tutorial" (oneTime "once")
		expect(q.state(p, "once").values).toEqual({ 1 })
		h:tick(1)
		expect(q.state(p, "once").status).toBe("complete")
		expect(h:warnings()).toEqual({})
	end)

	it("drops increments to the ended period's slot quests until the player's rotation", function()
		local h, p, q = K.boot({ quests = cfg() })
		local before = K.ids(q, p, "daily")
		h.clock += 86400 -- the clock jumps past midnight without a tick
		expect(q.progress(p, "jump", 1)).toBe(false) -- d4 belongs to yesterday's set
		expect(q.progress(p, "tutorial", 1)).toBe(true) -- other kinds are unaffected
		expect(K.ids(q, p, "daily")).toEqual(before) -- active() still shows the saved set
		h:tick(1) -- the rotation deals today's set
		local v = q.active(p)
		expect(v[1].periodId).toBe(19676)
		expect(q.progress(p, "jump", 1) or q.progress(p, "coin", 1) or q.progress(p, "crate", 1)).toBe(true)
	end)
end)
