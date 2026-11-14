--!nocheck
local StudWork = require(script.Parent.Parent.shared)
local Harness = require(script.Parent.harness)
local function boot(hook, options)
	local ref = StudWork.defineModule({
		name = "Transform",
		version = "1.0.0",
		framework = "^1.3.0",
		data = {
			key = "sample",
			version = 3,
			default = { visits = 0, greeting = "default", itemId = "old" },
			migrations = script.Parent.fixtures.greeter_migrations,
			beforeSanitize = hook,
			sanitize = function(s)
				s.sanitized = s.itemId
				return s
			end,
		},
	})
	local c
	local opts = {
		modules = { ref },
		servers = { Transform = {
			init = function(ctx)
				c = ctx
			end,
		} },
		items = { { id = "new", name = "New", rarity = "Common" } },
		itemRenames = { old = "new" },
		serverConfig = { admins = { 987 } },
	}
	for k, v in options or {} do
		opts[k] = v
	end
	return Harness.new(opts), function()
		return c
	end
end
local function oldSave()
	return {
		_framework = { schemaVersion = 2, _owners = {} },
		_versions = { sample = 1 },
		sample = { count = 4, itemId = "old", unknown = "keep" },
	}
end
describe("data.beforeSanitize", function()
	it(
		"sees migrations/defaults and frozen public-only info before old sanitize; reload is idempotent",
		function()
			local calls = 0
			local h, context = boot(function(s, info)
				calls += 1
				expect(s.visits).toBe(4)
				expect(s.greeting).toBe("welcome back")
				expect(table.isfrozen(info)).toBe(true)
				expect(table.isfrozen(info.gameConfig.itemRenames)).toBe(true)
				expect(info.serverConfig).toBeNil()
				expect(info.gameConfig.admins).toBeNil()
				expect(info.gameConfig.gameId).toBe("test-game")
				s.itemId = info.gameConfig.itemRenames[s.itemId] or s.itemId
				return s
			end)
			local p = h:addPlayer({ userId = 1, data = oldSave() })
			expect(p.loaded).toBe(true)
			expect(context().data.get(p).sanitized).toBe("new")
			expect(context().data.get(p).unknown).toBe("keep")
			h:rejoin(p)
			expect(calls).toBe(2)
			expect(context().data.get(p).itemId).toBe("new")
		end
	)
	it("transforms new defaults and preserves unmapped unknown ids", function()
		local h, c = boot(function(s, info)
			s.itemId = info.gameConfig.itemRenames[s.itemId] or s.itemId
			return s
		end)
		local p = h:addPlayer({ userId = 1 })
		expect(c().data.get(p).itemId).toBe("new")
		local save = oldSave()
		save.sample.itemId = "unknown"
		local q = h:addPlayer({ userId = 2, data = save })
		expect(c().data.get(q).itemId).toBe("unknown")
	end)
	it("throw, yield and non-table each abort the whole load and never save", function()
		for _, hook in
			{
				function()
					error("bad transform")
				end,
				function()
					coroutine.yield()
				end,
				function()
					return 1
				end,
			}
		do
			local h = boot(hook)
			local raw = oldSave()
			local p = h:addPlayer({ userId = 1, data = raw })
			expect(p.loaded).toBe(false)
			h:removePlayer(p)
			expect(h:saved(p)).toEqual(raw)
		end
	end)
	it("validates renames even without consumers; allows many-to-one", function()
		local options = { modules = {}, servers = {} }
		local good = boot(function(s)
			return s
		end, options)
		expect(good.runtime.state).toBe("running")
		for _, map in
			{
				1,
				{ [1] = "new" },
				{ old = "" },
				{ old = 1 },
				{ new = "new" },
				{ old = "missing" },
				{ old = "other", other = "new" },
				{ old = "other", other = "old" },
				{ old = "old" },
			}
		do
			options.itemRenames = map
			local accepted = pcall(boot, function(s)
				return s
			end, options)
			expect(accepted).toBe(false)
		end
		options.itemRenames = { first = "new", second = "new" }
		expect(boot(function(s)
			return s
		end, options).runtime.state).toBe("running")
	end)
end)
