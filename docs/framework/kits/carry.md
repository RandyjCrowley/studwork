# Carry kit (v1.8.0): Carry, Movement

New kit folder `packages/kits/carry/`, two modules: **Carry** (pick up, carry, hand off, drop,
deliver an object, alone or with others) and **Movement** (a server-side movement validator for
player characters, reused by Carry and by any game code). Neither depends on the other; Carry
reaches Movement only through a public signal/hook, never a hard dependency (module-api.md §4,
§8). Both are normal kit modules on the public module API ([module-api](../module-api.md),
[module-reference](../module-reference.md), [kit-contract](../kit-contract.md)); nothing here
needs a framework change.

Sources used while designing this: `docs/framework/module-reference.md`, `module-api.md` §2–6,
9–11, 19, 23, `kit-contract.md`, `guardrails.md`, `theme.md`, `testing.md`; the Leaderboards kit
as the model (one-part-per-server factory, `ctx.lifecycle.onTick`, `flag`, config-driven, a
public extension point); the real game's run tracker and anti-cheat generalized with no names or
paths carried over; and the official Roblox docs cited throughout (network ownership,
AlignPosition, raycasting, streaming, Humanoid states, RunService frame events).

## Why CFrame-driving, not Align* constraints (decision, duplicated in `docs/pending/carry.md`)

The object the server moves (the carriable) is **always server-owned** (`SetNetworkOwner(nil)`,
also true of every anchored part — [network ownership], a server call never releases it to a
client even if a client is near). Two designs were open:

1. **CFrame-driving:** each `PreSimulation` (or a fixed-rate loop) the server computes the
   carriable's target CFrame from its carriers' sampled positions and sets `CFrame` /
   `BulkMoveTo` directly.
2. **AlignPosition/AlignOrientation constraints:** attach the carriable to invisible goal
   attachments the server moves, and let the constraint force do the rest.

**Decision: CFrame-driving.** AlignPosition/AlignOrientation apply **force** toward a goal and
only look physically right when the body is unanchored and simulated — but the carriable must
stay server-owned for `SetNetworkOwner`'s guarantee to mean anything, and a server-simulated
physics body with no owning client still costs the server a real physics step per carriable per
frame, no cheaper than a constraint-free CFrame set, while adding tuning knobs (`MaxForce`,
`Responsiveness`, `RigidityEnabled`) for a value (visual settle) design already gets for free by
driving the CFrame and reserving the wobble for the client. Multi-carrier blending (position =
some function of N carrier samples, clamped, with a server-side spring for *catching up*, not for
*looking soft*) is also simpler to reason about and spec deterministically as a pure function
`Carry.targetCFrame(carrier samples, object state) -> CFrame` than as constraint parameters whose
settle time is not deterministic frame to frame. The server never anchors the carriable (an
anchored part is always server-owned too, so this is a style choice, not a correctness one): it
stays unanchored, `CanCollide` off while carried (so it can't push characters or hazards around by
being driven through them), network-owned by the server, and the server sets its CFrame on
`PreSimulation` (ahead of the physics step, matching how the engine itself resolves forces just
before simulating — [RunService.PreSimulation]) using the previous tick's carrier samples (never
this tick's, so Carry never reads a sample Movement hasn't validated yet). `BulkMoveTo` is **not**
needed at this kit's scale (budget: 20 objects — see Budget below — not the "move thousands of
parts" case that call exists for) and a plain `CFrame` set keeps `Changed` firing for anything
that watches it (cosmetics, other kit code).

**Why the client never drives it:** a client-driven goal attachment (even server-owned, with the
client only supplying *input*) still requires trusting the client's intended direction every
frame; CFrame-driving from **server-sampled carrier positions already validated by Movement**
reuses an anti-cheat pipeline the kit needs anyway (see below) instead of adding a second one for
the carried object. Clients get a `Wobble` signal (angle + magnitude) and animate a *visual-only*
attachment offset client-side (Transform, as `CarryFx`-style code already does elsewhere); like
every client transform, it doesn't replicate and the server's view stays steady (module-api.md
hard rule 3).

**Doc URLs relied on:**
- Network ownership: https://create.roblox.com/docs/physics/network-ownership
- AlignPosition: https://create.roblox.com/docs/physics/constraints/align-position
- AlignOrientation: https://create.roblox.com/docs/physics/constraints/align-orientation
- Raycasting (`WorldRoot:Raycast`, `FilterDescendantsInstances`, 15,000-stud length cap):
  https://create.roblox.com/docs/workspace/raycasting
- `WorldRoot:Blockcast` / `Shapecast` (engine reference, same family as `Raycast`, cast a 3-D
  shape instead of a ray; used by the real game's "ground under the carrier" check and reused
  here): https://create.roblox.com/docs/reference/engine/classes/WorldRoot
- `RunService.PreSimulation` / `Heartbeat` / `PostSimulation` (frame event order):
  https://create.roblox.com/docs/reference/engine/classes/RunService
- Humanoid states (`Enum.HumanoidStateType`: `Seated`, `Climbing`, `PlatformStanding`, `Dead`,
  `Ragdoll`, ...): https://create.roblox.com/docs/reference/engine/enums/HumanoidStateType
- `Player:GetNetworkPing` (ping-aware slack):
  https://create.roblox.com/docs/reference/engine/classes/Player
- Streaming (`StreamingEnabled`, replication foci, per-model `ModelStreamingMode`):
  https://create.roblox.com/docs/workspace/streaming
- `vector` library (`vector.create`/`magnitude`/`dot`; Luau's native vector type, used for sample
  math instead of `Vector3` to avoid per-sample table/userdata churn at 50 players × 10 Hz):
  https://create.roblox.com/docs/reference/engine/libraries/vector
- `ContextActionService:BindAction` (mobile-first bind of pick-up/drop/hand-off to a touch
  button, a key and a gamepad button at once, the same primitive the framework's own
  `Input.bind` wraps): https://create.roblox.com/docs/reference/engine/classes/ContextActionService
- `CollectionService` (tagged carriables, delivery zones):
  https://create.roblox.com/docs/reference/engine/classes/CollectionService

---

## Carry

### Config (`GameConfig.config.Carry`)

| Key | Default | What |
|---|---|---|
| `flag` | `nil` | optional feature-flag name (`ctx.flags.isOn`), [environments](environments.md) pattern copied from Leaderboards |
| `sampleSeconds` | `0.1` | how often the server recomputes carried-object CFrames and checks drop rules (10 Hz, matches Movement's default so both read the same tick) |
| `carriables` | `{}` | `{ [tag]: CarriableDef }`, keyed by a CollectionService tag. `CarriableDef = { model? : string, massClass: "light"\|"medium"\|"heavy", carriers = { min: integer(1..), max: integer(1..) }, gripPoints: { Vector3 } (one per carrier slot, chest-relative, grows with `max`), speedPenalty: number(0..1) (fraction of normal walk speed subtracted per missing carrier below `max`, so 1 of 2 carriers walks slower than 2 of 2), fragility: number(0..1) (scales the tilt/stretch drop thresholds: 1 = as configured, 0 = never drops from tilt/stretch) }` |
| `dropRules` | see below | per-carriable or global: `{ belowMin: boolean, tiltDegrees: number?, stretchStuds: number?, hardLandingSpeed: number?, carrierDied: boolean, carrierLeft: "drop"\|"returnToSpawn", carrierDisqualified: boolean, hazard: boolean }` — every rule optional; `nil`/absent = that rule never drops the object |
| `deliveryTag` | `"CarryDelivery"` | CollectionService tag for delivery-zone parts |
| `catchWindowSeconds` | `1.2` | how long a thrown object stays catchable before it becomes a normal (unowned) drop |
| `throwSpeed` | `40` | studs/s a hand-off throw leaves the thrower's grip at |
| `maxObjects` | `20` | server-side cap on simultaneously carried objects, matching the budget below; `pickUp` past the cap is refused, not queued |
| `wobble` | `{ enabled = true, maxDegrees = 9, hz = 2.2 }` | sent to clients as part of the replicated shape; a client renders it, never computes it |

`dropRules` default: `{ belowMin = true, tiltDegrees = 50, stretchStuds = 6, hardLandingSpeed = 55,
carrierDied = true, carrierLeft = "drop", carrierDisqualified = true, hazard = false }` (a game
turns on `hazard` only if it reports hazard hits through `Carry.reportHazard`, see API).

### Data and replication

Carry keeps **no per-player save section** by default: carry state is a live, server-only fact
about an Instance, not a player progression number, so there is nothing to persist across a
rejoin (a carrier who leaves mid-carry is handled by `carrierLeft`, not by data). `data = { key =
"carry", version = 1, default = { deliveries = {} }, replicate = false }` exists only to let a
future delivery-counting feature (the "Integration notes" §53 of the round prompt — a quest
objective counting deliveries) read a per-player tally without a schema migration later; it is
written to, never replicated, and empty by default. A game that wants the integration keeps the
delivery list itself (via `Delivered`'s signal payload, below) rather than reading Carry's section
directly (module-api hard rule 7, "nothing is special": Carry's section isn't a public surface).

**Replicated `extra`** (`ctx.replicate.setAll`, since carry state is server-authoritative and the
same for every onlooker, not per-player secret data):

```lua
extra.carry = {
  [objectId: string] = {
    tag: string,               -- the carriable's CollectionService tag
    carriers: { number },      -- UserIds, in grip-point order (holes allowed: a carrier left mid-carry
                                -- without "returnToSpawn" leaves its slot nil until another joins)
    state: "carried" | "thrown" | "dropped" | "delivered",
    wobbleSeed: number,        -- stable per object so every client's cosmetic wobble looks the same phase
    throw: { fromUserId: number, toUserId: number, startedAt: number }?,  -- only while state == "thrown"
  },
}
```

`objectId` is the carriable Instance's `CollectionService`-stable identity, exposed as an
attribute (`CarryObjectId`, a GUID assigned on first pick-up) so a client can map replicated state
back to the Instance it already streamed in ([streaming] — the Instance itself replicates through
normal Workspace streaming, Carry's `extra` only carries small per-object facts, never positions:
the object's `CFrame` is the only source of truth for where it is, exactly as for any other
server-driven part).

### API

```lua
export type CarryAPI = {
  registerCarriable: (tag: string, def: CarriableDef) -> (),      -- additive to config.carriables
  setDropRule: (tag: string?, rules: DropRules) -> (),            -- nil tag = global default
  pickUp: (player: Player, object: BasePart | Model) -> (boolean, reason: string?),
  drop: (player: Player, object: BasePart | Model, reason: string?) -> boolean,
  handOff: (player: Player, object: BasePart | Model, toPlayer: Player) -> (boolean, reason: string?),
  holders: (object: BasePart | Model) -> { Player },               -- current carriers, in slot order
  isCarrying: (player: Player) -> (BasePart | Model)?,
  reportHazard: (player: Player, object: BasePart | Model) -> (),  -- game-observed hazard hit (drop rule "hazard")
}
export type TxAPI = {}   -- Carry has no save section worth touching inside another module's tx; omitted on purpose
export type ClientAPI = {
  carrying: () -> (objectId: string?),                             -- the local player's own held object, if any
  onWobble: (fn: (objectId: string, angleDeg: number, phase: number) -> ()) -> Connection,
}
```

- `pickUp` fails closed (`false, reason`) on: object not tagged as a carriable, carrier count
  already at the tag's `max`, the player already carrying something else, the player not within
  the carriable's pick-up radius (a config constant per carriable, default 6 studs, read from the
  tag-specific `gripPoints`' span), or `maxObjects` exceeded. **`pickUp`/`drop`/`handOff` are the
  module's declared actions** (module-api §9): the client requests, the server validates
  ownership (is this player actually near the object, not already carrying), ranges and rules
  before ever touching replicated state.
- `handOff` needs the receiver within `catchWindowSeconds`-equivalent range at call time (reusing
  the same "is this physically plausible" check as a plain hand-off, not a timed window — a throw
  with a catch window is a *drop* that becomes catchable, see below) — actually two distinct
  flows exist and are both named in the round prompt ("hand off ... with a catch window", "join or
  leave a carry"): `handOff(player, object, toPlayer)` is a direct, adjacent transfer (both players
  must be within grip range of each other and the object; no travel time, no catch check, it's a
  slot swap), while a **throw** is `drop(player, object, "thrown")`-shaped internally but exposed
  through the same `handOff` call when `toPlayer` is out of adjacent range: Carry computes a
  physical toss (`throwSpeed`, aimed at the receiver's predicted position) and the object becomes
  `state = "thrown"`; any carriable-tagged part re-entering `catchRadius` of `toPlayer` within
  `catchWindowSeconds` completes the hand-off (fires `HandedOff`), otherwise it becomes a plain
  `dropped` object nobody owns (fires `Dropped("missedThrow")`). This mirrors the real game's
  pass/catch flow, generalized past a single fixed object to any registered carriable.
- `holders`/`isCarrying` are frozen reads (kit-contract.md convention: every `api` read is a
  frozen view).
- `registerCarriable`/`setDropRule` exist so a game can add carriables found only at runtime
  (dynamically spawned objects) without a config boot edit; they validate the same shape as
  `config.carriables`/`dropRules` and error the same way a bad boot config would, but at call
  time, naming the caller.

### Signals

```lua
api.signals.PickedUp(player: Player, object: BasePart | Model, slot: number)
api.signals.Dropped(object: BasePart | Model, reason: "belowMin" | "tilt" | "stretch" | "hardLanding"
  | "carrierDied" | "carrierLeft" | "disqualified" | "hazard" | "missedThrow" | "manual")
api.signals.HandedOff(object: BasePart | Model, from: Player, to: Player, thrown: boolean)
api.signals.Delivered(object: BasePart | Model, carriers: { Player }, timings: {
  startedAt: number, deliveredAt: number, perCarrierSeconds: { [number]: number } })
```

`Delivered`'s `carriers`/`timings` are the hook the round prompt's integration notes ask to leave
room for (quests counting a delivery, or splitting credit however a game likes — the signal hands
over every carrier and how long each held the object, computed from `PickedUp`/slot-join
timestamps already tracked internally, not re-derived by the listener).

### Multi-carrier object motion (server-authoritative, deterministic)

Every `sampleSeconds` tick, for each carried object:

1. Read each carrier's **last Movement-validated sample** (never the current unvalidated frame —
   this is the one dependency Carry has on Movement's data shape, not its code: Carry reads
   `Movement.lastValid(player)`, a public read, through `optional = { Movement }`, and falls back
   to the character's own root CFrame when Movement isn't enabled, so Carry works alone per the
   round prompt).
2. Compute each grip point's world target (`carrier root CFrame * gripOffset[slot]`).
3. The object's target CFrame is the configured blend of occupied grip targets: with 1 carrier,
   exactly that carrier's grip target (no fragility math needed); with 2+, the **centroid**
   position of the occupied grip targets and an orientation that is the shortest-arc average of
   their look vectors (never a naive quaternion lerp that can flip at 180°: clamp the pairwise
   angle before blending, and with more than 2 carriers fold pairwise in a fixed, config-order
   sequence so the result is identical on every run of the same inputs — needed for the sim specs
   below to be deterministic).
4. Drop-rule checks run against that tick's tilt (angle between target orientation and the
   previous tick's) and stretch (max grip-target distance from the blended position) **before**
   the CFrame is applied, so a rule that fires drops the object at its last good position, never
   at the rule-violating one.
5. `CFrame` is set in `RunService.PreSimulation` (the server-only loop uses `ctx.lifecycle.onTick`,
   which is Heartbeat-driven per module-api — see "no `PreSimulation` surface" note below) so the
   physics step that follows sees the carriable already where it should be for this frame; the
   object's `AssemblyLinearVelocity` is zeroed after each set so dropping it doesn't inherit a
   teleport's implied velocity.

**Note on `PreSimulation` vs `ctx.lifecycle.onTick`:** the framework's shared ticker
(`packages/framework/server/Lifecycle.luau`) is driven once from `Heartbeat`
([RunService.Heartbeat] — "fires every frame, after the physics simulation has completed"), not
`PreSimulation`. A kit module has no public hook earlier than that (`ctx.lifecycle` is the only
timing surface §module-api §3), so Carry's CFrame set happens on `Heartbeat`, one frame **after**
the physics step it would ideally precede; this is the honest limitation to call out (see
"anti-cheat model" budget notes) rather than claim `PreSimulation` access the public API doesn't
offer. The resulting one-frame carrier-to-object lag is invisible at 10 Hz sampling and typical
frame rates (≤ ~17 ms), and is exactly the same lag any kit-level mover already has; it is not a
framework gap worth an additive change for this kit alone (per the round's "avoid framework
changes" rule) because nothing about Carry needs true pre-physics timing — the object is static
between ticks either way (`CanCollide = false` while carried removes any physics interaction that
a one-frame lag could make visibly wrong).

### Drop rules, worked through the config

- **`belowMin`**: fires the instant a carrier's slot empties (leave, death, disqualification) and
  the remaining occupied-slot count is below `carriers.min` for that carriable; it does not wait
  for the next tick.
- **`tiltDegrees`/`stretchStuds`**: scaled by the carriable's own `fragility` (1 = full threshold,
  0 = infinite threshold i.e. never drops from tilt/stretch) — a "giant couch" carriable from the
  round prompt's "Carry a Couch" concept can be configured fragile (drops easily when carriers
  spread out) or sturdy.
- **`hardLandingSpeed`**: only meaningful for an object currently resting on the ground between
  carries (post-drop, pre-pickup) or the instant a drop happens mid-fall; Carry samples the
  object's own vertical speed the tick before a planned release.
- **`carrierDied`**: `Humanoid.Died` ([HumanoidStateType.Dead]) on any occupied slot's player.
- **`carrierLeft`**: `"drop"` (object stays exactly where it was, unowned, pickable by anyone) or
  `"returnToSpawn"` (teleported to the carriable's registered spawn CFrame, captured at its first
  pick-up or at a game-set anchor); either way **the object is never deleted and never
  duplicated** — see "No duplication" below.
- **`carrierDisqualified`**: fires from Movement's public `RunDisqualified` signal or the
  dedicated hook (see "Carry × Movement" below), never a hard Movement dependency.
- **`hazard`**: off by default (`false`), because Carry has no hazard concept of its own — a game
  reports a hit through `Carry.reportHazard(player, object)` from its own touch/zone code, mirroring
  how the real game's hazard geometry calls into its own run tracker; Carry only turns that report
  into a drop when `hazard = true` for that carriable's rules.

### Delivery zones

A `CollectionService`-tagged part (`deliveryTag`, default `"CarryDelivery"`) fires `Delivered`
the instant every occupied carrier of a carriable-tagged object is simultaneously **inside** the
zone's bounding region (checked with `WorldRoot:GetPartBoundsInBox` against the zone part each
`sampleSeconds` tick, the same primitive the real game's ground check pattern generalizes from,
not a `Touched` event — a `Touched` event is tied to **network ownership** and can be spoofed from
an owned part per the engine's own warning on that API, so Carry never uses it for anything that
grants a result). **A delivery fires exactly once per object per zone entry**: the object is
marked `delivered` the same tick (and, by default config, removed from the carry set — a game's
`onDelivered` handler decides what happens to the Instance next: despawn, respawn elsewhere,
stay). Re-entering the same zone with the same object (if the game chooses not to despawn it)
never re-fires `Delivered` until the object is picked up again (state leaves `delivered`).

### Carry × Movement (works alone, works together)

Carry's **only** awareness of Movement is: (a) an `optional = { Movement }` dependency used only
to read `Movement.lastValid(player)` for carrier positions when Movement is enabled (falling back
to the raw character root otherwise — so Carry without Movement is still a complete, working
carry system, just without movement anti-cheat backing its carrier positions); and (b) subscribing
to `ctx.deps[Movement].signals.RunDisqualified` (or, when a game doesn't use Movement's
`startRun`/`endRun` run concept at all, `ctx.deps[Movement].signals.Strike`, game-configurable via
`dropRules.carrierDisqualified`) if and when a game enables both and wires the config flag on.
Movement never requires Carry, never names Carry, and has no code path that only makes sense with
Carry present (module-api hard rule 7). The round prompt's "through a public hook, not a hard
dependency" language is satisfied by `optional` plus signals: standard kit-contract shape, nothing
kit-pair-specific.

### Guardrails this kit must pass

- **`remotes`**: Carry's `pickUp`/`drop`/`handOff` are declared `actions` (module-api §9), never a
  raw `RemoteEvent`.
- **`textfilter`**: Carry never sends a client-supplied string anywhere (object/player identity
  only); no finding expected, but `objectId` and `tag` are server-chosen, not client text, so
  nothing to filter.
- **`special`**: Carry never requires `ServerScriptService.Framework` or another module's server
  part; Movement is reached only through `ctx.deps`/signals.
- **`numbers`**: every tuning number above lives in `config`, not inline in code, per hard rule 5.
- **`modules`**: Carry's own `server/`/`client/` code only requires modules it declares
  (`optional = { Movement }`), per the usual kit-contract shape.

### Anti-cheat model (Carry's half)

Carry **trusts nothing from the client about where an object is or whether it dropped**. The
client sends only `pickUp(objectId)`/`drop(objectId)`/`handOff(objectId, toUserId)` *requests*;
every one is checked server-side against the object's actual server state before anything
changes. What Carry itself cannot catch (because it isn't a movement check — see Movement's model
below) is a modified client **reporting itself in a different position than the engine actually
replicated**, which is why carrier positions are sourced from Movement's validated samples
whenever Movement is enabled; without Movement enabled, Carry's carrier position is the raw
character root CFrame **the engine itself maintains server-side** (not something the client sends
as a value — Roblox always replicates the actual simulated position of a client-owned character
unless that specific exploit class is in play, which is exactly Movement's job to catch). Carry's
own false-positive risk is almost entirely about its own rules (tilt/stretch computed from real,
engine-replicated positions, so no false positive from trusting a reported value) rather than
anti-cheat per se; the one share-with-Movement risk (a carrier teleport-hacking while carrying) is
covered in Movement's budget below, with Carry's `carrierDisqualified` rule as the response.

### Budget: 20 carried objects, 4 carriers each, within the tick budget

Per `sampleSeconds` tick (default 10 Hz, same cadence Movement samples at, so both run in the same
`onTick` pass and share one Heartbeat-driven loop rather than two independent timers): 20 objects ×
up to 4 carrier reads (`Movement.lastValid`, a frozen-table return, no deep copy needed since it's
read not re-sent) + 20 CFrame blends (vector/CFrame math, no allocations beyond the blended
CFrame itself) + 20 `GetPartBoundsInBox` delivery checks (one per *carried* object only — an
object not currently carried, or already `delivered`, is skipped, so idle objects cost nothing) +
up to 20 tilt/stretch comparisons. No per-player Economy-style replication is sent every tick:
`extra.carry` is `setAll` only on a state **change** (pick up, drop, hand off, deliver), never on
every tick's motion (position lives in the object's own `CFrame`, which streams like any other
part — see [streaming] — not through `ctx.replicate`), so this kit avoids the "`ctx.replicate.set`
deep-copies every table it is given" tick-cost trap (SKILL.md "Tick-cost work") entirely: the
*only* `ctx.replicate.setAll` calls are state transitions, which happen far less than once per
tick per object in ordinary play. The bench variant (design-plan.md) sizes this precisely: 20
objects at max carriers with one legitimate transition per object per bench run (never per tick),
to measure the floor correctly instead of accidentally pricing a steady-state send that live
gameplay would never produce.

---

## Movement

### Config (`GameConfig.config.Movement`)

| Key | Default | What |
|---|---|---|
| `flag` | `nil` | optional feature-flag name |
| `sampleHz` | `10` | carrier/character sampling rate; same cadence as Carry by convention, independent in config |
| `speedCap` | `20` | studs/s horizontal, before any upgrade-style per-player override (`Movement.setSpeedCap`, below) |
| `speedCapSlack` | `1.35` | multiplier applied to `speedCap` (and any per-player override) before a sample counts as overspeed |
| `teleportCapStuds` | computed | if `nil` (default), derived each sample as `(speedCap * speedCapSlack + platformSpeed) * dt + speedCap * speedCapSlack * lagAllowanceSeconds + teleportSlackStuds` (dt = real elapsed time since the player's last sample); set a literal number to override the formula outright |
| `lagAllowanceSeconds` | `0.3` | absorbs a client freeze-then-catch-up without a false teleport strike |
| `teleportSlackStuds` | `0.5` | fixed slack added on top of the time-scaled allowance |
| `riseSpeedCap` | `60` | studs/s upward; faster is a strike unless within a configured jump/fall arc (below) |
| `groundCast` | `{ length = 50, footprint = 3, groundedDistance = 8 }` | the downward Blockcast used for the "no ground" (flying/floating) check |
| `wallSweep` | `{ enabled = true, maxSteps = 16 }` | path-sweep granularity between two samples, reused for both the hazard-volume sweep and the wall/noclip sweep |
| `jumpArc` | `{ detectSeconds = 0.2, minRise = 1, airGraceSeconds = 0.1, airHeightSlack = 1.5, stillStuds = 0.1 }` | the legal jump/fall envelope a rising-then-falling sample sequence must stay inside to avoid a `noGround` strike |
| `platform` | `{ marginStuds = 3, graceSeconds = 1 }` | relative-motion allowance while standing on a server-recognized moving platform, and for this long after leaving it |
| `volumes` | `{}` | `{ [tag]: "hazard" \| "noEntry" \| "checkpoint" }`, CollectionService tags Movement watches for its path sweep |
| `response` | `"log"` | `"log" \| "strike" \| "resetPosition" \| "disqualifyRun"`; what happens on a check failure (a game can override per-check via `Movement.setResponse(check, response)`) |
| `maxStrikesBeforeKick` | `0` | `0` = never kick from strikes alone (default off, per the round prompt: "kick only after a configurable strike count (off by default)") |
| `strikeDecaySeconds` | `60` | strikes older than this stop counting toward `maxStrikesBeforeKick` (so a kick is about a *rate* of violations, not a lifetime total) |
| `exemptDefaultSeconds` | `2` | `Movement.exempt`'s default window when called with no explicit seconds |

### Data and replication

No save section: Movement is a live validator over the current session, not a progression system.
`strikes(player)` and `lastValid(player)` are in-memory only and reset on rejoin — carrying a
grudge across a rejoin is explicitly out of scope (matching "a player leaving mid-carry never
deletes or duplicates the object", not "strikes persist forever"). **Replicated `extra`**:
`extra.movement = { strikeCount: number, lastStrikeReason: string? }` for the owning player only
(`ctx.replicate.set`, not `setAll`) — enough for a game's own UI (e.g. "you've been flagged,
please play fair") without exposing raw sample data, which never replicates to any client at all.

### API

```lua
export type MovementAPI = {
  startRun: (player: Player, runId: string) -> (),
  endRun: (player: Player, runId: string) -> (eligible: boolean, strikes: { Strike }),
  teleport: (player: Player, cframe: CFrame) -> (),                 -- server-side move; exempt by construction
  exempt: (player: Player, seconds: number, reason: string) -> (),  -- e.g. a cutscene or a game's own mover
  strikes: (player: Player) -> { Strike },
  lastValid: (player: Player) -> CFrame,                            -- last sample that passed every check
  registerVolume: (tag: string, kind: "hazard" | "noEntry" | "checkpoint") -> (),
  setSpeedCap: (player: Player, studsPerSec: number?) -> (),        -- nil clears the per-player override
  setResponse: (check: CheckName, response: "log" | "strike" | "resetPosition" | "disqualifyRun") -> (),
}
export type Strike = { reason: CheckName, at: number, details: { [string]: any } }
export type CheckName = "speed" | "teleport" | "volumeSweep" | "noGround" | "wallSweep" | "riseSpeed"
```

```lua
api.signals.Strike(player: Player, reason: CheckName, details: { [string]: any })
api.signals.RunDisqualified(player: Player, runId: string, reason: CheckName | "manual")
```

- `startRun`/`endRun` are **optional** scaffolding: a game that has no "run" concept (a free-roam
  carry game, say) never calls them, and Movement still validates every sample and fires `Strike`
  regardless; `endRun` just folds the strikes accumulated since `startRun` into one
  `eligible`/not verdict (`eligible = #strikesSinceStart == 0` under the default `response`, or
  per the game's own policy read from `strikesSinceStart`).
- `teleport`/`exempt` are the **only** legitimate way a server-side move avoids a teleport strike:
  `teleport` is instantaneous and resets the anchor used by the "stale sample after a server move"
  rule (below); `exempt(player, seconds, reason)` suspends every check for that long (a cutscene,
  a server-driven cinematic move, a cannon/launcher minigame a game builds itself). Both log
  `reason` so a reviewer can audit every exemption a game grants.
- `registerVolume` is additive to `config.volumes` for runtime-tagged geometry (parity with
  Carry's `registerCarriable`).

### What's sampled, and when

Movement samples each player's character root at `sampleHz` (default 10 Hz) from
`ctx.lifecycle.onTick(1/sampleHz, ...)`. Each sample records: position, horizontal speed (from the
delta to the last sample, not from `AssemblyLinearVelocity`, which a client-owned character can
report however it likes — speed is **computed server-side from two server-observed positions**,
never read off a velocity field), vertical speed the same way, and `Humanoid:GetState()`
([HumanoidStateType]) to recognize `Seated`, `Climbing`, `PlatformStanding`, `Dead`, `Ragdoll` as
states the checks below treat specially.

### Checks (each independently configurable, each with its own planted sim case)

| Check | Rule | Legitimate exemption |
|---|---|---|
| **Speed cap** | horizontal distance / dt > `speedCap * speedCapSlack` (+ platform allowance, below) | lag allowance (`lagAllowanceSeconds`) absorbs a freeze-then-catch-up without inflating the *per-sample* distance budget the way a long-lived "distance budget that refills" model would (simpler to reason about and spec: no refill-rate tuning surface, one slack multiplier) |
| **Teleport cap** | distance moved in one sample exceeds `teleportCapStuds` for that sample's dt | the same lag allowance, plus: a sample taken within one `teleportCapStuds`-equivalent reach of a just-issued `teleport`/respawn/seat-exit target is **not** compared against the pre-move position at all (it's anchored to the new target instead — see "server moves" below) |
| **Path sweep (volumes)** | the straight segment between two consecutive samples, each endpoint and `wallSweep.maxSteps` points along it, is tested against every tagged `hazard`/`noEntry`/`checkpoint` volume at the **interpolated time** of that point (so jumping or teleporting past a volume between samples still counts as passing through it) | none — this check has no legitimate reason to skip a volume; its only generosity is the step count catching a fast-but-legal sprint through a volume's full footprint, not shortening the volume |
| **Ground raycast (flying/floating)** | no hit within `groundCast.length` below the root **and** the sample isn't inside the legal `jumpArc` envelope (rise detected within `jumpArc.detectSeconds`/first two airborne samples, height within the arc implied by `riseSpeedCap`/gravity plus `airHeightSlack`, `airGraceSeconds` of replication-timing slack) | `Seated`/`Climbing`/`PlatformStanding` Humanoid states are excluded outright (a vehicle, a ladder, a moving platform are not "flying"); a platform the player is standing on per `platform.marginStuds`/`graceSeconds` moves the ground reference to the platform's own surface, not world-down |
| **Wall sweep (noclip)** | the same interpolated-path check as the volume sweep, but against a `CanCollide = true` geometry test (a Blockcast along the segment, filtered to exclude the player's own character and every carriable/egg-equivalent object) rather than tagged volumes | none beyond the step-count's own generosity; a legitimately-clipping cosmetic effect part must not be `CanCollide = true` in the first place (a content bug, not an anti-cheat exemption) |
| **Rise-speed cap** | vertical speed upward exceeds `riseSpeedCap` outside the legal jump/fall arc | the same jump/fall arc and platform allowance as the ground check (they're the same arc math, checked from two angles) |

**Platform allowance, generalized from the real game's fix history:** `maxPlatformSpeed` (the
fastest moving platform's configured speed) is added to `speedCap`/`teleportCapStuds` **only**
while the server's own platform-motion source (a game-supplied `platformVelocityAt(part, time) ->
Vector3` callback, registered with `Movement.registerPlatformSource`, generalizing the private
geometry hook a specific game used) says the sample is within `platform.marginStuds` of a moving
platform the character is standing on (by `Humanoid:GetState() == PlatformStanding` or ground-cast
hit on a tagged platform), and for `platform.graceSeconds` after leaving it (so a jump off a moving
platform keeps its momentum allowance briefly, matching how jumping off a real-world moving
platform keeps your momentum). **Without a registered platform source, moving platforms get no
speed allowance at all** — a documented limitation (known-issues entry below), not a silent false
positive: a game with moving platforms and Movement enabled must call
`Movement.registerPlatformSource`, or expect strikes on them.

### Server moves: `teleport`, respawn, seats, platforms

A "stale sample after a server move" rule (generalized from the real game's fix history) governs
every discontinuity Movement itself causes or is told about:

- **`Movement.teleport(player, cframe)`** sets an **anchor** `{ target = cframe, issuedAt = now,
  seen = false }`. The next sample within `teleportCapStuds`-equivalent reach of `target` clears
  the anchor and becomes the new baseline (no strike, however far it was from the *pre-teleport*
  position). A sample farther than that reach from `target` while the anchor is still open is
  **ignored**, not struck (it's stale — the client hasn't caught up to the move yet). If no sample
  lands within reach inside `exemptDefaultSeconds` (reusable here as `anchorTimeoutSeconds`),
  Movement **re-issues the same teleport** (never a strike for the player; this is a server
  catch-up mechanism, capped at a small retry count so a genuinely stuck client doesn't loop
  forever — surfaced as a `Strike("teleport", { retriesExhausted = true })` only past that cap, so
  a reviewer can see it happened).
- **Respawn:** `Humanoid.Died` starts `exempt` automatically for `exemptDefaultSeconds` (a death
  is always a legitimate discontinuity) and the next `CharacterAdded`'s root is treated as a fresh
  `teleport` anchor at the spawn point — but **only once that body is actually parented in
  Workspace**, matching the generalized fix: a body whose spawn placement hasn't landed yet is not
  sampled as "still at the old position" and struck for not having moved.
- **Seats/vehicles:** `Humanoid:GetState() == Seated` suspends every positional check for that
  player (a seated character's root motion is the seat's, which the game's own vehicle/seat code —
  outside this kit — is responsible for, per the "nothing is special" rule: Movement doesn't know
  what a seat is for, only that `Seated` means "don't check me").
- **Moving platforms:** not a discontinuity at all, handled by the platform allowance above, not
  by exemption (a continuously moving reference frame, not a jump).

### Response policy

`response` (global default) or per-check via `setResponse`: `"log"` (record the `Strike` signal
and nothing else — the default, so turning Movement on never changes gameplay until a game opts
in), `"strike"` (count toward `maxStrikesBeforeKick` and fire `Strike`), `"resetPosition"` (also
teleport the player back to `lastValid`, itself exempt from re-triggering the same check),
`"disqualifyRun"` (also fires `RunDisqualified` for the player's current `startRun`, if any, and
marks it ineligible — this is the hook Carry's `carrierDisqualified` drop rule listens to).
`maxStrikesBeforeKick` is **off by default** (`0`) per the round prompt; a game that wants kicks
sets it explicitly and understands the false-positive budget below before doing so.

### Guardrails

- **`remotes`**: Movement has no client-callable action by default — every check runs
  server-side from server-observed positions and `Humanoid` state, never from a client message.
  (A console command surfaces live samples for debugging, gated the usual `ctx.isStudio` way.)
- **`special`**/**`modules`**: Movement never requires Carry or any other kit; `registerVolume`/
  `registerPlatformSource` are the only coupling surfaces, both public and additive.
- **`numbers`**: every threshold above is `config`, matching hard rule 5.

### Anti-cheat model

**What's caught (each with a planted sim case, see design-plan.md):**
- a 10-stud (or any configured-threshold) teleport past a hazard volume — caught by the teleport
  cap (strikes at once) **and independently** by the path sweep (the interpolated segment crosses
  the volume regardless of whether the jump itself also strikes as a teleport);
- floating or hovering over a gap — caught by the ground raycast once outside the legal jump/fall
  arc;
- plain speed-walking/speed-hacking above the cap — caught by the speed check;
- noclip through a wall — caught by the wall sweep;
- a fly hack (sustained upward motion with no jump arc) — caught by the rise-speed cap and the
  ground raycast together (a fly hack that stays low enough to dodge the rise cap still fails the
  ground check once it drifts past `groundedDistance`).

**What's not caught, honestly:**
- a client that reports a *physically plausible* position for its character but lies about
  something **not** positional (e.g., an input state Movement doesn't look at) — out of this
  module's scope by design; Movement only validates motion.
- a modified client's own `Humanoid` state reporting (e.g., forging `Seated` to buy an exemption)
  — mitigated, not eliminated, by checking `Humanoid:GetState()` through the server's own
  replicated `Humanoid` (a server-side Instance property, not a client-sent value: a client cannot
  set another script's read of `Humanoid.SeatPart`/`GetState()` without actually sitting in a real
  `Seat`/`VehicleSeat` the server also sees occupied) — so this is a correctly-trusted server read,
  not a client claim, and the "what's not caught" risk is narrower than it sounds: it would need an
  actual exploit against the engine's own seat-occupancy replication, which is outside any kit's
  reach.
- extremely short, sub-sample-interval exploits (a teleport and back within one `sampleSeconds`
  window) are invisible to a 10 Hz sampler by construction; raising `sampleHz` trades this for
  tick-budget cost (see Movement's half of the budget below) — documented as a known limitation,
  not silently assumed away.

**False-positive budget (design target, verified in design-plan.md's planted sims, not yet run):**
a real player on a 300 ms connection with jitter, jumping normally, riding moving platforms (with
`registerPlatformSource` wired), respawning, and being server-teleported **gets zero strikes**
across every sim scenario; a worst-case single stretch of movement is allowed up to `speedCapSlack`
(35%) over the nominal cap before it counts as a strike at all, which is deliberately generous
(the real game's generalized fix history shows plain speed hacks up to ~1.76× staying strike-free
when a platform allowance leaked outside its intended window — this design's platform allowance is
scoped tighter, only while actually standing on/just having left a *registered* platform, specifically
to avoid repeating that regression). The honest remaining false-positive risk is a game that never
calls `registerPlatformSource` but has fast moving platforms: those will strike real players, which
is why the docs above call it out as a required call, not a nice-to-have.

### Budget: 50 players sampled at 10 Hz, raycasts counted

Per sample tick per player: one ground-cast (`Blockcast`, O(1) in geometry complexity at this
kit's scale — a single box cast, not a scene-wide query), one wall-sweep segment test when the
player moved since the last sample (skipped entirely for a stationary player — no motion, nothing
to sweep), and the volume-sweep's up to `wallSweep.maxSteps` point tests against only the tags a
game actually registered in `volumes` (an empty `volumes` table costs nothing beyond the loop
bounds check). At 50 players × 10 Hz that is at most 500 ground-casts/second and up to 500 ×
`maxSteps` (default 16) = 8,000 volume/wall point tests/second, both bounded, server-side-only
operations with no client-visible network cost (nothing here is replicated per sample — only
`Strike`/`extra.movement` on an actual violation, matching Carry's "send on change, not on tick"
discipline). The bench variant (design-plan.md) models exactly this: 50 players walking a scripted
path with zero violations (the floor) plus a periodic scripted cheat injection, to catch both the
steady-state cost and a worst-case spike.

## Overrides

Both modules follow the five override levels (`docs/philosophy.md` §2, `module-api.md` §11):
1. **Defaults:** list `Carry`/`Movement` in `GameConfig.modules` with no config — Carry does
   nothing until a carriable tag exists in `config.carriables`; Movement validates every player at
   the defaults above (response `"log"` — invisible until a game raises it).
2. **Config:** every table above.
3. **Replace a piece:** a game's own `platformVelocityAt` source; a custom wobble client renderer
   (the `Wobble` signal is public, so a game can ignore the kit's default cosmetic entirely and
   drive its own).
4. **Switch off:** leave either module out of `modules`; Carry works with Movement absent
   (falls back to raw character roots) and Movement works with Carry absent (it's a general
   movement validator any game code can use, not Carry-specific).
5. **Write your own:** a game can skip both and write a bespoke carry/anti-cheat module on the
   same public API if this kit's shape doesn't fit (hard rule 7, "nothing is special" cuts both
   ways — these two modules get no private hooks the next third-party module couldn't also get).
