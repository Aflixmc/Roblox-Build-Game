-- Discord: amo1playz_ | Roblox: glitch441
--!strict
-- hooks the demo hotbar up to the placement system, made by Amo1playz

--//Services//--
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules//--
local GridPlacement = require(ReplicatedStorage:WaitForChild("GridPlacement"))

--//References//--
local player = Players.LocalPlayer
local hud = player:WaitForChild("PlayerGui"):WaitForChild("BuildHud")
local bar = hud:WaitForChild("Bar")
local hint = hud:WaitForChild("Hint") :: TextLabel

--//Settings//--
local IDLE_HINT = "Pick something from the bar to start building"
local HINTS: { [GridPlacement.Mode]: string } = {
	Place = "Click to place   •   R to rotate   •   Q to stop",
	Move = "Click a build to pick it up, click again to set it down   •   R to rotate   •   Q to stop",
	Delete = "Click a build to remove it   •   Q to stop",
}

--//State//--
local active: GridPlacement.Placement? = nil
local selected: GuiButton? = nil

--//Selection//--
local function setSelected(button: GuiButton?): ()
	if selected then
		(selected:FindFirstChildOfClass("UIStroke") :: UIStroke).Enabled = false
	end
	selected = button
	if button then
		(button:FindFirstChildOfClass("UIStroke") :: UIStroke).Enabled = true
	end
end

local function select(button: GuiButton?): ()
	local current = active
	if current then
		current:Destroy()
		active = nil
	end
	local plot = GridPlacement.getPlot(player)
	-- pressing the selected button again or Q turns building off
	if not button or button == selected or not plot then
		setSelected(nil)
		hint.Text = IDLE_HINT
		return
	end
	local mode = button:GetAttribute("Mode") :: GridPlacement.Mode
	local placement = GridPlacement.Placement.new(plot, mode, button:GetAttribute("Item") :: string?)
	placement:Start()
	active = placement
	setSelected(button)
	hint.Text = HINTS[mode]
end

--//Buttons//--
for _, button in bar:GetChildren() do
	if button:IsA("GuiButton") then
		button.Activated:Connect(function(): ()
			select(button)
		end)
	end
end

--//Input//--
local context = Instance.new("InputContext")
local stop = Instance.new("InputAction")
stop.Name = "StopBuilding"
for _, keyCode in { Enum.KeyCode.Q, Enum.KeyCode.ButtonB } do
	local binding = Instance.new("InputBinding")
	binding.KeyCode = keyCode
	binding.Parent = stop
end
stop.Parent = context
context.Parent = script
stop.Pressed:Connect(function(): ()
	select(nil)
end)

hint.Text = IDLE_HINT
