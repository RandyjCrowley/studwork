--!strict
--[[
	Landing: the hard-landing decision (carry.md "dropRules", hardLandingSpeed). Pure: one Fall record per carried
	object, fed once per logic tick with the object's clamped, server-observed height.

	  Landing.new(y, t) -> Fall
	  Landing.minFall(jumpVelocity, p) -> studs      the smallest fall that drops the object
	  Landing.step(fall, t, y, moved, jumpVelocity, p, probe, arg) -> number?
	      the fall height when a descent has just ended as a hard landing, else nil. `moved`: the object's pose
	      changed this tick. `probe(arg) -> (air, grounded)` looks under the carriers; it is called only on a tick
	      that goes lower (fall.probes counts the calls of the open descent), so steady carrying costs nothing.

	A descent opens on the first tick that goes lower, at the last height the object was seen at before it. It is
	decided once, when it has really ended: the object rises again (a jump), or it has gone no lower for
	GROUND_SETTLE seconds with every carrier on the ground, or for SETTLE seconds otherwise (longer than a lag
	freeze or a server hitch, so a stall in mid-air never ends or restarts a fall). It is a hard landing iff
	  - the fall height (start height - lowest height) >= minFall: the higher of hardLandingSpeed^2 / 2g (the
	    height a free fall needs to land at hardLandingSpeed) and the carriers' highest jump apex v^2 / 2g +
	    marginStuds, so no jump the carriers can make, landing up to marginStuds lower, is one;
	  - it was a fall, not walking down: a carrier was seen in the air (no ground within its standing height +
	    AIR_GAP) on a lower tick, or (a freeze or hitch hid the whole fall) a single observed step went down at
	    least minFall. Stairs, ramps and platforms keep ground under the feet;
	  - and fast: its fastest step was at least FALL_SPEED studs/s, each step timed from the previous pose
	    change, so a freeze then a catch-up reads as the average over the freeze, never as one huge tick
	    (climbing down a ladder is in the air too, but slow).
	The caller adds one more test the record can't make: the ground under the carriers did not itself move down
	(a lift). Heights don't depend on where in the 0.1 s tick the landing falls, or on lag: a late position is
	still a position the object really had.
]]

export type Params = {
	gravity: number,
	hardLandingSpeed: number,
	marginStuds: number,
}

export type Fall = {
	open: boolean,
	lastY: number, -- the height at the last pose change
	moveAt: number, -- the time of the last pose change
	top: number, -- the open descent's start height
	low: number, -- its lowest height so far
	lowAt: number,
	lowGrounded: boolean, -- every carrier had ground under it at the lowest point
	air: boolean, -- a carrier was in the air on some lower tick
	speed: number, -- the fastest step down (studs/s)
	bigStep: number, -- the largest single observed step down at FALL_SPEED or faster (studs)
	jump: number, -- the highest carrier jump velocity seen during the descent
	probes: number, -- probe calls in the open descent
}

local Landing = {}

-- a tick lower than this (studs) opens or extends a descent; a rise above the lowest point by more than RISE_EPS
-- ends it
Landing.DESCEND_EPS = 0.05
Landing.RISE_EPS = 0.5
-- "in the air": no ground within standing height (HipHeight + half the root) + AIR_GAP. Above a step down, a
-- character is at most about a step lower than standing; 4 studs also covers R6 (HipHeight 0, 2-stud legs).
Landing.AIR_GAP = 4
-- "on the ground": ground within standing height + GROUND_SLACK (Movement's groundedSlackStuds)
Landing.GROUND_SLACK = 1.5
-- with every carrier on the ground at the lowest point, the descent ends after this long without going lower
Landing.GROUND_SETTLE = 0.2
-- otherwise (a carrier in the air, or not quite on the ground, at the lowest point): longer than a 0.5 s client
-- freeze plus a 0.45 s server hitch
Landing.SETTLE = 1
-- the fastest step of a fall: a 15-stud fall half hidden by a freeze still shows 24+ studs/s (CarryHardLanding);
-- walking down 45-degree stairs at WalkSpeed 16, or climbing down, stays under it on average
Landing.FALL_SPEED = 20

function Landing.new(y: number, t: number): Fall
	return {
		open = false,
		lastY = y,
		moveAt = t,
		top = y,
		low = y,
		lowAt = t,
		lowGrounded = false,
		air = false,
		speed = 0,
		bigStep = 0,
		jump = 0,
		probes = 0,
	}
end

function Landing.minFall(jumpVelocity: number, p: Params): number
	local g2 = 2 * p.gravity
	return math.max(
		p.hardLandingSpeed * p.hardLandingSpeed / g2,
		jumpVelocity * jumpVelocity / g2 + p.marginStuds
	)
end

local function lower(f: Fall, t: number, y: number, probe: (any) -> (boolean, boolean), arg: any)
	local step = f.lastY - y
	local v = step / math.max(t - f.moveAt, 1e-3)
	if v > f.speed then
		f.speed = v
	end
	if v >= Landing.FALL_SPEED and step > f.bigStep then
		f.bigStep = step
	end
	f.low, f.lowAt = y, t
	f.probes += 1
	local air, grounded = probe(arg)
	if air then
		f.air = true
	end
	f.lowGrounded = grounded
end

function Landing.step(
	f: Fall,
	t: number,
	y: number,
	moved: boolean,
	jumpVelocity: number,
	p: Params,
	probe: (any) -> (boolean, boolean),
	arg: any
): number?
	local result: number? = nil
	if f.open then
		if jumpVelocity > f.jump then
			f.jump = jumpVelocity
		end
		if y < f.low - Landing.DESCEND_EPS then
			lower(f, t, y, probe, arg)
		elseif
			y > f.low + Landing.RISE_EPS
			or t - f.lowAt >= (if f.lowGrounded then Landing.GROUND_SETTLE else Landing.SETTLE)
		then
			f.open = false
			local h = f.top - f.low
			local minFall = Landing.minFall(f.jump, p)
			if h >= minFall and f.speed >= Landing.FALL_SPEED and (f.air or f.bigStep >= minFall) then
				result = h
			end
		end
	elseif moved and y < f.lastY - Landing.DESCEND_EPS then
		f.open = true
		f.top = f.lastY
		f.air, f.speed, f.bigStep, f.jump, f.probes = false, 0, 0, jumpVelocity, 0
		lower(f, t, y, probe, arg)
	end
	if moved then
		f.lastY, f.moveAt = y, t
	end
	return result
end

return Landing
