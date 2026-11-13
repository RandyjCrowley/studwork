--!strict
--[[
	Carry client part (docs/framework/kits/carry.md, "Client"). FOUNDATION STUB: the `api` table and
	the action list are complete at require time; every api function errors "not built yet" until the
	Carry builder replaces it.

	  actions: carryPickUp, carryDrop, carryHandOff (fire the module's own Blink events, ./Net.luau)
	  api (StudWork.use(Carry)): carrying() -> objectId?, stateOf(objectId), onWobble(fn), setControls(on)
]]

local Carry = {}

local function notBuilt(name: string): (...any) -> ...any
	return function()
		error(`Carry.{name}: not built yet`, 2)
	end
end

function Carry.init(_context: any) end

function Carry.start(_context: any) end

Carry.actions = { "carryPickUp", "carryDrop", "carryHandOff" }

Carry.api = {
	carrying = notBuilt("carrying"),
	stateOf = notBuilt("stateOf"),
	onWobble = notBuilt("onWobble"),
	setControls = notBuilt("setControls"),
}

return Carry
