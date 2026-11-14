--!nocheck
local RS = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local Shared = require("packages/framework/server/SharedStore.luau")
local Repair = require("packages/kits/engagement/Leaderboards/server/Repair.luau")
local Legacy = require("packages/kits/engagement/tests/fixtures/LegacyServer.luau")
local LB = require(RS.Modules.Leaderboards.module)
local function boot(store, mode, order, old)
	store.sharedBackend = store.sharedBackend or Shared.memory()
	local ctx
	local part = if old then Legacy.new() else Loader.defaultLoadServer(LB, nil, { bindNet = false })
	local init = part.init
	part.init = function(c)
		ctx = table.clone(c)
		ctx.data = table.clone(c.data)
		ctx.data.shared = table.clone(
			Shared.new({ backend = store.sharedBackend, wait = function() end }).forModule("Leaderboards")
		)
		return init(ctx)
	end
	local h = Harness.new({
		modules = { LB },
		store = store,
		servers = { Leaderboards = part },
		startTime = 1700049600,
		config = {
			Leaderboards = {
				boards = {
					score = {
						mode = mode,
						order = order,
						tieBreak = if old then "userId" else "earliest",
						minValue = 1,
					},
				},
				refreshSeconds = 1,
				writeSeconds = 1,
			},
		},
		storeBudgets = { memoryUnits = { base = 1000000, perPlayer = 0 } },
	})
	h.shared = ctx.data.shared
	return h, ctx
end
local function record(h)
	return select(2, h.shared.get("t/9")).boards.score
end
local boundaries = {
	"get-before",
	"get-after",
	"canonical-before",
	"canonical-after",
	"index-before",
	"index-after",
	"fold-before",
	"fold-after",
}
local function hook(target, method, label, boundary, fire, filter)
	local original = target[method]
	target[method] = function(...)
		if filter and not filter({ ... }) then
			return original(...)
		end
		if boundary == label .. "-before" then
			fire()
		end
		local a, b = original(...)
		if boundary == label .. "-after" then
			fire()
		end
		return a, b
	end
end

describe("numeric coexistence permanent repair with actual previous-release public writer", function()
	for _, mode in { "max", "sum" } do
		for _, order in { "asc", "desc" } do
			for _, boundary in boundaries do
				it(
					mode .. "/" .. order .. " refresh-only repair preserves the old writer at " .. boundary,
					function()
						local store = Harness.memoryStore()
						local old = boot(store, mode, order, true)
						local new, ctx = boot(store, mode, order, false)
						local p, q = new:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
						expect(new:use(LB).submit(p, "score", 100)).toBe(true)
						new:tick(3)
						local raw = new:orderedStore("Leaderboards", "score")
						local lowerWins = mode == "max" and order == "asc"
						local winner = if lowerWins then 20 else 200
						-- A partial/stale index requires repair, with no new submission or login.
						raw.seed({ ["9"] = if lowerWins then 150 else 50 })
						local fired = false
						local function interleave()
							if fired then
								return
							end
							fired = true
							expect(old:use(LB).submit(q, "score", winner)).toBe(true)
							old:tick(3)
							expect(raw.get("9")).toBe(winner)
						end
						hook(raw, "get", "get", boundary, interleave)
						hook(raw, "update", "index", boundary, interleave)
						hook(ctx.data.shared, "get", "canonical", boundary, interleave, function(args)
							return args[1] == "t/9"
						end)
						hook(ctx.data.shared, "update", "fold", boundary, interleave, function(args)
							return args[1] == "t/9"
						end)
						new:tick(60)
						expect(fired).toBe(true)
						expect(raw.get("9")).toBe(winner)
						expect(record(new)).toEqual({ v = winner })
					end
				)
			end
		end
	end
end)

describe("numeric coexistence repair-only initial seeding", function()
	for _, mode in { "max", "sum" } do
		for _, order in { "asc", "desc" } do
			for _, boundary in { "get-before", "get-after", "canonical-before", "canonical-after" } do
				it(mode .. "/" .. order .. " first background seed at " .. boundary, function()
					local store = Harness.memoryStore()
					local old = boot(store, mode, order, true)
					local q = old:addPlayer({ userId = 9 })
					expect(old:use(LB).submit(q, "score", 100)).toBe(true)
					old:tick(3)
					local new, ctx = boot(store, mode, order, false)
					-- Model a member enrolled before a crashed canonical write. The consumer has
					-- no players or new submissions; its real ticker must discover and seed it.
					expect(Repair.new(ctx, {}, {}, function() end).enroll(9)).toBe(true)
					local raw = new:orderedStore("Leaderboards", "score")
					local winner = if mode == "max" and order == "asc" then 20 else 200
					local fired = false
					local function fire()
						if fired then
							return
						end
						fired = true
						expect(old:use(LB).submit(q, "score", if mode == "sum" then 100 else winner)).toBe(
							true
						)
						old:tick(3)
						expect(raw.get("9")).toBe(winner)
					end
					hook(raw, "get", "get", boundary, fire)
					hook(ctx.data.shared, "update", "canonical", boundary, fire, function(args)
						return args[1] == "t/9"
					end)
					new:tick(60)
					expect(fired).toBe(true)
					expect(raw.get("9")).toBe(winner)
					expect(record(new)).toEqual({ v = winner })
				end)
			end
		end
	end
end)

describe("numeric coexistence provenance and partial acknowledgements", function()
	it("a better modern first submission still imports a later actual legacy winner", function()
		for _, boundary in boundaries do
			local store = Harness.memoryStore()
			local old = boot(store, "max", "desc", true)
			local new, ctx = boot(store, "max", "desc", false)
			local p, q = new:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
			local raw = new:orderedStore("Leaderboards", "score")
			raw.seed({ ["9"] = 100 })
			local fired, count = false, 0
			local function fire()
				if fired then
					return
				end
				fired = true
				expect(old:use(LB).submit(q, "score", 200)).toBe(true)
				old:tick(3)
				expect(raw.get("9")).toBe(200)
			end
			hook(raw, "get", "get", boundary, fire)
			hook(raw, "update", "index", boundary, fire)
			local update = ctx.data.shared.update
			ctx.data.shared.update = function(key, ...)
				if key ~= "t/9" then
					return update(key, ...)
				end
				count += 1
				local label = if count == 1 then "canonical" else "fold"
				if boundary == label .. "-before" then
					fire()
				end
				local a, b = update(key, ...)
				if boundary == label .. "-after" then
					fire()
				end
				return a, b
			end
			expect(new:use(LB).submit(p, "score", 150)).toBe(true)
			new:tick(60)
			expect(fired).toBe(true)
			expect(raw.get("9")).toBe(200)
			expect(record(new)).toEqual({ v = 200 })
		end
	end)
	for _, stage in { "index-before", "index-after", "fold-before", "fold-after" } do
		it(
			stage .. " failure retains the acknowledged legacy winner for a fresh refresh-only runtime",
			function()
				local store = Harness.memoryStore()
				local old = boot(store, "max", "desc", true)
				local new, ctx = boot(store, "max", "desc", false)
				local p, q = new:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
				local raw = new:orderedStore("Leaderboards", "score")
				raw.seed({ ["9"] = 100 })
				local update, count, fired = ctx.data.shared.update, 0, false
				ctx.data.shared.update = function(key, ...)
					if key == "t/9" then
						count += 1
					end
					if key == "t/9" and count > 1 and string.sub(stage, 1, 4) == "fold" then
						fired = true
						if stage == "fold-after" then
							update(key, ...)
						end
						error("injected fold acknowledgement failure")
					end
					return update(key, ...)
				end
				local numeric, legacyWriting = raw.update, false
				raw.update = function(...)
					if legacyWriting then
						return numeric(...)
					end
					if not fired then
						fired = true
						expect(old:use(LB).submit(q, "score", 200)).toBe(true)
						legacyWriting = true
						old:tick(3)
						legacyWriting = false
					end
					if string.sub(stage, 1, 5) == "index" then
						if stage == "index-after" then
							numeric(...)
						end
						error("injected numeric acknowledgement failure")
					end
					return numeric(...)
				end
				expect(new:use(LB).submit(p, "score", 20)).toBe(true)
				new:tick(3)
				expect(fired).toBe(true)
				expect(new.runtime.data.view(p, "leaderboards").dirty.score).toBe(true)
				expect(raw.get("9")).toBe(200)
				raw.update = numeric
				-- No further ticks/submits from the failed producer. Membership survives the crash.
				local fresh = boot(store, "max", "desc", false)
				fresh:tick(60)
				expect(raw.get("9")).toBe(200)
				expect(record(fresh)).toEqual({ v = 200 })
			end
		)
	end
	it("replayed numeric callbacks fold the returned winner, not a discarded first callback", function()
		local store = Harness.memoryStore()
		local old = boot(store, "max", "desc", true)
		local new = boot(store, "max", "desc", false)
		local p, q = new:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
		local raw = new:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 100 })
		local update, replayed = raw.update, false
		raw.update = function(key, fn)
			if not replayed then
				replayed = true
				expect(fn(raw.get(key))).toBe(100) -- discarded conflict attempt
				expect(old:use(LB).submit(q, "score", 200)).toBe(true)
				old:tick(3)
			end
			return update(key, fn)
		end
		expect(new:use(LB).submit(p, "score", 20)).toBe(true)
		new:tick(3)
		expect(replayed).toBe(true)
		expect(raw.get("9")).toBe(200)
		expect(record(new)).toEqual({ v = 200 })
	end)
	it("a newer canonical pair installed before legacy fold keeps its whole time/revision", function()
		local store = Harness.memoryStore()
		local a, ctx = boot(store, "max", "desc", false)
		local b = boot(store, "max", "desc", false)
		local old = boot(store, "max", "desc", true)
		local p, q, r =
			a:addPlayer({ userId = 9 }), b:addPlayer({ userId = 9 }), old:addPlayer({ userId = 9 })
		local raw = a:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 100 })
		local update, count, installed = ctx.data.shared.update, 0, false
		ctx.data.shared.update = function(key, ...)
			if key == "t/9" then
				count += 1
				if count == 2 then
					installed = true
					expect(b:use(LB).submit(q, "score", 300)).toBe(true)
					b:tick(3)
				end
			end
			return update(key, ...)
		end
		local numeric, fired = raw.update, false
		raw.update = function(...)
			if not fired then
				fired = true
				expect(old:use(LB).submit(r, "score", 200)).toBe(true)
				old:tick(3)
			end
			return numeric(...)
		end
		expect(a:use(LB).submit(p, "score", 20)).toBe(true)
		a:tick(60)
		expect(installed).toBe(true)
		expect(raw.get("9")).toBe(300)
		expect(record(a)).toEqual(b.runtime.data.view(q, "leaderboards").achievements.score)
	end)
	it("a changed monotone rule does not import the previous rule's numeric index", function()
		local store = Harness.memoryStore()
		local first = boot(store, "max", "desc", false)
		local p = first:addPlayer({ userId = 9 })
		expect(first:use(LB).submit(p, "score", 100)).toBe(true)
		first:tick(3)
		local pair = record(first)
		local raw = first:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 20 })
		local changed = boot(store, "max", "asc", false)
		changed:tick(60)
		expect(record(changed)).toEqual(pair)
		expect(raw.get("9")).toBe(100)
	end)
	it("an ineligible numeric index cannot become an ascending canonical winner", function()
		local store = Harness.memoryStore()
		local h = boot(store, "max", "asc", false)
		local p = h:addPlayer({ userId = 9 })
		expect(h:use(LB).submit(p, "score", 100)).toBe(true)
		h:tick(3)
		local pair = record(h)
		local raw = h:orderedStore("Leaderboards", "score")
		raw.seed({ ["9"] = 0 })
		h:tick(60)
		expect(record(h)).toEqual(pair)
		expect(raw.get("9")).toBe(100)
	end)
	it("equal acknowledgements retain timed metadata; a strict modern improvement retimes once", function()
		local h = boot(Harness.memoryStore(), "max", "desc", false)
		local p = h:addPlayer({ userId = 9 })
		expect(h:use(LB).submit(p, "score", 100)).toBe(true)
		local first = h.runtime.data.view(p, "leaderboards").achievements.score
		h:tick(60)
		expect(record(h)).toEqual(first)
		expect(h:use(LB).submit(p, "score", 100)).toBe(true)
		h:tick(3)
		expect(record(h)).toEqual(first)
		expect(h:use(LB).submit(p, "score", 200)).toBe(true)
		local nextPair = h.runtime.data.view(p, "leaderboards").achievements.score
		h:tick(60)
		expect(record(h)).toEqual(nextPair)
		expect(nextPair.at > first.at).toBe(true)
	end)
	for _, mode in { "max", "sum", "set" } do
		it(mode .. " unqualified canonical authority rejects a stale unversioned seed", function()
			local h, ctx = boot(Harness.memoryStore(), mode, "desc", false)
			local raw = h:orderedStore("Leaderboards", "score")
			raw.seed({ ["9"] = 1000 })
			local winner =
				{ v = 100, at = 1, revision = { observedAt = 1, serverNonce = "fixture", sequence = 1 } }
			h.shared.update("t/9", function()
				return { boards = { score = winner } }
			end)
			local p = h:addPlayer({ userId = 9 })
			-- A legacy save retry must not grant the numeric index a set revision.
			ctx.data.update(p, function(section)
				section.values.score = 20
				section.dirty.score = true
			end)
			h:tick(60)
			expect(record(h)).toEqual(winner)
			expect(raw.get("9")).toBe(100)
		end)
	end
end)
