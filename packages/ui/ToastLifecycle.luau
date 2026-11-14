--!strict
-- Effect-owned controller. Clock/timers are injected; queue and hold rules are production code.
local ToastQueue = require(script.Parent.ToastQueue)
local ToastLifecycle = {}
function ToastLifecycle.new(options: any, deps: any): any
	local queue = ToastQueue.new(options)
	local active = true
	local generation = 0
	local timer: any = nil
	local function cancel()
		generation += 1
		if timer ~= nil then
			deps.cancel(timer)
			timer = nil
		end
	end
	local function held(): boolean
		if options.holdWhileModal ~= false and deps.modal.isHeld() then
			return true
		end
		for _, name in options.holdWhileOpen or {} do
			if deps.screens:isOpen(name) then
				return true
			end
		end
		return false
	end
	local schedule: () -> ()
	schedule = function()
		cancel()
		local deadline = ToastQueue.nextDeadline(queue)
		if not active or deadline == nil then
			return
		end
		local serial = generation
		timer = deps.delay(math.max(0, deadline - deps.now()), function()
			if not active or serial ~= generation then
				return
			end
			timer = nil
			ToastQueue.setHeld(queue, held(), deps.now())
			ToastQueue.tick(queue, deps.now())
			schedule()
			deps.changed()
		end)
	end
	local function sync()
		if active and ToastQueue.setHeld(queue, held(), deps.now()) then
			schedule()
			deps.changed()
		end
	end
	-- Attach both gates BEFORE rereading. Push also rereads in case delivery is synchronous.
	local offModal = deps.modal.subscribe(sync)
	local offScreens = deps.screens:subscribe(sync)
	sync()
	local sourceGeneration = 0
	local offPush: () -> () = function() end
	local source: any = nil
	local function setSubscribe(subscribe: any)
		if not active or source == subscribe then
			return
		end
		sourceGeneration += 1
		local serial = sourceGeneration
		offPush()
		source = subscribe
		offPush = subscribe(function(text: string, rarity: string?)
			if not active or serial ~= sourceGeneration then
				return
			end
			sync()
			ToastQueue.push(queue, text, deps.now(), rarity)
			schedule()
			deps.changed()
		end)
		sync()
	end
	setSubscribe(deps.subscribe)
	return {
		queue = queue,
		setSubscribe = setSubscribe,
		configure = function(nextOptions: any)
			if not active then
				return
			end
			options = nextOptions
			local limits = ToastQueue.new(options)
			queue.maxVisible, queue.maxPending, queue.duration =
				limits.maxVisible, limits.maxPending, limits.duration
			while #queue.visible > queue.maxVisible do
				table.insert(queue.pending, 1, table.remove(queue.visible) :: ToastQueue.Toast)
			end
			while #queue.pending > queue.maxPending do
				table.remove(queue.pending, 1)
			end
			sync()
			ToastQueue.tick(queue, deps.now())
			schedule()
			deps.changed()
		end,
		dismiss = function(id: number)
			if not active then
				return
			end
			sync()
			if ToastQueue.dismiss(queue, id, deps.now()) then
				schedule()
				deps.changed()
			end
		end,
		destroy = function()
			if not active then
				return
			end
			active = false
			cancel()
			offPush()
			offModal()
			offScreens()
			table.clear(queue.visible)
			table.clear(queue.pending)
		end,
	}
end
return ToastLifecycle
