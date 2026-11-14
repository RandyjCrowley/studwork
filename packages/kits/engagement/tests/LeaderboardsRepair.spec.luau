--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Shared = require("packages/framework/server/SharedStore.luau")
local Repair = require("packages/kits/engagement/Leaderboards/server/Repair.luau")
local LB = require(RS.Modules.Leaderboards.module)
local function setup(n, mode)
	local c
	local h = Harness.new({
		modules = { LB },
		servers = { Leaderboards = {
			init = function(ctx)
				c = ctx
			end,
		} },
	})
	local backend = Shared.memory()
	local ids, boards, stores = {}, {}, {}
	for i = 1, n do
		local id = "b" .. i
		table.insert(ids, id)
		boards[id] = { id = id, mode = mode or "max", order = "desc", minValue = 1 }
		stores[id] = c.data.ordered(id)
	end
	local function context(custom)
		local out = table.clone(c)
		out.data = table.clone(c.data)
		out.data.shared = Shared.new({ backend = custom or backend, wait = function() end })
			.forModule("Leaderboards")
		return out
	end
	local function worker(custom)
		return Repair.new(context(custom), ids, boards, function(id)
			return stores[id]
		end)
	end
	local function job(user, value, seq, board)
		return {
			userId = user,
			board = boards[board or "b1"],
			pair = { v = value, at = seq, revision = { observedAt = seq, serverNonce = "s", sequence = seq } },
		}
	end
	local function calls()
		local total = backend.calls + backend.reads
		for _, id in ids do
			total += #h:orderedStore("Leaderboards", id).calls
		end
		return total
	end
	return {
		h = h,
		backend = backend,
		worker = worker,
		job = job,
		stores = stores,
		boards = boards,
		calls = calls,
	}
end
local function sweep(w, repair, slices)
	for _ = 1, slices do
		local before = w.calls()
		repair.step()
		expect(w.calls() - before <= 32).toBe(true)
		expect(repair.lastAttempts() <= 32).toBe(true)
		w.h.clock += 61
	end
end
describe("earliest permanent discovery repair", function()
	it("a legacy seed snapshot cannot replace a canonical winner installed while its read yields", function()
		local w = setup(1)
		local raw = w.h:orderedStore("Leaderboards", "b1")
		raw.seed({ ["9"] = 1000 })
		local get, once = raw.get, true
		raw.get = function(...)
			local value = get(...)
			if once then
				once = false
				coroutine.yield("seed-read")
			end
			return value
		end
		local incoming = w.job(9, 20, 2)
		local writer = w.worker()
		local thread = coroutine.create(function()
			expect(writer.write(incoming)).toBe(true)
		end)
		expect(select(2, coroutine.resume(thread))).toBe("seed-read")
		local winner = { v = 100, at = 1, revision = { observedAt = 1, serverNonce = "s", sequence = 1 } }
		w.backend.values["Leaderboards/t/9"] = { boards = { b1 = winner } }
		w.h.clock += 10
		assert(coroutine.resume(thread), "resume seed read")
		expect(w.backend.values["Leaderboards/t/9"].boards.b1).toEqual(winner)
		expect(raw.get("9")).toBe(100)
		expect(incoming.pair).toEqual(w.job(9, 20, 2).pair)
	end)
	it("refuses malformed enrollment nodes without replacing raw data or acknowledging membership", function()
		for _, raw in
			{ false, 7, "damaged", { ["0"] = false }, { ["00"] = true }, { [1] = true }, { extra = {} } }
		do
			local w = setup(1)
			local key = "Leaderboards/r/00000000000000"
			w.backend.values[key] = raw
			local writer = w.worker()
			expect(writer.write(w.job(31, 10, 1))).toBe(false)
			expect(w.backend.values[key]).toEqual(raw)
			expect(w.backend.values["Leaderboards/t/31"]).toBeNil()
			expect(select(2, w.stores.b1.get("31"))).toBeNil()
			expect(table.concat(w.h:warnings(), "\n")).toContain("malformed")
			-- A refusal is not cached as enrollment: the same writer must recheck after correction.
			w.backend.values[key] = { ["4"] = true }
			expect(writer.write(w.job(31, 10, 1))).toBe(true)
			expect(w.backend.values[key]).toEqual({ ["3"] = true, ["4"] = true })
		end
	end)
	it("retains malformed traversal nodes with bounded backoff while healthy siblings repair", function()
		for _, damaged in
			{
				false,
				7,
				"damaged",
				{ ["1"] = false },
				{ ["1"] = {} },
				{ ["1"] = true, unknown = true },
				{ [1] = true },
			}
		do
			local w = setup(1)
			local writer = w.worker()
			expect(writer.write(w.job(31, 31, 1))).toBe(true)
			expect(writer.write(w.job(41, 41, 1))).toBe(true)
			w.h:orderedStore("Leaderboards", "b1").seed({ ["31"] = -1, ["41"] = -1 })
			local key = "Leaderboards/r/000000000000003"
			local original = w.backend.values[key]
			w.backend.values[key] = damaged
			local badReads, roots, failedReads = 0, 0, 0
			local calls = w.calls
			w.calls = function()
				return calls() + failedReads -- include attempts that throw before the memory backend
			end
			local reader = w.worker({
				update = w.backend.update,
				get = function(k)
					if k == key then
						badReads += 1
					elseif k == "Leaderboards/r" then
						roots += 1
						if roots > 1 then
							failedReads += 1
							error("root unavailable after first pass")
						end
					end
					return w.backend.get(k)
				end,
			})
			sweep(w, reader, 8)
			expect(table.concat(w.h:warnings(), "\n")).toContain(
				"malformed directory node 'r/000000000000003'"
			)
			expect(w.backend.values[key]).toEqual(damaged)
			expect(select(2, w.stores.b1.get("41"))).toBe(41)
			expect(select(2, w.stores.b1.get("31"))).toBe(-1)
			-- Consume the now-due retry, then refuse tight-loop retry without a clock advance.
			reader.step()
			local before = badReads
			for _ = 1, 10 do
				reader.step()
			end
			expect(badReads).toBe(before)
			expect(badReads <= 9).toBe(true)
			w.backend.values[key] = original
			-- The root is still unreadable: only the retained failed subtree can recover.
			sweep(w, reader, 8)
			expect(select(2, w.stores.b1.get("31"))).toBe(31)
			expect(w.backend.values[key]).toEqual(original)
		end
	end)
	it(
		"a malformed root stays intact and retries after correction without enrollment or a new worker",
		function()
			local w = setup(1)
			expect(w.worker().write(w.job(31, 31, 1))).toBe(true)
			w.h:orderedStore("Leaderboards", "b1").seed({ ["31"] = -1 })
			local key = "Leaderboards/r"
			local original = w.backend.values[key]
			w.backend.values[key] = false
			local reader = w.worker()
			sweep(w, reader, 3)
			expect(w.backend.values[key]).toBe(false)
			expect(select(2, w.stores.b1.get("31"))).toBe(-1)
			expect(table.concat(w.h:warnings(), "\n")).toContain("malformed directory node 'r'")
			w.backend.values[key] = original
			sweep(w, reader, 8)
			expect(select(2, w.stores.b1.get("31"))).toBe(31)
		end
	)
	it(
		"retries multiple retained failures fairly without starving later healthy directory branches",
		function()
			local w = setup(1)
			local writer = w.worker()
			local originals, reads, numeric = {}, {}, {}
			for digit = 1, 9 do
				local id = digit * 10 + 1
				expect(writer.write(w.job(id, id, 1))).toBe(true)
				local key = "Leaderboards/r/00000000000000" .. digit
				originals[key] = w.backend.values[key]
				w.backend.values[key] = { ["1"] = false }
				numeric[tostring(id)] = -1
			end
			expect(writer.write(w.job(101, 101, 1))).toBe(true)
			numeric["101"] = -1
			w.h:orderedStore("Leaderboards", "b1").seed(numeric)
			local reader = w.worker({
				update = w.backend.update,
				get = function(key)
					reads[key] = (reads[key] or 0) + 1
					return w.backend.get(key)
				end,
			})
			sweep(w, reader, 20)
			expect(select(2, w.stores.b1.get("101"))).toBe(101)
			for key in originals do
				expect(reads[key] >= 2).toBe(true)
				expect(reads[key] <= 20).toBe(true)
				expect(w.backend.values[key]).toEqual({ ["1"] = false })
			end
			local last = "Leaderboards/r/000000000000009"
			w.backend.values[last] = originals[last]
			sweep(w, reader, 20)
			expect(select(2, w.stores.b1.get("91"))).toBe(91)
			expect(select(2, w.stores.b1.get("11"))).toBe(-1)
		end
	)
	it("skips a missing partially enrolled child for this pass without diagnosing corruption", function()
		local w = setup(1)
		expect(w.worker().write(w.job(31, 31, 1))).toBe(true)
		w.h:orderedStore("Leaderboards", "b1").seed({ ["31"] = -1 })
		local key = "Leaderboards/r/000000000000003"
		local original = w.backend.values[key]
		w.backend.values[key] = nil
		local reader = w.worker()
		sweep(w, reader, 8)
		expect(w.backend.values[key]).toBeNil()
		expect(select(2, w.stores.b1.get("31"))).toBe(-1)
		expect(table.concat(w.h:warnings(), "\n")).Not.toContain("malformed")
		w.backend.values[key] = original
		sweep(w, reader, 8)
		expect(select(2, w.stores.b1.get("31"))).toBe(31)
	end)
	it("legacy seed is untimed and only follows successful canonical and ordered reads", function()
		local w = setup(1)
		expect(w.worker().enroll(99)).toBe(true)
		w.h:orderedStore("Leaderboards", "b1").seed({ ["99"] = 50 })
		local fail = true
		local backend = {
			update = w.backend.update,
			get = function(key)
				if fail and key == "Leaderboards/t/99" then
					error("metadata offline")
				end
				return w.backend.get(key)
			end,
		}
		local reader = w.worker(backend)
		sweep(w, reader, 5)
		expect(w.backend.values["Leaderboards/t/99"]).toBeNil()
		fail = false
		sweep(w, reader, 8)
		local pair = w.backend.values["Leaderboards/t/99"].boards.b1
		expect(pair.v).toBe(50)
		expect(pair.at).toBeNil()
		expect(pair.revision).toBeNil()
	end)
	it("canonical-before-index crash is repaired by a fresh empty reader without submit/login", function()
		local w = setup(1)
		local raw = w.h:orderedStore("Leaderboards", "b1")
		local update = raw.update
		raw.update = function(...)
			raw.failNext(3) -- fail the atomic index write, not the prerequisite seed read
			return update(...)
		end
		expect(w.worker().write(w.job(77, 99, 1))).toBe(false)
		raw.update = update
		expect(w.backend.values["Leaderboards/t/77"].boards.b1.v).toBe(99)
		local reader = w.worker()
		sweep(w, reader, 8)
		expect(select(2, w.stores.b1.get("77"))).toBe(99)
	end)
	it("old set index write after newer completion remains discoverable forever", function()
		local w = setup(1, "set")
		local raw = w.h:orderedStore("Leaderboards", "b1")
		local set, pause = raw.set, true
		raw.set = function(...)
			if pause then
				pause = false
				coroutine.yield("old-index")
			end
			return set(...)
		end
		local old = coroutine.create(function()
			w.worker().write(w.job(88, 5, 1))
		end)
		expect(select(2, coroutine.resume(old))).toBe("old-index")
		expect(w.worker().write(w.job(88, 100, 2))).toBe(true)
		assert(coroutine.resume(old), "resume old writer")
		expect(select(2, w.stores.b1.get("88"))).toBe(5)
		local directory = w.backend.values["Leaderboards/r"]
		expect(directory["0"]).toBe(true)
		sweep(w, w.worker(), 12)
		expect(select(2, w.stores.b1.get("88"))).toBe(100)
		expect(w.backend.values["Leaderboards/r"]).toEqual(directory)
	end)
	it("revisits every historical member across slices, including already clean users", function()
		local w = setup(1)
		local writer = w.worker()
		local stale, visits = {}, {}
		for id = 1, 120 do
			expect(writer.write(w.job(id, id, 1))).toBe(true)
			stale[tostring(id)] = -1
			w.h.clock += 61
		end
		w.h:orderedStore("Leaderboards", "b1").seed(stale)
		local reader = w.worker({
			update = w.backend.update,
			get = function(key)
				if string.sub(key, 1, #"Leaderboards/t/") == "Leaderboards/t/" then
					visits[key] = (visits[key] or 0) + 1
				end
				return w.backend.get(key)
			end,
		})
		sweep(w, reader, 120)
		for id = 1, 120 do
			expect(select(2, w.stores.b1.get(tostring(id)))).toBe(id)
			w.h.clock += 61
		end
		local before = table.clone(visits)
		sweep(w, reader, 120)
		for id = 1, 120 do
			local key = "Leaderboards/t/" .. id
			expect(visits[key] > before[key]).toBe(true)
		end
	end)
	it("100 boards resume suboperations across 32-attempt slices and repeated clean sweeps", function()
		local w = setup(100)
		local writer = w.worker()
		for i = 1, 100 do
			expect(writer.write(w.job(9007199254740991, i, i, "b" .. i))).toBe(true)
			w.h.clock += 61
		end
		for i = 1, 100 do
			w.h:orderedStore("Leaderboards", "b" .. i).seed({ ["9007199254740991"] = -1 })
		end
		local reader = w.worker()
		local beforeReads = w.backend.reads
		local beforeCalls = w.calls()
		local beforeWrites = 0
		for i = 1, 100 do
			for _, call in w.h:orderedStore("Leaderboards", "b" .. i).calls do
				if call.op == "update" then
					beforeWrites += 1
				end
			end
		end
		sweep(w, reader, 80)
		local writes, nodes, maxKey = 0, 0, 0
		for i = 1, 100 do
			for _, call in w.h:orderedStore("Leaderboards", "b" .. i).calls do
				if call.op == "update" then
					writes += 1
				end
			end
		end
		for key in w.backend.values do
			maxKey = math.max(maxKey, #key)
			if string.sub(key, 1, #"Leaderboards/r") == "Leaderboards/r" then
				nodes += 1
			end
		end
		print(
			"[repair] 100 boards / 80 slices",
			"underlyingCalls",
			w.calls() - beforeCalls,
			"sharedReads",
			w.backend.reads - beforeReads,
			"indexWrites",
			writes - beforeWrites,
			"directoryNodes",
			nodes,
			"maxFullKey",
			maxKey
		)
		expect(writes - beforeWrites).toBe(100)
		for i = 1, 100 do
			expect(select(2, w.stores["b" .. i].get("9007199254740991"))).toBe(i)
			w.h.clock += 61
		end
		for key in w.backend.values do
			expect(#key <= 50).toBe(true)
		end
		sweep(w, reader, 20)
		for key, value in w.backend.values do
			if string.sub(key, 1, #"Leaderboards/r") == "Leaderboards/r" then
				local count = 0
				for _, edge in value do
					count += 1
					expect(edge).toBe(true)
				end
				expect(count <= 10).toBe(true)
			end
		end
	end)
	it(
		"partial enrollment has no canonical/index effects; sibling paths survive concurrent enrollment",
		function()
			local w = setup(1)
			local updates = 0
			local failing = {
				get = w.backend.get,
				update = function(key, fn)
					updates += 1
					if updates >= 8 then
						error("enrollment offline")
					end
					return w.backend.update(key, fn)
				end,
			}
			expect(w.worker(failing).write(w.job(31, 1, 1))).toBe(false)
			expect(w.backend.values["Leaderboards/t/31"]).toBeNil()
			expect(w.stores.b1.get("31")).toBe(true)
			expect(w.worker().write(w.job(32, 2, 2))).toBe(true)
			expect(w.worker().write(w.job(31, 3, 3))).toBe(true)
			sweep(w, w.worker(), 12)
			expect(select(2, w.stores.b1.get("31"))).toBe(3)
			expect(select(2, w.stores.b1.get("32"))).toBe(2)
		end
	)
end)
