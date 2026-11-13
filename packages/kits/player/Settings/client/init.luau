--!strict
return {
	actions = { "set" },
	api = {
		get = function(_id: string): any
			return nil
		end,
		set = function(_id: string, _value: any): boolean
			return false
		end,
		register = function(_def: any): boolean
			return false
		end,
		onChanged = function(_fn: any): any
			return nil
		end,
		open = function() end,
		reset = function() end,
	},
}
