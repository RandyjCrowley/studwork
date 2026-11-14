--!nocheck
local StudWork = require(script.Parent.Parent.shared)
local Harness = require(script.Parent.harness)
local function boot()
	local contexts, refs, servers = {}, {}, {}
	for _, name in { "First", "Second" } do
		refs[#refs + 1] = StudWork.defineModule({
			name = name,
			version = "1.0.0",
			framework = "^1.3.0",
			data = { key = string.lower(name), version = 1, default = { n = 0 }, replicate = { "n" } },
		})
		servers[name] = {
			init = function(ctx)
				contexts[name] = ctx
			end,
		}
	end
	local h = Harness.new({ modules = refs, servers = servers })
	return h, contexts
end
local function countReads(h)
	local reads = {}
	local original = h.runtime.data.replicationSource
	h.runtime.data.replicationSource = function(player)
		local root, versions = original(player)
		return root,
			setmetatable({}, {
				__index = function(_, key)
					reads[key] = (reads[key] or 0) + 1
					return versions[key]
				end,
			})
	end
	return reads
end

describe("Replication change hints", function()
	it("retains shared-only module extras set before any player exists", function()
		local ref = StudWork.defineModule({ name = "Extras", version = "1.0.0", framework = "^1.3.0" })
		local ctx
		local h = Harness.new({
			modules = { ref },
			servers = { Extras = {
				init = function(c)
					ctx = c
				end,
			} },
		})
		ctx.replicate.setAll("nested", { n = 7 })
		local p = h:addPlayer({ userId = 1 })
		local initial = h:state(p)
		expect(initial.modules.Extras.extra.nested.n).toBe(7)
		ctx.replicate.setAll("nested", { n = 8 })
		expect(h:state(p).modules.Extras.extra.nested.n).toBe(8)
		expect(initial.modules.Extras.extra.nested.n).toBe(7)
	end)
	it("only visits changed sections while preserving immutable siblings and old states", function()
		local h, c = boot()
		local p = h:addPlayer({ userId = 1 })
		local before = h:state(p)
		local reads = countReads(h)
		c.First.data.update(p, function(s)
			s.n = 2
		end)
		local after = h:state(p)
		expect(reads.first).toBe(1)
		expect(reads.second).toBeNil()
		expect(after.modules.Second).toBe(before.modules.Second)
		expect(before.modules.First.data.n).toBe(0)
		expect(after.modules.First.data.n).toBe(2)
	end)
	it("extra/framework writes do not visit data sections and full invalidations still do", function()
		local h, c = boot()
		local p = h:addPlayer({ userId = 1 })
		h:state(p)
		local reads = countReads(h)
		c.First.replicate.set(p, "status", "ready")
		h.runtime.replication.setFramework(p, "status", "ready")
		local state = h:state(p)
		expect(next(reads)).toBeNil()
		expect(state.modules.First.extra.status).toBe("ready")
		expect(state.framework.status).toBe("ready")
		h.runtime.replication.markDirty(p)
		h:state(p)
		expect(reads.first).toBe(1)
		expect(reads.second).toBe(1)
	end)
	it("combines every committed section hint and shared/per-player extras across two players", function()
		local h, c = boot()
		local p = h:addPlayer({ userId = 1 })
		local q = h:addPlayer({ userId = 2 })
		local oldP, oldQ = h:state(p), h:state(q)
		local hints
		h.runtime.data.onChange(function(_, keys)
			hints = keys
		end)
		c.First.tx(p, function(tx)
			c.First.section(tx).n = 3
			c.Second.section(tx).n = 4
		end)
		expect(hints).toEqual({ first = true, second = true })
		expect(table.isfrozen(hints)).toBe(true)
		c.First.replicate.setAll("status", "shared")
		c.First.replicate.set(p, "status", "mine")
		local newP, newQ = h:state(p), h:state(q)
		expect(newP.modules.First.data.n).toBe(3)
		expect(newP.modules.Second.data.n).toBe(4)
		expect(newP.modules.First.extra.status).toBe("mine")
		expect(newQ.modules.First.extra.status).toBe("shared")
		expect(newQ.modules.First.data).toBe(oldQ.modules.First.data)
		expect(oldP.modules.First.data.n).toBe(0)
		c.First.replicate.set(p, "status", nil)
		expect(h:state(p).modules.First.extra.status).toBe("shared")
		c.First.replicate.setAll("status", nil)
		expect(h:state(q).modules.First.extra.status).toBeNil()
		h:fire(p, "StateInit")
		expect(h:state(p).modules.Second.data.n).toBe(4)
	end)
end)
