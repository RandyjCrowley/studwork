--!strict
-- Seven protected MemoryStore operation tickets precede polling. Durable sending intents
-- never permit takeover: ambiguous delivery prefers loss over a duplicate.
local Ledger = require(script.Parent.Ledger)
local Intent = require(script.Parent.Intent)
local Quiet = require(script.Parent.Quiet)
local Sender = require(script.Parent.Sender)
local Templates = require(script.Parent.Templates)
local Engine = {}
local serial = 0
local function equal(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not equal(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end
local function storeReason(reason: any): string
	return if reason == "memory_budget" or reason == "memory_full" then "memory_budget" else "store_busy"
end
function Engine.new(ctx: any, templates: any, opts: any): any
	local cfg, jobId = ctx.config, opts.jobId
	local staleSeconds, shards = cfg.schedule.staleAfterHours * 3600, cfg.schedule.shards
	local self: any = {}
	local hold = 0
	for _, tpl in templates do
		hold = math.max(hold, tpl.cooldownHours * 3600)
	end
	local rules = {
		perDay = cfg.limits.perPlayerPerDay,
		minGapSeconds = cfg.limits.minGapHours * 3600,
		cooldownSeconds = 0,
	}
	local function unique(): string
		serial += 1
		return `{jobId}:{serial}`
	end
	local function map(kind: string, id: number, ticket: any?): any
		local name = `{kind}/{id % shards}`
		return if ticket then ticket.sortedMap(name) else ctx.data.sortedMap(name)
	end
	local function dueKey(id: number, key: string): string
		return `{id}/{key}`
	end
	local function expiry(at: number): number
		return math.clamp(math.ceil(at + staleSeconds - ctx.now()), 60, Ledger.MAX_EXPIRY)
	end
	local logged = {}
	local function logOnce(key: string, message: string)
		if not logged[key] then
			logged[key] = true
			ctx.log.info(message)
		end
	end
	function self.enabled(): boolean
		if cfg.flag == nil then
			return true
		end
		local ok, on = pcall(ctx.flags.isOn, cfg.flag)
		if not ok then
			logOnce("flag", `flag '{cfg.flag}' is not declared in GameConfig.flags: the module stays off`)
		end
		return ok and on == true
	end
	local window, used = -math.huge, 0
	local function takeBudget(): boolean
		local now = ctx.now()
		if now - window >= 60 then
			window, used = now, 0
		end
		if used >= cfg.limits.perServerPerMinute then
			return false
		end
		used += 1
		return true
	end
	local function offsetFor(id: number, supplied: any, ledger: any): number
		local known = if supplied ~= nil then supplied else opts.offsetOf(id)
		return Quiet.offset(if known == nil then ledger else known, cfg.quiet.defaultUtcOffsetHours)
	end
	local function quiet(now: number, offset: number): boolean
		return Quiet.inQuiet(now, offset, cfg.quiet.startHour, cfg.quiet.endHour)
	end
	local function preflight(costs: { number }): any
		local tickets: { any } = {}
		for _, cost in costs do
			local ticket = ctx.data.memoryBudget.reserve(cost)
			if ticket == nil then
				for _, held in tickets do
					held.release()
				end
				return nil
			end
			table.insert(tickets, ticket)
		end
		return tickets
	end
	local function free(tickets: any)
		for _, ticket in tickets do
			ticket.release()
		end
	end
	local function ledgerUpdate(
		id: number,
		at: number?,
		fn: any,
		readTicket: any?,
		writeTicket: any?,
		exists: boolean?
	): (boolean, any)
		local key = tostring(id)
		local ok, got = map("ledger", id, readTicket).get(key)
		if not ok then
			return false, storeReason(got)
		end
		if exists and type(got) ~= "table" then
			return true, nil
		end
		local ttl = Ledger.expiry(Ledger.normalize(got), at, ctx.now(), staleSeconds, hold)
		local info, short = nil, false
		local wrote, result = map("ledger", id, writeTicket).update(key, function(old: any): any
			info, short = nil, false
			if exists and type(old) ~= "table" then
				return nil
			end
			local e = Ledger.normalize(old)
			for token, acceptedAt in e.a do
				if acceptedAt < ctx.now() - 2 * Ledger.DAY then
					e.a[token] = nil
				end
			end
			if Ledger.expiry(e, at, ctx.now(), staleSeconds, hold) > ttl then
				short = true
				return nil
			end
			local new, extra = fn(e, ctx.now())
			info = extra
			local offset = opts.offsetOf(id)
			if new and offset ~= nil then
				new.o = offset
			end
			return new
		end, ttl)
		if not wrote or short then
			return false, storeReason(result)
		end
		return true, info
	end
	local function matches(old: any, value: any): boolean
		if type(value) == "table" and type(value.generation) == "string" then
			return type(old) == "table" and not old.terminal and old.generation == value.generation
		end
		return equal(old, value)
	end
	local function retire(id: number, key: string, value: any, ticket: any?): boolean
		local now = ctx.now()
		local ok = map("due", id, ticket).update(dueKey(id, key), function(old: any): any
			if old == nil or not matches(old, value) then
				return nil
			end
			return {
				terminal = true,
				generation = if type(value) == "table" then value.generation else nil,
				retiredAt = now,
			},
				now + 60
		end, 60)
		return ok == true
	end
	local function move(id: number, key: string, value: any, at: number, n: number?, ticket: any?): boolean
		if at > value.staleAt then
			return retire(id, key, value, ticket)
		end
		local ok = map("due", id, ticket).update(dueKey(id, key), function(old: any): any
			if not matches(old, value) or old.c ~= jobId then
				return nil
			end
			local out = table.clone(old)
			out.c = nil
			if n then
				out.n = n
			end
			return out, at
		end, expiry(value.at))
		return ok == true
	end
	local intent = Intent.new(ctx, cfg.schedule.maxPerPlayer, rules, function(id: number, item: any): boolean
		if item.direct then
			return true
		end
		local ok, raw = map("due", id).get(dueKey(id, item.key))
		return ok
			and (
				raw == nil
				or type(raw) == "table" and (raw.terminal == true or raw.generation ~= item.generation)
			)
	end)
	function self.secretProblem(): string?
		if ctx.openCloud.available(cfg.secret) then
			return nil
		end
		local _, _, reason =
			ctx.openCloud.request({ secret = cfg.secret, method = "POST", path = "users/0/notifications" })
		logOnce(
			"secret",
			`Notifications: secret '{cfg.secret}' is unavailable ({tostring(reason)}); see Setup`
		)
		return if reason == "not_allowed" then "not_allowed" else "no_secret"
	end
	local function blocked(id: number, tpl: any): string?
		if not self.enabled() then
			return "disabled"
		end
		if tpl.placeholder then
			logOnce(
				"placeholder:" .. tpl.key,
				`template '{tpl.key}' has messageId = "": limits and scheduling run, nothing is sent`
			)
			return "placeholder"
		end
		if ctx.isStudio and not cfg.sendInStudio then
			ctx.log.info(`would send {tpl.key} to {id}`)
			return "studio"
		end
		return self.secretProblem()
	end
	local function reserveRecipient(
		id: number,
		tpl: any,
		value: any,
		tickets: any
	): (boolean, string?, number?)
		local ok, info = ledgerUpdate(id, nil, function(e: any, now: number): any
			local offset = offsetFor(id, value.o, e.o)
			if quiet(now, offset) then
				return nil,
					{
						reason = "quiet",
						nextAt = Quiet.nextOpen(now, offset, cfg.quiet.startHour, cfg.quiet.endHour),
					}
			end
			local localRules = table.clone(rules)
			localRules.cooldownSeconds = tpl.cooldownHours * 3600
			local allowed, at, why = Ledger.check(e, tpl.key, localRules, now, jobId)
			if not allowed then
				return nil, { reason = why, nextAt = at }
			end
			return Ledger.reserve(e, jobId, now, cfg.schedule.leaseSeconds), nil
		end, tickets[3], tickets[4])
		if not ok then
			return false, info, nil
		end
		if info then
			return false, info.reason, info.nextAt
		end
		return true, nil, nil
	end
	local records = {}
	-- This queue only records a prior result. It never enters the issuance path.
	local function complete(work: any, readTicket: any, writeTicket: any, terminalTicket: any): boolean
		local id, value, tpl = work.id, work.value, work.tpl
		if work.nextAt == nil then
			work.n = (value.n or 0) + (if work.outcome == "retry" then 1 else 0)
			work.nextAt = ctx.now() + Sender.backoff(cfg.retry, math.max(work.n, 1))
		end
		local exhausted = work.n >= cfg.retry.attempts
			or work.nextAt > value.staleAt
			or ctx.now() > value.staleAt
		local state = if work.outcome == "sent"
			then "sent"
			else if not exhausted
					and (work.outcome == "retry" or work.outcome == "budget" or work.outcome == "unavailable")
				then "retryable"
				else "sending"
		if not intent.record(id, value, work.token, state, work.acceptedAt, work.outcome == "refused") then
			return false
		end
		local accepted = work.outcome == "sent"
		local ok = ledgerUpdate(id, nil, function(e: any): any
			local matchingGeneration = e.qg[value.key] == value.generation
			if accepted and e.a[work.token] == nil then
				e = Ledger.commit(e, nil, tpl.key, work.acceptedAt)
				e.a[work.token] = work.acceptedAt
			else
				e = Ledger.release(e, jobId, nil, false)
			end
			if matchingGeneration and (accepted or state ~= "retryable") then
				e.q[value.key], e.qg[value.key] = nil, nil
			end
			return e, nil
		end, readTicket, writeTicket)
		if not ok then
			return false
		end
		local done = true
		if not value.direct then
			if state == "retryable" then
				local n = (value.n or 0) + (if work.outcome == "retry" then 1 else 0)
				local at = work.nextAt
				done = if n >= cfg.retry.attempts
					then retire(id, value.key, value, terminalTicket)
					else move(id, value.key, value, at, n, terminalTicket)
			else
				done = retire(id, value.key, value, terminalTicket)
			end
		elseif state == "retryable" then
			local at = work.nextAt
			if at <= value.staleAt then
				local queued = table.clone(value)
				queued.direct, queued.n = nil, 1
				done = map("due", id, terminalTicket).update(dueKey(id, value.key), function(old: any): any
					if old ~= nil and not matches(old, value) then
						return nil
					end
					return queued, at
				end, expiry(value.at)) == true
			end
		end
		if done and not work.signaled then
			work.signaled = true
			if accepted then
				opts.onSent(id, tpl.key)
			elseif state ~= "retryable" then
				opts.onFailed(id, tpl.key, if work.outcome == "refused" then "refused" else "failed")
			end
		end
		return done
	end
	local function issue(id: number, tpl: any, value: any, tickets: any): (boolean, string?)
		local reserved, why, at = reserveRecipient(id, tpl, value, tickets)
		if not reserved then
			if at and not value.direct then
				move(id, value.key, value, at, nil, tickets[7])
			end
			return false, why
		end
		local prepared = {
			secret = cfg.secret,
			method = "POST",
			path = `users/{id}/notifications`,
			body = Templates.body(tpl, value.p or {}, ctx.env.universeId()),
		}
		local problem = self.secretProblem() -- initialize helper/secret BEFORE the final fence
		if problem then
			return false, problem
		end
		if not takeBudget() then
			return false, "server_budget"
		end
		local token = unique()
		local won, reason, nextAt = intent.acquire(id, value, token, tpl)
		if not won then
			used -= 1
			if reason == "fenced" and not value.direct then
				retire(id, value.key, value, tickets[7])
			elseif nextAt and not value.direct then
				move(id, value.key, value, nextAt, nil, tickets[7])
			end
			return false, reason
		end
		-- Fresh after the LAST yield, including durable win/reconciliation. The successful warmed
		-- public wrapper enters RequestAsync directly. No kit-side yielding prerequisite remains.
		if ctx.now() > value.staleAt then
			used -= 1
			if not value.direct then
				retire(id, value.key, value, tickets[7])
			end
			return false, "stale"
		end
		local ok, status, detail = ctx.openCloud.request(prepared)
		local outcome = Sender.classify(ok, status, detail)
		if outcome == "budget" or outcome == "unavailable" then
			used = math.max(used - 1, 0)
		end
		local work = {
			id = id,
			tpl = tpl,
			value = value,
			token = token,
			outcome = outcome,
			acceptedAt = if outcome == "sent" then ctx.now() else nil,
		}
		records[token] = work
		if complete(work, tickets[5], tickets[6], tickets[7]) then
			records[token] = nil
		end
		if outcome == "sent" then
			return true, nil
		end
		if outcome == "retry" then
			return true, "queued"
		end
		return false,
			if outcome == "refused"
				then "refused"
				else if outcome == "budget" then "server_budget" else detail or "failed"
	end
	function self.schedule(
		id: number,
		tpl: any,
		at: number,
		params: any,
		key: string?,
		offset: number?
	): (boolean, string?)
		if not self.enabled() then
			return false, "disabled"
		end
		local now = ctx.now()
		if at > now + cfg.schedule.maxAheadHours * 3600 then
			return false, "too_far"
		end
		at = math.max(at, now)
		local generation, scheduleKey = unique(), key or tpl.key
		local observedOk, observed = map("due", id).get(dueKey(id, scheduleKey))
		if not observedOk then
			return false, storeReason(observed)
		end
		local ledgerOffset
		local ok, info = ledgerUpdate(id, at, function(e: any, t: number): any
			ledgerOffset = e.o
			local new, why = Ledger.schedule(e, scheduleKey, at, t, cfg.schedule.maxPerPlayer, staleSeconds)
			if not new then
				return nil, why
			end
			new.qg[scheduleKey] = generation
			return new, nil
		end)
		if not ok or info then
			return false, info
		end
		local value = {
			k = tpl.key,
			key = scheduleKey,
			generation = generation,
			at = at,
			staleAt = at + staleSeconds,
			p = if next(params) then params else nil,
			o = if offset ~= nil then offset else opts.offsetOf(id) or ledgerOffset,
		}
		local wrote, reason = map("due", id).update(dueKey(id, scheduleKey), function(old: any): any
			local sameObserved = equal(old, observed)
				or type(old) == "table"
					and type(observed) == "table"
					and type(observed.generation) == "string"
					and old.generation == observed.generation
			if not sameObserved and not (type(old) == "table" and old.generation == generation) then
				return nil
			end
			return value, at
		end, expiry(at))
		if wrote and (type(reason) ~= "table" or reason.generation ~= generation) then
			wrote, reason = false, "conflict"
		end
		if not wrote then
			ledgerUpdate(id, nil, function(e: any): any
				if e.qg[scheduleKey] == generation then
					e.q[scheduleKey], e.qg[scheduleKey] = nil, nil
				end
				return e, nil
			end)
		end
		return wrote == true, if wrote then nil else storeReason(reason)
	end
	function self.send(id: number, tpl: any, params: any, key: string?): (boolean, string?)
		if tpl.placeholder and self.enabled() then
			local read, raw = map("ledger", id).get(tostring(id))
			if read then
				local localRules = table.clone(rules)
				localRules.cooldownSeconds = tpl.cooldownHours * 3600
				local allowed, _, why =
					Ledger.check(Ledger.normalize(raw), tpl.key, localRules, ctx.now(), jobId)
				if not allowed then
					return false, why
				end
			end
		end
		local problem = blocked(id, tpl)
		if problem then
			return false, problem
		end
		local now = ctx.now()
		local value = {
			k = tpl.key,
			key = key or tpl.key,
			generation = unique(),
			at = now,
			staleAt = now + staleSeconds,
			p = params,
			direct = true,
		}
		if opts.offsetOf(id) ~= nil and quiet(now, offsetFor(id, nil, nil)) then
			local ok, why = self.schedule(
				id,
				tpl,
				Quiet.nextOpen(now, offsetFor(id, nil, nil), cfg.quiet.startHour, cfg.quiet.endHour),
				params,
				value.key,
				nil
			)
			return ok, if ok then "scheduled" else why
		end
		local tickets = preflight({ 1, 1, 1, 2, 1, 2, 2 })
		if not tickets then
			return false, "memory_budget"
		end
		local ran, ok, reason = pcall(issue, id, tpl, value, tickets)
		free(tickets)
		if not ran then
			ctx.log.warn(`send error: {tostring(ok)}`)
			return false, "store_busy"
		end
		if reason == "quiet" then
			local read, raw = map("ledger", id).get(tostring(id))
			if not read then
				return false, "store_busy"
			end
			local at = Quiet.nextOpen(
				ctx.now(),
				offsetFor(id, nil, if type(raw) == "table" then raw.o else nil),
				cfg.quiet.startHour,
				cfg.quiet.endHour
			)
			local queued, why = self.schedule(id, tpl, at, params, value.key, nil)
			return queued, if queued then "scheduled" else why
		end
		return ok, reason
	end
	function self.cancel(id: number, key: string): boolean
		local ok, value = map("due", id).get(dueKey(id, key))
		if not ok or value == nil or type(value) == "table" and value.terminal then
			return false
		end
		if not retire(id, key, value, nil) then
			return false
		end
		return ledgerUpdate(id, nil, function(e: any): any
			if type(value) == "table" and e.qg[key] == value.generation then
				e.q[key], e.qg[key] = nil, nil
			end
			return e, nil
		end) == true
	end
	function self.cancelWhere(id: number, predicate: any): number
		local ok, raw = map("ledger", id).get(tostring(id))
		if not ok or type(raw) ~= "table" then
			return 0
		end
		local count = 0
		for key in raw.q or {} do
			local read, value = map("due", id).get(dueKey(id, key))
			if
				read
				and type(value) == "table"
				and not value.terminal
				and type(value.k) == "string"
				and predicate(value.k)
				and self.cancel(id, key)
			then
				count += 1
			end
		end
		return count
	end
	function self.noteOffset(id: number, hours: number)
		ledgerUpdate(id, nil, function(e: any): any
			e.o = hours
			return e, nil
		end, nil, nil, true)
	end
	local function cleanup(id: number, key: string, value: any, tickets: any)
		local ok = ledgerUpdate(id, nil, function(e: any): any
			-- An unversioned row cannot own a ledger slot: another legacy producer may have
			-- replaced it since range(). Leave that bounded slot to normal stale pruning.
			if
				type(value) == "table"
				and type(value.generation) == "string"
				and e.qg[key] == value.generation
			then
				e.q[key], e.qg[key] = nil, nil
			end
			return Ledger.release(e, jobId, nil, false), nil
		end, tickets[5], tickets[6])
		if ok then
			retire(id, key, value, tickets[7])
		end
	end
	-- Only the never-attempted v1.8 schedule shape is eligible. A claim (c), retry (n),
	-- or unknown field cannot prove that an earlier transport was not accepted.
	local function legacySchedule(value: any): boolean
		if type(value) ~= "table" then
			return false
		end
		for field in value do
			if field ~= "k" and field ~= "at" and field ~= "p" and field ~= "o" then
				return false
			end
		end
		return value.p == nil or type(value.p) == "table"
	end
	local function adoptLedger(id: number, value: any): boolean
		-- Adoption alone needs another protected read/update pair. Never borrow issuance or
		-- post-POST completion tickets: ordinary modern schedules keep their nominal cost.
		local held = preflight({ 1, 2 })
		if held == nil then
			return false
		end
		local ran, ok, why = pcall(ledgerUpdate, id, value.at, function(e: any): any
			if e.qg[value.key] == value.generation then
				return e, nil
			end
			if e.qg[value.key] ~= nil or e.q[value.key] ~= value.at then
				return nil, "conflict"
			end
			e.qg[value.key] = value.generation
			return e, nil
		end, held[1], held[2])
		free(held)
		return ran and ok and why == nil
	end
	local function process(row: any, tickets: any)
		local idText, key = string.match(tostring(row.key), "^(%d+)/(.+)$")
		if not idText or not key then
			return
		end
		local id, value = tonumber(idText) :: number, row.value
		if type(value) == "table" and value.terminal then
			return
		end
		local legacy = legacySchedule(value)
		local staleAt = if legacy and type(value.at) == "number"
			then value.at + staleSeconds
			else if type(value) == "table" then value.staleAt else nil
		if
			type(value) ~= "table"
			or type(value.at) ~= "number"
			or value.at ~= value.at
			or math.abs(value.at) == math.huge
			or type(value.k) ~= "string"
			or (not legacy and (type(value.generation) ~= "string" or value.generation == ""))
			or type(staleAt) ~= "number"
			or staleAt ~= staleAt
			or math.abs(staleAt) == math.huge
			or staleAt < value.at
			or ctx.now() > staleAt
			or templates[value.k] == nil
		then
			cleanup(id, key, value, tickets)
			return
		end
		local observed = value
		value = table.clone(value)
		value.key = key
		if legacy then
			value.generation, value.staleAt = unique(), staleAt
		end
		local won = false
		local claimed, current = map("due", id, tickets[2]).update(
			row.key,
			function(old: any, sortKey: any): any
				won = false
				local same = if legacy
					then equal(old, observed) and sortKey == row.sortKey
					else matches(old, value)
				if not same or type(sortKey) ~= "number" or sortKey > ctx.now() then
					return nil
				end
				local out = table.clone(old)
				if legacy then
					out.generation, out.staleAt, out.legacy = value.generation, value.staleAt, true
				end
				out.c = jobId
				won = true
				return out, ctx.now() + cfg.schedule.leaseSeconds
			end,
			expiry(value.at)
		)
		if not claimed or not won then
			return
		end
		if type(current) ~= "table" or current.generation ~= value.generation then
			return
		end
		value = table.clone(current)
		value.key = key
		if value.legacy and not adoptLedger(id, value) then
			return -- generation is durable; a later claim resumes bookkeeping without a new identity
		end
		local tpl = templates[value.k]
		local params = Templates.checkParams(tpl, value.p or {})
		if params == nil then
			cleanup(id, key, value, tickets)
			return
		end
		value.p = params
		local problem = blocked(id, tpl)
		if problem then
			if problem == "placeholder" or problem == "studio" then
				cleanup(id, key, value, tickets)
			else
				move(id, key, value, ctx.now() + cfg.retry.max, nil, tickets[7])
			end
			return
		end
		issue(id, tpl, value, tickets)
	end
	local cursor, polling = 0, false
	function self.startCursor(n: number)
		cursor = n % shards
	end
	function self.poll()
		if polling or not self.enabled() then
			return
		end
		polling = true
		local ok, err = pcall(function(): any
			for token, work in records do
				local held = preflight({ 1, 2, 2 })
				if not held then
					return
				end
				local ran, done = pcall(complete, work, held[1], held[2], held[3])
				free(held)
				if not ran then
					error(done, 0)
				end
				if done then
					records[token] = nil
				end
			end
			local shard = cursor
			cursor = (cursor + 1) % shards
			for _ = 1, cfg.schedule.batch do
				-- Nominal one-row 12 units; the last 5 are untouched until after POST.
				local tickets = preflight({ 2, 2, 1, 2, 1, 2, 2 })
				if not tickets then
					return
				end
				local read, rows = map("due", shard, tickets[1]).range(
					"asc",
					1,
					nil,
					{ sortKey = math.floor(ctx.now()) + 1 }
				)
				local ran, failure = true, nil
				if read and #rows > 0 then
					ran, failure = pcall(process :: any, rows[1], tickets)
				end
				free(tickets)
				if not ran then
					error(failure, 0)
				end
				if not read or #rows == 0 then
					return
				end
			end
			return nil
		end)
		polling = false
		if not ok then
			ctx.log.warn(`due poll error: {tostring(err)}`)
		end
	end
	function self.pollInterval(): number
		local census = ctx.data.census()
		return if census
				and type(census.servers) == "number"
				and census.servers > 0
			then math.max(
				cfg.schedule.pollSeconds,
				60 * census.servers / (shards * cfg.schedule.pollsPerShardPerMinute)
			)
			else cfg.schedule.pollSeconds
	end
	return self
end
return Engine
