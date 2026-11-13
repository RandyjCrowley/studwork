--!strict
--[[
	Reports: the server part (docs/framework/kits/moderation.md "Reports", design §5, §8-§10).

	FOUNDATION SKELETON: the exported shape is final; submission, limits, the per-target report
	keys (r/t/<userId>), the queue index (ctx.data.sortedMap("queue")), the recently-left list
	(extra.recent via setAll) and the Admin queue tab are filled in by the Reports builder. Staff
	calls already check their actor (`opts.by` is required: ./Actor.luau).

	  api: submit, queue, claim, resolve, registerContext, signals Submitted(reportId, targetUserId,
	       category) / Resolved(reportId, resolution) (never a reporter id)
	  extensions: registerContext (same function, for init)
	  actions (net.blink): submit(targetUserId, category, note?) -> feedback toast with a key; a
	       refused report looks exactly like an accepted one to the reporter

	The module is a factory (`new`): one part per runtime, `part.net` swappable in specs.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Actor = require(script.Actor)
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Admin = require(Modules:WaitForChild("Admin"):WaitForChild("module"))
local Moderation = require(Modules:WaitForChild("Moderation"):WaitForChild("module"))
local TextFilter = require(Modules:WaitForChild("TextFilter"):WaitForChild("module"))

local NOT_IMPLEMENTED = "not_implemented"
local RESOLUTIONS = table.freeze({ "actioned", "no_action", "dismissed" })

local Server = {}

Server.Actor = Actor
Server.RESOLUTIONS = RESOLUTIONS

local function isCategoryId(v: any): boolean
	return type(v) == "string" and #v >= 1 and #v <= 32 and string.match(v, "^[%w_]+$") ~= nil
end

-- config checks the schema language can't express -> { string }
function Server.check(cfg: any): { string }
	local errors: { string } = {}
	if #cfg.categories == 0 then
		table.insert(errors, "config.Reports.categories: needs at least one category")
	end
	local seen: { [string]: boolean } = {}
	for i, id in cfg.categories do
		if not isCategoryId(id) then
			table.insert(errors, `config.Reports.categories[{i}]: 1..32 letters, digits or _`)
		elseif seen[id] then
			table.insert(errors, `config.Reports.categories: '{id}' is listed twice`)
		end
		seen[id] = true
	end
	if cfg.limits.perReporterPerHour > cfg.limits.perReporterPerDay then
		table.insert(errors, "config.Reports.limits.perReporterPerHour: more than perReporterPerDay")
	end
	return errors
end

function Server.new(): any
	local ctx: any = nil
	local part: any = {}
	local created: { [string]: any } = {}
	local contexts: { (number, any) -> any } = {}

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

	-- yields (the note is filtered); (ok, reason?): the reporter is told "thanks" either way
	function api.submit(
		reporter: any,
		targetUserId: number,
		category: string,
		note: string?
	): (boolean, string?)
		local _ = { reporter, targetUserId, category, note }
		if not isOn() then
			return false, "disabled"
		end
		return false, NOT_IMPLEMENTED
	end

	-- index summaries (sorted map range); needs reports.read
	function api.queue(opts: any): (boolean, any)
		Actor.of(opts, "Reports.queue")
		return false, NOT_IMPLEMENTED
	end

	function api.claim(reportId: string, opts: any): (boolean, string?)
		Actor.of(opts, "Reports.claim")
		local _ = reportId
		return false, NOT_IMPLEMENTED
	end

	-- needs reports.resolve; opts.note is a preset key (Reports.resolveNote.*)
	function api.resolve(reportId: string, resolution: string, opts: any): (boolean, string?)
		Actor.of(opts, "Reports.resolve")
		local _ = reportId
		if table.find(RESOLUTIONS, resolution) == nil then
			return false, "invalid"
		end
		return false, NOT_IMPLEMENTED
	end

	-- values: number | boolean | a declared strings key (anything else is dropped)
	function api.registerContext(fn: (number, any) -> any)
		if type(fn) ~= "function" then
			error("Reports.registerContext(fn): fn must be a function(targetUserId, target?)", 2)
		end
		table.insert(contexts, fn)
	end

	api.signals = signals

	part.api = api
	part.extensions = { registerContext = api.registerContext }

	-- how many context functions are registered (specs, the builder)
	part.contextCount = function(): number
		return #contexts
	end

	local function onSubmit(player: any, targetUserId: number, category: string, note: string?)
		local _ = { player, targetUserId, category, note }
	end

	part.actions = {
		submit = { limit = { rate = 0.1, burst = 2 }, handler = onSubmit },
	}

	function part.init(context: any)
		ctx = context
		local cfg = ctx.config
		if cfg.flag ~= nil then
			local ok, err = pcall(ctx.flags.isOn, cfg.flag)
			if not ok then
				error(`[Reports] config.flag: {tostring(err)}`, 0)
			end
		end
		local errors = Server.check(cfg)
		if #errors > 0 then
			error("[Reports] " .. table.concat(errors, "; "), 0)
		end
		created.Submitted = ctx.signals.new("Submitted")
		created.Resolved = ctx.signals.new("Resolved")
		-- builder: register the queue tab (and reports.reporters if not built in) when Admin is on
		local _admin = ctx.isEnabled(Admin)
		local _moderation = ctx.isEnabled(Moderation)
		local _filter = ctx.isEnabled(TextFilter)
	end

	function part.start(_context: any) end

	return part
end

return Server
