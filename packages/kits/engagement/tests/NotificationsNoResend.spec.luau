--!nocheck
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local Notifications = require(RS.Modules.Notifications.module)
local function boot()
	local oc = StudWork.test.fakes.openCloud()
	local h = Harness.new({
		modules = { Notifications },
		servers = { Notifications = Loader.defaultLoadServer(Notifications, nil, { bindNet = false }) },
		startTime = 1700049600,
		openCloud = oc,
		secrets = { OpenCloudNotifications = true },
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
		config = {
			Notifications = {
				templates = { plain = { messageId = "1002", cooldownHours = 0, cancelOnJoin = false } },
				schedule = { shards = 1, pollSeconds = 1 },
				quiet = { startHour = 0, endHour = 0 },
				limits = { perPlayerPerDay = 100, minGapHours = 0 },
			},
		},
	})
	return h, h:use(Notifications), oc
end
describe("Notifications accepted send safety", function()
	it("one schedule +600, leave, empty server, 900 one-second frames issues exactly once", function()
		local h, api, oc = boot()
		local p = h:addPlayer({ userId = 71 })
		expect(api.schedule(71, "plain", h.clock + 600, nil, "single")).toBe(true)
		h:removePlayer(p)
		for _ = 1, 900 do
			h:tick(1)
		end
		expect(#oc.requests).toBe(1)
		local due = h:sortedMap("Notifications", "due/0")
		for _, call in due.calls do
			expect(call.op == "remove").toBe(false)
		end
	end)
end)
