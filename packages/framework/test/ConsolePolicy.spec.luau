--!nocheck
local StudWork = require(script.Parent.Parent.shared)
local Harness = require(script.Parent.harness)
local function boot(policy, options)
	local c, calls = nil, {}
	local ref = StudWork.defineModule({ name = "PolicyProbe", version = "1.0.0", framework = "^1.3.0" })
	local opts = {
		modules = { ref },
		servers = {
			PolicyProbe = {
				init = function(ctx)
					c = ctx
					if policy then
						ctx.console.setAuthorizer(function(p, key)
							table.insert(calls, key or "<admin>")
							return policy(p, key, ctx)
						end)
					end
					ctx.console.register("open", function()
						return "open"
					end)
					ctx.console.register("private", function()
						return "private"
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
	local h = Harness.new(opts)
	return h, c, calls
end
describe("generic console policy", function()
	it(
		"absent/nil policy retains legacy studio/admin and module-handler rules, nil caller is trusted",
		function()
			for _, policy in
				{
					false,
					function()
						return nil
					end,
				}
			do
				local h, c = boot(policy or nil, { serverConfig = { admins = { 2 } } })
				local p, admin = h:addPlayer({ userId = 1 }), h:addPlayer({ userId = 2 })
				expect(type(p)).toBe("userdata")
				expect(h.runtime.runConsole(p, "data dump 1")).toBe(false)
				expect(h.runtime.runConsole(admin, "data dump 1")).toBe(true)
				expect(h.runtime.runConsole(p, "policyprobe open")).toBe(true)
				expect(h.runtime.runConsole(p, "policyprobe private")).toBe(false)
				expect(h.runtime.runConsole(nil, "policyprobe private")).toBe(true)
				expect(c.framework.isAdmin(p)).toBe(false)
				expect(c.framework.isAdmin(admin)).toBe(true)
				expect(c.framework.isAdmin(2)).toBe(false)
			end
			local h, c = boot(nil, { isStudio = true })
			local p = h:addPlayer({ userId = 1 })
			expect(c.framework.isAdmin(p)).toBe(true)
		end
	)
	it(
		"true overrides outer legacy; false overrides studio and ALL module owners; canonical keys omit args",
		function()
			local h, c, calls = boot(function()
				return true
			end)
			local p = h:addPlayer({ userId = 1 })
			expect(h.runtime.runConsole(p, "adopt status 1")).toBe(true)
			expect(h.runtime.runConsole(p, "policyprobe private argument")).toBe(true)
			expect(calls).toEqual({ "adopt status", "policyprobe private" })
			local ok, fine = h.runtime.runConsole(p, "policyprobe fine")
			expect(ok).toBe(true)
			expect(fine).toBe(false)
			expect(c.framework.isAdmin(p)).toBe(true)
			local denied, dc = boot(function()
				return false
			end, { isStudio = true })
			local q = denied:addPlayer({ userId = 1 })
			for _, key in { "modules", "policyprobe open", "policyprobe private" } do
				local allowed, why = denied.runtime.runConsole(q, key)
				expect(allowed).toBe(false)
				expect(why).toBe("no_permission")
			end
			expect(dc.framework.isAdmin(q)).toBe(false)
		end
	)
	it("throw, yield, invalid and recursion deny with bounded diagnostics", function()
		for _, fn in
			{
				function()
					error("broken")
				end,
				function()
					coroutine.yield()
				end,
				function()
					return "yes"
				end,
				function(p, _, c)
					c.framework.isAdmin(p)
					return true
				end,
			}
		do
			local h, c = boot(fn, { isStudio = true })
			local p = h:addPlayer({ userId = 1 })
			expect(c.framework.isAdmin(p)).toBe(false)
			expect(h.runtime.runConsole(p, "modules")).toBe(false)
			local warnings = 0
			for _, msg in h:warnings() do
				if string.find(msg, "console authorizer failed", 1, true) then
					warnings += 1
				end
			end
			expect(warnings).toBe(1)
		end
	end)
	it("gates a real module-owned grant before its handler, and honors deprecated legacy admins", function()
		local Economy = require(game:GetService("ReplicatedStorage").Modules.Economy.module)
		local ref = StudWork.defineModule({ name = "Authority", version = "1.0.0", framework = "^1.3.0" })
		local h = StudWork.test.harness({
			modules = { Economy, ref },
			isStudio = true,
			servers = {
				Authority = {
					init = function(ctx)
						ctx.console.setAuthorizer(function()
							return false
						end)
					end,
				},
			},
		})
		local p = h:addPlayer({ userId = 1 })
		local before = h:use(Economy).balance(p)
		local ok, why = h.runtime.runConsole(p, "economy grant 100 Coins 1")
		expect(ok).toBe(false)
		expect(why).toBe("no_permission")
		expect(h:use(Economy).balance(p)).toBe(before)
		local live = boot()
		local q = live:addPlayer({ userId = 2 })
		live.gameConfig.admins = { 2 }
		expect(live.runtime.runConsole(q, "modules")).toBe(true)
	end)
	it("duplicate install is a boot error and runtime installation is refused", function()
		local _h, c = boot(function()
			return nil
		end)
		expect(pcall(c.console.setAuthorizer, function()
			return true
		end)).toBe(false)
		local ref = StudWork.defineModule({ name = "Duplicate", version = "1.0.0", framework = "^1.3.0" })
		local accepted = pcall(Harness.new, {
			modules = { ref },
			servers = {
				Duplicate = {
					init = function(ctx)
						ctx.console.setAuthorizer(function()
							return nil
						end)
						ctx.console.setAuthorizer(function()
							return nil
						end)
					end,
				},
			},
		})
		expect(accepted).toBe(false)
	end)
end)
