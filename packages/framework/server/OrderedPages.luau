--!strict
-- Snapshot paging for the in-memory service adapters. Advances fail before moving the cursor.
local OrderedPages = {}
function OrderedPages.new(
	entries: { any },
	ascending: boolean,
	pageSize: number,
	minValue: number?,
	maxValue: number?,
	beforeAdvance: (() -> ())?
): any
	local rows = {}
	for _, entry in entries do
		if (minValue == nil or entry.value >= minValue) and (maxValue == nil or entry.value <= maxValue) then
			table.insert(rows, { key = tostring(entry.key), value = entry.value })
		end
	end
	table.sort(rows, function(a: any, b: any): boolean
		if a.value ~= b.value then
			return if ascending then a.value < b.value else a.value > b.value
		end
		return a.key < b.key
	end)
	local offset = 1
	local pages: any = { IsFinished = #rows <= pageSize }
	function pages.GetCurrentPage(): { any }
		local page = {}
		for i = offset, math.min(offset + pageSize - 1, #rows) do
			table.insert(page, table.clone(rows[i]))
		end
		return page
	end
	function pages.AdvanceToNextPageAsync()
		assert(not pages.IsFinished, "ordered pages exhausted")
		if beforeAdvance then
			beforeAdvance()
		end
		offset += pageSize
		pages.IsFinished = offset + pageSize - 1 >= #rows
	end
	return pages
end
return OrderedPages
