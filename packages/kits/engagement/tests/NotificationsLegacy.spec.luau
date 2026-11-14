--!nocheck
local H = require(script.Parent.NotificationSafetyHelpers)
local function pending(w, id, key, extra)
	local at = w.h.clock + 10
	local value = { k = "plain", at = at }
	for k, v in extra or {} do
		value[k] = v
	end
	w.due.update(id .. "/" .. key, function()
		return value, at
	end, 1000)
	w.ledger.update(tostring(id), function()
		return { q = { [key] = at } }, 0
	end, 1000)
	w.h.clock += 11
	return at
end
describe("Notifications legacy adoption", function()
	it("adoption keeps every existing waiting slot and never bypasses the recipient schedule cap", function()
		local w = H.new({ minGapHours = 0.01 })
		local at = pending(w, 79, "one")
		local q = { one = at, two = at, three = at, four = at, five = at }
		w.ledger.update("79", function()
			return { q = q, l = w.h.clock }, 0
		end, 1000)
		local engine = w.engine("cap")
		engine.poll()
		expect(#w.oc.requests).toBe(0)
		expect(w.ledger.entries()[1].value.q).toEqual(q)
		local ok, why = engine.schedule(79, w.tpl, w.h.clock + 20, {}, "six")
		expect(ok).toBe(false)
		expect(why).toBe("too_many")
		expect(w.ledger.entries()[1].value.q).toEqual(q)
	end)
	it("uncertain legacy cleanup cannot erase an observed-row replacement's queue bookkeeping", function()
		local w = H.new()
		pending(w, 77, "race", { c = "old" })
		local update, once = w.ledger.update, true
		w.ledger.update = function(...)
			if once then
				once = false
				coroutine.yield("cleanup")
			end
			return update(...)
		end
		local thread = coroutine.create(w.engine("cleanup").poll)
		expect(select(2, coroutine.resume(thread))).toBe("cleanup")
		local at = w.h.clock + 10
		w.due.update("77/race", function()
			return { k = "plain", at = at }, at
		end, 500)
		update("77", function()
			return { q = { race = at } }, 0
		end, 1000)
		local replacement = w.due.entries()[1]
		assert(coroutine.resume(thread), "resume cleanup")
		expect(w.due.entries()[1]).toEqual(replacement)
		expect(w.ledger.entries()[1].value.q.race).toBe(at)
		w.h.clock += 11
		w.engine("new").poll()
		expect(#w.oc.requests).toBe(1)
	end)
	it(
		"legacy adoption cannot consume issuance or completion tickets when extra headroom is absent",
		function()
			local w = H.new({ storeBudgets = { memoryUnits = { base = 12, perPlayer = 0 } } })
			local at = pending(w, 78, "budget")
			-- Fixture boundary writes are unmetered; the real facade gets a fresh budget window.
			w.h.clock += 61
			-- Keep the original deadline live: at + 72 is still ahead of this poll.
			expect(w.h.clock <= at + 72).toBe(true)
			w.engine("budget").poll()
			expect(#w.oc.requests).toBe(0)
			expect(w.h.runtime.storeBudget.unitsHeld()).toBe(0)
			expect(w.due.entries()[1].value.terminal).toBeNil()
		end
	)
	it("retains one generation and the original deadline across failed adoption and restart", function()
		local w = H.new()
		local at = pending(w, 71, "restart", { p = {}, o = 5 })
		local update = w.ledger.update
		w.ledger.update = function()
			error("ledger offline")
		end
		w.engine("first").poll()
		local adopted = w.due.entries()[1].value
		expect(type(adopted.generation)).toBe("string")
		expect(adopted.staleAt).toBe(at + 72)
		expect(adopted.o).toBe(5)
		expect(#w.oc.requests).toBe(0)
		w.ledger.update = update
		w.h.clock += 46
		w.engine("second").poll()
		expect(#w.oc.requests).toBe(1)
		expect(w.due.entries()[1].value.generation).toBe(adopted.generation)
		local _, intent = next(w.backend.values["Notifications/n/71"].intents)
		expect(intent.staleAt).toBe(at + 72)
	end)
	for _, limit in { "day", "gap", "cooldown", "reservation", "quiet" } do
		it("adoption preserves recipient " .. limit .. " facts", function()
			local w = H.new({
				perDay = 1,
				minGapHours = if limit == "gap" then 0.01 else 0,
				quietEnd = if limit == "quiet" then 23 else 0,
			})
			local at = pending(w, 72, "limits")
			local facts = { q = { limits = at }, d = w.h.clock // 86400, c = 0, l = 0, t = {}, o = 3 }
			if limit == "day" then
				facts.c = 1
			end
			if limit == "gap" then
				facts.l = w.h.clock
			end
			if limit == "cooldown" then
				facts.t.plain = w.h.clock
				w.tpl.cooldownHours = 0.01
			end
			if limit == "reservation" then
				facts.r = { by = "old", untilAt = w.h.clock + 36 }
			end
			w.ledger.update("72", function()
				return facts, 0
			end, 1000)
			w.engine("limits").poll()
			expect(#w.oc.requests).toBe(0)
			local ledger = w.ledger.entries()[1].value
			expect(ledger.c).toBe(facts.c)
			expect(ledger.l).toBe(facts.l)
			expect(ledger.t).toEqual(facts.t)
			expect(ledger.o).toBe(3)
			if limit ~= "day" and limit ~= "quiet" then
				expect(ledger.qg.limits).toBe(w.due.entries()[1].value.generation)
			end
		end)
	end
	for _, extra in { { c = "old-claim" }, { n = 1 }, { unrecognized = true } } do
		it("never blindly replays legacy attempt or unrecognized state " .. next(extra), function()
			local w = H.new()
			pending(w, 73, "uncertain", extra)
			w.engine("new").poll()
			expect(#w.oc.requests).toBe(0)
			expect(w.due.entries()[1].value.terminal).toBe(true)
		end)
	end
	it("a completed legacy ledger with a leftover unclaimed row cannot cause a resend", function()
		local w = H.new()
		pending(w, 74, "completed")
		w.ledger.update("74", function()
			return { d = w.h.clock // 86400, c = 1, l = w.h.clock, t = { plain = w.h.clock }, q = {} }, 0
		end, 1000)
		w.engine("new").poll()
		w.h.clock += 46
		w.engine("restart").poll()
		expect(#w.oc.requests).toBe(0)
		expect(w.ledger.entries()[1].value.c).toBe(1)
	end)
	for _, field in { "at", "k", "p", "o", "c", "n", "sortKey", "generation" } do
		it("the full observed legacy row fences replacement of " .. field, function()
			local w = H.new()
			pending(w, 75, "race")
			local engine = w.engine("adopt")
			local update, once = w.due.update, true
			w.due.update = function(...)
				if once then
					once = false
					coroutine.yield("claim")
				end
				return update(...)
			end
			local thread = coroutine.create(engine.poll)
			expect(select(2, coroutine.resume(thread))).toBe("claim")
			local row = w.due.entries()[1]
			local replacement = table.clone(row.value)
			local sort = row.sortKey
			if field == "at" then
				replacement.at += 1
			elseif field == "k" then
				replacement.k = "different"
			elseif field == "p" then
				replacement.p = { text = "different" }
			elseif field == "o" then
				replacement.o = 6
			elseif field == "c" then
				replacement.c = "old-server"
			elseif field == "n" then
				replacement.n = 1
			elseif field == "sortKey" then
				sort -= 1
			else
				replacement.generation = "replacement"
				replacement.staleAt = w.h.clock + 100
			end
			update(row.key, function()
				return replacement, sort
			end, 500)
			local expected = w.due.entries()[1]
			assert(coroutine.resume(thread), "resume adoption")
			expect(w.due.entries()[1]).toEqual(expected)
			expect(#w.oc.requests).toBe(0)
			expect(w.ledger.entries()[1].value.qg).toBeNil()
		end)
	end
	it("a replacement acknowledged during ledger adoption keeps its bookkeeping and due row", function()
		local w = H.new()
		pending(w, 76, "race")
		local engine = w.engine("adopt")
		local update, once = w.ledger.update, true
		w.ledger.update = function(...)
			if once then
				once = false
				coroutine.yield("ledger")
			end
			return update(...)
		end
		local thread = coroutine.create(engine.poll)
		expect(select(2, coroutine.resume(thread))).toBe("ledger")
		expect(w.engine("replace").schedule(76, w.tpl, w.h.clock + 20, {}, "race")).toBe(true)
		local replacement = w.due.entries()[1]
		local ledger = w.ledger.entries()[1]
		assert(coroutine.resume(thread), "resume ledger adoption")
		expect(w.due.entries()[1]).toEqual(replacement)
		expect(w.ledger.entries()[1]).toEqual(ledger)
		expect(#w.oc.requests).toBe(0)
	end)
	it("adopts a never-attempted legacy schedule and reconciles its ledger", function()
		local w = H.new()
		local at = pending(w, 70, "upgrade")
		w.engine("new").poll()
		expect(#w.oc.requests).toBe(1)
		local row = w.due.entries()[1].value
		expect(row.terminal).toBe(true)
		local ledger = w.ledger.entries()[1].value
		expect(ledger.q.upgrade).toBeNil()
		expect(ledger.qg.upgrade).toBeNil()
		expect(ledger.c).toBe(1)
		local _, intent = next(w.backend.values["Notifications/n/70"].intents)
		expect(intent.staleAt).toBe(at + 72)
		w.h.clock += 46
		w.engine("restart").poll()
		expect(#w.oc.requests).toBe(1)
	end)
end)
