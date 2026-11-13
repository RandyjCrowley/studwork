--!strict
local Settings = {}
function Settings.new(): any
	local signals: any = {}
	return {
		init = function(ctx: any)
			signals.Changed = ctx.signals.new("Changed")
		end,
		api = {
			get = function(_player: any, _id: string): any
				return nil
			end,
			set = function(_player: any, _id: string, _value: any): (boolean, string?)
				return false, "unavailable"
			end,
			register = function(_def: any): boolean
				return false
			end,
			signals = signals,
		},
	}
end
return Settings
