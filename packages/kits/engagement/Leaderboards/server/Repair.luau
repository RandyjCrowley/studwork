--!strict
-- Permanent append-only membership, not a transient dirty queue. A fair DFS resumes both
-- traversal and per-user board suboperations. Each slice reserves worst-case facade attempts.
local Achievement = require(script.Parent.Achievement)
local Repair = {}
-- Only a board created by this protocol may import numeric winners. Older canonical rows
-- remain authoritative (including against a stale unversioned seed). The marker is bound
-- to the monotone rule: set, or a changed mode/order, cannot acquire numeric authority.
local function rule(board: any): string?
	return if board.mode == "set" then nil else board.mode .. "/" .. board.order
end
local function record(raw: any): any
	local out: any = if type(raw) == "table" then table.clone(raw) else {}
	out.boards = if type(out.boards) == "table" then table.clone(out.boards) else {}
	out.numeric = if type(out.numeric) == "table" then table.clone(out.numeric) else {}
	return out
end
local function compatible(row: any, board: any): boolean
	return rule(board) ~= nil and type(row.numeric) == "table" and row.numeric[board.id] == rule(board)
end
local function seed(out: any, board: any, value: any)
	if out.boards[board.id] ~= nil then
		return
	end
	out.numeric[board.id] = rule(board)
	if type(value) == "number" and value >= board.minValue then
		out.boards[board.id] = { v = value }
	end
end
-- Equal numeric values carry no new achievement evidence. In particular, publishing a timed
-- pair must not erase its time/revision merely because its own index acknowledgement is equal.
local function fold(raw: any, board: any, winner: number): any
	local out = record(raw)
	local current = out.boards[board.id]
	if compatible(out, board) and current ~= nil and current.v ~= winner then
		out.boards[board.id] = Achievement.merge(board.mode, board.order, current, { v = winner })
	end
	return out
end
local function publish(store: any, key: string, board: any, row: any): (boolean, any)
	local pair = row.boards[board.id]
	if not compatible(row, board) then
		return store.set(key, pair.v), pair.v
	end
	-- Return a value even on equality: use the actual acknowledged UpdateAsync winner, not
	-- callback-local state (callbacks/retries can run more than once). Never an unlocked set.
	return store.update(key, function(old: number?): number
		if old == nil or old < board.minValue then
			return pair.v
		end
		return Achievement.merge(board.mode, board.order, { v = old }, pair).v
	end)
end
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
		-- A failed legacy read is not absence. Only a still-missing canonical board adopts
		-- this untimed seed and opts into monotone numeric coexistence, in the same update.
		local store = storeFor(job.board.id)
		local read, legacy = store.get(tostring(job.userId))
		if not read then
			return false
		end
		local ok, row = ctx.data.shared.update(canonical(job.userId), function(raw: any): any
			local out = record(raw)
			seed(out, job.board, legacy)
			out.boards[job.board.id] =
				Achievement.merge(job.board.mode, job.board.order, out.boards[job.board.id], job.pair)
			return out
		end)
		if not ok or type(row) ~= "table" then
			return false
		end
		local indexed, winner = publish(store, tostring(job.userId), job.board, row)
		if not indexed then
			return false
		end
		if compatible(row, job.board) then
			-- A crash here leaves the better numeric copy discoverable by permanent membership.
			return ctx.data.shared.update(canonical(job.userId), function(raw: any): any
				return fold(raw, job.board, winner)
			end) == true
		end
		return true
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
									local out = record(raw)
									seed(out, boards[id], user.seed)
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
							local indexed, winner = publish(store, tostring(user.id), boards[id], user.record)
							if not indexed then
								break
							end
							user.written, user.winner = pair, winner
							user.phase = if compatible(user.record, boards[id]) then "fold" else "verify"
						elseif user.phase == "fold" then
							if not take(4) then
								break
							end
							local folded, row = ctx.data.shared.update(
								canonical(user.id),
								function(raw: any): any
									return fold(raw, boards[id], user.winner)
								end
							)
							if not folded then
								break
							end
							user.record, user.phase = row, "get"
							if row.boards[id].v == user.winner then
								user.index += 1
							end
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
