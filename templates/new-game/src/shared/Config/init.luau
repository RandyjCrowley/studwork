--!strict
--[[
	The GameConfig (v1.3.0 shape, module-api.md §3, §11). The server and client scripts both
	pass it to StudWork.start. Template loop: touch the glowing block -> get an item -> it goes on
	your plot -> it earns.

	modules: kit module refs. The game's own module (modules/<gameId>: module.luau + server/) is
	added by the framework; the game never lists itself. A module's hard dependencies must stay
	listed (StudWork.start names the missing one). Calling a module that is not listed errors:
	"<Name> is not enabled in GameConfig.modules". `tools/new-game <name> --modules A,B` writes
	only the chosen modules' lines, config, items fields and game code; to drop a module later by
	hand, also remove it from modules/<gameId>/module.luau `dependsOn`, its section in
	Balance.luau and the game code that uses it.
	config: each module's config (config.<Name>, Balance.luau); compliance.paidCurrencies: the
	Robux-buyable currencies (framework, §14).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Modules = ReplicatedStorage:WaitForChild("Modules")

local Config = {
	gameId = "sandbox",
	modules = {
		require(Modules:WaitForChild("Items"):WaitForChild("module")), -- item definitions; needed by Inventory and Rarity
		require(Modules:WaitForChild("Rarity"):WaitForChild("module")), -- weighted rolls, luck, pity, mutations, odds (needs Items)
		require(Modules:WaitForChild("Inventory"):WaitForChild("module")), -- owned item copies, gifting, cap (needs Items)
		require(Modules:WaitForChild("Economy"):WaitForChild("module")), -- currencies, income ticks, multipliers
		require(Modules:WaitForChild("Upgrades"):WaitForChild("module")), -- level upgrades bought with currency (needs Economy)
		require(Modules:WaitForChild("Rebirth"):WaitForChild("module")), -- reset for a permanent multiplier (needs Economy)
		require(Modules:WaitForChild("Offline"):WaitForChild("module")), -- payout for time away (autoPay needs Economy)
		require(Modules:WaitForChild("Streak"):WaitForChild("module")), -- daily UTC streak with grace (rewards need Economy)
		require(Modules:WaitForChild("Leaderboards"):WaitForChild("module")), -- all-time and daily/weekly boards shared by every server
		require(Modules:WaitForChild("Badges"):WaitForChild("module")), -- badge awards with dedupe and retries (triggers use optional modules)
		require(Modules:WaitForChild("Notifications"):WaitForChild("module")), -- experience notifications: opt-in prompt, templates, scheduled sends
		require(Modules:WaitForChild("Friends"):WaitForChild("module")), -- co-play detection + optional income bonus
		require(Modules:WaitForChild("Mail"):WaitForChild("module")), -- cross-server / offline messages + mailbox (idempotent handlers)
		require(Modules:WaitForChild("TextFilter"):WaitForChild("module")), -- filter player-entered text by audience (public / friends / private)
		require(Modules:WaitForChild("Plot"):WaitForChild("module")), -- per-player plots with item display slots (needs Inventory)
		require(Modules:WaitForChild("Admin"):WaitForChild("module")), -- staff roles, permissions and the staff panel (ServerConfig.Admin)
		require(Modules:WaitForChild("Carry"):WaitForChild("module")), -- carry, hand off, throw, drop and deliver objects (none until the world has carriables)
		require(Modules:WaitForChild("Codes"):WaitForChild("module")), -- free promotion codes with durable global caps (none until you define one)
		require(Modules:WaitForChild("Companions"):WaitForChild("module")), -- equipped collectible companions that follow the player (needs Items, Inventory)
		require(Modules:WaitForChild("Goals"):WaitForChild("module")), -- first-session goal chain: HUD pill + one arrow to the next goal
		require(Modules:WaitForChild("Moderation"):WaitForChild("module")), -- bans, kicks, mutes, warnings, ladders, audit log
		require(Modules:WaitForChild("Movement"):WaitForChild("module")), -- server-side movement validator: speed, teleport, ground, wall (logs only by default)
		require(Modules:WaitForChild("Quests"):WaitForChild("module")), -- daily/weekly/story quests, exactly-once claims, board + tracker
		require(Modules:WaitForChild("Reports"):WaitForChild("module")), -- player reports and the staff queue
		require(Modules:WaitForChild("Settings"):WaitForChild("module")), -- validated player preferences (the Settings screen), saved per player
	} :: { any },
	config = require(script.Balance),
	-- @if Economy
	-- Coins are sold for Robux (CoinPack), so the Coin-priced Chest is a paid random item too.
	-- List every currency players can buy with Robux: rolls priced in one follow the paid
	-- random item rules (odds disclosure, PolicyService). compliance = {} if none is sold.
	compliance = { paidCurrencies = { "Coins" } },
	-- @end
	items = require(script.Items),
	products = require(script.Products),
	-- shop = { passPrefetchTimeout = 2 }, -- seconds a join waits for gamepass lookups (0-5)
	events = require(script.Events),
	-- Environments and flags (docs/framework/kits/environments.md). The test and live place ids
	-- come from deploy.json: `tools/sync-projects` writes Environments.luau. Flags switch behaviour
	-- per environment; a testOnly flag can never be on in live.
	environments = require(script.Environments),
	flags = {},
	-- flags = { newShop = { default = false, studio = true, test = true } },
	-- flagOverride = { enabled = true, keyPrefix = "flag_", refreshSeconds = 30 }, -- live override from Roblox configs
	-- Strings (docs/framework/kits/localization.md): reword any string key or add your own game.*
	-- keys. Translations come from src/shared/Localization/*.csv (mapped into LocalizationService).
	-- The example key below has a Spanish row in src/shared/Localization/game.csv; use it with
	-- StudWork.text("game.welcome", { name = "Sam" }) (client) or ctx.text.format (server).
	strings = {
		["game.welcome"] = "Welcome back, {name}!",
		["Moderation.ban.appeal"] = "Appeal on our group page.", -- @if Moderation
	},
	-- localization = { sourceLocale = "en", useTranslators = true },
	-- storeBudgets = { orderedReserve = 0.25, memory = { reserve = 0.2, defaultShare = 0.25, shares = {} } }, -- module-api.md §23.5
	client = {
		palette = require(script.Palette), -- legacy per-game colour overrides (hex), applied last
		-- @if Goals
		-- Goals draws its own next-goal pill (docs/framework/kits/quests.md), so the framework's
		-- "Game.nextGoal" pill (src/client/Main.client.luau's nextGoal) is hidden.
		hud = { widgets = { ["Game.nextGoal"] = false } },
		-- @end
		-- Override points (docs/framework/override-levels.md level 3). Uncomment to use.
		-- The HUD (docs/framework/theme.md#hud): nil / "default" = the default slot layout.
		-- hud = false, -- mounts no HUD or automatic ToastHost; separately opened screens still work
		-- hud = script.Parent.MyHud, -- src/shared/MyHud.luau: a ModuleScript returning a React component
		-- hud = {
		-- 	layout = "default", -- or false, or a component / ModuleScript as above
		-- 	widgets = {
		-- 		["Social.mailbox"] = false, -- remove a default widget -- @if Mail
		-- 		["Economy.currency"] = { slot = "topRight", order = 1, component = MyCounter }, -- @if Economy
		-- 		["Game.nextGoal"] = false,
		-- 	},
		-- },
	},
	-- The theme (docs/framework/theme.md): merged as framework-default preset -> each module's
	-- contribution -> this table. Partial: only what you name changes. Colours are "#RRGGBB".
	-- theme = {
	-- 	preset = "framework-default", -- or a preset table (itself layered on framework-default)
	-- 	colors = { accent = "#FFB547", accentAlt = "#5ED1C9", currency = "#FFD23F", background = "#1E2235" },
	-- 	fonts = {
	-- 		display = "rbxasset://fonts/families/FredokaOne.json",
	-- 		body = "rbxasset://fonts/families/BuilderSans.json",
	-- 	},
	-- 	metrics = { cornerRadius = 12, padding = 12, minTouchTarget = 44, text = { body = 18 } },
	-- 	sounds = { coin_tick = { id = 16480580213, volume = 0.35 }, purchase = { id = 17208380755 } },
	-- },
	-- Rarity tiers are config, not theme: config.Rarity.tiers in Balance.luau (Rarity contributes
	-- them to theme.rarity, so the UI picks up their colours, glows and soundKeys). -- @if Rarity
	analytics = {
		funnel = {
			"Joined",
			"FirstCollect",
			"FirstUpgrade", -- @if Upgrades
			"FirstRebirth", -- @if Rebirth
		},
		clientSteps = {},
	},
}

return Config
