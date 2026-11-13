--!strict
--[[
	Admin client part (docs/framework/kits/moderation.md "Client part and the panel").

	FOUNDATION SKELETON: the shape is final; the Admin builder fills in the panel bridge.
	The panel's UI code is NOT here: the server clones it into a staff player's PlayerGui only, so a
	non-staff client never receives it. This part only reads extra.staff (set for staff only) and
	opens the delivered panel.

	  StudWork.use(Admin).isStaff() -> boolean
	  StudWork.use(Admin).permissions() -> { string }   (frozen; {} for non-staff)
	  StudWork.use(Admin).role() -> string?
	  StudWork.use(Admin).panel()                       opens the delivered panel; no-op without one
	  StudWork.use(Admin).actions.run / fetch / panelOpen   this module's own Net events (net.blink)

	Server -> client events (Rows, RunResult, Spectate, Announce) are heard in start when the
	generated ./Net.luau is present (none under Lune).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NAME = "Admin"
local EMPTY: { string } = table.freeze({})

local net: any = nil

local function studWork(): any
	return require(ReplicatedStorage:WaitForChild("Framework")) :: any
end

local function staff(): any
	local state = studWork().Client.state()
	if type(state) ~= "table" or type(state.modules) ~= "table" then
		return nil
	end
	local slice = state.modules[NAME]
	local extra = if type(slice) == "table" then slice.extra else nil
	local value = if type(extra) == "table" then extra.staff else nil
	return if type(value) == "table" then value else nil
end

local function listen(eventName: string, fn: (...any) -> ())
	local event = if net ~= nil then net[eventName] else nil
	if event ~= nil and type(event.On) == "function" then
		event.On(fn)
	end
end

local Admin = {}

function Admin.init(_context: any)
	local ok, loaded = pcall(function(): any
		return (require :: any)(script.Net)
	end)
	net = if ok then loaded else nil
end

function Admin.start(_context: any)
	-- builder: Rows / RunResult go to the open panel; Spectate moves the camera; Announce shows a
	-- toast to everyone (a preset key or already-filtered text)
	listen("Rows", function(_tabId: string, _page: number, _json: string) end)
	listen("RunResult", function(_ok: boolean, _key: string) end)
	listen("Spectate", function(_userId: number?) end)
	listen("Announce", function(_text: string) end)
end

-- `run = true`: fire this part's own Net event of the same (PascalCase) name (module-api §19.9)
Admin.actions = { run = true, fetch = true, panelOpen = true }

Admin.api = {
	isStaff = function(): boolean
		return staff() ~= nil
	end,
	permissions = function(): { string }
		local s = staff()
		return if s ~= nil and type(s.permissions) == "table"
			then table.freeze(table.clone(s.permissions))
			else EMPTY
	end,
	role = function(): string?
		local s = staff()
		return if s ~= nil and type(s.role) == "string" then s.role else nil
	end,
	panel = function()
		if staff() == nil then
			return
		end
		-- builder: open the panel delivered into PlayerGui (none delivered: nothing happens)
	end,
}

return Admin
