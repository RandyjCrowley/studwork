--!strict
-- Shared validation for HUD configuration and independently mounted ToastHosts.
local ToastConfig = {}
local function finite(n: any): boolean
	return type(n) == "number" and n == n and math.abs(n) < math.huge
end
local function check(value: any, kind: string)
	assert(typeof(value) == kind, "toasts: expected " .. kind)
end
function ToastConfig.resolve(value: any): any
	assert(value == nil or type(value) == "table", "toasts must be a table")
	local o: any = table.clone(value or {})
	for key, default in { maxVisible = 3, maxPending = 20, duration = 3, maxWidth = 420 } do
		if o[key] == nil then
			o[key] = default
		end
		assert(finite(o[key]), "toasts: " .. tostring(key) .. " must be finite")
	end
	assert(
		o.maxVisible % 1 == 0 and o.maxVisible >= 1 and o.maxVisible <= 10,
		"toasts: maxVisible must be 1..10"
	)
	assert(
		o.maxPending % 1 == 0 and o.maxPending >= 0 and o.maxPending <= 100,
		"toasts: maxPending must be 0..100"
	)
	assert(o.duration > 0 and o.maxWidth > 0, "toasts: duration/maxWidth must be positive")
	if o.holdWhileModal == nil then
		o.holdWhileModal = true
	end
	assert(type(o.holdWhileModal) == "boolean", "toasts: holdWhileModal must be boolean")
	if o.holdWhileOpen ~= nil then
		assert(type(o.holdWhileOpen) == "table", "toasts: holdWhileOpen must be an array")
		local count = 0
		for key, name in o.holdWhileOpen do
			count += 1
			assert(
				type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #o.holdWhileOpen,
				"toasts: holdWhileOpen must be dense"
			)
			assert(type(name) == "string" and #name > 0, "toasts: screen names must be nonempty strings")
		end
		assert(count == #o.holdWhileOpen, "toasts: holdWhileOpen must be dense")
		o.holdWhileOpen = table.clone(o.holdWhileOpen)
	end
	if o.position ~= nil then
		check(o.position, "UDim2")
		assert(
			finite(o.position.X.Scale)
				and finite(o.position.X.Offset)
				and finite(o.position.Y.Scale)
				and finite(o.position.Y.Offset),
			"toasts: position must be finite"
		)
	end
	if o.anchorPoint ~= nil then
		check(o.anchorPoint, "Vector2")
		assert(
			finite(o.anchorPoint.X)
				and finite(o.anchorPoint.Y)
				and o.anchorPoint.X >= 0
				and o.anchorPoint.X <= 1
				and o.anchorPoint.Y >= 0
				and o.anchorPoint.Y <= 1,
			"toasts: anchorPoint must be 0..1"
		)
	end
	if o.size ~= nil then
		check(o.size, "UDim2")
		assert(
			finite(o.size.X.Scale)
				and finite(o.size.X.Offset)
				and finite(o.size.Y.Scale)
				and finite(o.size.Y.Offset),
			"toasts: size must be finite"
		)
	end
	if o.width ~= nil then
		check(o.width, "UDim")
		assert(finite(o.width.Scale) and finite(o.width.Offset), "toasts: width must be finite")
	end
	local width = o.width or (if o.size then o.size.X else nil)
	if width then
		assert(width.Scale > 0 or width.Offset > 0, "toasts: width must resolve positive")
	end
	return o
end
function ToastConfig.clampWidth(scale: number, offset: number, maxWidth: number, safeWidth: number): number
	local requested = safeWidth * scale + offset
	assert(finite(requested) and requested > 0, "toasts: width must resolve positive")
	return math.min(requested, maxWidth, safeWidth)
end
function ToastConfig.width(o: any, safeWidth: number): number
	local width = o.width or (if o.size then o.size.X else nil)
	return ToastConfig.clampWidth(
		if width then width.Scale else 0.9,
		if width then width.Offset else 0,
		o.maxWidth,
		safeWidth
	)
end
-- Ordinary notices auto-size; oversized text remains fully readable by scrolling.
-- Leave most of the safe host available for controls rather than blanketing it with text.
function ToastConfig.stackHeight(content: number, safeHeight: number, y: number, anchor: number): number
	return math.max(
		0,
		math.min(
			content,
			safeHeight * 0.4,
			if anchor > 0 then y / anchor else math.huge,
			if anchor < 1 then (safeHeight - y) / (1 - anchor) else math.huge
		)
	)
end
return ToastConfig
