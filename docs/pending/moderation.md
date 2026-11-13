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
    tabs, data views and an audit sink. Studio: everyone is staff; live: nobody unless configured.
  - **Moderation**: `ban`/`unban` through `Players:BanAsync`/`UnbanAsync` (a failed ban kicks
    locally and is retried from a shared pending list), `history`, `kick` (cross-server through
    `ctx.data.messages`), `serverBan`, `mute`/`unmute` (text chat `CanSend`, optional voice),
    `warn`, offence ladders with decaying strikes (`punish`), an automatic hook (`report`) bounded
    to warn/mute/kick, and a retained audit log in `ctx.data.shared`.
  - **Reports**: a mobile-first report screen, rate limits per reporter, pair and target, merged
    duplicates, filtered notes, reporters visible to staff only, the staff queue as an Admin tab,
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
- `Not verified live` additions: real ban modal, alt propagation, device block, cross-server
  latency, real group ranks, voice mute, `CanSend` under platform chat, the panel on phones.

## module-reference additions (`docs/framework/module-reference.md`)

- `ctx.services.get(name)` row: add `GroupService`, `TextChatService` to the allowed list (v1.8.0).
- "Config keys added in v1.8.0": `config.Admin`, `config.Moderation`, `config.Reports` (link the kit
  page); `ServerConfig.Admin` (`users`, `groups`), `ServerConfig.Moderation.admins`,
  `ServerConfig.Reports.admins` (server-only).

## kit-contract additions (`docs/framework/kit-contract.md`)

```markdown
## Moderation kit (v1.8.0)

### Admin

- **api:** `can(player, permission) -> boolean`, `roleOf(player) -> string?`, `isStaff(player) ->
  boolean`, `permissions(player) -> { string }` (frozen), `onlineStaff() -> { Player }`.
- **extensions (init):** `registerPermission(name, { roles? })`, `registerAction(ActionDef)`,
  `registerTab(TabDef)`, `registerDataView(id, fn(target) -> { [string]: string | number | boolean })`,
  `onStaffMove(fn(staff, target, "to" | "bring"))`, `registerAuditSink(fn(entry))`.
- **signals:** `StaffJoined(player, role)`. **Uses:** Economy (optional, grant action),
  `ctx.services` (`GroupService`, `Players`).
- **Replicated `extra`:** `staff` (staff players only; absent for everyone else). **Save section:** none.
- **Client:** `isStaff()`, `permissions()`, `role()`, `panel()`.

### Moderation (optional Admin, TextFilter)

- **api (actions yield):** `ban(target, opts)`, `unban(userId, opts)`, `history(userId, opts)`,
  `kick(target, opts)`, `serverBan(target, opts)`, `mute(target, opts)`, `unmute(target, opts)`,
  `isMuted(player) -> (boolean, untilTs?)`, `warn(target, opts)`, `punish(target, offense, opts)`,
  `report(player, source, severity, details?) -> boolean` (never yields), `audit(opts)`; each
  mutating call takes `opts.by: Player? | "system"` and returns `(ok, statusOrReason)`.
- **signals:** `Actioned(entry)`, `Muted(player, untilTs?)`, `Banned(userId, seconds)`.
- **Uses:** Admin's extensions (actions, Audit tab, audit sink), TextFilter (free messages),
  `ctx.data.shared` (`audit/*`, `bans/pending`), `ctx.data.messages`, `ctx.services` (`Players`,
  `TextChatService`).
- **Replicated `extra`:** `muted` (own player). **Save section:** `moderation`, not replicated.

### Reports (optional Admin, Moderation, TextFilter)

- **api:** `submit(reporter, targetUserId, category, note?) -> (ok, reason?)` (yields),
  `queue(opts)`, `claim(reportId, opts)`, `resolve(reportId, resolution, opts)`,
  `registerContext(fn(targetUserId, target?) -> table?)` (also an extension).
- **signals:** `Submitted(reportId, targetUserId, category)`, `Resolved(reportId, resolution)` (never
  a reporter id).
- **Uses:** Admin (`registerTab`), Moderation (`report` for autoAction, audit entry on resolve),
  TextFilter (notes), `ctx.data.shared` (`reports/*`).
- **Replicated `extra`:** the recently-left list (setAll, `{ userId, name }`). **Save section:**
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
  framework or UI kit file changes.
- Generated: the `*.project.json` Modules entries from `tools/sync-projects` once the module
  folders exist.

## Open notes for the implementers

- The success status strings of `kick`, `mute`, `unmute`, `warn` and `serverBan` aren't fixed by the
  design (only `ban`/`unban`: `"banned"`/`"pending"`). Suggested: `"done"` when applied here,
  `"sent"` when delivered through `ctx.data.messages`; the kit page avoids naming them.
- How Moderation counts Admin's `limits` (`actionsPerMinute`, `bansPerHour`) isn't in Admin's frozen
  api (`can` is a boolean); the page states the limits apply to staff actions, with
  `"rate_limited"`, and none apply with Admin off.
- The replicated key name of Reports' recently-left list isn't fixed (the page says only "setAll").
