--!strict
--[[
	Movement: the server part (docs/framework/kits/carry.md, "Movement"). FOUNDATION STUB: the api table
	and its signals are complete at require time (the framework wraps them before init), but every
	function body except useWorld errors "not built yet" until the Movement builder replaces it.

	A part factory (`new`): each runtime gets its own state. useWorld(world) only stores the adapter
	here, so other builders (and the sims) can call it against this stub.

	  api: startRun, endRun, teleport, exempt, strikes, lastValid, velocity, registerVolume,
	       registerPlatformSource, setSpeedCap, setResponse, useWorld
	  signals: Strike, RunDisqualified, VolumeCrossed (created in init)
	No actions, no client part.
]]

local SignalTable = require(script.SignalTable)

local API_FUNCTIONS = {
	"startRun",
	"endRun",
	"teleport",
	"exempt",
	"strikes",
	"lastValid",
	"velocity",
	"registerVolume",
	"registerPlatformSource",
	"setSpeedCap",
	"setResponse",
}

local SIGNALS = { "Strike", "RunDisqualified", "VolumeCrossed" }

local Server = {}

local function notBuilt(name: string): (...any) -> ...any
	return function()
		error(`Movement.{name}: not built yet`, 2)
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
