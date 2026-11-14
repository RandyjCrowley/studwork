--!nocheck
--!nolint DeprecatedApi
local Lifecycle = require(script.Parent.ToastLifecycle)
local ModalState = require(script.Parent.ModalState)
local Screens = require(script.Parent.Screens)
local fs = (getmetatable(getfenv(1)) :: any).__index.require("@lune/fs")

local function fixture(options)
	local now = 0
	local timers = {}
	local modal = ModalState.new()
	local screens = Screens.new()
	screens:register("Dialog", function() end)
	local push, latePush
	local unsubscribed = 0
	local changes = 0
	local host = Lifecycle.new(options or {}, {
		modal = modal,
		screens = screens,
		now = function()
			return now
		end,
		delay = function(seconds, fn)
			local timer = { at = now + seconds, fn = fn }
			table.insert(timers, timer)
			return timer
		end,
		cancel = function(timer)
			timer.cancelled = true
		end,
		changed = function()
			changes += 1
		end,
		subscribe = function(fn)
			push, latePush = fn, fn
			return function()
				push = nil
				unsubscribed += 1
			end
		end,
	})
	return {
		host = host,
		modal = modal,
		screens = screens,
		timers = timers,
		push = function(text)
			push(text)
		end,
		latePush = function(text)
			latePush(text)
		end,
		time = function(value)
			now = value
		end,
		changes = function()
			return changes
		end,
		unsubscribed = function()
			return unsubscribed
		end,
	}
end

describe("ToastHost lifecycle", function()
	it("reconfigures holds and subscriptions without dropping live entries on rerender", function()
		local f = fixture()
		f.push("keep")
		local release = f.modal.acquire()
		f.host.configure({ holdWhileModal = false })
		expect(f.host.queue.heldAt).toBeNil()
		expect(f.host.queue.visible[1].text).toBe("keep")
		local push
		f.host.setSubscribe(function(fn)
			push = fn
			return function() end
		end)
		f.latePush("obsolete subscription")
		push("new subscription")
		expect(#f.host.queue.visible).toBe(2)
		expect(f.host.queue.visible[2].text).toBe("new subscription")
		release()
		f.host.destroy()
	end)
	it("pauses existing deadlines and resumes only after the last direct or named modal closes", function()
		local f = fixture({ holdWhileOpen = { "Dialog" }, maxVisible = 1, maxPending = 2, duration = 3 })
		f.push("visible")
		f.time(1)
		local a, b = f.modal.acquire(), f.modal.acquire()
		expect(f.timers[1].cancelled).toBe(true)
		f.screens:open("Dialog")
		f.push("pending")
		f.push("pending")
		f.push("next")
		expect(f.host.queue.pending[1].count).toBe(2)
		a()
		b()
		expect(f.host.queue.heldAt).toBe(1)
		f.time(100)
		f.screens:close("Dialog")
		expect(f.host.queue.visible[1].expiresAt).toBe(102)
		f.time(102)
		f.timers[#f.timers].fn()
		expect(f.host.queue.visible[1].text).toBe("pending")
		expect(f.host.queue.visible[1].expiresAt).toBe(105)
		f.host.destroy()
	end)
	it("drops oldest pending, merges while held and handles same-frame replace/close/push", function()
		local f = fixture({ maxVisible = 1, maxPending = 2 })
		local release = f.modal.acquire()
		for _, text in { "a", "b", "c", "c" } do
			f.push(text)
		end
		expect(#f.host.queue.visible).toBe(0)
		expect(f.host.queue.pending[1].text).toBe("b")
		expect(f.host.queue.pending[2].count).toBe(2)
		local replacement = f.modal.acquire()
		release()
		f.push("d")
		expect(#f.host.queue.visible).toBe(0)
		replacement()
		f.push("c")
		expect(f.host.queue.visible[1].text).toBe("c")
		expect(f.host.queue.visible[1].count).toBe(3)
		f.host.destroy()
	end)
	it("opts out of modal tokens without inferring that every registry screen is a modal", function()
		local f = fixture({ holdWhileModal = false })
		f.modal.acquire()
		f.screens:open("Dialog")
		f.push("immediate")
		expect(f.host.queue.heldAt).toBeNil()
		expect(#f.host.queue.visible).toBe(1)
		f.host.destroy()
	end)
	it("invalidates cancelled callbacks and all subscriptions on teardown; remount starts empty", function()
		local f = fixture()
		f.push("old")
		local old = f.timers[1]
		local release = f.modal.acquire()
		old.fn()
		expect(#f.host.queue.visible).toBe(1)
		f.host.destroy()
		local changes = f.changes()
		f.time(100)
		old.fn()
		release()
		f.latePush("late")
		expect(f.changes()).toBe(changes)
		expect(f.unsubscribed()).toBe(1)
		expect(#f.host.queue.visible).toBe(0)
		local remount = fixture()
		expect(#remount.host.queue.visible).toBe(0)
		remount.host.destroy()
	end)
	it("subscribes before rereading and rechecks the gate inside synchronous pushes", function()
		local modal = ModalState.new()
		local screens = Screens.new()
		local subscribed = false
		local host = Lifecycle.new({}, {
			modal = {
				subscribe = function(fn)
					subscribed = true
					local off = modal.subscribe(fn)
					modal.acquire()
					return off
				end,
				isHeld = function()
					expect(subscribed).toBe(true)
					return modal.isHeld()
				end,
			},
			screens = screens,
			now = function()
				return 0
			end,
			delay = function()
				error("held host must not schedule")
			end,
			cancel = function() end,
			changed = function() end,
			subscribe = function(push)
				push("during attach")
				return function() end
			end,
		})
		expect(#host.queue.visible).toBe(0)
		expect(#host.queue.pending).toBe(1)
		host.destroy()
	end)
	it("pins actual Modal and ToastHost effects to the tested lifecycle and shared registries", function()
		local modal = fs.readFile("packages/ui/Modal.luau")
		local host = fs.readFile("packages/ui/ToastHost.luau")
		local facade = fs.readFile("packages/ui/init.luau")
		for _, expression in { "ModalState.default.acquire()", "end, { props.open })" } do
			expect(string.find(modal, expression, 1, true) ~= nil).toBe(true)
		end
		for _, expression in
			{
				"ToastLifecycle.new(props,",
				"modal = ModalState.default",
				"screens = ScreenRegistry",
				"controller.destroy()",
				"Visible = queue ~= nil and queue.heldAt == nil",
			}
		do
			expect(string.find(host, expression, 1, true) ~= nil).toBe(true)
		end
		expect(string.find(facade, "UI.screens = require(script.ScreenRegistry)", 1, true) ~= nil).toBe(true)
	end)
end)
