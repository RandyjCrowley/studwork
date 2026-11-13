# Pending shared-file changes: moderation kit

The moderation kit's branch may not edit shared files (CHANGELOG, module-api, module-reference,
kit-contract, guardrails, decisions, known-issues, manual-qa, the `--modules` order, templates,
the sandbox, the docs indexes). This file holds the text each of them needs; the maintainer
merges it at release time and deletes this file. The kit page is
[docs/framework/kits/moderation.md](../framework/kits/moderation.md). Version placeholders say
`v1.8.0`; adjust to the actual release.

## CHANGELOG entry (`CHANGELOG.md`, `[Unreleased]`)

```markdown
### Added

- **Moderation kit** (`packages/kits/moderation/`; [docs](docs/framework/kits/moderation.md)): three
  modules that each work alone.
  - **Admin**: staff roles with ranks and permissions from `ServerConfig.Admin` (users and group
    roles through `GroupService:GetRolesInGroupAsync`, cached and budgeted), a staff panel delivered
    only to staff (Players, Announce, Data tabs; teleport, spectate, announce, shutdown, grant
    currency), per-staff rate limits, extensions other modules use to add permissions, actions,
    tabs, data views and an audit sink. `allow` (permission plus per-staff limits) and
    `rankOfUserId` (rank of an absent user). Studio: everyone is staff; live: nobody unless
    configured.
  - **Moderation**: `ban`/`unban` through `Players:BanAsync`/`UnbanAsync` (a transient failure
    kicks locally and goes to a per-user pending entry with a sequence number and a lease, found
    through a sorted map index; other errors fail), `history`, `kick` (cross-server through
    `ctx.data.messages`), `serverBan`, `mute`/`unmute` (text chat `CanSend`, optional voice),
    `warn`, offence ladders with decaying strikes (`punish`), an automatic hook (`report`) bounded
    to warn/mute/kick, `record` for other kit modules' audit entries, and a retained audit log
    chunked per server in `ctx.data.shared`. Every mutating call takes a required actor
    (`by = Player | "server" | "console" | "system"`).
  - **Reports**: a mobile-first report screen, rate limits per reporter, pair and target, merged
    duplicates, filtered unattributed notes, reporter ids only for `reports.reporters` staff, no
    reports about the viewer or higher staff, the staff queue (a sorted map index) as an Admin tab,
    optional auto-action through Moderation (off by default), the block prompt after a report.
- `ctx.services.get` allows `GroupService` and `TextChatService` (module-api §24.1).
```

## decisions entries (`docs/decisions.md`)

```markdown
## v1.8.0 (moderation)

- **Three modules, Admin at the base.** Refs can't cycle, so Admin names neither of the others;
  Moderation and Reports declare it optional and register their panel actions, tabs and the audit
  sink into Admin's extensions in `init`. Each module works alone with a documented fallback
  (permissions from `ServerConfig.<Module>.admins`, audit to `ctx.log`).
- **Bans are Roblox's `BanAsync`, universe-wide.** It evicts across servers, refuses rejoins and
  covers suspected alts by default (https://create.roblox.com/docs/reference/engine/classes/Players#BanAsync).
  A universe unban doesn't lift a place ban (…#UnbanAsync), so the kit only bans universe-wide.
  `BanAsync` can fail (HTTP, throttling; no documented rate), so a failed ban kicks locally and goes to
  a shared pending list any server retries.
- **Ban messages are preset keys.** Roblox forbids handles and direct links in `DisplayReason` and
  asks for public rules and an appeal path (https://create.roblox.com/docs/players#message-guidelines,
  https://create.roblox.com/docs/players#ban-guidelines); presets plus a game-set appeal line make
  that the default. Free text is opt-in and filtered.
- **Group roles through `GroupService:GetRolesInGroupAsync`.** `Player:GetRankInGroup(Async)` is
  deprecated and returns only the highest public role; role ids are stable, ranks don't define the
  hierarchy (https://create.roblox.com/docs/reference/engine/classes/GroupService#GetRolesInGroupAsync,
  https://create.roblox.com/docs/reference/engine/classes/Player#GetRankInGroupAsync).
- **Cross-server actions through `ctx.data.messages`, not MessagingService.** MessagingService is
  best effort (https://create.roblox.com/docs/reference/engine/classes/MessagingService) and
  refused to modules; messages are durable and reach an offline player on the next load.
- **Text mute through `TextSource.CanSend`** (https://create.roblox.com/docs/reference/engine/classes/TextSource);
  the kit never reads chat text, which platform-integrated chat (required from May 2027) removes
  (https://create.roblox.com/docs/chat/platform-integrated-chat).
- **Own report queue.** No API opens Roblox's Report Abuse menu; `SetCore("PromptBlockPlayer")` is
  the closest flow (https://create.roblox.com/docs/reference/engine/classes/StarterGui#SetCore).
- **Automatic actions never ban by default** (`auto.permissions = warn, mute, kick`): a false
  positive in a heuristic must not cost a player their account access.
- **The panel's code ships in the server part** and is cloned into staff PlayerGuis only, so
  non-staff clients never receive staff UI or the action list.
- **The actor is required** (`by = Player | "server" | "console" | "system"`; `nil` raises). A
  forgotten argument must never mean "trusted": that would give any forwarded client request
  owner power with no rank check or limits.
- **Fail closed on rank.** A target outside this server gets its rank from
  `Admin.rankOfUserId` (users map, then group lookup); if that fails, the action is refused
  (`"unknown_rank"`), so a moderator can't act on an offline admin.
- **No hot shared keys.** `ctx.data.shared` has only `update`, so every "read" is a full write and
  `return nil` deletes. The audit is chunked per server (`a/<day>/<job8>/<seq>`, 100 entries) with
  a day directory and a small per-target index; pending bans and open reports are per-user keys
  found through sorted map indexes (`range`/`get` are reads). One global key per day or per queue
  would exceed the 4 MB value limit and the per-key write rate in a large game.
- **Pending entries carry `kind`, `seq` and a lease.** An unban replaces a pending ban in the same
  write, retries apply only the latest `seq`, and only the lease holder retries, so a late retry
  can't re-ban an unbanned player and an incident doesn't make every server call `BanAsync`.
- **Only transient `BanAsync` errors are retried** (`"failure for UserId"`, timeout, HTTP);
  anything else (banning disabled, bad input) fails at once, so nothing is "pending" forever.
- **Free text is filtered at submission or refused**, including private reasons (the raw text
  goes only to `BanAsync`'s `PrivateReason`); context and data-view strings must be keys. Staff are
  players too, and "staff only" is not an exemption from Roblox's filtering rule.
- **Reporter ids need `reports.reporters`** (owner, admin), and nobody sees reports about
  themselves or higher staff, so a reported helper can't retaliate.
- **Anti-cheat thresholds may live in `ServerConfig.Moderation.autoSources`**: everything in
  `config.*` replicates to clients.
- **Client requests are §9 actions**, not `handleEvent` events: actions are scoped per module (no
  global name clash) and `h:action` reaches them in specs.
```

## known-issues entries (`docs/known-issues.md`)

- **Framework console commands ignore Admin roles.** `economy grant`, `data dump` and the other
  framework commands keep the framework's admin rule; no hook lets a module govern them
  (proposal below).
- **Admin off: per-module admin lists.** A module can't read top-level `ServerConfig.admins`, so
  `ServerConfig.Moderation.admins` and `ServerConfig.Reports.admins` are separate lists.
- **A role is fixed for the session.** A group demotion applies on the next join (the Admin `flag`
  is the emergency switch).
- **Text mute under platform-integrated chat is unverified** (`CanSend` isn't documented either way).
- **Voice mute is unverified live** (`AudioDeviceInput` access list from the server).
- **No numeric rate limits documented** for `BanAsync`, `GetBanHistoryAsync` or group lookups; the kit
  backs off and budgets, but the right budget is unknown.
- **No read on `ctx.data.shared`.** The kit's "reads" of shared keys (the audit day directory,
  the per-target audit index, `bans/p/<userId>`, `r/t/<userId>`) are `update`s returning `old`,
  i.e. full writes that spend the per-server DataStore budget player saves also use. The kit avoids
  polling them (sorted map indexes instead) and rate-limits audit reads (one per 5 s per staff,
  cached 30 s). Proposed framework fix: `ctx.data.shared.get(key)` (module-api §24.3 below).
- **Per-staff limits are per server.** `actionsPerMinute` and `bansPerHour` live in one server's
  memory; a staff member who hops servers gets a fresh count. Bans are also recorded in the staff
  member's own audit index (`a/u/<staffUserId>`), so a spree shows up in one place.
- **Sorted map index entries expire.** The `pending` and `queue` indexes use a 7-day expiry. A
  pending entry is renewed while it is retried; an open report not touched for 7 days drops out of
  the queue index although its per-target key remains (it reappears on the next report of that
  target).
- **"sent" means queued.** A cross-server message waits for the owning server's ping (one per 6 s
  per profile) or its next autosave (minutes); a kick older than `kickMaxAgeSeconds` (600 s) on
  arrival is dropped and audited `"failed"`.
- **Private reasons need TextFilter.** Free text, `privateReason` included, is refused without
  TextFilter, so a game without it bans with presets only.
- **The console is anonymous.** Every kit console command runs as `by = "console"`; the audit
  can't tell who typed it.
- **Fixed numbers outside config:** audit chunk size (100), buffer cap (500), `privateReason` audit
  cut (300), `details` cap (200 B), audit read rate (1 per 5 s, cache 30 s), one refused system
  audit per (target, source) per hour, 5 cross-server messages per target per hour, the 5 s
  shutdown budget, the 7-day index expiry, the 60 s index scan. They are design constants, not
  balance numbers; move any that games need to tune into config later (additive).
- `Not verified live` additions: which real `BanAsync` errors are transient, real ban modal,
  alt propagation, device block, cross-server latency, real group ranks, voice mute, `CanSend`
  under platform chat, the panel on phones.

## module-reference additions (`docs/framework/module-reference.md`)

- `ctx.services.get(name)` row: add `GroupService`, `TextChatService` to the allowed list (v1.8.0).
- "Config keys added in v1.8.0": `config.Admin`, `config.Moderation`, `config.Reports` (link the kit
  page); `ServerConfig.Admin` (`users`, `groups`), `ServerConfig.Moderation.admins`,
  `ServerConfig.Moderation.autoSources`, `ServerConfig.Reports.admins` (server-only).

## kit-contract additions (`docs/framework/kit-contract.md`)

```markdown
## Moderation kit (v1.8.0)

### Admin

- **api:** `can(player, permission) -> boolean` (pure check), `allow(staff, permission) ->
  (boolean, reason?)` (check plus per-staff limits; `"no_permission"`, `"rate_limited"`,
  `"disabled"`), `rankOfUserId(userId) -> (ok, rank)` (yields; 0 = not staff), `roleOf(player) ->
  string?`, `isStaff(player) -> boolean`, `permissions(player) -> { string }` (frozen),
  `onlineStaff() -> { Player }`.
- **extensions (init):** `registerPermission(name, { roles? })`, `registerAction(ActionDef)`,
  `registerTab(TabDef)` (ActionDef args `{ preset?, duration?, text?, amount? }`),
  `registerDataView(id, fn(target) -> { [string]: number | boolean | string })` (strings must be
  declared keys),
  `onStaffMove(fn(staff, target, "to" | "bring"))`, `registerAuditSink(fn(entry))`.
- **signals:** `StaffJoined(player, role)`. **Uses:** Economy (optional, grant action),
  `ctx.services` (`GroupService`, `Players`).
- **Replicated `extra`:** `staff` (staff players only; absent for everyone else). **Save section:** none.
- **Client:** `isStaff()`, `permissions()`, `role()`, `panel()`.

### Moderation (optional Admin, TextFilter)

- **api (actions yield):** `ban(target, opts)`, `unban(userId, opts)`, `history(userId, opts)`,
  `kick(target, opts)`, `serverBan(target, opts)`, `mute(target, opts)`, `unmute(target, opts)`,
  `isMuted(player) -> (boolean, untilTs?)`, `warn(target, opts)`, `punish(target, offense, opts)
  -> (ok, step, status)`, `report(target, source, severity, details?) -> boolean` (never yields;
  target a Player or user id), `audit(opts)`, `record(entry, { by })` (whitelisted actions); each
  mutating call takes a required `opts.by: Player | "server" | "console" | "system"` (`nil`
  raises) and returns `(ok, statusOrReason)`. Statuses: `"banned"`/`"unbanned"`/`"pending"`;
  `"done"` (here) or `"sent"` (queued cross-server). Reasons: `"no_permission"`, `"outranked"`,
  `"unknown_rank"`, `"invalid"`, `"disabled"`, `"rate_limited"`, `"too_long_for_role"`,
  `"failed"`, `"unavailable"`.
- **signals:** `Actioned(entry)`, `Muted(player, untilTs?)`, `Banned(userId, seconds)`.
- **Uses:** Admin's extensions (actions, Audit tab, audit sink), TextFilter (free messages),
  `ctx.data.shared` (`a/<day>/<job8>/<seq>`, `a/<day>/d`, `a/u/<userId>`, `bans/p/<userId>`),
  `ctx.data.sortedMap("pending")`, `ctx.data.messages`, `ctx.services` (`Players`,
  `TextChatService`).
- **Replicated `extra`:** `muted` (own player). **Save section:** `moderation`, not replicated.

### Reports (optional Admin, Moderation, TextFilter)

- **api:** `submit(reporter, targetUserId, category, note?) -> (ok, reason?)` (yields),
  `queue(opts)`, `claim(reportId, opts)`, `resolve(reportId, resolution, opts)`,
  `registerContext(fn(targetUserId, target?) -> table?)` (also an extension).
- **signals:** `Submitted(reportId, targetUserId, category)`, `Resolved(reportId, resolution)` (never
  a reporter id).
- **Uses:** Admin (`registerTab`, `allow`, rank for the viewer rules), Moderation (`report` for
  autoAction, `record` on claim and resolve), TextFilter (notes), `ctx.data.shared`
  (`r/t/<userId>`), `ctx.data.sortedMap("queue")`. Reporter ids only for `reports.reporters`.
- **Replicated `extra`:** `recent` (setAll, `{ userId, name }`). **Save section:**
  `reports`, not replicated.
- **Client:** `open(targetUserId?)`, `recent()`; screen `"Report"`.
```

Also update the page's intro count ("The fifteen built-in kit modules" -> eighteen) and its kit
page list.

## module-api §24 addition

```markdown
## 24. Additions in v1.8.0

### 24.1 `ctx.services.get`: `GroupService` and `TextChatService` (added in v1.8.0: the moderation kit resolves staff roles from groups and mutes text chat, and Lune specs must fake both)

- `Services.ALLOWED` gains `GroupService` and `TextChatService` (§23.6 said later additions are
  additive). Nothing else changes: the refused list, the fake/stub rules and the live
  `game:GetService` path are as in §23.6.
- Why `GroupService`: `Player:GetRankInGroup`, `GetRankInGroupAsync` and `GetRoleInGroupAsync` are
  deprecated in favour of `GroupService:GetRolesInGroupAsync(userId, groupId)`
  (https://create.roblox.com/docs/reference/engine/classes/Player#GetRankInGroupAsync).
- Why `TextChatService`: a server mute sets `TextSource.CanSend = false` on the muted user's text
  sources (https://create.roblox.com/docs/reference/engine/classes/TextSource).
- Fakes for these live with the kit that uses them (`packages/kits/moderation/tests/Fakes.luau`);
  `StudWork.test.fakes` gains nothing.

### 24.2 Proposed, not done: `ctx.framework.isAdmin(player)` and a console permission hook

- `ctx.framework.isAdmin(player) -> boolean` would expose the framework's `ServerConfig.admins`
  rule (Studio: everyone) read-only, so a module with Admin off needn't keep its own
  `ServerConfig.<Module>.admins` list.
- A console permission hook (e.g. `ctx.console.setAuthorizer(fn(player, command) -> boolean)`, one
  module at most) would let Admin's roles govern the framework's own console commands.
- Neither is in this release; the kit documents its fallbacks instead.

### 24.3 Proposed, not done: `ctx.data.shared.get(key)`

- `ctx.data.shared` has only `update`; a read is `update(key, function(old) return old end)`, a full
  DataStore write (and `return nil` deletes the key). A `get(key) -> (ok, value?)` backed by
  `GetAsync` (cached briefly, budgeted like sorted maps) would let a module read a shared key
  without writing it.
- The moderation kit works around it with sorted map indexes and rate-limited audit reads; with
  `get` it could drop those writes. Not in this release.
```

## `--modules` lines (`tools/lune/KitModules.luau`)

Append to `KitModules.ORDER` after `"Plot"` (Admin first, so the other two find it registered):

```lua
	"Admin",
	"Moderation",
	"Reports",
```

`kitFolder` must map them to `moderation`; `tools/new-game --modules` and `tools/new-project
--modules` pick them up from the definitions.

## Sandbox and template wiring

`templates/new-game/src/shared/Config/init.luau` and `examples/sandbox/src/shared/Config/init.luau`,
after the Plot line:

```lua
		require(Modules:WaitForChild("Admin"):WaitForChild("module")), -- staff roles, permissions and the staff panel (ServerConfig.Admin)
		require(Modules:WaitForChild("Moderation"):WaitForChild("module")), -- bans, kicks, mutes, warnings, ladders, audit log
		require(Modules:WaitForChild("Reports"):WaitForChild("module")), -- player reports and the staff queue
```

`ServerConfig.luau` (template and sandbox):

```lua
	-- Staff (moderation kit, docs/framework/kits/moderation.md). Live: nobody is staff unless listed.
	Admin = {
		users = {} :: { [number]: string }, -- [userId] = "owner" | "admin" | "moderator" | "helper"
		groups = {} :: { any }, -- { { groupId = 0, roles = { { roleId = 0, role = "moderator" } } } }
	},
```

`Balance.luau`: no change needed (defaults); the sandbox may set `Moderation.auto.sources` for a
demo source. `GameConfig.strings`: `["Moderation.ban.appeal"] = "Appeal on our group page."`.
Then run `tools/sync-projects` (generated Modules entries in every `*.project.json`).

Docs indexes: `docs/README.md` (kit table: a Moderation row linking
`framework/kits/moderation.md`) and `docs/framework/README.md` (the module pages row).
`docs/manual-qa.md`: a "New in v1.8.0" list from the kit page's "Not verifiable offline".

## Guardrails (`docs/framework/guardrails.md`, `tools/lune/guardrails.luau`)

Placeholder, optional, not built in this round:

| Check | Catches |
|---|---|
| `moderation` (proposed) | `:Kick(` and `BanAsync`/`UnbanAsync` in server code outside the Moderation module, in games, examples and kits (not specs), so every removal is permission-checked and audited. `-- guard: allow moderation` with a reason for a genuine case (a game's own anti-exploit kick before data loads). Self-test plants: `player:Kick("x")`, `Players:BanAsync({...})`, `game:GetService("Players"):UnbanAsync(...)`; must pass inside `packages/kits/moderation/Moderation/` and on a guarded line |

Admin's own shutdown action kicks; it would go through Moderation when enabled, or carry a guard
line if the check is built.

## Framework files touched

- `packages/framework/server/Services.luau`: `GroupService = true`, `TextChatService = true` in
  `Services.ALLOWED` (and the Services spec count, if it pins the list). Why: §24.1. No other
  framework or UI kit file changes (`ctx.data.shared.get`, §24.3, is a proposal only).
- Generated: the `*.project.json` Modules entries from `tools/sync-projects` once the module
  folders exist.

## Open notes for the implementers

Settled by the design's addenda (the page now names them): success statuses (`"done"`/`"sent"`,
`"banned"`/`"unbanned"`/`"pending"`, `punish`'s third value), per-staff limits through
`Admin.allow`, the recently-left key (`recent`), RemoteScopes, the reduce-motion rule.

Still open (the frozen design doesn't decide; the page flags them):

- **`audit.maxPerDay`** from the first draft has no meaning with chunked writes; the page drops it.
  If a per-server daily cap is wanted, it needs a new key.
- **`Reports.retentionDays`**: resolved reports are now audit entries only (no `reports/done`
  keys), so audit retention governs them; the key has nothing left to do unless it caps how long
  an untouched open report stays.
- **Role `maxMuteSeconds` defaults** aren't given; the page leaves every role without one
  (`mute.maxSeconds` caps) and suggests 3600 for `helper`.
- **Grant currency list**: the design says "a currency preset list from config" without a key name;
  the target type isn't fixed (the page says `"player"`, since `Economy.grant` takes a Player). Paid
  currencies (`compliance.paidCurrencies`) should be refused unless listed.
- **The retention sweep's timing** isn't fixed (once per day per server with jitter is enough).
- **`queue()` return shape**: the index holds a small summary; whether `queue` reads each
  `r/t/<userId>` key (a write per key, see known issues) or returns summaries isn't fixed.
- **A failed pending write**: when `BanAsync` and the shared store fail together, the status
  should be `"failed"` (not `"pending"`), with a local `serverBan` kept; not stated in the design.
- **Mute through a message**: whether `untilTs` counts from the send time or delivery isn't fixed.
