--!strict
local function pending(): any
	error("Companions behavior is not implemented yet")
end
return {
	init = function(_ctx: any) end,
	start = function(_ctx: any) end,
	api = {
		setLowDetail = pending,
		lowDetail = pending,
		debugStats = pending,
		registerLook = pending,
		applyLook = pending,
	},
}
