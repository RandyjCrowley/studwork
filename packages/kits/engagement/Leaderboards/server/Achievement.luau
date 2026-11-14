--!strict
-- Immutable achievement pair rules shared by periodic and canonical all-time writes.
local Achievement = {}
function Achievement.compare(a: any, b: any): number
	if a == nil then
		return if b == nil then 0 else -1
	end
	if b == nil then
		return 1
	end
	for _, field in { "observedAt", "serverNonce", "sequence" } do
		if a[field] ~= b[field] then
			return if a[field] < b[field] then -1 else 1
		end
	end
	return 0
end
function Achievement.same(a: any, b: any): boolean
	return a ~= nil
		and b ~= nil
		and a.v == b.v
		and a.at == b.at
		and Achievement.compare(a.revision, b.revision) == 0
end
function Achievement.merge(mode: string, order: string, old: any, incoming: any): any
	if type(old) ~= "table" or type(old.v) ~= "number" then
		return incoming
	end
	local comparison = Achievement.compare(old.revision, incoming.revision)
	if mode == "set" then
		if comparison == 0 then
			assert(Achievement.same(old, incoming), "conflicting achievement revision")
		end
		return if comparison >= 0 then old else incoming
	end
	if old.v == incoming.v then
		return {
			v = old.v,
			at = if old.at == nil or incoming.at == nil then nil else math.min(old.at, incoming.at),
			revision = if comparison >= 0 then old.revision else incoming.revision,
		}
	end
	local incomingWins = if mode == "sum" or order == "desc" then incoming.v > old.v else incoming.v < old.v
	return if incomingWins then incoming else old
end
return Achievement
