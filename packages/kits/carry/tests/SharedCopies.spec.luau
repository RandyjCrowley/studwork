--!nocheck
--!nolint DeprecatedApi
--[[
	The carry kit's two shared helper copies must stay byte-identical: Carry/shared/CF.luau and
	Movement/shared/CF.luau (the modules never share Lua state, so each has its own copy of the tiny
	CFrame math). Change both or neither.
]]
local luneRequire = (getmetatable(getfenv(1)) :: any).__index.require
local fs = luneRequire("@lune/fs")

local CARRY = "packages/kits/carry/Carry/shared/CF.luau"
local MOVEMENT = "packages/kits/carry/Movement/shared/CF.luau"

describe("carry kit shared copies", function()
	it("CF.luau is identical in Carry and Movement", function()
		local carry, movement = fs.readFile(CARRY), fs.readFile(MOVEMENT)
		expect(#carry > 0).toBe(true)
		expect(carry == movement).toBe(true)
	end)
end)
