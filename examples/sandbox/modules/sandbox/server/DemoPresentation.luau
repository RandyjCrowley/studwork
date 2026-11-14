--!strict
-- Real prompt -> replicated state -> mounted modal -> framework feedback stream.
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local Leaderboards = require(RS:WaitForChild("Modules"):WaitForChild("Leaderboards"):WaitForChild("module"))
local Tuning = require(RS:WaitForChild("Game"):WaitForChild("Config"):WaitForChild("Tuning"))
local Demo = {}
local ctx: any
local sequences: { [any]: any } = {}
local starts: { [any]: number } = {}
local serial = 0
local function begin(player: Player)
	serial += 1
	sequences[player] = { count = 0, generation = serial }
	ctx.replicate.set(player, "toastDemo", serial)
end
function Demo.init(context: any)
	ctx = context
	table.clear(sequences)
	table.clear(starts)
	serial = 0
	ctx.console.register("adminprobe", function(caller: any, rawId: any): string
		local player = caller or Players:GetPlayerByUserId(tonumber(rawId) or 0)
		if player == nil then
			return "no player: sandbox adminprobe <userId>"
		end
		return if ctx.framework.isAdmin(player) then "allowed" else "no_permission"
	end, "sandbox adminprobe <userId>: public isAdmin check on an actual Player")
	ctx.console.register("toastdemo", function(_caller: any, rawId: any): string
		local player = Players:GetPlayerByUserId(tonumber(rawId) or 0)
		if player == nil then
			return "no player: sandbox toastdemo <userId>"
		end
		begin(player)
		return "server toast sequence started"
	end, "sandbox toastdemo <userId>: real modal hold + feedback stream", { adminOnly = true })
end
function Demo.start(_context: any)
	local world = Workspace:FindFirstChild("SandboxWorld")
	local function wire(name: string, callback: (Player) -> ())
		local pad = if world then world:FindFirstChild(name) else nil
		local prompt = if pad then pad:FindFirstChildOfClass("ProximityPrompt") else nil
		if prompt then
			prompt.Triggered:Connect(function(player: Player)
				local character = player.Character
				local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
				if
					root
					and root:IsA("BasePart")
					and pad
					and pad:IsA("BasePart")
					and (root.Position - pad.Position).Magnitude <= Tuning.demoPromptDistance
				then
					callback(player)
				end
			end)
		end
	end
	wire("ToastDemo", begin)
	wire("AdminProbe", function(player: Player)
		local allowed = ctx.framework.isAdmin(player)
		ctx.net.feedback(
			player,
			"toast",
			if allowed then "Console authority: allowed" else "Console authority: no_permission"
		)
	end)
	wire("RunStart", function(player: Player)
		starts[player] = os.clock()
		ctx.net.feedback(player, "toast", "Timed run started; reach the finish pad")
	end)
	wire("RunFinish", function(player: Player)
		local started = starts[player]
		if started == nil or not ctx.isEnabled(Leaderboards) then
			return
		end
		starts[player] = nil
		local value = math.max(1, math.floor((os.clock() - started) * Tuning.runCentisecondsPerSecond))
		ctx.deps[Leaderboards].submit(player, "fastestRun", value)
		ctx.net.feedback(player, "toast", "Run submitted in centiseconds: " .. tostring(value))
	end)
	ctx.lifecycle.onTick(Tuning.toastDemoInterval, function()
		for player, sequence in sequences do
			sequence.count += 1
			ctx.net.feedback(
				player,
				"toast",
				"Held server toast " .. tostring(sequence.count % Tuning.toastDemoKinds)
			)
			if sequence.count >= Tuning.toastDemoCount then
				sequences[player] = nil
			end
		end
	end)
	ctx.lifecycle.onPlayerRemoving(function(player: Player)
		sequences[player] = nil
		starts[player] = nil
	end)
end
return Demo
