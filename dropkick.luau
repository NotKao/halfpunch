local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local SPEED = 21.5
local LOCK_DIRECTION = false -- true = straight line, false = follows camera
local HOLD_TIME = 0.4        -- seconds to hold before the button can be dragged

local AIM_FOOT = true            -- one random foot points forward
local FOOT_FORWARD_AMOUNT = 0.5  -- 0 = hanging down, 1 = fully pointing forward
local ALIGN_TORQUE = 20000       -- how strongly the leg is steered
local ALIGN_RESPONSIVENESS = 25  -- how fast it turns

local active = false
local positionLocked = false
local connection
local touchConnections = {}
local aligns = {}
local direction = Vector3.zero

local LEG_PARTS = {
	Left = { "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "Left Leg" },
	Right = { "RightUpperLeg", "RightLowerLeg", "RightFoot", "Right Leg" },
}

-- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "DropkickGui"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local button = Instance.new("TextButton")
button.Name = "Dropkick"
button.Text = "Dropkick"
button.Size = UDim2.new(0, 64, 0, 64)
button.Position = UDim2.new(1, -90, 0.5, -32)
button.BackgroundColor3 = Color3.fromRGB(200, 50, 50)
button.TextColor3 = Color3.new(1, 1, 1)
button.TextScaled = true
button.Font = Enum.Font.GothamBold
button.AutoButtonColor = false
button.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(1, 0) -- fully round
corner.Parent = button

local padding = Instance.new("UIPadding")
padding.PaddingLeft = UDim.new(0, 8)
padding.PaddingRight = UDim.new(0, 8)
padding.PaddingTop = UDim.new(0, 8)
padding.PaddingBottom = UDim.new(0, 8)
padding.Parent = button

-- Small lock button
local lockButton = Instance.new("TextButton")
lockButton.Name = "LockPosition"
lockButton.Text = "🔓"
lockButton.Size = UDim2.new(0, 26, 0, 26)
lockButton.BackgroundColor3 = Color3.fromRGB(60, 60, 70)
lockButton.TextColor3 = Color3.new(1, 1, 1)
lockButton.TextScaled = true
lockButton.Font = Enum.Font.GothamBold
lockButton.AutoButtonColor = false
lockButton.Parent = gui

local lockCorner = Instance.new("UICorner")
lockCorner.CornerRadius = UDim.new(1, 0)
lockCorner.Parent = lockButton

local lockPadding = Instance.new("UIPadding")
lockPadding.PaddingLeft = UDim.new(0, 4)
lockPadding.PaddingRight = UDim.new(0, 4)
lockPadding.PaddingTop = UDim.new(0, 4)
lockPadding.PaddingBottom = UDim.new(0, 4)
lockPadding.Parent = lockButton

-- Keep the lock button attached to Dropkick
local function updateAttachedPositions()
	local p = button.Position
	lockButton.Position = UDim2.new(
		p.X.Scale, p.X.Offset + 50,
		p.Y.Scale, p.Y.Offset - 10
	)
end
updateAttachedPositions()
button:GetPropertyChangedSignal("Position"):Connect(updateAttachedPositions)

lockButton.Activated:Connect(function()
	positionLocked = not positionLocked
	if positionLocked then
		lockButton.Text = "🔒"
		lockButton.BackgroundColor3 = Color3.fromRGB(70, 110, 170)
	else
		lockButton.Text = "🔓"
		lockButton.BackgroundColor3 = Color3.fromRGB(60, 60, 70)
	end
end)

-- Orientation for a leg: blends between hanging down and pointing along `dir`
local function legOrientation(dir)
	local right = dir:Cross(Vector3.yAxis)
	if right.Magnitude < 0.05 then
		right = camera.CFrame.RightVector
	end
	right = right.Unit
	local upRef = right:Cross(dir)

	local pointingForward = CFrame.fromMatrix(Vector3.zero, right, -dir, -upRef)
	local hanging = CFrame.new()
	return hanging:Lerp(pointingForward, FOOT_FORWARD_AMOUNT)
end

local function clearAligns()
	for _, obj in ipairs(aligns) do
		obj:Destroy()
	end
	table.clear(aligns)
end

local function stop()
	active = false
	button.BackgroundColor3 = Color3.fromRGB(200, 50, 50)

	if connection then
		connection:Disconnect()
		connection = nil
	end

	for _, c in ipairs(touchConnections) do
		c:Disconnect()
	end
	table.clear(touchConnections)

	clearAligns()
end

local function hookTouch(part)
	if not part:IsA("BasePart") then return end

	table.insert(touchConnections, part.Touched:Connect(function(hit)
		if not active then return end

		local model = hit:FindFirstAncestorOfClass("Model")
		local otherPlayer = model and Players:GetPlayerFromCharacter(model)

		if otherPlayer and otherPlayer ~= player then
			stop()
		end
	end))
end

local function start()
	local char = player.Character
	if not (char and char:FindFirstChild("HumanoidRootPart")) then return end

	active = true
	button.BackgroundColor3 = Color3.fromRGB(50, 180, 80)
	direction = camera.CFrame.LookVector

	-- Stop when any part of my character touches another player
	for _, part in ipairs(char:GetDescendants()) do
		hookTouch(part)
	end
	table.insert(touchConnections, char.DescendantAdded:Connect(hookTouch))

	-- Pick a random leg to point forward
	local steered = {}
	if AIM_FOOT then
		local side = math.random(1, 2) == 1 and "Left" or "Right"
		for _, name in ipairs(LEG_PARTS[side]) do
			local part = char:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				local att = Instance.new("Attachment")
				att.Name = "DropkickAimAttachment"
				att.Parent = part

				local align = Instance.new("AlignOrientation")
				align.Name = "DropkickAim"
				align.Mode = Enum.OrientationAlignmentMode.OneAttachment
				align.Attachment0 = att
				align.RigidityEnabled = false
				align.MaxTorque = ALIGN_TORQUE
				align.Responsiveness = ALIGN_RESPONSIVENESS
				align.Parent = part

				table.insert(aligns, att)
				table.insert(aligns, align)
				table.insert(steered, align)
			end
		end
	end

	connection = RunService.Heartbeat:Connect(function()
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not root then
			stop()
			return
		end

		local dir = LOCK_DIRECTION and direction or camera.CFrame.LookVector
		root.AssemblyLinearVelocity = dir * SPEED

		if #steered > 0 then
			local orientation = legOrientation(dir)
			for _, align in ipairs(steered) do
				if align.Parent then
					align.CFrame = orientation
				end
			end
		end
	end)
end

-- Press-and-hold to drag (when unlocked), quick tap to toggle
local pressing = false
local holdReady = false
local cancelled = false
local pressId = 0
local dragInput, dragStart, startPos

button.InputBegan:Connect(function(input)
	if input.UserInputType ~= Enum.UserInputType.Touch
		and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end

	pressing = true
	holdReady = false
	cancelled = false
	dragInput = input
	dragStart = input.Position
	startPos = button.Position

	pressId += 1
	local myId = pressId

	-- Dragging is only possible while the position is unlocked
	if not positionLocked then
		task.delay(HOLD_TIME, function()
			if pressing and pressId == myId and not cancelled and not positionLocked then
				holdReady = true
				button.BackgroundTransparency = 0.4 -- shows it's ready to drag
			end
		end)
	end

	input.Changed:Connect(function()
		if input.UserInputState == Enum.UserInputState.End then
			pressing = false
			button.BackgroundTransparency = 0

			-- Only a quick, still tap toggles
			if not holdReady and not cancelled then
				if active then stop() else start() end
			end
			holdReady = false
		end
	end)
end)

UserInputService.InputChanged:Connect(function(input)
	if not pressing or input ~= dragInput then return end

	local delta = input.Position - dragStart

	if not holdReady then
		-- Moved before the hold finished (or locked): ignore this press entirely
		if delta.Magnitude > 8 then
			cancelled = true
		end
		return
	end

	button.Position = UDim2.new(
		startPos.X.Scale, startPos.X.Offset + delta.X,
		startPos.Y.Scale, startPos.Y.Offset + delta.Y
	)
end)

-- Reset on respawn
player.CharacterAdded:Connect(function()
	stop()
end)
