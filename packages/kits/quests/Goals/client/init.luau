--!strict
--[[
	Goals client part (docs/framework/kits/quests.md, Goals "Client part: the pill and the pointer").

	FOUNDATION STUB (v1.8.0): the actions are declared (they fire this module's own Blink events,
	../net.blink -> ./Net.luau, bound by the client runtime as the part's `net`) and every client
	api function exists, answering empty or nil; `registerPicker` stores its function. No UI yet:
	the Goals builder adds the pill ("Goals.goal", topCenter, 3), the world beam, the edge arrow and
	target resolution (./Pill.luau, ./Pointer.luau, ./Resolve.luau, ./EdgeArrow.luau).

	  StudWork.use(Goals).goal() -> GoalView?               from state (nil here)
	  StudWork.use(Goals).pointer() -> { position?, onScreen, distance?, from? }
	  StudWork.use(Goals).onChanged(fn(GoalView?)) -> () -> ()
	  StudWork.use(Goals).registerPicker(name, fn(character) -> (Vector3 | BasePart | Model)?)
	  StudWork.use(Goals).setHidden(hidden)                 fires skipGoals
	  StudWork.use(Goals).actions.skipGoals(hidden) / ackGoal(goalId)
]]

local clientCtx: any = nil -- { name, config, gameConfig } from the client runtime
local pickers: { [string]: (character: any) -> any } = {}

local Goals = {}

function Goals.init(context: any)
	clientCtx = context
end

function Goals.start(_context: any)
	local _ = clientCtx
end

Goals.actions = { "skipGoals", "ackGoal" }

Goals.api = {
	goal = function(): any
		return nil
	end,
	pointer = function(): any
		return { position = nil, onScreen = false, distance = nil, from = nil }
	end,
	onChanged = function(fn: (view: any) -> ()): () -> ()
		assert(type(fn) == "function", "Goals.onChanged(fn): fn must be a function")
		return function() end
	end,
	registerPicker = function(name: string, fn: (character: any) -> any)
		assert(type(name) == "string" and name ~= "", "Goals.registerPicker(name, fn): name must be a string")
		assert(type(fn) == "function", "Goals.registerPicker(name, fn): fn must be a function")
		pickers[name] = fn
	end,
	setHidden = function(hidden: boolean)
		assert(type(hidden) == "boolean", "Goals.setHidden(hidden): hidden must be a boolean")
	end,
}

return Goals
