--!nocheck
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Admin = require(RS.Modules.Admin.module)
local function boot(options)
	local Probe = StudWork.defineModule({ name = "Probe", version = "1.0.0", framework = "^1.3.0" })
	local opts = {
		modules = { Admin, Probe },
		isStudio = true,
		config = { Admin = { studioRole = "helper" } },
		serverConfig = {
			Admin = { users = { [1] = "owner", [2] = "admin", [3] = "helper", [4] = "moderator" } },
		},
		servers = {
			Probe = {
				init = function(ctx)
					ctx.console.register("inspect", function(player, word)
						return if player == nil
							then "trusted"
							else tostring(player.UserId) .. ":" .. tostring(word)
					end, nil, { adminOnly = true })
					ctx.console.register("fine", function()
						return false, "handler_denied"
					end)
				end,
			},
		},
	}
	for k, v in options or {} do
		opts[k] = v
	end
	return StudWork.test.harness(opts)
end

describe("public player console", function()
	it("uses installed Admin roles without a second authorizer; keeps trusted console unchanged", function()
		local h = boot()
		for id = 1, 5 do
			local p = h:addPlayer({ userId = id })
			expect(type(p)).toBe("userdata")
			expect(typeof(p)).toBe("Instance")
			expect(p:IsA("Player")).toBe(true)
			local ok, result = h:consoleAs(p, "probe inspect value")
			expect(ok).toBe(id <= 2)
			expect(result).toBe(if id <= 2 then tostring(id) .. ":value" else "no_permission")
		end
		expect(h:console("probe inspect")).toBe("trusted")
		local ok, result = h:consoleAs(h.players[1], "probe fine")
		expect(ok).toBe(true) -- execution pcall succeeded, but the handler returned false
		expect(result).toBe(false)
	end)
	it("keeps the explicit plain-player compatibility option", function()
		local h = boot({ instancePlayers = false })
		local p = h:addPlayer({ userId = 1 })
		expect(type(p)).toBe("table")
		local ok, result = h:consoleAs(p, "probe inspect value")
		expect(ok).toBe(true)
		expect(result).toBe("1:value")
	end)
	it("never turns nil, user ids, forged, foreign or departed players into the trusted caller", function()
		local h = boot()
		local p = h:addPlayer({ userId = 1 })
		local other = boot():addPlayer({ userId = 1 })
		for _, value in { 1, { UserId = 1 }, other } do
			local ok, why = h:consoleAs(value, "probe inspect")
			expect(ok).toBe(false)
			expect(why).toBe("no_permission")
		end
		expect(h:consoleAs(nil, "probe inspect")).toBe(false)
		h:removePlayer(p)
		expect(h:consoleAs(p, "probe inspect")).toBe(false)
	end)
	it("fails closed for unresolved live group roles without a lookup during dispatch", function()
		local calls = 0
		local h = boot({
			isStudio = false,
			serverConfig = {
				Admin = { groups = { { groupId = 123, roles = { { minRank = 1, role = "admin" } } } } },
			},
			services = {
				GroupService = {
					GetRolesInGroupAsync = function()
						calls += 1
						error("offline group lookup failed")
					end,
				},
			},
		})
		local p = h:addPlayer({ userId = 8 })
		local before = calls
		expect(before > 0).toBe(true)
		local ok, why = h:consoleAs(p, "probe inspect")
		expect(ok).toBe(false)
		expect(why).toBe("no_permission")
		expect(calls).toBe(before)
	end)
end)
