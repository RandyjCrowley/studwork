--!strict
--[[
	Quests: the server part (docs/framework/kits/quests.md).

	FOUNDATION STUB (v1.8.0): the final exported shape with the documented refusals. Every api
	function exists and refuses ("disabled" while the flag is off, else "not_loaded"); `def` is
	real (Validate.defs); the extensions store their entries and error on duplicates and built-in
	names; boot validation (../shared/Validate) runs in `start` and throws every problem together;
	the lifecycle, tick, signal, event and console wiring the real part needs is in place, calling
	the empty hooks in "Hooks" below. The Quests server builder replaces the hooks and the api
	bodies; the wiring and the shapes stay.

	  api: progress, claim, reroll, active, state, def, grant, pin, signals
	       (Progressed, Completed, Claimed, Rotated)
	  extensions (init only): registerSource(name, spec), registerReward(handler, fn)
	  actions (net.blink): claimQuest, rerollQuest, pinQuest, ackQuest
	  console: quests state [userId] (Studio or admins); quests progress <key> <amount> [userId],
	           quests complete <questId> [userId], quests timeshift <seconds> (Studio only)

	The module is a factory (`new`) so each harness or server keeps its own state.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Modules = ReplicatedStorage:WaitForChild("Modules")
local Shared = Modules:WaitForChild("Quests"):WaitForChild("shared")
local Period = require(Shared:WaitForChild("Period"))
local QuestTypes = require(Shared:WaitForChild("Types"))
local Validate = require(Shared:WaitForChild("Validate"))
local SignalTable = require(script.SignalTable)

local function kit(name: string): any
	return require(Modules:WaitForChild(name):WaitForChild("module")) :: any
end

local Economy = kit("Economy")
local Items = kit("Items")
local Inventory = kit("Inventory")
local Rarity = kit("Rarity")
local Rebirth = kit("Rebirth")
local Streak = kit("Streak")
local Leaderboards = kit("Leaderboards")

-- optional modules by name (Validate's `enabled` map, built-in sources' `needs`)
local OPTIONAL: { [string]: any } = {
	Economy = Economy,
	Items = Items,
	Inventory = Inventory,
	Rarity = Rarity,
	Rebirth = Rebirth,
	Streak = Streak,
	Leaderboards = Leaderboards,
}

-- the dependency signals the built-in sources read (kit-contract.md)
local SOURCE_SIGNALS: { [string]: { string } } = {
	Economy = { "CurrencyChanged" },
	Inventory = { "ItemAdded", "ItemRemoved" },
	Rebirth = { "Rebirthed" },
	Streak = { "StreakAdvanced" },
	Leaderboards = { "BoardRefreshed" },
}

local SIGNAL_NAMES = { "Progressed", "Completed", "Claimed", "Rotated" }

local EMPTY: { any } = table.freeze({})

local Server = {}

function Server.new(): any
	local ctx: any = nil
	local cfg: any = nil
	local defs: { [string]: QuestTypes.Quest } = {}
	local ackKeys: { [string]: boolean } = {}
	local sources: { [string]: QuestTypes.SourceSpec } = {}
	local rewards: { [string]: QuestTypes.RewardFn } = {}
	local players: { [any]: boolean } = {} -- loaded on this server
	local clockShift = 0 -- `quests timeshift` (Studio only, in memory, this server)
	local initDone = false
	local signals: any = SignalTable.new()
	local part: any = {}

	--------------------------------------------------------------------------
	-- Helpers
	--------------------------------------------------------------------------

	-- the module's period clock: the framework clock plus the Studio timeshift
	local function now(): number
		return ctx.now() + clockShift
	end

	local function isOn(): boolean
		if cfg == nil or cfg.flag == nil then
			return true
		end
		local ok, on = pcall(ctx.flags.isOn, cfg.flag)
		return ok and on == true
	end

	-- A live Player is an Instance (type "userdata"); spec players are userdata proxies or tables.
	local function isPlayer(player: any): boolean
		if type(player) ~= "userdata" and type(player) ~= "table" then
			return false
		end
		local ok, userId = pcall(function(): any
			return player.UserId
		end)
		return ok and type(userId) == "number"
	end

	local function needPlayer(fn: string, player: any)
		if not isPlayer(player) then
			error(`Quests.{fn}: player must be a Player`, 3)
		end
	end

	local function needString(fn: string, what: string, value: any)
		if type(value) ~= "string" then
			error(`Quests.{fn}: {what} must be a string`, 3)
		end
	end

	-- the common refusal before anything else: flag off, then not loaded
	local function refusal(player: any): string?
		if not isOn() then
			return "disabled"
		end
		if not players[player] or not ctx.data.isLoaded(player) then
			return "not_loaded"
		end
		return nil
	end

	local function isAdmin(player: any): boolean
		if player == nil or ctx.isStudio then
			return true
		end
		local admins = ctx.serverConfig and ctx.serverConfig.admins
		return type(admins) == "table" and table.find(admins, player.UserId) ~= nil
	end

	local function findPlayer(userId: any): any
		local id = tonumber(userId)
		for p in players do
			if id == nil or p.UserId == id then
				return p
			end
		end
		return nil
	end

	--------------------------------------------------------------------------
	-- Hooks (stubs: the Quests server builder fills these in)
	--------------------------------------------------------------------------

	-- first tx on load: config pruning + the deal (docs: "Save data", "The deal")
	local function onLoaded(_player: any) end
	-- fold pending progress before the final save
	local function onRemoving(_player: any) end
	-- fold every player's pending progress (BindToClose)
	local function onShutdown() end
	-- 1 s: completions folded, staggered folds, rotation (rotatePerTick), live-progress sends, polls
	local function onTick(_dt: number) end
	-- the flag flipped: publish the (empty or full) board
	local function onFlagChanged(_on: boolean) end
	-- framework EventStarted / EventEnded (EventContext: id, startedAt, endsAt)
	local function onEventStarted(_event: any) end
	local function onEventEnded(_event: any) end
	-- a dependency signal a built-in source reads (module name, signal name, the signal's args packed)
	local function onDepSignal(_module: string, _signal: string, _args: { any }) end
	-- a registered value source's `changed` fired for a player
	local function onSourceChanged(_name: string, _player: any) end
	-- ackQuest: complete matching ack objectives of active quests once each (never claims)
	local function onAck(_player: any, _key: string): boolean
		return false
	end

	--------------------------------------------------------------------------
	-- API
	--------------------------------------------------------------------------

	local api: any = {}

	function api.progress(player: any, key: any, amount: any): boolean
		needPlayer("progress", player)
		needString("progress", "key", key)
		if refusal(player) ~= nil then
			return false
		end
		local _ = amount
		return false
	end

	function api.claim(player: any, questId: any): (boolean, string?)
		needPlayer("claim", player)
		needString("claim", "questId", questId)
		return false, refusal(player) or "not_loaded"
	end

	function api.reroll(player: any, kind: any, slot: any): (boolean, string)
		needPlayer("reroll", player)
		local _ = slot
		local why = refusal(player)
		if why ~= nil then
			return false, why
		end
		if kind ~= "daily" and kind ~= "weekly" then
			return false, "bad_kind"
		end
		return false, "not_loaded"
	end

	function api.active(player: any): { QuestTypes.QuestView }
		needPlayer("active", player)
		return EMPTY :: any
	end

	function api.state(player: any, questId: any): QuestTypes.QuestState?
		needPlayer("state", player)
		needString("state", "questId", questId)
		return nil
	end

	function api.def(questId: any): QuestTypes.Quest?
		needString("def", "questId", questId)
		return defs[questId]
	end

	function api.grant(player: any, questId: any): (boolean, string?)
		needPlayer("grant", player)
		needString("grant", "questId", questId)
		return false, refusal(player) or "not_loaded"
	end

	function api.pin(player: any, questId: any, on: any): (boolean, string?)
		needPlayer("pin", player)
		needString("pin", "questId", questId)
		local _ = on
		return false, refusal(player) or "not_loaded"
	end

	api.signals = signals
	part.api = api

	--------------------------------------------------------------------------
	-- Extensions (init only: boot validation runs in start)
	--------------------------------------------------------------------------

	part.extensions = {
		registerSource = function(name: any, spec: any)
			if initDone then
				error("Quests.registerSource: call it during init (boot validation runs in start)", 2)
			end
			if type(name) ~= "string" or name == "" then
				error("Quests.registerSource(name, spec): name must be a non-empty string", 2)
			end
			if Validate.SOURCES[name] ~= nil then
				error(`Quests.registerSource: '{name}' is a built-in source`, 2)
			end
			if sources[name] ~= nil then
				error(`Quests.registerSource: '{name}' is already registered`, 2)
			end
			if type(spec) ~= "table" or type(spec.read) ~= "function" then
				error("Quests.registerSource(name, spec): spec.read must be a function", 2)
			end
			if spec.changed ~= nil then
				local okConnect, connect = pcall(function(): any
					return spec.changed.Connect
				end)
				if not okConnect or connect == nil then
					error("Quests.registerSource: spec.changed must have :Connect(fn)", 2)
				end
			end
			sources[name] = { read = spec.read, changed = spec.changed }
		end,
		registerReward = function(handler: any, fn: any)
			if initDone then
				error("Quests.registerReward: call it during init (boot validation runs in start)", 2)
			end
			if type(handler) ~= "string" or handler == "" then
				error("Quests.registerReward(handler, fn): handler must be a non-empty string", 2)
			end
			if type(fn) ~= "function" then
				error("Quests.registerReward(handler, fn): fn must be a function", 2)
			end
			if rewards[handler] ~= nil then
				error(`Quests.registerReward: '{handler}' is already registered`, 2)
			end
			rewards[handler] = fn
		end,
	}

	--------------------------------------------------------------------------
	-- Actions (client to server; the client's strings never go past the config lookup)
	--------------------------------------------------------------------------

	part.actions = {
		claimQuest = {
			limit = { rate = 2, burst = 4 },
			handler = function(player: any, questId: any): any
				local def = if type(questId) == "string" then defs[questId] else nil
				if def == nil then
					return false, "unknown_quest"
				end
				return api.claim(player, def.id)
			end,
		},
		rerollQuest = {
			limit = { rate = 1, burst = 2 },
			handler = function(player: any, kind: any, slot: any): any
				local which = if kind == "daily" then "daily" elseif kind == "weekly" then "weekly" else nil
				if which == nil then
					return false, "bad_kind"
				end
				local count = cfg[which].count
				if type(slot) ~= "number" or slot ~= math.floor(slot) or slot < 1 or slot > count then
					return false, "bad_slot"
				end
				return api.reroll(player, which, slot)
			end,
		},
		pinQuest = {
			limit = { rate = 2, burst = 4 },
			handler = function(player: any, questId: any, on: any): any
				local def = if type(questId) == "string" then defs[questId] else nil
				if def == nil then
					return false, "unknown_quest"
				end
				return api.pin(player, def.id, on == true)
			end,
		},
		ackQuest = {
			limit = { rate = 1, burst = 3 },
			handler = function(player: any, key: any): any
				if type(key) ~= "string" or not ackKeys[key] or refusal(player) ~= nil then
					return false
				end
				return onAck(player, key)
			end,
		},
	}

	--------------------------------------------------------------------------
	-- Console
	--------------------------------------------------------------------------

	local function registerConsole()
		ctx.console.register("state", function(caller: any, userId: any): string
			if not isAdmin(caller) then
				return "quests state is for Studio or admins"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			local lines = { `quests for {p.UserId} (flag {if isOn() then "on" else "off"}):` }
			for _, view in api.active(p) do
				local parts = {}
				for _, o in view.objectives do
					table.insert(parts, `{o.value}/{o.target}`)
				end
				table.insert(lines, `  {view.id} [{view.kind}] {view.status} {table.concat(parts, " ")}`)
			end
			if #lines == 1 then
				table.insert(lines, "  (none)")
			end
			return table.concat(lines, "\n")
		end, "quests state [userId]: a player's active quests (Studio or admins)")
		ctx.console.register("progress", function(_caller: any, key: any, amount: any, userId: any): string
			if not ctx.isStudio then
				return "quests progress is Studio-only"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			if type(key) ~= "string" then
				return "usage: quests progress <key> <amount> [userId]"
			end
			local moved = api.progress(p, key, tonumber(amount) or 1)
			return `progress {key}: {if moved then "moved" else "nothing matched"}`
		end, "quests progress <key> <amount> [userId]: add to a counter (Studio)")
		ctx.console.register("complete", function(_caller: any, questId: any, userId: any): string
			if not ctx.isStudio then
				return "quests complete is Studio-only"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			local def = if type(questId) == "string" then defs[questId] else nil
			if def == nil then
				return `unknown quest '{tostring(questId)}'`
			end
			local filled = false
			for _, o in def.objectives do
				if o.kind == "counter" and type(o.key) == "string" and type(o.target) == "number" then
					filled = api.progress(p, o.key, o.target) or filled
				end
			end
			return `{def.id}: {if filled then "filled" else "not filled (not active, or no counter objective)"}`
		end, "quests complete <questId> [userId]: fill every objective (Studio)")
		ctx.console.register("timeshift", function(_caller: any, seconds: any): string
			if not ctx.isStudio then
				return "quests timeshift is Studio-only"
			end
			local n = tonumber(seconds)
			if n == nil or n ~= n then
				return "usage: quests timeshift <seconds>"
			end
			clockShift += n
			local day = Period.day(now(), cfg.utcOffsetHours)
			return `quests clock shifted by {clockShift}s on this server (day {day})`
		end, "quests timeshift <seconds>: shift this server's quest clock (Studio)")
	end

	--------------------------------------------------------------------------
	-- Lifecycle
	--------------------------------------------------------------------------

	local function enabledMap(): { [string]: boolean }
		local out: { [string]: boolean } = {}
		for name, ref in OPTIONAL do
			out[name] = ctx.isEnabled(ref)
		end
		return out
	end

	function part.init(context: any)
		ctx = context
		cfg = ctx.config
		if cfg.flag ~= nil then
			local ok, err = pcall(ctx.flags.isOn, cfg.flag)
			if not ok then
				error(`[Quests] config.flag: {tostring(err)}`, 0)
			end
		end
		defs = Validate.defs(cfg)
		for _, def in defs do
			for _, o in def.objectives do
				if type(o) == "table" and o.kind == "ack" and type(o.key) == "string" then
					ackKeys[o.key] = true
				end
			end
		end
		for _, name in SIGNAL_NAMES do
			signals[name] = ctx.signals.new(name)
		end
		registerConsole()
	end

	function part.start(_context: any)
		initDone = true
		local enabled = enabledMap()
		local errors = Validate.check(cfg, {
			enabled = enabled,
			sources = sources,
			rewards = rewards,
			itemKnown = if enabled.Items
				then function(id: string): boolean
					return ctx.deps[Items].get(id) ~= nil
				end
				else nil,
			oddsDetail = if enabled.Rarity
				then function(tableId: string): any
					return ctx.deps[Rarity].getOddsDetail(tableId, nil, 1)
				end
				else nil,
			events = ctx.gameConfig.events or {},
		})
		if #errors > 0 then
			error("[Quests] invalid config.Quests:\n  - " .. table.concat(errors, "\n  - "), 0)
		end

		-- extra.questOdds: the luck-1 odds of every roll reward's table, the same for everyone
		local odds: { [string]: any } = {}
		if enabled.Rarity then
			for _, def in defs do
				for _, r in def.reward do
					if r.kind == "roll" and type(r.table) == "string" and odds[r.table] == nil then
						odds[r.table] = ctx.deps[Rarity].getOddsDetail(r.table, nil, 1)
					end
				end
			end
		end
		ctx.replicate.setAll("questOdds", odds)

		-- dependency signals the built-in sources read (only modules this config references)
		local used: { [string]: boolean } = {}
		for _, def in defs do
			for _, o in def.objectives do
				local builtin = if type(o) == "table" and type(o.source) == "string"
					then Validate.SOURCES[o.source]
					else nil
				if builtin then
					for _, need in builtin.needs do
						used[need] = true
					end
				end
			end
		end
		for moduleName, names in SOURCE_SIGNALS do
			if used[moduleName] and enabled[moduleName] then
				local api = ctx.deps[OPTIONAL[moduleName]]
				for _, signalName in names do
					api.signals[signalName]:Connect(function(...: any)
						onDepSignal(moduleName, signalName, { ... })
					end)
				end
			end
		end
		for name, spec in sources do
			if spec.changed ~= nil then
				(spec.changed :: any):Connect(function(player: any)
					onSourceChanged(name, player)
				end)
			end
		end

		ctx.signals.framework.EventStarted:Connect(onEventStarted)
		ctx.signals.framework.EventEnded:Connect(onEventEnded)
		if cfg.flag ~= nil then
			ctx.flags.onChanged(cfg.flag, onFlagChanged)
		end
		ctx.data.onLoaded(function(player: any)
			players[player] = true
			onLoaded(player)
		end)
		ctx.lifecycle.onPlayerRemoving(function(player: any)
			onRemoving(player)
			players[player] = nil
		end)
		ctx.lifecycle.onShutdown(onShutdown)
		ctx.lifecycle.onTick(1, onTick)
	end

	return part
end

return Server
