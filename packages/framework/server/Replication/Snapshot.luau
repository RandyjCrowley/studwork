--!strict
--[[
	Pure helpers for Replication (zero dependencies, tested under Lune).

	Snapshot.copy(value) -> wire-safe deep copy
		Data mutates PlayerData IN PLACE, while charm-sync diffs by reference (`old == new` means
		"unchanged"). So every DataChanged we hand charm-sync a FRESH deep copy; the previous copy
		stays untouched as its "last synced" value and the diff walks both trees.
		The copy is also sanitised for RemoteEvent serialisation:
		  * numbers: NaN / +-inf -> 0
		  * keys: only string keys, or a dense 1..n array; other numeric keys become strings,
		    mixed tables keep only string keys (numeric ones are stringified)
		  * values: only boolean / number / string / table survive (functions, Instances,
		    userdata, Vector3 etc. are dropped - PlayerData never holds them)
		  * depth capped at MAX_DEPTH (cycles cannot blow the stack)

	Snapshot.build(data, extra, shared, opts?) -> ReplicatedState-shaped table (already sanitised).
]]

local MAX_DEPTH = 16

local Snapshot = {}

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

local function isDenseArray(t: { [any]: any }): boolean
	local n = #t
	if n == 0 then
		return false
	end
	local count = 0
	for _ in t do
		count += 1
	end
	return count == n
end

local function copyValue(value: any, depth: number): any
	local kind = type(value)
	if kind == "number" then
		return if isFinite(value) then value else 0
	elseif kind == "string" or kind == "boolean" then
		return value
	elseif kind ~= "table" or depth > MAX_DEPTH then
		return nil
	end
	if isDenseArray(value) then
		local list: { any } = {}
		local complete = true
		for index, item in ipairs(value) do
			local copied = copyValue(item, depth + 1)
			if copied == nil then
				-- a hole would turn the array sparse; fall back to string keys below
				complete = false
				break
			end
			list[index] = copied
		end
		if complete then
			return list
		end
	end
	local out: { [string]: any } = {}
	for key, item in value do
		local keyType = type(key)
		local wireKey: string? = nil
		if keyType == "string" then
			wireKey = key
		elseif keyType == "number" and isFinite(key) then
			wireKey = tostring(key)
		end
		if wireKey ~= nil then
			local copied = copyValue(item, depth + 1)
			if copied ~= nil then
				out[wireKey] = copied
			end
		end
	end
	return out
end

function Snapshot.copy(value: any): any
	return copyValue(value, 1)
end

--[[
	Snapshot.copyShared(view, prevView, prevCopy) (v1.3.0, benchmark fix): the
	same wire-safe copy, for FROZEN read views (Data.view). A frozen table cannot change, so any
	subtree of `view` that is the very same table as in `prevView` (the view the last copy was made
	from) reuses prevCopy's subtree: views share every unchanged subtree with the last view
	(Freeze.freezeShared), so only the replaced tables are copied and charm-sync's diff skips the
	rest by reference. Non-frozen tables are copied as Snapshot.copy does.
]]
local function copySharedValue(value: any, depth: number, prevView: any, prevCopy: any): any
	if type(value) ~= "table" or not table.isfrozen(value) or depth > MAX_DEPTH then
		return copyValue(value, depth)
	end
	if value == prevView and prevCopy ~= nil then
		return prevCopy
	end
	local pv = if type(prevView) == "table" and type(prevCopy) == "table" then prevView else nil
	if isDenseArray(value) then
		local list: { any } = {}
		local complete = true
		for index, item in ipairs(value) do
			local copied = copySharedValue(
				item,
				depth + 1,
				if pv then pv[index] else nil,
				if pv then prevCopy[index] else nil
			)
			if copied == nil then
				complete = false
				break
			end
			list[index] = copied
		end
		if complete then
			return list
		end
	end
	local out: { [string]: any } = {}
	for key, item in value do
		local keyType = type(key)
		local wireKey: string? = nil
		if keyType == "string" then
			wireKey = key
		elseif keyType == "number" and isFinite(key) then
			wireKey = tostring(key)
		end
		if wireKey ~= nil then
			local copied = copySharedValue(
				item,
				depth + 1,
				if pv then pv[key] else nil,
				if pv then prevCopy[wireKey] else nil
			)
			if copied ~= nil then
				out[wireKey] = copied
			end
		end
	end
	return out
end

function Snapshot.copyShared(view: any, prevView: any, prevCopy: any): any
	return copySharedValue(view, 1, prevView, prevCopy)
end

-- A committed section is already immutable. Validate the wire representation, cloning lazily
-- only when a key/value actually needs sanitization. Mutable descendants are still copied;
-- even a shallow-frozen caller table can never expose a mutable wire subtree through this path.
local function copyCommittedValue(value: any, depth: number, previous: any, previousCopy: any): any
	local kind = type(value)
	if kind == "number" then
		return if isFinite(value) then value else 0
	end
	if kind == "string" or kind == "boolean" then
		return value
	end
	if kind ~= "table" or depth > MAX_DEPTH then
		return nil
	end
	if not table.isfrozen(value) or getmetatable(value) ~= nil then
		return copyValue(value, depth)
	end
	if value == previous and previousCopy ~= nil then
		return previousCopy
	end
	local dense = isDenseArray(value)
	local output: any = value
	local owned = false
	for key, item in value do
		local keyType = type(key)
		local wireKey: any = if keyType == "string"
			then key
			elseif keyType == "number" and isFinite(key) then (if dense then key else tostring(key))
			else nil
		local copied = copyCommittedValue(
			item,
			depth + 1,
			if type(previous) == "table" then previous[key] else nil,
			if type(previousCopy) == "table" then previousCopy[wireKey or key] else nil
		)
		-- A hole in a dense array must use the original string-key fallback semantics.
		if dense and copied == nil then
			return copyValue(value, depth)
		end
		if wireKey ~= key or copied ~= item or wireKey == nil then
			if not owned then
				output = table.clone(value)
				owned = true
			end
			output[key] = nil
		end
		if owned and wireKey ~= nil then
			output[wireKey] = copied
		end
	end
	return output
end
function Snapshot.copyCommitted(value: any, previous: any?, previousCopy: any?): any
	return copyCommittedValue(value, 1, previous, previousCopy)
end

local function bool(value: any, default: boolean): boolean
	if type(value) == "boolean" then
		return value
	end
	return default
end

local function num(value: any, default: number): number
	if type(value) == "number" and isFinite(value) then
		return value
	end
	return default
end

-- extra: per-player keys from Replication.set; shared: keys from Replication.setAll.
-- Per-player values win over shared ones for the same key.
-- opts (M2, both optional):
--   dataCopy  = an already sanitised data copy (SectionCache.build) used instead of copying `data`
--   sanitized = true when table values in extra/shared were already passed through Snapshot.copy
--               (Replication copies them once in set/setAll), so they are reused by reference
export type BuildOptions = { dataCopy: any?, sanitized: boolean? }

function Snapshot.build(
	data: any,
	extra: { [string]: any }?,
	shared: { [string]: any }?,
	opts: BuildOptions?
): { [string]: any }
	local e: { [string]: any } = extra or {}
	local s: { [string]: any } = shared or {}
	local function pick(key: string): any
		local v = e[key]
		if v == nil then
			v = s[key]
		end
		return v
	end
	local o: BuildOptions = opts or {}
	local function tableOf(value: any): any
		if type(value) ~= "table" then
			return nil
		end
		return if o.sanitized then value else Snapshot.copy(value)
	end
	local dataCopy = nil
	if data ~= nil then
		dataCopy = if o.dataCopy ~= nil then o.dataCopy else Snapshot.copy(data)
	end
	return {
		loaded = data ~= nil,
		data = dataCopy,
		ratePerSec = num(pick("ratePerSec"), 0),
		multiplier = num(pick("multiplier"), 1),
		paidRandomRestricted = bool(pick("paidRandomRestricted"), true),
		activeEvents = tableOf(pick("activeEvents")) or {},
		plotName = if type(pick("plotName")) == "string" then pick("plotName") else nil,
		odds = tableOf(pick("odds")),
		mailbox = tableOf(pick("mailbox")), -- v1.2 (N1)
	}
end

return Snapshot
