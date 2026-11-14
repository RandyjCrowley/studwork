--!nocheck
--!nolint DeprecatedApi
-- Execute the real Modal component with an effect runner; no renderer/provider emulation.
local outer = (getmetatable(getfenv(1)) :: any).__index.require
local fs = outer("@lune/fs")
local luau = outer("@lune/luau")
local R = outer("@lune/roblox")
local ModalState = require(script.Parent.ModalState)
local ModalLayers = require(script.Parent.ModalLayers)
local ModalFit = require(script.Parent.ModalFit)

local function component()
	local current
	local React = {
		createElement = function(kind, props, children)
			return { kind = kind, props = props, children = children }
		end,
		useRef = function(value)
			return { current = value }
		end,
		useState = function(value)
			return value, function() end
		end,
		Event = { Activated = "Activated" },
		Fragment = "Fragment",
		useEffect = function(fn, deps)
			table.insert(current.pending, { fn = fn, deps = deps })
		end,
	}
	local deps = {
		React = React,
		ModalState = ModalState,
		ModalLayers = ModalLayers,
		ModalFit = ModalFit,
		Panel = function() end,
		Primitives = { stroke = function() end },
		Theme = {
			touchTarget = 52,
			text = { title = 24 },
			metrics = { padding = 12 },
			color = function()
				return R.Color3.new()
			end,
			font = function()
				return nil
			end,
		},
		Text = {
			useText = function()
				return "X"
			end,
		},
	}
	local node = {
		WaitForChild = function(self)
			return self
		end,
	}
	local parent = {}
	for name in deps do
		parent[name] = name
	end
	local render = luau.load(fs.readFile("packages/ui/Modal.luau"), {
		environment = {
			game = {
				GetService = function()
					return node
				end,
			},
			script = { Parent = parent },
			require = function(token)
				return if token == node then React else deps[token]
			end,
			Enum = {
				AutomaticSize = { None = "None", Y = "Y" },
				FillDirection = { Vertical = "Vertical" },
				HorizontalAlignment = { Left = "Left" },
				SortOrder = { LayoutOrder = "LayoutOrder" },
				ScrollingDirection = { Y = "Y" },
			},
			UDim = R.UDim,
			UDim2 = R.UDim2,
			Vector2 = R.Vector2,
			setmetatable = setmetatable,
			math = math,
		},
	})()
	return function()
		local mount = { effects = {} }
		function mount:update(open)
			self.pending = {}
			current = self
			local tree = render({ open = open, title = "Fixture", children = {} })
			for index, nextEffect in self.pending do
				local old = self.effects[index]
				local changed = old == nil
				if old then
					for i, value in nextEffect.deps do
						if old.deps[i] ~= value then
							changed = true
						end
					end
				end
				if changed then
					if old and old.cleanup then
						old.cleanup()
					end
					nextEffect.cleanup = nextEffect.fn()
					self.effects[index] = nextEffect
				end
			end
			return tree
		end
		function mount:destroy()
			for _, effect in self.effects do
				if effect.cleanup then
					effect.cleanup()
				end
			end
			self.effects = {}
		end
		return mount
	end
end

describe("real Modal effect ownership", function()
	it(
		"does not acquire for closed props, releases on close without unmount and survives rerenders",
		function()
			local create = component()
			local a = create()
			expect(a:update(false)).toBeNil()
			expect(ModalState.default.isHeld()).toBe(false)
			a:update(true)
			expect(ModalState.default.isHeld()).toBe(true)
			a:update(true)
			a:update(false)
			expect(ModalState.default.isHeld()).toBe(false)
			a:update(true)
			a:destroy()
			expect(ModalState.default.isHeld()).toBe(false)
		end
	)
	it("holds across replacement and releases only when both actual Modal effects close", function()
		local create = component()
		local a, b = create(), create()
		a:update(true)
		b:update(true)
		a:destroy()
		expect(ModalState.default.isHeld()).toBe(true)
		local replacement = create()
		replacement:update(true)
		b:update(false)
		expect(ModalState.default.isHeld()).toBe(true)
		replacement:destroy()
		b:destroy()
		expect(ModalState.default.isHeld()).toBe(false)
	end)
end)
