--!nocheck
-- Uses real framework Context, SharedStore, reservations, sorted maps and OpenCloud.
-- Only the storage/HTTP boundaries are injected; no provider facade is replaced by a stub.
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Harness = require("packages/framework/test/harness.luau")
local Shared = require("packages/framework/server/SharedStore.luau")
local Engine = require("packages/kits/engagement/Notifications/server/Engine.luau")
local Templates = require("packages/kits/engagement/Notifications/server/Templates.luau")
local Ref = require(RS.Modules.Notifications.module)
local H = {}
function H.new(options)
	local opts = options or {}
	local c
	local oc = StudWork.test.fakes.openCloud({ secrets = { OpenCloudNotifications = true } })
	local h = Harness.new({
		modules = { Ref },
		servers = { Notifications = {
			init = function(ctx)
				c = ctx
			end,
		} },
		startTime = 1700049600,
		openCloud = {
			hasSecret = function(name)
				return oc.hasSecret(name)
			end,
			request = function(req)
				return oc.request(req)
			end,
		},
		serverConfig = {
			openCloud = {
				secrets = {
					OpenCloudNotifications = {
						modules = { "Notifications" },
						methods = { "POST" },
						paths = { "users/*/notifications" },
					},
				},
			},
		},
		storeBudgets = opts.storeBudgets or { memoryUnits = { base = 1000000, perPlayer = 0 } },
		config = {
			Notifications = {
				templates = { plain = { messageId = "1002", cooldownHours = 0 } },
				schedule = { shards = 1, batch = 1, leaseSeconds = 45, staleAfterHours = 0.02 },
				quiet = { startHour = 0, endHour = opts.quietEnd or 0 },
				limits = { perPlayerPerDay = opts.perDay or 1000, minGapHours = opts.minGapHours or 0 },
			},
		},
	})
	local backend = Shared.memory()
	local templates = Templates.all(c.config.templates)
	local sent, failed = {}, {}
	local function engine(name, injected)
		local context = table.clone(c)
		context.data = table.clone(c.data)
		context.data.shared = Shared.new({ backend = injected or backend, wait = function() end })
			.forModule("Notifications")
		return Engine.new(context, templates, {
			jobId = name,
			offsetOf = function()
				return nil
			end,
			onSent = function(id, key)
				table.insert(sent, { id, key })
			end,
			onFailed = function(id, key, reason)
				table.insert(failed, { id, key, reason })
			end,
		})
	end
	return {
		h = h,
		oc = oc,
		c = c,
		backend = backend,
		engine = engine,
		tpl = templates.plain,
		sent = sent,
		failed = failed,
		due = h:sortedMap("Notifications", "due/0"),
		ledger = h:sortedMap("Notifications", "ledger/0"),
	}
end
return H
