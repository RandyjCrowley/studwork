--!strict
--[[
	The audit log (design §4 as amended by B1 and Addendum C; docs "Audit log", "Shared store keys").

	  Audit.new(o) -> audit
	    o = { shared (ctx.data.shared), map (ctx.data.sortedMap("pending"), the sweep lease), cfg
	          (config.Moderation: audit, retry), now () -> number, job (the JobId or "studio"),
	          log (ctx.log), wait? }
	  audit.add(entry)                  buffer one entry (id/at/server filled here); capped at bufferMax,
	                                    oldest dropped and counted
	  audit.tick()                      flush when due (every audit.flushSeconds, only when non-empty;
	                                    after a failure with the retry backoff); spawns, never yields
	  audit.flush(deadline?) -> boolean writes the buffer (yields); keeps what failed
	  audit.query(viewer?, q) -> (ok, entries | reason)
	                                    q = { target?, day?, limit }; cached audit.readCacheSeconds; a
	                                    store read costs the viewer audit.readSecondsPerStaff (nil viewer
	                                    = trusted, never limited); newest first, this server's
	                                    unflushed entries included
	  audit.sweep() -> boolean          the retention sweep, run by the server holding the "sweep"
	                                    lease in the pending sorted map (yields)
	  audit.buffered() -> number, audit.dropped() -> number

	Keys (ctx.data.shared, prefixed with "Moderation/" by the framework):
	  a/<day>/<job8>/<seq>   one chunk: at most audit.chunkSize entries from one server
	  a/<day>/d              that day's directory: the "<job8>/<seq>" suffixes, one append per new chunk
	  a/u/<userId>           the last audit.perTargetMax entries about (or, for bans, by) a user,
	                         entries older than retentionDays dropped on every write
	A read is an update that returns `old` (never nil, which would delete).
]]

local Util = require(script.Parent.Util)

local Audit = {}

local SWEEP_KEY = "sweep"
local SWEEP_BACK_DAYS = 3 -- expired days swept per run (a missed run is caught by the next ones)

local function readKey(shared: any, key: string): (boolean, any)
	return shared.update(key, function(old: any): any
		return old
	end)
end

function Audit.new(o: any): any
	local shared = o.shared
	local cfg = o.cfg
	local now: () -> number = o.now
	local log = o.log
	local job: string = o.job
	local job8 = string.sub(job, 1, 8)

	local self: any = {}
	local queue: { any } = {} -- entries not yet in a chunk
	local index: { [number]: { any } } = {} -- userId -> entries not yet in its a/u key
	local dirs: { [number]: { string } } = {} -- day -> chunk suffixes not yet in its directory
	local chunk: { [number]: { seq: number, count: number } } = {}
	local droppedTotal = 0
	local droppedSinceLog = 0
	local failures = 0
	local nextFlushAt = 0
	local flushing = false
	local counter = 0
	local cache: { [string]: { at: number, entries: { any } } } = {}
	local lastRead: { [any]: number } = {}

	local function retention(): number
		return cfg.audit.retentionDays * 86400
	end

	local function pushIndex(userId: number, entry: any)
		local list = index[userId]
		if list == nil then
			list = {}
			index[userId] = list
		end
		table.insert(list, entry)
		while #list > cfg.audit.perTargetMax do
			table.remove(list, 1)
		end
	end

	function self.add(entry: any): any
		counter += 1
		local t = now()
		entry.id = entry.id or `{job8}-{t}-{counter}`
		entry.at = entry.at or t
		entry.server = job
		entry.placeVersion = o.placeVersion or 0
		if type(entry.privateReason) == "string" then
			entry.privateReason = Util.cutChars(entry.privateReason, cfg.audit.privateReasonMax)
		end
		table.insert(queue, entry)
		while #queue > cfg.audit.bufferMax do
			table.remove(queue, 1)
			droppedTotal += 1
			droppedSinceLog += 1
		end
		if type(entry.target) == "number" then
			pushIndex(entry.target, entry)
		end
		-- M14: a staff member's bans also land in their own index
		if
			entry.byKind == "staff"
			and entry.action == "ban"
			and entry.by ~= entry.target
			and entry.by > 0
		then
			pushIndex(entry.by, entry)
		end
		cache = {}
		return entry
	end

	function self.buffered(): number
		return #queue
	end

	function self.dropped(): number
		return droppedTotal
	end

	local function backoff(): number
		local r = cfg.retry
		return math.min(r.max, r.base * r.factor ^ math.max(0, failures - 1))
	end

	local function outOfTime(deadline: number?): boolean
		return deadline ~= nil and os.clock() > deadline
	end

	-- appends `entries` (all of one day) to this server's chunks; returns what is still unwritten
	local function writeDay(day: number, entries: { any }, deadline: number?): { any }
		local state = chunk[day]
		if state == nil then
			state = { seq = 1, count = 0 }
			chunk[day] = state
		end
		local rest = entries
		while #rest > 0 do
			if outOfTime(deadline) then
				return rest
			end
			local suffix = `{job8}/{state.seq}`
			local wasNew = false
			local taken = 0
			local toWrite = rest
			local ok = shared.update(`a/{day}/{suffix}`, function(old: any): any
				local list = if type(old) == "table" then table.clone(old) else {}
				wasNew = old == nil
				taken = math.max(0, math.min(cfg.audit.chunkSize - #list, #toWrite))
				if taken == 0 then
					return old
				end
				for i = 1, taken do
					table.insert(list, toWrite[i])
				end
				return list
			end)
			if not ok then
				return rest
			end
			if wasNew and taken > 0 then
				dirs[day] = dirs[day] or {}
				table.insert(dirs[day], suffix)
			end
			state.count += taken
			if taken == 0 or state.count >= cfg.audit.chunkSize then
				state.seq += 1
				state.count = 0
			end
			local left = {}
			for i = taken + 1, #rest do
				table.insert(left, rest[i])
			end
			rest = left
		end
		return rest
	end

	local function writeDirs(deadline: number?): boolean
		local allOk = true
		for day, suffixes in dirs do
			if outOfTime(deadline) then
				return false
			end
			local add = suffixes
			local ok = shared.update(`a/{day}/d`, function(old: any): any
				local list = if type(old) == "table" then table.clone(old) else {}
				for _, s in add do
					if table.find(list, s) == nil then
						table.insert(list, s)
					end
				end
				return list
			end)
			if ok then
				dirs[day] = nil
			else
				allOk = false
			end
		end
		return allOk
	end

	local function writeIndex(deadline: number?): boolean
		local allOk = true
		for userId, entries in index do
			if outOfTime(deadline) then
				return false
			end
			local add = entries
			local oldest = now() - retention()
			local max = cfg.audit.perTargetMax
			local ok = shared.update(`a/u/{userId}`, function(old: any): any
				local list = {}
				if type(old) == "table" then
					for _, e in old do
						if type(e) == "table" and type(e.at) == "number" and e.at >= oldest then
							table.insert(list, e)
						end
					end
				end
				for _, e in add do
					table.insert(list, e)
				end
				while #list > max do
					table.remove(list, 1)
				end
				return list
			end)
			if ok then
				index[userId] = nil
			else
				allOk = false
			end
		end
		return allOk
	end

	function self.flush(deadline: number?): boolean
		if droppedSinceLog > 0 then
			log.warn(`audit buffer full: dropped {droppedSinceLog} oldest entries`)
			droppedSinceLog = 0
		end
		local byDay: { [number]: { any } } = {}
		local days: { number } = {}
		for _, e in queue do
			local d = Util.day(e.at)
			if byDay[d] == nil then
				byDay[d] = {}
				table.insert(days, d)
			end
			table.insert(byDay[d], e)
		end
		table.sort(days)
		queue = {}
		local left: { any } = {}
		for _, d in days do
			for _, e in writeDay(d, byDay[d], deadline) do
				table.insert(left, e)
			end
		end
		-- entries added while this flush yielded stay queued after the unwritten ones
		for _, e in queue do
			table.insert(left, e)
		end
		queue = left
		local dirsOk = writeDirs(deadline)
		local indexOk = writeIndex(deadline)
		return #left == 0 and dirsOk and indexOk
	end

	local function hasWork(): boolean
		return #queue > 0 or next(index) ~= nil or next(dirs) ~= nil
	end

	function self.tick()
		local t = now()
		if flushing or t < nextFlushAt or not hasWork() then
			return
		end
		flushing = true
		task.spawn(function()
			local ok, done = pcall(self.flush, nil)
			flushing = false
			if ok and done then
				failures = 0
				nextFlushAt = now() + cfg.audit.flushSeconds
			else
				failures += 1
				nextFlushAt = now() + backoff()
				if not ok then
					log.warn(`audit flush failed: {tostring(done)}`)
				end
			end
		end)
	end

	-- every stored entry of one day (its directory's chunks), then this server's unflushed ones
	local function readDay(day: number): (boolean, { any })
		local okDir, dir = readKey(shared, `a/{day}/d`)
		if not okDir then
			return false, {}
		end
		local out = {}
		local suffixes: { any } = if type(dir) == "table" then table.clone(dir) else {}
		local unlisted: { string } = dirs[day] or {}
		for _, s in unlisted do
			if table.find(suffixes, s) == nil then
				table.insert(suffixes, s)
			end
		end
		for _, s in suffixes do
			local ok, list = readKey(shared, `a/{day}/{s}`)
			if not ok then
				return false, {}
			end
			if type(list) == "table" then
				for _, e in list do
					table.insert(out, e)
				end
			end
		end
		for _, e in queue do
			if Util.day(e.at) == day then
				table.insert(out, e)
			end
		end
		return true, out
	end

	local function readTarget(userId: number): (boolean, { any })
		local ok, list = readKey(shared, `a/u/{userId}`)
		if not ok then
			return false, {}
		end
		local out = if type(list) == "table" then table.clone(list) else {}
		local unflushed: { any } = index[userId] or {}
		for _, e in unflushed do
			table.insert(out, e)
		end
		return true, out
	end

	function self.query(viewer: any?, q: any): (boolean, any)
		local t = now()
		local day = q.day or Util.day(t)
		local key = `{tostring(q.target)}|{day}|{q.limit}`
		local hit = cache[key]
		if hit ~= nil and t - hit.at < cfg.audit.readCacheSeconds then
			return true, table.clone(hit.entries)
		end
		if viewer ~= nil then
			local last = lastRead[viewer]
			if last ~= nil and t - last < cfg.audit.readSecondsPerStaff then
				return false, "rate_limited"
			end
			lastRead[viewer] = t
		end
		local ok, entries
		if q.target ~= nil then
			ok, entries = readTarget(q.target)
		else
			ok, entries = readDay(day)
		end
		if not ok then
			return false, "failed"
		end
		local seen: { [string]: boolean } = {}
		local unique = {}
		for _, e in entries do
			if type(e) == "table" and type(e.id) == "string" and not seen[e.id] then
				seen[e.id] = true
				table.insert(unique, e)
			end
		end
		table.sort(unique, function(a: any, b: any): boolean
			if a.at ~= b.at then
				return a.at > b.at
			end
			return a.id > b.id
		end)
		local out = {}
		for i = 1, math.min(q.limit, #unique) do
			table.insert(out, table.freeze(table.clone(unique[i])))
		end
		cache[key] = { at = t, entries = out }
		return true, table.clone(out)
	end

	-- the "sweep" lease in the pending sorted map: one server sweeps at a time
	local function takeLease(seconds: number): boolean
		local t = now()
		local ok, new = o.map.update(SWEEP_KEY, function(old: any): any
			if type(old) == "table" and old.owner ~= job and (old.leaseUntil or 0) > t then
				return nil -- held by another server: cancel
			end
			return { owner = job, leaseUntil = t + seconds }, t
		end, math.max(1, math.ceil(seconds)))
		return ok == true and type(new) == "table" and new.owner == job
	end

	function self.sweep(leaseSeconds: number): boolean
		if not takeLease(leaseSeconds) then
			return false
		end
		local today = Util.day(now())
		for k = 1, SWEEP_BACK_DAYS do
			local day = today - cfg.audit.retentionDays - k
			local ok, dir = readKey(shared, `a/{day}/d`)
			if ok and type(dir) == "table" then
				local allGone = true
				for _, s in dir do
					local okDel = shared.update(`a/{day}/{s}`, function(_old: any): any
						return nil
					end)
					if not okDel then
						allGone = false
					end
				end
				if allGone then
					shared.update(`a/{day}/d`, function(_old: any): any
						return nil
					end)
				end
			end
		end
		return true
	end

	return self
end

return Audit
