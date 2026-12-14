-- Discord: amo1playz_ | Roblox: glitch441
--!strict
-- Grid Placement System by Amo1playz
-- the place runs this one script twice, on the server and on each client through the Client run context, so the server re-checks every build with the exact same grid math the client previewed with

--//Services//--
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

--//Settings//--
local GRID_SIZE = 2
local ROTATION_STEP = math.pi / 2
local MAX_RANGE = 64
local LAG_ALLOWANCE = 6
local MAX_BUILDS = 150
local REQUEST_COOLDOWN = 0.15
local LERP_SPEED = 18
local RAY_LENGTH = 500
local EPSILON = 0.01
local OVERLAP_SHRINK = Vector3.one * 0.1
local GHOST_TRANSPARENCY = 0.5
local MAX_ATTEMPTS = 3
local STORE_NAME = "PlacedBuilds"
local KEY_PREFIX = "User_"
local VALID_COLOR = Color3.fromRGB(85, 220, 125)
local INVALID_COLOR = Color3.fromRGB(235, 75, 75)
local SELECT_COLOR = Color3.fromRGB(105, 170, 255)
local IDLE_HINT = "Pick something from the bar to start building"

--//Types//--
type Mode = "Place" | "Move" | "Delete"

type SavedBuild = {
	item: string,
	x: number,
	z: number,
	r: number,
}

type Session = {
	plot: Model,
	base: BasePart,
	builds: Folder,
	overlapParams: OverlapParams,
	canSave: boolean,
	lastRequest: number,
}

type PlacementState = {
	mode: Mode,
	itemName: string?,
	base: BasePart,
	builds: Folder,
	size: Vector3,
	rotationStep: number,
	ghost: Model?,
	moving: Model?,
	hovered: Model?,
	target: CFrame?,
	current: CFrame?,
	isClear: boolean,
	isValid: boolean,
	highlight: Highlight,
	surfaceParams: RaycastParams,
	buildParams: RaycastParams,
	overlapParams: OverlapParams,
	renderName: string,
	cleanup: { Instance | RBXScriptConnection },
}

--//References//--
local Items = ReplicatedStorage:WaitForChild("BuildItems") :: Folder
local Plots = workspace:WaitForChild("Plots") :: Folder

--//Networking//--
local buildRequest: RemoteEvent
local buildStore: DataStore

-- the server makes the remote itself so the place needs no setup, and ReplicatedStorage is a spot both copies of the script can reach
if RunService:IsServer() then
	buildRequest = Instance.new("RemoteEvent")
	buildRequest.Name = "BuildRequest"
	buildRequest.Parent = ReplicatedStorage
	buildStore = DataStoreService:GetDataStore(STORE_NAME)
else
	buildRequest = ReplicatedStorage:WaitForChild("BuildRequest") :: RemoteEvent
end

--//Grid Math//--
local function snapAxis(value: number, span: number): number
	-- an odd number of cells puts the centre in the middle of a cell, an even number puts it on a grid line
	local cells = math.max(1, math.round(span / GRID_SIZE))
	local offset = if cells % 2 == 1 then GRID_SIZE / 2 else 0
	-- dividing by the grid size and rounding gives the nearest cell, multiplying back puts the item exactly on it
	return math.round((value - offset) / GRID_SIZE) * GRID_SIZE + offset
end

local function getFootprint(size: Vector3, step: number): Vector3
	-- a quarter or three quarter turn swaps width and depth, so snapping and bounds have to use the turned size
	return if step % 2 == 1 then Vector3.new(size.Z, size.Y, size.X) else size
end

local function getGridCFrame(base: BasePart, size: Vector3, localPoint: Vector3, step: number): CFrame
	local footprint = getFootprint(size, step)
	local x = snapAxis(localPoint.X, footprint.X)
	local z = snapAxis(localPoint.Z, footprint.Z)
	-- half the plot plus half the item lifts it so its bottom rests on the surface instead of sinking into it
	local y = (base.Size.Y + size.Y) / 2
	-- working in the plot's own space means a plot can be moved or turned and the grid follows it
	return base.CFrame * CFrame.new(x, y, z) * CFrame.Angles(0, step * ROTATION_STEP, 0)
end

local function getRotationStep(relative: CFrame): number
	local _, yaw = relative:ToOrientation()
	-- yaw comes back between -pi and pi, the modulo folds negative turns into steps 0 to 3
	return math.round(yaw / ROTATION_STEP) % 4
end

--//Queries//--
local function makeRaycastParams(target: Instance): RaycastParams
	-- an include list means the ray skips characters, the ghost and everything else that isn't the target
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { target }
	return params
end

local function makeOverlapParams(builds: Folder): OverlapParams
	-- only builds on the same plot can block a spot, so the overlap query never looks at anything else
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { builds }
	return params
end

--//Validation//--
local function isInsidePlot(base: BasePart, size: Vector3, cframe: CFrame, step: number): boolean
	local relative = base.CFrame:PointToObjectSpace(cframe.Position)
	local footprint = getFootprint(size, step)
	-- the epsilon absorbs float error from the CFrame multiplications on items touching the edge
	return math.abs(relative.X) + footprint.X / 2 <= base.Size.X / 2 + EPSILON
		and math.abs(relative.Z) + footprint.Z / 2 <= base.Size.Z / 2 + EPSILON
end

local function isAreaClear(params: OverlapParams, cframe: CFrame, size: Vector3, ignore: Model?): boolean
	-- shrinking the box stops builds that only touch faces with a neighbour from counting as an overlap
	for _, part in workspace:GetPartBoundsInBox(cframe, size - OVERLAP_SHRINK, params) do
		-- a build being moved still stands in its old spot, so it can't be allowed to block itself
		if not (ignore and part:IsDescendantOf(ignore)) then
			return false
		end
	end
	return true
end

local function isInRange(player: Player, position: Vector3, reach: number): boolean
	local character = player.Character
	local root = if character then character.PrimaryPart else nil
	return root ~= nil and (root.Position - position).Magnitude <= reach
end

--//Lookups//--
local function getTemplate(itemName: unknown): Model?
	-- remote arguments can be any type, so the name has to be a string before it goes near FindFirstChild
	if typeof(itemName) ~= "string" then
		return nil
	end
	local template = Items:FindFirstChild(itemName)
	return if template and template:IsA("Model") then template else nil
end

local function getItemSize(template: Model): Vector3
	-- the bounding box wraps every part, so using it as the footprint stops any part poking into a neighbouring cell
	-- each item's pivot sits at the centre of that box, which is why the grid math can treat the pivot as the middle of the footprint
	local _, size = template:GetBoundingBox()
	return size
end

local function getPlot(player: Player): Model?
	-- the OwnerId attribute replicates, so the client and the server both find the plot the same way
	for _, plot in Plots:GetChildren() do
		if plot:IsA("Model") and plot:GetAttribute("OwnerId") == player.UserId then
			return plot
		end
	end
	return nil
end

local function getBuildFromPart(builds: Folder, part: Instance): Model?
	-- builds are direct children of the folder, so climbing until the parent is the folder finds the whole build from any part
	local current: Instance? = part
	while current and current.Parent ~= builds do
		current = current.Parent
	end
	if current and current:IsA("Model") then
		return current
	end
	return nil
end

--//Placement Class//--
local Placement = {}
Placement.__index = Placement

type Placement = typeof(setmetatable({} :: PlacementState, Placement))

local placementCount = 0

local function setHidden(build: Model, hidden: boolean): ()
	for _, part in build:GetDescendants() do
		if part:IsA("BasePart") then
			-- LocalTransparencyModifier only changes this client's view, so the real build stays visible to everyone else
			part.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function makeAction(context: InputContext, name: string, keyCodes: { Enum.KeyCode }): InputAction
	local action = Instance.new("InputAction")
	action.Name = name
	-- one binding per device lets the same action fire from a mouse or a controller
	for _, keyCode in keyCodes do
		local binding = Instance.new("InputBinding")
		binding.KeyCode = keyCode
		binding.Parent = action
	end
	action.Parent = context
	return action
end

function Placement.new(plot: Model, mode: Mode, itemName: string?): Placement
	placementCount += 1
	local base = plot.PrimaryPart :: BasePart
	local builds = plot:FindFirstChild("Builds") :: Folder
	local highlight = Instance.new("Highlight")
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.FillTransparency = 0.5
	highlight.OutlineTransparency = 0.3
	highlight.Parent = workspace.CurrentCamera

	local self = setmetatable({
		mode = mode,
		itemName = itemName,
		base = base,
		builds = builds,
		size = Vector3.zero,
		rotationStep = 0,
		isClear = false,
		isValid = false,
		highlight = highlight,
		surfaceParams = makeRaycastParams(base),
		buildParams = makeRaycastParams(builds),
		overlapParams = makeOverlapParams(builds),
		-- a unique name per object stops two placements from unbinding each other's render step
		renderName = `GridPlacement{placementCount}`,
		cleanup = { highlight },
	} :: PlacementState, Placement)
	return self
end

function Placement._setGhost(self: Placement, itemName: string?): ()
	local old = self.ghost
	if old then
		old:Destroy()
	end
	local template = getTemplate(itemName)
	local ghost = if template then template:Clone() else nil
	if template and ghost then
		for _, part in ghost:GetDescendants() do
			if part:IsA("BasePart") then
				part.Transparency = math.max(part.Transparency, GHOST_TRANSPARENCY)
				-- CanQuery off keeps the ghost out of every raycast and overlap query, so it never blocks or detects itself
				part.CanQuery = false
				part.CanCollide = false
				part.CanTouch = false
				part.CastShadow = false
			end
		end
		ghost.Parent = workspace.CurrentCamera
		self.size = getItemSize(template)
	end
	self.ghost = ghost
	self.itemName = itemName
	self.hovered = nil
	self.target = nil
	self.current = nil
	self.isValid = false
	-- one Highlight is moved between the ghost and hovered builds because Roblox only draws a limited number at once
	self.highlight.Adornee = ghost
	self.highlight.FillColor = if ghost or self.mode == "Delete" then INVALID_COLOR else SELECT_COLOR
end

function Placement._pickUp(self: Placement, build: Model): ()
	local pivot = build:GetPivot()
	self.moving = build
	setHidden(build, true)
	-- starting from the build's own turn keeps the ghost facing the way the build already faces
	self.rotationStep = getRotationStep(self.base.CFrame:ToObjectSpace(pivot))
	self:_setGhost(build:GetAttribute("Item") :: string?)
	-- the ghost starts on top of the build and glides to the cursor, so it's clear which build was picked up
	self.current = pivot
end

function Placement._drop(self: Placement): ()
	local moving = self.moving
	if moving then
		setHidden(moving, false)
		self.moving = nil
	end
	self:_setGhost(nil)
end

function Placement.UpdatePreview(self: Placement, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	-- controllers and touch screens have no cursor, so they aim from the middle of the screen instead
	local point = if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
		then UserInputService:GetMouseLocation()
		else camera.ViewportSize / 2
	-- GetMouseLocation and ViewportPointToRay both measure from the top of the window, so no inset fix is needed
	local ray = camera:ViewportPointToRay(point.X, point.Y)
	local ghost = self.ghost
	-- with a ghost out the ray only hits the plot floor, without one it only hits builds so they can be picked
	local params = if ghost then self.surfaceParams else self.buildParams
	local result = workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, params)

	if not ghost then
		local hovered = if result then getBuildFromPart(self.builds, result.Instance) else nil
		if hovered ~= self.hovered then
			self.hovered = hovered
			self.highlight.Adornee = hovered
		end
		return
	end

	if result then
		local localPoint = self.base.CFrame:PointToObjectSpace(result.Position)
		local target = getGridCFrame(self.base, self.size, localPoint, self.rotationStep)
		-- the snapped spot only changes when the cursor enters a new cell or turns, so the overlap query skips every other frame
		if target ~= self.target then
			self.target = target
			self.isClear = isInsidePlot(self.base, self.size, target, self.rotationStep)
				and isAreaClear(self.overlapParams, target, self.size, self.moving)
		end
	end

	local target = self.target
	if not target then
		return
	end
	-- range is checked every frame because the character keeps moving even when the cursor doesn't
	local isValid = self.isClear and isInRange(Players.LocalPlayer, target.Position, MAX_RANGE)
	if isValid ~= self.isValid then
		self.isValid = isValid
		self.highlight.FillColor = if isValid then VALID_COLOR else INVALID_COLOR
	end

	-- 1 - exp(-speed * dt) gives the same glide at any frame rate, a fixed alpha would move faster on faster screens
	local alpha = 1 - math.exp(-LERP_SPEED * deltaTime)
	local previous = self.current
	local current = if previous then previous:Lerp(target, alpha) else target
	self.current = current
	ghost:PivotTo(current)
end

function Placement.Rotate(self: Placement): ()
	-- wrapping at 4 keeps the step in the same 0 to 3 range the server rebuilds from the CFrame
	self.rotationStep = (self.rotationStep + 1) % 4
end

function Placement.Place(self: Placement): ()
	local target = self.target
	-- the client check only picks the colour and saves a wasted request, the server still checks everything again
	if not (self.ghost and target and self.isValid) then
		return
	end
	-- only the snapped target is sent, never the lerped CFrame the ghost is drawn at
	if self.moving then
		buildRequest:FireServer("Move", self.moving, target)
		self:_drop()
	else
		buildRequest:FireServer("Place", self.itemName, target)
	end
end

function Placement._activate(self: Placement): ()
	local hovered = self.hovered
	if self.mode == "Delete" then
		if hovered then
			buildRequest:FireServer("Delete", hovered)
		end
	elseif self.ghost then
		self:Place()
	elseif hovered then
		self:_pickUp(hovered)
	end
end

function Placement.Start(self: Placement): ()
	local context = Instance.new("InputContext")
	local activate = makeAction(context, "Activate", { Enum.KeyCode.MouseLeftButton, Enum.KeyCode.ButtonR2 })
	local rotate = makeAction(context, "Rotate", { Enum.KeyCode.R, Enum.KeyCode.ButtonY })
	-- Pressed doesn't fire for clicks that land on a GUI button, so clicking the hotbar never places anything
	activate.Pressed:Connect(function(): ()
		self:_activate()
	end)
	rotate.Pressed:Connect(function(): ()
		self:Rotate()
	end)
	context.Parent = script
	-- destroying the context also disconnects both Pressed events, so it's the only input object to track
	table.insert(self.cleanup, context)

	-- a build appearing or vanishing can change whether the current cell is free, so the cached check is thrown away
	local function invalidate(): ()
		self.target = nil
	end
	table.insert(self.cleanup, self.builds.ChildAdded:Connect(invalidate))
	table.insert(self.cleanup, self.builds.ChildRemoved:Connect(invalidate))

	self:_setGhost(if self.mode == "Place" then self.itemName else nil)
	-- binding one step after the camera means the ray uses this frame's camera, so the ghost never trails a frame behind
	RunService:BindToRenderStep(self.renderName, Enum.RenderPriority.Camera.Value + 1, function(deltaTime: number): ()
		self:UpdatePreview(deltaTime)
	end)
end

function Placement.Destroy(self: Placement): ()
	RunService:UnbindFromRenderStep(self.renderName)
	-- dropping first shows a half-moved build again before its ghost is removed
	self:_drop()
	for _, item in self.cleanup do
		if typeof(item) == "Instance" then
			item:Destroy()
		else
			item:Disconnect()
		end
	end
	table.clear(self.cleanup)
	-- removing the metatable makes any later method call on a destroyed placement error straight away
	setmetatable(self :: any, nil)
end

--//Server//--
local sessions: { [Player]: Session } = {}
local activeSaves = 0

local function withRetries<T>(callback: () -> T): (boolean, T?)
	for attempt = 1, MAX_ATTEMPTS do
		local success, result = pcall(callback)
		if success then
			return true, result
		end
		-- waiting longer after each failure gives the data store's request budget time to refill
		if attempt < MAX_ATTEMPTS then
			task.wait(attempt)
		end
	end
	return false, nil
end

local function spawnBuild(builds: Folder, template: Model, cframe: CFrame): ()
	local build = template:Clone()
	-- the item name rides on the build, so moves and saves never have to trust the client about what it is
	build:SetAttribute("Item", template.Name)
	build:PivotTo(cframe)
	build.Parent = builds
end

local function resolveCFrame(player: Player, session: Session, template: Model, cframe: unknown, ignore: Model?): CFrame?
	if typeof(cframe) ~= "CFrame" then
		return nil
	end
	local base = session.base
	local size = getItemSize(template)
	local relative = base.CFrame:ToObjectSpace(cframe)
	local step = getRotationStep(relative)
	-- the client's CFrame run back through the same grid math must come out unchanged, so anything off grid, tilted or between turns fails
	local expected = getGridCFrame(base, size, relative.Position, step)
	if not expected:FuzzyEq(cframe, EPSILON) then
		return nil
	end
	-- the server sees the character slightly in the past, so it allows a few studs more than the client's range
	local isValid = isInsidePlot(base, size, expected, step)
		and isInRange(player, expected.Position, MAX_RANGE + LAG_ALLOWANCE)
		and isAreaClear(session.overlapParams, expected, size, ignore)
	-- handing back the server's own CFrame means float noise in the client's copy is never what gets stored
	return if isValid then expected else nil
end

local function serializeBuilds(session: Session): { SavedBuild }
	local saved: { SavedBuild } = {}
	local halfCell = GRID_SIZE / 2
	for _, build in session.builds:GetChildren() do
		if build:IsA("Model") then
			-- saving relative to the plot lets the builds load onto whichever plot the player gets next time
			local relative = session.base.CFrame:ToObjectSpace(build:GetPivot())
			table.insert(saved, {
				item = build:GetAttribute("Item"),
				-- snapped centres always land on half cells, so counting half cells stores small whole numbers instead of long floats
				x = math.round(relative.X / halfCell),
				z = math.round(relative.Z / halfCell),
				r = getRotationStep(relative),
			})
		end
	end
	return saved
end

local function loadBuilds(session: Session, saved: { SavedBuild }): ()
	local halfCell = GRID_SIZE / 2
	for _, entry in saved do
		local template = getTemplate(entry.item)
		if template then
			local size = getItemSize(template)
			local cframe = getGridCFrame(session.base, size, Vector3.new(entry.x * halfCell, 0, entry.z * halfCell), entry.r)
			-- saved builds pass the same checks as new ones, so an item that changed size can't load inside another
			if isInsidePlot(session.base, size, cframe, entry.r) and isAreaClear(session.overlapParams, cframe, size, nil) then
				spawnBuild(session.builds, template, cframe)
			end
		end
	end
end

local function savePlayer(player: Player, session: Session): ()
	-- turning canSave off before yielding means PlayerRemoving and BindToClose can't both save the same session
	if not session.canSave then
		return
	end
	session.canSave = false
	activeSaves += 1
	local data = serializeBuilds(session)
	local success = withRetries(function(): any
		-- passing the UserId tags the key, so Roblox can erase it automatically if the player asks to be forgotten
		return buildStore:SetAsync(KEY_PREFIX .. player.UserId, data, { player.UserId })
	end)
	activeSaves -= 1
	if not success then
		warn(`Could not save builds for {player.Name}`)
	end
end

local function onBuildRequest(player: Player, action: unknown, first: unknown, second: unknown): ()
	local session = sessions[player]
	local now = os.clock()
	-- no session means their save is still loading, and the cooldown stops one client flooding the server with checks
	if not session or now - session.lastRequest < REQUEST_COOLDOWN then
		return
	end
	session.lastRequest = now

	if action == "Place" then
		local template = getTemplate(first)
		-- the cap keeps one plot from growing past what the server and a single data store key can comfortably hold
		if not template or #session.builds:GetChildren() >= MAX_BUILDS then
			return
		end
		local cframe = resolveCFrame(player, session, template, second, nil)
		if cframe then
			spawnBuild(session.builds, template, cframe)
		end
		return
	end

	-- moving and deleting only accept builds sitting directly in this player's folder, so nobody can touch another plot
	if typeof(first) ~= "Instance" or first.Parent ~= session.builds or not first:IsA("Model") then
		return
	end
	local build = first :: Model
	if action == "Delete" then
		build:Destroy()
	elseif action == "Move" then
		local template = getTemplate(build:GetAttribute("Item"))
		local cframe = if template then resolveCFrame(player, session, template, second, build) else nil
		if cframe then
			build:PivotTo(cframe)
		end
	end
end

local function onPlayerAdded(player: Player): ()
	local plot: Model? = nil
	for _, candidate in Plots:GetChildren() do
		if candidate:IsA("Model") and candidate:GetAttribute("OwnerId") == 0 then
			plot = candidate
			break
		end
	end
	if not plot then
		return
	end
	-- claiming the plot before the data store yields stops two players who join together from getting the same one
	plot:SetAttribute("OwnerId", player.UserId)
	local builds = plot:FindFirstChild("Builds") :: Folder
	local session: Session = {
		plot = plot,
		base = plot.PrimaryPart :: BasePart,
		builds = builds,
		overlapParams = makeOverlapParams(builds),
		canSave = false,
		lastRequest = 0,
	}
	local success, saved = withRetries(function(): any
		return (buildStore:GetAsync(KEY_PREFIX .. player.UserId))
	end)
	-- the player may have left while GetAsync was yielding, so their plot goes straight back to the pool
	if player.Parent ~= Players then
		plot:SetAttribute("OwnerId", 0)
		return
	end
	if success and saved then
		loadBuilds(session, saved)
	end
	-- a failed load still lets them build, but that session never saves so an outage can't overwrite their real builds
	session.canSave = success
	sessions[player] = session
end

local function onPlayerRemoving(player: Player): ()
	local session = sessions[player]
	-- no session means they left mid load, and onPlayerAdded frees the plot once its data store call returns
	if not session then
		return
	end
	savePlayer(player, session)
	sessions[player] = nil
	session.builds:ClearAllChildren()
	session.plot:SetAttribute("OwnerId", 0)
end

local function startServer(): ()
	buildRequest.OnServerEvent:Connect(onBuildRequest)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	-- anyone who joined before this ran would otherwise never get a plot
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	game:BindToClose(function(): ()
		for player, session in sessions do
			task.spawn(savePlayer, player, session)
		end
		-- counting active saves also waits on ones PlayerRemoving started, so shutdown never cuts a save off halfway
		while activeSaves > 0 do
			task.wait()
		end
	end)
end

--//Client//--
local HINTS: { [Mode]: string } = {
	Place = "Click to place   •   R to rotate   •   Q to stop",
	Move = "Click a build to pick it up, click again to set it down   •   R to rotate   •   Q to stop",
	Delete = "Click a build to remove it   •   Q to stop",
}

local function startClient(): ()
	local player = Players.LocalPlayer
	local hud = player:WaitForChild("PlayerGui"):WaitForChild("BuildHud")
	local hint = hud:WaitForChild("Hint") :: TextLabel
	local active: Placement? = nil
	local selected: GuiButton? = nil

	local function setSelected(button: GuiButton?): ()
		-- every button already holds a disabled stroke, so showing the selection is one toggle instead of restyling it
		if selected then
			(selected:FindFirstChildOfClass("UIStroke") :: UIStroke).Enabled = false
		end
		selected = button
		if button then
			(button:FindFirstChildOfClass("UIStroke") :: UIStroke).Enabled = true
		end
	end

	local function choose(button: GuiButton?): ()
		-- only one placement exists at a time, so switching tools always cleans the old one up first
		local current = active
		if current then
			current:Destroy()
			active = nil
		end
		local plot = getPlot(player)
		-- pressing the selected button again or Q turns building off, and nothing starts until the server hands out a plot
		if not button or button == selected or not plot then
			setSelected(nil)
			hint.Text = IDLE_HINT
			return
		end
		-- each button keeps its mode and item as attributes, so a new item only needs a new button with no code change
		local mode = button:GetAttribute("Mode") :: Mode
		local placement = Placement.new(plot, mode, button:GetAttribute("Item") :: string?)
		placement:Start()
		active = placement
		setSelected(button)
		hint.Text = HINTS[mode]
	end

	for _, button in hud:WaitForChild("Bar"):GetChildren() do
		if button:IsA("GuiButton") then
			button.Activated:Connect(function(): ()
				choose(button)
			end)
		end
	end

	-- the stop key gets its own context because it has to keep working while no placement exists
	local context = Instance.new("InputContext")
	makeAction(context, "StopBuilding", { Enum.KeyCode.Q, Enum.KeyCode.ButtonB }).Pressed:Connect(function(): ()
		choose(nil)
	end)
	context.Parent = script
	hint.Text = IDLE_HINT
end

--//Start//--
-- both copies run this same file, so the side it lands on decides which half starts
if RunService:IsServer() then
	startServer()
else
	startClient()
end
