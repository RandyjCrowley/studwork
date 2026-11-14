--!strict
--[[
	Game-own balance numbers that are not part of Types.GameConfig (product grants, pass boosts,
	game-system tuning). Every balance number lives in src/shared/Config (tools/lint guardrail
	"numbers" flags literals elsewhere); require this module from game code.
]]

return {
	demoPromptDistance = 12,
	toastDemoInterval = 1,
	toastDemoCount = 8,
	toastDemoKinds = 3,
	runCentisecondsPerSecond = 100,
	coinPackCoins = 1000, -- CoinPack developer product grant
	doubleCoinsMultiplier = 2, -- DoubleCoins gamepass income multiplier
}
