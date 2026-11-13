--!strict
--[[
	Carry: the server part (docs/framework/kits/carry.md, "Carry"). FOUNDATION STUB: the api table, its
	signals and the actions are complete at require time (the framework wraps them before init), but
	every function body except useWorld errors "not built yet" until the Carry builder replaces it.

	A part factory (`new`): each runtime gets its own state, so specs and the multi-server sim never
	share an adapter. useWorld(world) only stores the adapter here, so other builders (and the sims)
	can call it against this stub; the real part swaps the adapter and clears all object baselines.

	  api: registerCarriable, setDropRule, pickUp, drop, handOff, releasePlayer, reportHazard, reset,
	       holders, isCarrying, objectOf, stateOf, useWorld
	  signals: PickedUp, Dropped, HandedOff, Delivered, Returned (created in init)
	  actions (net.blink): carryPickUp(objectId), carryDrop(objectId), carryHandOff(objectId, toUserId)
]]

local SignalTable = require(script.SignalTable)

local ACTION_LIMITS: { [string]: { rate: number, burst: number } } = {
	carryPickUp = { rate = 4, burst = 6 },
	carryDrop = { rate = 4, burst = 6 },
	carryHandOff = { rate = 2, burst = 4 },
}

local API_FUNCTIONS = {
	"registerCarriable",
	"setDropRule",
	"pickUp",
	"drop",
	"handOff",
	"releasePlayer",
	"reportHazard",
	"reset",
	"holders",
	"isCarrying",
	"objectOf",
	"stateOf",
}

local SIGNALS = { "PickedUp", "Dropped", "HandedOff", "Delivered", "Returned" }

local Server = {}

local function notBuilt(name: string): (...any) -> ...any
	return function()
		error(`Carry.{name}: not built yet`, 2)
	end
end

function Server.new(): any
	local part: any = {}
	local world: any = nil
	local signals: any = SignalTable.new()

	local api: any = {}
	for _, name in API_FUNCTIONS do
		api[name] = notBuilt(name)
	end
	function api.useWorld(w: any)
		world = w
	end
	api.signals = signals
	part.api = api

	local actions: { [string]: any } = {}
	for name, limit in ACTION_LIMITS do
		actions[name] = { limit = limit, handler = notBuilt(name) }
	end
	part.actions = actions

	function part.init(ctx: any)
		for _, name in SIGNALS do
			signals[name] = ctx.signals.new(name)
		end
	end

	function part.start(_ctx: any)
		-- the stub idles: no world is read until the real part exists
		local _ = world
	end

	return part
end

return Server
