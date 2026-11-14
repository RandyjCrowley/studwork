--!nocheck
--!nolint DeprecatedApi
-- Source-pinned offline geometry. This is not native emulator or font-engine evidence.
local fs = (getmetatable(getfenv(1)) :: any).__index.require("@lune/fs")
local Checker = require("tools/lune/uifit/Checker.luau")
local ToastConfig = require(script.Parent.ToastConfig)
local Responsive = require(script.Parent.Responsive)
local UserScale = require(script.Parent.UserScale)
local SharedTheme = require(script.Parent.Parent.framework.shared.Theme)
local ThemeTokens = require(script.Parent.ThemeTokens)
local tokens = ThemeTokens.new(SharedTheme.DEFAULT)
local viewports = {
	{ x = 667, y = 375, name = "phone" },
	{ x = 1280, y = 720, name = "desktop" },
	{ x = 1920, y = 1080, name = "wide" },
	{ x = 768, y = 1024, name = "portrait" },
}

describe("toast safe layout and text", function()
	it("fits default top and custom bottom stacks at all four viewports and preferences", function()
		local host = fs.readFile("packages/ui/ToastHost.luau")
		for _, expression in
			{
				"host.AbsoluteSize / scale",
				"list.AbsoluteContentSize.Y / scale",
				"ToastConfig.width(config, bounds.X)",
				"ToastConfig.stackHeight(math.huge, bounds.Y, y, anchor.Y)",
				"position.Y.Scale * bounds.Y + position.Y.Offset",
				"math.min(contentHeight, availableHeight)",
				"ClipsDescendants = true",
				"AutomaticCanvasSize = Enum.AutomaticSize.Y",
			}
		do
			expect(string.find(host, expression, 1, true) ~= nil).toBe(true)
		end
		local menu = fs.readFile("examples/sandbox/src/client/Main.client.luau")
		expect(menu).toContain("Position = UDim2.new(1, -12, 0, 8)")
		expect(menu).toContain('text = "Actions"')
		expect(menu).toContain("Bar = e(UI.Modal,")
		local demo = fs.readFile("examples/sandbox/src/client/PresentationDemo.luau")
		expect(demo).toContain("toasts.width = UDim.new(0, 300)")
		expect(demo).toContain("toasts.position = UDim2.new(0.5, 0, 1, -16)")
		local checked = 0
		for _, viewport in viewports do
			for _, preference in { 0.8, 1, 1.2 } do
				local scale = UserScale.combined(Responsive.scale(viewport.x, viewport.y), preference)
				-- Positive CoreUI top and side insets, measured host design coordinates.
				local width, height = (viewport.x - 24) / scale, (viewport.y - 36) / scale
				for _, bottom in { false, true } do
					local count = if bottom then 2 else 3
					local boxWidth = if bottom
						then ToastConfig.clampWidth(0, 300, 420, width)
						else ToastConfig.width(ToastConfig.resolve(nil), width)
					local y = if bottom then height - 16 else 96
					local available = ToastConfig.stackHeight(math.huge, height, y, if bottom then 1 else 0)
					local natural = count * tokens.touchTarget + (count - 1) * 6
					local stack = math.min(natural, available)
					local top = if bottom then height - 16 - stack else 96
					expect(boxWidth * scale <= viewport.x - 24).toBe(true)
					expect(top >= 0 and top + stack <= height).toBe(true)
					-- The only visible menu/control is the top-right opener; menus/modal content holds toasts.
					expect(top >= 8 + tokens.touchTarget or top + stack <= 8).toBe(true)
					local longStack = ToastConfig.stackHeight(10000, height, y, if bottom then 1 else 0)
					local longTop = if bottom then y - longStack else y
					expect(longTop >= 8 + tokens.touchTarget).toBe(true)
					expect(longStack < 10000 and longTop + longStack <= height).toBe(true)
					checked += 1
				end
			end
		end
		expect(checked).toBe(24)
	end)
	it(
		"checks the actual text source with uifit, including long messages with explicit scrolling overflow",
		function()
			local toast = fs.readFile("packages/ui/Toast.luau")
			local wrapped = fs.readFile("packages/ui/WrappedText.luau")
			expect(toast).toContain('textSize = "body"')
			expect(toast).toContain("onHeight = setMeasured")
			expect(wrapped).toContain("TextService:GetTextBoundsAsync(params)")
			for _, preference in { 0.8, 1, 1.2 } do
				local issues = Checker.scan("packages/ui/Toast.luau", toast, {
					covered = { ["packages/ui/Toast.luau"] = true },
					truncation = {},
					modal = {},
					modalScale = 1,
					minTextSize = tokens.metrics.minTextSize,
					glyphWidth = 0.6,
					viewports = viewports,
					scale = function(x, y)
						return UserScale.combined(Responsive.scale(x, y), preference)
					end,
					fixtures = {
						["packages/ui/Toast.luau"] = {
							{
								name = "long message",
								text = string.rep("Long toast ", 80),
								size = tokens.text.body,
								width = 280,
								wrapped = true,
							},
						},
					},
				})
				expect(#issues).toBe(0)
			end
		end
	)
end)
