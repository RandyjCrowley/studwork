--!nocheck
--!nolint DeprecatedApi
local Presentation = require(script.Parent.Presentation)
local outer = (getmetatable(getfenv(1)) :: any).__index.require
local fs = outer("@lune/fs")
local Frames = outer("@lune/roblox").CFrame

describe("Plot presentation", function()
	it("retains defaults, accepts partial labels and disables only kit labels", function()
		local c = Presentation.resolve({})
		expect(c.facingYaw).toBe(0)
		expect(c.labels.width).toBe(160)
		expect(c.labels.height).toBe(28)
		expect(c.labels.maxDistance).toBe(80)
		c = Presentation.resolve({ labels = { size = { width = 120 }, maxDistance = 30 } })
		expect(c.labels.width).toBe(120)
		expect(c.labels.height).toBe(28)
		expect(c.labels.maxDistance).toBe(30)
		expect(Presentation.resolve({ labels = false }).labels).toBe(false)
	end)
	it("rejects malformed/nonfinite yaw and label dimensions", function()
		for _, config in
			{
				{ facingYaw = math.huge },
				{ facingYaw = 0 / 0 },
				{ facingYaw = "180" },
				{ labels = true },
				{ labels = { maxDistance = 0 } },
				{ labels = { size = 2 } },
				{ labels = { size = { height = -1 } } },
				{ labels = { size = { width = math.huge } } },
			}
		do
			expect(function()
				Presentation.resolve(config)
			end).toThrow("Plot")
		end
		for _, value in { math.huge, 0 / 0, "180" } do
			expect(function()
				Presentation.yaw(0, value)
			end).toThrow("DisplayYaw")
		end
	end)
	it("rotates on the slot's local Y axis, with slot override rather than addition", function()
		local slot = Frames.new(10, 4, -8) * Frames.Angles(0.2, 0.7, 0.1)
		for _, yaw in { 0, 180, -90 } do
			local result = Presentation.surface(slot, yaw, Frames)
			local expected = slot * Frames.Angles(0, math.rad(yaw), 0)
			expect((result.LookVector - expected.LookVector).Magnitude < 0.00001).toBe(true)
			expect((result.Position - slot.Position).Magnitude < 0.00001).toBe(true)
		end
		expect(Presentation.yaw(180, 0)).toBe(0)
		expect(Presentation.yaw(180, nil)).toBe(180)
	end)
	it("pins decoration before corrected final placement and guards just ItemLabel creation", function()
		local s = fs.readFile("packages/kits/base/Plot/server/init.luau")
		local function find(expression)
			return string.find(string.gsub(s, "%s+", ""), string.gsub(expression, "%s+", ""), 1, true)
		end
		local decorate = find("visual = decorators.apply(visual, def, instance)")
		local rotate = find(
			'surface = Presentation.surface(surface, Presentation.yaw(presentation.facingYaw, slot:GetAttribute("DisplayYaw")))'
		)
		local place = find("height, adornee = Decorators.place(visual, surface)")
		expect(decorate < rotate and rotate < place).toBe(true)
		for _, expression in
			{
				"if presentation.labels ~= false then",
				"UDim2.fromOffset(presentation.labels.width, presentation.labels.height)",
				"gui.MaxDistance = presentation.labels.maxDistance",
				"presentation = Presentation.resolve(ctx.config)",
				"d.CanQuery = false",
			}
		do
			expect(string.find(s, expression, 1, true) ~= nil).toBe(true)
		end
	end)
end)
