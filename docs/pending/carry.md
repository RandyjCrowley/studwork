# Pending edits to shared/off-limits files: `carry` kit (v1.8.0)

Written by the designer (round `v1.8-carry`); each builder appends only to its own lettered
subsection under each file's heading, in the order given, so parallel builder commits don't
conflict on the same hunk. The user's merge session applies every snippet below by hand (or with
the tool named) after merging `feature/v1.8-carry` — **nothing in this file is applied by any
agent in this round.**

Merge order / owners: **A** = foundation builder, **B** = Carry builder, **C** = Movement
builder, **D** = sims/bench builder. A builder with nothing to add to a given file's heading
leaves its subsection empty (don't delete the heading).

---

## `CHANGELOG.md`

### A (foundation)

```markdown
### Added
- `carry` kit (`packages/kits/carry/`): **Carry** (pick up, carry with one or more players, hand
  off, throw-and-catch, drop rules, delivery zones) and **Movement** (a server-side movement
  validator: speed cap, teleport cap, hazard/no-entry/checkpoint path sweep, ground raycast,
  wall sweep, rise-speed cap; `startRun`/`endRun`, `teleport`/`exempt` for legitimate server
  moves). Both are normal, additive kit modules; a game leaves either out with no effect on the
  other. See [carry.md](docs/framework/kits/carry.md).
```

### B (Carry builder)

(none expected — the CHANGELOG entry above already covers Carry; add a line only if the build
changed the design's public surface.)

### C (Movement builder)

(none expected, same reasoning.)

### D (sims/bench builder)

(none expected.)

---

## `docs/decisions.md`

### A (foundation)

```markdown
## Carry drives carriables by CFrame, not Align* constraints (v1.8.0)

**Decision:** the server moves a carried object by setting its `CFrame` directly (from
Heartbeat, through `ctx.lifecycle.onTick`) rather than with `AlignPosition`/`AlignOrientation`
constraints toward a server-moved goal attachment.

**Why:** the carriable must stay server-owned (`SetNetworkOwner(nil)`) for its correctness
guarantee (a client never decides where a carried object is) to mean anything. A server-owned,
unanchored body driven by Align* constraints still costs a real physics step per object per
frame with no correctness benefit over a direct CFrame set, while adding non-deterministic
settle-time tuning (`MaxForce`, `Responsiveness`, `RigidityEnabled`) that makes the multi-carrier
blend harder to spec deterministically for sims. CFrame-driving lets the blend
(`Carry.targetCFrame`) be a pure, deterministic function of validated carrier samples, which the
anti-cheat sims and the "no duplication" spec both rely on. Client-side wobble is purely cosmetic
(a Transform offset that never replicates), matching hard rule 3.

Docs relied on: network ownership
(https://create.roblox.com/docs/physics/network-ownership), AlignPosition
(https://create.roblox.com/docs/physics/constraints/align-position), AlignOrientation
(https://create.roblox.com/docs/physics/constraints/align-orientation).

## Movement computes speed from two server-observed positions, never a client-reported velocity (v1.8.0)

**Decision:** every Movement check (speed, teleport, rise-speed) derives from the delta between
two samples of the character root's position, taken server-side, never from
`AssemblyLinearVelocity` or any other client-influenced read.

**Why:** a client that owns its character's physics (the normal case; see network ownership
above) can set that character's velocity fields to whatever it likes; only the *position* the
engine actually replicates each frame is something the server observes independently of what
the client claims. Movement's anti-cheat guarantee ("the server never trusts a client-reported
position beyond what the engine replicates") only holds if every derived quantity is computed
from positions, not from a field a client-owned assembly can set directly.

Docs relied on: raycasting
(https://create.roblox.com/docs/workspace/raycasting), `RunService` frame events
(https://create.roblox.com/docs/reference/engine/classes/RunService), `HumanoidStateType`
(https://create.roblox.com/docs/reference/engine/enums/HumanoidStateType).
```

### B (Carry builder)

### C (Movement builder)

### D (sims/bench builder)

---

## `docs/framework/module-reference.md`

### A (foundation)

No change needed: Carry and Movement add no framework-level (`StudWork`/`ctx`) surface, only
kit-level API, config and replicated `extra` documented on their own kit page
(`docs/framework/kits/carry.md`) per the existing pattern (Leaderboards, Badges etc. are not
individually listed in module-reference.md either — only framework additions are). No edit here.

### B / C / D

(none expected.)

---

## `docs/framework/kit-contract.md`

### A (foundation)

Add a new top-level section, after "## Engagement kit" (keeping the existing ones untouched),
following the file's own format exactly:

```markdown
## Carry kit

### Carry

- **api:** `registerCarriable(tag, def)`, `setDropRule(tag?, rules)`, `pickUp(player, object) ->
  (boolean, reason?)`, `drop(player, object, reason?) -> boolean`, `handOff(player, object,
  toPlayer) -> (boolean, reason?)`, `holders(object) -> { Player }`, `isCarrying(player) ->
  (BasePart | Model)?`, `reportHazard(player, object)`.
- **signals:** `PickedUp(player, object, slot)`, `Dropped(object, reason)`, `HandedOff(object,
  from, to, thrown)`, `Delivered(object, carriers, timings)`.
- **Uses:** Movement's `lastValid` and `signals.RunDisqualified`/`Strike` (optional; falls back to
  the raw character root with Movement absent).
- **Replicated `extra`:** `carry` (`setAll`; per-object carrier list, state, wobble seed).
  **Save section:** `carry` (not replicated; empty by default, reserved for a future
  delivery-counting integration).

## Movement kit

### Movement

- **api:** `startRun(player, runId)`, `endRun(player, runId) -> (eligible, strikes)`,
  `teleport(player, cframe)`, `exempt(player, seconds, reason)`, `strikes(player) -> { Strike }`,
  `lastValid(player) -> CFrame`, `registerVolume(tag, kind)`, `setSpeedCap(player, studsPerSec?)`,
  `setResponse(check, response)`, `registerPlatformSource(fn(part, time) -> Vector3)`.
- **signals:** `Strike(player, reason, details)`, `RunDisqualified(player, runId, reason)`.
- **Uses:** nothing (no dependencies; a general-purpose validator).
- **Replicated `extra`:** `movement` (`set`, owning player only: `strikeCount`,
  `lastStrikeReason`). **Save section:** none (in-memory only; resets on rejoin).
```

### B (Carry builder)

(append nothing unless the built API's argument names/order differ from the design — then
correct the Carry entry above in place and note the change in the build report, not here.)

### C (Movement builder)

(same rule as B, for the Movement entry.)

### D (sims/bench builder)

(none expected.)

---

## `docs/framework/guardrails.md`

### A (foundation)

No new lint rule is planned; Carry and Movement are expected to pass the existing `modules`,
`remotes`, `special`, `numbers` and `textfilter` checks unmodified (see carry.md's per-module
"Guardrails" sections for why). No edit here unless a builder finds a real gap.

### B / C / D

(each: note here, with a proposed guardrails.md diff in a fenced block, only if an actual gap is
found during the build — leave empty otherwise.)

---

## `docs/framework/kits/README.md` (if it exists)

### A (foundation)

If this file exists and is an index of kit pages (not checked by the designer — off-limits to
read-and-edit directly per the round rules; a builder should check and append a one-line link
only if the file exists and has that shape):

```markdown
- [Carry](carry.md): carrying objects (single or multi-carrier), hand-offs, delivery zones, and
  Movement, a server-side movement validator Carry optionally uses.
```

### B / C / D

(none expected.)

---

## `docs/known-issues.md`

### A (foundation)

```markdown
### Movement needs a registered platform source for moving-platform allowance (v1.8.0)

Without a game calling `Movement.registerPlatformSource`, a player standing on a moving platform
gets no speed/teleport allowance for the platform's own motion, so a fast platform can strike a
real player who is doing nothing wrong. This is a required integration step for any game with
moving platforms and Movement enabled, not a silent gap: `docs/framework/kits/carry.md`
"Platform allowance" says so explicitly. Workaround: register the source, or raise
`config.Movement.speedCapSlack` enough to cover the platform's top speed if registering a source
isn't feasible yet.

### A sub-`sampleSeconds` teleport-and-back is invisible to Movement (v1.8.0)

Movement samples at a fixed rate (`sampleHz`, default 10 Hz); a teleport out and back within one
sample interval leaves no trace in the sampled history. Raising `sampleHz` narrows this window at
a proportional tick-cost increase (see carry.md's Movement budget section). Not fixable by a
smarter check: the information needed to catch it was never sampled.
```

### B (Carry builder)

(append only a finding from the actual build that the design didn't anticipate.)

### C (Movement builder)

(same.)

### D (sims/bench builder)

(same.)

---

## `docs/manual-qa.md`

### A (foundation)

```markdown
## Carry kit (v1.8.0)

- [ ] Two real players (a Local Server, not MCP) pick up a 2-carrier object together and walk it
      to a delivery zone; the delivery fires once, for both carriers' credit.
- [ ] A hand-off throw between two real players, including a missed catch (object becomes a plain
      drop, pickable by anyone).
- [ ] Touch controls (pick up / drop / hand-off) on a real phone or the Device Emulator at
      667x375 and 926x428.
- [ ] A real player on Studio's network simulator at 300 ms with jitter completes a normal run
      with zero Movement strikes.
- [ ] A moving platform with `Movement.registerPlatformSource` wired: riding it and jumping off
      doesn't strike a real player.
```

### B / C / D

(append a scenario only if the build surfaced one the design didn't foresee.)

---

## `tools/new-project` / `tools/new-game` (`--modules` lists)

### A (foundation)

Both tools validate `--modules` against `tools/lune/KitModules.luau`'s `ORDER`. Add `"Carry"` and
`"Movement"` to `KitModules.ORDER` (after `"Plot"`, keeping dependency order — neither module
depends on any other kit module, so appending at the end is correct) and to `KitModules.spec.luau`'s
pinned count (currently `expect(#Modules.ORDER).toBe(15)` → `17`). No change to the tools'
shell scripts themselves is needed; they read the manifest, they don't hardcode kit names.

```lua
-- tools/lune/KitModules.luau: KitModules.ORDER, append after "Plot"
"Carry",
"Movement",
```

```lua
-- tools/lune/NewGame.spec.luau: the pinned count
expect(#Modules.ORDER).toBe(17)  -- was 15; +Carry +Movement (v1.8.0)
```

### B (Carry builder)

### C (Movement builder)

### D (sims/bench builder)

(note here if the actual module count or any other pinned list needs a different number than A
anticipated — e.g. if a third module folder is added under `packages/kits/carry/` that the design
didn't plan.)

---

## `templates/` and `examples/sandbox/` (project wiring)

### A (foundation)

Per `references/new-kit.md`: **`tools/sync-projects` generates the actual `*.project.json`
Modules entries for every template and `examples/sandbox`** — do not hand-edit them. At merge,
after the kit's module folders exist under `packages/kits/carry/{Carry,Movement}/`, re-run
`tools/sync-projects` (writes the generated entries) and `tools/lint` (checks there's no drift)
in the merged tree. This kit's own visible demo lives in a **kit-owned fixture game**
(`examples/carry/`, since `examples/sandbox` is off-limits for this round — see
design-plan.md's Phase-1 split for who builds it), not in the sandbox; `tools/sync-projects` maps
every kit module into `examples/carry/` too, automatically, once the fixture's
`default.project.json` exists (`references/new-kit.md` "What is automatic").

### B (Carry builder)

### C (Movement builder)

### D (sims/bench builder)

(list here any hand-written line in `examples/carry/default.project.json` that `sync-projects`
doesn't generate on its own — e.g. the fixture's own `src/` Rojo mapping, which is NOT generated
by that tool and must be written directly, inside this kit's own additive folder, not a
shared/off-limits file.)

---

## `docs/framework/kits/environments.md`, `docs/framework/testing.md`, other shared docs

### A (foundation)

No change needed: Carry and Movement's `flag` config keys and test harness usage follow the
existing `environments.md`/`testing.md` patterns exactly (Leaderboards' `flag` key, `h:tick`,
`h:action`), with nothing kit-specific to add to those shared pages.

### B / C / D

(append only if the build needs a framework testing surface these pages don't already document.)

---

## Bench variant list (`tools/lune/bench/replication.luau`)

Per SKILL.md "Design traps" / "Bench variants all live in `tools/lune/bench/replication.luau`
(`variants`, `tickFns`, `ORDER`); there is no plugin mechanism." This file is **not** in the
off-limits list above, but it is shared across the whole repo (both parallel rounds could touch
it), so the same append-only discipline applies here too, by convention, even though it isn't
one of the explicitly off-limits files in `00_SHARED.md`.

### A (foundation)

Bench variant plan (sized in design-plan.md "Bench variant plan"): a kit-owned
`tools/lune/bench/CarryVariant.luau` (new, additive file — no edit needed to the shared file for
the variant's own logic) plus **one additive line** registering it in `replication.luau`'s
`variants`/`tickFns`/`ORDER` tables, written directly on the round branch (this file isn't listed
as off-limits, so the sims/bench builder edits it directly, not through this pending file —
listed here only so the orchestrator knows to check for a merge conflict with the `quests` round,
which may also add a bench variant line in the same tables).

### B / C / D

(sims/bench builder: edit `tools/lune/bench/replication.luau` directly in your own worktree; note
the exact lines touched in your build report so the orchestrator can resolve a merge conflict
with the `quests` round's own variant addition.)
