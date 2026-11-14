--!strict
-- Effect-owned toast queue; safe host dimensions are measured in design pixels.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local React = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("React"))
local Toast = require(script.Parent.Toast)
local ToastLifecycle = require(script.Parent.ToastLifecycle)
local ToastConfig = require(script.Parent.ToastConfig)
local ModalState = require(script.Parent.ModalState)
local ScreenRegistry = require(script.Parent.ScreenRegistry)
local e = React.createElement

export type Props = {
	subscribe: (push: (text: string, rarity: string?) -> ()) -> () -> (),
	maxVisible: number?,
	maxPending: number?,
	duration: number?,
	position: UDim2?,
	anchorPoint: Vector2?,
	size: UDim2?,
	width: UDim?,
	maxWidth: number?,
	holdWhileModal: boolean?,
	holdWhileOpen: { string }?,
}

local function ToastHost(props: Props)
	local config = ToastConfig.resolve(props)
	local ref = React.useRef(nil :: Frame?)
	local listRef = React.useRef(nil :: UIListLayout?)
	local controllerRef = React.useRef(nil :: any)
	local version, setVersion = React.useState(0)
	local bounds, setBounds = React.useState(Vector2.zero)
	local contentHeight, setContentHeight = React.useState(0)
	local function refresh()
		setVersion(function(v: number)
			return v + 1
		end)
	end
	React.useEffect(function()
		local controller = ToastLifecycle.new(props, {
			modal = ModalState.default,
			screens = ScreenRegistry,
			now = os.clock,
			delay = task.delay,
			cancel = task.cancel,
			subscribe = props.subscribe,
			changed = refresh,
		})
		controllerRef.current = controller
		refresh()
		return function()
			controller.destroy()
			controllerRef.current = nil
		end
	end, {})
	local screenKey = ""
	for _, name in config.holdWhileOpen or {} do
		screenKey ..= tostring(#name) .. ":" .. name
	end
	React.useEffect(
		function()
			local controller = controllerRef.current
			if controller then
				controller.configure(config)
			end
		end,
		{ config.maxVisible, config.maxPending, config.duration, config.holdWhileModal, screenKey } :: { any }
	)
	React.useEffect(function()
		local controller = controllerRef.current
		if controller then
			controller.setSubscribe(props.subscribe)
		end
	end, { props.subscribe })
	React.useEffect(function(): (() -> ())?
		local host, list = ref.current, listRef.current
		if host == nil or list == nil then
			return nil
		end
		local function measure()
			local scale = 1
			local node = host.Parent
			while node do
				for _, child in node:GetChildren() do
					if child:IsA("UIScale") then
						scale *= child.Scale
					end
				end
				node = node.Parent
			end
			scale = math.max(scale, 0.001)
			setBounds(host.AbsoluteSize / scale)
			setContentHeight(list.AbsoluteContentSize.Y / scale)
		end
		local connections = {
			host:GetPropertyChangedSignal("AbsoluteSize"):Connect(measure),
			list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(measure),
		}
		local node = host.Parent
		while node do
			for _, child in node:GetChildren() do
				if child:IsA("UIScale") then
					table.insert(connections, child:GetPropertyChangedSignal("Scale"):Connect(measure))
				end
			end
			node = node.Parent
		end
		measure()
		return function()
			for _, connection in connections do
				connection:Disconnect()
			end
		end
	end, {})
	local _ = version
	local controller = controllerRef.current
	local queue = if controller then controller.queue else nil
	local children: { [string]: any } = {
		Layout = e("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 6),
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			ref = listRef,
		}),
	}
	if queue then
		for i, toast in queue.visible do
			children["Toast" .. toast.id] = e(Toast, {
				text = toast.text,
				rarity = toast.rarity,
				count = toast.count,
				layoutOrder = i,
				onDismiss = function()
					controller.dismiss(toast.id)
				end,
			})
		end
	end
	local position = props.position or UDim2.new(0.5, 0, 0, 96)
	local anchor = props.anchorPoint or Vector2.new(0.5, 0)
	local width = if bounds.X > 0 then ToastConfig.width(config, bounds.X) else 0
	local y = position.Y.Scale * bounds.Y + position.Y.Offset
	local availableHeight = ToastConfig.stackHeight(math.huge, bounds.Y, y, anchor.Y)
	return e("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ref = ref,
	}, {
		Stack = e("ScrollingFrame", {
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(width, math.min(contentHeight, availableHeight)),
			Position = position,
			AnchorPoint = anchor,
			Visible = queue ~= nil and queue.heldAt == nil and bounds.X > 0,
			ClipsDescendants = true,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = if contentHeight > availableHeight then 6 else 0,
		}, children),
	})
end
return ToastHost
