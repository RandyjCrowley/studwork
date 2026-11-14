--!strict
-- Mounted Modal instances share this manager without requiring the UI facade.
local ModalState = {}
function ModalState.new()
	local tokens: { [any]: boolean } = {}
	local listeners: { [any]: boolean } = {}
	local count = 0
	local function notify()
		for fn in table.clone(listeners) do
			fn()
		end
	end
	return {
		acquire = function(): () -> ()
			local token = {}
			tokens[token] = true
			count += 1
			if count == 1 then
				notify()
			end
			return function()
				if not tokens[token] then
					return
				end
				tokens[token] = nil
				count -= 1
				if count == 0 then
					notify()
				end
			end
		end,
		isHeld = function(): boolean
			return count > 0
		end,
		subscribe = function(fn: () -> ()): () -> ()
			listeners[fn] = true
			return function()
				listeners[fn] = nil
			end
		end,
	}
end
ModalState.default = ModalState.new()
return ModalState
