--!strict
--[[
	Framework Replication (module-api.md §10), ported from v1.2 core/server/Replication.
	Framework internal; modules see only ctx.replicate (Replication.forModule).

	What the owning client receives (never another player's state):
	  {
	    loaded = true,
	    framework = { paidRandomRestricted, activeEvents, odds, ... },     -- framework services
	    modules = {
	      Economy = { data = { currency = {...} }, extra = { ratePerSec = 12.5 } },
	      ...
	    },
	  }
	  data   the fields in the module's data.replicate list (minus serverOnly) from ITS section,
	         copied (Snapshot.copyShared: wire-safe, reusing the last copy of unchanged subtrees)
	         only when that section's version moved (M2: an unchanged section is the SAME table as last send, so
	         charm-sync's diff skips it; v1.3: so is every unchanged subtree of a changed one);
	  extra  ctx.replicate.set(player, key, value) / setAll(key, value), namespaced to the module.
	ctx.replicate.sent(player, key) -> the value of that key in the state last handed to the
	transport for this player (nil = never sent): StateSync is reliable and ordered, so the client
	has, or is about to apply, exactly that value (v1.2 N4: the luck-disclosure check).

	Transport (opts.makeSync(hooks) -> sync): sync.subscribe(player, state) on StateInit (next flush
	sends a full "init"), sync.set(player, state) on every rebuild, sync.remove(player),
	sync.flush() once per step; the sync calls hooks.sent(player) when a payload left for player.
	Live: charm-sync atoms + Blink StateSync (Platform.luau). Tests: a recording fake.

	Replication.new(opts): opts.modules (boot order refs), opts.data (framework Data),
	opts.isPlayer(player), opts.makeSync(hooks), opts.log(msg).
]]

local Snapshot = require(script.Snapshot)

local Replication = {}

Replication.MAX_KEY_LENGTH = 64

type ModuleSpec = { name: string, key: string, fields: { string } }

type Entry = {
	caches: { [string]: any },
	extra: { [string]: { [string]: any } },
	extraVersions: { [string]: number },
	built: { [string]: { m: any, data: any, shared: number, extra: number } },
	framework: { [string]: any },
	frameworkVersion: number,
	frameworkBuilt: any,
	state: any,
	subscribed: boolean,
	sent: any,
	fullDirty: boolean,
	dirtyModules: { [string]: boolean },
	dirtyData: { [string]: boolean },
	dataRoot: any,
}

local function checkKey(key: any, what: string)
	if type(key) ~= "string" or key == "" or #key > Replication.MAX_KEY_LENGTH then
		error(`{what}: key must be a non-empty string (<= {Replication.MAX_KEY_LENGTH} chars)`, 3)
	end
end

local function wire(value: any): any
	return if type(value) == "table" then Snapshot.copy(value) else value
end

function Replication.new(opts: any): any
	local data = opts.data
	local isPlayer: (any) -> boolean = opts.isPlayer
	local specs: { [string]: ModuleSpec } = {}
	local moduleNames: { [string]: boolean } = {}
	local sectionModules: { [string]: string } = {}
	for _, ref in opts.modules do
		local d = ref.data
		if d and type(d.replicate) == "table" and #d.replicate > 0 then
			local serverOnly: { [string]: boolean } = {}
			for _, f in d.serverOnly or {} do
				serverOnly[f] = true
			end
			local fields = {}
			for _, f in d.replicate do
				if not serverOnly[f] then
					table.insert(fields, f)
				end
			end
			specs[ref.name] = { name = ref.name, key = d.key, fields = fields }
			moduleNames[ref.name] = true
			sectionModules[d.key] = ref.name
		end
	end

	local entries: { [any]: Entry } = {}
	local sharedModule: { [string]: { [string]: any } } = {}
	local sharedVersions: { [string]: number } = {}
	local sharedFramework: { [string]: any } = { paidRandomRestricted = true, activeEvents = {} }
	local sharedFrameworkVersion = 0
	local dirty: { [any]: boolean } = {}
	local needsFlush = false

	local r: any = {}

	local sync = opts.makeSync({
		sent = function(player: any)
			local entry = entries[player]
			if entry ~= nil and entry.subscribed then
				entry.sent = entry.state
			end
		end,
	})

	local function entryFor(player: any): Entry?
		local entry = entries[player]
		if entry == nil then
			if not isPlayer(player) then
				return nil
			end
			entry = {
				caches = {},
				extra = {},
				extraVersions = {},
				built = {},
				framework = {},
				frameworkVersion = 0,
				frameworkBuilt = nil,
				state = nil,
				subscribed = false,
				sent = nil,
				fullDirty = true,
				dirtyModules = {},
				dirtyData = {},
				dataRoot = nil,
			}
			entries[player] = entry
		end
		return entry
	end

	-- One module's part of the state. A module whose data copy, shared extra and per-player extra
	-- are all unchanged keeps the SAME table as last time, so charm-sync's diff skips it (no
	-- per-tick churn per module). `d` is the data copy, or false when there is none.
	local function moduleState(entry: Entry, name: string, d: any): any
		local sharedVersion = sharedVersions[name] or 0
		local extraVersion = entry.extraVersions[name] or 0
		local last = entry.built[name]
		if last ~= nil and last.data == d and last.shared == sharedVersion and last.extra == extraVersion then
			return last.m
		end
		local m: { [string]: any } = {}
		if d then
			m.data = d
		end
		local shared = sharedModule[name]
		local extra = entry.extra[name]
		if last ~= nil and last.shared == sharedVersion and last.extra == extraVersion then
			m.extra = last.m.extra
		elseif shared ~= nil or extra ~= nil then
			local merged = if shared ~= nil then table.clone(shared) else {}
			if extra ~= nil then
				for k, v in extra do
					merged[k] = v
				end
			end
			m.extra = merged
		end
		if last == nil then
			entry.built[name] = { m = m, data = d, shared = sharedVersion, extra = extraVersion }
		else
			last.m = m
			last.data = d
			last.shared = sharedVersion
			last.extra = extraVersion
		end
		return m
	end

	local function build(player: any, entry: Entry): any
		local source, versions: any = nil, nil
		local loaded: boolean
		if data.replicationSource then
			source, versions = data.replicationSource(player)
			loaded = source ~= nil
		else
			loaded = data.isLoaded(player)
		end
		local frameworkBuilt = entry.frameworkBuilt
		if
			frameworkBuilt == nil
			or frameworkBuilt.shared ~= sharedFrameworkVersion
			or frameworkBuilt.mine ~= entry.frameworkVersion
		then
			local fw = table.clone(sharedFramework)
			for k, v in entry.framework do
				fw[k] = v
			end
			frameworkBuilt = { shared = sharedFrameworkVersion, mine = entry.frameworkVersion, value = fw }
			entry.frameworkBuilt = frameworkBuilt
		end
		local fw = frameworkBuilt.value
		local previous = entry.state
		local full = entry.fullDirty
			or previous == nil
			or previous.loaded ~= loaded
			or entry.dataRoot ~= source
		local modules: { [string]: any } = if previous then previous.modules else {}
		local owned = previous == nil
		local function put(name: string, value: any)
			if modules[name] ~= value then
				if not owned then
					modules = table.clone(modules)
					owned = true
				end
				modules[name] = value
			end
		end
		local candidates: { [string]: boolean } = if full then moduleNames else entry.dirtyModules
		for name in candidates do
			local spec = specs[name]
			if spec == nil and sharedModule[name] == nil and entry.extra[name] == nil then
				continue
			end
			local d: any = false -- false: the module has a replicated section but no data yet
			if spec ~= nil and loaded then
				local cached = entry.caches[name]
				if not full and not entry.dirtyData[spec.key] and cached ~= nil then
					d = cached.data
				else
					local version = if versions
						then versions[spec.key] or 0
						else data.sectionVersion(player, spec.key)
					local cache = entry.caches[spec.name]
					if
						cache == nil
						or cache.version ~= version
						or (source ~= nil and cache.root ~= source)
					then
						local view = if source then source[spec.key] else data.view(player, spec.key)
						local picked: { [string]: any } = if cache then cache.data else {}
						local pickedOwned = cache == nil
						for _, f in spec.fields do
							local value = if type(view) == "table" then view[f] else nil
							local copied = if source ~= nil
								then Snapshot.copyCommitted(
									value,
									if cache then cache.view[f] else nil,
									if cache then cache.data[f] else nil
								)
								elseif cache and type(cache.view) == "table" then Snapshot.copyShared(
									value,
									cache.view[f],
									cache.data[f]
								)
								else Snapshot.copy(value)
							if picked[f] ~= copied then
								if not pickedOwned then
									picked = table.clone(picked)
									pickedOwned = true
								end
								picked[f] = copied
							end
						end
						if cache == nil then
							cache = { version = version, data = picked, view = view, root = source }
							entry.caches[spec.name] = cache
						else
							cache.version, cache.data, cache.view, cache.root = version, picked, view, source
						end
					end
					d = cache.data
				end
			end
			put(name, moduleState(entry, name, d))
		end
		entry.fullDirty = false
		entry.dataRoot = source
		table.clear(entry.dirtyModules)
		table.clear(entry.dirtyData)
		if
			previous ~= nil
			and previous.modules == modules
			and previous.loaded == loaded
			and previous.framework == fw
		then
			return previous
		end
		return { loaded = loaded, framework = fw, modules = modules }
	end

	local function rebuild(player: any)
		local entry = entryFor(player)
		if entry == nil then
			return
		end
		entry.state = build(player, entry)
		if entry.subscribed then
			sync.set(player, entry.state)
			needsFlush = true
		end
	end

	-- Full invalidation remains available for lifecycle changes and older injected providers.
	function r.markDirty(player: any)
		local entry = entryFor(player)
		if entry then
			entry.fullDirty = true
			dirty[player] = true
		end
	end

	local function markModule(player: any, entry: Entry, name: string)
		entry.dirtyModules[name] = true
		moduleNames[name] = true
		dirty[player] = true
	end

	-- Internal Data hint: keys, never the mutable working sections. A nil hint denotes load
	-- or replacement and must invalidate everything. Multiple commits accumulate until flush.
	function r.markDataDirty(player: any, keys: { [string]: boolean }?)
		if keys == nil then
			r.markDirty(player)
			return
		end
		local entry = entryFor(player)
		if entry == nil then
			return
		end
		for key in keys do
			local name = sectionModules[key]
			if name then
				entry.dirtyData[key] = true
				markModule(player, entry, name)
			end
		end
	end

	local function markAll(name: string?)
		if name then
			moduleNames[name] = true -- setAll may run before the first player joins
		end
		for player, entry in entries do
			if name then
				markModule(player, entry, name)
			else
				dirty[player] = true -- framework-only change; module caches stay valid
			end
		end
	end

	-- StateInit: (re)subscribe -> the next flush sends a full snapshot.
	function r.subscribe(player: any)
		local entry = entryFor(player)
		if entry == nil then
			return
		end
		entry.fullDirty = true
		entry.state = build(player, entry)
		sync.subscribe(player, entry.state)
		entry.subscribed = true
		dirty[player] = nil
		needsFlush = true
	end

	function r.remove(player: any)
		if entries[player] ~= nil then
			sync.remove(player)
		end
		entries[player] = nil
		dirty[player] = nil
	end

	function r.step()
		if next(dirty) ~= nil then
			local batch = dirty
			dirty = {}
			for player in batch do
				if isPlayer(player) then
					rebuild(player)
				end
			end
		end
		if needsFlush then
			needsFlush = false
			sync.flush()
		end
	end

	function r.peek(player: any): any
		local entry = entries[player]
		return if entry then entry.state else nil
	end

	-- Framework-level fields (framework services only).
	function r.setFramework(player: any, key: string, value: any)
		local entry = entryFor(player)
		if entry == nil then
			return
		end
		entry.framework[key] = wire(value)
		entry.frameworkVersion += 1
		dirty[player] = true
	end

	function r.setFrameworkAll(key: string, value: any)
		sharedFramework[key] = wire(value)
		sharedFrameworkVersion += 1
		markAll()
	end

	function r.peekFramework(player: any, key: string): any
		local entry = entries[player]
		local v = if entry then entry.framework[key] else nil
		if v == nil then
			v = sharedFramework[key]
		end
		return v
	end

	function r.sentFramework(player: any, key: string): any
		local entry = entries[player]
		if entry == nil or not entry.subscribed or entry.sent == nil then
			return nil
		end
		return entry.sent.framework[key]
	end

	-- ctx.replicate for one module.
	function r.forModule(name: string): any
		return table.freeze({
			set = function(player: any, key: string, value: any)
				checkKey(key, "ctx.replicate.set")
				if typeof(player) ~= "Instance" and type(player) ~= "table" then
					return
				end
				local entry = entryFor(player)
				if entry == nil then
					return
				end
				local mine = entry.extra[name]
				if mine == nil then
					mine = {}
					entry.extra[name] = mine
				end
				if mine[key] ~= value or type(value) == "table" then
					mine[key] = wire(value)
					entry.extraVersions[name] = (entry.extraVersions[name] or 0) + 1
					markModule(player, entry, name)
				end
			end,
			setAll = function(key: string, value: any)
				checkKey(key, "ctx.replicate.setAll")
				local mine = sharedModule[name]
				if mine == nil then
					mine = {}
					sharedModule[name] = mine
				end
				mine[key] = wire(value)
				sharedVersions[name] = (sharedVersions[name] or 0) + 1
				markAll(name)
			end,
			sent = function(player: any, key: string): any
				local entry = entries[player]
				if entry == nil or not entry.subscribed or entry.sent == nil then
					return nil
				end
				local m = entry.sent.modules[name]
				local extra = m and m.extra
				return if extra then extra[key] else nil
			end,
		})
	end

	return r
end

return Replication
