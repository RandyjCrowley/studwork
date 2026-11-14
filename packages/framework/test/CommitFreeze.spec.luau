--!nocheck
-- Commit sharing/freezing is one traversal; public copy/share helpers keep their old contracts.
local Freeze = require(script.Parent.Parent.shared.Freeze)
local Data = require(script.Parent.Parent.server.Data)
local Store = require(script.Parent.Parent.server.Store)

local function newData()
	local data = Data.new({
		store = Store.memory(),
		modules = {
			{
				name = "Counter",
				data = {
					key = "counter",
					version = 1,
					default = { n = 0, left = { n = 1 }, right = { n = 2 } },
				},
			},
		},
		now = function()
			return 1700000000
		end,
		log = function() end,
	})
	local p = { UserId = 1, Name = "P1" }
	assert(data.load(p), "load failed")
	return data, p
end

describe("Commit freeze", function()
	it("reuses only a completed transaction runner and abandons a yielding runner", function()
		local data, p = newData()
		local first, second, yielded, replacement
		data.runTx(p, function()
			first = coroutine.running()
		end)
		data.runTx(p, function()
			second = coroutine.running()
		end)
		expect(first == second).toBe(true)
		expect(pcall(function()
			data.runTx(p, function(tx)
				yielded = coroutine.running()
				data.section(tx, "counter").n = 99
				coroutine.yield("not completed")
			end)
		end)).toBe(false)
		data.runTx(p, function(tx)
			replacement = coroutine.running()
			expect(data.section(tx, "counter").n).toBe(0)
		end)
		expect(yielded == second).toBe(true)
		expect(replacement ~= yielded).toBe(true)
	end)
	it("captured completed runners cannot execute outside the transaction admission fence", function()
		local data, p = newData()
		local captured, invoked = nil, false
		data.runTx(p, function()
			captured = coroutine.running()
		end)
		local resumed = coroutine.resume(captured, function()
			invoked = true
		end, {})
		expect(resumed).toBe(false)
		expect(invoked).toBe(false)
		data.runTx(p, function(tx)
			data.section(tx, "counter").n = 5
		end)
		expect(data.view(p, "counter").n).toBe(5)
	end)
	it("shares equal subtrees, freezes changed/added trees and leaves discarded copies writable", function()
		local old = Freeze.deepFreeze({ left = { n = 1 }, right = { n = 2 }, gone = 1 })
		local working = Freeze.deepCopy(old)
		local discarded = working.right
		working.left.n = 3
		working.added = { deep = { n = 4 } }
		working.gone = nil
		local result, changed = Freeze.shareFrozen(working, old)
		expect(changed).toBe(true)
		expect(result).toBe(working)
		expect(result.right).toBe(old.right)
		expect(table.isfrozen(discarded)).toBe(false)
		expect(table.isfrozen(result)).toBe(true)
		expect(table.isfrozen(result.left)).toBe(true)
		expect(table.isfrozen(result.added.deep)).toBe(true)
		expect(old.left.n).toBe(1)
		expect(result.gone).toBeNil()
	end)
	it("keeps no-op and removal-only semantics and handles frozen/metatable replacements", function()
		local old = Freeze.deepFreeze({ child = { n = 1 }, gone = 1 })
		local noOp = Freeze.deepCopy(old)
		local result, changed = Freeze.shareFrozen(noOp, old)
		expect(result).toBe(old)
		expect(changed).toBe(false)
		expect(table.isfrozen(noOp)).toBe(false)
		local removed = { child = { n = 1 } }
		local r, c = Freeze.shareFrozen(removed, old)
		expect(c).toBe(true)
		expect(r.child).toBe(old.child)
		expect(table.isfrozen(r)).toBe(true)
		local frozen = Freeze.deepFreeze({ child = { n = 9 } })
		expect(Freeze.shareFrozen(frozen, old)).toBe(frozen)
		local object = setmetatable({ n = 5 }, {})
		local added = { child = object }
		local a = Freeze.shareFrozen(added, nil)
		expect(a.child).toBe(object)
		expect(table.isfrozen(object)).toBe(false)
		expect(table.isfrozen(a)).toBe(true)
	end)
	it("preserves rollback, frozen retained writes, no-op versions and previous read/wire trees", function()
		local data, p = newData()
		local before = data.view(p, "counter")
		local version = data.sectionVersion(p, "counter")
		data.runTx(p, function(tx)
			data.section(tx, "counter").n = 0
		end)
		expect(data.sectionVersion(p, "counter")).toBe(version)
		local held
		data.runTx(p, function(tx)
			held = data.section(tx, "counter")
			held.left.n = 8
		end)
		local after = data.view(p, "counter")
		expect(after.right).toBe(before.right)
		expect(before.left.n).toBe(1)
		expect(after.left.n).toBe(8)
		expect(pcall(function()
			held.left.n = 99
		end)).toBe(false)
		expect(pcall(function()
			data.runTx(p, function(tx)
				data.section(tx, "counter").right.n = 99
				error("abort")
			end)
		end)).toBe(false)
		expect(data.view(p, "counter")).toBe(after)
	end)
	it("keeps lazy handle callbacks stable, sealed and isolated across transactions", function()
		local data, p = newData()
		local first, firstAfter, firstRetry, effect = nil, nil, nil, 0
		data.runTx(p, function(tx)
			first = tx
			firstAfter, firstRetry = tx.after, tx.retryLater
			expect(tx.after).toBe(firstAfter)
			expect(tx.retryLater).toBe(firstRetry)
			tx.after(function()
				effect += 1
			end)
		end)
		data.runTx(p, function(tx)
			expect(tx ~= first).toBe(true)
			expect(tx.after).Not.toBe(firstAfter)
			expect(tx.retryLater).Not.toBe(firstRetry)
			expect(tx.player).toBe(p)
			data.section(tx, "counter").n = 10
			tx.retryLater()
		end)
		expect(effect).toBe(1)
		expect(data.view(p, "counter").n).toBe(0)
		expect(first.player).toBe(p)
		expect(first.after).toBe(firstAfter)
		expect(first.retryLater).toBe(firstRetry)
		expect(pcall(function()
			return first.counter
		end)).toBe(false)
		expect(pcall(function()
			first.player = p
		end)).toBe(false)
		expect(pcall(function()
			for _ in first do
				break
			end
		end)).toBe(false)
	end)
end)
