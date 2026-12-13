-- hsaim.lua
-- hoodside aim assist :: executor localscript
-- hold RMB to aim at the nearest visible player inside the fov ring
-- END unloads

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = workspace

if getgenv().hsaim_loaded then
	warn("[hsaim] already loaded")
	return
end
getgenv().hsaim_loaded = true

local CONFIG = {
	AimButton = Enum.UserInputType.MouseButton2, -- Enum.UserInputType or Enum.KeyCode
	AimMode = "Hold", -- "Hold" or "Toggle"
	FOV = 140, -- pixels
	FOVMode = "Cursor", -- "Cursor" or "Center"
	Smoothness = 14, -- higher = snappier, lower = softer
	Prediction = 0.10, -- seconds of target velocity to lead with
	MaxDistance = 1500, -- studs
	TeamCheck = false,
	WallCheck = true,
	AimPart = "Head", -- falls back to HumanoidRootPart
	Sticky = true, -- keep the locked target until it leaves the ring
	ShowFOV = true,
	ShowHUD = true,
	UnloadKey = Enum.KeyCode.End,
}

local LocalPlayer = Players.LocalPlayer

---------------------------------------------------------------------------
-- drawing objects
---------------------------------------------------------------------------
local fovCircle
local hud

if Drawing then
	fovCircle = Drawing.new("Circle")
	fovCircle.NumSides = 64
	fovCircle.Thickness = 1.5
	fovCircle.Transparency = 0.55
	fovCircle.Filled = false
	fovCircle.Color = Color3.fromRGB(255, 255, 255)
	fovCircle.Visible = CONFIG.ShowFOV

	hud = Drawing.new("Text")
	hud.Size = 13
	hud.Outline = true
	hud.Center = false
	hud.Color = Color3.fromRGB(200, 200, 200)
	hud.Visible = CONFIG.ShowHUD
	hud.Text = "hsaim :: loaded"
end

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local filterList = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function referencePoint(cam)
	if CONFIG.FOVMode == "Center" then
		local vp = cam.ViewportSize
		return Vector2.new(vp.X * 0.5, vp.Y * 0.5)
	end
	return UserInputService:GetMouseLocation()
end

-- returns part, aimPos, screenDistance or nil
local function resolve(plr, cam, fov, ref)
	if plr == LocalPlayer then
		return nil
	end
	local char = plr.Character
	if not char then
		return nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health <= 0 then
		return nil
	end
	if CONFIG.TeamCheck and LocalPlayer.Team and plr.Team == LocalPlayer.Team then
		return nil
	end

	local part = char:FindFirstChild(CONFIG.AimPart)
	if not (part and part:IsA("BasePart")) then
		part = char:FindFirstChild("HumanoidRootPart")
	end
	if not (part and part:IsA("BasePart")) then
		return nil
	end

	local origin = cam.CFrame.Position
	local pos = part.Position
	local vel = part.AssemblyLinearVelocity
	if CONFIG.Prediction > 0 and vel.Magnitude > 0.01 then
		pos = pos + vel * CONFIG.Prediction
	end

	local delta = pos - origin
	local dist3d = delta.Magnitude
	if dist3d < 0.5 or dist3d > CONFIG.MaxDistance then
		return nil
	end

	local screen = cam:WorldToViewportPoint(pos)
	if screen.Z <= 0 then
		return nil
	end

	local dist = (Vector2.new(screen.X, screen.Y) - ref).Magnitude
	if dist > fov then
		return nil
	end

	if CONFIG.WallCheck then
		local hit = Workspace:Raycast(origin, delta, rayParams)
		if hit and not hit.Instance:IsDescendantOf(char) then
			return nil
		end
	end

	return part, pos, dist
end

local aiming = false
local toggled = false
local locked = nil

local function getTarget(cam, ref)
	if CONFIG.Sticky and locked then
		local part, pos = resolve(locked, cam, CONFIG.FOV * 1.35, ref)
		if part then
			return part, pos
		end
		locked = nil
	end

	local bestPlr, bestPart, bestPos, bestDist
	bestDist = math.huge
	for _, plr in ipairs(Players:GetPlayers()) do
		local part, pos, dist = resolve(plr, cam, CONFIG.FOV, ref)
		if part and dist < bestDist then
			bestPlr, bestPart, bestPos, bestDist = plr, part, pos, dist
		end
	end

	locked = bestPlr
	return bestPart, bestPos
end

---------------------------------------------------------------------------
-- render
---------------------------------------------------------------------------
local function render(dt)
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	filterList[1] = LocalPlayer.Character
	rayParams.FilterDescendantsInstances = filterList

	local ref = referencePoint(cam)
	local targetPart, targetPos
	if aiming then
		targetPart, targetPos = getTarget(cam, ref)
	end

	if fovCircle then
		fovCircle.Position = ref
		fovCircle.Radius = CONFIG.FOV
		fovCircle.Visible = CONFIG.ShowFOV
		fovCircle.Color = targetPart and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(255, 255, 255)
	end

	if targetPos then
		local origin = cam.CFrame.Position
		local delta = targetPos - origin
		if delta.Magnitude > 0.01 then
			local alpha = 1 - math.exp(-CONFIG.Smoothness * dt)
			local look = cam.CFrame.LookVector:Lerp(delta.Unit, alpha)
			if look.Magnitude > 1e-4 then
				cam.CFrame = CFrame.lookAt(origin, origin + look.Unit)
			end
		end
	end

	if hud then
		hud.Visible = CONFIG.ShowHUD
		hud.Text = string.format("hsaim :: %s :: %s", aiming and "aim" or "idle", targetPart and "lock" or "sweep")
		hud.Color = targetPart and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(200, 200, 200)
		hud.Position = Vector2.new(12, cam.ViewportSize.Y - 24)
	end
end

---------------------------------------------------------------------------
-- input
---------------------------------------------------------------------------
local function isAimInput(input)
	local b = CONFIG.AimButton
	if typeof(b) ~= "EnumItem" then
		return false
	end
	if b.EnumType == Enum.KeyCode then
		return input.KeyCode == b
	end
	return input.UserInputType == b
end

local unload
local inputBeganConn
local inputEndedConn
local focusConn
local RENDER_BIND = "hsaim_render"
local boundOK = false
local renderConn

inputBeganConn = UserInputService.InputBegan:Connect(function(input, processed)
	if isAimInput(input) then
		if CONFIG.AimMode == "Toggle" then
			if not processed then
				toggled = not toggled
				aiming = toggled
			end
		elseif not processed then
			aiming = true
		end
		return
	end
	if input.KeyCode == CONFIG.UnloadKey and not processed then
		unload()
	end
end)

inputEndedConn = UserInputService.InputEnded:Connect(function(input)
	if CONFIG.AimMode ~= "Toggle" and isAimInput(input) then
		aiming = false
	end
end)

focusConn = UserInputService.WindowFocusReleased:Connect(function()
	aiming = false
end)

---------------------------------------------------------------------------
-- teardown
---------------------------------------------------------------------------
unload = function()
	if not getgenv().hsaim_loaded then
		return
	end
	getgenv().hsaim_loaded = nil

	aiming = false
	toggled = false
	locked = nil

	if boundOK then
		pcall(function()
			RunService:UnbindFromRenderStep(RENDER_BIND)
		end)
	end
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if inputBeganConn then
		inputBeganConn:Disconnect()
	end
	if inputEndedConn then
		inputEndedConn:Disconnect()
	end
	if focusConn then
		focusConn:Disconnect()
	end
	if fovCircle then
		fovCircle:Remove()
		fovCircle = nil
	end
	if hud then
		hud:Remove()
		hud = nil
	end

	print("[hsaim] unloaded")
end

---------------------------------------------------------------------------
-- start
---------------------------------------------------------------------------
boundOK = pcall(function()
	RunService:BindToRenderStep(RENDER_BIND, Enum.RenderPriority.Camera.Value + 1, render)
end)

if not boundOK then
	renderConn = RunService.RenderStepped:Connect(render)
end

print("[hsaim] loaded - hold RMB to aim, END to unload")
