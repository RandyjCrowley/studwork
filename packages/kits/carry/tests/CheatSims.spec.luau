--!nocheck
--[[
	CheatSims: Movement cheats that must be caught (planted cases 1-9 and 39-42).
	Owner: sims builder (D).
	Each `it` is one planted case from the carry design plan (cases 1-44, numbered as there). Fill the body; keep the
	case number in the title. A case implemented in another spec file keeps its `it` here with a one-line pointer
	comment. Bodies are empty on purpose (foundation scaffold): grep TODO for what is still unwritten.
	Every case runs on tests/FakeWorld.luau with the latency model from the probe.
]]

local FakeWorld = require("packages/kits/carry/tests/FakeWorld.luau")

local _ = FakeWorld

describe(
	"case 1: 10-stud teleport past a hazard: caught by the volume sweep, not the per-sample cap (from standstill and after walking up to it, 300 ms jitter; a volumeSweep strike and no teleport strike, 10 < 13.88)",
	function()
		it("case 1", function()
			-- TODO: case 1
		end)
	end
)

describe(
	"case 2: in-place teleport with no volume between: caught by the teleport cap (a 25-stud teleport gives a teleport strike)",
	function()
		it("case 2", function()
			-- TODO: case 2
		end)
	end
)

describe(
	"case 3: floating or hovering over a 40-stud gap at constant height: noGround within about 1.5 s",
	function()
		it("case 3", function()
			-- TODO: case 3
		end)
	end
)

describe(
	"case 4: sustained speed hack at 1.5x server WalkSpeed (24 studs/s): a speed strike from the 4 s window at ping 0.3 s, and again with ping inflated to 1.0 s (lag clamped to 0.75)",
	function()
		it("case 4", function()
			-- TODO: case 4
		end)
	end
)

describe(
	"case 5: noclip through a 1-stud wall: wallSweep, also when the crossing falls on a skipped sample (everySamples = 2); walking around the end of a thin wall gives no strike (edge margin); a chord that cuts a corner gives no strike (non-parallel faces)",
	function()
		it("case 5", function()
			-- TODO: case 5
		end)
	end
)

describe(
	"case 6: fly hack: rising 5 studs/s while drifting gives riseSpeed/noGround; the same fly with a forged PlatformStanding or Climbing state and no truss is still caught",
	function()
		it("case 6", function()
			-- TODO: case 6
		end)
	end
)

describe(
	"case 7: entering a noEntry volume gives a volumeSweep strike; crossing a checkpoint between samples fires VolumeCrossed and no strike",
	function()
		it("case 7", function()
			-- TODO: case 7
		end)
	end
)

describe(
	'case 8: 200-stud teleport with responses.teleport = "strike": exactly one teleport strike (no storm), lastValid stays put then advances after 3 clean samples; at log: still exactly one strike recorded and lastValid follows (trust kept)',
	function()
		it("case 8", function()
			-- TODO: case 8
		end)
	end
)

describe(
	"case 9: a cheat during an open anchor: a server teleport is pending and the client moves 40 studs elsewhere: a strike against the pre-move base (the anchor is not a free window)",
	function()
		it("case 9", function()
			-- TODO: case 9
		end)
	end
)

describe(
	"case 39: respawn used as a teleport: reset, teleport 60 studs as the new character arrives, stand still: must strike teleport (details.respawn = true when the cheat replicates before the first sample, otherwise a normal teleport strike after the window ends at the spawn); variants: keep wandering (strikes at maxSettleSeconds), 30 studs past a checkpoint (strike), 200 studs straight down (strike); at 300 ms and at 20 ms",
	function()
		it("case 39", function()
			-- TODO: case 39
		end)
	end
)

describe(
	"case 40: teleport straight down 60 and 200 studs from standing (through a floor): teleport with details.descent = true",
	function()
		it("case 40", function()
			-- TODO: case 40
		end)
	end
)

describe(
	'case 41: trust rule: at responses.volumeSweep = "strike", walking through a hazard records a volumeSweep strike and lastValid stays trusted; a noEntry crossing makes it untrusted; a log teleport or speed strike never makes it untrusted',
	function()
		it("case 41", function()
			-- TODO: case 41
		end)
	end
)

describe(
	"case 42: hover still in the air over a gap (walk out, stop): noGround, so the cheap path's still skip doesn't apply to an airborne player",
	function()
		it("case 42", function()
			-- TODO: case 42
		end)
	end
)
