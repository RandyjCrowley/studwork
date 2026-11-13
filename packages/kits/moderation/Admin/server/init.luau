--!strict
--[[
	Admin: the server part (docs/framework/kits/moderation.md "Admin", design §3, §8-§10).

	FOUNDATION SKELETON: the exported shape is final; role resolution, the limits, replication of
	extra.staff, the panel delivery (./Panel/, cloned into a staff player's PlayerGui only) and the
	built-in actions are filled in by the Admin builder. The extensions already keep what other
	modules register (checked: ./Check.luau), so Moderation and Reports can register from init.

	  api: can, allow, roleOf, isStaff, permissions, rankOf, rankOfUserId, onlineStaff,
	       signals StaffJoined(player, role)
	  extensions (call in init): registerPermission, registerAction, registerTab, registerDataView,
	       onStaffMove, registerAuditSink
	  actions (net.blink): run(actionId, targetUserId?, preset?, duration?, text?), fetch(tabId, page),
	       panelOpen(0). Every request checks staff FIRST: a non-staff request is dropped with no
	       reply (identical to an unknown action), counted only in a server log line.
	  server -> client: Rows(tabId, page, json), RunResult(ok, key), Spectate(userId?) to that staff
	       player; Announce(text) to everyone in this server.

	The module is a factory (`new`): one part per runtime, `part.net` swappable in specs.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Check = require(script.Check)
local Economy =
	require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Economy"):WaitForChild("module"))

local Server = {}

Server.Check = Check

function Server.new(): any
	local ctx: any = nil
	local part: any = {}
	local created: { [string]: any } = {}
	local started = false

	-- registered by other modules (and the built-ins, by the builder)
	local permissions: { [string]: { roles: { string } } } = {}
	local actionDefs: { [string]: any } = {}
	local actionOrder: { string } = {}
	local tabDefs: { [string]: any } = {}
	local tabOrder: { string } = {}
	local dataViews: { [string]: (any) -> any } = {}
	local dataViewOrder: { string } = {}
	local moveHooks: { (any, any, string) -> () } = {}
	local auditSink: ((any) -> ())? = nil

	-- api.signals is copied by the framework before init: a proxy (kept by identity) that serves
	-- the signals init creates with ctx.signals.new.
	local signals = setmetatable({}, {
		__index = function(_, key: any): any
			return created[key]
		end,
	})

	local function isOn(): boolean
		local flag = ctx.config.flag
		if flag == nil then
			return true
		end
		local ok, on = pcall(ctx.flags.isOn, flag)
		return ok and on == true
	end

	local function beforeStart(what: string)
		if started then
			error(`Admin.{what}: call it in your module's init (Admin has started)`, 3)
		end
	end

	local EMPTY: { string } = table.freeze({})

	local api: any = {}

	function api.can(player: any, permission: string): boolean
		local _ = { player, permission }
		return false
	end

	-- (Addendum A) the permission check plus Admin.limits; reasons no_permission | rate_limited | disabled
	function api.allow(staff: any, permission: string): (boolean, string?)
		local _ = { staff, permission }
		if not isOn() then
			return false, "disabled"
		end
		return false, "no_permission"
	end

	function api.roleOf(player: any): string?
		local _ = player
		return nil
	end

	function api.isStaff(player: any): boolean
		local _ = player
		return false
	end

	function api.permissions(player: any): { string }
		local _ = player
		return EMPTY
	end

	-- the role rank of an online player (0 = not staff)
	function api.rankOf(player: any): number
		local _ = player
		return 0
	end

	-- (B4) yields: users map, then group rules (cache + budget); (false, 0) = unknown
	function api.rankOfUserId(userId: number): (boolean, number)
		local _ = userId
		return false, 0
	end

	function api.onlineStaff(): { any }
		return {}
	end

	api.signals = signals

	local extensions: any = {}

	function extensions.registerPermission(name: string, opts: any?)
		beforeStart("registerPermission")
		if type(name) ~= "string" or string.match(name, "^[%w_.]+$") == nil or #name > 64 then
			error("Admin.registerPermission(name, opts?): name is 1..64 letters, digits, _ or .", 2)
		end
		if permissions[name] ~= nil or table.find(Check.BUILT_IN, name) ~= nil then
			error(`Admin.registerPermission: '{name}' is already a permission`, 2)
		end
		local roles = if type(opts) == "table" and type(opts.roles) == "table" then opts.roles else {}
		for _, role in roles do
			if type(role) ~= "string" then
				error("Admin.registerPermission: opts.roles is a list of role names", 2)
			end
		end
		permissions[name] = { roles = table.clone(roles) }
	end

	function extensions.registerAction(def: any)
		beforeStart("registerAction")
		local errors = Check.actionDef(def)
		if #errors > 0 then
			error("Admin.registerAction: " .. table.concat(errors, "; "), 2)
		end
		if actionDefs[def.id] ~= nil then
			error(`Admin.registerAction: action '{def.id}' is already registered`, 2)
		end
		actionDefs[def.id] = def
		table.insert(actionOrder, def.id)
	end

	function extensions.registerTab(def: any)
		beforeStart("registerTab")
		local errors = Check.tabDef(def)
		if #errors > 0 then
			error("Admin.registerTab: " .. table.concat(errors, "; "), 2)
		end
		if tabDefs[def.id] ~= nil then
			error(`Admin.registerTab: tab '{def.id}' is already registered`, 2)
		end
		tabDefs[def.id] = def
		table.insert(tabOrder, def.id)
	end

	function extensions.registerDataView(id: string, fn: (any) -> any)
		beforeStart("registerDataView")
		if not Check.isId(id) or type(fn) ~= "function" then
			error(
				"Admin.registerDataView(id, fn): id is 1..32 letters, digits or _; fn a function(target)",
				2
			)
		end
		if dataViews[id] ~= nil then
			error(`Admin.registerDataView: '{id}' is already registered`, 2)
		end
		dataViews[id] = fn
		table.insert(dataViewOrder, id)
	end

	function extensions.onStaffMove(fn: (any, any, string) -> ())
		if type(fn) ~= "function" then
			error("Admin.onStaffMove(fn): fn must be a function(staff, target, kind)", 2)
		end
		table.insert(moveHooks, fn)
	end

	function extensions.registerAuditSink(fn: (any) -> ())
		beforeStart("registerAuditSink")
		if type(fn) ~= "function" then
			error("Admin.registerAuditSink(fn): fn must be a function(entry)", 2)
		end
		if auditSink ~= nil then
			error("Admin.registerAuditSink: a sink is already registered", 2)
		end
		auditSink = fn
	end

	part.api = api
	part.extensions = extensions

	-- Client requests. Staff is checked first; a non-staff request gets no reply at all.
	local function onRun(
		player: any,
		actionId: string,
		targetUserId: number?,
		preset: string?,
		duration: number?,
		text: string?
	)
		local _ = { player, actionId, targetUserId, preset, duration, text }
	end

	local function onFetch(player: any, tabId: string, page: number)
		local _ = { player, tabId, page }
	end

	local function onPanelOpen(player: any, _zero: number?)
		local _ = player
	end

	part.actions = {
		run = { limit = { rate = 1, burst = 5 }, handler = onRun },
		fetch = { limit = { rate = 1, burst = 4 }, handler = onFetch },
		panelOpen = { limit = { rate = 0.2, burst = 2 }, handler = onPanelOpen },
	}

	-- read-only views for specs and the builder (what other modules registered)
	part.registered = function(): any
		return {
			permissions = permissions,
			actions = actionOrder,
			tabs = tabOrder,
			dataViews = dataViewOrder,
			moveHooks = #moveHooks,
			auditSink = auditSink ~= nil,
		}
	end

	function part.init(context: any)
		ctx = context
		local cfg = ctx.config
		if cfg.flag ~= nil then
			local ok, err = pcall(ctx.flags.isOn, cfg.flag)
			if not ok then
				error(`[Admin] config.flag: {tostring(err)}`, 0)
			end
		end
		local errors = Check.config(cfg, ctx.serverConfig)
		if #errors > 0 then
			error("[Admin] " .. table.concat(errors, "; "), 0)
		end
		created.StaffJoined = ctx.signals.new("StaffJoined")
		local _economy = ctx.isEnabled(Economy) -- builder: the grant action is offered only with Economy
	end

	function part.start(_context: any)
		started = true
	end

	return part
end

return Server
