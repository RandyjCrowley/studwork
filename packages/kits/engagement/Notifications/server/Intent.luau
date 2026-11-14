--!strict
-- Durable recipient fences. Sending is NOT a lease: another process never takes it over.
local Ledger = require(script.Parent.Ledger)
local Intent = {}
local function normalize(raw: any): any
	return {
		intents = if type(raw) == "table" and type(raw.intents) == "table"
			then table.clone(raw.intents)
			else {},
		limits = Ledger.normalize(if type(raw) == "table" then raw.limits else nil),
	}
end
function Intent.new(ctx: any, cap: number, rules: any, confirmed: (number, any) -> boolean): any
	local self = {}
	local function key(id: number): string
		return "n/" .. string.format("%d", id)
	end
	function self.acquire(id: number, value: any, token: string, tpl: any): (boolean, string?, number?)
		local ok, raw = ctx.data.shared.get(key(id))
		if not ok then
			return false, "store_busy", nil
		end
		local observedAt = ctx.now()
		local prunable = {}
		for generation, entry in normalize(raw).intents do
			if ctx.now() > entry.staleAt and confirmed(id, entry) then
				prunable[generation] = entry.token
			end
		end
		local created = false
		local reason: string? = "store_busy"
		local nextAt: number? = nil
		local written, result = ctx.data.shared.update(key(id), function(old: any): any
			local record = normalize(old)
			for acceptedToken, acceptedAt in record.limits.a do
				if acceptedAt < ctx.now() - 2 * Ledger.DAY then
					record.limits.a[acceptedToken] = nil
				end
			end
			for generation, expected in prunable do
				local item = record.intents[generation]
				if item and item.token == expected and ctx.now() > item.staleAt then
					record.intents[generation] = nil
				end
			end
			local previous = record.intents[value.generation]
			if previous and previous.state ~= "retryable" then
				reason = "fenced"
				return record
			end
			-- Limits include uncertain requests conservatively until their deadline; accepted facts persist.
			local facts = Ledger.normalize(record.limits)
			local count = 0
			for _, item in record.intents do
				count += 1
				if item.state == "sending" and not item.notAccepted then
					facts = Ledger.commit(facts, nil, item.templateKey, item.at)
				end
			end
			local localRules = table.clone(rules)
			localRules.cooldownSeconds = tpl.cooldownHours * 3600
			local allowed, at, why = Ledger.check(facts, tpl.key, localRules, ctx.now(), "")
			if not allowed then
				reason, nextAt = why, at
				return record
			end
			if previous == nil and count >= cap + 1 then
				reason = "too_many"
				return record
			end
			record.intents[value.generation] = {
				generation = value.generation,
				token = token,
				state = "sending",
				at = observedAt,
				staleAt = value.staleAt,
				templateKey = tpl.key,
				key = value.key,
				direct = value.direct,
			}
			created = true
			reason = nil
			return record
		end)
		-- Reconcile an ambiguous write only for this process's freshly created token. Never adopt an existing fence.
		if not written and created then
			written, result = ctx.data.shared.get(key(id))
		end
		local item = if written
				and type(result) == "table"
				and type(result.intents) == "table"
			then result.intents[value.generation]
			else nil
		return created and item ~= nil and item.token == token and item.state == "sending", reason, nextAt
	end
	function self.record(
		id: number,
		value: any,
		token: string,
		state: string,
		acceptedAt: number?,
		notAccepted: boolean?
	): boolean
		local ok, result = ctx.data.shared.update(key(id), function(raw: any): any
			local record = normalize(raw)
			local old = record.intents[value.generation]
			if
				acceptedAt ~= nil
				and record.limits.a[token] == nil
				and ((old ~= nil and old.token == token) or (old == nil and ctx.now() > value.staleAt))
			then
				record.limits = Ledger.commit(record.limits, nil, value.k, acceptedAt)
				record.limits.a[token] = acceptedAt
			end
			if old == nil or old.token ~= token then
				return record
			end
			if old.state == "sent" then
				return record
			end
			local nextItem = table.clone(old)
			nextItem.state = state
			if notAccepted then
				nextItem.notAccepted = true
			end
			if acceptedAt ~= nil then
				nextItem.acceptedAt = acceptedAt
			end
			record.intents[value.generation] = nextItem
			return record
		end)
		local item = if ok
				and type(result) == "table"
				and type(result.intents) == "table"
			then result.intents[value.generation]
			else nil
		if not ok then
			return false
		end
		if acceptedAt ~= nil and result.limits.a[token] ~= nil then
			return true
		end
		if item == nil and ctx.now() > value.staleAt then
			return true
		end
		return item ~= nil and item.token == token and (item.state == state or item.state == "sent")
	end
	return self
end
return Intent
