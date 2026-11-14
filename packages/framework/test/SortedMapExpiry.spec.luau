--!nocheck
local Server = script.Parent.Parent.server
local SortedMapStore = (require :: any)(Server.SortedMapStore)
local StoreBudget = (require :: any)(Server.StoreBudget)
local Census = (require :: any)(Server.Census)
local SortedMapFake = (require :: any)(script.Parent.Fakes.SortedMap)
local PlatformStores = (require :: any)(Server.PlatformStores)

local function fixture()
	local t = { now = 1000 }
	function t.clock()
		return t.now
	end
	t.budget = StoreBudget.new({
		now = t.clock,
		config = {
			memoryUnits = { base = 1000, perPlayer = 0 },
			memory = { reserve = 0.2, defaultShare = 0.01 },
		},
	})
	t.fake = SortedMapFake.new({ clock = t.clock })
	t.store = SortedMapStore.new({
		now = t.clock,
		budget = t.budget,
		backend = function()
			return t.fake
		end,
	})
	t.map = t.store.forModule("Probe")("due")
	return t
end

local BIG = string.rep("x", 500)
local function size(value)
	return SortedMapStore.itemSize("k", value, 1)
end

local function retire(t)
	return t.map.update("k", function()
		return { terminal = true }, 1
	end, 60)
end

describe("sorted-map acknowledged overwrite expiry accounting", function()
	it("shrinks a long-lived item to a terminal marker and recovers at its exact expiry", function()
		local t = fixture()
		assert(t.map.set("k", BIG, 20000, 1))
		assert(retire(t))
		expect(t.budget.moduleBytes("Probe")).toBe(size({ terminal = true }))
		t.now += 59
		expect(t.budget.moduleBytes("Probe")).toBe(size({ terminal = true }))
		t.now += 1
		expect(#t.fake.entries()).toBe(0)
		expect(t.budget.moduleBytes("Probe")).toBe(0)
		expect(t.map.set("next", BIG, 20000, 1)).toBe(true)
		for _, call in t.fake.calls do
			expect(call.op == "remove").toBe(false)
		end
	end)

	it("extends all retained bytes instead of dropping them at the original TTL", function()
		local t = fixture()
		assert(t.map.set("k", BIG, 60, 1))
		assert(t.map.update("k", function(old, sortKey)
			return old, sortKey
		end, 20000))
		t.now += 3601
		expect(#t.fake.entries()).toBe(1)
		expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
		expect(select(2, t.map.set("next", BIG, 20000, 1))).toBe("memory_budget")
		t.now = 21000
		expect(t.budget.moduleBytes("Probe")).toBe(0)
	end)

	it("a delayed terminal acknowledgement cannot shorten a replacement's bytes or expiry", function()
		local t = fixture()
		assert(t.map.set("k", BIG, 20000, 1))
		local update = t.fake.update
		local pause = true
		t.fake.update = function(...)
			local result = update(...)
			if pause then
				pause = false
				coroutine.yield("committed")
			end
			return result
		end
		local result
		local old = coroutine.create(function()
			result = table.pack(retire(t))
		end)
		local ok, state = coroutine.resume(old)
		assert(ok, tostring(state))
		expect(state).toBe("committed")
		assert(t.store.forModule("Probe")("due").update("k", function()
			return BIG, 1
		end, 20000))
		assert(coroutine.resume(old))
		expect(result[1]).toBe(true)
		expect(result[2]).toEqual({ terminal = true }) -- preserve the provider's caller result
		expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
		t.now += 61
		expect(t.fake.get("k")).toBe(BIG)
		expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
		expect(select(2, t.map.set("next", BIG, 20000, 1))).toBe("memory_budget")
	end)

	it(
		"adopts in-flight growth and protects an extension before the older acknowledgement returns",
		function()
			local t = fixture()
			local update = t.fake.update
			local pause = true
			t.fake.update = function(...)
				local result = update(...)
				if pause then
					pause = false
					coroutine.yield()
				end
				return result
			end
			local old = coroutine.create(function()
				assert(t.map.update("k", function()
					return BIG, 1
				end, 60))
			end)
			assert(coroutine.resume(old))
			assert(t.map.update("k", function(value, sortKey)
				return value, sortKey
			end, 20000))
			t.now += 3601 -- beyond both the old TTL and its conservative hourly bucket
			expect(t.fake.get("k")).toBe(BIG)
			expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
			assert(coroutine.resume(old))
			expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
		end
	)

	it("a refused replacement cannot make the old acknowledgement refund the marker twice", function()
		local t = fixture()
		assert(t.map.set("k", BIG, 20000, 1))
		local update = t.fake.update
		local pause = true
		t.fake.update = function(...)
			local result = update(...)
			if pause then
				pause = false
				coroutine.yield()
			end
			return result
		end
		local old = coroutine.create(function()
			assert(retire(t))
		end)
		assert(coroutine.resume(old))
		expect(select(
			2,
			t.map.update("k", function()
				return string.rep("y", 1000), 1
			end, 20000)
		)).toBe("memory_budget")
		assert(coroutine.resume(old))
		expect(t.budget.moduleBytes("Probe")).toBe(size({ terminal = true }))
		t.now += 60
		expect(t.budget.moduleBytes("Probe")).toBe(0)
	end)

	it("cancelled or failed overwrites cannot shorten the retained value's charge", function()
		local t = fixture()
		assert(t.map.set("k", BIG, 20000, 1))
		local ok, result = t.map.update("k", function()
			return nil
		end, 1)
		expect(ok).toBe(true)
		expect(result).toBe(nil)
		t.fake.failNext(1, "TotalMemoryOverLimit")
		expect(select(2, retire(t))).toBe("memory_full")
		t.now += 3601
		expect(t.fake.get("k")).toBe(BIG)
		expect(t.budget.moduleBytes("Probe")).toBe(size(BIG))
	end)

	it("preserves other servers' hourly census bytes through retiming, expiry and failed reports", function()
		local t = fixture()
		local censusMap = PlatformStores.memorySortedMap({ clock = t.clock })
		local c = Census.new({ map = censusMap, budget = t.budget, now = t.clock })
		local remote = StoreBudget.new({ now = t.clock })
		local rc = Census.new({ map = censusMap, budget = remote, now = t.clock })
		local longExpiry = t.now + 20000
		assert(remote.chargeMemory("Probe", 75, longExpiry))
		rc.cycle()
		c.cycle()
		assert(t.map.set("k", BIG, 20000, 1))
		c.cycle()
		expect(t.budget.moduleBytes("Probe")).toBe(75 + size(BIG))
		assert(retire(t))
		expect(t.budget.moduleBytes("Probe")).toBe(75 + size({ terminal = true }))
		local deltas = t.budget.takeUsage()
		t.budget.restoreUsage("Probe", deltas.Probe)
		expect(t.budget.moduleBytes("Probe")).toBe(75 + size({ terminal = true }))
		c.cycle()
		t.now += 60
		expect(t.budget.moduleBytes("Probe")).toBe(75)
		c.cycle()
		local usage = censusMap.get("u/Probe")
		expect(usage.h).toEqual({ [StoreBudget.hourKey(longExpiry)] = 75 })
		-- A fresh node seeds real aggregate state, not a fabricated budget reading.
		local fresh = StoreBudget.new({ now = t.clock })
		Census.new({ map = censusMap, budget = fresh, now = t.clock }).cycle()
		expect(fresh.moduleBytes("Probe")).toBe(75)
		expect(t.budget.totalBytes()).toBe(75)
	end)
end)
