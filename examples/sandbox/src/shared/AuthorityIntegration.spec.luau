--!nocheck
--!nolint DeprecatedApi
-- Sandbox + installed Admin consumer: no probe module or second console authorizer.
local NativeVector3 = (getmetatable(getfenv(1)) :: any).__index.require("@lune/roblox").Vector3
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local Config = require(script.Parent.Config)
local ServerConfig = require("examples/sandbox/src/server/ServerConfig.luau")
local GameModule = require(RS.GameModule.module)
local Admin = require(RS.Modules.Admin.module)
local Economy = require(RS.Modules.Economy.module)
local Fakes = require("packages/kits/moderation/tests/Fakes.luau")

local function boot(overrides)
	local modules = {}
	for _, ref in Config.modules do
		if ref.name ~= "Plot" then -- world construction is covered separately by the real sandbox boot sim
			table.insert(modules, ref)
		end
	end
	table.insert(modules, GameModule)
	local opts = {
		gameId = Config.gameId,
		modules = modules,
		config = Config.config,
		items = Config.items,
		products = Config.products,
		events = Config.events,
		compliance = Config.compliance,
		flags = Config.flags,
		strings = Config.strings,
		serverConfig = ServerConfig,
		isStudio = true,
	}
	for key, value in overrides or {} do
		opts[key] = value
	end
	local h, err = StudWork.test.harness(opts)
	assert(h, err)
	return h
end

local function checkAuthority(h, player, allowed)
	expect(type(player)).toBe("userdata")
	expect(typeof(player)).toBe("Instance")
	expect(player:IsA("Player")).toBe(true)
	local balance = h:use(Economy).balance(player)
	expect(h:use(Admin).can(player, "framework.console")).toBe(allowed)
	-- Trusted server dispatch locates the actual joined Player and calls public framework.isAdmin.
	expect(h:console("sandbox adminprobe " .. player.UserId)).toBe(
		if allowed then "allowed" else "no_permission"
	)
	-- Non-nil Player dispatch exercises the REAL installed policy for framework AND game commands.
	for _, command in { "modules", "data dump " .. player.UserId, "sandbox adminprobe " .. player.UserId } do
		local ok, reply = h.runtime.runConsole(player, command)
		expect(ok).toBe(allowed)
		if allowed then
			expect(type(reply)).toBe("string")
			expect(reply == "no_permission").toBe(false)
		else
			expect(reply).toBe("no_permission")
		end
	end
	-- Read-only evidence: neither an authorized probe nor a denial changes player currency.
	expect(h:use(Economy).balance(player)).toBe(balance)
end

describe("sandbox installed Admin authority integration", function()
	it("defaults Studio to helper so the visible probe demonstrates nonadmin denial", function()
		expect((Config.config.Admin or {}).studioRole).toBe("helper")
		local h = boot()
		local player = h:addPlayer({ userId = 10 })
		expect(h:use(Admin).roleOf(player)).toBe("helper")
		expect(h:use(Admin).isStaff(player)).toBe(true)
		checkAuthority(h, player, false)
	end)

	it(
		"the production proximity callback emits real denial/allow feedback and rejects distant Players",
		function()
			-- Only the engine prompt/character are scripted; the sandbox lifecycle, installed Admin,
			-- public isAdmin and framework feedback transport are the real implementations.
			local workspace = game:GetService("Workspace")
			local find = workspace.FindFirstChild
			local trigger
			local root = {
				Position = NativeVector3.zero,
				IsA = function(_, class)
					return class == "BasePart"
				end,
			}
			local pad = {
				Position = NativeVector3.zero,
				IsA = root.IsA,
				FindFirstChildOfClass = function(_, class)
					if class == "ProximityPrompt" then
						return {
							Triggered = {
								Connect = function(_, callback)
									trigger = callback
									return { Disconnect = function() end }
								end,
							},
						}
					end
					return nil
				end,
			}
			local world = {
				FindFirstChild = function(_, name)
					return if name == "AdminProbe" then pad else nil
				end,
			}
			workspace.FindFirstChild = function(self, name)
				return if name == "SandboxWorld" then world else find(self, name)
			end
			local ok, err = pcall(function()
				local h = boot({ serverConfig = { Admin = { users = { [2] = "owner" } } } })
				expect(type(trigger)).toBe("function")
				local helper = h:addPlayer({ userId = 1 })
				local owner = h:addPlayer({ userId = 2 })
				local character = {
					FindFirstChild = function(_, name)
						return if name == "HumanoidRootPart" then root else nil
					end,
				}
				helper.Character = character
				owner.Character = character
				local function replies()
					local out = {}
					for _, event in h.fake.serverEvents do
						if
							event.event == "Feedback"
							and string.find(event.args[1].Text or "", "Console authority:", 1, true)
						then
							table.insert(out, { player = event.player, text = event.args[1].Text })
						end
					end
					return out
				end
				root.Position = NativeVector3.new(1000, 0, 0)
				trigger(helper)
				expect(replies()).toEqual({})
				root.Position = NativeVector3.zero
				trigger(helper)
				trigger(owner)
				expect(replies()).toEqual({
					{ player = helper, text = "Console authority: no_permission" },
					{ player = owner, text = "Console authority: allowed" },
				})
				checkAuthority(h, helper, false)
				checkAuthority(h, owner, true)
			end)
			workspace.FindFirstChild = find
			assert(ok, err)
		end
	)

	for _, isStudio in { false, true } do
		it(
			(if isStudio then "Studio" else "live") .. " allows owner/admin, denies helper/moderator/nonadmin",
			function()
				local h = boot({
					isStudio = isStudio,
					serverConfig = {
						-- Explicit false from the installed policy must beat even the legacy allow-list.
						admins = { 3, 4, 5 },
						Admin = {
							users = { [1] = "owner", [2] = "admin", [3] = "moderator", [4] = "helper" },
						},
					},
				})
				for id = 1, 5 do
					local player = h:addPlayer({ userId = id })
					local roles = { "owner", "admin", "moderator", "helper" }
					expect(h:use(Admin).roleOf(player)).toBe(roles[id] or if isStudio then "helper" else nil)
					checkAuthority(h, player, id <= 2)
				end
			end
		)
	end

	it(
		"unresolved live group facts fail closed through isAdmin and Player console without new lookups",
		function()
			local groups = Fakes.groupService()
			groups.failNext(1)
			local h = boot({
				isStudio = false,
				services = { GroupService = groups },
				serverConfig = {
					admins = { 8 },
					Admin = { groups = { { groupId = 123, roles = { { minRank = 1, role = "admin" } } } } },
				},
			})
			local player = h:addPlayer({ userId = 8 })
			local lookups = groups.lookups()
			expect(lookups).toBe(1)
			expect(h:use(Admin).roleOf(player)).toBe(nil)
			expect(h:use(Admin).isStaff(player)).toBe(false)
			for _ = 1, 3 do
				checkAuthority(h, player, false)
			end
			expect(groups.lookups()).toBe(lookups)
		end
	)

	it(
		"a harness-only additional role can opt into read-only console evidence via framework.console",
		function()
			local config = table.clone(Config.config)
			config.Admin = table.clone(config.Admin or {})
			config.Admin.roles = { observer = { rank = 50, permissions = { "framework.console" } } }
			local h = boot({
				isStudio = false,
				config = config,
				serverConfig = { Admin = { users = { [6] = "observer" } } },
			})
			local player = h:addPlayer({ userId = 6 })
			expect(h:use(Admin).roleOf(player)).toBe("observer")
			expect(h:use(Admin).can(player, "data.grant")).toBe(false)
			checkAuthority(h, player, true)
		end
	)
end)
