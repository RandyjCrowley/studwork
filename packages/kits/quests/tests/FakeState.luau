--!nocheck
--[[
	A fake replicated client state for the quests kit's client specs (Lune only).

	  local FakeState = require("packages/kits/quests/tests/FakeState.luau")
	  local fs = FakeState.new({ loaded = true })   -- a real Charm atom holding { loaded, framework, modules }
	  fs:board(board)          state.modules.Quests.extra.board = board (a new state table, so Charm sees it)
	  fs:prog(prog)            state.modules.Quests.extra.prog
	  fs:odds(odds)            state.modules.Quests.extra.questOdds
	  fs:goal(wire)            state.modules.Goals.extra.goal
	  fs:extra(module, key, v) any other extra key; fs:set(fn(state) -> state?) for anything else
	  fs.atom()                the raw state (what StudWork.Client.state() returns)
	  fs:start(opts?) -> rt    boots the client runtime (Runtime.start) with this state:
	      opts.modules (default { Quests, Goals }), opts.config ({ Quests = ..., Goals = ... }),
	      opts.gameConfig (extra GameConfig keys), opts.ui (default: StudWork.Client = { state = atom }),
	      opts.isStudio. Each client part gets a fake `net`: one recording event per declared action
	      (PascalCase), so `StudWork.use(Quests).actions.claimQuest("x")` lands in fs.fired.
	  fs.fired                 { { event = "ClaimQuest", args = { ... } } } in order
	  fs:stop()                detaches the runtime (Boot.attach(nil)); call it in afterEach
	  FakeState.makeBoard(opts?)  a well-formed extra.board: { day?, week?, list, waiting, pins }
	  FakeState.makeGoal(opts?)   a well-formed extra.goal wire table
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Charm = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Charm"))
local Boot = require(ReplicatedStorage:WaitForChild("FrameworkClient"):WaitForChild("Boot"))
local Runtime = require(ReplicatedStorage:WaitForChild("FrameworkClient"):WaitForChild("Runtime"))
local Modules = ReplicatedStorage:WaitForChild("Modules")

local Quests = require(Modules:WaitForChild("Quests"):WaitForChild("module"))
local Goals = require(Modules:WaitForChild("Goals"):WaitForChild("module"))

local FakeState = {}
FakeState.__index = FakeState

local function pascal(name: string): string
	return string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
end

-- a fresh copy of the path state.modules[module].extra, the rest shared (immutable update)
local function withExtra(state, module: string, key: string, value)
	local out = table.clone(state)
	out.modules = table.clone(state.modules or {})
	local slice = table.clone(out.modules[module] or { data = {}, extra = {} })
	slice.extra = table.clone(slice.extra or {})
	slice.extra[key] = value
	out.modules[module] = slice
	return out
end

function FakeState.new(opts: { [string]: any }?)
	local o = opts or {}
	local initial = {
		loaded = if o.loaded == nil then true else o.loaded,
		framework = o.framework or { activeEvents = {}, paidRandomRestricted = true, flags = {} },
		modules = o.modules or {
			Quests = { data = {}, extra = { board = FakeState.makeBoard(), prog = {}, questOdds = {} } },
			Goals = { data = {}, extra = {} },
		},
	}
	local self = setmetatable({ fired = {}, rt = nil }, FakeState)
	self.atom = Charm.atom(initial)
	return self
end

function FakeState.set(self, fn)
	local nextState = fn(self.atom())
	if nextState ~= nil then
		self.atom(nextState)
	end
end

function FakeState.extra(self, module: string, key: string, value)
	self.atom(withExtra(self.atom(), module, key, value))
end

function FakeState.makeBoard(opts: { [string]: any }?)
	local o = opts or {}
	return {
		day = o.day,
		week = o.week,
		list = o.list or {},
		waiting = o.waiting or {},
		pins = o.pins or {},
	}
end

function FakeState.board(self, board)
	self:extra("Quests", "board", board)
end

function FakeState.prog(self, prog)
	self:extra("Quests", "prog", prog)
end

function FakeState.odds(self, odds)
	self:extra("Quests", "questOdds", odds)
end

function FakeState.makeGoal(opts: { [string]: any }?)
	local o = opts or {}
	return {
		id = o.id,
		i = o.i or 1,
		n = o.n or 1,
		text = o.text or (if o.id then "Goals.goal." .. o.id else "game.next"),
		args = o.args,
		target = o.target,
		widget = o.widget,
		next = o.next == true,
		hidden = o.hidden == true,
	}
end

function FakeState.goal(self, wire)
	self:extra("Goals", "goal", wire)
end

function FakeState.start(self, opts: { [string]: any }?)
	local o = opts or {}
	Boot.attach(nil)
	local gameConfig = {
		gameId = "questsfake",
		modules = o.modules or { Quests, Goals },
		config = o.config or {},
		items = {},
		events = {},
	}
	for k, v in o.gameConfig or {} do
		gameConfig[k] = v
	end
	local atom = self.atom
	local fired = self.fired
	self.rt = Runtime.start(gameConfig, nil, {
		state = atom,
		isStudio = o.isStudio == true,
		ui = o.ui or function()
			return { state = atom }
		end,
		loadClient = function(ref)
			local part = Runtime.defaultLoadClient(ref, false)
			if type(part) ~= "table" then
				return part
			end
			local out = table.clone(part)
			local net = {}
			for key, spec in part.actions or {} do
				local name = if type(key) == "number" then spec else key
				local event = pascal(name)
				net[event] = {
					Fire = function(...)
						table.insert(fired, { event = event, args = { ... } })
					end,
				}
			end
			out.net = net
			return out
		end,
	})
	return self.rt
end

function FakeState.stop(_self)
	Boot.attach(nil)
end

return FakeState
