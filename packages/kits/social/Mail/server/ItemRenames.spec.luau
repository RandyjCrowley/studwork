--!nocheck
local F = require("packages/framework/test/sim/Fixtures.luau")
local function payload(uid, source)
	return {
		item = {
			uid = uid,
			itemId = "old",
			acquiredAt = 42,
			source = source or "drop",
			mutation = "Gold",
			meta = { n = 2 },
		},
		from = 9,
		reason = "gift",
	}
end
local function join(w, s, id)
	local p = s:join(id)
	assert(
		w:advanceUntil(function()
			return s:isLoaded(p)
		end, 30),
		"load"
	)
	return p
end
local function world()
	return F.world({ config = { itemRenames = { old = "gem" } } })
end
describe("Mail item rename boundaries", function()
	it(
		"an escrow return reclaims the renamed saved sent payload and suppresses the queued original",
		function()
			local w = world()
			w.config.config.Mail = { mail = { returnAfterDays = 0, sweepSeconds = 1 } }
			local at = w:now() - 1
			-- Returns are auto-claimed: start full so the real return remains held for inspection.
			local inventory = {}
			for i = 1, 3 do
				local uid = "filler-" .. i
				inventory[uid] = { uid = uid, itemId = "rock", acquiredAt = at, source = "drop" }
			end
			w:seed(F.STORE, F.key(3), {
				MetaData = { ProfileCreateTime = w:now(), SessionLoadCount = 0, MetaTags = {} },
				GlobalUpdates = { 0, {} },
				Data = {
					_framework = { schemaVersion = 2, _owners = {} },
					_versions = { mail = 1, inventory = 1 },
					inventory = { inventory = inventory },
					mail = {
						mail = {
							seen = {},
							attempts = {},
							dead = {},
							sent = {
								back = { to = 99, kind = "core_gift", payload = payload("back"), at = at },
							},
						},
					},
				},
			})
			w:seed("StudWorkShared_sim", "Mail/r:99", { back = { s = "p", at = at } })
			local s = F.server(w)
			local sender = join(w, s, 3)
			local inv = s:use("Inventory")
			expect(inv.count(sender)).toBe(3)
			expect(w:advanceUntil(function()
				return #s:use("Mail").pending(sender) == 1
			end, 60)).toBe(true)
			local returned = s:use("Mail").pending(sender)[1]
			expect(returned.id).toBe("return-back")
			expect(returned.kind).toBe("core_gift")
			expect(returned.returned).toBe("returned")
			expect(returned.sentAt).toBe(at)
			expect(returned.payload.item.itemId).toBe("gem")
			expect(returned.payload.item.acquiredAt).toBe(42)
			local wanted = payload("back")
			wanted.item.itemId = "gem"
			expect(returned.payload).toEqual(wanted)
			expect(inv.get(sender, "back")).toBeNil()
			for _, item in inv.list(sender) do
				expect(inv.remove(sender, item.uid)).toEqual(inventory[item.uid])
			end
			expect(inv.count(sender)).toBe(0)
			expect(s:use("Mail").claim(sender, returned.id)).toBe(true)
			expect(s:use("Inventory").get(sender, "back").itemId).toBe("gem")
			expect(inv.get(sender, "back").uid).toBe("back")
			expect(inv.get(sender, "back").source).toBe("drop")
			expect(inv.get(sender, "back").mutation).toBe("Gold")
			expect(inv.get(sender, "back").meta).toEqual({ n = 2 })
			s:spawn(function()
				s.runtime.data.sendMessage("Mail", 99, {
					id = "back",
					kind = "core_gift",
					payload = payload("back"),
					sentAt = at,
					t = true,
					from = 3,
				})
			end)
			w:advance(5)
			local receiver = join(w, s, 99)
			w:advance(20)
			expect(s:use("Inventory").get(receiver, "back")).toBeNil()
			expect(s:use("Inventory").count(sender)).toBe(1)
		end
	)
	it("normalizes every saved gift location but not custom kinds or historical fields", function()
		local w = world()
		local mail = { seen = {}, attempts = {}, outbox = {}, box = {}, dead = {}, sent = {} }
		for _, name in { "outbox", "box", "dead", "sent" } do
			mail[name][if name == "dead" then 1 else "saved-" .. name] = {
				key = "saved-" .. name,
				id = "saved-" .. name,
				kind = "core_gift",
				payload = payload(name),
				at = w:now() + 100000,
				toUserId = 99,
				to = 99,
			}
			mail[name][if name == "dead" then 2 else "custom"] =
				{ kind = "custom", payload = payload("custom") }
		end
		w:seed(F.STORE, F.key(1), {
			MetaData = { ProfileCreateTime = w:now(), SessionLoadCount = 0, MetaTags = {} },
			GlobalUpdates = { 0, {} },
			Data = {
				_framework = { schemaVersion = 2, _owners = {} },
				_versions = { mail = 1 },
				mail = { mail = mail },
			},
		})
		local s = F.server(w)
		local p = join(w, s, 1)
		local saved = s.runtime.data.view(p, "mail").mail
		for _, name in { "outbox", "box", "dead", "sent" } do
			local entry = saved[name][if name == "dead" then 1 else "saved-" .. name]
			local wanted = payload(name)
			wanted.item.itemId = "gem"
			expect(entry.payload).toEqual(wanted)
			expect(saved[name][if name == "dead" then 2 else "custom"].payload.item.itemId).toBe("old")
		end
	end)
	it(
		"normalizes queued raw gifts and claims once after capacity frees; refuses paid incoming copies",
		function()
			local w = world()
			local s = F.server(w)
			local p = join(w, s, 2)
			local inv = s:use("Inventory")
			for _ = 1, 3 do
				inv.add(p, "dust", { source = "drop" })
			end
			-- Real ProfileStore message path; send while the receiver is already loaded.
			local function send(id, body)
				s:spawn(function()
					s.runtime.data.sendMessage(
						"Mail",
						2,
						{ id = id, kind = "core_gift", sentAt = w:now(), payload = body }
					)
				end)
			end
			send("queued", payload("queued"))
			expect(w:advanceUntil(function()
				return #s:use("Mail").pending(p) == 1
			end, 300)).toBe(true)
			local held = s:use("Mail").pending(p)[1]
			expect(held.payload.item.itemId).toBe("gem")
			inv.remove(p, inv.list(p)[1].uid)
			expect(s:use("Mail").claim(p, "queued")).toBe(true)
			expect(inv.get(p, "queued").itemId).toBe("gem")
			expect(inv.get(p, "queued").mutation).toBe("Gold")
			send("queued", payload("queued"))
			for _, item in inv.list(p) do
				if item.uid ~= "queued" then
					inv.remove(p, item.uid)
					break
				end
			end
			expect(inv.count(p)).toBe(2) -- capacity is available: full cannot mask the paid guard
			send("paid", payload("paid", "paid:Pack"))
			send("paidcur", payload("paidcur", "paidcur:Box"))
			w:advance(20)
			expect(inv.get(p, "paid")).toBeNil()
			expect(inv.get(p, "paidcur")).toBeNil()
			expect(inv.count(p)).toBe(2)
		end
	)
end)
