--!strict
-- UI reads the real sandbox module slice; server feedback drives the configured HUD ToastHost.
local RS = game:GetService("ReplicatedStorage")
local React = require(RS:WaitForChild("Packages"):WaitForChild("React"))
local ReactCharm = require(RS:WaitForChild("Packages"):WaitForChild("ReactCharm"))
local UI = require(RS:WaitForChild("UI"))
local e = React.createElement
local Demo = {}
function Demo.configure(config: any)
	local toasts = config.client.hud.toasts
	toasts.position = UDim2.new(0.5, 0, 1, -16)
	toasts.anchorPoint = Vector2.new(0.5, 1)
	toasts.width = UDim.new(0, 300)
	toasts.maxPending = 5
	toasts.holdWhileOpen = { "PresentationDemo" }
end
function Demo.register(leaderboards: any)
	UI.registerScreen("PresentationDemo", function(props: any)
		return e(UI.Modal, { open = true, title = "Server toast hold", onClose = props.onClose }, {
			Help = e(UI.WrappedText, {
				text = "The server sends eight toasts, one each second. Keep this modal open: visible lifetime pauses and new entries merge in the bounded queue. Close to resume bottom toasts.",
				textSize = "body",
				layoutOrder = 1,
			}),
			Second = e(UI.Button, {
				text = "Open a second modal",
				layoutOrder = 2,
				onActivated = function()
					UI.open("PresentationSecond")
				end,
			}),
			Board = e(UI.Button, {
				text = "Centisecond run board",
				layoutOrder = 3,
				onActivated = function()
					props.onClose()
					if leaderboards then
						leaderboards.open("fastestRun", { formats = { fastestRun = "centiseconds" } })
					end
				end,
			}),
			Close = e(UI.Button, { text = "Close and resume", layoutOrder = 4, onActivated = props.onClose }),
		})
	end)
	UI.registerScreen("PresentationSecond", function(props: any)
		return e(UI.Modal, { open = true, title = "Independent modal hold", onClose = props.onClose }, {
			Help = e(UI.WrappedText, {
				text = "Closing this modal alone does not resume toasts while the first modal is open.",
				textSize = "body",
			}),
		})
	end)
end
function Demo.Watcher(props: any)
	local state = ReactCharm.useAtom(props.state)
	local slice = if state.modules then state.modules.Sandbox else nil
	local generation = if slice and slice.extra then slice.extra.toastDemo else nil
	React.useEffect(function()
		if generation ~= nil then
			UI.open("PresentationDemo")
		end
	end, { generation })
	return nil
end
return Demo
