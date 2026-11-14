--!strict
-- Permanent append-only membership, not a transient dirty queue. A fair DFS resumes both
-- traversal and per-user board suboperations. Each slice reserves worst-case facade attempts.
local Achievement = require(script.Parent.Achievement)
local Repair = {}
-- Nil is an incomplete enrollment, not corruption. Present nodes contain only digit -> true.
-- Validate the entire shape before cloning: ignoring unknown fields could hide durable edges.
local function malformed(raw: any): boolean
	if raw == nil then
		return false
	end
	if type(raw) ~= "table" then
		return true
	end
	for edge, value in raw do
		if type(edge) ~= "string" or string.match(edge, "^%d$") == nil or value ~= true then
			return true
		end
	end
	return false
end
function Repair.new(ctx: any, boardIds: { string }, boards: any, storeFor: (string) -> any): any
	local self = {}
	local enrolled = {}
	local function canonical(id: number): string
		return "t/" .. string.format("%d", id)
	end
	function self.enroll(id: number): boolean
		if enrolled[id] then
			return true
		end
		if id <= 0 or id % 1 ~= 0 or id >= 2 ^ 53 then
			return false
		end
		local digits = string.format("%016.0f", id)
		for depth = 0, 15 do
			local key = if depth == 0 then "r" else "r/" .. string.sub(digits, 1, depth)
			local edge = string.sub(digits, depth + 1, depth + 1)
			local corrupt = false
			local ok = ctx.data.shared.update(key, function(raw: any): any
				corrupt = malformed(raw)
				assert(not corrupt, "malformed repair directory node")
				local node = if raw == nil then {} else table.clone(raw)
				node[edge] = true
				return node
			end)
			if corrupt then
				ctx.log.warn(`leaderboard repair: malformed directory node '{key}'; enrollment refused`)
			end
			if not ok then
				return false
			end
		end
		enrolled[id] = true
		return true
	end
	function self.read(id: number): (boolean, any)
		return ctx.data.shared.get(canonical(id))
	end
	function self.write(job: any): boolean
		if not self.enroll(job.userId) then
			return false
		end
		-- Read the last legacy copy BEFORE either canonical merge or index replacement. A failed
		-- read is not absence. This snapshot and the caller's achievement pair never acquire a
		-- retry-time timestamp; only a still-missing canonical board may adopt the untimed seed.
		local store = storeFor(job.board.id)
		local read, legacy = store.get(tostring(job.userId))
		if not read then
			return false
		end
		local ok, row = ctx.data.shared.update(canonical(job.userId), function(raw: any): any
			local record = {
				boards = if type(raw) == "table" and type(raw.boards) == "table"
					then table.clone(raw.boards)
					else {},
			}
			if
				record.boards[job.board.id] == nil
				and type(legacy) == "number"
				and legacy >= job.board.minValue
			then
				record.boards[job.board.id] = { v = legacy }
			end
			record.boards[job.board.id] =
				Achievement.merge(job.board.mode, job.board.order, record.boards[job.board.id], job.pair)
			return record
		end)
		if not ok or type(row) ~= "table" then
			return false
		end
		return storeFor(job.board.id).set(tostring(job.userId), row.boards[job.board.id].v) == true
	end
	local stack: { any } = { { prefix = "", children = nil, index = 1 } }
	-- Failed directory frames remain owned independently of the DFS pass. A deduplicated FIFO
	-- retries at most one per slice, after refreshSeconds, so one corrupt branch cannot pin
	-- healthy siblings (or be mistaken for a completed empty subtree). Memory grows only with
	-- outstanding failed nodes; membership and persisted malformed values are never rewritten.
	local pending: { [string]: any } = {}
	local retryHead: any = nil
	local retryTail: any = nil
	local function defer(frame: any)
		if pending[frame.prefix] ~= nil then
			return
		end
		pending[frame.prefix] = frame
		frame.retryAt = ctx.now() + ctx.config.refreshSeconds
		frame.next = nil
		if retryTail then
			retryTail.next = frame
		else
			retryHead = frame
		end
		retryTail = frame
	end
	local function load(frame: any): boolean
		local key = if frame.prefix == "" then "r" else "r/" .. frame.prefix
		local read, raw = ctx.data.shared.get(key)
		if not read or malformed(raw) then
			local reason = if read then "malformed" else "unreadable"
			ctx.log.warn(`leaderboard repair: {reason} directory node '{key}'; cursor retained for retry`)
			return false
		end
		frame.children = {}
		for digit = 0, 9 do
			local edge = tostring(digit)
			if raw ~= nil and raw[edge] == true then
				table.insert(frame.children, edge)
			end
		end
		return true
	end
	local user: any = nil
	local busy = false
	local lastAttempts = 0
	function self.lastAttempts(): number
		return lastAttempts
	end
	function self.step()
		if busy or #boardIds == 0 then
			return
		end
		busy = true
		local remaining = 32
		local function take(n: number): boolean
			if remaining < n then
				return false
			end
			remaining -= n
			return true
		end
		local ok, err = pcall(function()
			local retry = retryHead
			if retry ~= nil and ctx.now() >= retry.retryAt and take(4) then
				local loaded = load(retry) -- retain queue ownership even if the facade unexpectedly throws
				retryHead = retry.next
				if retryHead == nil then
					retryTail = nil
				end
				retry.next = nil
				pending[retry.prefix] = nil
				if loaded then
					table.insert(stack, retry)
				else
					defer(retry)
				end
			end
			while remaining > 0 do
				if user then
					if user.phase == "canonical" then
						if not take(4) then
							break
						end
						local read, raw = self.read(user.id)
						if not read then
							break
						end
						user.record = raw
						user.phase = "get"
					elseif user.index > #boardIds then
						user = nil
					else
						local id = boardIds[user.index]
						local pair = if type(user.record) == "table"
								and type(user.record.boards) == "table"
							then user.record.boards[id]
							else nil
						local store = storeFor(id)
						if user.phase == "get" then
							if not take(3) then
								break
							end
							local read, value = store.get(tostring(user.id))
							if not read then
								break
							end
							if pair == nil then
								if type(value) == "number" and value >= boards[id].minValue then
									user.seed, user.phase = value, "seed"
								else
									user.index += 1
								end
							elseif value == pair.v then
								user.index += 1
							else
								user.phase = "write"
							end
						elseif user.phase == "seed" then
							if not take(4) then
								break
							end
							local seeded, record = ctx.data.shared.update(
								canonical(user.id),
								function(raw: any): any
									local out = {
										boards = if type(raw) == "table"
												and type(raw.boards) == "table"
											then table.clone(raw.boards)
											else {},
									}
									if out.boards[id] == nil then
										out.boards[id] = { v = user.seed }
									end
									return out
								end
							)
							if not seeded then
								break
							end
							user.record, user.phase = record, "get"
						elseif user.phase == "write" then
							if not take(3) then
								break
							end
							if not store.set(tostring(user.id), pair.v) then
								break
							end
							user.written = pair
							user.phase = "verify"
						else
							if not take(4) then
								break
							end
							local read, raw = self.read(user.id)
							if not read then
								break
							end
							local current = if type(raw) == "table" and type(raw.boards) == "table"
								then raw.boards[id]
								else nil
							user.record = raw
							if Achievement.same(current, user.written) then
								user.index += 1
							end
							user.phase = "get"
						end
					end
				else
					local frame = stack[#stack]
					if frame == nil then
						stack = { { prefix = "", children = nil, index = 1 } }
						break -- a healthy finite sweep repeats, including clean members
					end
					if #frame.prefix == 16 then
						table.remove(stack)
						user = { id = tonumber(frame.prefix), index = 1, phase = "canonical" }
					elseif
						pending[frame.prefix] ~= nil
						or (frame.children ~= nil and frame.index > #frame.children)
					then
						-- Either exhausted or still owned by the retry FIFO, never an empty success.
						table.remove(stack)
					elseif frame.children == nil then
						if not take(4) then
							break
						end
						if not load(frame) then
							table.remove(stack)
							defer(frame)
						end
					else
						local edge = frame.children[frame.index]
						frame.index += 1
						table.insert(stack, { prefix = frame.prefix .. edge, children = nil, index = 1 })
					end
				end
			end
		end)
		lastAttempts = 32 - remaining
		busy = false
		if not ok then
			ctx.log.warn(`leaderboard repair: {tostring(err)}`)
		end
	end
	return self
end
return Repair
