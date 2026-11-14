--!strict
-- Plot-owned presentation only; no item identity or decorator-owned labels are changed.
local Presentation = {}
local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) < math.huge
end
function Presentation.yaw(default: number, override: any): number
	assert(override == nil or finite(override), "Plot DisplayYaw must be finite degrees")
	return if override == nil then default else override
end
function Presentation.resolve(config: any): any
	local yaw = if config.facingYaw == nil then 0 else config.facingYaw
	assert(finite(yaw), "Plot facingYaw must be finite degrees")
	if config.labels == false then
		return { facingYaw = yaw, labels = false }
	end
	local labels = config.labels or {}
	assert(type(labels) == "table", "Plot labels must be false or a table")
	assert(labels.size == nil or type(labels.size) == "table", "Plot labels.size must be a table")
	local size = labels.size or {}
	local resolved: { [string]: number } = {
		maxDistance = if labels.maxDistance == nil then 80 else labels.maxDistance,
		width = if size.width == nil then 160 else size.width,
		height = if size.height == nil then 28 else size.height,
	}
	for key, value in resolved do
		assert(finite(value) and value > 0, "Plot labels " .. key .. " must be finite and positive")
	end
	return { facingYaw = yaw, labels = resolved }
end
function Presentation.surface(slotSurface: CFrame, yaw: number, frames: any?): CFrame
	local constructor = frames or CFrame
	return slotSurface * constructor.Angles(0, math.rad(yaw), 0)
end
return Presentation
