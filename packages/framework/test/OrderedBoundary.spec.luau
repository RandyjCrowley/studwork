--!nocheck
local Server = script.Parent.Parent.server
local OrderedStore = require(Server.OrderedStore)
local PlatformStores = require(Server.PlatformStores)
local Fake = require(script.Parent.Fakes.OrderedStore)
local function setup(entries, budget)
	local fake = Fake.new()
	fake.seed(entries)
	local layer = OrderedStore.new({
		backend = function()
			return fake
		end,
		budget = budget,
	})
	return layer.forModule("M")("board"), fake
end
local function tied(n, value)
	local entries = {}
	for i = 1, n do
		entries[string.format("%04d", i)] = value
	end
	return entries
end
describe("ordered.topWithTies", function()
	it(
		"drains >100 ties through real fake, shim and adapter pages, including an exact-full boundary",
		function()
			for _, n in { 100, 200, 205 } do
				local s, fake = setup(tied(n, 10))
				local ok, rows = s.topWithTies(10, "desc", nil, nil, n)
				expect(ok).toBe(true)
				expect(#rows).toBe(n)
				expect(#fake.calls).toBe(math.ceil(n / 100))
			end
		end
	)
	it("looks ahead without returning worse rows; validates asc/desc inclusive filters", function()
		local entries = tied(100, 10)
		entries.low = 5
		entries.high = 20
		local s = setup(entries)
		local ok, rows = s.topWithTies(1, "desc", nil, 10, 100)
		expect(ok).toBe(true)
		expect(#rows).toBe(100)
		expect(rows[1].value).toBe(10)
		ok, rows = s.topWithTies(1, "asc", 10, nil, 100)
		expect(ok).toBe(true)
		expect(#rows).toBe(100)
		ok, rows = s.topWithTies(5, "asc", 10, 10, 100)
		expect(ok).toBe(true)
		expect(#rows).toBe(100)
	end)
	it("cap failure is never partial success and exhaustion below N succeeds", function()
		local s = setup(tied(101, 10))
		local ok, why = s.topWithTies(1, "desc", nil, nil, 100)
		expect(ok).toBe(false)
		expect(why).toBe("scan_limit")
		local small = setup({ a = 1 })
		ok, why = small.topWithTies(10, "asc")
		expect(ok).toBe(true)
		expect(#why).toBe(1)
	end)
	it("charges every page and retry, preserving no partial result on refusal", function()
		local calls = 0
		local s, fake = setup(tied(205, 1), {
			allowOrdered = function(_, kind)
				expect(kind).toBe("top")
				calls += 1
				return calls <= 2
			end,
		})
		local ok, why = s.topWithTies(1, "desc")
		expect(ok).toBe(false)
		expect(why).toBe("budget")
		expect(#fake.calls).toBe(2)
		local s2, f2 = setup(tied(101, 1))
		local original = f2.pages
		f2.pages = function(...)
			local pages = original(...)
			f2.failNext(1)
			return pages
		end
		ok, why = s2.topWithTies(1, "desc")
		expect(ok).toBe(true)
		expect(#why).toBe(101)
		expect(#f2.calls).toBe(3)
	end)
	it("refuses an ambiguously advanced cursor instead of skipping an unobserved page", function()
		local index, advances = 1, 0
		local pages = {
			IsFinished = false,
			GetCurrentPage = function()
				return { { key = tostring(index), value = 1 } }
			end,
			AdvanceToNextPageAsync = function()
				index += 1
				advances += 1
				error("ambiguous advance")
			end,
		}
		local s = OrderedStore.new({
			backend = function()
				return {
					pages = function()
						return pages
					end,
				}
			end,
		}).forModule("M")("board")
		local ok, why = s.topWithTies(1, "asc")
		expect(ok).toBe(false)
		expect(why).toBe("failed")
		expect(advances).toBe(1)
	end)
	it("refuses repeated/mutated pages and forwards native adapter arguments exactly", function()
		local seen
		local ods = {
			GetSortedAsync = function(_, asc, count, min, max)
				seen = { asc, count, min, max }
				return {
					IsFinished = false,
					GetCurrentPage = function()
						return { { key = "same", value = 1 } }
					end,
					AdvanceToNextPageAsync = function() end,
				}
			end,
		}
		local adapter = PlatformStores.orderedAdapter(ods)
		local s = OrderedStore.new({
			backend = function()
				return adapter
			end,
		}).forModule("M")("board")
		local ok, why = s.topWithTies(1, "asc", 0, 20)
		expect(ok).toBe(false)
		expect(why).toBe("failed")
		expect(seen).toEqual({ true, 100, 0, 20 })
	end)
end)
