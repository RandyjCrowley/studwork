--!nocheck
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Harness = require("packages/framework/test/harness.luau")
local Loader = require("packages/framework/server/Loader.luau")
local modules = ReplicatedStorage:WaitForChild("Modules")
local Items = require(modules.Items.module)
local Inventory = require(modules.Inventory.module)
local Rarity = require(modules.Rarity.module)
local RollMath = require("packages/kits/collection/Rarity/server/RollMath.luau")
local function boot()
	return Harness.new({
		modules = { Items, Inventory, Rarity },
		servers = {
			Items = Loader.defaultLoadServer(Items, nil, { bindNet = false }),
			Inventory = Loader.defaultLoadServer(Inventory, nil, { bindNet = false }),
			Rarity = Loader.defaultLoadServer(Rarity, nil, { bindNet = false }),
		},
		items = { { id = "new", name = "New", rarity = "Common" } },
		itemRenames = { old = "new", older = "new" },
	})
end
describe("Inventory load item renames", function()
	it("changes only itemId, retains every copy and display uid, reload is a no-op", function()
		local h = boot()
		local copies = {}
		for i, source in { "earned", "paid:Pack", "paidcur:Box", "other" } do
			local uid = "copy-" .. i
			copies[uid] = {
				uid = uid,
				itemId = if i == 4 then "unknown" else if i == 2 then "older" else "old",
				acquiredAt = 123 + i,
				mutation = "Gold",
				meta = { nested = { n = i } },
				source = source,
			}
		end
		local p = h:addPlayer({
			userId = 1,
			data = {
				_framework = { schemaVersion = 2, _owners = {} },
				_versions = { inventory = 1 },
				inventory = { inventory = copies },
				display = { uid = "copy-2" },
			},
		})
		expect(p.loaded).toBe(true)
		for uid, old in copies do
			local wanted = table.clone(old)
			wanted.itemId = if old.itemId == "unknown" then "unknown" else "new"
			expect(h:use(Inventory).get(p, uid)).toEqual(wanted)
		end
		expect(h:use(Inventory).count(p)).toBe(4)
		h:rejoin(p)
		expect(h:saved(p).display.uid).toBe("copy-2")
		expect(h:use(Inventory).get(p, "copy-2").source).toBe("paid:Pack")
		expect(h:use(Inventory).get(p, "copy-2").itemId).toBe("new")
		expect(h:use(Inventory).add(p, "new", { source = "paid:Forged" })).toBeNil()
	end)
	it("publishes the real roll sanitizer cap", function()
		local h = boot()
		expect(h:use(Rarity).MAX_LUCK).toBe(RollMath.MAX_LUCK)
		expect(h:use(Rarity).MAX_LUCK).toBe(RollMath.sanitizeLuck(1e9))
	end)
end)
