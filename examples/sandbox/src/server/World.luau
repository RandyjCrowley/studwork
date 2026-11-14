--!strict
--[[
	Builds the sandbox world in code (no place file needed): spawn, 6 plots tagged "CorePlot"
	with 8 "SlotId" pads each, and the glowing collect block in the middle.
	A real game would ship these as models in the place; Core.Plot works with either.
]]

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local World = {}

local PLOT_COUNT = 6
local PLOT_RADIUS = 70
local SLOTS = 8

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in props do
		(p :: any)[k] = v
	end
	return p
end

function World.build(): BasePart
	local folder = Instance.new("Folder")
	folder.Name = "SandboxWorld"

	part({
		Name = "Ground",
		Size = Vector3.new(260, 2, 260),
		Position = Vector3.new(0, -1, 0),
		Color = Color3.fromHex("#7BC67B"),
		Parent = folder,
	})

	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Size = Vector3.new(10, 1, 10)
	spawn.Position = Vector3.new(0, 0.5, 20)
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Parent = folder

	for i = 1, PLOT_COUNT do
		local angle = (i - 1) / PLOT_COUNT * math.pi * 2
		local center = Vector3.new(math.cos(angle) * PLOT_RADIUS, 0, math.sin(angle) * PLOT_RADIUS)
		local plot = Instance.new("Model")
		plot.Name = "Plot" .. i
		local base = part({
			Name = "Base",
			Size = Vector3.new(36, 1, 36),
			CFrame = CFrame.lookAt(center, Vector3.zero) * CFrame.new(0, 0.5, 0),
			Color = Color3.fromHex("#3A4170"),
			Parent = plot,
		})
		plot.PrimaryPart = base
		for s = 1, SLOTS do
			local col = (s - 1) % 4
			local row = (s - 1) // 4
			local pad = part({
				Name = "Slot" .. s,
				Size = Vector3.new(5, 0.4, 5),
				CFrame = base.CFrame * CFrame.new((col - 1.5) * 8, 0.7, (row - 0.5) * 10),
				Color = Color3.fromHex("#2B3050"),
				Parent = plot,
			})
			pad:SetAttribute("SlotId", string.format("slot%02d", s))
			if s == 1 then
				pad:SetAttribute("DisplayYaw", 180)
				pad.Color = Color3.fromHex("#FFB547")
			end
		end
		plot.Parent = folder
		CollectionService:AddTag(plot, "CorePlot")
	end

	-- Asymmetric arrow template makes the local yaw correction visible, not just measurable.
	local assets = Instance.new("Folder")
	assets.Name = "GameAssets"
	local arrow = Instance.new("Model")
	arrow.Name = "PebbleArrow"
	local body = part({ Name = "Body", Size = Vector3.new(2, 1, 3), Parent = arrow })
	part({
		Name = "Nose",
		Size = Vector3.new(1, 1, 2),
		CFrame = CFrame.new(0, 0, -2.5),
		Color = Color3.fromHex("#FFB547"),
		Parent = arrow,
	})
	arrow.PrimaryPart = body
	arrow.Parent = assets
	assets.Parent = ReplicatedStorage
	for index, entry in
		{
			{ "ToastDemo", "Hold server toasts", "Modal + bounded queue" },
			{ "AdminProbe", "Probe console authority", "Public isAdmin(Player)" },
			{ "RunStart", "Start timed run", "Server stopwatch" },
			{ "RunFinish", "Finish timed run", "Centisecond board" },
		}
	do
		local pad = part({
			Name = entry[1],
			Size = Vector3.new(5, 1, 5),
			Position = Vector3.new((index - 2.5) * 12, 0.5, 32),
			Color = Color3.fromHex("#54C5D5"),
			Parent = folder,
		})
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = entry[2]
		prompt.ObjectText = entry[3]
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 10
		prompt.RequiresLineOfSight = false
		prompt.Parent = pad
	end

	local block = part({
		Name = "CollectBlock",
		Size = Vector3.new(6, 6, 6),
		Position = Vector3.new(0, 3, 0),
		Color = Color3.fromHex("#FFB547"),
		Material = Enum.Material.Neon,
		Parent = folder,
	})

	folder.Parent = Workspace
	return block
end

return World
