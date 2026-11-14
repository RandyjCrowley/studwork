--!nocheck
local H = require(script.Parent.AdminHelpers)
local function boot(opts)
	local c
	opts = opts or {}
	opts.register = function(_, ctx)
		c = ctx
	end
	local h = H.boot(opts)
	return h, function()
		return c
	end
end
describe("Admin framework console authority", function()
	it("live unresolved group facts deny without new lookups in console or isAdmin", function()
		local groups = H.Fakes.groupService()
		groups.failNext(1)
		local h, c = boot({
			groups = groups,
			serverAdmin = { groups = { { groupId = 123, roles = { { minRank = 1, role = "admin" } } } } },
		})
		local p = H.join(h, 8)
		local calls = groups.lookups()
		expect(c().framework.isAdmin(p)).toBe(false)
		expect(h.runtime.runConsole(p, "modules")).toBe(false)
		expect(groups.lookups()).toBe(calls)
		expect(h:use(H.Admin).isStaff(p)).toBe(false)
	end)
	it(
		"owner/admin cached facts allow broad console; helper/moderator/nonstaff deny including module grants",
		function()
			local h, c = boot({
				isStudio = true,
				admin = { studioRole = "helper" },
				modules = { H.Economy },
				serverAdmin = H.users({ [1] = "owner", [2] = "admin", [3] = "moderator", [4] = "helper" }),
			})
			for id = 1, 5 do
				local p = H.join(h, id)
				expect(type(p)).toBe("userdata")
				local allowed = id <= 2
				expect(h:use(H.Admin).can(p, "framework.console")).toBe(allowed)
				expect(c().framework.isAdmin(p)).toBe(allowed)
				expect(h.runtime.runConsole(p, "modules")).toBe(allowed)
				local before = h:use(H.Economy).balance(p)
				local ok, why = h.runtime.runConsole(p, "economy grant 1 Coins " .. id)
				if not allowed then
					expect(why).toBe("no_permission")
				end
				expect(ok).toBe(allowed)
				expect(h:use(H.Economy).balance(p)).toBe(before + if allowed then 1 else 0)
			end
		end
	)
	it("false policy beats Studio, nil fine-prefix delegation retains handler permission denial", function()
		local h, c = boot({ isStudio = true, admin = { studioRole = "helper" } })
		local p = H.join(h, 6)
		expect(c().framework.isAdmin(p)).toBe(false)
		expect(h.runtime.runConsole(p, "modules")).toBe(false)
		local ok, reply = h.runtime.runConsole(p, "admin data 6")
		expect(ok).toBe(true)
		expect(reply).toBe("no_permission")
	end)
	it("flag-off returns nil and restores the legacy console rule", function()
		local h, c = boot({
			isStudio = true,
			flags = { staffOn = { default = true } },
			admin = { flag = "staffOn", studioRole = "helper" },
		})
		local p = H.join(h, 7)
		expect(c().framework.isAdmin(p)).toBe(false)
		h:console("flags set staffOn false")
		expect(c().framework.isAdmin(p)).toBe(true)
		expect(h.runtime.runConsole(p, "modules")).toBe(true)
	end)
end)
