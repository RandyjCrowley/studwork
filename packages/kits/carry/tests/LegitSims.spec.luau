--!nocheck
--[[
	LegitSims: Movement legitimate play that must not strike (planted cases 10-20 and 43).
	Owner: sims builder (D).
	Each `it` is one planted case from the carry design plan (cases 1-44, numbered as there). Fill the body; keep the
	case number in the title. A case implemented in another spec file keeps its `it` here with a one-line pointer
	comment. Bodies are empty on purpose (foundation scaffold): grep TODO for what is still unwritten.
	Every case runs on tests/FakeWorld.luau with the latency model from the probe.
]]

local FakeWorld = require("packages/kits/carry/tests/FakeWorld.luau")

local _ = FakeWorld

describe(
	"case 10: 300 ms RTT with jitter (0.1-0.3 s freezes, 0.5 s spikes) and 0.45 s server hitches, walking: zero strikes, and catch-up burst calls are skipped",
	function()
		it("case 10", function()
			-- TODO: case 10
		end)
	end
)

describe("case 11: jumping every 1.2-2.5 s at reported ping 0.3 and 0.05: zero strikes", function()
	it("case 11", function()
		-- TODO: case 11
	end)
end)

describe(
	"case 12: walking off a ledge of 10, 20, 60 and 500 studs (the fall arc and the descent bound): zero strikes",
	function()
		it("case 12", function()
			-- TODO: case 12
		end)
	end
)

describe(
	"case 13: riding a tagged moving platform at 30 studs/s while walking across it, then jumping off (the grace window); also a conveyor (an anchored part with surface velocity): zero strikes",
	function()
		it("case 13", function()
			-- TODO: case 13
		end)
	end
)

describe(
	"case 14: death with Players.RespawnTime = 5: samples on the dead body are ignored, the new character's first sample inside the respawn envelope of the spawn ends the window (trusted), the player walks away at once: no strike; also at 20 ms ping",
	function()
		it("case 14", function()
			-- TODO: case 14
		end)
	end
)

describe(
	"case 15: a Plot-style character:PivotTo on spawn, and mid-session, by code that doesn't know Movement exists: an anchor through onServerMove, no strike, and never a yank back to the spawn",
	function()
		it("case 15", function()
			-- TODO: case 15
		end)
	end
)

describe(
	"case 16: Movement.teleport a long distance: the anchor clears near the target; then the stale-sample case: old-position samples arrive first and pass against the pre-move base",
	function()
		it("case 16", function()
			-- TODO: case 16
		end)
	end
)

describe(
	"case 17: a real seat (a server SeatWeld) moved fast by game code: no strike, checked relative to the seat; the Seated state with no weld gets no exemption",
	function()
		it("case 17", function()
			-- TODO: case 17
		end)
	end
)

describe(
	"case 18: climbing a TrussPart: no strike; Climbing with no truss nearby gets no exemption",
	function()
		it("case 18", function()
			-- TODO: case 18
		end)
	end
)

describe(
	"case 19: a game speed boost (server WalkSpeed 32) gives no strike, because the cap follows WalkSpeed",
	function()
		it("case 19", function()
			-- TODO: case 19
		end)
	end
)

describe("case 20: flag off then on mid-session: a fresh baseline and no teleport strike", function()
	it("case 20", function()
		-- TODO: case 20
	end)
end)

describe(
	"case 43: stop-and-go at low ping: stand 4.5-6 s, walk 1-3 s, reported ping 0.05 with 0.5 s freezes, for 60 s: zero strikes (the empty-window case; the window's lag term is teleportLag); also on a 30 studs/s platform",
	function()
		it("case 43", function()
			-- TODO: case 43
		end)
	end
)
