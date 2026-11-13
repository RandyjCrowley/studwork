# Pending edits to shared/off-limits files: `carry` kit (v1.8.0)

The designer and the design fixer wrote this file, for round `v1.8-carry`.
- **Who writes:** each builder appends only to its own lettered subsection under each file's heading,
  so parallel builder commits don't conflict on the same hunk.
- **Who applies:** the user's merge session applies every snippet below by hand after merging
  `feature/v1.8-carry`. **No agent in this round applies anything in this file**, except the two
  tool/branch edits listed under "Edits made on the branch (not pending)".

Merge order and owners:
- **A** = foundation builder
- **B** = Carry builder
- **C** = Movement builder
- **D** = sims/bench builder

A builder with nothing to add under a heading leaves its subsection empty (don't delete the heading).

---

## Dogfood fixes (orchestrator, docs-only, not pending — `carry.md` is the kit's own doc)

Dogfood iteration 1 found `docs/framework/kits/carry.md` had no practical walk-through for
wiring a carriable, a delivery zone, or a timed Movement run, and that the `decisions.md`
snippet above still described the pre-H7-fix "CanCollide returns after a short grace" drop
behavior instead of the current collision-group default. Both fixed directly in `carry.md` (new
"Quickstart" section after the doc-URL list) and in this file's `decisions.md` snippet above.
Neither needed a pending entry since `carry.md` isn't off-limits.

Dogfood iteration 2 (confirming the fix; max 2 iterations per the studwork-round skill, stopped
here) got a working game but found 8 more stuck points, 6 new. Fixed directly in the quickstart
without a 3rd dogfood round (factual, unambiguous corrections, each verified against the actual
dogfood transcript): the `--modules` `tools/new-project` bug (see the `--modules` section below
— a real tooling bug, not a doc gap, documented there for whoever adds `--modules` support);
corrected file paths (`src/shared/Config/init.luau`, `src/server/Boot.spec.luau`, not the
generic names originally written); named the actual signals (`Carry.signals.PickedUp`/
`Delivered`) and the per-carrier `startRun`/`endRun` pattern with `endRun`'s real return shape;
added the `RunDisqualified` handling note (a disqualified carrier never reaches `Delivered`);
corrected the "small amount of the World type" claim to the real ~24-member list, with the
`onCharacter("added", ...)` contract spelled out (the single most common stuck point writing a
fake `World`) and the `players()` array-vs-map note; added the harness replicated-data read
path. These are "fixed, not re-dogfooded a third time" per the skill's rule — the final report
lists them as such.

---

## Edits made on the branch (not pending): tool output and non-off-limits specs

- **`tools/sync-projects` output** (`templates/**/default.project.json`, `examples/sandbox/*.project.json`,
  `examples/carry/default.project.json`).
  - **Why:** `tools/lint` runs `sync-projects --check`, and the tool maps every kit module into every
    project. So once `packages/kits/carry/{Carry,Movement}/` exist, lint and the pre-commit hook fail
    until the tool has run.
  - **The rule** (this round's rule for parallel rounds): tool-generated edits to off-limits files are
    allowed when lint requires them. That means tool output only, never hand edits, a re-run at merge,
    and a listing here.
  - **Who:** the **foundation builder (A)** runs `tools/sync-projects` for real, in its own worktree, in
    the same commit that adds the module folders. Nobody hand-edits those JSON files. **The
    orchestrator re-runs `tools/sync-projects` at the final merge** (and after merging the `quests`
    round, if both land): a conflict in those files is resolved by re-running the tool, never by hand.
  - **A lists in its report** the exact files the tool touched.
- **`tools/lune/NewGame.spec.luau`:** `expect(#Modules.ORDER).toBe(15)` becomes `17`. The manifest
  appends discovered kit modules that `KitModules.ORDER` doesn't list ("kit modules the template
  doesn't list yet go last, alphabetically"), so Carry and Movement make it 17. This spec is **not**
  off-limits: the foundation builder (A) edits it directly on its branch, in the module-folder
  commit.
  - If the `quests` round also adds modules, the merge reconciles the number: the count of every kit
    module present.
- **No change** to `tools/lune/KitModules.luau` (`ORDER`): extras sort last automatically, and Carry
  and Movement have no ordering constraint. There is **no** `KitModules.spec.luau`; an earlier draft of
  this file wrongly cited one.

---

## `CHANGELOG.md`

### A (foundation)

```markdown
### Added
- `carry` kit (`packages/kits/carry/`, see [carry.md](docs/framework/kits/carry.md)):
  - **Carry:** objects carried by one or more players. The server drives them (anchored, CFrame
    interpolated on Heartbeat, rate-clamped). Includes hand-off, throw-and-catch, join/leave, drop
    rules, delivery zones (`Delivered` fires once per arming), a kill plane, the `carryPickUp` /
    `carryDrop` / `carryHandOff` actions, and touch, keyboard and gamepad bindings.
  - **Movement:** a server-side movement validator. It checks a sliding-window speed cap with
    ping-aware lag allowance, a per-sample teleport cap, an analytic path sweep against tagged
    `hazard`/`noEntry`/`checkpoint` volumes, a ground cast with a jump/fall envelope, a wall sweep and
    a rise cap. Platform- and seat-relative motion, server-move anchors and respawn settling cover
    legitimate moves. Also `startRun`/`endRun`, `teleport`/`exempt`, and a `log` (default) / `strike`
    / `resetPosition` / `disqualifyRun` policy.
  - Both are additive kit modules, and each works without the other. `useWorld` is a documented
    kit-level test seam.
```

### B (Carry builder)

(none expected; add a line only if the build changed the design's public surface.)

### C (Movement builder)

(none expected, for the same reason.)

### D (sims/bench builder)

(none expected.)

---

## `docs/decisions.md`

### A (foundation)

```markdown
## Carry drives carried objects anchored, by CFrame, interpolated on the shared ticker (v1.8.0)

**Decision:** while carried, an object is anchored with `CanCollide` off.
- The server computes a clamped target from the carriers' validated positions at 10 Hz.
- It writes the object's CFrame (`PivotTo` for models) at `motionHz` (default 30) from
  `ctx.lifecycle.onTick`, which runs on Heartbeat, interpolating between the last two targets.
- On a drop the object is unanchored, then `SetNetworkOwner(nil)`. `CanCollide` stays `true` the
  whole time (never disabled by default) — fling protection comes from a collision group
  (`"CarryDropped"`, excludes characters only) assigned immediately, not a no-collide window.
  Once settled, the object is re-anchored.
- `AlignPosition`/`AlignOrientation` are not used.

**Why:**
- **Ownership:** anchored parts are always server-owned, so a client can never own a carried object.
  `SetNetworkOwner` errors on anchored parts, so it is called only after unanchoring.
- **No free fall:** an unanchored, non-colliding part driven at 10 Hz free-falls between writes (about
  1 stud per 0.1 s, and through the floor on a server hitch), and clients see 10 Hz steps.
  Interpolated writes on an anchored part do neither.
- **Determinism:** Align* constraints need a simulated body, which costs a physics step per object,
  and their settle time is non-deterministic. CFrame driving keeps the blend and clamp pure functions
  that the sims assert on.
- **Re-anchoring settled objects** stops characters from pushing or flinging them. A kill plane above
  `FallenPartsDestroyHeight` returns any object that falls out, so the engine never destroys it.

Docs relied on:
- network ownership: https://create.roblox.com/docs/physics/network-ownership
- AlignPosition: https://create.roblox.com/docs/physics/constraints/align-position
- AlignOrientation: https://create.roblox.com/docs/physics/constraints/align-orientation
- RunService: https://create.roblox.com/docs/reference/engine/classes/RunService
- Workspace (`FallenPartsDestroyHeight`): https://create.roblox.com/docs/reference/engine/classes/Workspace
- streaming: https://create.roblox.com/docs/workspace/streaming

## Movement derives every check from server-observed positions and its own clock; no Humanoid state is an exemption (v1.8.0)

**Decision:**
- **Positions only:** every check derives from the character root positions the server observes. It
  never reads `AssemblyLinearVelocity` (client-set) and never treats a Humanoid state (`Seated`,
  `Climbing`, `PlatformStanding`) as trusted, because the network owner runs the state machine.
- **Clock:** time comes from the module's own monotonic clock (`os.clock`), not the ticker's nominal
  `dt`.
- **Speed:** a 4 s sliding window with a ping-aware lag allowance,
  `clamp(ping + 0.15, 0.25, 0.75)` seconds, floored at 0.6 s for the window and the teleport cap alike
  (an empty window must survive a 0.5 s freeze).
- **Teleports:** a per-sample cap sized for zero false positives, plus a descent bound derived from
  server gravity. A short teleport past a tagged volume is caught by an exact analytic path sweep.
- **Respawns:** the new character is compared with the server's spawn placement (or a later server
  move), so a respawn is not a free teleport.
- **Trust:** only a non-`log` response on an integrity check revokes trust. A `hazard`/`checkpoint`
  crossing never does, so at the defaults (`log`) Movement changes no gameplay.
- **Seats:** exempt only with a server-side `SeatWeld` to the root, then checked relative to the seat.
- **Climbing:** accepted only next to a `TrussPart` or a tagged climbable part.
- **Platforms:** measured relative to the tagged platform's server CFrame.
- **Server moves:** any server write to the root's CFrame opens an anchor, so other code (for example
  Plot's spawn `PivotTo`) needs no knowledge of Movement.

**Why:**
- A client owns its character's physics and Humanoid state. Only the replicated position is
  independent of what the client claims.
- The ticker's `dt` is nominal and bursts after a hitch.
- A per-sample speed rule without a lag term strikes real players on 300 ms connections, while the
  window absorbs a freeze-then-catch-up and still catches a sustained 1.5x.
- The design math was probed: 0 strikes for legitimate play with 0.5 s jitter spikes, and every
  planted cheat caught (`docs/framework/kits/carry.md` "Worked numbers").

Docs relied on:
- network ownership: https://create.roblox.com/docs/physics/network-ownership
- Humanoid: https://create.roblox.com/docs/reference/engine/classes/Humanoid
- `HumanoidStateType`: https://create.roblox.com/docs/reference/engine/enums/HumanoidStateType
- Seat: https://create.roblox.com/docs/reference/engine/classes/Seat
- `Player:GetNetworkPing`: https://create.roblox.com/docs/reference/engine/classes/Player
- raycasting: https://create.roblox.com/docs/workspace/raycasting
- WorldRoot (Blockcast): https://create.roblox.com/docs/reference/engine/classes/WorldRoot
- collisions (collision groups): https://create.roblox.com/docs/workspace/collisions

## The carry kit reads the world through a kit-owned `World` adapter (a test seam), not a framework change (v1.8.0)

**Decision:**
- **What the adapter covers:** Carry and Movement read characters, casts, tags, seats, ping and the
  clock only through a `World` object.
- **Live adapter:** the module's `shared/World.luau`. It fetches services lazily, under `pcall`,
  never at load or in `init`.
- **Fake adapter:** `packages/kits/carry/tests/FakeWorld.luau`, scriptable, and counting the engine
  calls it receives.
- **Installing a fake:** specs call `Carry.useWorld` / `Movement.useWorld`, a documented test seam.
- **No harness change:** `Services.ALLOWED` and the harness are unchanged.

**Why:**
- **The harness has no world:** its Workspace is empty and it can't provide `CollectionService` or
  `RunService`, so the anti-cheat sims need injected geometry, latency and characters.
- **Nothing is special:** a kit-owned seam keeps the framework untouched, and any third-party module
  could do the same.
- **Default boots keep working:** lazy, `pcall`-guarded service access keeps "boot every module at
  defaults" (`test-adopt`, new-game) working under the harness, where the module simply idles.
```

### B (Carry builder)

### C (Movement builder)

### D (sims/bench builder)

---

## `docs/framework/module-reference.md`

### A (foundation)

No change needed. Carry and Movement add no framework-level (`StudWork`/`ctx`) surface: only kit API,
config and replicated `extra`, documented on their kit page. Kits aren't listed individually in
module-reference.md. `useWorld` is kit API, not a framework hook.

### B / C / D

(none expected.)

---

## `docs/framework/kit-contract.md`

### A (foundation)

Add one new top-level section after "## Engagement kit", following the file's own format. **Both
modules go under "## Carry kit"**, with kit folder `Carry` (`Modules.kitFolder("Movement") == "Carry"`).

```markdown
## Carry kit

### Carry

- **api:**
  - setup: `registerCarriable(tag, def)`, `setDropRule(tag?, rules)`;
  - actions on objects: `pickUp(player, object) -> (boolean, reason?)`, `drop(player, object) -> boolean`,
    `handOff(player, object, toPlayer) -> (boolean, reason?)`, `releasePlayer(player, reason)`,
    `reportHazard(player, object)`, `reset(object, cframe?) -> boolean`;
  - reads: `holders(object) -> { Player }`, `isCarrying(player) -> Instance?`,
    `objectOf(objectId) -> Instance?`, `stateOf(object) -> CarryState?`;
  - test seam: `useWorld(world)`.
- **actions (client):** `carryPickUp(objectId)`, `carryDrop(objectId)`, `carryHandOff(objectId, toUserId)`.
- **signals:** `PickedUp(player, object, slot)`, `Dropped(object, reason, by?)`, `HandedOff(object,
  from, to, thrown)`, `Delivered(object, zone, carriers, timings)`, `Returned(object, reason)`.
- **Uses:** Movement (optional): `active`, `lastValid`, `velocity`, `signals.RunDisqualified`/`Strike`.
  Without Movement, or while `Movement.active(player)` is false (its flag off), it uses the raw root
  under Carry's own clamp.
- **Replicated `extra`:** `carry:<objectId>` (`setAll`, one encoded string per object, set on state
  changes only). **Save section:** none.

### Movement

- **api:**
  - runs: `startRun(player, runId)`, `endRun(player, runId) -> (eligible, strikes)`;
  - server moves: `teleport(player, cframe)`, `exempt(player, seconds?, reason)`;
  - reads: `strikes(player) -> { Strike }`, `lastValid(player) -> (CFrame?, trusted)`,
    `active(player?) -> boolean` (policing now: false with the flag off), `velocity(player) -> Vector3?`;
  - setup: `registerVolume(tag, kind)`, `registerPlatformSource(fn)`, `setSpeedCap(player, studsPerSec?)`,
    `setResponse(check, response)`;
  - test seam: `useWorld(world)`.
- **signals:** `Strike(player, reason, details)`, `RunDisqualified(player, runId, reason)`,
  `VolumeCrossed(player, kind, volume)`.
- **Uses:** nothing (a general-purpose validator).
- **Replicated `extra`:** `movement` (`set`, owning player only, `"<strikeCount>|<lastReason>"`, set on
  the first strike and later). **Save section:** none.
```

### B (Carry builder)

(If the built API's argument names or order differ from the design, correct the Carry entry above in
place and note the change in the build report.)

### C (Movement builder)

(The same rule as B, for the Movement entry.)

### D (sims/bench builder)

(none expected.)

---

## `docs/framework/guardrails.md`

### A (foundation)

No new lint rule. Carry and Movement are expected to pass `modules`, `remotes`, `special`, `numbers`,
`strings` and `textfilter` unmodified (carry.md, each module's "Guardrails").

### B / C / D

(If a real gap turns up during the build, note it here with a proposed diff in a fenced block.
Otherwise leave this empty.)

---

## `docs/framework/kits/README.md` (if it exists)

### A (foundation)

If the file exists and is an index of kit pages, append:

```markdown
- [Carry](carry.md): objects carried by one or more players (hand-off, throw and catch, drop rules,
  delivery zones), and Movement, a server-side movement validator.
```

### B / C / D

(none expected.)

---

## `docs/known-issues.md`

### A (foundation)

```markdown
### Movement can't see a teleport-and-back within one sample (v1.8.0)

Movement samples at `sampleHz` (10 Hz by default). A teleport out and back within 0.1 s leaves no
trace in the samples. Raising `sampleHz` narrows that window, at a proportional tick cost.

### Short hops below Movement's teleport cap are caught only if they cross a tagged volume (v1.8.0)

The per-sample teleport cap is sized so a real player on a 300 ms connection with jitter never
strikes. That is about 14 studs per sample at the defaults (`docs/framework/kits/carry.md` "Worked
numbers"). A single shorter hop is caught only if it crosses a `hazard`, `noEntry` or `checkpoint`
volume (the path sweep is exact). Repeated hops add up in the 4 s speed window and are caught there.
Tag the volumes that matter.

The same holds for a single hop inside the respawn envelope (at most about 17 studs, once per spawn),
and for a drop shorter than the descent bound (about 56 studs per sample from standing, more across a
server hitch or while already falling), such as a short drop through a floor: the wall sweep is
horizontal, so it doesn't see vertical noclip.

### Movement content rules: server-side doors, tagged platforms, gravity (v1.8.0)

- **Doors:** a door opened only on the client is still solid on the server, so walking through it is
  a `wallSweep` strike. Open doors on the server, or make them non-colliding there.
- **Platforms and conveyors:** a moving platform or conveyor must carry a `platform` volume tag to be
  measured relatively. A client-simulated platform also needs `Movement.registerPlatformSource`.
- **Gravity and forces:** low-gravity zones and custom forces (jump pads, knockback) must call
  `Movement.exempt` or raise `arc.gravitySlack`.
```

### B (Carry builder)

(Append only a finding from the build that the design didn't anticipate.)

### C (Movement builder)

(The same. If Studio shows `GetPropertyChangedSignal("CFrame")` firing for physics replication, add
the fallback entry from carry.md "Engine facts Phase 1 must verify in Studio", item 1.)

### D (sims/bench builder)

(The same. If the KITS-ALL+carry bench still misses ≤ 1.128 ms after two optimization passes, add the
entry here with both numbers and the cadence knobs: `wallSweep.everySamples`, `groundCast.skipStuds`,
`motionHz`, `sampleHz`.)

### Studio fix 1 (fix builder)

The Studio pass found a fixture bug every Lune spec missed, because the testkit's fake instances accept
any property write. Paste as a known issue (a future framework issue: validate fake property names):

```markdown
### The Lune testkit's fake instances accept any property, settable or not (v1.8.0)

The harness's fake `Instance`s take any key: `part.Tags = {...}` or `part.ClassName = "TrussPart"`
pass every spec and sim, while the engine throws (`Tags is not a valid member of Part`; `ClassName` is
read-only) and the place never boots. Any kit's or game's world-building code can hit this. Apply
tags with `CollectionService:AddTag`, choose the class at `Instance.new`, and boot new world-building
code in Studio once. The carry kit's `FakeWorld` casts now use the engine's filter (`CanQuery`, then
`RespectCanCollide`, then collision groups), but they remain analytic boxes, not the engine's
raycaster.
```

### Perf fix 1 (carry perf fixer)

The KITS-ALL+carry variant still misses 1.128 ms after the allocation pass (measured: about 3.1 ms of
Carry + Movement Luau per bench tick, against 0.188 ms of headroom). Paste as a known issue:

```markdown
### Carry and Movement cost more than the 20% tick budget at the default cadence (v1.8.0)

With 50 players sampled by Movement and 12 objects carried by 4 players each, the two modules add
about 3.1 ms of Luau per second of game time in `tools/bench` (variant KITS-ALL+carry, net of the
fake world), against the 0.19 ms the budget leaves; engine casts and CFrame writes come on top. Most
of it is Movement's checks (about 3 µs per player sample, 500 samples per second at `sampleHz = 10`)
and Carry's logic step (about 12 µs per carried object at 10 Hz). The cost scales with these knobs,
largest effect first: `sampleHz` (linear in samples), `wallSweep.everySamples`,
`groundCast.skipStuds`, `motionHz`. `staggerBuckets` only spreads the samples across frames; it
doesn't change the total.

The shared ticker creates a coroutine for every `onTick` call (about 0.4 µs and 1.2 KB each, about
0.05 ms per second at the kit's 100 calls per second). A non-yielding fast path in the ticker, or a
fixed-timestep lifecycle primitive, would remove that, but it is a small part of the total.
```

---

## `docs/manual-qa.md`

### A (foundation)

```markdown
## Carry kit (v1.8.0)

- [ ] Two real players on a Local Server pick up a 2-carrier object together and walk it into a
      delivery zone. `Delivered` fires once, listing both carriers. Picking it up again is refused
      until `Carry.reset`.
- [ ] A throw between two real players, caught, and then a missed catch. A missed throw becomes a
      plain drop that anyone can pick up, and it settles and re-anchors.
- [ ] Touch controls on a phone or the Device Emulator at 667x375 and 926x428: the interact button
      ("Pick up" / "Help carry" / "Drop"), the pass button and its target highlight, and the bottom
      status chip.
- [ ] A real player on Studio's network simulator at 300 ms with jitter completes a normal run (walk,
      jump, fall off a ledge, ride a tagged moving platform, sit in a seat, respawn) with zero Movement
      strikes.
- [ ] A carried object looks smooth (no 10 Hz stepping) to a second client at 300 ms. A dropped
      object pushed off the map comes back to its spawn.
```

### B / C / D

(Append a scenario only if the build turned up one the design didn't foresee.)

---

## `tools/new-project` / `tools/new-game` (`--modules` lists)

### A (foundation)

Both tools validate `--modules` against the `KitModules` manifest, which auto-discovers every
kit module, and `"Carry"`/`"Movement"` are accepted as soon as their folders exist. **Dogfood
iteration 2 found this is a real, reproducible bug, not just an untested path:** passing
`--modules ...,Carry,Movement` to `tools/new-project` generates a `GameConfig.modules` list that
correctly includes both names, but generates the boot spec's `EXPECTED` list WITHOUT them. The
project's first commit then fails its own pre-commit hook
(`expected {..., Carry, Movement, ...} to equal {..., ...}`) and `new-project` deletes the
half-made project — a silent, total failure from the user's point of view (no project is left to
fix). **Fix for whoever adds `--modules` support for this kit:** find wherever the boot-spec
`EXPECTED` list is generated (likely from a narrower/stale list than `KitModules`'s own
discovery) and make it track the same manifest `tools/new-project` itself already uses to accept
the flag, or generate `EXPECTED` from the same `--modules` argument list directly. Add a
regression test: `tools/new-project <tmp> --modules Economy,Carry,Movement` must succeed and
produce a boot spec listing all three.

The template's default module list (with no `--modules`) is every module of the manifest's
`ORDER`, so new games and `test-adopt` boot Carry and Movement at their defaults:
- Carry has no carriables, so it does nothing.
- Movement uses `response = "log"`, and with no World under the harness it idles.

**For the integration session:** the dogfood runs added the modules to a game by hand (per the
bug above, `--modules` can't be used for Carry/Movement yet even after this kit is registered in
the template). That is a recorded stuck point, removed once the `EXPECTED`-generation bug above
is fixed and the quickstart's warning against using `--modules` for these two names is removed.

### B / C / D

(Note here if the module count, or any other pinned list, needs a different number, for example
because a third module folder was added.)

---

## `templates/` and `examples/sandbox/` (project wiring)

### A (foundation)

The project JSON is generated by `tools/sync-projects` on the branch. That is tool output only, not
a hand edit; see "Edits made on the branch" above. No sandbox **content** changes: the kit's visible
demo is the kit-owned fixture `examples/carry/`, because `examples/sandbox` is off-limits. Its
`servePort` is 34910, inside this round's 34900–34949.

To show the kit in the sandbox later (optional, for the integration session), add to the sandbox's
`GameConfig.modules`:

```lua
-- examples/sandbox/src/shared/Config/init.luau: the `modules` list, after the Leaderboards line
require(Modules:WaitForChild("Carry"):WaitForChild("module")),
require(Modules:WaitForChild("Movement"):WaitForChild("module")),
```

### B / C / D

(D: list any line in `examples/carry/default.project.json` that `sync-projects` doesn't generate, such
as the fixture's own `src/` mapping. That file is kit-owned, not off-limits.)

---

## Bench variants (`tools/lune/bench/replication.luau`)

### A (foundation)

The file isn't off-limits, but both rounds may add variants to it.
- **The variants:** D adds the kit-owned `tools/lune/bench/CarryVariant.luau` (the KITS-ALL+carry,
  CARRY-20x4 and MOVEMENT-50 variants; carry.md "Budget").
- **The edit:** D adds an additive registration in `replication.luau`'s `variants`, `tickFns` and
  `ORDER`, **directly on its branch**, and reports the exact lines, so the orchestrator can merge
  around the `quests` round's own variant lines.
- **The target:** KITS-ALL+carry ≤ **1.128 ms/tick** (Luau plus priced engine calls).

### B / C / D

(D: the exact lines touched, and the first floor-only measurement.)
