--!nocheck
local H = require(script.Parent.NotificationSafetyHelpers)
local Intent = require("packages/kits/engagement/Notifications/server/Intent.luau")
local Shared = require("packages/framework/server/SharedStore.luau")
local function resume(thread)
	local ok, result = coroutine.resume(thread)
	assert(ok, tostring(result))
	return result
end
local function pauseBackend(w, stage)
	local stopped = false
	return {
		get = function(key)
			if stage == "get" and not stopped then
				stopped = true
				coroutine.yield("paused")
			end
			return w.backend.get(key)
		end,
		update = function(key, transform)
			if stage == "transform" and not stopped then
				stopped = true
				coroutine.yield("paused")
			end
			local result = w.backend.update(key, transform)
			if stage == "durablewin" and not stopped then
				stopped = true
				coroutine.yield("paused")
			end
			if stage == "ambiguous" and not stopped then
				stopped = true
				error("ambiguous committed write")
			end
			return result
		end,
	}
end
describe("Notifications final issuance fence", function()
	it(
		"negative control: checking before cold helper permits a late request through the real wrapper",
		function()
			local w = H.new()
			local hasSecret = w.oc.hasSecret
			w.oc.hasSecret = function(name)
				coroutine.yield("cold")
				return hasSecret(name)
			end
			local deadline = w.h.clock
			local thread = coroutine.create(function()
				-- Deliberately WRONG ordering, isolated from the production engine.
				if w.c.now() > deadline then
					return
				end
				assert(w.c.openCloud.available("OpenCloudNotifications"), "secret")
				w.c.openCloud.request({
					secret = "OpenCloudNotifications",
					method = "POST",
					path = "users/1/notifications",
					body = {},
				})
			end)
			expect(resume(thread)).toBe("cold")
			w.h.clock += 1
			resume(thread)
			expect(#w.oc.requests).toBe(1) -- proves the cold-helper test can detect the unsafe ordering
		end
	)
	for _, stage in { "get", "transform" } do
		it(
			"resumed " .. stage .. " after success, retirement, marker expiry and durable prune cannot repost",
			function()
				local w = H.new()
				local a, b = w.engine("a"), w.engine("b", pauseBackend(w, stage))
				expect(a.schedule(7, w.tpl, w.h.clock, {}, "reuse")).toBe(true)
				local waiter = coroutine.create(b.poll)
				expect(resume(waiter)).toBe("paused")
				w.h.clock += 46
				a.poll()
				expect(#w.oc.requests).toBe(1)
				local old = w.backend.values["Notifications/n/7"]
				local oldGeneration = next(old.intents)
				w.h.clock += 200
				expect(#w.due.entries()).toBe(0)
				local c = table.clone(w.c)
				c.data = table.clone(c.data)
				c.data.shared = Shared.new({ backend = w.backend }).forModule("Notifications")
				local intent = Intent.new(
					c,
					5,
					{ perDay = 1000, minGapSeconds = 0, cooldownSeconds = 0 },
					function(id, entry)
						local ok, raw = c.data.sortedMap("due/0").get(id .. "/" .. entry.key)
						return ok and (raw == nil or raw.terminal or raw.generation ~= entry.generation)
					end
				)
				expect(
					intent.acquire(
						7,
						{ generation = "prune", key = "other", direct = true, staleAt = w.h.clock + 72 },
						"prune-token",
						w.tpl
					)
				).toBe(true)
				expect(w.backend.values["Notifications/n/7"].intents[oldGeneration]).toBeNil()
				resume(waiter)
				expect(coroutine.status(waiter)).toBe("dead")
				expect(#w.oc.requests).toBe(1)
				expect(#w.due.entries()).toBe(0) -- no recreation after absence
			end
		)
	end
	for _, stage in { "get", "transform", "durablewin", "ambiguous", "reconciliation" } do
		for _, delta in { 72, 73 } do
			it(stage .. " final boundary " .. delta, function()
				local w = H.new()
				local backend = pauseBackend(w, stage)
				if stage == "ambiguous" then
					local update, count = backend.update, 0
					backend.update = function(...)
						count += 1
						if count == 2 then
							coroutine.yield("paused")
						end
						return update(...)
					end
				end
				if stage == "reconciliation" then
					local gets = 0
					backend.get = function(key)
						gets += 1
						if gets == 2 then
							coroutine.yield("paused")
						end
						return w.backend.get(key)
					end
					backend.update = function(key, fn)
						w.backend.update(key, fn)
						error("ambiguous commit")
					end
				end
				local engine = w.engine("b", backend)
				local deadline = w.h.clock + 72
				local thread = coroutine.create(function()
					engine.send(8, w.tpl, {})
				end)
				expect(resume(thread)).toBe("paused")
				w.h.clock = deadline + delta - 72
				resume(thread)
				expect(#w.oc.requests).toBe(if delta == 72 then 1 else 0)
				if delta == 73 then
					expect(#w.sent).toBe(0)
				end
			end)
		end
	end
	it("an existing sending token after a pre-POST crash is never taken over", function()
		local w = H.new()
		local b = w.engine("b", pauseBackend(w, "durablewin"))
		expect(b.schedule(9, w.tpl, w.h.clock, {}, "lost")).toBe(true)
		local thread = coroutine.create(b.poll)
		expect(resume(thread)).toBe("paused")
		w.h.clock += 46
		w.engine("replacement").poll()
		expect(#w.oc.requests).toBe(0)
		coroutine.close(thread)
	end)
end)

describe("Notifications post-request durability", function()
	it("a confirmed refusal fences its generation without consuming an accepted-send day slot", function()
		local w = H.new({ perDay = 1 })
		local engine = w.engine("refused")
		w.oc.respondNext(400)
		expect(engine.send(60, w.tpl, {})).toBe(false)
		expect(engine.send(60, w.tpl, {})).toBe(true)
		expect(#w.oc.requests).toBe(2)
		expect(w.ledger.entries()[1].value.c).toBe(1)
	end)
	it("a post-2xx durable record failure and process replacement never reissues HTTP", function()
		local w = H.new()
		local boundary = {
			get = w.backend.get,
			update = function(key, fn)
				if #w.oc.requests > 0 then
					error("durable record offline")
				end
				return w.backend.update(key, fn)
			end,
		}
		local engine = w.engine("lost-record", boundary)
		engine.schedule(50, w.tpl, w.h.clock, {}, "accepted")
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		w.h.clock += 46
		w.engine("replacement").poll()
		expect(#w.oc.requests).toBe(1)
		local _, saved = next(w.backend.values["Notifications/n/50"].intents)
		expect(saved.state).toBe("sending")
		expect(w.ledger.entries()[1].value.c).toBe(0) -- unknown completion is not fabricated
	end)
	it("an ambiguously successful terminal write cannot delete or shorten g2", function()
		local w = H.new()
		local engine = w.engine("ambiguous-retire")
		engine.schedule(51, w.tpl, w.h.clock, {}, "same")
		local update, once = w.due.update, true
		w.due.update = function(key, fn, ttl)
			local result = update(key, fn, ttl)
			if ttl == 60 and once then
				once = false
				error("retired but acknowledgement lost")
			end
			return result
		end
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		expect(engine.schedule(51, w.tpl, w.h.clock + 100, {}, "same")).toBe(true)
		local replacement = w.due.entries()[1]
		engine.poll()
		expect(w.due.entries()[1]).toEqual(replacement)
		w.h.clock += 101
		engine.poll()
		expect(#w.oc.requests).toBe(2)
	end)
	it("uncertain live intents fill the cap without eviction or blind retries", function()
		local w = H.new()
		local engine = w.engine("uncertain")
		for _ = 1, 6 do
			w.oc.raiseNext(1)
			expect(engine.send(52, w.tpl, {})).toBe(false)
		end
		expect(#w.oc.requests).toBe(6)
		local ok, why = engine.send(52, w.tpl, {})
		expect(ok).toBe(false)
		expect(why).toBe("too_many")
		expect(#w.oc.requests).toBe(6)
		local count = 0
		for _, item in w.backend.values["Notifications/n/52"].intents do
			count += 1
			expect(item.state).toBe("sending")
		end
		expect(count).toBe(6)
	end)
	it("a delayed older schedule cannot overwrite an acknowledged replacement generation", function()
		local w = H.new()
		local engine = w.engine("schedule")
		local update, paused = w.due.update, false
		w.due.update = function(key, fn, ttl)
			if not paused then
				paused = true
				coroutine.yield("old-schedule")
			end
			return update(key, fn, ttl)
		end
		local thread = coroutine.create(function()
			engine.schedule(40, w.tpl, w.h.clock + 10, {}, "same")
		end)
		expect(resume(thread)).toBe("old-schedule")
		expect(engine.schedule(40, w.tpl, w.h.clock + 20, {}, "same")).toBe(true)
		local replacement = w.due.entries()[1]
		resume(thread)
		expect(w.due.entries()[1]).toEqual(replacement)
	end)
	it("reserves seven tickets before range, spends 12 nominal units and preserves five at POST", function()
		local w = H.new({ storeBudgets = { memoryUnits = { base = 20, perPlayer = 0 } } })
		local engine = w.engine("budget")
		engine.schedule(30, w.tpl, w.h.clock + 61, {}, "budget")
		w.h.clock += 61
		local request = w.oc.request
		w.oc.request = function(...)
			expect(w.h.runtime.storeBudget.unitsUsed()).toBe(7)
			expect(w.h.runtime.storeBudget.unitsHeld()).toBe(5)
			return request(...)
		end
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		expect(w.h.runtime.storeBudget.unitsUsed()).toBe(12)
		expect(w.h.runtime.storeBudget.unitsHeld()).toBe(0)
	end)
	it("partial preflight releases every ticket and performs no range", function()
		local w = H.new({ storeBudgets = { memoryUnits = { base = 11, perPlayer = 0 } } })
		local engine = w.engine("low")
		engine.poll()
		expect(#w.due.calls).toBe(0)
		expect(w.h.runtime.storeBudget.unitsHeld()).toBe(0)
		expect(#w.oc.requests).toBe(0)
	end)
	it("competing unreserved work cannot spend the protected completion remainder", function()
		local w = H.new({ storeBudgets = { memoryUnits = { base = 20, perPlayer = 0 } } })
		local engine = w.engine("protected")
		engine.schedule(31, w.tpl, w.h.clock + 61, {}, "protected")
		w.h.clock += 61
		local request = w.oc.request
		w.oc.request = function(...)
			expect(w.h.runtime.storeBudget.chargeUnits("Sibling", 9)).toBe(false)
			expect(w.h.runtime.storeBudget.chargeUnits("Sibling", 8)).toBe(true)
			return request(...)
		end
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		expect(w.ledger.entries()[1].value.c).toBe(1)
		expect(w.due.entries()[1].value.terminal).toBe(true)
	end)
	for _, delta in { 72, 73 } do
		it("cold secret initialization finishes before the fresh issuance fence at " .. delta, function()
			local w = H.new()
			local engine = w.engine("cold")
			engine.schedule(20, w.tpl, w.h.clock, {}, "cold")
			local hasSecret, cold = w.oc.hasSecret, true
			w.oc.hasSecret = function(...)
				if cold then
					cold = false
					coroutine.yield("cold-secret")
				end
				return hasSecret(...)
			end
			local start = w.h.clock
			local thread = coroutine.create(engine.poll)
			expect(resume(thread)).toBe("cold-secret")
			w.h.clock = start + delta
			resume(thread)
			expect(#w.oc.requests).toBe(if delta == 72 then 1 else 0)
		end)
	end
	for _, kind in { "malformed", "unknown", "stale" } do
		it(kind .. " cleanup cannot retire a valid replacement", function()
			local w = H.new()
			local engine = w.engine("cleanup")
			local raw = if kind == "malformed"
				then { broken = true }
				else {
					generation = "old",
					k = "unknown",
					at = w.h.clock,
					staleAt = if kind == "stale" then w.h.clock - 1 else w.h.clock + 72,
				}
			w.c.data.sortedMap("due/0").set("21/reuse", raw, 600, w.h.clock)
			local update, paused = w.due.update, false
			w.due.update = function(key, fn, ttl)
				if ttl == 60 and not paused then
					paused = true
					coroutine.yield("cleanup")
				end
				return update(key, fn, ttl)
			end
			local thread = coroutine.create(engine.poll)
			expect(resume(thread)).toBe("cleanup")
			expect(engine.schedule(21, w.tpl, w.h.clock + 10, {}, "reuse")).toBe(true)
			local replacement = w.due.entries()[1]
			resume(thread)
			expect(w.due.entries()[1]).toEqual(replacement)
			w.h.clock += 11
			engine.poll()
			expect(#w.oc.requests).toBe(1)
		end)
	end
	it("record-only retries outlive lease and never HTTP, even with new poller", function()
		local w = H.new()
		local engine = w.engine("a")
		engine.schedule(10, w.tpl, w.h.clock, {}, "done")
		local update = w.ledger.update
		local failures = true
		w.ledger.update = function(key, fn, ttl)
			if #w.oc.requests > 0 and failures then
				error("record offline")
			end
			return update(key, fn, ttl)
		end
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		w.h.clock += 150 -- past the immutable deadline and the due row's expiry
		w.engine("b").poll()
		expect(#w.oc.requests).toBe(1)
		failures = false
		engine.poll()
		engine.poll()
		expect(#w.oc.requests).toBe(1)
		expect(#w.sent).toBe(1)
		expect(w.ledger.entries()[1].value.c).toBe(1)
		expect(w.ledger.entries()[1].value.l).toBe(1700049600) -- original acceptedAt, not retry time
	end)
	it("g1 delayed completion cannot retire g2 or shorten its expiry", function()
		local w = H.new()
		local engine = w.engine("a")
		engine.schedule(11, w.tpl, w.h.clock, {}, "reuse")
		local update, paused = w.due.update, false
		w.due.update = function(key, fn, ttl)
			if ttl == 60 and #w.oc.requests > 0 and not paused then
				paused = true
				coroutine.yield("terminal")
			end
			return update(key, fn, ttl)
		end
		local thread = coroutine.create(engine.poll)
		expect(resume(thread)).toBe("terminal")
		engine.schedule(11, w.tpl, w.h.clock + 100, {}, "reuse")
		local new = w.due.entries()[1]
		resume(thread)
		expect(w.due.entries()[1].value.generation).toBe(new.value.generation)
		expect(w.due.entries()[1].expiresAt).toBe(new.expiresAt)
		w.h.clock += 101
		engine.poll()
		expect(#w.oc.requests).toBe(2)
		for _, call in w.due.calls do
			expect(call.op == "remove").toBe(false)
		end
	end)
end)
