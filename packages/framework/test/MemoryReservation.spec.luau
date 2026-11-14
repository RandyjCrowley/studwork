--!nocheck
local Server = script.Parent.Parent.server
local StoreBudget = require(Server.StoreBudget)
local SortedMapStore = require(Server.SortedMapStore)
local SortedFake = require(script.Parent.Fakes.SortedMap)
local function setup(config)
	local t = { now = 1000, players = 0 }
	t.b = StoreBudget.new({
		config = config,
		now = function()
			return t.now
		end,
		players = function()
			return t.players
		end,
	})
	t.fake = SortedFake.new({
		clock = function()
			return t.now
		end,
	})
	t.layer = SortedMapStore.new({
		budget = t.b,
		backend = function()
			return t.fake
		end,
	})
	t.a = t.layer.memoryBudgetForModule("A")
	t.other = t.layer.forModule("B")("due")
	return t
end
describe("MemoryReservation", function()
	it("protects all seven nominal phase tickets and the five post-request units from competitors", function()
		local t = setup()
		local tickets = {}
		for _, units in { 2, 2, 1, 2, 1, 2, 2 } do
			local ticket = t.a.reserve(units)
			assert(ticket, "phase ticket acquired")
			table.insert(tickets, ticket)
		end
		expect(t.b.unitsHeld()).toBe(12)
		expect(t.b.chargeUnits("B", 8)).toBe(true)
		expect(t.b.chargeUnits("B", 1)).toBe(false)
		assert(tickets[1].sortedMap("due").range("asc", 1)) -- empty => refund one held row
		assert(tickets[2].sortedMap("due").update("k", function()
			return { intent = true }, 1
		end, 60))
		assert(tickets[3].sortedMap("due").get("k"))
		assert(tickets[4].sortedMap("due").update("k", function(old)
			return old, 1
		end, 60))
		-- The three final operations were not touched by those attempts.
		expect(t.b.unitsHeld()).toBe(6)
		tickets[1].release()
		expect(t.b.unitsHeld()).toBe(5)
		assert(tickets[5].sortedMap("due").get("k"))
		assert(tickets[6].sortedMap("due").update("k", function(old)
			return old, 1
		end, 60))
		assert(tickets[7].sortedMap("due").update("k", function()
			return { terminal = true }, 61
		end, 60))
		for _, ticket in tickets do
			ticket.release()
		end
		expect(t.b.unitsUsed()).toBe(19)
		expect(t.b.unitsHeld()).toBe(0)
	end)
	it("internal retries consume only their own ticket, never successor or unreserved headroom", function()
		local t = setup()
		local first, successor = t.a.reserve(2), t.a.reserve(5)
		t.fake.failNext(1)
		local ok, why = first.sortedMap("due").update("k", function()
			return 1, 1
		end, 60)
		expect(ok).toBe(false)
		expect(why).toBe("budget")
		expect(#t.fake.calls).toBe(1)
		expect(t.b.unitsUsed()).toBe(2)
		expect(t.b.unitsHeld()).toBe(5)
		expect(successor.sortedMap("due").get("k")).toBe(true)
		first.release()
		successor.release()
	end)
	it("range preholds count+1 per attempt, refunds only known shorter success, never failure", function()
		local t = setup()
		local short = t.a.reserve(6)
		expect(short.sortedMap("due").range("asc", 5)).toBe(true)
		expect(t.b.unitsUsed()).toBe(1)
		expect(t.b.unitsHeld()).toBe(5)
		short.release()
		local failed = t.a.reserve(6)
		t.fake.failNext(1)
		local ok, why = failed.sortedMap("due").range("asc", 5)
		expect(ok).toBe(false)
		expect(why).toBe("budget")
		expect(t.b.unitsUsed()).toBe(7)
		expect(t.b.unitsHeld()).toBe(0)
		failed.release()
	end)
	it("partial preflight releases all tickets without polling", function()
		local t = setup({ memoryUnits = { base = 11, perPlayer = 0 } })
		local acquired = {}
		for _, n in { 2, 2, 1, 2, 1, 2, 2 } do
			local ticket, why = t.a.reserve(n)
			if ticket == nil then
				expect(why).toBe("budget")
				for _, held in acquired do
					held.release()
				end
				break
			end
			table.insert(acquired, ticket)
		end
		expect(#t.fake.calls).toBe(0)
		expect(t.b.unitsHeld()).toBe(0)
		expect(t.b.unitsUsed()).toBe(0)
	end)
	it("holds across rolling windows and grandfathers cap drops without admitting new work", function()
		local t = setup({ memoryUnits = { base = 2, perPlayer = 20 } })
		t.players = 1
		local ticket = t.a.reserve(20)
		t.now += 61
		t.players = 0
		expect(t.b.unitsHeld()).toBe(20)
		expect(t.a.reserve(1)).toBeNil()
		expect(t.other.get("k")).toBe(false)
		expect(ticket.sortedMap("due").get("k")).toBe(true)
		expect(t.b.unitsUsed()).toBe(1)
		expect(t.b.unitsHeld()).toBe(19)
		ticket.release()
		ticket.release()
		expect(t.b.unitsUsed()).toBe(1)
		expect(t.b.unitsHeld()).toBe(0)
	end)
	it("validates units and token ownership, rejects released handles and retains byte quota", function()
		local t = setup({ memory = { defaultShare = 0.01 } })
		for _, n in { 0, -1, 0.5, math.huge, 0 / 0, "2" } do
			expect(pcall(t.a.reserve, n)).toBe(false)
		end
		local token = t.b.reserveUnits("A", 2)
		expect(t.b.spendReservation({}, "A", 1)).toBeNil()
		expect(t.b.spendReservation(token, "B", 1)).toBeNil()
		t.b.releaseReservation(token, "A")
		local ticket = t.a.reserve(2)
		local map = ticket.sortedMap("due")
		local ok, why = map.set("k", string.rep("a", 1000), 60)
		expect(ok).toBe(false)
		expect(why).toBe("memory_budget")
		expect(t.b.totalBytes()).toBe(0)
		assert(map.set("k", "small", 60))
		expect(t.b.totalBytes() > 0).toBe(true)
		ticket.release()
		expect(pcall(map.get, "k")).toBe(false)
		expect(pcall(ticket.sortedMap, "other")).toBe(false)
	end)
end)
