--!nocheck
local F = require(script.Parent.Fixtures)
local function run(world, server, fn, ...)
	local h = server:spawn(fn, ...)
	assert(
		world:advanceUntil(function()
			return h.done
		end, 120, 0.25),
		"provider call finished"
	)
	assert(h.error == nil, tostring(h.error))
	return table.unpack(h.results, 1, h.results.n)
end
describe("provider additions on real sim service adapters", function()
	it("projects item renames into boot and copies the fixture map", function()
		local world = F.world({ config = { itemRenames = { old = "gem" } } })
		local server = F.server(world)
		expect(server.runtime.gameConfigPublic.itemRenames).toEqual({ old = "gem" })
		expect(table.isfrozen(server.runtime.gameConfigPublic.itemRenames)).toBe(true)
		local projected = server:_fixtureConfig()
		projected.itemRenames.old = "rock"
		expect(server.config.itemRenames.old).toBe("gem")
		expect(#world:errors()).toBe(0)
	end)

	it("shared read observes another server without writing and retries GetAsync failures", function()
		local world = F.world()
		local a, b = F.server(world), F.server(world)
		local sa, sb = a.runtime.shared.forModule("Probe"), b.runtime.shared.forModule("Probe")
		assert(run(world, a, sa.update, "k", function()
			return { n = 1 }
		end))
		local written = #world.log
		local ok, value = run(world, b, sb.get, "k")
		expect(ok).toBe(true)
		expect(value.n).toBe(1)
		expect(table.isfrozen(value)).toBe(true)
		expect(#world.log).toBe(written)
		assert(run(world, a, sa.update, "k", function()
			return { n = 2 }
		end))
		world:failNext(1, function(op, store)
			return op == "GetAsync" and store == "StudWorkShared_sim"
		end)
		ok, value = run(world, b, sb.get, "k")
		expect(ok).toBe(true)
		expect(value.n).toBe(2)
		expect(#world:errors()).toBe(0)
	end)
	it("native simulated pages advance with service failures/budget and drain complete ties", function()
		local world = F.world()
		local a = F.server(world)
		local name = "SW/Probe/board"
		for i = 1, 205 do
			world:setOrdered(name, tostring(i), 10)
		end
		local store = a.runtime.orderedStore.forModule("Probe")("board")
		world:failNext(1, function(op)
			return op == "AdvanceToNextPageAsync"
		end)
		local ok, rows = run(world, a, store.topWithTies, 10, "desc", nil, nil, 300)
		expect(ok).toBe(true)
		expect(#rows).toBe(205)
		expect(#world:errors()).toBe(0)
	end)
end)
