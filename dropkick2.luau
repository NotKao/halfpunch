local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

local SPEED = 160
local LOCK_DIRECTION = false -- true = straight line, false = follows camera
local HOLD_TIME = 0.4        -- seconds to hold before the button can be dragged

local AIM_FEET = true            -- both feet point forward
local FOOT_FORWARD_AMOUNT = 1    -- 0 = hanging down, 1 = fully pointing forward
local LEAN_BACK = true           -- torso leans back so the legs are in front
local TORSO_LEAN_AMOUNT = 1      -- 0 = upright, 1 = fully leaned back
local ALIGN_TORQUE = 20000       -- how strongly parts are steered
local ALIGN_RESPONSIVENESS = 25  -- how fast they turn

-- Hit detection
local HIT_PADDING = 1              -- extra studs around each part so fast parts don't skip through
local INCLUDE_ACCESSORIES = true   -- hats, hair, backpacks etc. also count

-- Parts of MY character that can NOT trigger a hit (hands and arms)
local EXCLUDED_PARTS = {
	-- R15
	LeftUpperArm = true, LeftLowerArm = true, LeftHand = true,
	RightUpperArm = true, RightLowerArm = true, RightHand = true,
	-- R6
	["Left Arm"] = true, ["Right Arm"] = true,
}

-- Anti-knockback: other players' bodies can't physically push you (client-side only).
-- Restored automatically after the freeze/drift.
local NO_PUSH_FROM_PLAYERS = true

-- Hit-stop (freeze + washed-out screen, then instant cut back to normal)
local HITSTOP_ENABLED = true
local FREEZE_SELF_CLIENT_SIDE = true -- you freeze ONLY on your screen (frozen camera + frozen copy of you). Your real character is never anchored/paused, so others don't see you freeze
local PIN_SELF_DURING_FREEZE = true  -- holds your real character at the hit spot using a physics constraint (NO CFrame/teleport writes, anti-tp safe)
local PIN_RESPONSIVENESS = 200       -- how hard it holds the hit spot (higher = tighter)
local FREEZE_TIME = 0.6          -- seconds everyone is frozen (used if not matching the sound)
local WASH_BRIGHTNESS = 0.5      -- higher = brighter
local WASH_CONTRAST = -0.15      -- lower = flatter, more washed out
local WASH_SATURATION = -0.1     -- lower = less color

-- Post-freeze drift (a small slide from the hit spot that fades out, then control is yours again)
local POST_FREEZE_DRIFT = true
local DRIFT_START_FRACTION = 0.1  -- starting drift speed as a fraction of SPEED (0.1 = 16 studs/sec). Higher = longer slide
local DRIFT_TIME = 0.35           -- seconds for the drift to fade to 0

-- Sounds
local HIT_SOUND_ID = 81202220081219
local RELEASE_SOUND_ID = 18694762392
local SOUND_VOLUME = 1

local MATCH_FREEZE_TO_HIT_SOUND = true -- freeze lasts as long as the hit sound
local MIN_FREEZE = 0.25
local MAX_FREEZE = 1.5
local RELEASE_LEAD = 0 -- seconds the release sound plays BEFORE the cut (try 0.05)

local active = false
local positionLocked = false
local hitStopping = false
local connection
local touchConnections = {}
local aligns = {}
local direction = Vector3.zero
local lastDir = Vector3.zero -- direction I was travelling the moment before the hit

local savedCollide = {}   -- other players' parts -> original CanCollide
local collisionToken = 0  -- invalidates stale delayed restores

local LEG_PARTS = {
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
	"RightUpperLeg", "RightLowerLeg", "RightFoot",
	"Left Leg", "Right Leg", -- R6
}

local TORSO_PARTS = {
	"UpperTorso", "LowerTorso", "Torso", -- R15 and R6
}

-- Sounds (client-side only)
local function makeSound(id)
	if id == 0 then return nil end

	local sound = Instance.new("Sound")
	sound.SoundId = "rbxassetid://" .. tostring(id)
	sound.Volume = SOUND_VOLUME
	sound.Looped = false
	sound.Parent = SoundService
	return sound
end

local hitSound = makeSound(HIT_SOUND_ID)
local releaseSound = makeSound(RELEASE_SOUND_ID)

-- Preload so there's no delay on the first hit
task.spawn(function()
	local list = {}
	if hitSound then table.insert(list, hitSound) end
	if releaseSound then table.insert(list, releaseSound) end
	if #list > 0 then
		pcall(function()
			ContentProvider:PreloadAsync(list)
		end)
	end
end)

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

-- Washout effect (only affects the 3D world, not GUI; client-side only)
local washout = Instance.new("ColorCorrectionEffect")
washout.Name = "DropkickWashout"
washout.Brightness = WASH_BRIGHTNESS
washout.Contrast = WASH_CONTRAST
washout.Saturation = WASH_SATURATION
washout.Enabled = false
washout.Parent = Lighting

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

-- Other players' bodies stop colliding with me (local only), so a hit can't knock me away
local function disableOthersCollision()
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player and plr.Character then
			for _, d in ipairs(plr.Character:GetDescendants()) do
				if d:IsA("BasePart") and savedCollide[d] == nil then
					savedCollide[d] = d.CanCollide
					d.CanCollide = false
				end
			end
		end
	end
end

local function restoreOthersCollision()
	for part, value in pairs(savedCollide) do
		if part.Parent then
			part.CanCollide = value
		end
	end
	table.clear(savedCollide)
end

-- Freezes ONLY my own view: frozen camera + a frozen local copy of my character.
-- My real character is never anchored and its animations are never paused.
-- It is held at the hit spot by a physics constraint (no CFrame writes, so anti-teleport
-- has nothing to flag) and its velocity is zeroed every step.
-- Returns a function that undoes everything.
local function freezeSelfClientSide()
	local char = player.Character
	if not char then
		return function() end
	end

	local root = char:FindFirstChild("HumanoidRootPart")

	-- Kill all momentum right now
	if root then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end

	-- Hold the real character at the hit spot (constraint, not teleport)
	local pinAttachment, pinAlign, pinSteppedConn, pinHeartbeatConn
	if PIN_SELF_DURING_FREEZE and root then
		pinAttachment = Instance.new("Attachment")
		pinAttachment.Name = "DropkickPinAttachment"
		pinAttachment.Parent = root

		pinAlign = Instance.new("AlignPosition")
		pinAlign.Name = "DropkickPin"
		pinAlign.Mode = Enum.PositionAlignmentMode.OneAttachment
		pinAlign.Attachment0 = pinAttachment
		pinAlign.Position = root.Position
		pinAlign.ApplyAtCenterOfMass = true
		pinAlign.RigidityEnabled = false
		pinAlign.MaxForce = math.huge
		pinAlign.MaxVelocity = math.huge
		pinAlign.Responsiveness = PIN_RESPONSIVENESS
		pinAlign.Parent = root

		local function zeroMotion()
			if root.Parent then
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
			end
		end
		pinSteppedConn = RunService.Stepped:Connect(zeroMotion)
		pinHeartbeatConn = RunService.Heartbeat:Connect(zeroMotion)
	end

	-- Freeze the camera
	local savedCamType = camera.CameraType
	local savedCamCF = camera.CFrame
	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = savedCamCF

	-- Frozen local-only copy of me
	local ghost
	local wasArchivable = char.Archivable
	char.Archivable = true
	ghost = char:Clone()
	char.Archivable = wasArchivable

	if ghost then
		for _, d in ipairs(ghost:GetDescendants()) do
			if d:IsA("LuaSourceContainer") then
				d:Destroy()
			elseif d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanTouch = false
				d.CanQuery = false
			end
		end
		local ghostHum = ghost:FindFirstChildOfClass("Humanoid")
		if ghostHum then
			ghostHum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		end
		ghost.Parent = workspace
	end

	-- Hide my real character on my screen only (LocalTransparencyModifier never replicates)
	local savedLTM = {}
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") then
			savedLTM[d] = d.LocalTransparencyModifier
		end
	end

	local hold = RunService.RenderStepped:Connect(function()
		camera.CFrame = savedCamCF
		for part in pairs(savedLTM) do
			if part.Parent then
				part.LocalTransparencyModifier = 1
			end
		end
	end)

	return function()
		hold:Disconnect()

		if pinSteppedConn then pinSteppedConn:Disconnect() end
		if pinHeartbeatConn then pinHeartbeatConn:Disconnect() end
		if pinAlign then pinAlign:Destroy() end
		if pinAttachment then pinAttachment:Destroy() end
		if root and root.Parent then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end

		for part, value in pairs(savedLTM) do
			if part.Parent then
				part.LocalTransparencyModifier = value
			end
		end

		if ghost then
			ghost:Destroy()
		end

		if savedCamType == Enum.CameraType.Scriptable then
			camera.CameraType = Enum.CameraType.Custom
		else
			camera.CameraType = savedCamType
		end
	end
end

-- Right after unfreezing: a small slide from the hit spot in the direction I was
-- travelling, fading smoothly to 0, then control goes back to normal.
-- Gravity (Y) is left alone. Starting a new dropkick cancels the drift immediately.
local function driftSelf(travelDir)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return end

	-- Horizontal direction only, so looking up/down doesn't launch you
	local flat = Vector3.new(travelDir.X, 0, travelDir.Z)
	if flat.Magnitude < 0.05 then return end
	flat = flat.Unit

	local startSpeed = SPEED * DRIFT_START_FRACTION
	local startTime = os.clock()
	local conn
	conn = RunService.Heartbeat:Connect(function()
		local t = (os.clock() - startTime) / DRIFT_TIME
		if active or not root.Parent or t >= 1 then
			conn:Disconnect()
			return
		end

		local speed = startSpeed * (1 - t) -- fades out linearly
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = flat * speed + Vector3.new(0, v.Y, 0)
		root.AssemblyAngularVelocity = Vector3.zero
	end)
end

-- ULTRAKILL-style hit-stop: freeze everyone else (locally) + washed-out screen, then instant cut back
local function hitStop()
	if hitStopping then return end
	hitStopping = true

	local hitDir = lastDir -- remember which way I was travelling when I hit

	local savedAnchored = {}
	local savedCFrames = {}
	local savedTracks = {}

	-- Freeze every OTHER player's character on my screen only
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player then
			local char = plr.Character
			if char then
				for _, d in ipairs(char:GetDescendants()) do
					if d:IsA("BasePart") then
						savedAnchored[d] = d.Anchored
						savedCFrames[d] = d.CFrame
						d.Anchored = true
					end
				end

				-- Pause their animations on my screen too
				local hum = char:FindFirstChildOfClass("Humanoid")
				local animator = hum and hum:FindFirstChildOfClass("Animator")
				if animator then
					for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
						savedTracks[track] = track.Speed
						track:AdjustSpeed(0)
					end
				end
			end
		end
	end

	-- Freeze myself on my screen only (camera + frozen copy), held at the hit spot
	local restoreSelf
	if FREEZE_SELF_CLIENT_SIDE then
		restoreSelf = freezeSelfClientSide()
	end

	-- Hold everyone else in place in case network updates try to move them
	local hold = RunService.RenderStepped:Connect(function()
		for part, cf in pairs(savedCFrames) do
			if part.Parent then
				part.CFrame = cf
			end
		end
	end)

	-- Washout and the hit sound start at the same moment as the freeze
	washout.Enabled = true
	if hitSound then
		hitSound:Play()
	end

	-- Freeze length: match the hit sound, or fall back to FREEZE_TIME
	local freeze = FREEZE_TIME
	if MATCH_FREEZE_TO_HIT_SOUND and hitSound and hitSound.IsLoaded and hitSound.TimeLength > 0 then
		freeze = math.clamp(hitSound.TimeLength, MIN_FREEZE, MAX_FREEZE)
	end

	task.wait(math.max(freeze - RELEASE_LEAD, 0))
	if releaseSound then
		releaseSound:Play()
	end
	task.wait(RELEASE_LEAD)

	-- Instant cut back to normal: screen and everyone unfreeze together
	washout.Enabled = false
	if hitSound then
		hitSound:Stop()
	end

	if restoreSelf then
		restoreSelf()
	end

	if POST_FREEZE_DRIFT then
		driftSelf(hitDir)
	end

	hold:Disconnect()
	for part, wasAnchored in pairs(savedAnchored) do
		if part.Parent then
			part.Anchored = wasAnchored
		end
	end
	for track, speed in pairs(savedTracks) do
		pcall(function()
			track:AdjustSpeed(speed)
		end)
	end

	-- Give other players their collisions back once the drift is over
	local token = collisionToken
	task.delay(POST_FREEZE_DRIFT and DRIFT_TIME or 0, function()
		if collisionToken == token then
			restoreOthersCollision()
		end
	end)

	hitStopping = false
end

-- Full "legs forward, body leaned back" orientation along `dir`
local function forwardOrientation(dir)
	local right = dir:Cross(Vector3.yAxis)
	if right.Magnitude < 0.05 then
		right = camera.CFrame.RightVector
	end
	right = right.Unit
	local upRef = right:Cross(dir)
	return CFrame.fromMatrix(Vector3.zero, right, -dir, -upRef)
end

local function clearAligns()
	for _, obj in ipairs(aligns) do
		obj:Destroy()
	end
	table.clear(aligns)
end

-- keepNoCollide = true when a hit-stop is about to run (it restores collisions itself)
local function stop(keepNoCollide)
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

	if not keepNoCollide then
		restoreOthersCollision()
	end
end

local function hookTouch(part)
	if not part:IsA("BasePart") or EXCLUDED_PARTS[part.Name] then return end

	table.insert(touchConnections, part.Touched:Connect(function(hit)
		if not active then return end

		local model = hit:FindFirstAncestorOfClass("Model")
		local otherPlayer = model and Players:GetPlayerFromCharacter(model)

		if otherPlayer and otherPlayer ~= player then
			stop(HITSTOP_ENABLED)
			if HITSTOP_ENABLED then
				task.spawn(hitStop)
			end
		end
	end))
end

-- Checks my character's parts (except hands/arms) for overlap with other players
local function checkHit(char)
	local targets = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player and plr.Character then
			table.insert(targets, plr.Character)
		end
	end
	if #targets == 0 then return false end

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = targets

	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart")
			and not EXCLUDED_PARTS[part.Name]
			and (INCLUDE_ACCESSORIES or not part:FindFirstAncestorOfClass("Accessory")) then
			local size = part.Size + Vector3.one * HIT_PADDING
			if #workspace:GetPartBoundsInBox(part.CFrame, size, params) > 0 then
				return true
			end
		end
	end
	return false
end

local function createAlign(part)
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
	return align
end

local function start()
	local char = player.Character
	if not (char and char:FindFirstChild("HumanoidRootPart")) then return end

	collisionToken += 1 -- cancels any pending collision restore from the last hit
	active = true
	button.BackgroundColor3 = Color3.fromRGB(50, 180, 80)
	direction = camera.CFrame.LookVector

	-- Stop when any non-excluded part of my character touches another player
	for _, part in ipairs(char:GetDescendants()) do
		hookTouch(part)
	end
	table.insert(touchConnections, char.DescendantAdded:Connect(hookTouch))

	-- Steer the legs forward and lean the torso back
	local legAligns = {}
	local torsoAligns = {}

	if AIM_FEET then
		for _, name in ipairs(LEG_PARTS) do
			local part = char:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				table.insert(legAligns, createAlign(part))
			end
		end
	end

	if LEAN_BACK then
		for _, name in ipairs(TORSO_PARTS) do
			local part = char:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				table.insert(torsoAligns, createAlign(part))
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

		if NO_PUSH_FROM_PLAYERS then
			disableOthersCollision()
		end

		local dir = LOCK_DIRECTION and direction or camera.CFrame.LookVector
		lastDir = dir
		root.AssemblyLinearVelocity = dir * SPEED

		-- Body overlap check (everything except hands/arms)
		if checkHit(character) then
			stop(HITSTOP_ENABLED)
			if HITSTOP_ENABLED then
				task.spawn(hitStop)
			end
			return
		end

		local full = forwardOrientation(dir)

		if #legAligns > 0 then
			local legCF = CFrame.new():Lerp(full, FOOT_FORWARD_AMOUNT)
			for _, align in ipairs(legAligns) do
				if align.Parent then
					align.CFrame = legCF
				end
			end
		end

		if #torsoAligns > 0 then
			local torsoCF = CFrame.new():Lerp(full, TORSO_LEAN_AMOUNT)
			for _, align in ipairs(torsoAligns) do
				if align.Parent then
					align.CFrame = torsoCF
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
