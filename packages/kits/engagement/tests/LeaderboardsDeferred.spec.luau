--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local LB = require(RS.Modules.Leaderboards.module)

describe("deferred earliest tie-breaking", function()
	for _, period in { "allTime", "daily", "weekly" } do
		it(period .. " rejects at actual boot before storage access or player save", function()
			local store = Harness.memoryStore()
			local calls = 0
			local save = store.save
			store.save = function(...)
				calls += 1
				return save(...)
			end
			local part = Loader.defaultLoadServer(LB, nil, { bindNet = false })
			local init = part.init
			part.init = function(context)
				local ctx = table.clone(context)
				ctx.data = table.clone(context.data)
				for _, name in { "ordered", "sortedMap" } do
					local original = ctx.data[name]
					ctx.data[name] = function(...)
						calls += 1
						return original(...)
					end
				end
				ctx.data.shared = table.clone(context.data.shared)
				for _, name in { "get", "set", "update", "remove" } do
					local original = ctx.data.shared[name]
					if original then
						ctx.data.shared[name] = function(...)
							calls += 1
							return original(...)
						end
					end
				end
				return init(ctx)
			end
			local h, err = Harness.boot({
				modules = { LB },
				store = store,
				servers = { Leaderboards = part },
				config = {
					Leaderboards = {
						boards = {
							valid = {},
							race = { period = period, tieBreak = "earliest" },
						},
					},
				},
			})
			expect(h).toBeNil()
			expect(err).toContain("tieBreak 'earliest' is not supported")
			expect(calls).toBe(0)
			expect(store.stores.orderedNames()).toEqual({})
			expect(store.stores.sortedMapNames()).toEqual({})
		end)
	end
	it("rejects other unknown tie modes", function()
		local h, err = Harness.boot({
			modules = { LB },
			servers = { Leaderboards = Loader.defaultLoadServer(LB, nil, { bindNet = false }) },
			config = { Leaderboards = { boards = { race = { tieBreak = "unknown" } } } },
		})
		expect(h).toBeNil()
		expect(err).toContain("tieBreak must be userId")
	end)
end)
