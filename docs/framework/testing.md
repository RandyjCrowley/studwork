# Testing a game

Specs run in Lune, without Studio and without Roblox: `tools/test [paths]` runs every `*.spec.luau`
under `src/` and `modules/` (a single-game project) or the game folder (games repo), with
`describe`, `it` and `expect` as globals. `StudWork.test` boots the **real** framework and the **real**
kit modules against in-memory stand-ins for the engine, so a spec drives your module the way a
player would. Nothing here calls Roblox services or Open Cloud.

The scaffold already has the shape: `src/server/GameModule.spec.luau` (the game module against the
kits), `src/server/Boot.spec.luau` (the whole game in the multi-server sim) and
`src/shared/Config.spec.luau`. Copy `GameModule.spec.luau` for your own gameplay specs.

## A spec for the game's own module

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StudWork = require(ReplicatedStorage:WaitForChild("Framework"))
local Config = require(ReplicatedStorage:WaitForChild("Game"):WaitForChild("Config"))
local GameModule = require(ReplicatedStorage:WaitForChild("GameModule"):WaitForChild("module"))
local ServerConfig = require(script.Parent.ServerConfig)

local function boot(extra)
	local modules = table.clone(Config.modules)
	table.insert(modules, GameModule) -- the framework adds the game's module at boot; a spec lists it
	local options = {
		gameId = Config.gameId, modules = modules, config = Config.config,
		items = Config.items, itemRenames = Config.itemRenames, products = Config.products, events = Config.events,
		serverConfig = ServerConfig, isStudio = true,
	}
	-- the rest of GameConfig the kits read (a kit's `flag` needs the game's `flags`): the scaffold's spec
	-- does this, so a flag you declare in Config works in specs; `boot({ flags = ... })` overrides it
	for _, key in { "theme", "analytics", "storeBudgets", "flags", "flagOverride", "environments", "strings", "localization" } do
		if Config[key] ~= nil then options[key] = Config[key] end
	end
	for key, value in extra or {} do options[key] = value end
	return StudWork.test.harness(options)
end

it("scores a point", function()
	local h = boot()
	local p = h:addPlayer({ userId = 1 })
	-- a console command, typed with the module's lower-case name; the reply is the handler's return
	expect(h:console("mygame", "points")).toBe("points=1")
	expect(h:saved(p)).never.toBeNil()
end)
```

How the pieces are found:

- **Kit modules** run for real. A module's server part is looked up the way a live game does
  (`ServerScriptService.Modules.<Name>` from `default.project.json`), so the kits **and your game
  module** need no `servers` table. `servers = { Name = part }` injects a part instead (a test
  double, a stub, or a part you built by hand); it wins over the lookup.
- **`Plot` and anything else that builds instances** needs a world Lune doesn't have: leave it out of
  a spec's module list (the scaffold's spec does) and let `Boot.spec` boot it in the sim.
- **A kit in the game module's `optional`** (the scaffold puts Leaderboards, Badges, Notifications
  and TextFilter there) runs in the spec whenever `GameConfig.modules` lists it, and
  `ctx.deps[Kit]` works; it errors only for a kit the game doesn't list. `dependsOn` vs `optional`:
  [getting-started.md](getting-started.md#1-generate-the-game).
- `StudWork.test.boot(opts)` is `harness` that returns `(h?, err?)` instead of raising: for a spec
  that expects a boot error (a bad config must fail closed).

### Harness options

`modules` (required) and the `GameConfig` fields: `gameId`, `config` (`config.<Module>` tables),
`items`, `itemRenames` (v1.9.0), `products`, `events`, `theme`, `compliance`, `analytics`, `flags`, `flagOverride`,
`environments`, `strings`, `localization`, `storeBudgets`; plus `serverConfig` (the second argument
of `StudWork.start`: admins, hidden flags, `openCloud.secrets`) and these test-only options:

| Option | What |
|---|---|
| `servers = { Name = part }` | inject a module's server part (wins over the project lookup) |
| `services = { Name = fake }` | `ctx.services.get("Name")` fakes: `StudWork.test.fakes.badgeService()`, `textService()`, `userService()`, `configService()`, `translator()`, `experienceNotificationService()` (module-api §23.6, §23.10). What each kit needs: **Badges** `BadgeService = badgeService()`; **Leaderboards** `UserService = userService()` (names in `top`); **TextFilter** `TextService = textService()`; **Notifications** no service but `openCloud`, `secrets = { OpenCloudNotifications = true }` and the allow-list in `serverConfig` ([notifications.md](kits/notifications.md#tests-mocked-nothing-calls-roblox)); **Moderation kit** `Players`, `GroupService`, `TextChatService` from the kit's own `packages/kits/moderation/tests/Fakes.luau` (`Fakes.players()`, which also fakes `BanAsync`, `UnbanAsync` and `GetBanHistoryAsync`; `Fakes.groupService()`, `Fakes.textChatService()`; `Fakes.giveGui(player)` for the panel's `PlayerGui`), plus `TextService = textService()` when TextFilter is listed (`GroupService` and `TextChatService` are allowed names from v1.8.0, module-api §24.1); **Codes** (v1.8.0) `ConfigService = configService()` when it reads live definitions through `ctx.configValues.snapshot()` (module-api §24.2; `set(key, value)` and `publish()` stage an update, `failNext(n)` makes the next calls raise); **Carry and Movement** no service: install a fake `World` with `Carry.useWorld` / `Movement.useWorld` ([carry.md](kits/carry.md#quickstart-getting-a-carriable-into-your-game)). The scaffold's `GameModule.spec.luau` adds the first three for the kits the game lists |
| `openCloud = StudWork.test.fakes.openCloud()` | the `ctx.openCloud` transport; its `requests` list records every call |
| `secrets = { [name] = true }` | secrets-store names that "exist" |
| `env = "studio" \| "test" \| "live"`, `placeId`, `universeId`, `isStudio` | the environment the server believes it is in |
| `flags`, `flagOverride` | GameConfig flags (above) and the live override. A testOnly feature: the kit's `flag` key for a kit, `StudWork.flags.isOn` for your own code ([environments.md](kits/environments.md#flags)); a spec picks the environment with `env = "test"` or `"live"` |
| `locale`, `translator` | the players' locale and translator fake |
| `census = { servers, players, peakPlayers? }` | a fixed census reading |
| `instancePlayers = false` | `h:addPlayer` returns plain table players. The default is a userdata proxy: `type(p)` is `"userdata"`, `typeof(p)` is `"Instance"`, `p:IsA("Player")` is true, like a live `Player`, so a check written `type(p) == "table"` fails in a spec instead of refusing every real player in Studio. `StudWork.test.player(userId, name?, true)` makes one by hand |
| `startTime` | the fake clock's start (default `1_700_000_000`) |
| `store = StudWork.test.memoryStore()` | share one save store between harnesses (several servers); `store.failNext(n)` makes the next n loads/saves raise |
| `legacy = StudWork.test.legacyStore(seed)` | an adopted game's old stores, read-only |
| `policy`, `owned` | `PolicyService` answers per user id; gamepass ownership per user id |

### Harness methods

| Call | What |
|---|---|
| `h:addPlayer({ userId, name?, data?, sync? })` | a mock player joins: seeded save (`data`), data loads, state is sent; returns the player (`p.loaded`, `p.UserId`, `p.Name`, `p.kicked`) |
| `h:removePlayer(p)` | leaves (saves and releases) |
| `h:rejoin(p, { secondsAway })` | save, leave, advance the clock, load again (migrations, offline payouts) |
| `h:tick(seconds)` | advance the clock and run every timer and the shared ticker, one second at a time |
| `h.clock` | the fake clock (seconds); add to it to jump time without ticking |
| `h:use(Ref)` | a module's frozen public API (what `StudWork.use` returns) |
| `h:action(p, Ref, "name", ...)` | **the client calling a module's action** (below) -> `(ok, result \| reason)` |
| `h:console(...)` | one trusted server console line, e.g. `h:console("economy", "grant", "100", "Coins", "1")` -> the reply text |
| `h:consoleAs(player, line)` | v1.9.0: active player caller through the real policy -> `(ok, result)`; see the Admin recipe below |
| `h:sent(Module?, Event?)` | what the server sent to clients through a module's own Blink events (below) |
| `h:fire(p, "StateInit")`, `h:state(p)` | a framework Blink client event; the replicated state that player was last sent |
| `h:purchase(p, "Product", { retries?, redeliver?, price?, purchaseId? })`, `h:receipt({...})` | a developer-product purchase through `ProcessReceipt` |
| `h:saved(p)` | the stored save (sectioned) |
| `h:orderedStore(Module, name)`, `h:sortedMap(Module, name)` | the in-memory store behind a module's ordered store or sorted map |
| `h:warnings()`, `h.logs` | `warn` lines / every `{ level, msg }` the framework logged |
| `h.fake` | recorded engine traffic: `fake.analytics`, `fake.serverEvents`, `fake.kicks`, `fake.synced` |
| `h:shutdown()` | server shutdown (saves everyone) |

`h.players` maps user id to the mock player.

### The client's side: actions and what the server sends

There is no Blink wire under Lune. Instead:

- **The client asks the server** (a module's `actions`, module-api §9): `h:action(p, Ref, "name",
  ...)`. It takes the same path as a wire call (left player, not loaded, rate limit, `pcall`) and
  returns `(ok, result)`. Example: the Notifications opt-in answer is
  `h:action(p, Notifications, "optInShown", requestId, true)`.
- **The server asks the client** (`ctx.net.fire(player, part.net.PromptOptIn, ...)`): a module with a
  `net.blink` gets a fake `part.net` with one recording event per event in that file, so calls such
  as `Notifications.suggestOptIn(p, "key")` return `true` here. Read what was sent with
  `h:sent("Notifications")`, `h:sent("Notifications", "PromptOptIn")` -> `{ { event = "Notifications.PromptOptIn", player = p, args = { requestId } } }`.
  A part you inject yourself in `servers` keeps its own `net`.

### The fake world

Game code often reads engine services at the top of a file or in `start`. In a spec:

- `game:GetService("Workspace")` / `workspace`: an **empty** world. `FindFirstChild*` return `nil`,
  `GetChildren`/`GetDescendants` return `{}`; any other member errors. A module that hooks a part
  (`Workspace.World.Block.Touched`) should look it up with `FindFirstChild`, treat `nil` as "not
  built" (the scaffold logs one warning and goes on), and keep the hookup in its own function so a
  spec can call it with a fake part.
- `game:GetService("Players")`: `GetPlayers()` / `GetPlayerByUserId()` return the players the harness
  added (`h:addPlayer`); `PlayerAdded:Connect` accepts a function and never fires (use
  `ctx.lifecycle.onPlayerLoaded`).
- `game:GetService("HttpService")`: `GenerateGUID`, `JSONEncode`, `JSONDecode`; no requests.
- Any other service errors with "not available in Lune tests; inject it": get it through
  `ctx.services.get("Name")` and pass a fake in `services` (module-api §23.6).

### Console commands

A module registers `ctx.console.register("points", fn, help)`; the command is typed with the module's
**lower-case name** in front: module `MyGame` -> `mygame points`; module `Economy` ->
`economy grant`. In a spec: `h:console("mygame", "points")`; in Studio's command bar:
`game.ServerScriptService.Framework.StudWorkConsole:Invoke("mygame", "points")`. `Invoke("help")`
lists every command with its prefix. The handler is `fn(player, ...)`; name the first parameter
`_player` when you don't use it (selene's `unused_variable` ignores a leading underscore).
**`player` is nil** when the command runs from the Studio command bar or from `h:console`: neither
has a calling player. To act on a user, take the user id as an argument (by convention the last
one, as the kits do: `economy grant 100 Coins <userId>`) and look the player up:

```lua
ctx.console.register("points", function(_player: any, amount: string?, userId: string?): string
	local target = Players:GetPlayerByUserId(tonumber(userId) or 0)
	if target == nil then
		return "usage: mygame points <amount> <userId> (the player must be in this server)"
	end
	-- ... act on target
	return "ok"
end, "mygame points <amount> <userId>")
-- spec: h:console("mygame", "points", "5", tostring(p.UserId)); a number argument works too
```

Registering
in `init` is the rule; guard Studio-only commands with `if ctx.isStudio then` (a spec sets
`isStudio = true`).

## The kits' own specs

The kit pages (`docs/framework/kits/`) show a spec per module. Those specs live inside this
repository and use internal paths (`packages/framework/test/harness.luau`) that a game can't reach;
a game uses `StudWork.test.*` only: `harness`, `boot`, `memoryStore`, `legacyStore`, `player`,
`fakes.*` and `sim.*`.

One exception (v1.8.0): a kit's engine fakes that `StudWork.test.fakes` doesn't offer can be
required from the core's copy, for example the moderation kit's
`studwork/packages/kits/moderation/tests/Fakes.luau` (single-game project) or
`roblox-core/packages/kits/moderation/tests/Fakes.luau` (games repo). Require it as
`(require :: any)(...)`, because luau-lsp resolves string requires relative to the file. Those
files aren't public API, so pin to the release you build against.

## The multi-server sim

`StudWork.test.sim` runs the real ProfileStore on a mock DataStore with several servers, crashes,
latency and failure injection. `Boot.spec.luau` uses `F.bootGame("default.project.json")` to boot the
whole game in it. `F.bootGame(projectPath, opts)` passes `opts` to the sim server, so a game whose
config needs an engine fake passes it there:
`F.bootGame("default.project.json", { services = { GroupService = Fakes.groupService() } })`. A
game with `ServerConfig.Admin.groups` needs this: the sim has no `GroupService`, the lookup fails and
`bootWarnings` is not empty (module-api §24.5). See `packages/framework/test/sim/README.md` in the framework.

## Before you commit

```sh
tools/format      # stylua over your files (tools/lint fails when it would change anything)
tools/lint
tools/typecheck
tools/test
```

## Why generated specs are `--!nocheck`

Specs are loaded by the Lune testkit, not mapped into a game's Rojo sourcemap. Consequently
luau-lsp cannot resolve some legitimate `script.Parent` requires in those files and does not
know the injected describe/it/expect globals. The generator uses `--!nocheck` for the spec
only; this is not permission to remove strict checking from production code. A handwritten
strict spec can cast an unresolved require as `(require :: any)(...)` and supply test globals'
types. Either way `tools/test` still executes the spec and its assertions; nocheck is not a
skip. Always replace generated placeholder migration assertions with real old-save cases.

## Reproduce an old item-id save (v1.9.0)

Enable `Items,Inventory`. The spec below is self-contained: its minimal item fixture has no kit
namespaces and works unchanged alongside the default generated Config. It deliberately does
**not** pass `Config.items` into an Items+Inventory-only harness: the default catalog declares
`economy` and `companions` fields, which require Economy and Companions to be enabled too.
Do not bypass namespace validation. For the running game, keep the target `pebble` in Config.items
and add `itemRenames = { old_pebble = "pebble" }` at the top level of GameConfig.
Save the spec, run `tools/format` before `tools/lint` (also after copying/editing any later recipe),
then `tools/test src/server/ItemRenames.spec.luau` (games repo: prefix the game's folder).
The exact sectioned save envelope is below: framework schema 2, Inventory section version 1,
then `inventory.inventory[uid]`. This is an old **StudWork** save, not an arbitrary legacy store.
A rename is not a section-version bump. The seed represents already-owned copies; do not grant
new items with `paid:`/`paidcur:` tags (the grant API correctly refuses forged provenance).

<!-- recipe: item-renames -->
```lua
--!nocheck
-- src/server/ItemRenames.spec.luau (Items and Inventory enabled)
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Items = require(RS.Modules.Items.module)
local Inventory = require(RS.Modules.Inventory.module)

describe("old inventory save", function()
	it("renames ids without replacing copies or losing paid provenance", function()
		local h = StudWork.test.harness({
			modules = { Items, Inventory },
			items = { { id = "pebble", name = "Pebble", rarity = "Common" } },
			itemRenames = { old_pebble = "pebble" },
		})
		local copies = {}
		for i, source in { "earned", "paid:Pack", "paidcur:Box", "earned" } do
			local uid = "copy-" .. i
			copies[uid] = {
				uid = uid,
				itemId = if i == 4 then "retired_unknown" else "old_pebble",
				acquiredAt = 123 + i,
				mutation = "Gold",
				meta = { note = "kept" },
				source = source,
			}
		end
		local p = h:addPlayer({
			userId = 1,
			data = {
				_framework = { schemaVersion = 2, _owners = {} },
				_versions = { inventory = 1 },
				inventory = { inventory = copies },
			},
		})
		expect(p.loaded).toBe(true)
		local function check()
			for uid, old in copies do
				local wanted = table.clone(old)
				wanted.itemId = if old.itemId == "old_pebble" then "pebble" else old.itemId
				expect(h:use(Inventory).get(p, uid)).toEqual(wanted)
			end
			expect(h:use(Inventory).count(p)).toBe(4)
		end
		check()
		h:rejoin(p) -- save, release, reload: no duplicate copies or second rename
		expect(p.loaded).toBe(true)
		check()
		h:removePlayer(p) -- persist before inspecting the backing store
		local saved = h:saved(p)
		expect(saved._versions.inventory).toBe(1)
		for uid, old in copies do
			local wanted = table.clone(old)
			wanted.itemId = if old.itemId == "old_pebble" then "pebble" else old.itemId
			expect(saved.inventory.inventory[uid]).toEqual(wanted)
		end
	end)
end)
```

No remove/add cycle or paid grant is involved. The assertions compare the complete copy (uid,
acquisition time, mutation, metadata and paid source) before and after reload and persisted save;
an unmapped retired id remains present. When testing the game's catalog instead of the minimal
fixture, pass both `items = Config.items` and `itemRenames = Config.itemRenames`, and enable the
modules that declare that catalog's namespaces (Economy and Companions for the default catalog).
A Config field does not implicitly populate independently constructed harness options. The
scaffold's `boot` helper forwards these fields; copied older helpers must add them themselves.

## Test Admin-gated console calls (v1.9.0)

`h:consoleAs(player, line) -> (ok, result)` calls the real console dispatcher with an active
player from **that harness**. It rejects nil, user ids, lookalike tables, another harness's player
and removed players with `(false, "no_permission")`; it never promotes them to the trusted nil
caller. Default harness players are userdata Instances with `IsA("Player")`.
`h:console(...)` is unchanged: trusted server caller, nil handler player, string reply.
`ok` describes authorization/handler execution, not an application success value: a handler that
returns false produces `(true, false)`. An authorization denial produces `(false, "no_permission")`.

Enable Admin and save the following as `src/server/ConsoleRoles.spec.luau`. Run `tools/format`
before `tools/lint`, then `tools/test src/server/ConsoleRoles.spec.luau` (games repo: prefix the
game folder). Admin installs the authorizer; the probe only
registers commands, **never a second authorizer**. Explicit helper/moderator entries and a helper
Studio fallback make the denial meaningful even with `isStudio = true`. The final test uses an
injected offline GroupService failure to exercise unresolved live roles, with no real lookup.

<!-- recipe: console-roles -->
```lua
--!nocheck
-- src/server/ConsoleRoles.spec.luau (Admin enabled)
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Admin = require(RS.Modules.Admin.module)
local function boot(options)
	local Probe = StudWork.defineModule({ name = "Probe", version = "1.0.0", framework = "^1.3.0" })
	local opts = {
		modules = { Admin, Probe },
		isStudio = true,
		config = { Admin = { studioRole = "helper" } },
		serverConfig = {
			Admin = { users = { [1] = "owner", [2] = "admin", [3] = "helper", [4] = "moderator" } },
		},
		servers = {
			Probe = {
				init = function(ctx)
					ctx.console.register("inspect", function(player, word)
						return if player == nil
							then "trusted"
							else tostring(player.UserId) .. ":" .. tostring(word)
					end, nil, { adminOnly = true })
					ctx.console.register("fine", function()
						return false, "handler_denied"
					end)
				end,
			},
		},
	}
	for k, v in options or {} do
		opts[k] = v
	end
	return StudWork.test.harness(opts)
end

describe("public player console", function()
	it("uses installed Admin roles without a second authorizer; keeps trusted console unchanged", function()
		local h = boot()
		for id = 1, 5 do
			local p = h:addPlayer({ userId = id })
			expect(type(p)).toBe("userdata")
			expect(typeof(p)).toBe("Instance")
			expect(p:IsA("Player")).toBe(true)
			local ok, result = h:consoleAs(p, "probe inspect value")
			expect(ok).toBe(id <= 2)
			expect(result).toBe(if id <= 2 then tostring(id) .. ":value" else "no_permission")
		end
		expect(h:console("probe inspect")).toBe("trusted")
		local ok, result = h:consoleAs(h.players[1], "probe fine")
		expect(ok).toBe(true) -- execution pcall succeeded, but the handler returned false
		expect(result).toBe(false)
	end)
	it("never turns nil, user ids, forged, foreign or departed players into the trusted caller", function()
		local h = boot()
		local p = h:addPlayer({ userId = 1 })
		local other = boot():addPlayer({ userId = 1 })
		for _, value in { 1, { UserId = 1 }, other } do
			local ok, why = h:consoleAs(value, "probe inspect")
			expect(ok).toBe(false)
			expect(why).toBe("no_permission")
		end
		expect(h:consoleAs(nil, "probe inspect")).toBe(false)
		h:removePlayer(p)
		expect(h:consoleAs(p, "probe inspect")).toBe(false)
	end)
	it("fails closed for unresolved live group roles without a lookup during dispatch", function()
		local calls = 0
		local h = boot({
			isStudio = false,
			serverConfig = {
				Admin = { groups = { { groupId = 123, roles = { { minRank = 1, role = "admin" } } } } },
			},
			services = {
				GroupService = {
					GetRolesInGroupAsync = function()
						calls += 1
						error("offline group lookup failed")
					end,
				},
			},
		})
		local p = h:addPlayer({ userId = 8 })
		local before = calls
		expect(before > 0).toBe(true)
		local ok, why = h:consoleAs(p, "probe inspect")
		expect(ok).toBe(false)
		expect(why).toBe("no_permission")
		expect(calls).toBe(before)
	end)
end)
```

## Replicated leaderboard presentation in Lune (v1.9.0)

Enable `Leaderboards` (the default project already does). Save the complete spec below as
`src/server/LeaderboardReplication.spec.luau`, run `tools/format`, `tools/lint`, then
`tools/test src/server/LeaderboardReplication.spec.luau` (games repo: prefix the game folder).
It uses real server submissions, store cadence, refresh and `h:state(player)`; no seeded rows,
private framework data or guessed test loader is needed.

In specs, ordinary `require` resolves the project's Rojo-mapped ModuleScripts, just like the
other examples above. `require(RS.Modules.Leaderboards.client).api.read` is the pure reader table
exported as `StudWork.use(Leaderboards).read` after client start. It accepts the complete state
snapshot, not `extra` alone. `require(RS.UI.LeaderboardFormat)` loads only the pure UI formatter
(`value` and `plan`), **not** the React-dependent `require(RS.UI)` root. These mapped paths work
in core examples, games-repo and single-game layouts, without adding modules to the project.
`h:use(Leaderboards)` is the **server** API; do not ask it for client readers.

<!-- recipe: leaderboard-replication -->
```lua
--!nocheck
-- src/server/LeaderboardReplication.spec.luau (Leaderboards enabled)
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Leaderboards = require(RS.Modules.Leaderboards.module)
local read = require(RS.Modules.Leaderboards.client).api.read
local Format = require(RS.UI.LeaderboardFormat)

describe("server scores to client presentation", function()
	it("preserves earliest ties and formats replicated centiseconds", function()
		local h = StudWork.test.harness({
			modules = { Leaderboards },
			services = { UserService = StudWork.test.fakes.userService() },
			config = {
				Leaderboards = {
					writeSeconds = 1,
					refreshSeconds = 1,
					boards = {
						sprint = {
							period = "allTime",
							mode = "max",
							order = "asc",
							tieBreak = "earliest",
							topN = 2,
						},
					},
				},
			},
		})
		local first = h:addPlayer({ userId = 99, name = "Earlier" })
		local second = h:addPlayer({ userId = 1, name = "Later" })
		local api = h:use(Leaderboards)
		expect(api.submit(first, "sprint", 4523)).toBe(true)
		h:tick(2) -- distinct server seconds: not the userId fallback for simultaneous finishes
		expect(api.submit(second, "sprint", 4523)).toBe(true)
		h:tick(4) -- flush pending scores and refresh the real in-memory store provider
		expect(api.refresh("sprint")).toBe(true)
		h:tick(1) -- flush framework replication
		local raw = h:state(first)
		expect(raw.loaded).toBe(true)
		expect(read.ids(raw)).toEqual({ "sprint" })
		local rows = read.rows(raw, "sprint")
		expect(rows).toEqual(api.top("sprint").rows)
		expect(#rows).toBe(2)
		expect(rows[1].userId).toBe(99)
		expect(rows[2].userId).toBe(1)
		expect(rows[1].value).toBe(4523)
		expect(rows[2].value).toBe(4523)
		expect(read.entry(raw, "sprint").updatedAt).toBe(api.top("sprint").updatedAt)
		local mine = read.mine(raw, "sprint")
		expect(mine).toEqual({ value = 4523, rank = 1 })
		local before = table.clone(rows)
		local plan = Format.plan({
			rows = rows,
			format = "centiseconds",
			selfUserId = first.UserId,
			selfValue = mine.value,
			selfRank = mine.rank,
		})
		expect(Format.value(rows[1].value, "centiseconds")).toBe("0:45.23")
		expect(plan.rows[1].userId).toBe(99)
		expect(plan.rows[2].userId).toBe(1)
		expect(plan.rows[1].rank).toBe(1)
		expect(plan.rows[2].rank).toBe(2)
		expect(plan.rows[1].value).toBe("0:45.23")
		expect(plan.rows[2].value).toBe("0:45.23")
		expect(plan.rows[1].isSelf).toBe(true)
		expect(plan.pinned).toBe(nil)
		expect(read.rows(raw, "sprint")).toEqual(before)
	end)
end)
```

The UI plan proves text values, rank order and self-row selection without mutating replicated
rows. It does not mount React or prove rendered pixels, layout, device input or live transport;
those require Studio/device QA. No Studio is needed for this pure presentation path.

## Engine values in Lune config

Use the same constructors as Studio in required Config modules: `UDim2.new`, `UDim2.fromScale`,
`UDim2.fromOffset`, `Vector2.new` and `UDim.new`. The spec loader and each simulated server project
Lune's real Roblox value constructors into required-module environments, so production `typeof`
validation also runs. `Stubs.UDim2` remains an explicit table stand-in for older pure-logic specs;
it is not accepted as a typed toast value. These are configuration/logic tests, not rendered
placement or input/inset verification; those still need Studio/device QA.
