--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local Legacy = require("packages/kits/engagement/tests/fixtures/LegacyServer.luau")
local LB = require(RS.Modules.Leaderboards.module)
local function boot(store, mode, order, old)
	local ctx
	local part = if old then Legacy.new() else Loader.defaultLoadServer(LB, nil, { bindNet = false })
	local init = part.init
	part.init = function(c)
		ctx = table.clone(c)
		ctx.data = table.clone(c.data)
		ctx.data.shared = table.clone(c.data.shared)
		return init(ctx)
	end
	local h = Harness.new({
		modules = { LB },
		store = store,
		servers = { Leaderboards = part },
		startTime = 1700049600,
		config = {
			Leaderboards = {
				boards = {
					score = {
						mode = mode,
						order = order,
						tieBreak = if old then "userId" else "earliest",
						minValue = 1,
					},
				},
				refreshSeconds = 1,
				writeSeconds = 1,
			},
		},
		storeBudgets = { memoryUnits = { base = 1000000, perPlayer = 0 } },
	})
	return h, ctx
end
local function record(h)
	return select(2, h.runtime.shared.forModule("Leaderboards").get("t/9")).boards.score
end

describe("actual previous-release/public mixed producers", function()
	for _, mode in { "max", "sum" } do
		for _, order in { "desc", "asc" } do
			for _, boundary in
				{
					"get-before",
					"get-after",
					"canonical-before",
					"canonical-after",
					"index-before",
					"index-after",
					"fold-before",
					"fold-after",
				}
			do
				it(mode .. "/" .. order .. " preserves legacy progress at " .. boundary, function()
					local store = Harness.memoryStore()
					local old = boot(store, mode, order, true)
					local new, ctx = boot(store, mode, order, false)
					local raw = new:orderedStore("Leaderboards", "score")
					local lowerWins = mode == "max" and order == "asc"
					local winner, incoming = if lowerWins then 20 else 200, if lowerWins then 200 else 20
					raw.seed({ ["9"] = 100 })
					local p, q = new:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
					local fired, count = false, 0
					local function interleave()
						if fired then
							return
						end
						fired = true
						expect(old:use(LB).submit(q, "score", winner)).toBe(true)
						old:tick(3)
						expect(raw.get("9")).toBe(winner)
					end
					local function wrap(target, method, label, filter)
						local original = target[method]
						target[method] = function(...)
							local args = { ... }
							local name = label
							if filter and not filter(args) then
								return original(...)
							end
							if label == "canonical" then
								count += 1
								name = if count == 1 then "canonical" else "fold"
							end
							if boundary == name .. "-before" then
								interleave()
							end
							local a, b = original(...)
							if boundary == name .. "-after" then
								interleave()
							end
							return a, b
						end
					end
					wrap(raw, "get", "get")
					wrap(raw, "update", "index")
					wrap(ctx.data.shared, "update", "canonical", function(args)
						return args[1] == "t/9"
					end)
					expect(new:use(LB).submit(p, "score", incoming)).toBe(true)
					new:tick(3)
					-- A write after final acknowledgement is discovered by the permanent repair sweep.
					new:tick(60)
					expect(fired).toBe(true)
					expect(raw.get("9")).toBe(winner)
					expect(record(new).v).toBe(winner)
					expect(record(new).at).toBeNil()
					expect(record(new).revision).toBeNil()
				end)
			end
		end
	end
	it("old-only atomic control retains the same intervening acknowledged winner", function()
		local store = Harness.memoryStore()
		local a, b = boot(store, "max", "desc", true), boot(store, "max", "desc", true)
		local raw = a:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 100 })
		local p, q = a:addPlayer({ userId = 9 }), b:addPlayer({ userId = 9 })
		local update, once = raw.update, true
		raw.update = function(...)
			if once then
				once = false
				expect(b:use(LB).submit(q, "score", 200)).toBe(true)
				b:tick(3)
			end
			return update(...)
		end
		expect(a:use(LB).submit(p, "score", 20)).toBe(true)
		a:tick(3)
		expect(raw.get("9")).toBe(200)
	end)
end)
