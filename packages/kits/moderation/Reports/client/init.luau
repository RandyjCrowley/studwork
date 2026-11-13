--!strict
--[[
	Reports client part (docs/framework/kits/moderation.md "Reports", "Network and client").

	FOUNDATION SKELETON: the shape is final; the Reports builder fills in the screen.

	  StudWork.use(Reports).open(targetUserId?)    opens the "Report" screen (registered with
	                                                UI.registerScreen at start unless the game
	                                                registered its own): pick a player (in this
	                                                server or recently left), a category, an
	                                                optional note, send
	  StudWork.use(Reports).recent() -> { { userId, name } }   extra.recent (setAll; names only)
	  StudWork.use(Reports).actions.submit(targetUserId, category, note?)   this module's own Net
	                                                event Submit (net.blink)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NAME = "Reports"
local SCREEN = "Report"

local function studWork(): any
	return require(ReplicatedStorage:WaitForChild("Framework")) :: any
end

local function ui(): any
	return require(ReplicatedStorage:WaitForChild("UI")) :: any
end

local function recent(): { any }
	local state = studWork().Client.state()
	if type(state) ~= "table" or type(state.modules) ~= "table" then
		return {}
	end
	local slice = state.modules[NAME]
	local extra = if type(slice) == "table" then slice.extra else nil
	local list = if type(extra) == "table" then extra.recent else nil
	local out = {}
	if type(list) == "table" then
		for _, entry in list do
			if type(entry) == "table" and type(entry.userId) == "number" and type(entry.name) == "string" then
				table.insert(out, { userId = entry.userId, name = entry.name })
			end
		end
	end
	return out
end

local Reports = {}

Reports.SCREEN = SCREEN

function Reports.start(_context: any)
	-- builder: UI.registerScreen(SCREEN, ...) unless the game registered one (UI.screens:get(SCREEN))
end

-- `submit = true`: fire this part's own Net event Submit (module-api §19.9)
Reports.actions = { submit = true }

Reports.api = {
	open = function(targetUserId: number?)
		local UI = ui()
		if UI.screens:get(SCREEN) == nil then
			return -- builder: the screen is registered at start
		end
		UI.open(SCREEN, { targetUserId = targetUserId })
	end,
	recent = recent,
}

return Reports
