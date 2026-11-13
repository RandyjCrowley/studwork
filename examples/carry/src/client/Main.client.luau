--!strict
--[[
	The carry fixture game's client: StudWork.start(Config) and the framework HUD. The Carry client
	part (interact / pass bindings, the status chip, wobble) mounts itself through the module runtime.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StudWork = require(ReplicatedStorage:WaitForChild("Framework"))
local Config = require(ReplicatedStorage:WaitForChild("Game"):WaitForChild("Config"))

StudWork.start(Config)

StudWork.Client.Hud.mount({})
