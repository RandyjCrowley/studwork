# Quests kit: Quests and Goals

Two normal kit modules on the public module API ([module reference](../module-reference.md)):

- **Quests:** config-defined quests (daily, weekly, story chains, one-time, repeatable, event),
  progressed only by the server, claimed exactly once inside one framework transaction, with a quest
  board screen, a HUD tracker and claim toasts.
- **Goals:** the first-session goal chain and the next-goal pointer ("no tutorial wall, one arrow to
  the next goal"): a HUD pill and one world beam (with an off-screen edge arrow) toward the current
  goal, a game-supplied "what's next" after the chain, and one analytics funnel step per goal.

Code: `packages/kits/quests/Quests/` and `packages/kits/quests/Goals/` (`module.luau`, `server/`,
`client/`, `shared/`, `net.blink`; Rojo `ReplicatedStorage.Modules.<Name>`,
`ServerScriptService.Modules.<Name>`, generated into every project by `tools/sync-projects`). Added in
v1.8.0. Both declare `framework = "^1.7.0"`. Each works without the other: Goals needs no Quests (game
calls and source thresholds), and Quests needs none of Economy, Inventory, Rarity, Rebirth, Streak or
Leaderboards unless its config references them. Entries marked **(contract)** belong in
[kit-contract.md](../kit-contract.md).

```lua
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Quests = require(Modules:WaitForChild("Quests"):WaitForChild("module"))
local Goals = require(Modules:WaitForChild("Goals"):WaitForChild("module"))
```

**The server is authoritative.** No client action advances a quest or a goal, except acknowledge
objectives and goals the config marks client-completable (`kind = "ack"`, "opened the shop"). Those
are rate-limited, never complete a quest that has no server objective, and never grant anything by
themselves. There is no Robux anywhere in this kit: no paid rerolls, skips or passes.

## Quick start

`GameConfig.modules` gets `Quests` (and `Economy` here, because a reward and an objective use it):

```lua
-- GameConfig.config (Balance.luau)
Quests = {
	daily = { count = 3, rerollsPerSlot = 1 },
	quests = {
		collectCoins = { kind = "daily", objectives = { { kind = "source", source = "currencyEarned", target = 250 } },
			reward = { { kind = "currency", amount = 100 } } },
		openCrates = { kind = "daily", objectives = { { kind = "counter", key = "crateOpened", target = 3 } },
			reward = { { kind = "currency", amount = 150 } } },
		visitShop = { kind = "daily", weight = 2, objectives = { { kind = "counter", key = "shopVisit", target = 1 } },
			reward = { { kind = "currency", amount = 50 } } },
	},
},
-- game module (server): progress only ever comes from the server
Quests.progress(player, "crateOpened")          -- +1 to every active objective with that key
local ok, reason = Quests.claim(player, "openCrates") -- the board's Claim button calls the same through an action
-- spec (mirrored by packages/kits/quests/tests/QuestsQuickStart.spec.luau)
local h = StudWork.test.harness({ modules = { Economy, Quests }, config = { Quests = cfg, Economy = econ } })
local p = h:addPlayer({ userId = 1 })
```

Goals with no Quests:

```lua
Goals = { chain = {
	{ id = "firstCoins", check = { source = "currency", atLeast = 50 }, target = { tag = "CoinSpot" }, funnel = "FirstCoins" },
	{ id = "buyUpgrade", check = { call = true }, target = { path = "Workspace.Shop.Counter" }, funnel = "FirstUpgrade" },
} },
-- game module: Goals.complete(player, "buyUpgrade") when the upgrade is bought
-- after the chain: Goals.setNext(function(player) return { text = "game.next.rebirth", target = { tag = "RebirthPad" } } end)
```

---

# Quests

## Config (`config.Quests`)

| Key | Default | Meaning |
|---|---|---|
| `flag` | none | a feature flag ([environments](environments.md)); while off nothing is progressed, claimed, rotated or written, every call refuses with `"disabled"`, and the replicated board is empty. An undeclared flag is a boot error |
| `quests` | `{}` | `{ [questId] = Quest }` (below). `questId` matches `^[%w_]{1,32}$` |
| `chains` | `{}` | `{ [chainId] = { questId, ... } }`: ordered story steps; each step is a quest of kind `"chain"`. `chainId` matches `^[%w_]{1,32}$` |
| `daily` | `{ count = 3, rerollsPerSlot = 1 }` | `count` 0..6 daily quests dealt per player per day from the `daily` pool; `rerollsPerSlot` 0..3 free rerolls per slot per day (0 turns rerolls off) |
| `weekly` | `{ count = 2, rerollsPerSlot = 0 }` | the same for the week |
| `poolVersion` | `1` | integer >= 1, part of the deal seed. Bump it when you change a pool and want periods not yet dealt to use a fresh deal; a set already dealt and saved is never re-dealt |
| `utcOffsetHours` | `0` | the time zone days and weeks are counted in, -14..14 (the framework's convention, as in Streak and Leaderboards). The reset is local midnight there, for every player at once: `-5` resets at 05:00 UTC |
| `weekStartsOn` | `"monday"` | `"monday"` or `"sunday"` |
| `autoClaim` | `false` | claim automatically when a quest completes (per quest: `Quest.autoClaim`). Off by default: the claim moment is the reward, and it brings the player to the board |
| `waitingMax` | `6` | 0..12: completed but unclaimed daily and weekly quests kept, claimable, after their period ends (oldest dropped first) |
| `pinMax` | `3` | 0..5 quests a player can pin to the HUD tracker |
| `foldSeconds` | `30` | 5..120: pending progress joins the save at least this often per player (staggered), see [Batching](#batching-progress) |
| `replicateSeconds` | `1` | 0.25..5: the shortest interval between two live-progress sends to one player |
| `sourcePollSeconds` | `5` | 1..60: how often a registered source without a `changed` signal is re-read, only for players with an active objective on it |
| `rotatePerTick` | `10` | 1..100: players moved to a new period per framework tick after a reset (spreads the work) |
| `maxAmount` | `1000000` | the largest `amount` one `progress` call accepts |

**Quest** (`quests[questId]`):

| Field | Default | Meaning |
|---|---|---|
| `kind` | required | `"daily"`, `"weekly"` (dealt from the pool), `"chain"` (a step in `chains`), `"oneTime"`, `"repeatable"`, `"event"` |
| `objectives` | required | 1..4 objectives (below); the quest is complete when every objective is |
| `reward` | `{}` | 0..4 rewards (below), granted together in the claim's transaction |
| `title` | `"Quests.quest.<id>"` | a string key ([localization](localization.md)); the module's `strings` function gives the English default = the id until the game sets it |
| `text` | none | an optional description key |
| `weight` | `1` | `daily`/`weekly`: pool weight, a finite number > 0 |
| `requires` | none | `{ quests = { questId }?, rebirths = number?, items = { itemId }? }`: the quests claimed, `Rebirth.count` at least this, each item owned (Inventory). An unmet requirement keeps a quest out of the deal and `"locked"` elsewhere |
| `cap` | `1` | `repeatable`: claims per `period`, 1..100 |
| `period` | `"daily"` | `repeatable`: `"daily"` or `"weekly"` |
| `event` | none | `event` (required there): an id in `GameConfig.events` |
| `offer` | `"auto"` | `oneTime`/`repeatable`: `"auto"` (active once unlocked) or `"grant"` (active only after the game calls `Quests.grant`, e.g. an NPC hands it out) |
| `autoClaim` | `config.autoClaim` | per-quest override (never for a quest with an `ack` objective) |
| `retired` | `false` | never offered again, but kept so old claims still count; retire a `oneTime` quest instead of deleting it (a deleted id is forgotten, so re-adding it would let it be claimed again) |
| `funnel` | none | an analytics funnel step (`ctx.analytics.funnel`) logged on this quest's first claim |

**Objective:**

| `kind` | Fields | Completes when |
|---|---|---|
| `"counter"` | `key` (`^[%w_]{1,32}$`), `target` | `Quests.progress(player, key, amount)` adds up to `target` |
| `"source"` | `source`, `target`, `params?` | an **add** source reports amounts adding up to `target` (built-ins below) |
| `"threshold"` | `source`, `target`, `params?` | a **value** source reads at least `target` (for `leaderboardRank`: at most `target`) |
| `"ack"` | `key` | the client sends `ackQuest(key)` (rate-limited) while the quest is active |

`target` is an integer 1..1e9. `label` (optional, any kind) is a string key for the objective's line.

**Built-in sources** (each needs its module enabled; a quest naming one whose module is off is a
boot error naming the quest and the module to add):

| Source | Mode | Needs | `params` | Reads |
|---|---|---|---|---|
| `currencyEarned` | add | Economy | `currency?` (default primary) | `CurrencyChanged` with `delta > 0`, except deltas whose reason starts with `"Quests:"` (quest rewards don't feed quests) |
| `itemCollected` | add | Inventory (+ Items for `rarity`) | `item?`, `rarity?` | `ItemAdded`, 1 per copy matching every given param, except copies whose `source` starts with `"Quests:"` |
| `rebirthDone` | add | Rebirth | none | `Rebirthed`, 1 per rebirth |
| `currency` | value | Economy | `currency?` | `balance(player, currency)`, re-read on `CurrencyChanged` |
| `rebirths` | value | Rebirth | none | `count(player)`, re-read on `Rebirthed` |
| `streakDay` | value | Streak | none | `get(player).day`, re-read on `StreakAdvanced` |
| `itemOwned` | value | Inventory | `item` | copies of `item` in `list(player)`, re-read on `ItemAdded`/`ItemRemoved` |
| `leaderboardRank` | value | Leaderboards | `board` | `rank(player, board)` (nil = not ranked = not done), re-read on `BoardRefreshed` |

A game adds **value** sources with the `registerSource` extension (below). For **add** amounts the
game just uses counters (`progress`).

**Reward:**

| `kind` | Fields | Granted with (inside the claim tx) | Needs |
|---|---|---|---|
| `"currency"` | `amount` (integer >= 1), `currency?` | `ctx.depsTx[Economy].grant(tx, amount, "Quests:<questId>", currency)` | Economy |
| `"item"` | `item`, `count?` (1..10) | `ctx.depsTx[Inventory].add(tx, item, { source = "Quests:<questId>" })` per copy | Inventory |
| `"roll"` | `table` | `ctx.depsTx[Rarity].roll(tx, table, nil, { grant = true, reason = "Quests:<questId>" })`: a **free** roll at luck 1 through Compliance, from a table whose odds Rarity already discloses (`extra.odds`); the board shows an Odds button for it | Rarity + Inventory |
| `"custom"` | `handler`, `params?` | the game's `registerReward(handler, fn)` handler, called as `fn(tx, player, params, questId)` | the registration |

A reward with no Robux or paid currency in it can't become a paid random item: the claim tx is not
a purchase and spends nothing, so Compliance treats the roll as free and the paid-random rules
(`ArePaidRandomItemsRestricted`, luck disclosure) don't apply to it. A custom handler that spends a
paid currency is refused by Economy as everywhere else.

### Config validation (at boot)

Run in Quests' `start`, after every module's `init` (so the `registerSource`/`registerReward`
extensions are in), with all problems reported together, each naming the quest, chain or key. Any
problem fails the boot (closed, like every boot error):

- unknown `kind`, objective `kind`, reward `kind`; a bad id; 0 or more than 4 objectives or rewards;
- a `source` that is neither built in nor registered, a built-in whose module isn't enabled, a
  `threshold` on an add source or a `source` objective on a value source, a missing `params.item` /
  `params.board`;
- a reward `handler` nobody registered; an `item` that `Items.get` doesn't know; a `roll` table that
  `Rarity.getOdds` doesn't know; a reward module that isn't enabled;
- a quest whose objectives are all `ack` (an acknowledge can't complete a quest on its own);
  `autoClaim = true` on a quest with an `ack` objective;
- chains: a step id that isn't a quest (dangling), a step whose kind isn't `"chain"`, a `"chain"`
  quest in no chain or in two, an empty chain, a step listed twice;
- `requires`: an unknown quest id, a quest requiring itself, a requirement cycle, `rebirths` without
  Rebirth, `items` without Inventory or with an unknown item;
- `weight` not finite or <= 0; `daily.count` (`weekly.count`) larger than the number of
  non-retired quests of that kind; `cap` out of range; an `event` quest whose id isn't in
  `GameConfig.events` (`ctx.gameConfig.events`);
- schema errors (types, ranges) come from the framework's config check as usual.

## Periods, the deal and rerolls

**Periods** are counted on the framework clock (`ctx.now()`, module-api §19.2; the harness and the
sim move it), in `utcOffsetHours`, the same way Streak and Leaderboards count them:

```
day    = floor((now + utcOffsetHours * 3600) / 86400)            -- the daily period id
week   = floor((day + s) / 7) * 7 - s,  s = 3 (monday) or 4 (sunday) -- the weekly period id: the day index of the week's first day
endsAt = (periodId + days) * 86400 - utcOffsetHours * 3600       -- days = 1 or 7; a period is [startsAt, endsAt)
```

There is one boundary per game, not one per player: a client's clock is never asked (it could be
set to anything), and the same boundary on every server makes a server hop change nothing.

**The deal** (`daily` and `weekly`). When a player's saved period id differs from the current one
(on load, on any call, or on the tick after a reset), the period's set is dealt in one transaction:

1. Completed-but-unclaimed quests of the old period move to `waiting` (at most `waitingMax`, oldest
   dropped). Pending progress for the old quests is dropped (completions are never pending, see below).
2. The **eligible pool** = quests of that kind, not `retired`, with `requires` met, sorted by id.
3. For slot `s = 1..count`: draw from the pool minus the quests already dealt this period, with
   `seed = fnv1a32(userId .. "|" .. kind .. "|" .. periodId .. "|" .. poolVersion .. "|" .. s .. "|" .. 0)`.

The draw: `x = seed` (or `0x9E3779B9` if 0); `x = xorshift32(x)` (`x ^= x << 13; x ^= x >> 17; x ^= x << 5`,
32-bit, `bit32`); `u = x / 2^32 * totalWeight`; walk the candidates in id order and take the first
whose running weight sum exceeds `u`. `fnv1a32` is FNV-1a over the UTF-8 bytes (offset
`2166136261`, prime `16777619`; the multiply is done as `(h << 24) + h * 403` mod 2^32 so it stays
exact in doubles). The algorithm is pure (`Quests/shared/Deal.luau`) and pinned by a spec with known
values, so every server, the harness and the sim deal the same set.

The dealt set is **saved**, and a saved set for the current period is never re-dealt: a rejoin or a
server hop shows the same quests with the same progress. The seed only matters when there is no
saved set yet (a new period, or a save from before the period that was rolled back by a crash): it
then deals the same set again. A quest removed from config is dropped from the slot on load and the
slot is refilled with the same seed formula (`rerollIndex` unchanged), so the refill is
deterministic too.

**Rerolls.** `reroll(player, kind, slot)` replaces an active, not-yet-complete slot quest. The new
quest is drawn with `rerollIndex = n` (the slot's n-th reroll this period) from the eligible pool
minus every quest dealt or shown this period (`seen`), so a reroll can't bring back a quest the
player rerolled away. Each slot has `rerollsPerSlot` free rerolls per period; the count is saved
with the set. Because the result is a function of (user, period, slot, n), a rejoin, a server hop
or a crash that rolls the save back can't give a different reroll result or a free extra one.
Progress on the replaced quest is discarded. An empty remaining pool refuses with `"pool_empty"`.

**Chains** have one active step per chain: the first step not yet claimed whose `requires` are met.
Claiming step k activates step k+1 in the same transaction. **oneTime** quests are active from the
moment they unlock (or `grant`) until claimed. **repeatable** quests reset their progress after each
claim and refuse with `"cap_reached"` after `cap` claims in the current `period`. **event** quests
are active while `ctx.events.isActive(event)`; their progress and claim belong to the event's
window (below) and reset with the next window.

**Event quests** read only the framework's public surface: `ctx.events.isActive(id)`,
`ctx.signals.framework.EventStarted` / `EventEnded` (the `EventContext` with `id`, `startedAt`,
`endsAt`) and `ctx.gameConfig.events`. Quests never calls `ctx.events.schedule` (one handler per event
belongs to the game). The window key is `startedAt` for an event with a `schedule` (derived from the
clock, so every server agrees), and `"d" .. day(startedAt)` for an event that is only ever triggered
by hand (servers start those at different times), so a server hop during a hand-triggered event
can't open a second claim the same day.

## API (server)

All functions return immediately (nothing yields). A refused call returns `(false, reason)`, never
errors, except programming errors (a non-player, a non-string id), which error with the function
name.

- `progress(player, key: string, amount: number?) -> boolean` **(contract)**: adds `amount`
  (default 1; finite, > 0, <= `maxAmount`, floored to an integer >= 1) to every active `counter`
  objective with that `key`. `true` when at least one objective moved. `false` when nothing matched,
  for a bad amount, an unloaded player or while the flag is off. Batched in memory
  ([Batching](#batching-progress)).
- `claim(player, questId: string) -> (boolean, string?)` **(contract)**: grants the quest's rewards
  and records the claim in **one** `ctx.tx` (below). Reasons: `"disabled"`, `"not_loaded"`,
  `"unknown_quest"`, `"not_active"` (not dealt, locked, not granted, or its event window is over),
  `"not_complete"`, `"claimed"` (already claimed in this period, window or ever for oneTime/chain),
  `"cap_reached"`, `"inventory_full"`, `"reward_failed"` (a grant returned false: unknown currency,
  item refused, roll refused). A refused claim changes nothing. Waiting quests (`waiting`) are claimed
  by the same call.
- `reroll(player, kind: "daily" | "weekly", slot: number) -> (boolean, string)` **(contract)**: the new
  quest id, or a reason: `"disabled"`, `"not_loaded"`, `"bad_kind"`, `"bad_slot"`, `"no_rerolls"`,
  `"slot_done"` (the slot's quest is complete or claimed), `"pool_empty"`.
- `active(player) -> { QuestView }` **(contract)**: frozen; every quest the player can see now, board
  order (daily slots, weekly slots, chains, oneTime, repeatable, event, waiting). Empty for an
  unloaded player.
- `state(player, questId) -> QuestState?` **(contract)**: frozen; nil for an unknown id.
- `def(questId) -> Quest?` **(contract)**: the frozen, validated config entry (with defaults filled
  in), nil for an unknown id. No player needed; Goals uses it to validate its `quest` checks.
- `grant(player, questId) -> (boolean, string?)` **(contract)**: makes an `offer = "grant"` quest
  (oneTime or repeatable) active for this player, e.g. when the game's NPC hands it out. Server only
  (no action exists). Reasons: `"disabled"`, `"not_loaded"`, `"unknown_quest"`, `"not_grantable"`,
  `"locked"` (requirements), `"already_active"`, `"claimed"` (a oneTime already claimed).
- `pin(player, questId, on: boolean) -> (boolean, string?)`: adds or removes a quest on the HUD
  tracker. Reasons: `"disabled"`, `"not_loaded"`, `"unknown_quest"`, `"not_active"`, `"pin_limit"`.
- **extensions** **(contract)**, callable during `init` (through `ctx.depsExt[Quests]`), because
  boot validation runs in `start`:
  - `registerSource(name: string, spec: { read: (player) -> number?, changed: SignalLike? })`: a
    **value** source for `threshold` objectives. `read` must not yield (it's called inside
    transactions); nil means "no value yet". `changed` is anything with `:Connect(fn(player))`;
    without it the source is polled every `sourcePollSeconds` for players with an active objective
    on it. A built-in name or a second registration errors.
  - `registerReward(handler: string, fn: (tx, player, params, questId) -> ())`: a game reward. It
    runs inside the claim transaction and writes only through `ctx.section(tx)` of the registering
    module and `ctx.depsTx`; an error discards the whole claim (nothing granted, nothing recorded,
    `claim` returns `(false, "reward_failed")`). A second registration errors.
- **signals** **(contract)**, fired after the commit:
  - `Progressed(player, questId, values: { number })`: at most once per quest per player per
    `replicateSeconds` (coalesced; not once per `progress` call);
  - `Completed(player, questId)`: once per completion (per period for daily/weekly/repeatable/event);
  - `Claimed(player, questId, rewards: { Reward })`: once per claim;
  - `Rotated(player, kind: "daily" | "weekly", periodId: number)`: after a new set is dealt.
- **txApi:** none. **purchaseOps:** none (no Robux in this kit).
- **Console** (`quests ...`): `quests state [userId]` (read-only, Studio or admins);
  `quests progress <key> <amount> [userId]`, `quests complete <questId> [userId]` (fills every
  objective through the same path as server progress) and `quests timeshift <seconds>` (shifts the
  module's period clock, in memory, for this server) are **Studio only** (`ctx.isStudio`), refused
  anywhere else. The console is the framework's server-side `StudWorkConsole` BindableFunction: no
  client can call it.

Types (`Quests/shared/Types.luau`):

```lua
export type QuestView = {
	id: string, kind: string, status: "active" | "complete" | "claimed",
	slot: number?, periodId: number?, endsAt: number?, rerollsLeft: number?,
	claims: number?, cap: number?, pinned: boolean, waiting: boolean?,
	objectives: { { kind: string, key: string?, source: string?, value: number, target: number } },
	reward: { any }, -- the frozen config rewards
}
export type QuestState = {
	status: "locked" | "available" | "active" | "complete" | "claimed" | "inactive",
	values: { number }?, claims: number?, periodId: number?,
}
```

`"available"` = an `offer = "grant"` quest that is unlocked but not granted; `"inactive"` = a daily
or weekly quest not dealt to this player this period, or an event quest outside its window.

## Actions (client to server)

| Action | Arguments (Blink) | Limit | Server checks |
|---|---|---|---|
| `claimQuest` | `questId: string(1..32)` | rate 2/s, burst 4 | the id is a configured quest (looked up in config: the client's string is never used past the lookup); then `claim` |
| `rerollQuest` | `kind: enum("daily","weekly")`, `slot: u8` | rate 1/s, burst 2 | `1 <= slot <= count`; then `reroll` |
| `pinQuest` | `questId: string(1..32)`, `on: boolean` | rate 2/s, burst 4 | as `pin` |
| `ackQuest` | `key: string(1..32)` | rate 1/s, burst 3 | the key is an `ack` key in config; completes matching `ack` objectives of active quests once each; never claims (quests with an `ack` objective are never auto-claimed) |

All four are declared in `Quests/net.blink`; the framework routes, rate-limits and `pcall`s them and
holds them until the player's data is loaded (module-api §9). There is no action that adds progress,
completes a quest or grants one. Handlers pass the config's own id (`def.id`) downstream, never the
client's string, which also keeps the `textfilter` lint check quiet.

## Claims: exactly once

A claim is one `ctx.tx(player, fn)`:

1. fold this player's pending progress for the quest into the working copy;
2. check `status == complete` and the claim record for this period/window (or `done[questId]` for
   oneTime and chain);
3. write the claim record (`status = claimed`, `claims += 1`, `done[questId] = now`, the next chain
   step) **and** grant every reward through `ctx.depsTx` / the registered handler, in the same tx;
4. any refusal or error inside discards the whole working copy (nothing granted, nothing recorded);
   `tx.after` fires `Claimed`, the funnel step and the replication update.

The tx doesn't yield, and one tx per player runs at a time, so:

| Case | Why it grants once |
|---|---|
| Double-tapped Claim (two actions in one frame) | the second tx runs after the first committed and sees `claimed` |
| Two servers | the framework's session lock: one server owns the save; another loads only after release |
| A save failure | the claim record and the grant are in the same in-memory commit; the framework retries the save. Both are saved or neither is |
| Server shutdown mid-claim | a tx can't be interrupted (no yield); `onShutdown` folds pending progress, then the framework's final save writes the claim and the grant together |
| A server crash after the claim | both are lost together (the save before the claim loads); the quest is complete again and claimable once |
| Rejoin on another server | that server loads the save with the claim record |
| A waiting quest | its claim record is in `waiting`; claiming removes it in the same tx |
| A reroll racing a claim | both are txs on the same player; the reroll refuses a complete slot (`"slot_done"`) |

## Batching progress

`progress` never writes the save. Per player, the server keeps an index `key -> { (questId,
objective) }` over the active quests (rebuilt on deal, claim, reroll, grant and load) and a
`pending` table of increments.

- An increment that **doesn't** complete an objective stays in memory. Pending progress joins the
  section in one `ctx.data.update` per player every `foldSeconds`, on the player's own staggered phase
  (`userId % foldSeconds`), plus before any claim, reroll or deal (inside that tx), on leave
  (`onPlayerRemoving`, before the final save) and on shutdown.
- An increment that **completes** an objective is folded at once in a tx (with the rest of the
  quest's pending progress), so a completion is never pending: the save has it as soon as the
  framework next saves, and `Completed` (and `autoClaim`) follow the commit.
- The live values go to the client through `extra.prog` at most every `replicateSeconds`.
- **What a crash loses:** at most `foldSeconds` of non-completing increments, like the rest of the
  session since the last autosave. Never a completion that was committed, never a claim.
- Value sources are re-read only for players with an active objective on that source, on the
  source's signal or poll; a threshold that is met is a completion (folded at once).

## Save data

Section `quests`, version 1, **not replicated** (`replicate = false`; the client gets `extra`):

```lua
{
	day  = { id = -1, slots = {}, seen = {} }, -- slots[i] = { q = questId, n = { numbers }, s = 0|1|2, r = rerollsUsed }
	week = { id = -1, slots = {}, seen = {} }, -- s: 0 active, 1 complete, 2 claimed; seen = { [questId] = true } this period
	prog  = {}, -- [questId] = { n = { numbers }, s = 0|1|2, p = periodId | windowKey?, k = claimsThisPeriod? } (chain, oneTime, repeatable, event)
	done  = {}, -- [questId] = claimedAt (oneTime and chain steps; read by `requires.quests`)
	waiting = {}, -- { { q = questId, k = "daily"|"weekly", p = periodId } }, at most waitingMax
	pins  = {}, -- { questId }, at most pinMax
	granted = {}, -- [questId] = true (offer = "grant" quests the game activated, until claimed)
}
```

- **Removed ids are dropped, never crash a load.** `data.sanitize` (after migrations, every load)
  drops from every map and list any quest id the config no longer has, drops `prog` entries of quests
  that changed kind, clamps `waiting` and `pins` to their limits, and drops objective values beyond a
  quest's current objective count (missing ones start at 0). A slot whose quest was removed is
  refilled deterministically on the next access. Removing a quest needs no migration;
  `tools/make-migration` is for future shape changes (`data.version` 2+).
- **Bounded over months:** `day`/`week` hold only the current period (the deal replaces them);
  `seen` is at most the pool size; `prog`, `done` and `granted` hold at most one entry per configured
  quest; `waiting` <= 12, `pins` <= 5. Nothing grows per day or per claim. Worst case with 60 configured
  quests of 4 objectives each is about 6 KB of the 4 MB save.

## Replication

`ctx.replicate.set(player, ...)` (per player; nothing is sent to other players):

- `extra.board` **(contract)**: `{ day = { id, endsAt, slots = { { q, s, r } } }?, week = <same>?,
  list = { { q, s, k?, cap?, p? } }, waiting = { { q, k, p } }, pins = { questId } }`. Sent only when the
  structure changes (deal, claim, reroll, grant, pin, completion). Titles, objective targets and
  rewards are not sent: the client reads them from the module's config, which it already has.
- `extra.prog` **(contract)**: `{ [questId] = { numbers } }`, the live values including pending
  progress, coalesced to at most one send per `replicateSeconds`. Only quests that changed get a new
  table (the others keep their identity), so the framework's diff touches one small array per
  progressed quest.
- While the flag is off both are `{}`.

So 50 players with 10 active quests progressed every tick cost: one table add per `progress` call, at
most one `extra.prog` send per player per second, and one fold tx per player per `foldSeconds`.

## Client part and UI

`StudWork.use(Quests)` on the client:

- `active() -> { QuestView }` (from state + config), `board()` (the raw `extra.board`),
  `onCompleted(fn(questId)) -> () -> ()` (fires when a quest's status turns complete in state; not for
  the first state after joining), `onClaimed(fn(questId)) -> () -> ()`, `open(tab?)` (opens the
  `"Quests"` screen), `actions.claimQuest/rerollQuest/pinQuest/ackQuest`. `.read` holds the pure state
  readers (`Quests/client/State.luau`, specced).
- **Quest board** (screen `"Quests"`, `UI.registerScreen`, registered at start unless the game
  registered its own first): a `UI.Modal` with tabs Daily / Weekly / Story (and Event while an event
  quest is active; Rewards waiting when `waiting` isn't empty). A row: title, objective lines with
  `value/target` bars, reward chips (an Odds button opens the UI kit's Odds screen for a `roll`
  reward), Claim (complete), Reroll with the free count (daily slots), pin toggle, and "Resets in
  h:mm" (from `endsAt` and server time). Opened only by the player (the HUD button
  `"Quests.button"` or the game calling `open`); never opened automatically.
- **HUD tracker** (widget `"Quests.tracker"`, slot `right`, order 5): up to `pinMax` pinned quests,
  one line each with a bar; a complete one shows a claim hint; tapping a line opens the board. Not
  `Selectable` (it never takes gamepad focus from the game); nothing pinned = nothing drawn.
- **HUD button** (widget `"Quests.button"`, slot `right`, order 4): opens the board; a dot when
  something is claimable.
- **Toasts:** a complete quest and a claimed reward show a UI kit toast (`UI.ToastHost`, theme
  tokens, reduce motion: fade only), queued, never modal.
- **Mobile (667x375) and input:** rows at least `metrics.minTouchTarget` tall; text never below
  `metrics.minTextSize` (the list scrolls instead); the modal fits the short side. Gamepad: every
  button is a UI kit `Button` (`Selectable`); when the board opens from a gamepad, `GuiService.SelectedObject`
  is set to the first Claim (else the first tab), only inside the board the player opened; B closes.
  Touch and mouse work the same.
- Theme tokens only (colours `accent`, `success`, `surface`, `textMuted`; no module colours). Every
  label goes through `UI.text`.

**String keys** (English defaults in `Quests/module.luau`'s `strings` function):
`Quests.title` "Quests", `Quests.button` "Quests", `Quests.tab.daily` "Daily", `Quests.tab.weekly`
"Weekly", `Quests.tab.chain` "Story", `Quests.tab.event` "Event", `Quests.tab.waiting` "Rewards waiting",
`Quests.claim` "Claim", `Quests.claimed` "Claimed", `Quests.reroll` "Reroll",
`Quests.rerollsLeft` "{n} free", `Quests.resetsIn` "Resets in {time}", `Quests.pin` "Track",
`Quests.unpin` "Untrack", `Quests.locked` "Locked", `Quests.capReached` "Come back later",
`Quests.progress` "{value}/{target}", `Quests.odds` "Odds", `Quests.empty` "No quests right now",
`Quests.toast.completed` "Quest complete: {title}", `Quests.toast.claimed` "Reward claimed: {title}",
`Quests.reward.currency` "{amount} {currency}", `Quests.reward.item` "{item}",
`Quests.reward.roll` "Roll: {table}", `Quests.reward.custom` "Reward",
`Quests.objective.counter` "{key}", `Quests.objective.source` "{source}",
`Quests.objective.threshold` "Reach {target} {source}", `Quests.objective.ack` "{key}"; and from
config `Quests.quest.<id>` = the id. A game rewords any of them in `GameConfig.strings`.

## Guardrails it relies on

- **Exactly-once claim:** the claim record and every grant in one `ctx.tx` (above); specs and the
  claim-race sim.
- **Client can't progress:** no action adds progress; `ackQuest` only completes `ack` objectives,
  is rate-limited, and boot validation refuses ack-only quests and auto-claim with acks.
- **Random rewards:** only through Rarity's `txApi.roll` (Compliance underneath), at luck 1, from a
  disclosed table; the paid-random and luck guardrails stay in force for every other roll.
- **No Robux:** no `ctx.shop`, no `purchaseOps`, no paid-currency spend.
- `special`: only `ctx`, the `StudWork` facade, the UI kit and other modules' public APIs.
- `strings`: every label is a key with an English default; `textfilter`: no client string reaches
  replication.

## Override levels

1. **Defaults:** list `Quests`, define `quests`.
2. **Config:** counts, rerolls, time zone, auto-claim, cadences, per-quest fields, strings.
3. **Replace a piece:** register your own `"Quests"` screen; replace or remove `"Quests.tracker"` /
   `"Quests.button"` (`client.hud.widgets`); build your own UI from `active()`; `registerSource` and
   `registerReward` for what only your game knows.
4. **Switch it off:** leave it out of `modules` (the save section is kept as-is), or flip its `flag`.
5. **Write your own:** `tools/make-module`, the same public API.

## Failure behaviour

| Situation | Behaviour |
|---|---|
| A reward refuses (inventory full, unknown currency) | the claim is refused with a reason; the quest stays complete; nothing was written |
| A custom reward handler errors | the claim tx is discarded; `(false, "reward_failed")`; the error is logged with the quest id |
| A save fails | the framework retries; claim and grant stay together in the session |
| Crash | up to `foldSeconds` of non-completing progress is lost; completions and claims since the last save are lost together with their grants |
| Reset while playing | the tick after the boundary deals new sets to `rotatePerTick` players per tick; any call first deals for that player |
| A quest removed from config | dropped on load; its slot refilled deterministically |
| A source's module disabled later | boot error naming the quest (fix the config or re-enable the module) |
| Flag off | nothing moves; calls refuse `"disabled"`; the board is empty |

---

# Goals

## Config (`config.Goals`)

| Key | Default | Meaning |
|---|---|---|
| `flag` | none | a feature flag; while off nothing is evaluated or written and the pointer is hidden |
| `chain` | `{}` | the first-session chain: an ordered list of Goal (below), at most 20 |
| `chainVersion` | `1` | integer >= 1; bump when you change the chain, so saves made with the old one are re-checked (below) |
| `skippable` | `true` | the player may hide goals (`skipGoals` action / a settings toggle) |
| `nextSeconds` | `5` | 1..60: how often the "what's next" provider is re-evaluated for a player past the chain (also on every relevant signal) |
| `sourcePollSeconds` | `5` | 1..60: polling for registered sources without a `changed` signal |
| `pointer` | `{ beam = true, edgeArrow = true, updateSeconds = 0.1, nearStuds = 8, maxStuds = 2000 }` | client: draw the beam / the edge arrow; the shortest interval between two pointer updates (0.05..1); hide the beam within `nearStuds` of the target; hide everything beyond `maxStuds` |

**Goal:**

| Field | Default | Meaning |
|---|---|---|
| `id` | required | `^[%w_]{1,32}$`, unique in the chain |
| `text` | `"Goals.goal.<id>"` | the pill's string key (English default = the id) |
| `check` | required | one of: `{ quest = id, on = "complete" \| "claimed" }` (default `"complete"`; needs Quests), `{ quest = id, objective = n }` (that objective reached its target; needs Quests), `{ source = name, atLeast = number, params? }` (a value source: `currency`, `rebirths`, `streakDay`, `itemOwned` built in, or registered), `{ call = true }` (the game calls `Goals.complete`), `{ ack = true }` (the client sends `ackGoal(id)`: "open the shop") |
| `target` | none | the world target: `{ tag = "<CollectionService tag>" }` (the nearest tagged instance to the character), `{ path = "Workspace.Map.Shop" }` (resolved with `FindFirstChild` from the root), `{ position = { x, y, z } }`, or `{ picker = "<name>" }` (a client function registered with `registerPicker`, e.g. "the nearest open crate") |
| `fallback` | none | `{ x, y, z }`: where to point when the target isn't streamed in and was never seen on this client |
| `widget` | none | a HUD widget id (`"Economy.currency"`): the pill shows a chevron toward that widget's slot (from `UI.widgets()`); no world beam unless `target` is set too |
| `funnel` | none | an analytics funnel step, logged once per player when the goal is done |

Any goal may also be completed by `Goals.complete` (a game call), whatever its `check`.

**Validation at boot** (Goals' `start`, all problems together): a bad or duplicate id; a `check`
that isn't exactly one of the forms; `quest` checks while Quests isn't enabled, or naming a quest
Quests doesn't have, or an objective index it doesn't have; an unknown source or a built-in whose
module is off; a non-finite `atLeast`; a `target` that isn't one of the forms; a non-numeric position;
more than 20 goals.

## How the chain moves

- The **current goal** is the first goal in `chain` that isn't done. A goal whose check is met while
  it isn't current (**out of order**: the player bought the upgrade before collecting coins) is marked
  done at once, and its funnel step is logged then; the pointer skips it when it gets there.
- Checks are evaluated on the signals that can change them (Quests `Completed`/`Claimed`/
  `Progressed`, Economy `CurrencyChanged`, Rebirth `Rebirthed`, Streak `StreakAdvanced`, Inventory
  `ItemAdded`/`ItemRemoved`, a registered source's `changed`), on load, and by polling for registered
  sources without a signal, for not-done goals only. Each change is one `ctx.data.update`.
- When the last goal is done: `fin = true`, `ChainDone` fires once, and the pointer hands over to the
  `setNext` provider; with no provider (or when it returns nil) the pill and pointer hide.
- **The chain changing between versions:** on load, when the saved `v` differs from `chainVersion`,
  done ids no longer in the chain are dropped, the current goal is recomputed in the new chain, and
  every not-done goal is checked once. A player who had **finished** the old chain stays finished
  (new goals added later are for new players; a veteran isn't sent back to a tutorial).
- Goals never grant rewards. A goal can point at a quest, which has its own reward and claim.

## API (server)

- `current(player) -> GoalView?` **(contract)**: frozen, nil when hidden by the flag, before load,
  or after the chain with no next.
  `GoalView = { id: string?, index: number, count: number, text: string, args: { [string]: any }?,
  target: Target?, widget: string?, isNext: boolean, hidden: boolean }` (`isNext` = it came from
  `setNext`; `id` is nil then).
- `complete(player, goalId) -> (boolean, string?)` **(contract)**: marks a goal done (any check
  kind). Reasons: `"disabled"`, `"not_loaded"`, `"unknown_goal"`, `"done"`.
- `setChain(chain: { Goal }, version: number?)`: replaces the config chain with one built in code,
  validated the same way; errors when invalid or after the first player loaded (call it in `start`).
- `setNext(fn: (player) -> NextGoal?)`: the "what's next" provider, `NextGoal = { text: string,
  args: { [string]: any }?, target: Target?, widget: string? }` (`text` a string key; wire-safe values
  only: positions as `{ x, y, z }`). Must not yield; an error counts as nil and is logged once per
  minute. A second call replaces the provider.
- `skip(player, hidden: boolean) -> boolean` **(contract)**: the player's "hide goals" setting
  (saved). Goals keep being tracked and funnel steps logged while hidden; only the UI hides. `false`
  when `skippable` is false.
- **extensions:** `registerSource(name, { read: (player) -> number?, changed: SignalLike? })`
  (during `init`; as in Quests, its own registry: Goals works without Quests).
- **signals:** `GoalChanged(player, goalId: string?, previousId: string?)`, `ChainDone(player)`.
- **Console:** `goals state [userId]` (Studio or admins); `goals complete <goalId> [userId]` and
  `goals reset [userId]` (Studio only).

## Actions

| Action | Arguments | Limit | Server checks |
|---|---|---|---|
| `skipGoals` | `hidden: boolean` | rate 0.5/s, burst 2 | `skippable`; then `skip` |
| `ackGoal` | `goalId: string(1..32)` | rate 1/s, burst 3 | the id is a chain goal with `check = { ack = true }`, not done; marks it done. Nothing is granted (goals have no rewards) |

## Funnel steps

Each goal's `funnel` step is logged with `ctx.analytics.funnel(player, step)` in `tx.after` of the
update that marked the goal done. The framework logs a step **once per player** (it records it in
`_framework.funnel`) and only if the step is listed in `GameConfig.analytics.funnel`; Goals can't
read that list (it isn't in `ctx.gameConfig`), so a step missing there is silently not logged: list
every goal's step in `analytics.funnel`, in chain order. Quests' per-quest `funnel` works the same.

## Save data

Section `goals`, version 1, not replicated:
`{ done = { [goalId] = true }, fin = false, hide = false, v = 1 }`. `data.sanitize` drops done ids
the chain no longer has (a removed goal id in an old save never crashes a load). At most 20 entries;
nothing grows over time.

## Replication

`extra.goal` (per player) **(contract)**: `{ id?, i, n, text, args?, target?, widget?, next, hidden }`:
sent when the current goal changes, when `setNext`'s answer changes (compared by value), and when
`hide` changes. `target` here is the config's target or the provider's, wire-safe. Nothing per tick.

## Client part: the pill and the pointer

`StudWork.use(Goals)` on the client: `goal() -> GoalView?` (from state), `pointer() -> { position:
Vector3?, onScreen: boolean, distance: number?, from: "instance" | "lastKnown" | "fallback" |
"position" | nil }`, `onChanged(fn(GoalView?)) -> () -> ()`, `registerPicker(name, fn(character) ->
(Vector3 | BasePart | Model)?)`, `setHidden(boolean)` (fires `skipGoals`), `actions.skipGoals/ackGoal`.

- **Pill** (widget `"Goals.goal"`, slot `topCenter`, order 3): the goal's text (one line,
  ellipsized, at most 60% of the screen width), a chevron toward the `widget`'s slot when set.
  `Active = false` and not `Selectable`: it never takes input or gamepad focus. It sits next to the
  framework's `"Game.nextGoal"` pill (use one or the other: `client.hud.widgets["Game.nextGoal"] =
  false` or don't pass `opts.nextGoal`).
- **World beam:** exactly one `Beam` per client between two `Attachment`s parented to
  `workspace.Terrain` (a Beam renders only with both attachments under Workspace), from just in front
  of the character toward the target, `FaceCamera`, `Segments = 1`, colour from the theme token
  `colors.goalPointer` (Goals' theme contribution, default `#FFB547`). Hidden within `nearStuds`, beyond
  `maxStuds`, with no target, or while hidden. Updated at most every `updateSeconds` and only when the
  target or the character moved more than half a stud: never per frame per goal.
- **Edge arrow:** one `ImageLabel` in the HUD layer, shown when the target is off-screen or behind the
  camera (`Camera:WorldToViewportPoint`), clamped to the screen edge inside the safe area and rotated
  toward the target; same budget as the beam. Not `Active`, not `Selectable`.
- **Target resolution and StreamingEnabled:** `tag` = the nearest instance with that tag that is
  currently streamed in; `path` = `FindFirstChild` along the path; `picker` = the registered function
  (pcall'd). The client remembers the **last known position** of each goal's target. When the target
  isn't present (streamed out instances are parented to nil), it points at the last known position,
  else at `fallback`, else at a `position` target; with none of those it shows the pill only (no
  beam, no edge arrow). A game whose targets are small and must always resolve can also set those
  models' `ModelStreamingMode` to `Persistent` (Roblox recommends it only for a few parts).
- **Never blocks, never forces:** no modal, no screen opened, no camera change, no input sink, no
  `GuiService.SelectedObject` change, no movement lock. The first three minutes play exactly as they
  would without Goals, plus a pill and an arrow.
- **Reduce motion** (the framework's `CoreReducedMotion` attribute or `GuiService.ReducedMotionEnabled`):
  no pulse or bob; the edge arrow moves without easing.
- **Strings:** `Goals.hide` "Hide goals", `Goals.show` "Show goals", `Goals.goal.<id>` = the id; the
  next goal's `text` is the game's key.

## Override levels

1. Defaults: list `Goals`, define `chain`.
2. Config: targets, fallbacks, pointer budget and looks, `goalPointer` colour, strings.
3. Replace a piece: replace `"Goals.goal"` in `client.hud.widgets`; turn the beam or edge arrow off
   and draw your own from `pointer()`; `registerPicker`, `registerSource`, `setChain`, `setNext`.
4. Switch it off: leave it out of `modules` (the section stays) or flip its `flag`.
5. Your own module on the same API.

---

# Both modules

## Dependencies

| Module | `dependsOn` | `optional` |
|---|---|---|
| Quests | none | `Economy`, `Items`, `Inventory`, `Rarity`, `Rebirth`, `Streak`, `Leaderboards` (each used only when the config references it; referenced but not enabled = boot error) |
| Goals | none | `Quests`, `Economy`, `Inventory`, `Rebirth`, `Streak` |

Every use checks `ctx.isEnabled(Ref)` first. A game listing only `Goals` (game calls, registered
sources) or only `Quests` with counters and custom rewards boots and works.

## Analytics

Goals: one funnel step per goal (above). Quests: the optional per-quest `funnel` on first claim, and
`ctx.analytics.custom(player, "QuestClaimed", 1, { quest = id, kind = kind })` on every claim (in
`tx.after`).

## Retention design

- **Days, not hours.** Playtime is understood to count for discovery only up to about an hour per
  player per day, while returning on more days keeps counting, so the defaults reward coming back
  over staying longer: 3 daily quests that take minutes (targets a
  new player reaches in 5–10 minutes of normal play), 2 weekly quests that need several days, no
  quest that needs a long single session, and a reset at one fixed time. The examples on this page
  follow that; scale targets to your game's normal per-minute rates in `Balance.luau`.
- **No tutorial wall before 3 minutes.** Goals adds a pill and one arrow and nothing else: no modal,
  no forced camera, no forced screen, no input lock. The first goal should be something a new player
  does in the first 30 seconds anyway; the board is never auto-opened.
- **Why the daily set is deterministic and saved.** Players compare and talk about "today's
  quests", and a set that changed on rejoin would invite rejoin-fishing for an easier set. A saved
  set plus a deterministic seed (user, period, pool version, slot, reroll index) means a rejoin, a
  server hop or a crash rollback gives the same set and the same reroll results, so the one free
  reroll per slot is the only way to change a quest.
- **Rewards waiting.** A complete quest that wasn't claimed before the reset is kept (`waiting`), so a
  player who logs off at 23:58 doesn't lose it.
- **Story chains and one-time quests** give a direction past the first session; repeatables have a
  cap per period so they top up a session without becoming a grind.

## Tests

Specs live in `packages/kits/quests/tests/` (Lune; the kit folder's `tests/` isn't synced by Rojo),
plus `Quests/client/State.spec.luau` and `Goals/client/*.spec.luau`, and the fixture game's
`examples/quests-demo/src/**/*.spec.luau`:

- Quests: the quick start; each objective kind and built-in source with and without its module
  (boot errors); validation (dangling chain steps, unknown sources and rewards, bad weights,
  ack-only); the deal (pinned seed values, same set after rejoin, after a server hop, after a crash
  rollback; a removed quest refilled); rerolls (count, determinism, `seen`); periods at the boundary
  at `utcOffsetHours` -5, 0 and +9 and for both `weekStartsOn`; batching (no `data.update` per
  increment; fold cadence; leave and shutdown folds; a crash loses only pending); claims (every row of
  the exactly-once table, waiting quests, chains, repeatable caps, event windows); a client can't
  progress (no action exists; `ackQuest` limits); a removed quest id in an old save.
- Goals: works with no Quests; out-of-order completion; a removed goal id in an old save; the chain
  changing between versions (finished stays finished); funnel steps logged once; `setNext` hand-over;
  `skip`; pointer resolution with the target streamed out (last known, fallback, none).
- Sims (`StudWork.test.sim`): the claim race (a double claim, a claim during shutdown, a claim then
  rejoin on a second server, each granting once); a daily reset across the boundary with the same set
  after a rejoin; a new player's first 3 minutes in the fixture game (no blocking UI, every funnel
  step once).
- Bench: `tools/bench 5 KITS-ALL KITS-QUESTS` (both modules on, 50 players x 10 active quests
  progressed every tick).

## Not verifiable offline

The board and the beam on real phones (Device Emulator and a device), the reset time against real
players' days, save size after weeks of play, `StreamingEnabled` behaviour on a large map, and
whether the first-session goals help without nagging. Live checklist: `docs/manual-qa.md` (entries
in `docs/pending/quests.md`).
