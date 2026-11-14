# Changelog

All notable changes to StudWork are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Within a major version the
module API (`docs/framework/module-api.md`, `packages/framework/shared/Types.luau`) only grows:
nothing is renamed or removed, and deprecated calls keep working.

Identifiers like `R19` or `V1` are issue ids: open ones are listed in [docs/known-issues.md](docs/known-issues.md), fixed ones in its "Fixed ids" index.

## [Unreleased]

## [1.9.0] - 2026-11-14

An additive cleanup release; no new kits. Live Roblox services, native device emulation and a
two-player session have not been verified. See [known issues](docs/known-issues.md) and manual QA.

### Added

- `GameConfig.itemRenames` validates item-id mappings at boot. Inventory's load transform preserves
  copy identity and provenance; Mail rewrites queued gift item ids. The public load transform runs
  after migrations and before sanitization.
- Leaderboard centisecond formatting (`m:ss.cc`), explicit `userId` tie ordering among fetched rows,
  and the independent ordered-store `topWithTies` API with a bounded scan and explicit failure when
  complete boundary ties cannot be proven. A kit fetch cutoff can exclude tied rows. Achievement-time
  ordering (`tieBreak = "earliest"`) is **not shipped**: it fails boot; no migration is supported.
- Public Rarity maximum luck, Plot item facing and label configuration, configurable HUD toast layout,
  and toast holding while a modal is open.
- Read-only `ctx.data.shared.get`, generic console authorization and admin checks, and MemoryStore
  request-unit reservations; Admin registers the console policy when enabled. Public Lune harness
  helpers support player-console authorization tests and Roblox value constructors in Config.
- `tools/new-project --ref` supports development branches or commits; release-tag pinning remains
  available. Public testing recipes cover save renames and console authorization.

### Changed

- Replication reuses unchanged subtrees and reduces transaction allocation. A quiet pre-deferral
  benchmark measured KITS-QUESTS 1.019 ms/tick against the 1.13 ms gate; the final release benchmark
  remains required (O21). Carry's separate performance issue remains open (O30).
- Notification scheduling adopts older queued jobs. A successful HTTP 2xx is not sent again while
  ledger completion is retried. To avoid duplicate sends, a crash or ambiguous result around request
  issuance can instead lose a notification; this is not an end-to-end delivery guarantee.
- `tools/make-module` targets the current framework major/minor; `tools/new-project` prints the
  single-game next-step hint without a game name. Generated-spec typechecking conventions are
  documented.

### Fixed

- Scheduled Notifications reserve request budget for completion before sending, addressing repeat
  sends after a successful request when an empty server cannot immediately finish ledger writes.
- `tools/make-migration` formats only its output and resolves section names referenced by `data.key`;
  `tools/sync-projects` removes stale generated client mappings.
- Placeholder notification documentation matches its informational log level.

## [1.8.0] - 2026-11-13

Five new kits with ten kit modules: quests (Quests, Goals), carry (Carry, Movement), companions
(Companions), player (Codes, Settings) and moderation (Admin, Moderation, Reports), plus the small
framework additions they are built on. Additive: no module API was renamed or removed. Nothing here
has been checked against live Roblox services yet; see the manual QA checklist ("New in v1.8.0") and
known issues O14 to O45, S5 and S6 (the quests and carry tick costs are O21 and O30).

### Added

- **Ten kit modules in five kits**, all normal modules on the public module API (a game lists them in
  `GameConfig.modules`; each works when left out):
  - **Quests and Goals** (quests kit, `packages/kits/quests/`,
    [docs/framework/kits/quests.md](docs/framework/kits/quests.md)), each with a `flag` kill switch:
    - **Quests:** config-defined daily, weekly, story-chain, one-time, repeatable and event quests.
      Daily and weekly sets are dealt from a weighted pool deterministically per player per period
      (seed = user, period, pool version, slot, reroll index) and saved, so a rejoin or server hop
      shows the same set; one free reroll per daily slot per day (config). Periods follow the
      framework clock in `utcOffsetHours` and only move forward, so a server hop across the reset
      can't re-deal a set. Objectives: counters (`progress`), thresholds and built-in sources from
      Economy, Inventory, Rebirth, Streak and Leaderboards signals, plus game-registered sources.
      Rewards: currency, items, free Rarity rolls at luck 1 whose odds the quest board shows, and game
      handlers; a claim and its grants are one transaction, so a reward is granted exactly once
      (double taps, save failures, shutdowns, rejoins on another server). Progress is batched in
      memory (no save write per increment) and safe to call inside a game's own transaction. A quest
      board screen, a HUD tracker for pinned quests and claim toasts, all theme-driven, localized and
      usable at 667x375 with touch and gamepad. No Robux.
    - **Goals:** the first-session goal chain and next-goal pointer: a HUD pill, one world beam toward
      the target and an off-screen edge arrow (StreamingEnabled-safe: last known position or a
      configured fallback), a game "what's next" after the chain, one analytics funnel step per goal.
      Never blocks input, never opens a screen or moves the camera. Works without Quests. Players who
      joined before a game added Goals start with the chain finished.
    - Both modules boot with no config.
  - **Carry and Movement** (carry kit, `packages/kits/carry/`,
    [docs/framework/kits/carry.md](docs/framework/kits/carry.md)); each works without the other (with
    Movement absent or its flag off, Carry falls back to its own clamp):
    - **Carry:** objects carried by one or more players. The server drives them (anchored, CFrame
      interpolated on Heartbeat, rate-clamped, `CanQuery` off while carried). Includes hand-off,
      throw-and-catch, join/leave, drop rules (hard-landing drops are **opt-in**, off by default: when
      a game sets `hardLandingSpeed`, each fall is decided at its touchdown, at least the carriers'
      jump apex plus `hardLandingMarginStuds` high, with known limits listed in known issue O31),
      delivery zones (`Delivered` fires once per arming, with the carrier list and timings), a kill
      plane, the `carryPickUp` / `carryDrop` / `carryHandOff` actions, and touch, keyboard and gamepad
      bindings. Dropped objects go to a `CarryDropped` collision group that excludes characters;
      `CanCollide` is never turned off by default.
    - **Movement:** a server-side movement validator. It checks a sliding-window speed cap with
      ping-aware lag allowance, a per-sample teleport cap, an analytic path sweep against tagged
      `hazard`/`noEntry`/`checkpoint` volumes, a ground cast with a jump/fall envelope, a wall sweep
      and a rise cap. Its casts respect `CanCollide` and the character's own collision group, so
      zones, checkpoints and carried or dropped objects are never a wall. Platform- and seat-relative
      motion, server-move anchors and respawn settling cover legitimate moves. Also
      `startRun`/`endRun`, `teleport`/`exempt`, `active`, and a `log` (default) / `strike` /
      `resetPosition` / `disqualifyRun` policy. A Studio-only `movement samples` console command shows
      a player's live samples.
    - `useWorld` on both modules is a documented kit-level test seam.
  - **Companions** (companions kit, `packages/kits/companions/`,
    [docs/framework/kits/companions.md](docs/framework/kits/companions.md); needs Items and
    Inventory): server-validated copy-uid equipment, saved selections, equip best, transaction-safe
    ownership cleanup and capped opt-in income bonuses; local following with formations, ground
    snapping, motion preferences, distance budgets, reusable variant looks and a themed touch equip
    screen.
  - **Codes and Settings** (player kit, `packages/kits/player/`,
    [docs/framework/kits/player.md](docs/framework/kits/player.md)), independent of each other:
    - **Codes:** free promotion codes with transactional rewards (every reward and the redemption
      record commit in one transaction), durable cross-server use limits and cached live promotion
      definitions from experience configs. No paid rewards or paid rolls.
    - **Settings:** owner-only, validated, saved player preferences and accessible settings screens.
  - **Admin, Moderation and Reports** (moderation kit, `packages/kits/moderation/`,
    [docs/framework/kits/moderation.md](docs/framework/kits/moderation.md)), each working alone:
    - **Admin:** staff roles with ranks and permissions from `ServerConfig.Admin` (users and group
      roles through `GroupService:GetRolesInGroupAsync`, cached and budgeted), a staff panel delivered
      only to staff (Players, Announce, Data tabs; teleport, spectate, announce, shutdown, grant
      currency, data view), per-staff rate limits, extensions other modules use to add permissions,
      actions, tabs, data views, an audit sink and a text filter. `allow` (permission plus per-staff
      limits; only real bans count toward `bansPerHour`), `rankOf`/`rankOfUserId` (rank of a present
      or absent user), `rankOfChecked` (the rank only when known without a group lookup; nil =
      unknown, so callers fail closed), `studioRoleOnly` and `limitsOf` (role caps). Studio: everyone
      is staff; live: nobody unless configured. Optional Economy and TextFilter.
    - **Moderation:** `ban`/`unban` through `Players:BanAsync`/`UnbanAsync` (a transient failure
      kicks locally and goes to a per-user pending entry with a sequence number and a lease, found
      through a sorted map index; other errors fail), `history`, `kick` (cross-server through
      `ctx.data.messages`), `serverBan`, `mute`/`unmute` (text chat `CanSend`, optional voice),
      `warn`, offence ladders with decaying strikes (`punish`), an automatic hook (`report`) bounded
      to warn/mute/kick, `record` for other kit modules' audit entries, and a retained audit log
      chunked per server in `ctx.data.shared` (a day read touches at most `audit.chunksPerRead`
      chunks, paged; a target read one key). Ladder steps may name their message (`key`), offences
      their warning (`warnKey`). Every mutating call takes a required actor
      (`by = Player | "server" | "console" | "system"`).
    - **Reports:** a mobile-first report screen, rate limits per reporter, pair and target, merged
      duplicates, filtered unattributed notes, reporter ids only for `reports.reporters` staff, no
      reports about the viewer, higher staff or staff whose rank is unknown, the staff queue (a
      sorted map index, paged up to `queue.maxOpen`; claimed reports resolved by the claimer or a
      higher rank) as an Admin tab and through `queue`/`detail`/`claim`/`resolve`, optional
      auto-action through Moderation (off by default), the block prompt after a report.
- **Framework additions** used by the new kits, open to any module:
  - `ctx.configValues.snapshot()` (server only, yields): an experience configuration snapshot
    through the framework, fakeable with `services.ConfigService`. A module caches it, bounds its
    refresh and validates each value; raw values are never replicated.
  - `ctx.services.get` allows `GroupService` and `TextChatService` (module-api §24.1).
  - `ctx.gameConfig.analytics` (a frozen copy of `GameConfig.analytics`), so a module can read the
    `funnel` list.
  - The `CoreUIScale` player attribute: a local UI scale preference that `UI.ScaledRoot` multiplies
    with its responsive scale and follows when it changes.
- **API additions to existing modules:** Plot's `extensions.decorate(id, fn) -> DecoratorConnection`,
  an additive display decorator: dependent modules style cloned displays before measurement, with
  existing-display refresh and collision sanitization (Companions uses it for its looks).
- **Examples:** `examples/quests-demo/` (every Quests and Goals surface in Studio, with Studio-only
  console commands to force states) and `examples/carry/` (the carry kit's fixture game).
- **Tools:** `tools/new-game --modules` and `tools/new-project --modules` know the ten new modules
  (discovered from the kit folders; the NewGame spec counts 25 kit modules). `tools/bench` variants
  `KITS-QUESTS` (KITS-ALL plus Quests and Goals, 50 players with 10 active quests progressed every
  tick), `KITS-ALL+carry`, `CARRY-20x4` and `MOVEMENT-50`, each carry variant with a control.

### Changed

- **Framework feedback sounds play through a SoundGroup.** Pooled feedback sounds are routed to the
  SoundGroup named by the local player's `CoreEffectsGroup` attribute, or to a `"CoreEffects"` group
  under `SoundService` when it is unset; changing the attribute reroutes sounds already playing and
  keeps their gain. This applies to every game: the default group has volume 1, so nothing sounds
  different until a game or the Settings module changes that group's volume.

### Fixed

- Leaderboards: `signals.BoardRefreshed` is reachable through the module's api
  (`StudWork.use(Leaderboards).signals.BoardRefreshed` was nil: the signals table was a plain table
  the framework copied before `init` created the signal).

## [1.7.1] - 2026-11-12

A patch release: the Linux CI failure and two tool gaps. No module API change.

### Fixed

- **Tests on Linux CI.** With `$TMPDIR` unset, specs that build a temp folder fell back to
  `<cwd>/.cache`; Lune's `process.cwd` ends in `/`, so the path had `//`, and the test harness's
  prefix strip left an absolute-looking `/.cache/...` that failed to load (4 failures in
  `Runner.spec.luau`). The harness now normalises paths before making them relative
  (`tools/lune/testkit/pathutil.luau`: repeated `/`, `.`, a cwd with or without a trailing `/`), the
  specs join temp paths through it (an empty `$TMPDIR` counts as unset), and a relative folder
  argument with a trailing `/` (`tools/test examples/sandbox/src/`) no longer gives `//` paths.
- **The local gate mirrors CI for this case.** `tools/test` (core repo, with or without path
  arguments) first runs the runner self-test with `$TMPDIR` unset, a cwd ending in `/`, a
  doubled-slash spec path and a trailing-slash folder argument, so a Mac run fails where Linux CI
  would.
- **`tools/make-migration` in a single-game project.** A referenced `data.version`
  (`version = Save.VERSION`, a local) is read by evaluating `module.luau` under Lune, and the one
  literal it comes from is bumped (the name exactly, the literal the whole value), read back before
  anything is written. `--from <n>` gives the current version when it can't be read (refused when it
  disagrees with a version that can be read or leaves a gap after the last migration). A version it
  can't bump (`Base.VERSION + 1`) is refused with nothing written unless `--from` is given. A literal
  is read only when it is the whole expression (`1 + Base.VERSION` used to be read as `1`).
- **The new migration reaches the place.** `tools/make-migration` adds
  `"migrations": { "$path": "modules/<folder>/migrations" }` next to the node that maps the module in
  each of the game's `*.project.json` files, including the game's own module
  (`ReplicatedStorage.GameModule`, which mapped only `module.luau`). A module inside a game that no
  project file maps is now refused before anything is written, with the exact entry to add (it used
  to write the migration and print a note).
- **`tools/new-project --modules` / `tools/new-game --modules`:** every kit you name goes in the
  game module's `dependsOn` instead of `optional` (a named kit the template doesn't refer to gets a
  ref line there); a kit added only as another kit's dependency keeps the template's place.

## [1.7.0] - 2026-11-12

The features real games need: four new kit modules (Notifications, Leaderboards, Badges,
TextFilter) and two framework features (environments and flags, localization), with the store,
service and Open Cloud surfaces they are built on. Additive: no module API was renamed or removed.
Nothing here has been checked against live Roblox services yet; see the manual QA checklist
("New in v1.7.0") and known issues O8 to O13.

### Added

- **Four kit modules**, all normal modules on the public module API (a game lists them in
  `GameConfig.modules`; each works when left out, and each has a `flag` kill switch):
  - **Notifications** (engagement kit): experience notifications through Open Cloud with the key in
    Roblox's secrets store (`HttpService:GetSecret`); without a key or with a placeholder
    `messageId` it logs and sends nothing. Opt-in prompt rules (never on join; `minSessions`,
    `minSessionSeconds`), message templates, per-player, per-actor (`limits.perActorPerDay`) and
    per-server limits, quiet hours (the offset is kept for offline recipients), future sends on a
    sharded shared due list that any running server sends (Roblox can't schedule a notification),
    strict launch data. API `send`, `schedule`, `cancel`, `suggestOptIn` (returns
    `(boolean, reason?)`); signals `Sent`, `OptInPrompted`, `LaunchedFrom`.
  - **Leaderboards** (engagement kit): all-time boards on ordered stores and daily or weekly boards on
    MemoryStore sorted maps reset by the framework clock, a top N shared by every server (one reader
    per board on a short lease), the player's own rank, built-in sources (Economy, Rebirth, Streak)
    and `registerSource`. Values come only from the server: no client action writes a board.
    `max`/`sum` submits are combined in memory and join the save within 30 s, on each store write, on
    leave and on shutdown. API `submit`, `top`, `rank`, `refresh`, `registerSource`; signal
    `BoardRefreshed`; client `board`, `mine`, `open`, `attach`.
  - **Badges** (engagement kit): awards that are recorded first and sent once, with retries and
    backoff, a cached ownership check at join and triggers (`manual`, `join`, `streak`, `rebirths`,
    `item`, `currency`, `leaderboard`); a failed award never blocks gameplay. API `award`, `has`
    (+ `txApi.award`, `purchaseOps.award`); signal `BadgeAwarded`; client `earned`, `onAwarded`. In
    Studio nothing is sent; a recorded award shows a toast marked "(Studio preview, not sent)" once
    per player and badge per session (`studioFeedback`).
  - **TextFilter** (social kit): `FilterStringAsync` by audience (`public`, `friends`, `private`),
    `IsContentSharingAllowed`, a bounded re-display cache, per-author submission and re-display
    limits, and kept originals that live in TextFilter's own save section and never reach clients.
    API `filter`, `textFor`, `store`, `shown`, `release`.
- **Framework features** (not modules; always on, inert until configured):
  - Environments and flags: `GameConfig.environments` (generated from `deploy.json`), `StudWork.env` /
    `ctx.env`, `GameConfig.flags` and `ServerConfig.flags`, `StudWork.flags` / `ctx.flags` on server
    and client, a live override through `ConfigService` (`GameConfig.flagOverride`, read on a budget,
    cached, picked up without a restart) and a `flags` console command. A `testOnly` flag that would
    be on in live is a boot error, and the live override can't turn one on.
  - Localization: `defineModule.strings`, `GameConfig.strings` and `localization`, `ctx.text`,
    `StudWork.text`, `UI.text` and `UI.useText`, through `LocalizationService` translators with an
    English fallback (never a blank). The UI kit's English moved into `ui.*` keys; Roblox's automatic
    translation keeps working.
  - Stores: `ctx.data.ordered(name)` and `ctx.data.sortedMap(name)` (per module, budgeted, retried
    with backoff, memory-charged against a per-module share), `ctx.data.census()` (sharded past 500
    servers; every server reads the shard count) and `GameConfig.storeBudgets`.
  - `ctx.services.get(name)` (engine services a module may use, replaceable in specs),
    `ctx.openCloud` (deny-by-default through `ServerConfig.openCloud` per secret, module, method and
    path; data store, memory store, config and Luau execution paths always refused),
    `ctx.policy.allows(player, field)` (permission fields) and `ctx.policy.restricted(player, field)`
    (restriction fields, true until known).
- **API additions to existing modules:** `Streak.expiresAt(player)`; `Rebirth.count(player)`.
- **UI kit:** `UI.Leaderboard` (own-row token `colors.leaderboardSelf`) and `UI.LeaderboardFormat`;
  `UI.Odds.pityLine` and `luckLine` take an optional text resolver.
- **Framework kick messages** are now the strings `framework.kick.saveFailed`, `.sessionEnded` and
  `.legacyImport` (same English; `Server.KICK_*` still work), so a game can reword or translate them.
- **Lint:** new `strings` check (hard-coded English in the UI kit, kit client parts and framework
  client code) and `textfilter` check (client text reaching players, replication or shared stores
  without TextFilter; only TextFilter's return values count as clean; named, dotted and wrapped
  handlers are followed; listable in `studwork-legacy.json`), each with planted violations in the
  self-test; the `purchases` check also covers `ConfigService`, `:GetSecret(`, `:RequestAsync(` and
  `:PostAsync(`.
- **Tools:** `tools/sync-projects` writes `src/shared/Config/Environments.luau` from `deploy.json`
  (`--check` fails on drift) and maps a game's `src/shared/Localization` as `LocalizationService`.
  `tools/new-game --modules` and `tools/new-project --modules` know the four new modules.
  `tools/typecheck --offline`; `tools/bench` variant `KITS-ALL` (every v1.7.0 module on) is the tick
  budget reference. An unknown console command suggests near matches.
- **Testing:** harness options `env`, `placeId`, `universeId`, `services`, `openCloud`, `secrets`,
  `locale`, `translator`, `storeBudgets`, `census`, `strings`, `localization`, `instancePlayers`;
  in-memory ordered stores and sorted maps with Roblox's limits (`h:orderedStore`, `h:sortedMap`);
  fakes for BadgeService, TextService, UserService, ConfigService, Open Cloud, translators and the
  experience notification service; the fake `game` has `Workspace`, `Players` and `HttpService`; a
  part with a `net.blink` gets a recording `part.net`; `h:sent(Module?, Event?)`.
- **Docs:** a page per new module and feature under `docs/framework/kits/` (each opens with a quick
  start mirrored by a spec), `docs/framework/testing.md` (testing a game module), module API section
  23, kit contract, guardrails, UI README, manual QA checklist ("New in v1.7.0") and known issues O8
  to O13, U5 and U6. The sandbox and the new-game template show every new module, flag and string;
  new projects get a worked `src/server/GameModule.spec.luau`.

### Changed

- `StudWork.test.harness`: `h:addPlayer` returns a userdata proxy by default, like a live `Player`
  (`type(p) == "userdata"`, `typeof(p) == "Instance"`), so a `type(p) == "table"` check fails in a
  spec as it would live. A spec that uses `pairs`, `rawget`, `setmetatable` or `table.clone` on a
  player breaks: pass `instancePlayers = false` to keep plain table players.
- Streak re-evaluates online players once per day change instead of every 60 s.
- Replication reuses a module's part of the replicated state while nothing in it changed.
- The scaffolded game module: neutral description, version check and `dependsOn` / `optional`
  comment; `new-game` rewrites the console prefix in the scaffold's help text; console commands take
  an optional last `[userId]` (a handler's `player` is nil from the command bar and `h:console`).
- `tools/typecheck` says when it downloads Roblox type definitions on a first run and counts errors
  and warnings separately; `tools/lint` says "run tools/format" when StyLua fails.

### Fixed

- `tools/net` no longer fails in roblox-core, where there is no `games/` folder: it only searches the
  roots that exist.
- `--help` and `-h` now print usage and exit 0 on every tool. `tools/build`, `dev` and `typecheck`
  answered "no such game", `make-module`, `make-migration` and `make-screen` reported an unknown
  option, and `tools/sync-projects`, `test-adopt` and `test-games-repo` ran instead of helping.

## [1.6.2] - 2026-11-12

UI polish and three fixes found by the first game built on StudWork. No new features; the module
API and the UI kit's props only grew.

### Fixed

- **The odds panel's region notice is never cut off.** It showed one line ("... You can") on phones
  while `TextFits` still reported true. Multi-line kit text (the notice, the luck/pity/mutation
  lines, Toast messages) is measured with `TextService` at its real width instead of relying on
  `AutomaticSize`, through the new `UI.WrappedText`.
- **Odds item names are readable on phones.** With the default text sizes, kit text never renders
  below the new theme metric `metrics.minTextSize` (default 11 real pixels, after the kit's
  responsive and Modal scales; a theme that raises it must raise its text sizes too). Names use a
  fixed size, wrap to 2 lines and end in "…"; tapping a name shows it in full under the row. Rarity
  badges and percentages keep their columns.
- **"Odds" appears once.** The default Odds screen, the sandbox, the new-game template and the
  override examples pass `title = false` to the `OddsTable` inside their window.
- **Buttons inside `UI.Modal` can be clicked.** The tap-blocking layer sat above the panel; the
  panel is now above it and the close button above both.
- **A Modal never runs off the screen.** Its content scrolls inside 88% of the screen height,
  computed in the content's own design pixels, instead of growing past the top and bottom edges.
- **The sandbox and the new-game template's odds window was blank.** Their ScreenGui used the
  default `ZIndexBehavior.Global`, so the Modal's backdrop covered the panel. They (and the override
  examples) use `Sibling`, like the UI kit's own ScreenGuis; `UI.Modal` warns once in a Global
  ScreenGui. **Games: set `ZIndexBehavior = Enum.ZIndexBehavior.Sibling` on any ScreenGui that
  renders `UI.Modal`.**
- **Item cards fit their size.** Long names clipped (scaled text in a box one line high); now they
  wrap to 2 lines with "…", the text rows keep readable sizes and the icon takes the space left
  (at least 120×160 design px for every optional row; a smaller card clips its contents).
- **Economy's client part loads**, so the coin counter is on the HUD again. Its definition never
  declared `client = "Economy"`. A test now checks that every kit module with a `client/` folder
  declares it. Games that registered `"Economy.currency"` themselves as a workaround can delete
  that registration.
- **Lune specs in a single-game project see the root `default.project.json`** also when the spec
  path is absolute, so a spec under `src/` can require `ReplicatedStorage.Game.*` with no copied
  project file. `tools/test-single-game` runs such a spec by discovery, relative and absolute path.

### Changed

- Theme default `metrics.text.min` (the smallest size scaled kit text may shrink to) is 14 design
  pixels, was 9; `TextFit.MIN_TEXT_SIZE` likewise. A tight custom label that only fitted at 9–13 px
  may need more room.
- `UI.Modal` content scrolls instead of the whole panel shrinking below the readable minimum
  (`ModalFit.minScale`). Content is laid out with a 12-px gap (the theme padding), was 8.
- `UI.Toast` no longer pops in from 60% scale (the scale would take its text below the minimum).
- `UI.OddsTable` rows are 48 px tall (was 36) and the name/badge/percent columns are 38/37/25%
  (was 42/33/25%).
- `UI.ItemCard` names and income use the theme's small text size instead of scaled text; the icon
  is sized from the space left. The Inventory screen's cells are 120×160 (was 96×128).

### Added

- Theme metric `metrics.minTextSize`; `UI.WrappedText`; `OddsTable` prop `title = false`; in the
  pure modules under `ReplicatedStorage.UI`: `ModalFit.minScale(tokens)`,
  `ModalFit.contentHeight(...)` and `ItemCardLayout` (module-api §22).
- A kit-wide text-fit check: `tools/lune/uifit/` (every UI component, four sizes, planted
  violations) and the Studio audit `tools/studio/ui-text-fit.luau`, which measures clipped text,
  text under the minimum size, blocked Modal buttons, Modals off screen and overflowing containers
  at desktop, small phone, large phone and tablet sizes (docs/manual-qa.md).
- The README shows real code under the banner: a minimal game config and a client using
  `StudWork.use`.

## [1.6.1] - 2026-11-11

Patch fixes and safety hardening from the v1.6.0 review. The module API remains additive.

### Fixed

- **Unknown gamepass ownership never becomes a guessed purchase result.** A purchase that needs
  a pending or failed pass lookup retries with nothing granted or recorded, even if its handler
  catches the error. Slow-lookup tests cover loading on time and safe receipt redelivery.
- **Undeclared legacy writes fail loudly in tests and Studio.** A bridge declaring
  `writesLegacyData = false` that writes through the legacy mock (including receipt-history
  writes) answers `NotProcessedYet` and logs the product, module, store and key. Studio compares
  the imported keys before and after the handler; failed reads fail closed. Live servers retain
  declaration-only checks, and warn once at boot with analytics `LegacyCodeLive` when bridges or
  legacy list entries remain. The adopted boot passes the mapped `StudWorkBoot.LegacyList`.
  Detection limits are stated in adopting.md §4.3 and known-issues O6.
- **Adoption guardrails:** the adopted marker is sticky across git history. Removing it or the
  legacy list cannot bypass lint or live-publish verification; missing/shallow history requires
  `--verify` to pass. Optional `tools/lint --anchor-remote` compares the baseline and marker with
  the remote default branch. Generated projects include full-history CI using it and the pinned
  framework toolchain. A history rewrite resets local anchors (documented).
- **Place-file safety:** `.studwork-from-place.json` records the original's name, path and SHA-256.
  `--strip-place` and `--from-place` refuse to overwrite its path or content regardless of name.
- **OddsTable:** rarity badges, item names and percentages scale/wrap within their columns rather
  than clipping on narrow screens. Theme token `metrics.text.min` supplies the minimum scaled
  text size. Rendered Studio checks cover desktop, small/large phones and tablet sizes.
- **Adopted client boot:** wait for initial replication before requiring the framework from
  ReplicatedFirst, preventing a partially replicated Framework from failing on a missing child.
- **Migration playbook:** clarify overlapping old Config mappings, leftover project-file remote
  instances, old item-uid references, game-owned paid rolls, formatting and notes from step 0.

### Changed

- **The default gamepass prefetch wait drops from 5 to 2 seconds.** Configure
  `GameConfig.shop.passPrefetchTimeout` (seconds, range 0–5); invalid values fail boot. Reason:
  a slow MarketplaceService unnecessarily held every join's save load for up to 5 seconds.
  Lookups continue in the background. `PlayerLoadTiming` records total/load/prefetch durations,
  pending lookup count and timeout status. `Shop.PASS_PREFETCH_SECONDS` remains as the upper bound.
- `ctx.shop.ownsPass` inside a transaction refuses unknown ownership rather than reading a failed
  lookup as not owned: purchases retry; other transactions error. This prevents correctness from
  depending on the prefetch timeout.
- `ctx.shop.legacyReceipts` accepts optional `checkDays` (positive days, default 90) for the window
  after `until`. After the window, very late old receipts grant normally. Imported receipt-id
  retention remains 90 days. Both cutover checklists explain the distinction.
- `tools/lint` rejects unknown arguments. `tools/publish --live` refuses when the adopted marker's
  history cannot be established. Empty `studwork-legacy.json` files stay mapped into adopted places.

## [1.6.0] - 2026-11-11

Agent-driven adoption of existing Roblox games, plus two framework requests (odds preview at any
luck, per-item luck). The module API only grows; `framework = "^1.3.0"` ranges still match.

### Added

- **Adopting an existing game** (`docs/framework/adopting.md`, the agent playbook
  `docs/agents/adopt-existing-game.md`, the copy-paste prompt `docs/agents/migrate-prompt.md`, and
  `AGENTS.md` at the repo root, an index for any coding agent):
  - `tools/adopt --audit <project|place> [...]`: a read-only static audit of a Rojo repo or a
    place file (DataStores and save libraries with their key patterns, purchases with what each
    product sells and where its history lives, remotes, leaderstats, UI, globals, shared stores
    across places), rated risks (`critical` / `high` / `medium` / `low`) and a numbered plan, in
    `studwork-adopt-report.json` + `.md`. Blink-generated files and vendored save libraries are
    skipped; product ids resolve through constant modules.
  - `tools/adopt --from-place <file> [--out <dir>]`: a Studio-only game's code containers become a
    Rojo project (the place file is never modified; the extracted scripts are recorded).
  - `tools/adopt --init <project> [--name] [--modules A,B|none] [--tag] [--url] [--dry-run]`: adds
    StudWork to an existing game (the `studwork/` submodule at a tag, `studwork.json` with
    `"adopted": true`, wrappers and hook, the game module `modules/<gameId>/` with server and
    client parts and a sim-boot spec, the boot scripts `studwork-boot/`, a minimal GameConfig with
    the audit's product ids when the game has none, a merged `default.project.json` that keeps
    every existing entry, and `studwork-legacy.json`).
  - `tools/adopt --verify <project>`: fails while anything unsafe for going live is left (a
    critical risk, an `onLegacyProduct`, a `purchases` legacy entry, a script left in or
    extracted from the place file that still uses DataStores or purchases, a stale `$path`).
    `tools/publish --live` runs it.
  - `tools/adopt --strip-place <project> [--extracted] [<instance path> ...]`: retires scripts
    left in a place file into `<name>.studwork.rbxlx` and repoints `studwork.json`; the original
    place is kept for rollback.
- **`ctx.data.importLegacy`**: a module imports its players' old saves once, at join, read-only
  (raw DataStore, ProfileService / ProfileStore, DataStore2 with Combine, or a map of sources), in
  one non-yielding transaction with the session lock re-checked; a failure kicks with nothing
  written. Optional `merge` for old saves changed after the import, `receipts` for old purchase
  ids, `itemTag` for imported items. Old stores are only ever read.
- **Purchase bridge** in Shop: `ctx.shop.legacyReceipts({ name, key, until? })` reads an old
  purchase-history store so an old receipt never grants twice; `_framework.legacyPurchases` keeps
  imported receipt ids (by age, 90 days); `ctx.shop.onLegacyProduct` runs an old product handler
  through Shop's duplicate checks in test places only.
- **Transitional guardrails**: `studwork-legacy.json` lists old files with the checks they still
  break (warnings, counts may only shrink against `legacyBaseline`, anchored to the adoption
  commit; `ProcessReceipt`, `special` and `packages` are never downgraded). The pseudo-check
  `style` (every old source, at init) skips selene and StyLua in `tools/lint` and turns
  `tools/typecheck` problems into warnings.
- `tools/test-migration`: runs every legacy import against synthetic sample saves
  (`tests/legacy/*.json`): field coverage, idempotence, failure kicks, partial saves, merge, items
  over the cap, sold fields and paid currencies; prints the import's failure reason and output.
  `tools/test` runs it in an adopted project.
- `tools/format [--check]`: formats with the core's StyLua config, over the files lint checks.
- `tools/test-adopt`: `tools/adopt --init` end to end on the three fixture games
  (`examples/legacy/legacy-example-a` place file, `-b` ProfileService, `-c` DataStore2), run by
  `tools/test`.
- Sim: sim players support leaderstats (`FindFirstChild`, `WaitForChild`, `Instance.new` Folder and
  value classes); `server:action(player, module, name, ...) -> (ok, result | reason)`;
  `{ legacy = "world" }` reads the World's mock DataStores as old stores.
- **Rarity / Compliance** (framework requests): `getOddsDetail(tableId, player?, luck?)` previews
  the odds at any luck; per-item luck (`discloseItem`, `clearItem`, `opts.item` on rolls, client
  `read.itemOdds`) for paid rolls whose luck belongs to one item.

### Changed

- `ctx.shop.ownsPass` never yields for a loaded player: every `products.passes` entry is looked up
  at join, before the save loads (a join can wait up to 5 s for MarketplaceService); inside a
  transaction an unknown pass errors instead of yielding.
- The `remotes` guardrail message points to module actions instead of the v1.2 `Core.Net.handle`.

### Fixed

- Economy: a currency listed in `currencies` can be granted without a `startingCurrency` key.
- `tools/test`: a test that never completes (a yield nothing resumes) fails with its reason after
  `STUDWORK_TEST_TIMEOUT` seconds (default 60); the run could exit 0 with no output before.
- The legacy reader treats an unpublished place in Studio ("publish this place to access
  DataStore") as no API access: the import is skipped for the session instead of kicking.

## [1.5.0] - 2026-11-11

Single-game projects. No module API change; `framework = "^1.3.0"` ranges still match.

### Added

- **Single-game projects** (`docs/framework/single-game-project.md`): a third project layout next to
  the core repo and the games repo. The repository root is the game and StudWork is the git
  submodule `studwork/`, pinned at a release tag. The layout is recognised by a committed
  `studwork.json` marker (`{"layout": "single-game"}`): `tools/_common.sh` exports
  `STUDWORK_LAYOUT`, and `tools/lune/Roots.luau` adds `Roots.LAYOUT`, `Roots.single`,
  `Roots.layoutOf`, `Roots.parentsFor`, `Roots.rootName` (`gameDirs` / `findGame` return the root
  game `"."`, with an optional layout argument).
- `tools/new-project <path> [--name] [--modules] [--url] [--tag] [--no-install] [--author-name]
  [--author-email]`: creates a complete single-game repo (git init, the `studwork/` submodule at a
  tag, the game scaffolded at the root with `$path`s into `studwork/`, `docs/design.md`, wrappers,
  hook, `.gitignore`, `.env.example`, `README.md`, `CLAUDE.md` for game agents,
  `FRAMEWORK_REQUESTS.md`, `tools/install`, and the first commit through the real pre-commit hook).
- `templates/single-game/`: the skeleton `tools/new-project` copies.
- In a single-game project every tool works with no game name: `tools/dev`, `lint` (the project's
  own Luau: every top-level folder and Luau file except `studwork/`, `.git/`, `.cache/`), `typecheck`, `test`, `build`
  (`build/<deploy.json name>.rbxl`), `publish --test|--live [--dry-run]` (stamps the root
  `deploy.json`; no `GAMES.md`; the clean-tree gate covers the whole project + `studwork/`),
  `framework-status`, `doctor`, `make-module <Name>`, `make-screen <Name>`, `sync-projects`, `net`.
  `tools/new-game` refuses with a pointer to `tools/new-project`.
- Guardrails (`packages`) in a single-game project: the `studwork/` pin (initialised, exactly at a
  release tag, no local changes), a `studwork` pointer staged with any other file is refused (except
  in the project's first commit), and a `game/*` branch must not move it; planted cases in
  `guardrails --self-test`.
- `tools/test-single-game [--keep]`: an end-to-end test of the mode against a local fixture remote
  (a tagged snapshot of the working tree); `tools/test` (no arguments) runs it after
  `tools/test-games-repo`, so CI does too.
- Specs: `Roots.spec.luau` (layout detection, the root game), `NewProject.spec.luau` (arguments,
  skeleton, template checks), `DeployStamp.spec.luau` (`tools/lune/DeployStamp.luau`: stamping
  without `GAMES.md`), `GuardrailsSingle.spec.luau`, and a `SyncProjects.spec.luau` case for root
  projects.

### Fixed

- `SyncProjects.relative(".", path)` no longer prefixes `../` for a project at the root.

## [1.4.1] - 2026-11-11

Public release preparation. No module API change; `framework = "^1.3.0"` ranges still match.

### Added

- `LICENSE` (MIT).
- `README.md`, `CONTRIBUTING.md`, `SECURITY.md` and `CODE_OF_CONDUCT.md` (Contributor Covenant 2.1).
- GitHub Actions CI (lint, type check, tests, multi-server simulation, builds) and issue / pull
  request templates.
- A root `wally.toml` package manifest (`randyjcrowley/studwork`) for publishing later. It is not
  published yet; install from the repository.
- A documentation index, `docs/README.md`.

### Fixed

- The games-repo pre-commit hook template no longer trips the framework pin check when run by
  git: git hands hooks a relative `GIT_INDEX_FILE`, which broke the check's git calls inside the
  submodule. Covered by `tools/test-games-repo`.

### Changed

- Internal build history (build reports, prompts) removed from the repository; docs rewritten for
  outside readers.
- Example game and fixture names made generic (`example-collector`, `example-courier`, ...).
- The development dependency manifest (`deps/wally.toml`) is renamed `randyjcrowley/studwork-deps`.

## [1.4.0] - 2026-11-11

StudWork from a separate games repo. The framework is its own repository; games live in a
**games repo** that has it as the `roblox-core/` git submodule, pinned at a release tag
([docs/framework/games-repo.md](docs/framework/games-repo.md)). Tooling only: the module API is
unchanged.

### Added

- **Games-repo mode for every tool.** Tools take the project root from `STUDWORK_PROJECT_ROOT`
  (default: the framework repo itself) and the framework root from their own location
  (`tools/_common.sh`, `tools/lune/Roots.luau`). Works for `lint`, `typecheck`, `test`, `build`,
  `new-game`, `make-module`, `make-screen`, `make-migration`, `publish`, `dev`, `net`,
  `sync-projects`, `doctor`, `core-status` and `install` (toolchain and packages always come from the
  framework's pins; games never duplicate a version pin).
- `templates/games-repo/`: a games-repo skeleton (tool wrappers, pre-commit hook, `.gitignore`,
  `.env.example`, `GAMES.md`, `FRAMEWORK_REQUESTS.md`).
- **Framework pin guardrail** (games repo): lint fails when `roblox-core/` is not initialised, is not
  checked out exactly at a release tag, or has local changes. `tools/doctor` shows the pin.
- `tools/publish` stamps the exact framework in `deploy.json` (`coreSha`, `coreTag`).
- `tools/build [game|--all]`: Rojo build of every game to `build/`.
- `tools/test-games-repo`: builds a throwaway games repo with a snapshot of the framework as its
  submodule and runs the tools end to end, including planted failures. `tools/test` runs it after
  the specs.
- `tools/new-game --into <folder>` and `tools/typecheck --all`.
- `tools/sync-projects` generates an example module into any project that maps it.
- Generator templates are plain files (`templates/module/`, `templates/migration/`,
  `templates/screen/`).
- Example games in the repo: `examples/sandbox` (every kit) and the override cases
  `examples/overrides/ov-a` … `ov-f`, each with its own spec.

### Fixed

- `tools/doctor` crashed on a plain file inside a kit folder.
- The `packages` guardrail no longer treats the framework repo's own `templates/` as game work.

## [1.3.1] - 2026-11-11

"Nothing is special", for real: kits no longer get any help from the framework that a third-party
module couldn't get (R19); paid currencies are enforced at boot (R20); `saveNow` keeps the framework
section current (R22). The public module API (`defineModule`, `ctx`, `StudWork.use`, actions,
`StudWork.test`) only gained things; the breaking changes below are kit internals and wire names.

### Breaking

- **Kit network events moved out of the framework.** The kit request events left
  `framework.blink`. Each kit module has its own `net.blink` backing module actions with the same
  names, wire types and rate limits (Plot `display`/`clearDisplay`, Upgrades `upgrade`, Rebirth
  `rebirth`, Rarity `roll`, Inventory `gift`, Mail `claimMail`). Clients call
  `StudWork.use(<Ref>).actions.<name>(...)`; tests call `h:action(p, <Ref>, "<name>", ...)`.
- **Boot fails if a paid currency has no registered spender** (module-api.md §19.10).
- **Economy owns only its own paid currencies**: `primaryCurrency` plus the new optional
  `config.Economy.currencies`. A paid currency that isn't Economy's primary must be listed there (or
  owned by another module).
- **One folder per kit module** (`packages/kits/<kit>/<Module>/`: `module.luau`, `server/`,
  optional `client/`, `shared/`, `net.blink`). A definition is `ReplicatedStorage.Modules.<Name>.module`,
  a server part `ServerScriptService.Modules.<Name>`; `ReplicatedStorage.Kits` /
  `ServerScriptService.Kits` are gone. `tools/sync-projects` writes the project entries.
- Rarity tiers moved to `ReplicatedStorage.Modules.Rarity.shared.Tiers`.
- The kit loader fallbacks are removed; module-api.md §19.9 is the only part lookup.
- Kit-named client actions, `StudWork.Client.onMailbox` (now `StudWork.use(Mail).onMailbox`) and
  the kit HUD slices moved from the framework client to the kits' client parts. The default HUD
  widgets `"Economy.currency"` and `"Social.mailbox"` keep their ids, slots and order.
- The `Feedback` wire field `Rarity` is now `Tier` (framework wire only).
- `Types.ModuleName` is `string`; the old facade type's kit namespaces are removed.

### Added

- module-api.md §19.9 (live part lookups) and §19.10 (paid-currency spender rule).
- Client parts for Plot, Upgrades, Rebirth, Rarity, Inventory, Mail and Economy.
- `tools/sync-projects [--check]` (lint fails on drift) and one shared module discovery for the
  testkit, the simulation, sync-projects and the guardrails.
- `tools/make-module --net`: a module `net.blink` with the per-module conventions.
- The `special` guardrail now also checks framework code: it may not name a kit module or a kit's
  network event, with no allow-list.
- `tools/doctor` / `tools/core-status` check the per-module kit layout.

### Fixed

- `Store.saveNow` and `Data.saveAsync` bump the framework section version when a save replaces it,
  so views and replication are current right after a save (R22).
- The framework's `special` scan ignores `-- guard: allow special`.
- Net logs a module action that has no event in the module's `net.blink` (it was bound silently).
- Client actions declared in list form (`actions = { "roll" }`) are recognised by the tools.

## [1.3.0] - 2026-11-11

The StudWork framework restructure: a small foundation plus optional kit modules that use only the
public module API ([docs/framework/module-api.md](docs/framework/module-api.md)). This was the last
release allowed to break the API; since then it only grows.

### Breaking

- **`Core.*` is replaced by `StudWork.*`**, with no alias: `require(ReplicatedStorage.Framework)`,
  `StudWork.start(Config, ServerConfig)`, `StudWork.use`, `StudWork.defineModule`,
  `StudWork.Client`, `StudWork.test`. A game's own gameplay code is its own module.
  `GameConfig.modules` takes module refs; each module's config lives in `config.<Name>`;
  `compliance.paidCurrencies` is top level.
- **One save section per module.** v1.2 saves migrate automatically (proven by a full migration
  spec).
- **Kits:**
  - Collection: `incomePerSec` moved to `item.economy.incomePerSec`; `Items.register` /
    `Items.onRegistered` removed (items exist only through `GameConfig.items`, validated at boot;
    registering later errors, so no item can enter a paid table before its odds are disclosed);
    Robux copies are tagged `paid:<product>`; caller-chosen paid tags are refused.
  - Economy: spending a paid currency through `Economy.spend` errors (use
    `compliance.spendForRoll` / `compliance.spendPaid`); rebirth never wipes Robux-bought copies.
  - Plot reads `plot.keepDisplayedOnRebirth`; gifts are capped per recipient (100 undelivered) and
    return to the sender after 14 days.
  - Console commands are module-prefixed (`economy grant`, `rarity roll`, `shop receipt`, ...).
- **Theme:** one merged theme; tokens `panel`/`secondary` → `surface`/`accentAlt`,
  `metrics.outline` → `metrics.strokeThickness`, `metrics.minTouch` → `metrics.minTouchTarget`.
- **Compliance:** a paid roll needs the source's odds to have been sent to that player's client, at
  any luck (purchases without them are retried, `odds_not_disclosed`).
- The v1.2 compatibility layer (`packages/core`, `packages/kits/compat`) is deleted.

### Added

- The module API: `defineModule`, `ctx` services, save sections with migrations, atomic
  transactions across modules (`ctx.tx`, `depsTx`), module actions, a framework shared store.
- `StudWork.test`: the public test harness (real kit modules, purchases with re-delivery, a shared
  memory store with failure injection, a multi-server simulation on real ProfileStore session locks).
- `ctx.compliance.spendPaid(tx, currency, amount, reason)` for spending a paid currency on a
  non-random good; any later roll in that transaction counts as paid.
- Guardrails `special` (nothing is special) and `theme` (no colour or asset literals in UI code).
- The five override levels, each covered by a spec; `tools/doctor` / `tools/core-status` check the
  layout; `tools/bench` variants with the real kits.

### Changed

- Tick cost under budget again: commits share unchanged subtrees and replication reuses unchanged
  frozen data (0.60 ms per tick at 50 players × 100 items).
- The UI kit fits text for any theme font.

### Fixed

- Guardrails scan every synced file and normalise text evasions.
- Committed save sections are frozen: a kept section reference can't change committed data.
- Forged paid tags are stripped.
- Unknown theme keys warn at boot; a gap in migration numbers is a boot error naming the missing number.

## [1.2.0] - 2026-11-10

Finishing the platform: mailbox, luck with disclosed odds, multi-server tests, publishing.
Additive, with one behaviour change.

### Changed

- A Mail handler returning `false` no longer counts as a failure: the message waits in the player's
  mailbox until claimed.

### Added

- Mail mailbox (`Mail.pending`, `Mail.claim`, cap, tuning) and outbox (save before send, resend
  with the same key); `Inventory.sendGift`. A property test (40 seeds × 300 steps) shows gifted
  items are never duplicated or lost.
- Per-player luck with luck-aware disclosed odds (`Rarity.setLuck`, `Rarity.getLuck`,
  `luckDisclosed` tables). A paid roll with luck other than 1 errors unless the table discloses luck
  and the client received odds at that luck. Monte Carlo checks at several luck levels.
- A multi-server simulation on Lune (real data layer and ProfileStore session locks on a mock
  DataStore, virtual clock) and `tools/test-sim`; `docs/manual-qa.md`.
- `tools/publish` with gates (tests before live, clean tree, placeholder ids, secret-safe API key,
  dry run, stamping), the pre-commit hook via `tools/install`, `tools/dev`, `tools/doctor`,
  `tools/new-game --modules`.
- Guardrails (`modules`, `packages`, `numbers`, `remotes`) with `--self-test`, wired into `tools/lint`.
- `Net.handle` for game events through the framework's rate-limited Net.

### Fixed

- Legacy mail ids include a payload hash.
- In Studio, read APIs return frozen copies, so an in-place write errors instead of silently
  skipping replication.
- Purchases dropped when a player leaves are logged.
- Tables priced in a paid currency count as paid; luck set for all tables doesn't reach paid rolls on
  undisclosed tables; several guardrail evasions closed.

## [1.1.0] - 2026-11-10

Hardening: odds disclosure, replication cost, reliable mail, receipt-safe purchases.

### Breaking

- `GameConfig.modules` is required: a small foundation plus optional modules.
- Read-only, frozen facade; calling a server API before start errors.
- `Shop.onProduct` takes a data-only handler `(data, receipt, tx)`; decline with `tx.retryLater()`
  or by erroring.
- Mail handlers receive an `info` argument and may report failure.
- Rebirth keeps Robux-bought items by default.

### Added

- Full odds disclosure (items, mutations, pity) replicated to the client and shown in the odds UI;
  Monte Carlo spec (200k seeded rolls).
- `ServerConfig.admins` (`GameConfig.admins` is deprecated but still honoured).
- Mail idempotency keys, retries with backoff and dead letters.
- `deploy.json` framework version stamps and `tools/core-status`.

### Changed

- Replication copies only changed sections: 12.9 ms → 0.64 ms per tick at 50 players × 100 items.

### Fixed

- Purchases: the grant and the receipt record are one non-yielding commit; `PurchaseGranted` only
  after the save is confirmed (property test: never a double grant, never a record without its grant).
- A failed migration kicks with a friendly message and never saves defaults over a profile.
- Plot ownership checked before any slot lookup; bounded store wait; Net queues requests before start.
- Rolls priced in a paid currency are tagged `paidcur:<table>` (same trade and policy rules, wiped by
  rebirth).
- A failed PolicyService lookup keeps retrying instead of staying unknown.
- A start that throws part-way marks the framework unusable with the boot error.
- Mail ignores deliveries for players who already left.

## [1.0.0] - 2026-11-10

First release: the foundation services and kits.

### Added

- Data on ProfileStore (sessions, versioned migrations, sanitising, `saveAsync`), Economy, Upgrades,
  Rebirth, Offline earnings, Items, Rarity (luck, pity, mutations, exact odds), Inventory, Policy
  (fail-closed PolicyService lookups), Plot, Shop (idempotent receipts, save before grant), Streak,
  Friends (co-play), Events, Analytics.
- `Policy.isKnown(player)` and paid currencies: rolls priced in a currency sold for Robux are paid
  random items.
- Server console for Studio and admins.
- Client: replication of the local player's state, feedback (pops, sounds, reduced motion), input
  abstraction, a React UI kit and HUD.

### Fixed

- `Data.saveAsync` kept working after one failed save.
- Players restricted by PolicyService get a fixed non-random fallback for paid random products
  instead of an unprocessed purchase loop.
- Leaving or shutting down no longer kicks with "opened in another server".

[Unreleased]: https://github.com/RandyjCrowley/studwork/compare/v1.9.0...HEAD
[1.9.0]: https://github.com/RandyjCrowley/studwork/compare/v1.8.0...v1.9.0
[1.8.0]: https://github.com/RandyjCrowley/studwork/compare/v1.7.1...v1.8.0
[1.7.1]: https://github.com/RandyjCrowley/studwork/compare/v1.7.0...v1.7.1
[1.7.0]: https://github.com/RandyjCrowley/studwork/compare/v1.6.2...v1.7.0
[1.6.2]: https://github.com/RandyjCrowley/studwork/compare/v1.6.1...v1.6.2
[1.6.1]: https://github.com/RandyjCrowley/studwork/compare/v1.6.0...v1.6.1
[1.6.0]: https://github.com/RandyjCrowley/studwork/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/RandyjCrowley/studwork/compare/v1.4.1...v1.5.0
[1.4.1]: https://github.com/RandyjCrowley/studwork/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/RandyjCrowley/studwork/compare/v1.3.1...v1.4.0
[1.3.1]: https://github.com/RandyjCrowley/studwork/compare/v1.3.0...v1.3.1
[1.3.0]: https://github.com/RandyjCrowley/studwork/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/RandyjCrowley/studwork/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/RandyjCrowley/studwork/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/RandyjCrowley/studwork/releases/tag/v1.0.0
