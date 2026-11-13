--!strict
--[[
	Moderation: the server part (docs/framework/kits/moderation.md, design §4, §8-§10).

	FOUNDATION SKELETON: the exported shape is final; the behaviour is filled in by the Moderation
	builder. Every mutating call already checks its actor (`opts.by` is required: ./Actor.luau)
	and returns (false, "not_implemented") until it is built.

	  api: ban, unban, history, kick, serverBan, mute, unmute, isMuted, warn, punish, report, audit,
	       record, signals Actioned(entry) / Muted(player, untilTs?) / Banned(userId, seconds)
	  no client actions (net.blink has only the server -> client Notice(key, argsJson))
	  init (when Admin is enabled): registers Moderation's panel actions, the Audit tab and the
	  audit sink through ctx.depsExt[Admin]. Console: `moderation ban|unban|kick|mute|unmute|warn|
	  punish|history|audit|serverban <userId> ...` (server-only).

	The module is a factory (`new`) so each server part keeps its own state (two runtimes in one
	process: specs, the multi-server sim) and a spec can swap `part.net` for fakes.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Actor = require(script.Actor)
local Check = require(script.Check)
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Admin = require(Modules:WaitForChild("Admin"):WaitForChild("module"))
local TextFilter = require(Modules:WaitForChild("TextFilter"):WaitForChild("module"))

local NOT_IMPLEMENTED = "not_implemented"

local Server = {}

-- exposed for specs (Foundation.spec checks the copies of Actor stay identical in behaviour)
Server.Actor = Actor
Server.Check = Check

function Server.new(): any
	local ctx: any = nil
	local part: any = {}
	local created: { [string]: any } = {}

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

	local api: any = {}

	function api.ban(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.ban")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	function api.unban(userId: number, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.unban")
		local _ = userId
		return false, NOT_IMPLEMENTED
	end

	function api.history(userId: number, opts: any): (boolean, any)
		Actor.of(opts, "Moderation.history")
		local _ = userId
		return false, NOT_IMPLEMENTED
	end

	function api.kick(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.kick")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	function api.serverBan(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.serverBan")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	function api.mute(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.mute")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	function api.unmute(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.unmute")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	function api.isMuted(player: any): (boolean, number?)
		local _ = player
		return false, nil
	end

	function api.warn(target: any, opts: any): (boolean, string)
		Actor.of(opts, "Moderation.warn")
		local _ = target
		return false, NOT_IMPLEMENTED
	end

	-- (ok, step action "warn"|"mute"|"kick"|"ban" or a reason, the inner status?)
	function api.punish(target: any, offense: string, opts: any): (boolean, string, string?)
		Actor.of(opts, "Moderation.punish")
		local _ = target
		local _o = offense
		return false, NOT_IMPLEMENTED, nil
	end

	-- the automatic hook: never yields, acts as "system"
	function api.report(player: any, source: string, severity: number, details: any?): boolean
		local _ = { player, source, severity, details }
		return false
	end

	function api.audit(opts: any): (boolean, any)
		Actor.of(opts, "Moderation.audit")
		return false, NOT_IMPLEMENTED
	end

	-- (L20) an audit entry from another kit module; whitelisted actions only
	function api.record(entry: any, opts: any): boolean
		Actor.of(opts, "Moderation.record")
		local _ = entry
		return false
	end

	api.signals = signals

	part.api = api
	part.actions = {}

	function part.init(context: any)
		ctx = context
		local cfg = ctx.config
		if cfg.flag ~= nil then
			local ok, err = pcall(ctx.flags.isOn, cfg.flag)
			if not ok then
				error(`[Moderation] config.flag: {tostring(err)}`, 0)
			end
		end
		local errors = Check.config(cfg, ctx.serverConfig)
		if #errors > 0 then
			error("[Moderation] " .. table.concat(errors, "; "), 0)
		end
		created.Actioned = ctx.signals.new("Actioned")
		created.Muted = ctx.signals.new("Muted")
		created.Banned = ctx.signals.new("Banned")
		-- builder: register panel actions / Audit tab / audit sink when Admin is enabled
		local _admin = ctx.isEnabled(Admin)
		local _filter = ctx.isEnabled(TextFilter)
	end

	function part.start(_context: any)
		local _ = isOn
	end

	return part
end

return Server
