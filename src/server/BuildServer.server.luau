-- Discord: amo1playz_ | Roblox: glitch441
--!strict
-- starts the placement server and keeps each plot's sign showing who owns it, made by Amo1playz

--//Services//--
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules//--
local GridPlacement = require(ReplicatedStorage:WaitForChild("GridPlacement"))

--//Plot Signs//--
for _, plot in workspace:WaitForChild("Plots"):GetChildren() do
	local label = plot:FindFirstChild("Label", true) :: TextLabel
	plot:GetAttributeChangedSignal("OwnerId"):Connect(function(): ()
		local owner = Players:GetPlayerByUserId(plot:GetAttribute("OwnerId") :: number)
		label.Text = if owner then `{owner.DisplayName}'s plot` else "Free plot"
	end)
end

--//Start//--
GridPlacement.startServer()
