--!nocheck
local StudWork = require(script.Parent.Parent.shared)
local Harness = require(script.Parent.harness)
local function boot()
	local ref = StudWork.defineModule({
		name = "Structure",
		version = "1.0.0",
		framework = "^1.3.0",
		data = {
			key = "structure",
			version = 1,
			default = { tree = { left = { n = 1 }, right = { n = 2 } }, private = 0 },
			replicate = { "tree" },
		},
	})
	local c
	local h = Harness.new({
		modules = { ref },
		servers = { Structure = {
			init = function(ctx)
				c = ctx
			end,
		} },
	})
	return h, c
end
describe("Replication structural reuse", function()
	it("data-only changes reuse extra/framework; deep updates replace only the changed subtree", function()
		local h, c = boot()
		local p = h:addPlayer({ userId = 1 })
		c.replicate.setAll("shared", { nested = { n = 5 } })
		c.replicate.set(p, "mine", { n = 9 })
		local first = h:state(p)
		c.data.update(p, function(s)
			s.tree.left.n = 10
		end)
		local second = h:state(p)
		expect(second.framework).toBe(first.framework)
		expect(second.modules.Structure.extra).toBe(first.modules.Structure.extra)
		expect(second.modules.Structure.data.tree.right).toBe(first.modules.Structure.data.tree.right)
		expect(second.modules.Structure.data.tree.left).Not.toBe(first.modules.Structure.data.tree.left)
		expect(first.modules.Structure.data.tree.left.n).toBe(1)
		c.data.update(p, function(s)
			s.private = 1
		end)
		local third = h:state(p)
		expect(third.modules).toBe(second.modules)
	end)
	it(
		"shared fallback/nil removal, framework overrides, isolation and mutation after set preserve old snapshots",
		function()
			local h, c = boot()
			local p = h:addPlayer({ userId = 1 })
			local q = h:addPlayer({ userId = 2 })
			local input = { value = 4 }
			c.replicate.setAll("value", input)
			c.replicate.set(p, "value", { value = 8 })
			local before = h:state(p)
			input.value = 99
			c.replicate.set(p, "value", nil)
			local after = h:state(p)
			expect(after.modules.Structure.extra.value.value).toBe(4)
			expect(before.modules.Structure.extra.value.value).toBe(8)
			expect(h:state(q).modules.Structure.extra.value.value).toBe(4)
			h.runtime.replication.setFrameworkAll("shared", { a = 1 })
			h.runtime.replication.setFramework(p, "shared", { a = 2 })
			local f1 = h:state(p)
			h.runtime.replication.setFramework(p, "shared", nil)
			expect(h:state(p).framework.shared.a).toBe(1)
			expect(f1.framework.shared.a).toBe(2)
			c.replicate.setAll("value", nil)
			expect(h:state(p).modules.Structure.extra.value).toBeNil()
			expect(after.modules.Structure.extra.value.value).toBe(4)
		end
	)
	it("resubscribe still sends full state and unloaded/loaded/removed entries cannot leak", function()
		local h, c = boot()
		local p = h:addPlayer({ userId = 1 })
		local previous = h:state(p)
		h:fire(p, "StateInit")
		expect(h:state(p)).toEqual(previous)
		h:removePlayer(p)
		expect(h.runtime.replication.peek(p)).toBeNil()
		local q = h:addPlayer({ userId = 2, sync = false })
		h.runtime.data.release(q)
		h.runtime.replication.subscribe(q)
		expect(h.runtime.replication.peek(q).loaded).toBe(false)
		expect(h.runtime.replication.peek(q).modules.Structure.data).toBeNil()
		local replacement = h:saved(q)
		replacement.structure.tree.left.n = 42
		h.store.save(q.UserId, replacement)
		assert(h.runtime.data.load(q))
		h.runtime.replication.markDirty(q)
		h.runtime.replication.step()
		expect(h:state(q).loaded).toBe(true)
		expect(c.data.get(q).tree.left.n).toBe(42)
		expect(h:state(q).modules.Structure.data.tree.left.n).toBe(42)
	end)
end)
