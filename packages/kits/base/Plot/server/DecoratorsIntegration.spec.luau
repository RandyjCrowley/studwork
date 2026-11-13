--!strict
local Decorators = require(game:GetService("ServerScriptService").Modules.Plot.Decorators)
describe("Plot final decorated bounds", function()
	it("positions resized placeholder and off-center template after the callback", function()
		local model: any = {
			Size = { Y = 2 },
			Parent = nil,
			Destroying = {
				Connect = function(_self: any, fn: any)
					local _callback = fn
					return { Disconnect = function() end }
				end,
			},
		}
		local isModel = true
		function model:IsA(name: string)
			return name == "BasePart" or isModel and name == "Model"
		end
		function model:GetDescendants()
			return {}
		end
		function model:GetBoundingBox()
			return { Position = { X = 2, Y = 3, Z = 1 } }, self.Size
		end
		function model:GetPivot()
			return {
				PointToObjectSpace = function(_self: any, position: any)
					return position
				end,
			}
		end
		function model:FindFirstChildWhichIsA(_name: string, _recursive: boolean)
			return self
		end
		function model:PivotTo(value: any)
			self.final = value
		end
		local surface: any = setmetatable({}, {
			__mul = function(_a: any, b: any)
				return b
			end,
		})
		local frames = {
			new = function(x: number, y: number, z: number)
				return { X = x, Y = y, Z = z }
			end,
		}
		local registry = Decorators.new(function() end)
		registry.decorate("resize", function(visual: any)
			visual.Size = { Y = 10 }
			error("partial")
		end)
		local result = registry.apply(model, {}, {})
		local height = Decorators.place(result, surface, frames)
		expect(height).toBe(10)
		expect(model.final.Y).toBe(2)
		expect(model.final.X).toBe(-2)
		expect(model.CanQuery).toBe(false)
		isModel = false
		Decorators.place(registry.apply(model, {}, {}), surface, frames)
		expect(model.final.Y).toBe(5)
	end)
end)
