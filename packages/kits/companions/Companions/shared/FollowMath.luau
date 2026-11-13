--!strict
local Types = require(script.Parent.Types)
-- Pure movement surface; the renderer implementation supplies these functions next.
local function pending(): any
	error("Companions motion is not implemented yet")
end
return {
	formation = (pending :: any) :: (number, number, number, number) -> Vector3,
	alpha = (pending :: any) :: (number, number) -> number,
	snap = (pending :: any) :: (Vector3, Vector3, number) -> boolean,
	motion = (
			pending :: any
		) :: (Types.Movement, number, number, number, boolean, boolean, number, number, number) -> Vector3,
	rate = (pending :: any) :: (number, any, boolean) -> number,
	ground = (pending :: any) :: (number, number, number) -> number,
}
