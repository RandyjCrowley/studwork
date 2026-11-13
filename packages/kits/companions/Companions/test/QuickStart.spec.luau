--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Companions = require(ReplicatedStorage.Modules.Companions.module)
local Config = require(ReplicatedStorage.Modules.Companions.shared.Config)
-- Definition smoke only during foundation; the equipment implementation adds the behavioral example.
describe("Companions quick start definition", function()
	it("declares the documented opt-in item and own replicated save", function()
		Config.validate(
			Config.defaults,
			{ items = { { id = "pebble", name = "Pebble", companions = { movement = "hop" } } } }
		)
		expect(Companions.data.key).toBe("companions")
		expect(Companions.data.default).toEqual({ equipped = {}, manual = false })
		expect(Companions.data.replicate).toEqual({ "equipped", "manual" })
		expect(Companions.config.defaults.slots).toBe(3)
	end)
end)
