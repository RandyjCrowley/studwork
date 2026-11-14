--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Shared = require("packages/framework/server/SharedStore.luau")
local Repair = require("packages/kits/engagement/Leaderboards/server/Repair.luau")
local LB = require(RS.Modules.Leaderboards.module)
local function setup(n)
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
		boards[id] = { id = id, mode = "max", order = "desc", minValue = 1 }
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
		w.h:orderedStore("Leaderboards", "b1").failNext(3)
		expect(w.worker().write(w.job(77, 99, 1))).toBe(false)
		expect(w.backend.values["Leaderboards/t/77"].boards.b1.v).toBe(99)
		local reader = w.worker()
		sweep(w, reader, 8)
		expect(select(2, w.stores.b1.get("77"))).toBe(99)
	end)
	it("old numeric write after newer completion remains discoverable forever", function()
		local w = setup(1)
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
				if call.op == "set" then
					beforeWrites += 1
				end
			end
		end
		sweep(w, reader, 80)
		local writes, nodes, maxKey = 0, 0, 0
		for i = 1, 100 do
			for _, call in w.h:orderedStore("Leaderboards", "b" .. i).calls do
				if call.op == "set" then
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
