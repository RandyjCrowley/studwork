--!strict
--[[
	Blend: the multi-carrier target pose (carry.md "Object motion", step 3). Pure and deterministic.

	  Blend.targetCF(slots, def) -> (CF, tiltDegrees, stretch, implied)

	`slots` is the OCCUPIED slots in slot order: { { index = <slot number>, hold = <the carrier's hold CF:
	root * CF(holdOffset)> } }. `def.gripPoints[index]` is the object-local grip of that slot.

	  implied_i   = hold_i * CF(-grip_i)               (the object pivot that carrier i alone implies)
	  position    = the mean of the implied positions, folded in slot order (3+ carriers: fixed order)
	  orientation = 1 carrier: the hold orientation.
	                2+: the rotation that maps the object-local axis grip_last - grip_first onto the world
	                axis hold_last - hold_first (the first and last OCCUPIED slots), roll chosen so the
	                object's up stays closest to world up. No quaternion averaging, so nothing flips.
	  tilt        = the angle (degrees) between the target's up vector and world up
	  stretch     = max |implied_i - position|
	`implied` is { [slotIndex]: vector } for the grip-break test.
]]

local CF = require(script.Parent.CF)

local Blend = {}

local ZERO = vector.create(0, 0, 0)
local UP = vector.create(0, 1, 0)

local function grip(def: any, index: number): vector
	local g = def.gripPoints[index] or { 0, 0, 0 }
	return vector.create(g[1] or 0, g[2] or 0, g[3] or 0)
end

function Blend.targetCF(slots: { any }, def: any): (CF.CF, number, number, { [number]: vector })
	local n = #slots
	assert(n >= 1, "Blend.targetCF: no occupied slots")
	local implied: { [number]: vector } = {}
	local sum = ZERO
	for _, slot in slots do
		local p = CF.pointTo(slot.hold, -grip(def, slot.index))
		implied[slot.index] = p
		sum += p
	end
	local pos = sum / n

	local rotation: { number }
	local first, last = slots[1], slots[n]
	if n == 1 then
		rotation = first.hold.r
	else
		local a = grip(def, last.index) - grip(def, first.index)
		local w = last.hold.p - first.hold.p
		if vector.magnitude(a) < 1e-6 or vector.magnitude(w) < 1e-6 then
			rotation = first.hold.r
		else
			local lw = CF.lookAlong(ZERO, w, UP)
			local la = CF.lookAlong(ZERO, a, UP)
			rotation = CF.mul(lw, CF.inverse(la)).r
		end
	end
	local target = CF.new(pos, rotation)

	local up = CF.upVector(target)
	local tilt = math.deg(math.acos(math.clamp(up.y, -1, 1)))
	local stretch = 0
	for _, p in implied do
		stretch = math.max(stretch, vector.magnitude(p - pos))
	end
	return target, tilt, stretch, implied
end

return Blend
