--!strict
--[[
	Quests client part (docs/framework/kits/quests.md, "Client part and UI").

	FOUNDATION STUB (v1.8.0): the actions are declared (they fire this module's own Blink events,
	../net.blink -> ./Net.luau, bound by the client runtime as the part's `net`) and every client
	api function exists, answering empty or nil. No UI yet: the Quests client builder adds the
	board screen ("Quests"), the HUD tracker ("Quests.tracker", right, 5) and button
	("Quests.button", right, 4), the toasts and ./State.luau (`read`).

	  StudWork.use(Quests).active() -> { QuestView }        from state + config ({} here)
	  StudWork.use(Quests).board() -> extra.board?          the raw board (nil here)
	  StudWork.use(Quests).onCompleted(fn(questId)) -> () -> ()
	  StudWork.use(Quests).onClaimed(fn(questId)) -> () -> ()
	  StudWork.use(Quests).open(tab?)                       opens the "Quests" screen
	  StudWork.use(Quests).read.<reader>(state)             pure state readers ({} here)
	  StudWork.use(Quests).actions.claimQuest(questId) / rerollQuest(kind, slot) / pinQuest(questId, on) / ackQuest(key)
]]

local clientCtx: any = nil -- { name, config, gameConfig } from the client runtime

local Quests = {}

function Quests.init(context: any)
	clientCtx = context
end

function Quests.start(_context: any)
	local _ = clientCtx
end

Quests.actions = { "claimQuest", "rerollQuest", "pinQuest", "ackQuest" }

Quests.api = {
	active = function(): { any }
		return {}
	end,
	board = function(): any
		return nil
	end,
	onCompleted = function(fn: (questId: string) -> ()): () -> ()
		assert(type(fn) == "function", "Quests.onCompleted(fn): fn must be a function")
		return function() end
	end,
	onClaimed = function(fn: (questId: string) -> ()): () -> ()
		assert(type(fn) == "function", "Quests.onClaimed(fn): fn must be a function")
		return function() end
	end,
	open = function(tab: string?)
		local _ = tab
	end,
	read = table.freeze({}),
}

return Quests
