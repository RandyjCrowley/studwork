--!nocheck
--!nolint DeprecatedApi
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Config = require(script.Parent.Config)
local GameModule = require(RS.GameModule.module)
local fs = (getmetatable(getfenv(1)) :: any).__index.require("@lune/fs")

describe("sandbox presentation evidence controls", function()
	it("uses custom bottom HUD toasts, earliest centisecond run config and a rotated slot", function()
		expect(Config.client.hud.toasts.maxVisible).toBe(2)
		expect(Config.config.Leaderboards.boards.fastestRun.order).toBe("asc")
		expect(Config.config.Leaderboards.boards.fastestRun.tieBreak).toBe("earliest")
		expect(fs.readFile("examples/sandbox/src/server/World.luau")).toContain(
			'pad:SetAttribute("DisplayYaw", 180)'
		)
		local client = fs.readFile("examples/sandbox/src/client/PresentationDemo.luau")
		local server = fs.readFile("examples/sandbox/modules/sandbox/server/DemoPresentation.luau")
		for _, expression in
			{
				"e(UI.Modal,",
				'UI.registerScreen("PresentationDemo"',
				'formats = { fastestRun = "centiseconds" }',
			}
		do
			expect(client).toContain(expression)
		end
		expect(server).toContain('ctx.net.feedback(player, "toast",')
		expect(server).toContain('ctx.replicate.set(player, "toastDemo",')
	end)
	it("probes a real Player through public isAdmin and the existing framework command dispatcher", function()
		local modules = {}
		for _, ref in Config.modules do
			if ref.name ~= "Plot" then
				table.insert(modules, ref)
			end
		end
		table.insert(modules, GameModule)
		local h, err = StudWork.test.harness({
			gameId = Config.gameId,
			modules = modules,
			config = Config.config,
			items = Config.items,
			products = Config.products,
			events = Config.events,
			compliance = Config.compliance,
			isStudio = false,
			serverConfig = { admins = { 2 } },
		})
		assert(h, err)
		local p = h:addPlayer({ userId = 1 })
		expect(type(p)).toBe("userdata")
		expect(h:console("sandbox adminprobe 1")).toBe("no_permission")
		local ok, why = h.runtime.runConsole(p, "data dump 1")
		expect(ok).toBe(false)
		expect(why).toBe("no_permission")
		-- Real server feedback and replication, not a local toast-provider stand-in.
		expect(h:console("sandbox toastdemo 1")).toBe("server toast sequence started")
		expect(h:state(p).modules.Sandbox.extra.toastDemo).toBe(1)
		h:tick(9)
		local count = 0
		for _, entry in h.fake.serverEvents do
			if
				entry.event == "Feedback"
				and entry.player == p
				and string.find(entry.args[1].Text or "", "Held server toast", 1, true)
			then
				count += 1
			end
		end
		expect(count).toBe(8)
	end)
end)
