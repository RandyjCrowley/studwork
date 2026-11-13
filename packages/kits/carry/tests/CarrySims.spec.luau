--!nocheck
--[[
	CarrySims: Carry no-duplication, client trust, leave/rejoin (planted cases 21-38 and 44).
	Owner: sims builder (D); Carry (B) may implement the unit-level ones in its own Carry*.spec.luau.
	Each `it` is one planted case from the carry design plan (cases 1-44, numbered as there). Fill the body; keep the
	case number in the title. A case implemented in another spec file keeps its `it` here with a one-line pointer
	comment. Bodies are pointers: the Carry unit-level cases live in CarryAnticheat.spec.luau and CarryStates.spec.luau (Carry builder); the long sims stay here for the sims builder.
	Every case runs on tests/FakeWorld.luau with the latency model from the probe.
]]

local FakeWorld = require("packages/kits/carry/tests/FakeWorld.luau")

local _ = FakeWorld

describe(
	'case 21: teleport into the delivery zone (Movement off, on at log, on at responses.teleport = "strike"): no Delivered; the object\'s own box is not in the zone, and at strike the carrier is also untrusted',
	function()
		it("case 21", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 22: teleport-pick-up-teleport-back: with Movement at responses.teleport = "strike" it is refused (untrusted/disagree/tooFar); with Movement off or at log the next tick releases the slot (Dropped("teleport")) and the object moved at most one clamp step',
	function()
		it("case 22", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)

describe(
	"case 23: sole carrier teleports 200 studs, with Movement on and off: the slot is released and the object never moves faster than the clamp",
	function()
		it("case 23", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)

describe(
	"case 24: sole carrier with 300 ms jitter, walking for 60 s: zero releases; also 2 carriers: no stretch drop",
	function()
		it("case 24", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 25: two pickUps race for the last slot: exactly one succeeds ("full"); a busy receiver for a hand-off: "receiverBusy"; a co-carrier as receiver: "invalidReceiver"',
	function()
		it("case 25", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 26: re-pick-up inside the zone after Delivered: refused ("delivered") and no second Delivered; after Carry.reset it can deliver once more',
	function()
		it("case 26", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe("case 27: an object in two overlapping zones: exactly one Delivered", function()
	it("case 27", function()
		-- implemented in CarryStates.spec.luau (Carry builder)
	end)
end)

describe(
	'case 28: a carrier leaves mid-carry with carrierLeft = "drop": the object persists in place, no leaked or duplicated Instance; with "returnToSpawn": Returned("carrierLeft")',
	function()
		it("case 28", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 29: the receiver leaves during the catch window: Dropped("missedThrow", receiver); the thrower leaving changes nothing',
	function()
		it("case 29", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe("case 30: CharacterRemoving without Died (LoadCharacter) releases the slot", function()
	it("case 30", function()
		-- implemented in CarryStates.spec.luau (Carry builder)
	end)
end)

describe(
	'case 31: a drop over the void: the object returns to spawn, Returned("void"), and is re-anchored; dropped 1,000 studs above killY with a 0.45 s server hitch while it falls: still returned, never destroyed by the engine (the predictive check); a resting object 1 stud above killY is not returned',
	function()
		it("case 31", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	"case 32: a dropped object settles and is re-anchored, so a scripted push no longer moves it",
	function()
		it("case 32", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 33: disqualification and trust (Carry with Movement, untrustedCarrier = true): RunDisqualified drops the object (runDisqualified mode); strike mode with a teleport failure at response log: not dropped (neither by the subscription nor by untrustedCarrier); strike mode at response strike: dropped ("disqualified"); runDisqualified mode through a hazard at responses.volumeSweep = "strike": not dropped (dropRules.hazard = false), through a noEntry volume: dropped by untrustedCarrier (Dropped("teleport")); releasePlayer works with Movement absent',
	function()
		it("case 33", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)

describe("case 34: Movement absent: Carry boots and carries with no erroring-proxy access", function()
	it("case 34", function()
		-- implemented in CarryStates.spec.luau (Carry builder)
	end)
end)

describe(
	"case 35: Carry flag off mid-carry: every object is released and unanchored (not frozen in mid-air), WalkSpeeds are restored, carry:* keys are cleared",
	function()
		it("case 35", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	'case 36: multi-carrier state table: every action x state cell of carry.md "States (frozen)", including a 4-carrier couch refusing a throw ("notSoleHolder"), a min-2 object in gathering with one holder, and belowMin on and off',
	function()
		it("case 36", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	"case 37: streaming: server state is unaffected when the client's view streams out and back (server-side only; the client side is a Studio and manual check)",
	function()
		it("case 37", function()
			-- implemented in CarryStates.spec.luau (Carry builder)
		end)
	end
)

describe(
	"case 38: default boot under the harness (no World): both modules idle, with no error (the test-adopt / new-game shape; BootDefault.spec.luau)",
	function()
		it("case 38", function()
			-- implemented in BootDefault.spec.luau
		end)
	end
)

describe(
	'case 44: game speed boost and Carry agreement: server WalkSpeed 32 with 300 ms jitter: no "disagree" refusal for pick-up, hand-off or catch (agreeStuds scales with WalkSpeed)',
	function()
		it("case 44", function()
			-- implemented in CarryAnticheat.spec.luau (Carry builder)
		end)
	end
)
