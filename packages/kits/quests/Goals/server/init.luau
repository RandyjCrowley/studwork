--!strict
--[[
	Goals: the server part (docs/framework/kits/quests.md, "Goals").

	FOUNDATION STUB (v1.8.0): the final exported shape with the documented refusals. Every api
	function exists and refuses ("disabled" while the flag is off, else "not_loaded"); `setChain`
	and `setNext` store what they are given (setChain validates like the config chain and refuses
	after the first player loaded); the registerSource extension stores entries and errors on
	duplicates and built-in names; boot validation (../shared/Validate) runs in `start` and throws
	every problem together; the lifecycle, tick, signal and console wiring the real part needs is
	in place, calling the empty hooks in "Hooks" below. The Goals builder replaces the hooks and
	the api bodies; the wiring and the shapes stay.

	  api: current, complete, setChain, setNext, skip, signals (GoalChanged, ChainDone)
	  extensions (init only): registerSource(name, spec)
	  actions (net.blink): skipGoals, ackGoal
	  console: goals state [userId] (Studio or admins); goals complete <goalId> [userId],
	           goals reset [userId] (Studio only)

	The module is a factory (`new`) so each harness or server keeps its own state.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Modules = ReplicatedStorage:WaitForChild("Modules")
local Shared = Modules:WaitForChild("Goals"):WaitForChild("shared")
local GoalTypes = require(Shared:WaitForChild("Types"))
local Validate = require(Shared:WaitForChild("Validate"))
local SignalTable = require(script.SignalTable)

local function kit(name: string): any
	return require(Modules:WaitForChild(name):WaitForChild("module")) :: any
end

local Quests = kit("Quests")
local Economy = kit("Economy")
local Inventory = kit("Inventory")
local Rebirth = kit("Rebirth")
local Streak = kit("Streak")

local OPTIONAL: { [string]: any } = {
	Quests = Quests,
	Economy = Economy,
	Inventory = Inventory,
	Rebirth = Rebirth,
	Streak = Streak,
}

-- the signals that can change a check: they only mark the player dirty (one check per tick)
local DIRTY_SIGNALS: { [string]: { string } } = {
	Quests = { "Completed", "Claimed", "Progressed" },
	Economy = { "CurrencyChanged" },
	Inventory = { "ItemAdded", "ItemRemoved" },
	Rebirth = { "Rebirthed" },
	Streak = { "StreakAdvanced" },
}

local SIGNAL_NAMES = { "GoalChanged", "ChainDone" }

local Server = {}

function Server.new(): any
	local ctx: any = nil
	local cfg: any = nil
	local chain: { GoalTypes.Goal } = {}
	local chainVersion = 1
	local byId: { [string]: GoalTypes.Goal } = {}
	local sources: { [string]: GoalTypes.SourceSpec } = {}
	local provider: ((player: any) -> GoalTypes.NextGoal?)? = nil
	local players: { [any]: boolean } = {}
	local anyLoaded = false
	local initDone = false
	local signals: any = SignalTable.new()
	local part: any = {}

	--------------------------------------------------------------------------
	-- Helpers
	--------------------------------------------------------------------------

	local function isOn(): boolean
		if cfg == nil or cfg.flag == nil then
			return true
		end
		local ok, on = pcall(ctx.flags.isOn, cfg.flag)
		return ok and on == true
	end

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
			error(`Goals.{fn}: player must be a Player`, 3)
		end
	end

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

	local function enabledMap(): { [string]: boolean }
		local out: { [string]: boolean } = {}
		for name, ref in OPTIONAL do
			out[name] = ctx.isEnabled(ref)
		end
		return out
	end

	local function validate(list: any): { string }
		local enabled = enabledMap()
		return Validate.check(list, {
			enabled = enabled,
			sources = sources,
			questDef = if enabled.Quests
				then function(id: string): any
					return ctx.deps[Quests].def(id)
				end
				else nil,
		})
	end

	local function useChain(list: { GoalTypes.Goal }, version: number)
		chain = list
		chainVersion = version
		byId = {}
		for _, goal in list do
			byId[goal.id] = goal
		end
	end

	--------------------------------------------------------------------------
	-- Hooks (stubs: the Goals builder fills these in)
	--------------------------------------------------------------------------

	-- first tx on load: drop removed ids, version re-check, returning players start finished
	local function onLoaded(_player: any) end
	local function onRemoving(_player: any) end
	-- 1 s: queued completions written, dirty players checked (once each), next-goal timer wheel, polls
	local function onTick(_dt: number) end
	local function onFlagChanged(_on: boolean) end
	-- a signal that can change a check fired for this player
	local function markDirty(_player: any) end
	-- ackGoal for the current goal (already looked up in the chain)
	local function onAck(_player: any, _goalId: string): boolean
		return false
	end
	-- goals reset (Studio): clear the player's section
	local function reset(_player: any): boolean
		return false
	end

	--------------------------------------------------------------------------
	-- API
	--------------------------------------------------------------------------

	local api: any = {}

	function api.current(player: any): GoalTypes.GoalView?
		needPlayer("current", player)
		return nil
	end

	function api.complete(player: any, goalId: any): (boolean, string?)
		needPlayer("complete", player)
		if type(goalId) ~= "string" then
			error("Goals.complete: goalId must be a string", 2)
		end
		return false, refusal(player) or "not_loaded"
	end

	function api.setChain(list: any, version: any)
		if anyLoaded then
			error("Goals.setChain: call it in start, before any player loads", 2)
		end
		if
			version ~= nil and (type(version) ~= "number" or version < 1 or version ~= math.floor(version))
		then
			error("Goals.setChain(chain, version): version must be an integer >= 1", 2)
		end
		local errors = validate(list)
		if #errors > 0 then
			error("Goals.setChain: invalid chain:\n  - " .. table.concat(errors, "\n  - "), 2)
		end
		useChain(table.clone(list), version or chainVersion)
	end

	function api.setNext(fn: any)
		if type(fn) ~= "function" then
			error("Goals.setNext(fn): fn must be a function (player) -> NextGoal?", 2)
		end
		provider = fn
	end

	function api.skip(player: any, hidden: any): boolean
		needPlayer("skip", player)
		local _ = hidden
		if not cfg.skippable or refusal(player) ~= nil then
			return false
		end
		return false
	end

	api.signals = signals
	part.api = api

	--------------------------------------------------------------------------
	-- Extensions (init only: boot validation runs in start)
	--------------------------------------------------------------------------

	part.extensions = {
		registerSource = function(name: any, spec: any)
			if initDone then
				error("Goals.registerSource: call it during init (boot validation runs in start)", 2)
			end
			if type(name) ~= "string" or name == "" then
				error("Goals.registerSource(name, spec): name must be a non-empty string", 2)
			end
			if Validate.SOURCES[name] ~= nil then
				error(`Goals.registerSource: '{name}' is a built-in source`, 2)
			end
			if sources[name] ~= nil then
				error(`Goals.registerSource: '{name}' is already registered`, 2)
			end
			if type(spec) ~= "table" or type(spec.read) ~= "function" then
				error("Goals.registerSource(name, spec): spec.read must be a function", 2)
			end
			sources[name] = { read = spec.read, changed = spec.changed }
		end,
	}

	--------------------------------------------------------------------------
	-- Actions
	--------------------------------------------------------------------------

	part.actions = {
		skipGoals = {
			limit = { rate = 0.5, burst = 2 },
			handler = function(player: any, hidden: any): any
				if not cfg.skippable or type(hidden) ~= "boolean" then
					return false
				end
				return api.skip(player, hidden)
			end,
		},
		ackGoal = {
			limit = { rate = 1, burst = 3 },
			handler = function(player: any, goalId: any): any
				local goal = if type(goalId) == "string" then byId[goalId] else nil
				if goal == nil or type(goal.check) ~= "table" or goal.check.ack ~= true then
					return false
				end
				if refusal(player) ~= nil then
					return false
				end
				return onAck(player, goal.id)
			end,
		},
	}

	--------------------------------------------------------------------------
	-- Console
	--------------------------------------------------------------------------

	local function registerConsole()
		ctx.console.register("state", function(caller: any, userId: any): string
			if not isAdmin(caller) then
				return "goals state is for Studio or admins"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			local view = api.current(p)
			if view == nil then
				return `goals for {p.UserId}: none shown (chain of {#chain}, flag {if isOn()
					then "on"
					else "off"})`
			end
			return `goals for {p.UserId}: {view.id or "next"} ({view.index}/{view.count}) {view.text}`
		end, "goals state [userId]: a player's current goal (Studio or admins)")
		ctx.console.register("complete", function(_caller: any, goalId: any, userId: any): string
			if not ctx.isStudio then
				return "goals complete is Studio-only"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			local goal = if type(goalId) == "string" then byId[goalId] else nil
			if goal == nil then
				return `unknown goal '{tostring(goalId)}'`
			end
			local ok, why = api.complete(p, goal.id)
			return `{goal.id}: {if ok then "completed" else tostring(why)}`
		end, "goals complete <goalId> [userId]: mark a goal done (Studio)")
		ctx.console.register("reset", function(_caller: any, userId: any): string
			if not ctx.isStudio then
				return "goals reset is Studio-only"
			end
			local p = findPlayer(userId)
			if p == nil then
				return "no loaded player"
			end
			return if reset(p) then "goals reset" else "goals not reset"
		end, "goals reset [userId]: start the chain over (Studio)")
	end

	--------------------------------------------------------------------------
	-- Lifecycle
	--------------------------------------------------------------------------

	function part.init(context: any)
		ctx = context
		cfg = ctx.config
		if cfg.flag ~= nil then
			local ok, err = pcall(ctx.flags.isOn, cfg.flag)
			if not ok then
				error(`[Goals] config.flag: {tostring(err)}`, 0)
			end
		end
		for _, name in SIGNAL_NAMES do
			signals[name] = ctx.signals.new(name)
		end
		registerConsole()
	end

	function part.start(_context: any)
		initDone = true
		local errors = validate(cfg.chain)
		if #errors > 0 then
			error("[Goals] invalid config.Goals:\n  - " .. table.concat(errors, "\n  - "), 0)
		end
		useChain(table.clone(cfg.chain), cfg.chainVersion)

		local enabled = enabledMap()
		for moduleName, names in DIRTY_SIGNALS do
			if enabled[moduleName] then
				local api = ctx.deps[OPTIONAL[moduleName]]
				for _, signalName in names do
					api.signals[signalName]:Connect(function(player: any)
						markDirty(player)
					end)
				end
			end
		end
		for _, spec in sources do
			if spec.changed ~= nil then
				(spec.changed :: any):Connect(function(player: any)
					markDirty(player)
				end)
			end
		end
		if cfg.flag ~= nil then
			ctx.flags.onChanged(cfg.flag, onFlagChanged)
		end
		ctx.data.onLoaded(function(player: any)
			anyLoaded = true
			players[player] = true
			onLoaded(player)
		end)
		ctx.lifecycle.onPlayerRemoving(function(player: any)
			onRemoving(player)
			players[player] = nil
		end)
		ctx.lifecycle.onTick(1, onTick)
		local _ = provider
	end

	return part
end

return Server
