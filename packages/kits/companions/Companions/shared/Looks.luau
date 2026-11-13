--!strict
local Types = require(script.Parent.Types)
export type Registry = {
	registerLook: (string, Types.Look) -> Types.Connection,
	applyLook: (Instance, any, string?) -> (),
	version: () -> number,
}
local function new(): Registry
	local callbacks: { [string]: Types.Look } = {}
	local revision = 0
	return {
		version = function()
			return revision
		end,
		registerLook = function(key: string, fn: Types.Look): Types.Connection
			assert(type(key) == "string" and #key > 0 and type(fn) == "function", "invalid look")
			assert(callbacks[key] == nil, "duplicate look")
			callbacks[key] = fn
			revision += 1
			return {
				Disconnect = function(_self: any)
					if callbacks[key] == fn then
						callbacks[key] = nil
						revision += 1
					end
				end,
			}
		end,
		applyLook = function(model: Instance, def: any, mutation: string?)
			local variant = if def and def.companions then def.companions.look else nil
			for _, key in { variant or "", mutation or "" } do
				local callback = callbacks[key]
				if callback then
					pcall(callback, model, def)
				end
			end
		end,
	}
end
return { new = new }
