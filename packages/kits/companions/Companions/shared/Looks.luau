--!strict
local Types = require(script.Parent.Types)
export type Registry = {
	registerLook: (string, Types.Look) -> Types.Connection,
	applyLook: (Instance, any, string?) -> (),
}
local function new(): Registry
	error("Companions appearance registry is not implemented yet")
end
return { new = new }
