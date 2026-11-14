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
						tieBreak = if old then "userId" else nil,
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
describe("previous-release public writer control", function()
	for _, mode in { "max", "sum", "set" } do
		for _, order in { "asc", "desc" } do
			it(mode .. "/" .. order .. " matches actual previous-release numeric writes", function()
				local expected = if mode == "sum" then 14 elseif mode == "set" or order == "asc" then 4 else 10
				for _, old in { true, false } do
					local h = boot(Harness.memoryStore(), mode, order, old)
					local p = h:addPlayer({ userId = 9 })
					expect(h:use(LB).submit(p, "score", 10)).toBe(true)
					h:tick(3)
					expect(h:use(LB).submit(p, "score", 4)).toBe(true)
					h:tick(3)
					expect(h:orderedStore("Leaderboards", "score").get("9")).toBe(expected)
				end
			end)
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
