--!strict
local Codes = {}
function Codes.new(): any
	local signals: any = {}
	return {
		init = function(ctx: any)
			signals.Redeemed = ctx.signals.new("Redeemed")
		end,
		api = {
			redeem = function(_player: any, _raw: any): string
				return "try_later"
			end,
			define = function(_def: any): (boolean, string?)
				return false, "unavailable"
			end,
			disable = function(_id: string): boolean
				return false
			end,
			uses = function(_id: string): (number?, string?)
				return nil, "unavailable"
			end,
			registerReward = function(_kind: string, _handler: any) end,
			registerRequirement = function(_kind: string, _handler: any) end,
			signals = signals,
		},
	}
end
return Codes
