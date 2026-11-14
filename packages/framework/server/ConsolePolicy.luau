--!strict
-- The installed callback is generic and evaluated only on demand, never during installation.
local ConsolePolicy = {}
function ConsolePolicy.new(opts: any): any
	local authorize: any = nil
	local evaluating, recursive = false, false
	local lastWarn = -math.huge
	local policy: any = {}
	function policy.install(fn: any)
		assert(opts.phase() == "init", "console.setAuthorizer must run in init")
		assert(authorize == nil, "console authorizer already registered")
		assert(type(fn) == "function", "console authorizer must be a function")
		authorize = fn
	end
	local function diagnostic()
		local now = opts.now()
		if now - lastWarn >= 60 then
			lastWarn = now
			opts.log("[StudWork] console authorizer failed; access denied")
		end
	end
	function policy.evaluate(player: any, command: string?): boolean?
		if evaluating then
			recursive = true
			diagnostic()
			return false
		end
		if authorize == nil then
			return nil
		end
		evaluating, recursive = true, false
		local co = coroutine.create(authorize)
		local ok, answer = coroutine.resume(co, player, command)
		local yielded = coroutine.status(co) ~= "dead"
		if yielded then
			coroutine.close(co)
		end
		evaluating = false
		if not ok or yielded or recursive or (answer ~= nil and type(answer) ~= "boolean") then
			diagnostic()
			return false
		end
		return answer
	end
	function policy.legacy(player: any): boolean
		return opts.isPlayer(player) and opts.legacy(player)
	end
	function policy.isAdmin(player: any): boolean
		if not opts.isPlayer(player) then
			return false
		end
		local answer = policy.evaluate(player, nil)
		return if answer == nil then policy.legacy(player) else answer
	end
	function policy.allow(player: any, command: string, adminOnly: boolean): boolean
		if evaluating then
			recursive = true
			diagnostic()
			return false
		end
		if player == nil then
			return true
		end
		if not opts.isPlayer(player) then
			return false
		end
		local answer = policy.evaluate(player, command)
		if answer ~= nil then
			return answer
		end
		return not adminOnly or policy.legacy(player)
	end
	return policy
end
return ConsolePolicy
