--!nocheck
local Snapshot = require(script.Parent.Parent.server.Replication.Snapshot)
local Freeze = require(script.Parent.Parent.shared.Freeze)
describe("committed snapshot fast path", function()
	it("matches the original sanitizer for frozen safe/unsafe/mixed/dense/deep shapes", function()
		local deep = {}
		local at = deep
		for _ = 1, 20 do
			at.child = {}
			at = at.child
		end
		for _, source in
			{
				{ coins = 4, nested = { yes = true } },
				{ 1, 2, 3 },
				{ [1] = "numeric", ["1"] = "string", keep = true },
				{ [1] = "first", [4] = "sparse", nope = function() end },
				{ 1, function() end, 3 },
				{ nan = 0 / 0, positive = math.huge, negative = -math.huge },
				deep,
			}
		do
			Freeze.deepFreeze(source)
			expect(Snapshot.copyCommitted(source)).toEqual(Snapshot.copy(source))
		end
	end)
	it(
		"never borrows mutable input, even under a shallow-frozen parent; safe immutable inputs reuse identity",
		function()
			local child = { n = 1 }
			local source = table.freeze({ child = child, stable = table.freeze({ n = 2 }) })
			local copied = Snapshot.copyCommitted(source)
			child.n = 9
			expect(copied.child.n).toBe(1)
			expect(copied.stable).toBe(source.stable)
			local safe = Freeze.deepFreeze({ nested = { n = 3 } })
			expect(Snapshot.copyCommitted(safe)).toBe(safe)
		end
	)
end)
