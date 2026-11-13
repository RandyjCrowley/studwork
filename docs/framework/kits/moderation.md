# Moderation kit: Admin, Moderation, Reports

Three modules for keeping a game safe: **Admin** (who is staff, what each role may do, the staff
panel), **Moderation** (bans, kicks, mutes, warnings, offence ladders, the audit log) and
**Reports** (players report players; staff work a queue). Code:
`packages/kits/moderation/<Module>/` (`module.luau`, `server/`, `client/`, `shared/`, `net.blink`
as needed; Rojo `ReplicatedStorage.Modules.<Module>`, `ServerScriptService.Modules.<Module>`), kit
specs in `packages/kits/moderation/tests/`. Each module declares `framework = "^1.7.0"` and
version `"1.0.0"`. The design is frozen; the shared-file changes it needs (CHANGELOG, module-api
§24, kit contract, decisions) are listed in [docs/pending/moderation.md](../../pending/moderation.md)
until the release merges them. Entries marked **(contract)** are part of the cross-module surface
proposed for [kit-contract.md](../kit-contract.md).

```lua
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Admin = require(Modules:WaitForChild("Admin"):WaitForChild("module"))
local Moderation = require(Modules:WaitForChild("Moderation"):WaitForChild("module"))
local Reports = require(Modules:WaitForChild("Reports"):WaitForChild("module"))
```

**Every decision is the server's.** A client can ask for a staff action, but the server checks
the permission first and drops a request from anyone who isn't staff exactly as it drops an
unknown action. Who is staff is never replicated to other players. Reporters are never named to
the reported player or to any non-staff client. Player text (report notes, free-text
announcements, free ban messages) is filtered through [TextFilter](textfilter.md) or refused.

## Quick start

In `GameConfig.modules` add `Admin`, `Moderation` and `Reports` (any subset works, see below), and
name your staff in `ServerConfig` (server-only; clients never receive it).

```lua
-- GameConfig.modules (the order KitModules.ORDER gives them)
require(Modules:WaitForChild("Admin"):WaitForChild("module")),      -- staff roles, permissions, the staff panel
require(Modules:WaitForChild("Moderation"):WaitForChild("module")), -- bans, kicks, mutes, warnings, audit log
require(Modules:WaitForChild("Reports"):WaitForChild("module")),    -- player reports and the staff queue

-- ServerConfig.luau (ServerScriptService): generic example ids
Admin = {
	users = { [1001] = "owner", [1002] = "moderator" },          -- userId -> role
	groups = {
		{ groupId = 2001, roles = {
			{ roleId = 3001, role = "admin" },                     -- a stable role id (preferred)
			{ minRank = 100, role = "helper" },                    -- or a minimum public rank
		} },
	},
},

-- GameConfig.strings: the appeal line every ban message ends with (no handles, no direct links)
["Moderation.ban.appeal"] = "Appeal on our group page.",
```

```lua
-- spec (planned: packages/kits/moderation/tests/Moderation.spec.luau); fakes live in the kit's tests folder
local Fakes = require("./Fakes")
local players = Fakes.players()                      -- BanAsync / UnbanAsync / GetBanHistoryAsync, recorded
local h = StudWork.test.harness({ modules = { Admin, Moderation }, isStudio = false,
	serverConfig = { Admin = { users = { [1] = "moderator" } } },
	services = { Players = players, GroupService = Fakes.groupService(), TextChatService = Fakes.textChat() } })
local mod, target = h:addPlayer({ userId = 1 }), h:addPlayer({ userId = 2 })
local ok, status = h:use(Moderation).ban(target, { by = mod, seconds = 3600, displayKey = "Moderation.ban.rules" })
-- ok == true, status == "banned"; players.bans[1].Duration == 3600
```

## How the three fit together

```
           Admin  (depends on nothing; optional Economy for the "grant currency" action)
          ^     ^
          |     |   register panel actions, tabs, the audit sink (in init)
   Moderation   Reports
   optional:    optional: Admin, Moderation, TextFilter
   Admin,       Reports -> Moderation: resolve audit entries, autoAction via Moderation.report
   TextFilter
```

- **Admin is the base.** It never names Moderation or Reports. They find it as an optional
  dependency and, in their `init`, register into its extensions: Moderation registers the ban,
  kick, mute and warn actions, the Audit tab and the audit sink; Reports registers the Reports
  tab. Module refs can't form a cycle, which is why the arrows point only toward Admin.
- **Each works alone.**

| Enabled | What you get | Fallbacks |
|---|---|---|
| Admin only | roles, permissions, the panel with Players, Announce, Data (teleport, spectate, announce, shutdown, grant currency) | no Moderation: panel actions are audited with `ctx.log.info` only |
| Moderation only | the full server API and console commands; no panel | permissions: Studio everyone, live only `ServerConfig.Moderation.admins`; no per-staff rate limits |
| Reports only | the report screen and the queue API (`queue`, `claim`, `resolve`) through code or console | permissions as above with `ServerConfig.Reports.admins`; `resolve` is logged with `ctx.log`; `autoAction` has nothing to call |
| Admin + Moderation | the panel gains Moderation's actions (ban, kick, mute, warn) and the Audit tab; Admin's own actions are audited | |
| All three | the panel gains the Reports tab; resolving a report writes an audit entry; `autoAction` can feed Moderation | |

Without [TextFilter](textfilter.md), every feature that shows free player or staff text is off:
free-text announcements and free ban messages are refused, and report notes are dropped (the
report itself is still filed).

## Actors and permissions

Every mutating server function takes `opts.by`, the actor:

| `by` | Who | Checked how | Audited as |
|---|---|---|---|
| `nil` | trusted server code: your game modules, the Studio command bar console | never refused for permission | `byKind = "server"` (`"console"` from a console command) |
| a `Player` | a staff request (the panel, a console command typed by a player, your code acting for a player) | with Admin enabled: `Admin.can(by, perm)`. Admin off: allowed only when `ctx.isStudio` or `by.UserId` is in `ServerConfig.<Module>.admins` | `byKind = "staff"`, `by = UserId` |
| `"system"` | automatic actions: the `Moderation.report` ladder, Reports' `autoAction` | only actions in `config.Moderation.auto.permissions` (default `warn`, `mute`, `kick`; never `ban` unless you add it) | `byKind = "system"`; a refused action is audited with `status = "refused"` |

Rules that hold for every staff action:

- **No self-action, no upward action.** Staff can't act on themselves or on staff whose role
  `rank` is equal or higher (reason `"outranked"`). Server code and the console are exempt.
- **Studio: everyone is staff** with `config.Admin.studioRole` (default `"owner"`), the same rule
  as the framework's Studio admins. **Live: nobody is staff unless configured** in
  `ServerConfig.Admin.users` or `.groups` (or, with Admin off, `ServerConfig.<Module>.admins`).
- **Admin off.** A module can't read the framework's top-level `ServerConfig.admins` (it only sees
  `ctx.serverConfig`, its own part), so the fallback list is per module:
  `ServerConfig.Moderation.admins` and `ServerConfig.Reports.admins` (`{ number }`). A shared
  `ctx.framework.isAdmin(player)` is proposed in the pending file, not done.
- **The framework's own console commands** (`economy grant`, `data dump`, ...) keep the framework's
  admin rule; no framework hook lets Admin's roles govern them (proposed, not done).

### Built-in permissions and role defaults

`ban`, `ban.permanent`, `kick`, `mute`, `warn`, `reports.read`, `reports.resolve`, `audit.read`,
`teleport`, `spectate`, `data.read`, `data.grant`, `announce`, `shutdown`. Games add their own
with `registerPermission` (below). `"*"` means every permission, including registered ones.

| Permission | owner (400) | admin (300) | moderator (200) | helper (100) |
|---|---|---|---|---|
| `ban` | yes | yes | yes, at most 7 days (`maxBanSeconds = 604800`) | |
| `ban.permanent` | yes | yes | | |
| `kick`, `mute`, `warn` | yes | yes | yes | yes |
| `reports.read` | yes | yes | yes | yes |
| `reports.resolve` | yes | yes | yes | |
| `audit.read` | yes | yes | yes | |
| `teleport`, `spectate` | yes | yes | yes | |
| `data.read` | yes | yes | | |
| `announce` | yes | yes | | |
| `data.grant`, `shutdown` | yes | | | |

The owner role is `permissions = { "*" }`. A registered permission's `roles` adds it to those
roles' defaults; a game's `config.Admin.roles` replaces a role whole.

## Admin

### Config (`config.Admin`)

| Key | Default | Meaning |
|---|---|---|
| `flag` | none | a feature flag ([environments](environments.md)); off: nobody is staff (`can` is false for every player), the panel isn't delivered, and every staff's replicated `staff` key is cleared |
| `roles` | owner, admin, moderator, helper (table above) | `{ [role] = { rank, permissions, maxBanSeconds?, label? } }`. `rank` is an integer 1..1000 (higher outranks lower); `permissions` lists permission names or `"*"`; `maxBanSeconds` caps a temporary ban for that role; `label` is a string key for the panel |
| `studioRole` | `"owner"` | the role every player has in Studio |
| `groupCacheSeconds` | `600` | a group lookup result is reused per user and group for this long |
| `groupLookupsPerMinute` | `60` | group lookups this server may make per minute; over budget, the role comes from the cache or is none, and the player is looked up again later |
| `limits.actionsPerMinute` | `30` | staff actions per staff member per minute (staff-abuse brake); over it: `"rate_limited"` |
| `limits.bansPerHour` | `20` | bans per staff member per hour; over it: `"rate_limited"` |
| `panel.playerListMax` | `50` | rows in the panel's Players tab |

### ServerConfig (`ServerConfig.Admin`, server-only)

| Key | Meaning |
|---|---|
| `users` | `{ [userId] = role }` |
| `groups` | `{ { groupId, roles = { { roleId?, minRank?, role } } } }`: a member whose role id matches `roleId`, or whose rank is at least `minRank`, gets `role` |

**Role resolution** runs when a player's data has loaded: the `users` map first; otherwise every
group rule, through `GroupService:GetRolesInGroupAsync(userId, groupId)` (in a `pcall`, cached per
user and group for `groupCacheSeconds`, within `groupLookupsPerMinute`). The highest-rank role
that matches wins. A failed lookup means "not staff" and is retried after 60 s. Prefer `roleId`:
Roblox says a role's rank "does not determine its position in the role hierarchy. Use the stable
`Id`", and only public roles are returned
([GroupService.GetRolesInGroupAsync](https://create.roblox.com/docs/reference/engine/classes/GroupService#GetRolesInGroupAsync)).
`Player:GetRankInGroup` and even `GetRankInGroupAsync` are deprecated in favour of it
([Player](https://create.roblox.com/docs/reference/engine/classes/Player)). A role is fixed for
the session apart from the re-check after a failure: a demotion in the group takes effect on the
player's next join, or remove the user id from `users` and use the `flag` for an emergency.

### API (server)

- `can(player, permission) -> boolean`. **(contract)**
- `roleOf(player) -> string?`, `isStaff(player) -> boolean`. **(contract)**
- `permissions(player) -> { string }` (frozen). **(contract)**
- `onlineStaff() -> { Player }` (server only; never replicated). **(contract)**
- signals: `StaffJoined(player, role)`. **(contract)**

### Extensions (call in `init`) (contract)

- `registerPermission(name, { roles: { string }? })`
- `registerAction(def: ActionDef)`
- `registerTab(def: TabDef)`
- `registerDataView(id, fn(target: Player) -> { [string]: string | number | boolean })`: one
  section of the Data tab.
- `onStaffMove(fn(staff, target, kind: "to" | "bring"))`: runs before a teleport-to or bring, so a
  game's movement validator (anti-cheat) can exempt that move.
- `registerAuditSink(fn(entry))`: where Admin sends its audit entries. Moderation registers it;
  without a sink, Admin writes `ctx.log.info` only.

```
ActionDef = { id: string ([%w_]{1,32}), permission: string, labelKey: string (a strings key),
  target: "player" | "userId" | "none", presets: { string }? (string keys the panel offers),
  durations: { number }? (seconds choices), freeText: boolean?,
  run: (staff: Player, targetUserId: number?, args: { preset: string?, duration: number?, text: string? })
       -> (boolean, string?) }
TabDef = { id, permission, labelKey,
  fetch: (staff, page: number) -> { rows: { { [string]: string | number | boolean } }, columns: { string } },
  rowActions: { { id, permission, labelKey, run: (staff, rowId: string, args) -> (boolean, string?) } }? }
```

Admin checks `permission` before calling `run` or `fetch`; a `run` still re-validates its own
arguments (a duration from the client is a request, not a fact).

### Built-in actions

| Action | Permission | What it does |
|---|---|---|
| teleport-to, bring | `teleport` | moves the staff to the target or the target to the staff; `onStaffMove` runs first |
| spectate | `spectate` | the server sends the target's user id to that staff's client only (`Spectate`) |
| announce | `announce` | a preset key, or free text filtered `"public"` through TextFilter (refused without TextFilter); sent to everyone in this server |
| shutdown | `shutdown` | kicks everyone in this server with a preset message |
| grant currency | `data.grant` | `Economy.grant(target, amount, "admin:<staffUserId>", currency)` (Economy optional; the action isn't offered without it) |
| data view | `data.read` | framework facts (`firstJoin`, `lastSeen`, `sessions`), every registered data view, and the Economy balance when Economy is enabled |

### Network

Admin's `net.blink` (RemoteScope `STUDWORK_ADMIN`):

| Direction | Event | Who |
|---|---|---|
| client -> server | `Run(actionId, targetUserId?, preset?, duration?, text?)`, `Fetch(tabId, page)`, `PanelOpen()` | any client may send; the server checks staff first |
| server -> one staff | `Rows(tabId, page, json)`, `Result(ok, key)`, `Spectate(userId?)` | only that staff player |
| server -> all | `Announce(text)` | everyone in this server (filtered text or a preset's English string key) |

A request from a non-staff player is **dropped with no reply**, identical to an unknown action,
and counted only in a server log line, so a probing client learns nothing. Every request is also
rate-limited by the framework's Net.

### Replication

Only for staff: `ctx.replicate.set(staff, "staff", { role, permissions, actions, tabs })`, where
`actions` are `{ id, labelKey, target, presets, durations, freeText, permission }` and `tabs` the
tab ids and labels the staff may open. **(contract)** A non-staff player has no `staff` key at
all. Never `setAll`; the staff list is never replicated.

### Client part and the panel

The panel's React code lives in the **server** part (`Admin/server/Panel/`) and is cloned into the
staff player's `PlayerGui` only, so it replicates to that player only: a non-staff client never
receives the panel's code. (Spec seam: delivery calls `player:FindFirstChild("PlayerGui")` and
records it; mock players get a fake `PlayerGui`.) The client part is tiny:
`StudWork.use(Admin).isStaff()`, `.permissions()`, `.role()`, `.panel()` (opens the delivered
panel if present, otherwise does nothing).

Tabs: **Players** (this server's players, up to `panel.playerListMax`, with quick actions),
**Reports** (when Reports registers it), **Audit** (when Moderation registers it), **Announce**,
**Data**. Mobile first: laid out for 667x375 landscape, every touch target at least 44 px, theme
tokens only (no colours in code), every label a `UI.text` key (`Admin.*`, English defaults in the
module's `strings`), and no animation when the player has reduced motion on.

### Save data

None. Roles come from `ServerConfig` and group lookups each session.

## Moderation

### Config (`config.Moderation`)

| Key | Default | Meaning |
|---|---|---|
| `flag` | none | off: every action returns `(false, "disabled")`; joins are unaffected (Roblox's own bans still apply), and pending ban retries keep running |
| `ban.excludeAltAccounts` | `false` | passed to `BanAsync` as `ExcludeAltAccounts`; `false` means the ban also covers suspected alt accounts |
| `ban.applyDeviceBlock` | `false` | passed as `ApplyDeviceBlock` (24 h, desktop only) |
| `ban.displayKeys` | `{ "Moderation.ban.rules", "Moderation.ban.cheating", "Moderation.ban.harassment" }` | the ban messages staff may pick (string keys) |
| `ban.allowFreeDisplay` | `false` | let staff type the ban message; it must pass TextFilter `"public"` (refused without TextFilter) |
| `ban.maxDisplayLength` | `200` | longest free ban message, in characters |
| `ban.defaultDisplayKey` | `"Moderation.ban.rules"` | used when the caller gives none |
| `kick.presetKeys` | `{ "Moderation.kick.generic", "Moderation.kick.rules" }` | kick messages staff may pick |
| `kick.allowFreeText` | `false` | let staff type a kick message |
| `serverBan.defaultSeconds` | `3600` | a this-server-only ban's length |
| `serverBan.maxSeconds` | `86400` | longest server ban |
| `mute.defaultSeconds` | `600` | mute length when none is given |
| `mute.maxSeconds` | `604800` | longest mute (7 days) |
| `mute.textChat` | `true` | a mute sets `TextSource.CanSend = false` |
| `mute.voice` | `false` | a mute also silences voice (`AudioDeviceInput.AccessType = Allow` with an empty list); verify live |
| `warn.presetKeys` | `{ "Moderation.warn.rules", "Moderation.warn.language", "Moderation.warn.cheating" }` | warnings staff may pick |
| `ladders` | `{ default = { { action = "warn" }, { action = "mute", seconds = 600 }, { action = "kick" }, { action = "ban", seconds = 86400 } } }` | escalation steps; `punish` takes the next one |
| `offenses` | `cheating`, `harassment`, `rules` | `{ [offense] = { ladder, displayKey } }`: which ladder an offence climbs and the ban message it uses |
| `strikes.decayDays` | `30` | a strike older than this no longer counts |
| `strikes.max` | `20` | strikes kept per player |
| `auto.enabled` | `true` | `report` may act on its own |
| `auto.permissions` | `{ "warn", "mute", "kick" }` | the only actions `by = "system"` may take (no `ban` by default) |
| `auto.sources` | `{}` | `{ [source] = { threshold, windowSeconds, offense } }`: when the severity a player collects from one source within `windowSeconds` reaches `threshold`, `punish` runs for `offense` |
| `audit.retentionDays` | `90` | audit entries are deleted after this |
| `audit.maxPerDay` | `5000` | entries kept per day key |
| `audit.perTargetMax` | `50` | entries kept per player's own list |
| `audit.flushSeconds` | `10` | how often buffered entries are written |
| `retry` | `{ base = 5, factor = 2, max = 300 }` | backoff (seconds) for `BanAsync`, `UnbanAsync` and store writes |
| `crossServer.kickMaxAgeSeconds` | `120` | a cross-server kick older than this when it arrives is dropped |
| `onUnknownStatus` | `"admit"` | when the pending-ban list can't be read at a join: `"admit"` (let in, re-check every 30 s) or `"hold"` (kick with a "try again" key) |

### ServerConfig (`ServerConfig.Moderation`)

| Key | Meaning |
|---|---|
| `admins` | `{ number }?`: user ids allowed to act while Admin is off (see Actors) |

### Strings

Every message a player sees is a `Moderation.*` key with an English default in the module's
`strings`; games reword them in `GameConfig.strings`. `Moderation.ban.appeal` is the appeal line
appended to every ban message ("Appeal on our group page."): set it, because Roblox asks every
game that bans to offer a way to appeal (below).

### API (server)

Actions that call Roblox **yield**; call them from an action handler or a spawned thread, never
inside `ctx.tx`. All return `(ok, statusOrReason)`.

- `ban(target: Player | number, opts) -> (ok, status)` **(contract)**, `opts = { by, seconds?,
  displayKey?, displayText?, privateReason?, offense? }`. `seconds` nil or `-1` is permanent (needs
  `ban.permanent`); otherwise more than the role's `maxBanSeconds` is refused
  (`"too_long_for_role"`). Calls `Players:BanAsync` with `ApplyToUniverse = true`, the configured
  alt and device options, `DisplayReason` = the English string of the display key
  (`ctx.text.english`) plus the appeal line, and `PrivateReason` = `privateReason` (staff only).
  Statuses: `"banned"`, or `"pending"` when `BanAsync` failed: the player is kicked here if
  present, the ban is saved to the pending list and retried with backoff (audited `"pending"`,
  then `"ok"` or `"failed"`); play continues for everyone else.
- `unban(userId, { by, privateReason? }) -> (ok, status)` **(contract)**: `UnbanAsync` with
  `ApplyToUniverse = true` (a universe unban doesn't lift a place-level ban, so the kit only ever
  bans universe-wide); retried like a ban.
- `history(userId, { by }) -> (ok, { entries } | reason)` **(contract)**: the first page of
  `GetBanHistoryAsync`, cached 60 s; needs `ban` or `audit.read`. In Studio:
  `(false, "unavailable")` (production only).
- `kick(target, { by, key?, text? }) -> (ok, status)` **(contract)**: `Player:Kick` here, or a
  cross-server message when the target is elsewhere. The message is cut to 500 bytes on a UTF-8
  boundary.
- `serverBan(target, { by, seconds? }) -> (ok, status)` **(contract)**: this server only, in memory:
  kicks and refuses a rejoin to this server until it expires.
- `mute(target, { by, seconds?, key? }) -> (ok, status)`, `unmute(target, { by }) -> (ok, status)`,
  `isMuted(player) -> (boolean, untilTs?)` **(contract)**. The mute is saved in the target's
  section, so it follows the player to every server and survives a rejoin.
- `warn(target, { by, key }) -> (ok, status)` **(contract)**: the player sees the localized preset
  (the `Notice` event); counted in `warnings`.
- `punish(target, offense, { by }) -> (ok, step)` **(contract)**: the next ladder step for that
  offence from the player's non-decayed strikes; records the strike in the same transaction.
- `report(player, source, severity, details?) -> boolean` **(contract)**: the automatic hook for
  your anti-cheat or chat heuristics. Never yields. Sums severity per (player, source) within the
  source's window; crossing `threshold` runs `punish` with `by = "system"`. `details` are size
  capped, server only, and kept in the audit entry.
- `audit({ by, target?, day?, limit? }) -> (ok, { AuditEntry } | reason)` **(contract)**: needs
  `audit.read`.

Reasons: `"no_permission"`, `"outranked"`, `"invalid"` (bad argument, unknown key, bad duration),
`"disabled"` (flag off), `"rate_limited"` (Admin's per-staff limits), `"too_long_for_role"`,
`"unavailable"` (history in Studio). The success status of `kick`, `mute`, `unmute`, `warn` and
`serverBan` says whether it took effect here or was sent to the target's server (exact strings in
the implementation; see "Open notes" in the pending file).

Signals **(contract)**: `Actioned(entry: AuditEntry)`, `Muted(player, untilTs?)` (nil = unmuted),
`Banned(userId, seconds)`.

Extensions: none. When Admin is enabled, Moderation calls Admin's `registerAction`, `registerTab`
and `registerAuditSink` in `init`.

### Console

`moderation ban|unban|kick|mute|unmute|warn|punish|history|audit|serverban <userId> ...`. From the
Studio command bar (`player` nil) a command is trusted; typed by a player it gets the same
permission check as the panel.

### Network and client

`Notice(key, argsJson)`: server -> that player only; the client shows the localized warning or
mute notice as a modal or toast. The player's own mute end is replicated as `extra.muted =
untilTs` **(contract)** so the game's UI can show it. Nothing about other players is sent.

### Save data

Section `moderation`, version 1: `{ mute = { untilTs = 0, reasonKey = "" }, strikes = { { offense,
at, step } }, warnings = 0, seen = {} }`. Not replicated (only `extra.muted`). `seen` holds the ids
of processed cross-server messages (at most 50) so a message delivered twice is applied once.

### Shared store keys (`ctx.data.shared`)

| Key | Holds |
|---|---|
| `audit/<dayIndex>` | that day's audit entries, at most `audit.maxPerDay` |
| `audit/u/<userId>` | the last `audit.perTargetMax` entries about one player |
| `bans/pending` | `{ [userId] = { seconds, displayKey, privateReason, by, at, attempts } }`: bans `BanAsync` hasn't accepted yet |

### Text chat and voice mute

A text mute sets `CanSend = false` on every `TextSource` whose `UserId` is muted, re-applied when a
new source appears (`DescendantAdded`) and restored on unmute or expiry. A `TextSource` exists
per channel, and with `CanSend` false the user "can only read messages"
([TextSource](https://create.roblox.com/docs/reference/engine/classes/TextSource)). The voice mute
uses `AudioDeviceInput` access lists, which "should only be assigned from the server"
([AudioDeviceInput](https://create.roblox.com/docs/reference/engine/classes/AudioDeviceInput)).

## Reports

### Config (`config.Reports`)

| Key | Default | Meaning |
|---|---|---|
| `flag` | none | off: `submit` returns `"disabled"` and the screen can't be opened |
| `categories` | `{ "cheating", "harassment", "inappropriate", "scam", "other" }` | the choices; labels are `Reports.category.<id>` keys |
| `note.enabled` | `true` | the optional note box |
| `note.maxLength` | `120` | longest note; filtered `"public"` through TextFilter at submit; without TextFilter notes are dropped and the report is still filed |
| `limits.perReporterPerHour` | `5` | reports one player can file per hour |
| `limits.perReporterPerDay` | `15` | per day |
| `limits.perPairPerDay` | `1` | reports of the same target by the same reporter per day |
| `limits.perTargetPerDay` | `30` | merged reports one target can collect per day |
| `limits.maxOpen` | `300` | open reports kept in the queue |
| `recentSeconds` | `600` | players who left this server within this time can still be reported |
| `retentionDays` | `30` | resolved reports are deleted after this |
| `contextMaxBytes` | `600` | size cap of the context registered functions add |
| `autoAction.enabled` | `false` | feed reports into `Moderation.report` |
| `autoAction.distinctReporters` | `5` | distinct reporters within the window that trigger it |
| `autoAction.windowSeconds` | `1800` | the window |
| `autoAction.source`, `autoAction.severity` | `"reports"`, `1` | the `report(target, source, severity)` call made; still bounded by `Moderation.auto.permissions` |
| `blockPrompt` | `true` | after a report, offer `SetCore("PromptBlockPlayer", target)` |

Over any limit the reporter sees the same "thanks" as for an accepted report: nothing tells a
spammer which limit they hit or that the report was dropped. Limits are counted server-side.

### ServerConfig (`ServerConfig.Reports`)

`admins: { number }?`: user ids who may read and resolve reports while Admin is off.

### API (server)

- `submit(reporter: Player, targetUserId, category, note?) -> (ok, reason?)` **(contract)**: yields
  (note filtering, store write). A second report of the same target merges into the open one
  (`count` and `reporters` grow).
- `queue({ by, status?, limit? }) -> (ok, { Report } | reason)` **(contract)**: needs `reports.read`.
- `claim(reportId, { by }) -> (ok, reason?)` **(contract)**.
- `resolve(reportId, resolution, { by, note? }) -> (ok, reason?)` **(contract)**: needs
  `reports.resolve`; `resolution` is `"actioned"`, `"no_action"` or `"dismissed"`. Writes a
  Moderation audit entry `"report_resolved"` **without reporter ids**.
- `registerContext(fn(targetUserId, target: Player?) -> { [string]: string | number | boolean }?)`
  **(contract)**: adds game context to a new report (the target's level, zone); also an extension
  for `init`. Capped at `contextMaxBytes`.
- Signals **(contract)**: `Submitted(reportId, targetUserId, category)` (no reporter),
  `Resolved(reportId, resolution)`.

```
Report = { id, at, target, targetName, category, reporters: { number } (staff only), count,
  notes: { string } (filtered, staff only), server (JobId), placeVersion, context: table?,
  status: "open" | "claimed" | "resolved", claimedBy: number?, resolvedBy: number?,
  resolution: ("actioned" | "no_action" | "dismissed")?, resolvedAt }
```

### Network and client

`net.blink` (RemoteScope `STUDWORK_REPORTS`): client -> server `Submit(targetUserId: f64,
category: string(1..32), note: string(0..200)?)`; the answer is a `ctx.net.feedback` toast with a
key. The server validates the target (in this server or recently left), the category and the note
length before anything else.

Client: `StudWork.use(Reports).open(targetUserId?)` opens the screen `"Report"` (registered with
`UI.registerScreen` unless the game registered its own): pick a player (this server and recently
left), a category button, an optional note, submit; then the block prompt. `.recent()` reads the
recently-left list. Mobile first like the panel (667x375, 44 px targets, theme tokens, `UI.text`
keys `Reports.*`, reduced motion respected). The staff queue is the Reports tab in Admin's panel
(`fetch` needs `reports.read`).

### Replication

`setAll` of the recently-left players as `{ userId, name }` (so every client can offer them in the
picker): public facts only. Nothing about reports, reporters or counts is replicated to anyone;
staff read the queue through Admin's tab (`Rows`, to that staff player only).

### Save data and shared store keys

Section `reports`, version 1 (the reporter's own, not replicated): `{ sent = { { target, at } } }`,
at most 50; it makes the reporter limits hold across servers.

| Key (`ctx.data.shared`) | Holds |
|---|---|
| `reports/open` | `{ [reportId] = Report }`, at most `limits.maxOpen`, duplicates merged |
| `reports/done/<dayIndex>` | resolved reports of that day, deleted after `retentionDays` |
| `reports/t/<userId>/<dayIndex>` | optional per-target counter (or fields in the open record) for `perTargetPerDay` |

## Audit log

```
AuditEntry = { id: string, at: number, server: string (JobId, or "studio"), placeVersion: number,
  by: number (0 = server or system), byKind: "staff" | "server" | "system" | "console",
  target: number?, action: string, reasonKey: string?, privateReason: string? (filtered or staff only),
  seconds: number?, offense: string?, source: string?, status: "ok" | "pending" | "failed" | "refused",
  note: string? }
```

- **What is logged:** every Moderation action (including refused automatic ones), Admin's panel
  actions through the sink, and resolved reports (without reporter ids).
- **Writes:** entries are buffered and flushed every `audit.flushSeconds`, one `UpdateAsync` per
  touched key (`audit/<dayIndex>` and `audit/u/<userId>`). A failed flush keeps the buffer and
  retries with backoff; shutdown flushes once more.
- **Retention:** on each flush the server deletes `audit/<today - retentionDays - k>` for k = 0..2
  (idempotent, so missing a day is caught up); the per-player lists drop entries older than
  `retentionDays` on every write. Roblox keeps its own ban history independently: unbanning "does
  not remove their ban history" ([Bans](https://create.roblox.com/docs/production/bans)).
- **Who reads it:** `audit.read` staff, through the Audit tab or `Moderation.audit`.

## Cross-server behaviour

- **Bans** are Roblox's: `BanAsync` evicts the player "across all servers" and refuses rejoins
  ([Players.BanAsync](https://create.roblox.com/docs/reference/engine/classes/Players#BanAsync)).
  While a ban is pending (Roblox failed), every server reads `bans/pending` at start and every
  60 s, kicks a listed player who joins, and retries entries it owns or whose `at` is older than
  `2 * retry.max` (takeover from a server that stopped).
- **Kick, mute, unmute, warn** to a player in another server go through `ctx.data.messages`
  (durable: an offline player gets it on their next load; delivery is at-least-once, deduplicated
  by id in `seen`). Mutes and strikes are applied inside the target's save update. A kick older
  than `crossServer.kickMaxAgeSeconds` on arrival is dropped, so a player isn't kicked hours later
  on the next join. The kit never uses MessagingService directly (the framework refuses it to
  modules): Roblox calls its delivery "best effort and not guaranteed", typically 1-2 s
  ([MessagingService](https://create.roblox.com/docs/reference/engine/classes/MessagingService)).
- **Server bans** and **announcements** are this server only.
- **Reports** are one shared queue: every server writes `reports/open`; staff in any server see
  them.
- **Roles** are resolved per server at join; there is no shared staff list.

## Safety and abuse

Moderation tools are themselves an attack surface: players use reports to harass, and staff
accounts get stolen or misused. The kit is built to keep each of those bounded.

- **Harassment through reports.** A group can mass-report a player to get them punished. Reports
  never punish by themselves: `autoAction` is off by default, and when on it needs
  `distinctReporters` different reporters in a window and can only take `auto.permissions`
  actions (no ban). Per-pair, per-reporter and per-target limits cap what one player or a group can
  file, and a spammer can't tell when they were capped.
- **Staff abuse.** Roles with ranks (no upward or self action), per-role `maxBanSeconds`, permanent
  bans behind their own permission, per-staff rate limits, every action audited with the actor,
  and the Admin `flag` to strip all staff powers at once without a restart.
- **Reporter privacy.** Reporter ids and notes are staff-only (`reports.read`), never in any
  non-staff client's state or events, never in signals, and left out of the "report resolved"
  audit entry. The reported player is told nothing.
- **Unfiltered text.** Report notes, free-text announcements, free ban messages and free kick text
  pass TextFilter or are refused or dropped. Games must filter "any displayed text that you don't
  have explicit control over"
  ([Text filtering](https://create.roblox.com/docs/ui/text-filtering)). Private reasons are never
  shown to players.
- **What Roblox already does.** The kit adds to Roblox's systems, it doesn't replace them:
  players can report and block through Roblox's own menus (creators see only aggregate report
  analytics, [Safety](https://create.roblox.com/docs/safety)); Roblox moderates accounts and
  content itself; and Roblox handles platform appeals but "will not mediate" appeals of your game
  bans unless your rules break the Community Standards
  ([Users and players: ban guidelines](https://create.roblox.com/docs/players#ban-guidelines)).

| Case | How it's stopped |
|---|---|
| A group mass-reports one player | `perPairPerDay`, `perReporterPerHour/Day`, `perTargetPerDay`; `autoAction` off by default; no automatic ban |
| A player spams reports | the same "thanks" for every outcome, server-side counters, durable `sent` list across servers |
| A client fakes a staff request | staff check first; a non-staff request is dropped with no reply; Net rate limits |
| A client reads the staff list | never replicated; non-staff state has no `staff` key; the panel code isn't sent to them |
| A moderator bans an admin, or themselves | `"outranked"` |
| A moderator bans permanently or for a year | `ban.permanent` needed; `maxBanSeconds` (`"too_long_for_role"`) |
| A stolen staff account bans everyone | `limits.bansPerHour`, `actionsPerMinute`; the audit names the actor; the Admin `flag` |
| An anti-cheat false positive bans a player | `"system"` may only warn, mute or kick unless you add `ban` to `auto.permissions` |
| The reported player learns who reported them | reporter ids exist only in staff-only records |
| Staff type abuse into an announcement or ban message | TextFilter `"public"`, or refused |
| A ban message names a person or links a server | presets by default; free text is opt-in, filtered and length-capped; follow Roblox's message rules below |

## What Roblox doesn't allow (or doesn't offer)

- **No API opens Roblox's Report Abuse menu**, for a player or at all: `StarterGui:SetCore` has no
  report option, only `PromptBlockPlayer` and friends
  ([StarterGui.SetCore](https://create.roblox.com/docs/reference/engine/classes/StarterGui#SetCore)).
  Reports therefore keeps its own queue and offers the block prompt after a report.
- **Ban messages** (`DisplayReason`, at most 400 characters and text filtered by Roblox) may carry
  appeal or contact information, but "mentions of personal information or direct links are not
  allowed", including "a specific username or handle, or ... a direct link to a Discord server or X
  account" ([message guidelines](https://create.roblox.com/docs/players#message-guidelines)).
  "Visit the Discord in my group/game page" is fine. Private details go in `PrivateReason`, which
  is "never shared with the client"
  ([Players.BanAsync](https://create.roblox.com/docs/reference/engine/classes/Players#BanAsync)).
- **State your rules and offer appeals.** "Creators must clearly state their game rules somewhere
  accessible to all users" and apply them "fairly and not arbitrarily"; `BanAsync` asks you to
  "provide a way for them to appeal" ([ban guidelines](https://create.roblox.com/docs/players#ban-guidelines)).
  Set `Moderation.ban.appeal`.
- **Bans in Studio** can be tested, "but the bans will not apply to production"; `UnbanAsync` makes
  no requests outside production (input is still validated). `Players.BanningEnabled` can only be
  set in Studio's Players properties, not from Luau
  ([Players](https://create.roblox.com/docs/reference/engine/classes/Players#BanningEnabled)).
- **`GetBanHistoryAsync`** "will only succeed on production servers", never in Studio
  ([Players.GetBanHistoryAsync](https://create.roblox.com/docs/reference/engine/classes/Players#GetBanHistoryAsync)):
  `history` returns `"unavailable"` there.
- **Kick messages** are at most 500 bytes; a longer one "is discarded and the user sees the
  default notice" ([Player.Kick](https://create.roblox.com/docs/reference/engine/classes/Player#Kick)).
  The kit cuts on a UTF-8 boundary.
- **Platform-integrated chat** becomes required for all games in May 2027. With it, message text
  is unavailable to game code and `OnIncomingMessage`/`Chatted`-based moderation is unsupported;
  whether `TextSource.CanSend` still applies is not documented
  ([Platform-integrated chat](https://create.roblox.com/docs/chat/platform-integrated-chat)). The
  kit never reads chat text, so it isn't affected by that part; the text mute may stop working and
  must be checked live. Platform chat gives players Roblox's own reporting and muting.
- **Group ranks:** `Player:GetRankInGroup` and `GetRankInGroupAsync` are deprecated; the kit uses
  `GroupService:GetRolesInGroupAsync`
  ([Player.GetRankInGroupAsync](https://create.roblox.com/docs/reference/engine/classes/Player#GetRankInGroupAsync)).
- **Rate limits** for `BanAsync`, group lookups and ban history are not documented; the kit backs
  off on failure and budgets group lookups.

## Guardrails it relies on

- Hard rule 3 (server authority): every client request is checked server-side (staff, permission,
  rank, arguments); the client never decides who is staff.
- Hard rule 4: no raw remotes (`net.blink` per module); no `DataStoreService` or MessagingService
  (`ctx.data.shared`, `ctx.data.messages`); engine services through `ctx.services.get`
  (`Players`, `GroupService`, `TextChatService`, which the framework adds to `Services.ALLOWED`).
- `textfilter`: report notes, announcements and free messages reach players only through
  TextFilter.
- `strings`: no hard-coded English in the client parts or the panel.
- A proposed optional `moderation` lint check would flag `:Kick(` and `BanAsync` outside the
  Moderation module (see the pending file); not part of this release.

## Override levels

1. **Use the defaults:** list the modules, put your staff in `ServerConfig.Admin`, set the appeal
   line.
2. **Config:** roles and ranks, limits, ladders and offences, mute lengths, report limits and
   categories, retention, `autoAction`, `auto.sources`.
3. **Replace a piece:** your own preset keys and wording (`GameConfig.strings`), your own `"Report"`
   screen (`UI.registerScreen`), registered permissions, panel actions, tabs and data views
   (`registerPermission`, `registerAction`, `registerTab`, `registerDataView`), report context
   (`registerContext`), and `Moderation.report` from your own anti-cheat.
4. **Switch one off:** leave it out of `modules` (the others fall back as described above), or use
   its `flag` live. Saved strikes, mutes and the shared stores stay where they are.
5. **Write your own module:** call `Moderation.ban/kick/mute` and `Admin.can` from it, or build your
   own staff tools against the same public API.

## Failure behaviour

| Situation | Behaviour |
|---|---|
| `BanAsync` fails (HTTP, throttled) | the player is kicked here; the ban goes to `bans/pending`, is audited `"pending"` and retried with backoff (`retry`), by any server after a takeover delay; a joining listed player is kicked; then audited `"ok"` or `"failed"` |
| `UnbanAsync` fails | retried the same way; status `"pending"` |
| The shared store is down | audit entries stay buffered and retry; pending bans and reports retry; at a join an unreadable pending list follows `onUnknownStatus` |
| A group lookup fails or is over budget | not staff (or the cached role) until the re-check 60 s later |
| `ctx.data.messages` delivery is slow | the kick, mute or warn applies when it arrives (or on the next load); a kick older than `kickMaxAgeSeconds` is dropped; duplicates are ignored |
| TextFilter missing | free announcements and free ban/kick messages refused (`"invalid"`); report notes dropped, the report filed |
| TextFilter fails for a text | that text is refused or dropped, never shown unfiltered |
| `history` in Studio | `(false, "unavailable")` |
| Admin `flag` off | nobody is staff, no panel; server code and the console still act |
| Moderation `flag` off | every action returns `"disabled"`; joins unaffected; pending retries keep running |
| Reports `flag` off | `submit` returns `"disabled"`; the screen can't be opened; the queue stays readable by staff |
| A player can't receive chat (`AddUserAsync` returns nil) | no `TextSource` to mute; the mute still stands in the save and is applied if one appears |

## Tests (mocked)

Fakes for `Players` (`BanAsync`, `UnbanAsync`, `GetBanHistoryAsync`, failure injection),
`GroupService` and `TextChatService` live in `packages/kits/moderation/tests/Fakes.luau`, passed as
`harness({ services = { ... } })`; the framework ships no moderation fakes. Planned spec files in
`packages/kits/moderation/tests/`:

- `Admin.spec.luau`: every permission boundary; a non-staff client sending each staff request
  (`h:action`) is refused with no reply; no `staff` key in non-staff state; the panel is delivered
  only to staff; group rank cache and lookup budget; Studio everyone staff; live none unless
  configured; `"outranked"`; per-staff limits.
- `Moderation.spec.luau`: a ban during an outage (fails n times -> pending, audited, retried, then
  ok; play continues); unban; the ladder from start to finish; an automatic report that would ban
  is refused and audited; audit retention; cross-server kick; the Studio and no-Admin fallback.
- `Reports.spec.luau`: each spam limit; duplicate merge; the per-target cap; the reporter id never
  in any non-staff client's state or sent events; notes only to `reports.read` staff; `autoAction`
  off by default.
- `ModerationSim.spec.luau` (sim): a ban through an outage; a mute and a kick reaching a second
  server; the full ladder; report spam; faked requests; the staff list never in non-staff state.
- A bench variant with the three modules at 50 players, in the kit's own bench config.

## Not verifiable offline

Real `BanAsync` and its ban modal on join, alt-account propagation and device blocking; real
cross-server latency of `ctx.data.messages`; group ranks from a real group; voice mute through
`AudioDeviceInput` access lists; `TextSource.CanSend` under platform-integrated chat; the panel's
feel on a phone. These go on the live checklist in [manual-qa.md](../../manual-qa.md) (entries
proposed in the pending file).
