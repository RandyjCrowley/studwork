--!nocheck
--!nolint DeprecatedApi
local Config = require(script.Parent.ToastConfig)
local HudLayout = require(script.Parent.HudLayout)
local fs = (getmetatable(getfenv(1)) :: any).__index.require("@lune/fs")

describe("HUD toast config", function()
	it("recognizes a toasts-only table and preserves custom/off forms", function()
		local c = HudLayout.config({ toasts = { maxVisible = 2 } })
		expect(c.mode).toBe("default")
		expect(c.toasts.maxVisible).toBe(2)
		local component = function() end
		expect(HudLayout.config({ layout = component, toasts = { duration = 4 } }).layout).toBe(component)
		expect(HudLayout.config({ layout = false, toasts = {} }).mode).toBe("off")
		expect(HudLayout.config(nil).toasts.holdWhileModal).toBe(true)
	end)
	it("validates bounds, finite datatype components and dense screen lists", function()
		for _, options in
			{
				{ maxVisible = 0 },
				{ maxVisible = 11 },
				{ maxVisible = 1.5 },
				{ maxPending = -1 },
				{ maxPending = 101 },
				{ duration = 0 },
				{ maxWidth = math.huge },
				{ duration = 0 / 0 },
				{ holdWhileModal = 1 },
				{ holdWhileOpen = { [2] = "Modal" } },
				{ holdWhileOpen = { "" } },
				{ position = {} },
				{ width = 3 },
				{ anchorPoint = "bottom" },
			}
		do
			expect(function()
				Config.resolve(options)
			end).toThrow("toasts")
		end
		expect(Config.resolve({ maxPending = 0 }).maxPending).toBe(0)
		expect(Config.resolve({ holdWhileModal = false }).holdWhileModal).toBe(false)
	end)
	it("resolves positive widths with width overriding legacy size and a safe cap", function()
		local c = Config.resolve({ maxWidth = 420 })
		expect(Config.width(c, 1000)).toBe(420)
		expect(Config.width(c, 200)).toBe(180)
		-- Scalar inputs exercise the same calculation as the datatype adapter without engine fakes.
		expect(Config.clampWidth(0, 900, 420, 240)).toBe(240)
		expect(function()
			Config.clampWidth(0, -1, 420, 240)
		end).toThrow("toasts")
	end)
	it("bounds long stacks to a safe scroll region rather than covering the entire HUD", function()
		expect(Config.stackHeight(10000, 300, 284, 1)).toBe(120)
		expect(Config.stackHeight(52, 300, 96, 0)).toBe(52)
		expect(Config.stackHeight(10000, 300, 296, 0)).toBe(4)
	end)
	it("accepts real engine datatypes, validates components and gives width precedence", function()
		local R = (getmetatable(getfenv(1)) :: any).__index.require("@lune/roblox")
		local c = Config.resolve({
			width = R.UDim.new(0, 300),
			size = R.UDim2.fromOffset(900, 8),
			position = R.UDim2.new(0.5, 0, 1, -16),
			anchorPoint = R.Vector2.new(0.5, 1),
		})
		expect(Config.width(c, 600)).toBe(300)
		expect(Config.width(Config.resolve({ size = R.UDim2.fromOffset(200, 0) }), 600)).toBe(200)
		for _, options in
			{
				{ width = R.UDim.new(math.huge, 0) },
				{ anchorPoint = R.Vector2.new(2, 0) },
				{ position = R.UDim2.new(0, 0, 0 / 0, 0) },
			}
		do
			expect(function()
				Config.resolve(options)
			end).toThrow("toasts")
		end
	end)
	it("passes all resolved toast props through the actual HUD into custom layouts", function()
		local source = fs.readFile("packages/framework/client/Hud/init.luau")
		for _, expression in
			{
				"UI.HudLayout.toastProps(props.toasts, subscribeToasts)",
				"toasts = cfg.toasts",
				"toasts = toasts, state = state",
			}
		do
			expect(string.find(source, expression, 1, true) ~= nil).toBe(true)
		end
		local subscribe = function() end
		local props = HudLayout.toastProps({ maxVisible = 2, maxPending = 0 }, subscribe)
		expect(props.subscribe).toBe(subscribe)
		expect(props.maxVisible).toBe(2)
		expect(props.maxPending).toBe(0)
	end)
end)
