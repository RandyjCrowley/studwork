--!strict
local Config = require(game:GetService("ReplicatedStorage").Modules.Companions.shared.Config)
local function pending(): any
	error("Companions behavior is not implemented yet")
end
return {
	init = function(ctx: any)
		Config.validate(ctx.config, ctx.gameConfig)
	end,
	api = {
		equip = pending,
		unequip = pending,
		equipBest = pending,
		equipped = pending,
		bonus = pending,
		refresh = pending,
		registerLook = pending,
		applyLook = pending,
		signals = { EquippedChanged = { Connect = pending } },
	},
	extensions = { canEquipWith = pending, scoreWith = pending },
	actions = {
		equip = { limit = { rate = 4, burst = 8 }, handler = pending },
		unequip = { limit = { rate = 4, burst = 8 }, handler = pending },
		equipBest = { limit = { rate = 1, burst = 2 }, handler = pending },
	},
}
