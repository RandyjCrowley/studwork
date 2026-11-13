--!strict
--[[
	Moderation client part (docs/framework/kits/moderation.md "Network and client").

	FOUNDATION SKELETON: the shape is final; the Moderation builder fills in the notice UI.

	  - hears Notice(key, argsJson) (net.blink; server -> this player only) and shows the localized
	    preset (a warning, a mute starting or ending) as a modal or toast
	  - StudWork.use(Moderation).isMuted() -> (boolean, untilTs?)   from extra.muted (own player only)

	No client actions: nothing here can ask the server to moderate anyone.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NAME = "Moderation"

local net: any = nil

local function studWork(): any
	return require(ReplicatedStorage:WaitForChild("Framework")) :: any
end

local function mutedUntil(): number?
	local state = studWork().Client.state()
	if type(state) ~= "table" or type(state.modules) ~= "table" then
		return nil
	end
	local slice = state.modules[NAME]
	local extra = if type(slice) == "table" then slice.extra else nil
	local value = if type(extra) == "table" then extra.muted else nil
	return if type(value) == "number" then value else nil
end

local Moderation = {}

-- builder: show the notice (UI.text(key, decoded args)); a bad argsJson shows the key's text alone
function Moderation.onNotice(_key: string, _argsJson: string) end

function Moderation.init(_context: any)
	local ok, loaded = pcall(function(): any
		return (require :: any)(script.Net)
	end)
	net = if ok then loaded else nil
end

function Moderation.start(_context: any)
	local event = if net ~= nil then net.Notice else nil
	if event ~= nil and type(event.On) == "function" then
		event.On(function(key: string, argsJson: string)
			Moderation.onNotice(key, argsJson)
		end)
	end
end

Moderation.api = {
	isMuted = function(): (boolean, number?)
		local untilTs = mutedUntil()
		if untilTs == nil or untilTs <= os.time() then
			return false, nil
		end
		return true, untilTs
	end,
}

return Moderation
