# sandbox (example game)

Minimal playable reference game that exercises every kit module: touch the glowing block -> get an item -> it goes on your plot -> it earns per second -> upgrade -> rebirth -> leave and come back to an offline payout.

- Rojo: `rojo serve examples/sandbox/default.project.json` (port 34872)
- Config: `src/shared/Config` (shared, replicated). Server-only settings (admins) live in
  `src/server/ServerConfig.luau`, passed as `StudWork.start(Config, ServerConfig)`. Game code: `modules/sandbox`
  (the game's own module). Boot test: `src/server/Boot.spec.luau`.
- Foundation-only check: `rojo serve examples/sandbox/foundation-only.project.json` (port 34873)
  boots StudWork with `modules = {}` (src in `foundation-only/`) and prints `[foundation-only] boot ok`
  plus the "Rebirth is not enabled in GameConfig.modules" error. Offline smoke test:
  `foundation-only/shared/Config.spec.luau`. `tools/typecheck` covers `src/`, `modules/` and `foundation-only/`.
- v1.7.0 demos (all in `modules/sandbox/server/Demo*.luau`; each does nothing when its module is left out of `GameConfig.modules`; Studio console commands are prefixed `sandbox`):
  - Leaderboards: block touches feed the `dailyTouches` board (a daily `sum` board); the `coins` board (all-time) reads Economy by itself. `sandbox top [board]` prints the cached rows and your own rank. **In the HUD** the "Leaderboards" button (top right, under Rebirth; flag `leaderboardButton`) opens the Leaderboards screen on `dailyTouches`, with a tab for `coins` and your own row highlighted.
  - Badges: `firstCollect` is awarded on the first item added (its `id = 0` is a placeholder: recorded and logged, never sent; `streakThree` fires from Streak). `sandbox badge [key] [userId]` awards one. In Studio the player sees a toast marked "(Studio preview, not sent)" and the client `Awarded` event fires, once per badge per session (`studioFeedback`, badges.md); Roblox is never called. Put a real badge id in `Balance.luau` to send it (live shows the plain toast).
  - Notifications opt-in: **demo values in `Balance.luau`**: `optIn = { minSessionSeconds = 30, minSessions = 0 }` (defaults: 180 and 1, so a first-session player is never asked). The 30 s loop requests the prompt once the session is 30 s old (never on join); `sandbox optin` asks now if allowed and says why not otherwise.
  - Notifications: `sandbox egg [seconds]` schedules an `eggReady` notification for you and offers the opt-in prompt; a 30 s loop also offers it. The template's `messageId` is a placeholder, so nothing is sent; the secret `OpenCloudNotifications` and its allow-list are in `src/server/ServerConfig.luau`.
  - TextFilter: `sandbox petname <name>` stores a public pet name and prints what other players would see (or the refusal reason); `sandbox petname-clear` releases it.
  - Environments, flags and strings (framework features): `src/shared/Config/Environments.luau` (generated from `deploy.json`), a hidden flag in `ServerConfig.luau` (the `flags` console command lists them), and `strings` that reword `ui.close` and add `game.welcome`, `game.leaderboards` and `game.debug`.
  - **Flags gate visible HUD elements** (`src/shared/HudRules.luau`, `src/client/Main.client.luau`): `leaderboardButton` (default on) shows the Leaderboards button: `flags set leaderboardButton false` in the Studio console hides it live, `flags set leaderboardButton clear` brings it back, no restart. `debugPanel` (testOnly: on in Studio and test, never in live) shows a "debug: studio" label under the buttons. `newShop` gates nothing visible.
  - **Localization**: `src/shared/Localization/game.csv` is mapped as `LocalizationService` (`tools/sync-projects` wrote the mapping in `default.project.json` and `foundation-only.project.json`; Rojo builds a `LocalizationTable` named `game`). It has English and `es` rows for `game.leaderboards` ("Clasificaciones") and `game.welcome`; the English defaults live in `GameConfig.strings`. With the player's locale set to `es` the HUD button reads "Clasificaciones" (not yet checked in Studio).
- `templates/new-game` supplies the matching baseline scaffold; presentation controls below are sandbox-only examples.

## Presentation controls

The top-right **Actions** button opens a scrolling modal instead of an always-visible tall
button column. All existing upgrade/chest/egg/rebirth, Leaderboards, codes, settings, report
and staff routes remain inside it. Modal menus hold HUD toasts, including while their content
scrolls. The HUD toast override is bottom-centre, 300 design pixels wide, two visible and five
pending; `src/client/PresentationDemo.configure` supplies the Roblox datatype props before boot.

Four labelled proximity prompts stand beside spawn:
- **Hold server toasts** starts eight server feedback messages, one per second. A real replicated
  Sandbox slice opens the registered `PresentationDemo` modal before the stream. Leave it open,
  then close it to release the queue. **Open a second modal** demonstrates independent hold tokens;
  closing only the second does not release the first. Repeat the prompt to replace the demo.
- **Probe console authority** calls public `ctx.framework.isAdmin` with the triggering Player and
  reports allowed/no_permission through feedback. `sandbox adminprobe <userId>` performs the same
  real-Player check; it neither grants currency nor registers an authorizer. The engine console
  itself has a trusted nil caller, so invoking that console is not proof of a nonadmin denial.
- **Start timed run**, then **Finish timed run** submits a server-measured centisecond duration
  to the ascending `fastestRun` board. Open it from Actions → Modal hold / run board → Centisecond
  run board, or choose its tab in Leaderboards. Prompt handlers validate server-side proximity;
  clients supply neither the duration nor a target user id. The board opts into earliest ties:
  equal values use the recorded server achievement timestamp, then numeric user id when the
  timestamps match. Centisecond **values** do not imply centisecond achievement timestamps.
  `Leaderboards/client/EarliestIntegration.spec.luau` exercises real submissions through the
  server cache, replication, actual client State readers and centisecond plan for all-time,
  daily and weekly boards, including reverse-user-id ties, cached late joins/rejoins and pinned self.

The starting Pebble uses an asymmetric arrow model. Each plot's amber first slot has
`DisplayYaw=180`; other slots use the zero-degree default, so subsequent arrow copies make the
orientation difference visible. Label defaults remain enabled (Plot supports disabling them or
partial size/distance overrides).

For a server-driven hold without walking: `sandbox toastdemo <userId>` starts the same sequence
through an admin-only public command. No client grants, new remotes or real service calls are
added by these controls.

### Nonadmin authority demonstration

`src/shared/Config/Balance.luau` explicitly overrides the kit's Studio owner fallback with
`Admin = { studioRole = "helper" }`. With no entry in `ServerConfig.Admin.users`, a Studio
player is therefore staff but **not** a root console administrator. Use **Probe console authority**
to see `Console authority: no_permission` from the real Player check. The installed Admin kit's
cached `framework.console` permission controls public `ctx.framework.isAdmin` and the existing
Player console dispatcher; the sandbox registers no second authorizer. Helper/moderator and
unresolved live role facts deny even when a legacy admin allow-list would allow them.

For allowed evidence, explicitly map the test user's numeric id to `"owner"` or `"admin"` in
server-only `ServerConfig.Admin.users`; that mapping overrides the Studio fallback. Remove the
entry afterward to return to the helper demonstration. Do not use a trusted nil-caller engine
console result as Player-dispatch evidence. No permission is granted to all helpers just to
make this demo pass. Live servers do not use `studioRole`; an unlisted live player remains nonstaff.

`src/shared/AuthorityIntegration.spec.luau` boots the real sandbox modules (world-only Plot is
covered by the boot sim), installed Admin consumer, public isAdmin probe and non-nil userdata
Player dispatcher: owner/admin allow; helper/moderator/nonstaff/unresolved deny. A harness-only
additional role explicitly grants `framework.console` and runs read-only probe/list/dump commands
without changing currency; that permission is broad console authority, not a read-only sandbox.
The production proximity callback is also exercised with scripted engine prompt/character inputs
and native vectors, checking real framework denial/allow feedback and rejecting a distant Player.
These offline checks are not Studio rendering, native Device Emulator or live-service evidence.
