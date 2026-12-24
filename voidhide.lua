--[[
	VoidHide -- draggable menu + jitter teleport + rage tab + aim tab
	LocalScript: StarterPlayerScripts, or executor local context
	RightShift: toggle menu

	Main tab
	  Feature ON  : every pin tick throws the character to a fresh
	                random point inside a disk of radius "Jitter Radius",
	                at a random height and random orientation, with a
	                randomized interval. Independent samples, no pattern.
	  Full Vertical (optional): Y is sampled from the deepest safe
	                point (just above FallenPartsDestroyHeight) up to
	                the sky ceiling, so ticks land under the map too.
	  Velocity Noise (optional): unanchors, zeroes gravity, and feeds
	                random replicated velocity so remote interpolation
	                extrapolates in the wrong direction too.
	  Feature OFF : restores the last grounded position, unanchors,
	                and returns the humanoid to normal behavior.
	  Camera Park : optional. with Auto Cam ON, the view parks when
	                the feature turns on and follows again when it
	                turns off. with Auto Cam OFF the camera always
	                follows, whatever the feature is doing. while
	                parked the rotation is rebuilt from raw mouse
	                input only, so no script, respawn, tp or
	                first-person head lock can turn the view.
	                Cam Sens tunes the look speed while parked.

	Rage tab
	  Rage ON     : pins the character to the selected player so hit
	                validation sees you in range. Contact mode sits
	                inside their hitbox, collision and CanQuery off so
	                your own rays reach them. Lead Target offsets by
	                recent history velocity + ping, Face Target aims
	                your root at them. Auto-switches on death.
	  Blink ON    : hidden far out by default; exposed on the target
	                only for a short window sized to ping, then gone
	                again. Heartbeat-driven with random phase and
	                heavy-tailed hidden duration (occasional bait
	                pause). Hold BlinkHoldKey (default E) to force a
	                clean expose, or fire (left click) for a short
	                attack pop. Timer-exposed frames sometimes write
	                a far decoy instead of the pin, and RageFace yaw
	                is scrambled off the clean target vector. Uses
	                the position history ring buffer so a blip out
	                still leaves no smooth track.
	  Ground Bob  : place the visible point a few studs under the
	                floor under the target, or a few studs over it.

	Panic: End restores hooks, gravity, collision, camera, CFrame
	and destroys the UI in one call. Config never arms features on
	load (Enabled / AimOn / SilentOn stay off until toggled).

	Aim tab
	  Aimbot ON   : camera lock to the nearest player inside the FOV
	                cone, or to the hand-picked focus. Smooth slides
	                the camera in, Prediction leads by velocity.
	                Anything aimed with the camera or mouse ray follows.
	  Silent ON   : hooks FireServer/InvokeServer and swaps any target
	                argument (part, CFrame, Vector3, table) belonging
	                to another player for the target's part, so the
	                shot lands without moving your view.

	Cfg tab
	  JSON text   : the persisted config as one JSON object in a box.
	                Export fills it from live state, Copy copies it,
	                Paste pulls the clipboard in, Apply loads pasted
	                JSON (same keys/clamps as the file loader, never
	                arms Feature/Aimbot/Silent). Save File / Load File
	                read and write VoidHide_config.json.

	Position readout sits to the right of the menu.
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
if not player then
	error("[VoidHide] Players.LocalPlayer is nil -- run this client-side, not on the server")
end

-- ============================================================
-- state (sliders write here, teleport loop reads here)
-- ============================================================
local state = {
	Enabled       = false,  -- jitter on/off (never armed by config)
	Distance      = 2e7,    -- jitter disk radius, X/Z (max: far enough to out-ghost far hiders)
	Height        = 500,    -- base Y position
	HeightJitter  = 2000,   -- random +/- Y spread
	FullVertical  = true,   -- sample Y from underground to sky
	Depth         = 3000,   -- how far below Y=0 the band reaches
	PinRate       = 0.03,   -- seconds between jitter ticks
	Keybind       = Enum.KeyCode.V,   -- toggle key
	VelocityNoise = false,  -- replicate random velocity too
	AutoCam       = false,  -- park on feature on, follow on feature off
	CamSens       = 100,    -- parked look speed, percent of measured
	RageOn        = false,  -- rage mode on/off
	RageRadius    = 6,      -- orbit radius around target
	RageTarget    = nil,    -- Player
	RageContact   = true,   -- pin inside the hitbox, no orbit
	RageSpread    = 0.75,   -- 3-axis micro-jitter while in contact
	RageVertical  = 2,      -- bob around the floor: slightly under or over
	RagePulse     = true,   -- blink: hidden mostly, short expose
	PulseEvery    = 180,    -- ms hidden between exposures
	PulseStay     = 40,     -- ms exposed (ping raises the floor)
	BlinkHoldKey  = Enum.KeyCode.E, -- hold to force a clean expose (not persisted)
	BlinkHeld     = false,  -- runtime only: hold key currently down
	BlinkPopUntil = 0,      -- runtime only: attack-triggered expose deadline
	BlinkDecoy    = 0.25,   -- chance a timer-exposed frame writes a far decoy
	RageLead      = false,  -- offset by the target's velocity
	RageLeadTime  = 0.12,   -- seconds of lead
	RageFace      = true,   -- look at the target (weapon/hit direction)
	RageAutoSwitch= true,   -- full rage: roll to the next live player on death

	-- Aim tab (universal ragebot: camera aimbot + silent aim on remotes)
	AimOn         = false,  -- camera lock
	SilentOn      = false,  -- rewrite remote target args
	AimTarget     = nil,    -- nil = auto (nearest to crosshair)
	AimPart       = "Head", -- Head / Torso / Root
	AimFov        = 90,     -- degrees, camera aimbot cone
	AimSmooth     = 4,      -- 1 = snap, higher = slower
	AimPredict    = 0.1,    -- seconds of velocity lead
	AimWall       = true,   -- skip targets behind geometry
	AimTeam       = true,   -- skip teammates
	SilentVec     = false,  -- also rewrite CFrame/Vector3 args (movement remotes)
	SilentDebug   = false,  -- print every remote call and its arguments

	_ui           = {},     -- internal: post-import widget refreshers (never saved)
}

-- silent aim needs to find parts fast on every remote call
local AimRange = 1000

-- ============================================================
-- config persistence
-- every setting that survives a restart is listed here with its
-- clamp range. executors expose readfile/writefile/isfile; studio
-- does not, so each call is guarded and the script just runs on
-- defaults there. writes are debounced to one per second.
-- ============================================================
local CONFIG_FILE = "VoidHide_config.json"

local CONFIG_KEYS = {
	{ "Distance",      "number", 1e6, 2e7 },
	{ "Height",        "number", 0, 10000 },
	{ "HeightJitter",  "number", 0, 10000 },
	{ "FullVertical",  "boolean" },
	{ "Depth",         "number", 0, 10000 },
	{ "PinRate",       "number", 0.01, 1.0 },
	{ "VelocityNoise", "boolean" },
	{ "AutoCam",       "boolean" },
	{ "CamSens",       "number", 25, 300 },
	{ "RageRadius",    "number", 0, 20 },
	{ "RageContact",   "boolean" },
	{ "RageSpread",    "number", 0, 3 },
	{ "RageVertical",  "number", 0, 20 },
	{ "RagePulse",     "boolean" },
	{ "PulseEvery",    "number", 60, 2000 },
	{ "PulseStay",     "number", 20, 300 },
	{ "RageLead",      "boolean" },
	{ "RageFace",      "boolean" },
	{ "AimPart",       "part" },
	{ "AimFov",        "number", 1, 180 },
	{ "AimSmooth",     "number", 1, 20 },
	{ "AimPredict",    "number", 0, 0.5 },
	{ "AimWall",       "boolean" },
	{ "AimTeam",       "boolean" },
	{ "SilentVec",     "boolean" },
	{ "SilentDebug",   "boolean" },
}

local AIM_PART_SET = { Head = true, Torso = true, Root = true }

-- forward declared: sliders and toggles mark the file dirty below
local configDirty = false
local function markDirty()
	configDirty = true
end

-- cleared by panic so every background loop and hook unwinds
local alive = true

-- remote-call log, rendered in the menu and copyable. capped so a
-- chatty game cannot grow it without bound; identical consecutive
-- lines collapse to (xN) so a 60hz movement remote cannot flood it
local debugLines = {}
local lastDebugMsg, lastDebugCount, lastDebugIndex = nil, 0, 0

local function resetLog()
	table.clear(debugLines)
	lastDebugMsg, lastDebugCount, lastDebugIndex = nil, 0, 0
end

local function logDebug(msg)
	if msg == lastDebugMsg then
		lastDebugCount = lastDebugCount + 1
		if lastDebugIndex > 0 then
			debugLines[lastDebugIndex] = string.format("%s  (x%d)", msg, lastDebugCount)
		end
		return
	end

	lastDebugMsg, lastDebugCount = msg, 1
	if #debugLines >= 200 then
		table.remove(debugLines, 1)
		lastDebugIndex = lastDebugIndex - 1
	end
	debugLines[#debugLines + 1] = msg
	lastDebugIndex = #debugLines
	print(msg)
end

-- assigned by the silent aim block: installs or removes the mouse
-- spoof hook so an idle feature costs nothing
local setSilentActive = function() end

-- assigned by the silent aim block: restores the raw metatable for panic
local uninstallHooks = function() end

-- assigned by the aim runtime once the camera handle exists
local setCamLock = function() end

-- assigned by the camera button once its label exists
local refreshCamFromState = function() end

-- assigned by the camera button: parks when auto is on and the
-- feature is jittering, follows otherwise
local applyCamPolicy = function() end

local function loadConfig()
	if type(readfile) ~= "function" then return false end
	if type(isfile) == "function" then
		local ok, exists = pcall(isfile, CONFIG_FILE)
		if not ok or not exists then return false end
	end

	local okRead, raw = pcall(readfile, CONFIG_FILE)
	if not okRead or type(raw) ~= "string" or raw == "" then return false end

	local okDec, data = pcall(function()
		return game:GetService("HttpService"):JSONDecode(raw)
	end)
	if not okDec or type(data) ~= "table" then return false end

	for _, spec in ipairs(CONFIG_KEYS) do
		local name, kind = spec[1], spec[2]
		local v = data[name]
		if kind == "number" then
			if type(v) == "number" and v == v then   -- rejects NaN
				state[name] = math.clamp(v, spec[3], spec[4])
			end
		elseif kind == "boolean" then
			if type(v) == "boolean" then
				state[name] = v
			end
		elseif kind == "part" then
			if type(v) == "string" and AIM_PART_SET[v] then
				state.AimPart = v
			end
		end
	end

	if type(data.Keybind) == "string" then
		local okCode, code = pcall(function()
			return Enum.KeyCode[data.Keybind]
		end)
		if okCode and code then
			state.Keybind = code
		end
	end

	-- v1 saved PulseEvery/PulseStay in seconds and defaulted blink off.
	-- those numbers mean nothing to the ms-based blink window, so
	-- migrate old configs once instead of exposing for 300ms
	if data.Version ~= 2 then
		state.RagePulse = true
		state.PulseEvery = 180
		state.PulseStay  = 40
	end

	-- arming is a runtime decision: a saved config must never drop
	-- you into a jittered or aiming state on join
	state.Enabled  = false
	state.AimOn    = false
	state.SilentOn = false
	return true
end

local function saveConfig()
	if type(writefile) ~= "function" then return end

	local data = {}
	for _, spec in ipairs(CONFIG_KEYS) do
		data[spec[1]] = state[spec[1]]
	end
	data.Keybind = state.Keybind and state.Keybind.Name or "V"
	data.Version = 2

	local ok, raw = pcall(function()
		return game:GetService("HttpService"):JSONEncode(data)
	end)
	if not ok or type(raw) ~= "string" then return end
	pcall(writefile, CONFIG_FILE, raw)
end

local configLoaded = loadConfig()
print(configLoaded and "[VoidHide] config loaded" or "[VoidHide] config: defaults")

task.spawn(function()
	while alive do
		task.wait(1)
		if configDirty then
			configDirty = false
			pcall(saveConfig)
		end
	end
end)

-- ============================================================
-- teleport core
-- ============================================================
local humanoid = nil
local root = nil
local savedCFrame = nil   -- last grounded position
local baseGravity = nil   -- saved workspace gravity for velocity mode
local moveCount = 0       -- successful teleport writes this session

local rageCollideSaved = {}   -- part -> original CanCollide
local rageQuerySaved   = {}   -- part -> original CanQuery
local rageCollideConn  = nil  -- DescendantAdded hook for late parts

-- last position our own write put the root at, compared once per
-- Heartbeat to catch server / anti-cheat teleport resets
local expectedPos = nil
local snapCount   = 0

-- one-way latency as reported by the engine, seconds. cached so the
-- expose window and the lead can use it without spamming the call
local netPing = 0

-- history tuning plus the per-player ring buffers. one table keeps
-- the chunk under Luau's 200-local ceiling
local HISTORY = {
	LEN      = 30,     -- Heartbeats kept per player
	WINDOW   = 0.10,   -- seconds back for the velocity estimate
	LEAD_MAX = 12,     -- studs, cap on history-based lead
	SPEED_MAX = 800,   -- studs/s above this treat as a teleport
}
local positionHistory = {}    -- [Player] = ring buffer

-- velocity from recent history instead of AssemblyLinearVelocity:
-- knockback and return frames spike the instant value for a tick,
-- which made the old lead jump off target
local function historyVelocity(plr)
	local h = positionHistory[plr]
	if not h or h.count < 2 then return nil end

	local newest  = h.idx
	local newestT = h.t[newest]
	local oldIdx  = newest
	for step = 1, h.count - 1 do
		local j = ((newest - 1 - step) % HISTORY.LEN) + 1
		oldIdx = j
		if newestT - h.t[j] >= HISTORY.WINDOW then
			break
		end
	end

	local dt = newestT - h.t[oldIdx]
	if dt < 0.02 then return nil end
	local delta = h.pos[newest] - h.pos[oldIdx]
	if delta.Magnitude / dt > HISTORY.SPEED_MAX then
		return nil   -- teleport / blip inside the window: do not extrapolate
	end
	return delta / dt
end

-- rage team filter reuses the Aim tab Team switch
local function sameTeam(plr)
	if not state.AimTeam then return false end
	return plr.Team ~= nil and plr.Team == player.Team
end

-- sample every player's root once per Heartbeat for the ring buffer
local sampleConn
do
	local pingCheckedAt = 0

	local function historyPush(plr, pos, t)
		local h = positionHistory[plr]
		if not h then
			h = {
				pos = table.create(HISTORY.LEN, Vector3.zero),
				t   = table.create(HISTORY.LEN, 0),
				idx = 0,
				count = 0,
			}
			positionHistory[plr] = h
		end
		h.idx = (h.idx % HISTORY.LEN) + 1
		h.pos[h.idx] = pos
		h.t[h.idx] = t
		if h.count < HISTORY.LEN then
			h.count = h.count + 1
		end
	end

	local function refreshPing(now)
		if now - pingCheckedAt < 0.5 then return end
		pingCheckedAt = now
		local ok, v = pcall(function()
			return player:GetNetworkPing()
		end)
		if ok and type(v) == "number" and v == v then
			netPing = math.clamp(v, 0, 0.3)
		end
	end

	pcall(function()
		sampleConn = RunService.Heartbeat:Connect(function()
			local t = os.clock()
			refreshPing(t)
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= player then
					local char = plr.Character
					local hrp  = char and char:FindFirstChild("HumanoidRootPart")
					if hrp then
						historyPush(plr, hrp.Position, t)
					end
				end
			end
		end)
	end)
end

local historyConn = Players.PlayerRemoving:Connect(function(plr)
	positionHistory[plr] = nil
end)

local rageRefresh   = function() end  -- assigned in the rage UI
local refreshTarget = function() end  -- assigned in the rage UI

-- mixed seed: os.clock alone is close to process start and guessable
math.randomseed(bit32.bxor(
	math.floor(os.clock() * 1e7),
	math.floor(tick() % 2147483647),
	os.time() % 2147483647
))

-- a root below FallenPartsDestroyHeight gets deleted by the engine,
-- which ends the loop and kills you. cache the floor once, in pcall:
-- the property read has thrown in some executor environments
local safeFloorY = nil
local function lowestSafeY()
	if safeFloorY ~= nil then return safeFloorY end
	local ok, f = pcall(function()
		return workspace.FallenPartsDestroyHeight
	end)
	if ok and type(f) == "number" and f < 0 then
		safeFloorY = f + 100
	else
		-- conservative: default FallenPartsDestroyHeight is -500
		safeFloorY = -400
	end
	return safeFloorY
end

local function jitterCFrame()
	local angle = math.random() * math.pi * 2

	-- mixed jump distribution: no single radius invariant to profile
	local roll = math.random()
	local radius
	if roll < 0.15 then
		radius = state.Distance * (0.02 + 0.33 * math.random())   -- short hop
	elseif roll < 0.35 then
		radius = state.Distance * math.sqrt(math.random())        -- full disk, center allowed
	else
		radius = state.Distance * (0.35 + 0.65 * math.random())   -- far annulus
	end

	-- vertical band. Full Vertical opens it downward: Y is sampled
	-- from the deepest safe point up to the sky ceiling, so some
	-- ticks land under the map and break line of sight
	local low, high
	if state.FullVertical then
		low  = math.max(lowestSafeY(), -state.Depth)
		high = math.max(low, state.Height + state.HeightJitter)
	else
		low  = math.max(1, state.Height - state.HeightJitter)
		high = math.max(low, state.Height + state.HeightJitter)
	end
	-- coin flip between the underground half and the sky half,
	-- then uniform inside the chosen half. a flat uniform draw over
	-- a tall ceiling would make underground ticks rare; this keeps
	-- the split even regardless of how the sliders are numbered
	local y
	if state.FullVertical and low < 0 and high > 0 then
		if math.random() < 0.5 then
			y = low + math.random() * (0 - low)
		else
			y = math.random() * high
		end
	else
		y = low + math.random() * (high - low)
	end

	local pos = CFrame.new(
		math.cos(angle) * radius,
		y,
		math.sin(angle) * radius
	)
	-- random orientation: moves the limb/head hitboxes too
	return pos * CFrame.Angles(
		math.random() * math.pi * 2,
		math.random() * math.pi * 2,
		math.random() * math.pi * 2
	)
end

-- one jitter tick. shared by the main loop and the hidden half
-- of a rage pulse so both paths always behave identically
local function applyJitter(rt, hum)
	rt.CFrame = jitterCFrame()
	moveCount = moveCount + 1
	if state.VelocityNoise then
		rt.Anchored = false
		rt.AssemblyLinearVelocity = Vector3.new(
			(math.random() * 2 - 1) * 3000,
			(math.random() * 2 - 1) * 3000,
			(math.random() * 2 - 1) * 3000
		)
		rt.AssemblyAngularVelocity = Vector3.new(
			(math.random() * 2 - 1) * 20,
			(math.random() * 2 - 1) * 20,
			(math.random() * 2 - 1) * 20
		)
	else
		rt.Anchored = true
	end
	if hum.Health < hum.MaxHealth then
		hum.Health = hum.MaxHealth
	end
end

local function getTargetRoot()
	local target = state.RageTarget
	if not target or not target.Parent then
		return nil
	end
	if sameTeam(target) then
		return nil
	end
	local char = target.Character
	if not char then
		return nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return nil
	end
	local tRoot = char:FindFirstChild("HumanoidRootPart")
	if not tRoot then
		return nil
	end
	return tRoot
end

local function pickAliveTarget(exclude)
	local list = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= player and p ~= exclude and p.Parent and not sameTeam(p) then
			local char = p.Character
			local hum  = char and char:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") then
				table.insert(list, p)
			end
		end
	end
	if #list == 0 then return nil end
	return list[math.random(1, #list)]
end

-- uniform point inside a ball: cube-root the radius or you
-- cluster at the center and the "jitter" is fake
local function randomBall(r)
	if r <= 0 then return Vector3.zero end
	local u     = math.random() * 2 - 1
	local theta = math.random() * math.pi * 2
	local phi   = math.acos(u)
	local rr    = r * math.random() ^ (1 / 3)
	return Vector3.new(
		rr * math.sin(phi) * math.cos(theta),
		rr * math.sin(phi) * math.sin(theta),
		rr * math.cos(phi)
	)
end

-- surface under the target. excluded parts are both characters so
-- the ray does not stop on your own body or theirs
local function groundY(tRoot)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { tRoot.Parent, root and root.Parent }
	params.IgnoreWater = true
	local hit = workspace:Raycast(tRoot.Position, Vector3.new(0, -60, 0), params)
	if hit then
		return hit.Position.Y
	end
	return tRoot.Position.Y - 3   -- airborne: treat their feet as the floor
end

local function rageCFrame(tRoot)
	local center = tRoot.Position

	-- lead the target: put the sampled point where their root will be
	-- at validation time, not where it was when the packet left.
	-- recent history delta first (instant velocity spikes on return
	-- frames), plus one-way ping for the replication delay
	if state.RageLead then
		local plr = Players:GetPlayerFromCharacter(tRoot.Parent)
		local v = plr and historyVelocity(plr)
		if v then
			local lead = v * (state.RageLeadTime + netPing)
			if lead.Magnitude > HISTORY.LEAD_MAX then
				lead = lead.Unit * HISTORY.LEAD_MAX
			end
			center = center + lead
		else
			local lead = tRoot.AssemblyLinearVelocity * state.RageLeadTime
			if lead.Magnitude > 4 then
				lead = lead.Unit * 4
			end
			center = center + lead
		end
	end

	local pos
	if state.RageContact then
		-- sit inside the hitbox with a bounded 3-axis shuffle.
		-- zero spread is a dead-static attach: some hitreg rejects
		-- rays that start inside the victim, and an exact
		-- follow-the-root stream is trivially detectable
		pos = center + Vector3.new(0, 0.8, 0) + randomBall(state.RageSpread)
	else
		local angle  = math.random() * math.pi * 2
		local radius = state.RageRadius * (0.3 + 0.7 * math.random())
		-- level band: vertical error is the usual reason a shot
		-- aimed at the right X/Z still fails its distance check
		pos = center + Vector3.new(
			math.cos(angle) * radius,
			(math.random() * 0.4 - 0.2) * radius,
			math.sin(angle) * radius
		)
	end

	-- vertical placement measured from the floor under the target,
	-- not from their root: the point is to sit a few studs under
	-- the surface or a few over it, never high in the air. this is
	-- not Full Vertical, because rage has to stay in hit range
	if state.RageVertical > 0 then
		local gy = groundY(tRoot)
		pos = Vector3.new(
			pos.X,
			gy + (math.random() * 2 - 1) * state.RageVertical,
			pos.Z
		)
	end

	-- face the target on the horizontal plane. never call lookAt
	-- when the direction is vertical: up vector (0,1,0) degenerates
	if state.RageFace then
		local flat = Vector3.new(center.X, pos.Y, center.Z)
		if (flat - pos).Magnitude > 0.05 then
			return CFrame.lookAt(pos, flat)
		end
		-- contact mode has no horizontal delta, so borrow the
		-- target's own facing rather than leaving identity
		return CFrame.new(pos, pos + tRoot.CFrame.LookVector)
	end
	return CFrame.new(pos)
end

local function setJitterStates(hum, on)
	hum:SetStateEnabled(Enum.HumanoidStateType.Dead, on)
	hum:SetStateEnabled(Enum.HumanoidStateType.Freefall, not on)
	hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, not on)
	hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, not on)
end

-- rage disables collision on every part: sitting inside the target
-- must not shove them around or push you out of range
local function setRageCollision(char, on)
	if rageCollideConn then
		rageCollideConn:Disconnect()
		rageCollideConn = nil
	end
	if not char then return end

	local function strip(d)
		if not d:IsA("BasePart") then return end
		if rageCollideSaved[d] == nil then
			rageCollideSaved[d] = d.CanCollide
			rageQuerySaved[d]   = d.CanQuery
			-- CanQuery false means your own aimbot's rays pass
			-- through you and reach the target instead of your torso
			d.CanCollide = false
			d.CanQuery   = false
		end
	end

	if on then
		for _, d in ipairs(char:GetDescendants()) do
			strip(d)
		end
		rageCollideConn = char.DescendantAdded:Connect(function(d)
			if state.RageOn then
				strip(d)
			end
		end)
	else
		for part, was in pairs(rageCollideSaved) do
			if part.Parent then
				part.CanCollide = was
				local q = rageQuerySaved[part]
				if q ~= nil then
					part.CanQuery = q
				end
			end
		end
		table.clear(rageCollideSaved)
		table.clear(rageQuerySaved)
	end
end

-- velocity noise needs an unanchored part and zero gravity,
-- otherwise the engine zeroes velocity and nothing replicates
local function syncVelocityNoise()
	local active = state.Enabled and state.VelocityNoise and not state.RageOn

	if active and baseGravity == nil then
		baseGravity = workspace.Gravity
		workspace.Gravity = 0
	elseif not active and baseGravity ~= nil then
		workspace.Gravity = baseGravity
		baseGravity = nil
	end

	if root and root.Parent then
		if active then
			root.Anchored = false
		else
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			if state.Enabled and not state.RageOn then
				root.Anchored = true
			end
		end
	end
end

local function setRage(on)
	if on == state.RageOn then return end
	state.RageOn = on

	setRageCollision(root and root.Parent, on)

	if root and root.Parent and humanoid then
		if on then
			root.Anchored = true
			humanoid.AutoRotate = false
			setJitterStates(humanoid, true)
			humanoid.Health = humanoid.MaxHealth
		elseif not state.Enabled then
			if savedCFrame then
				root.CFrame = savedCFrame
			end
			root.Anchored = false
			humanoid.AutoRotate = true
			setJitterStates(humanoid, false)
			humanoid.Health = humanoid.MaxHealth
		end
	end

	expectedPos = nil   -- release/restore moves the root on purpose
	syncVelocityNoise()
	rageRefresh()
end

local function voidHide(character)
	local hum = character:WaitForChild("Humanoid", 10)
	local rt  = character:WaitForChild("HumanoidRootPart", 10)
	if not hum or not rt then return end

	humanoid = hum
	root     = rt
	savedCFrame = rt.CFrame
	expectedPos = nil   -- new character: old snap baseline is dead

	-- new character: old part references are dead
	table.clear(rageCollideSaved)
	table.clear(rageQuerySaved)

	if state.Enabled then
		rt.CFrame   = jitterCFrame()
		rt.Anchored = not state.VelocityNoise
		setJitterStates(hum, true)
	end

	-- respawning mid-rage must reapply anchor, rotation lock, collision
	if state.RageOn then
		rt.Anchored = true
		hum.AutoRotate = false
		setJitterStates(hum, true)
		setRageCollision(character, true)
	end

	syncVelocityNoise()

	hum.HealthChanged:Connect(function()
		if (state.Enabled or state.RageOn) and hum.Health < hum.MaxHealth then
			hum.Health = hum.MaxHealth
		end
	end)

	-- per-character RNG so blink timing, decoys and yaw do not share
	-- the global math.random stream with jitter and spread
	local rng = Random.new(bit32.bxor(tick(), math.floor(os.clock() * 1e6)) % 2147483647)

	-- blink durations. hidden is heavy-tailed each phase so a resolver
	-- cannot predict the next exposure, with an occasional long bait
	-- pause; expose never goes below ping + margin or the server may
	-- reject the hit before the position lands
	local function hiddenMs()
		local base = math.clamp(state.PulseEvery, 60, 2000)
		local ms = base * (0.5 + 0.7 * rng:NextNumber())   -- 0.5x .. 1.2x
		if rng:NextNumber() < 0.12 then
			-- ~1 in 8 phased: long bait pause breaks any fixed-period scan
			ms = ms + base * (1.5 + 2.5 * rng:NextNumber())
		end
		return math.clamp(ms, 60, 8000)
	end

	local function exposeMs()
		local base = math.clamp(state.PulseStay, 20, 300)
		return math.clamp(math.max(base, netPing * 1000 + 30), 20, 400)
	end

	-- true when the root is no longer where our last write left it.
	-- velocity noise leaves the root unanchored so its motion is expected
	local function detectSnap(r)
		if not expectedPos then return false end
		if not r.Anchored then
			expectedPos = nil
			return false
		end
		if (r.Position - expectedPos).Magnitude > 1 then
			snapCount = snapCount + 1
			expectedPos = nil
			return true
		end
		return false
	end

	-- local refs so an old loop cannot outlive its character.
	-- one Heartbeat-driven loop handles main jitter, pinned rage and
	-- blink: every phase transition happens between two frames, so a
	-- blink expose is a real number of frames instead of a clock guess
	task.spawn(function()
		local blinkExposed = false   -- current blink phase
		local blinkArmed   = false   -- false until activation picks a phase
		local blinkFlipAt  = 0       -- clock deadline for the current phase
		local nextJitterAt = 0       -- main tab cadence, seconds
		local lastForced   = false   -- hold-to-expose / attack pop was active last frame

		local function jitterTick(now)
			pcall(applyJitter, rt, hum)
			expectedPos = rt.Position
			nextJitterAt = now + state.PinRate * (0.75 + math.random() * 0.5)
		end

		while alive and rt.Parent do
			RunService.Heartbeat:Wait()   -- post-physics, every frame
			local now = os.clock()

			-- server / anti-cheat reset: root is not where we left it
			local snapped = detectSnap(rt)

			local forced = false   -- clean expose this frame (manual hold or attack pop)
			if state.RageOn then
				if state.RagePulse then
					local held = state.BlinkHeld and UIS:IsKeyDown(state.BlinkHoldKey)
					local attackPop = now < state.BlinkPopUntil
					forced = held or attackPop

					if forced then
						-- manual hold / attack pop overrides the timer: a
						-- clean pin only while firing, then hide at once
						blinkArmed   = true
						blinkExposed = true
						blinkFlipAt  = now + exposeMs() / 1000
					elseif lastForced then
						-- released: hide immediately instead of coasting
						blinkExposed = false
						blinkFlipAt  = now + hiddenMs() / 1000
					elseif not blinkArmed then
						blinkArmed   = true
						blinkExposed = false
						-- random phase: never start every activation the same
						blinkFlipAt  = now + hiddenMs() * (0.5 + rng:NextNumber() * 0.75) / 1000
					elseif now >= blinkFlipAt then
						if blinkExposed then
							blinkExposed = false
							blinkFlipAt  = now + hiddenMs() / 1000
						else
							blinkExposed = true
							blinkFlipAt  = now + exposeMs() / 1000
						end
					end
					lastForced = forced
				else
					blinkArmed   = false
					blinkExposed = true
					lastForced   = false
				end

				if snapped and blinkExposed and not forced then
					-- a reset while exposed is a free hit: drop out at once
					blinkExposed = false
					blinkFlipAt  = now + hiddenMs() / 1000
					jitterTick(now)
				elseif not blinkExposed then
					-- hidden: full jitter far out, changing point every
					-- pin tick so a resolver has no smooth track to read
					if snapped or now >= nextJitterAt then
						jitterTick(now)
					end
				else
					local tRoot = getTargetRoot()

					-- target died, left, or lost their character: roll to
					-- the next live player instead of dropping rage
					if not tRoot and state.RageAutoSwitch then
						local nextTarget = pickAliveTarget(state.RageTarget)
						if nextTarget then
							state.RageTarget = nextTarget
							refreshTarget()
							tRoot = getTargetRoot()
						end
					end

					if tRoot then
						-- a clean pin only on forced (manual/attack) frames.
						-- timer-exposed frames are decoys a share of the
						-- time and their facing is yaw-scrambled otherwise,
						-- so sampling the blink stream yields bad positions
						if not forced and rng:NextNumber() < state.BlinkDecoy then
							jitterTick(now)
						else
							local cf = rageCFrame(tRoot)
							if state.RageFace and not forced then
								cf = cf * CFrame.Angles(0, (rng:NextNumber() * 2 - 1) * 0.9, 0)
							end
							-- pcall so one bad frame can never kill the loop
							pcall(function()
								rt.CFrame   = cf
								rt.Anchored = true
								expectedPos = rt.Position
								moveCount = moveCount + 1
								if hum.Health < hum.MaxHealth then
									hum.Health = hum.MaxHealth
								end
							end)
						end
					elseif state.RageTarget and state.RageTarget.Parent then
						-- hand-picked target is dead and waiting to respawn:
						-- hand control back to the Main tab so you keep
						-- moving instead of sitting exposed on the corpse
						if state.Enabled and (snapped or now >= nextJitterAt) then
							jitterTick(now)
						end
					else
						setRage(false)
					end
				end
			else
				blinkArmed = false
				blinkExposed = false
				if snapped then
					nextJitterAt = 0   -- forced back: jitter again immediately
				end
				if state.Enabled and now >= nextJitterAt then
					jitterTick(now)
				end
			end
		end
	end)
end

-- character work is started at the bottom of the file on purpose.
-- voidHide() waits up to 10s for the Humanoid, and a yield there
-- would hold the menu hostage while the character streams in.

-- ============================================================
-- ui palette + helpers
-- ============================================================
local COLORS = {
	bg     = Color3.fromRGB(18, 18, 22),
	panel  = Color3.fromRGB(28, 28, 34),
	stroke = Color3.fromRGB(52, 52, 60),
	text   = Color3.fromRGB(225, 225, 232),
	dim    = Color3.fromRGB(150, 150, 160),
	accent = Color3.fromRGB(82, 160, 255),
}

local function corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function outline(parent)
	local s = Instance.new("UIStroke")
	s.Color = COLORS.stroke
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

-- ============================================================
-- slider factory
-- ============================================================
local activeSlider = nil

local function sliderApply(slider, screenX)
	local width = math.max(slider.hit.AbsoluteSize.X, 1)
	local t = (screenX - slider.hit.AbsolutePosition.X) / width
	slider.set(t)
end

UIS.InputChanged:Connect(function(input)
	if not activeSlider then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement
		or input.UserInputType == Enum.UserInputType.Touch then
		sliderApply(activeSlider, input.Position.X)
	end
end)

UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		activeSlider = nil
	end
end)

local function formatDistance(v)
	return string.format("%.2fM", v / 1e6)
end

local function formatHeight(v)
	return string.format("%d", math.floor(v + 0.5))
end

local function formatHeightRange(v)
	return string.format("+/- %d", math.floor(v + 0.5))
end

local function formatPinRate(v)
	return string.format("%.3fs", v)
end

local function formatPercent(v)
	return string.format("%d%%", math.floor(v + 0.5))
end

local function makeSlider(parent, y, labelText, min, max, key, fmt, onChange)
	local default = state[key]
	local row = Instance.new("Frame")
	row.Position = UDim2.fromOffset(10, y)
	row.Size = UDim2.new(1, -20, 0, 42)
	row.BackgroundTransparency = 1
	row.Parent = parent

	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -90, 0, 16)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextColor3 = COLORS.text
	label.Text = labelText
	label.Parent = row

	local value = Instance.new("TextLabel")
	value.Position = UDim2.new(1, -90, 0, 0)
	value.Size = UDim2.fromOffset(90, 16)
	value.BackgroundTransparency = 1
	value.Font = Enum.Font.Gotham
	value.TextSize = 13
	value.TextXAlignment = Enum.TextXAlignment.Right
	value.TextColor3 = COLORS.accent
	value.Text = fmt(default)
	value.Parent = row

	local bar = Instance.new("Frame")
	bar.Position = UDim2.fromOffset(0, 24)
	bar.Size = UDim2.new(1, 0, 0, 6)
	bar.BackgroundColor3 = Color3.fromRGB(46, 46, 54)
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.Parent = row
	corner(bar, 3)

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = COLORS.accent
	fill.BorderSizePixel = 0
	fill.Active = false
	fill.Parent = bar
	corner(fill, 3)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(14, 14)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.BackgroundColor3 = Color3.fromRGB(240, 240, 246)
	knob.BorderSizePixel = 0
	knob.Active = false
	knob.Parent = bar
	corner(knob, 7)

	-- invisible strip that actually catches input
	local hit = Instance.new("TextButton")
	hit.Position = UDim2.fromOffset(0, 16)
	hit.Size = UDim2.new(1, 0, 0, 22)
	hit.BackgroundTransparency = 1
	hit.Text = ""
	hit.AutoButtonColor = false
	hit.Parent = row

	local slider = { hit = hit, set = nil }

	local function setFromT(t)
		t = math.clamp(t, 0, 1)
		local v = min + t * (max - min)
		fill.Size = UDim2.fromScale(t, 1)
		knob.Position = UDim2.fromScale(t, 0.5)
		value.Text = fmt(v)
		onChange(v)
		markDirty()
	end

	slider.set = setFromT

	-- the config tab re-runs these after importing JSON so the knob and
	-- the label snap to the imported state without rebuilding the menu
	state._ui[#state._ui + 1] = function()
		local v = math.clamp(state[key], min, max)
		setFromT((v - min) / (max - min))
	end

	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			activeSlider = slider
			sliderApply(slider, input.Position.X)
		end
	end)

	setFromT((default - min) / (max - min))
end

-- ============================================================
-- menu
-- ============================================================
local gui = Instance.new("ScreenGui")
gui.Name = "VoidHideMenu"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 9999
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

-- PlayerGui draws. Some executors' gethui() returns a container that
-- holds instances but never renders them, which is exactly what the
-- 260x448-but-invisible check showed. PlayerGui first, hidden
-- container only as a fallback, and never block forever on a wait
local function attachGui(sg)
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if pg then
		sg.Parent = pg
		return true
	end

	local ok = pcall(function()
		if typeof(gethui) == "function" then
			sg.Parent = gethui()
		elseif typeof(get_hidden_gui) == "function" then
			sg.Parent = get_hidden_gui()
		end
	end)
	if ok and sg.Parent then
		return true
	end

	pg = player:WaitForChild("PlayerGui", 10)
	if pg then
		sg.Parent = pg
		return true
	end
	return false
end

if not attachGui(gui) then
	warn("[VoidHide] could not attach ScreenGui (no PlayerGui, no gethui)")
end

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(260, 448)
main.Position = UDim2.fromOffset(48, 120)
main.BackgroundColor3 = COLORS.bg
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui
corner(main, 10)
outline(main)

local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 30)
header.BackgroundColor3 = COLORS.panel
header.BorderSizePixel = 0
header.Active = true
header.Parent = main
corner(header, 10)

local hint = Instance.new("TextLabel")
hint.AnchorPoint = Vector2.new(1, 0.5)
hint.Position = UDim2.new(1, -10, 0.5, 0)
hint.Size = UDim2.fromOffset(40, 16)
hint.BackgroundTransparency = 1
hint.Font = Enum.Font.Gotham
hint.TextSize = 11
hint.TextXAlignment = Enum.TextXAlignment.Right
hint.TextColor3 = COLORS.dim
hint.Text = "RS"
hint.Parent = header

local function makeTab(text, x, width)
	local b = Instance.new("TextButton")
	b.Position = UDim2.fromOffset(x, 4)
	b.Size = UDim2.fromOffset(width, 22)
	b.BackgroundColor3 = COLORS.panel
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 12
	b.AutoButtonColor = false
	b.Text = text
	b.TextColor3 = COLORS.text
	b.Parent = header
	corner(b, 5)
	return b
end

local tabMainButton = makeTab("Main", 8, 46)
local tabRageButton = makeTab("Rage", 58, 46)
local tabAimButton  = makeTab("Aim",  108, 46)

local pageMain = Instance.new("Frame")
pageMain.Position = UDim2.fromOffset(0, 30)
pageMain.Size = UDim2.new(1, 0, 1, -30)
pageMain.BackgroundTransparency = 1
pageMain.Parent = main

local pageRage = Instance.new("Frame")
pageRage.Position = UDim2.fromOffset(0, 30)
pageRage.Size = UDim2.new(1, 0, 1, -30)
pageRage.BackgroundTransparency = 1
pageRage.Visible = false
pageRage.Parent = main

local pageAim = Instance.new("Frame")
pageAim.Position = UDim2.fromOffset(0, 30)
pageAim.Size = UDim2.new(1, 0, 1, -30)
pageAim.BackgroundTransparency = 1
pageAim.Visible = false
pageAim.Parent = main

local TABS = {
	main = { page = pageMain, button = tabMainButton },
	rage = { page = pageRage, button = tabRageButton },
	aim  = { page = pageAim,  button = tabAimButton  },
}

local function selectTab(name)
	for key, t in pairs(TABS) do
		local active = key == name
		t.page.Visible = active
		t.button.BackgroundColor3 = active and COLORS.accent or COLORS.panel
		t.button.TextColor3 = active and Color3.fromRGB(12, 18, 28) or COLORS.text
	end
end

tabMainButton.MouseButton1Click:Connect(function()
	selectTab("main")
end)

tabRageButton.MouseButton1Click:Connect(function()
	selectTab("rage")
end)

tabAimButton.MouseButton1Click:Connect(function()
	selectTab("aim")
end)

selectTab("main")

-- ============================================================
-- enable / disable
-- ============================================================
local toggleButton
local refreshToggle = function() end

local function setEnabled(on)
	if on == state.Enabled then return end

	-- jitter and rage are mutually exclusive; killing the feature
	-- must also release rage or the loop keeps teleporting
	if not on and state.RageOn then
		setRage(false)
	end

	state.Enabled = on

	if root and root.Parent and humanoid then
		if on then
			savedCFrame = root.CFrame       -- remember ground before jitter
			root.CFrame = jitterCFrame()
			root.Anchored = true
			setJitterStates(humanoid, true)
			humanoid.Health = humanoid.MaxHealth
		else
			if savedCFrame then
				root.CFrame = savedCFrame   -- snap back to ground
			end
			root.Anchored = false
			humanoid.AutoRotate = true
			setJitterStates(humanoid, false)
			humanoid.Health = humanoid.MaxHealth
		end
	end

	expectedPos = nil   -- restore moves the root on purpose
	syncVelocityNoise()
	refreshToggle()
	applyCamPolicy()
	markDirty()
end

toggleButton = Instance.new("TextButton")
toggleButton.Position = UDim2.fromOffset(10, 36)
toggleButton.Size = UDim2.new(1, -102, 0, 26)
toggleButton.BackgroundColor3 = COLORS.panel
toggleButton.BorderSizePixel = 0
toggleButton.Font = Enum.Font.GothamMedium
toggleButton.TextSize = 13
toggleButton.AutoButtonColor = false
toggleButton.Text = "Feature: ON"
toggleButton.Parent = pageMain
corner(toggleButton, 6)
outline(toggleButton)

local keyButton = Instance.new("TextButton")
keyButton.Position = UDim2.fromOffset(176, 36)
keyButton.Size = UDim2.fromOffset(74, 26)
keyButton.BackgroundColor3 = COLORS.panel
keyButton.BorderSizePixel = 0
keyButton.Font = Enum.Font.Gotham
keyButton.TextSize = 12
keyButton.TextColor3 = COLORS.dim
keyButton.AutoButtonColor = false
keyButton.Text = "Key: V"
keyButton.Parent = pageMain
corner(keyButton, 6)
outline(keyButton)

refreshToggle = function()
	if state.Enabled then
		toggleButton.Text = "Feature: ON"
		toggleButton.BackgroundColor3 = COLORS.accent
		toggleButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		toggleButton.Text = "Feature: OFF"
		toggleButton.BackgroundColor3 = COLORS.panel
		toggleButton.TextColor3 = COLORS.text
	end
end

toggleButton.MouseButton1Click:Connect(function()
	setEnabled(not state.Enabled)
end)

refreshToggle()

-- sliders (main tab)
makeSlider(pageMain, 70,  "Jitter Radius", 1e6,  20e6, "Distance", formatDistance, function(v) state.Distance = v end)
makeSlider(pageMain, 114, "Height",        0,    10000, "Height",  formatHeight,   function(v) state.Height = v end)
makeSlider(pageMain, 158, "Height Range",  0,    10000, "HeightJitter", formatHeightRange, function(v) state.HeightJitter = v end)
makeSlider(pageMain, 202, "Pin Rate",      0.01, 1.0,   "PinRate",  formatPinRate,  function(v) state.PinRate = v end)
makeSlider(pageMain, 246, "Underground",   0,    10000, "Depth",   formatHeight,   function(v) state.Depth = v end)

-- ============================================================
-- velocity noise toggle (main tab)
-- ============================================================
local velocityButton = Instance.new("TextButton")
velocityButton.Position = UDim2.fromOffset(10, 290)
velocityButton.Size = UDim2.new(1, -20, 0, 24)
velocityButton.BackgroundColor3 = COLORS.panel
velocityButton.BorderSizePixel = 0
velocityButton.Font = Enum.Font.GothamMedium
velocityButton.TextSize = 12
velocityButton.AutoButtonColor = false
velocityButton.Text = "Velocity Noise: OFF"
velocityButton.Parent = pageMain
corner(velocityButton, 6)
outline(velocityButton)

local function refreshVelocity()
	if state.VelocityNoise then
		velocityButton.Text = "Velocity Noise: ON"
		velocityButton.BackgroundColor3 = COLORS.accent
		velocityButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		velocityButton.Text = "Velocity Noise: OFF"
		velocityButton.BackgroundColor3 = COLORS.panel
		velocityButton.TextColor3 = COLORS.text
	end
end

velocityButton.MouseButton1Click:Connect(function()
	state.VelocityNoise = not state.VelocityNoise
	syncVelocityNoise()
	refreshVelocity()
	markDirty()
end)

refreshVelocity()

-- ============================================================
-- full vertical toggle (main tab)
-- ============================================================
local verticalButton = Instance.new("TextButton")
verticalButton.Position = UDim2.fromOffset(10, 318)
verticalButton.Size = UDim2.new(1, -20, 0, 24)
verticalButton.BackgroundColor3 = COLORS.panel
verticalButton.BorderSizePixel = 0
verticalButton.Font = Enum.Font.GothamMedium
verticalButton.TextSize = 12
verticalButton.AutoButtonColor = false
verticalButton.Text = "Full Vertical: ON"
verticalButton.Parent = pageMain
corner(verticalButton, 6)
outline(verticalButton)

local function refreshVertical()
	if state.FullVertical then
		verticalButton.Text = "Full Vertical: ON"
		verticalButton.BackgroundColor3 = COLORS.accent
		verticalButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		verticalButton.Text = "Full Vertical: OFF"
		verticalButton.BackgroundColor3 = COLORS.panel
		verticalButton.TextColor3 = COLORS.text
	end
end

verticalButton.MouseButton1Click:Connect(function()
	state.FullVertical = not state.FullVertical
	refreshVertical()
	markDirty()
end)

refreshVertical()

-- ============================================================
-- camera lock (main tab)
-- the camera stops following the character and stays parked on
-- the spot it was at when you flipped this, so jittering 5M studs
-- away does not drag your view with it
-- ============================================================
local camButton = Instance.new("TextButton")
camButton.Position = UDim2.fromOffset(10, 346)
camButton.Size = UDim2.new(1, -20, 0, 24)
camButton.BackgroundColor3 = COLORS.panel
camButton.BorderSizePixel = 0
camButton.Font = Enum.Font.GothamMedium
camButton.TextSize = 12
camButton.AutoButtonColor = false
camButton.Text = "Auto Cam: OFF"
camButton.Parent = pageMain
corner(camButton, 6)
outline(camButton)

local function refreshCamLock()
	if state.AutoCam then
		camButton.Text = "Auto Cam: ON"
		camButton.BackgroundColor3 = COLORS.accent
		camButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		camButton.Text = "Auto Cam: OFF"
		camButton.BackgroundColor3 = COLORS.panel
		camButton.TextColor3 = COLORS.text
	end
end

camButton.MouseButton1Click:Connect(function()
	state.AutoCam = not state.AutoCam
	applyCamPolicy()
	refreshCamLock()
	markDirty()
end)

refreshCamFromState = refreshCamLock

applyCamPolicy = function()
	-- the whole point of the switch: only auto-drive when asked
	setCamLock(state.AutoCam and state.Enabled)
end

refreshCamLock()

-- parked look speed, percent of what the game itself uses. only
-- matters while the camera is parked; 100% matches native feel.
makeSlider(pageMain, 374, "Cam Sens", 25, 300, "CamSens",
	formatPercent, function(v) state.CamSens = v end)

-- ============================================================
-- rage tab
-- ============================================================
local rageButton
local targetButton

rageRefresh = function()
	if state.RageOn then
		rageButton.Text = "Rage: ON"
		rageButton.BackgroundColor3 = COLORS.accent
		rageButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		rageButton.Text = "Rage: OFF"
		rageButton.BackgroundColor3 = COLORS.panel
		rageButton.TextColor3 = COLORS.text
	end
end

refreshTarget = function()
	if state.RageTarget and state.RageTarget.Parent then
		targetButton.Text = "Target: " .. state.RageTarget.Name
		targetButton.TextColor3 = COLORS.text
	else
		state.RageTarget = nil
		targetButton.Text = "Target: none"
		targetButton.TextColor3 = COLORS.dim
	end
end

rageButton = Instance.new("TextButton")
rageButton.Position = UDim2.fromOffset(10, 36)
rageButton.Size = UDim2.new(1, -20, 0, 26)
rageButton.BackgroundColor3 = COLORS.panel
rageButton.BorderSizePixel = 0
rageButton.Font = Enum.Font.GothamMedium
rageButton.TextSize = 13
rageButton.AutoButtonColor = false
rageButton.Text = "Rage: OFF"
rageButton.Parent = pageRage
corner(rageButton, 6)
outline(rageButton)

targetButton = Instance.new("TextButton")
targetButton.Position = UDim2.fromOffset(10, 70)
targetButton.Size = UDim2.new(1, -20, 0, 26)
targetButton.BackgroundColor3 = COLORS.panel
targetButton.BorderSizePixel = 0
targetButton.Font = Enum.Font.Gotham
targetButton.TextSize = 12
targetButton.TextColor3 = COLORS.dim
targetButton.AutoButtonColor = false
targetButton.Text = "Target: none"
targetButton.Parent = pageRage
corner(targetButton, 6)
outline(targetButton)

local function cycleTarget()
	local list = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= player and not sameTeam(p) then
			table.insert(list, p)
		end
	end

	if #list == 0 then
		state.RageTarget = nil
		refreshTarget()
		return
	end

	local nextIndex = 1
	for i, p in ipairs(list) do
		if p == state.RageTarget then
			nextIndex = (i % #list) + 1
			break
		end
	end

	state.RageTarget = list[nextIndex]
	refreshTarget()
end

local function formatSpread(v)
	return string.format("%.2f", v)
end

local function formatMs(v)
	return string.format("%d ms", math.floor(v + 0.5))
end

makeSlider(pageRage, 96,  "Rage Radius", 0, 20, "RageRadius", formatHeight, function(v) state.RageRadius = v end)
makeSlider(pageRage, 140, "Rage Spread", 0, 3,  "RageSpread", formatSpread, function(v) state.RageSpread = v end)

local function makeMiniToggle(y, text, key, x, width, parent)
	local b = Instance.new("TextButton")
	b.Position = UDim2.fromOffset(x or 10, y)
	b.Size = UDim2.fromOffset(width or 240, 24)
	b.BackgroundColor3 = COLORS.panel
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 11
	b.AutoButtonColor = false
	b.TextColor3 = COLORS.text
	b.Parent = parent or pageRage
	corner(b, 6)
	outline(b)

	local function refresh()
		if state[key] then
			b.Text = text .. ": ON"
			b.BackgroundColor3 = COLORS.accent
			b.TextColor3 = Color3.fromRGB(12, 18, 28)
		else
			b.Text = text .. ": OFF"
			b.BackgroundColor3 = COLORS.panel
			b.TextColor3 = COLORS.text
		end
	end

	b.MouseButton1Click:Connect(function()
		state[key] = not state[key]
		refresh()
		markDirty()
	end)

	refresh()
	state._ui[#state._ui + 1] = refresh
	return b
end

-- three flags share one row to keep the tab short
makeMiniToggle(186, "Contact", "RageContact", 10,  74)
makeMiniToggle(186, "Lead",    "RageLead",    90,  74)
makeMiniToggle(186, "Face",    "RageFace",    170, 74)

makeMiniToggle(214, "Blink", "RagePulse")

makeSlider(pageRage, 242, "Hidden", 60, 2000, "PulseEvery", formatMs, function(v) state.PulseEvery = v end)
makeSlider(pageRage, 286, "Expose", 20, 300,  "PulseStay",  formatMs, function(v) state.PulseStay = v end)

makeSlider(pageRage, 332, "Ground Bob", 0, 20, "RageVertical", formatHeight, function(v) state.RageVertical = v end)

local rageInfo = Instance.new("TextLabel")
rageInfo.Position = UDim2.fromOffset(10, 378)
rageInfo.Size = UDim2.new(1, -20, 0, 38)
rageInfo.BackgroundTransparency = 1
rageInfo.Font = Enum.Font.Gotham
rageInfo.TextSize = 11
rageInfo.TextXAlignment = Enum.TextXAlignment.Left
rageInfo.TextYAlignment = Enum.TextYAlignment.Top
rageInfo.TextWrapped = true
rageInfo.TextColor3 = COLORS.dim
rageInfo.Text = "Hold E to force a clean expose; click to attack-pop. Timer blink still runs (occasional decoys and long pauses). Ground Bob measures from the floor under the target."
rageInfo.Parent = pageRage

rageButton.MouseButton1Click:Connect(function()
	setRage(not state.RageOn)
end)

targetButton.MouseButton1Click:Connect(function()
	cycleTarget()
end)

rageRefresh()
refreshTarget()

-- ============================================================
-- aim tab (universal ragebot)
-- camera lock for anything that reads the camera or mouse ray,
-- silent aim for anything that fires a remote with a target
-- ============================================================
local aimButton
local aimTargetButton
local aimPartButton

local function refreshAim()
	if state.AimOn then
		aimButton.Text = "Aimbot: ON"
		aimButton.BackgroundColor3 = COLORS.accent
		aimButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		aimButton.Text = "Aimbot: OFF"
		aimButton.BackgroundColor3 = COLORS.panel
		aimButton.TextColor3 = COLORS.text
	end
end

local function refreshAimTarget()
	if state.AimTarget and state.AimTarget.Parent then
		aimTargetButton.Text = "Focus: " .. state.AimTarget.Name
		aimTargetButton.TextColor3 = COLORS.text
	else
		state.AimTarget = nil
		aimTargetButton.Text = "Focus: Auto"
		aimTargetButton.TextColor3 = COLORS.dim
	end
end

local function refreshAimPart()
	aimPartButton.Text = "Aim Part: " .. state.AimPart
end

aimButton = Instance.new("TextButton")
aimButton.Position = UDim2.fromOffset(10, 36)
aimButton.Size = UDim2.new(1, -20, 0, 26)
aimButton.BackgroundColor3 = COLORS.panel
aimButton.BorderSizePixel = 0
aimButton.Font = Enum.Font.GothamMedium
aimButton.TextSize = 13
aimButton.AutoButtonColor = false
aimButton.Text = "Aimbot: OFF"
aimButton.Parent = pageAim
corner(aimButton, 6)
outline(aimButton)

aimTargetButton = Instance.new("TextButton")
aimTargetButton.Position = UDim2.fromOffset(10, 70)
aimTargetButton.Size = UDim2.new(1, -20, 0, 26)
aimTargetButton.BackgroundColor3 = COLORS.panel
aimTargetButton.BorderSizePixel = 0
aimTargetButton.Font = Enum.Font.Gotham
aimTargetButton.TextSize = 12
aimTargetButton.TextColor3 = COLORS.dim
aimTargetButton.AutoButtonColor = false
aimTargetButton.Text = "Focus: Auto"
aimTargetButton.Parent = pageAim
corner(aimTargetButton, 6)
outline(aimTargetButton)

local function formatDegrees(v)
	return string.format("%d deg", math.floor(v + 0.5))
end

local function formatSmooth(v)
	return string.format("%.1f", v)
end

local function formatLead(v)
	return string.format("%d ms", math.floor(v * 1000 + 0.5))
end

makeSlider(pageAim, 104, "FOV",        1,   180, "AimFov",     formatDegrees, function(v) state.AimFov = v end)
makeSlider(pageAim, 148, "Smooth",     1,   20,  "AimSmooth",  formatSmooth,  function(v) state.AimSmooth = v end)
makeSlider(pageAim, 192, "Prediction", 0,   0.5, "AimPredict", formatLead,    function(v) state.AimPredict = v end)

-- silent toggle is custom because it also has to install/uninstall the
-- mouse spoof hook; a plain state flip would leave the hook running
local silentButton = Instance.new("TextButton")
silentButton.Position = UDim2.fromOffset(10, 236)
silentButton.Size = UDim2.fromOffset(74, 24)
silentButton.BackgroundColor3 = COLORS.panel
silentButton.BorderSizePixel = 0
silentButton.Font = Enum.Font.GothamMedium
silentButton.TextSize = 11
silentButton.AutoButtonColor = false
silentButton.TextColor3 = COLORS.text
silentButton.Text = "Silent: OFF"
silentButton.Parent = pageAim
corner(silentButton, 6)
outline(silentButton)

local function refreshSilent()
	if state.SilentOn then
		silentButton.Text = "Silent: ON"
		silentButton.BackgroundColor3 = COLORS.accent
		silentButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		silentButton.Text = "Silent: OFF"
		silentButton.BackgroundColor3 = COLORS.panel
		silentButton.TextColor3 = COLORS.text
	end
end

silentButton.MouseButton1Click:Connect(function()
	state.SilentOn = not state.SilentOn
	refreshSilent()
	setSilentActive(state.SilentOn)
	markDirty()
end)

refreshSilent()

makeMiniToggle(236, "Wall",   "AimWall",  90,  74, pageAim)
makeMiniToggle(236, "Team",   "AimTeam",  170, 74, pageAim)

aimPartButton = Instance.new("TextButton")
aimPartButton.Position = UDim2.fromOffset(10, 264)
aimPartButton.Size = UDim2.fromOffset(150, 24)
aimPartButton.BackgroundColor3 = COLORS.panel
aimPartButton.BorderSizePixel = 0
aimPartButton.Font = Enum.Font.GothamMedium
aimPartButton.TextSize = 11
aimPartButton.TextColor3 = COLORS.text
aimPartButton.AutoButtonColor = false
aimPartButton.Text = "Aim Part: Head"
aimPartButton.Parent = pageAim
corner(aimPartButton, 6)
outline(aimPartButton)

-- CFrame/Vector3 rewriting is off by default: position-sync remotes
-- send your own CFrame 60 times a second, and swapping that teleports
-- you server-side. only enable it on games that send shot directions.
makeMiniToggle(264, "Vec", "SilentVec", 170, 74, pageAim)

local aimInfo = Instance.new("TextLabel")
aimInfo.Position = UDim2.fromOffset(10, 300)
aimInfo.Size = UDim2.new(1, -20, 0, 60)
aimInfo.BackgroundTransparency = 1
aimInfo.Font = Enum.Font.Gotham
aimInfo.TextSize = 11
aimInfo.TextXAlignment = Enum.TextXAlignment.Left
aimInfo.TextYAlignment = Enum.TextYAlignment.Top
aimInfo.TextWrapped = true
aimInfo.TextColor3 = COLORS.dim
aimInfo.Text = "Aimbot drives the camera, so anything aimed with the mouse ray follows it. Silent rewrites target arguments on FireServer/InvokeServer and spoofs Mouse.Hit/UnitRay, so the shot lands without moving your view. Focus Auto picks whoever is closest to the crosshair."
aimInfo.Parent = pageAim

local debugButton = Instance.new("TextButton")
debugButton.Position = UDim2.fromOffset(10, 366)
debugButton.Size = UDim2.new(1, -20, 0, 24)
debugButton.BackgroundColor3 = COLORS.panel
debugButton.BorderSizePixel = 0
debugButton.Font = Enum.Font.GothamMedium
debugButton.TextSize = 11
debugButton.AutoButtonColor = false
debugButton.TextColor3 = COLORS.text
debugButton.Text = "Silent Debug: OFF"
debugButton.Parent = pageAim
corner(debugButton, 6)
outline(debugButton)

-- log panel lives outside the menu so it never fights the 448px height
-- block so its widgets stop counting against the chunk's 200-local budget
do
local logPanel = Instance.new("Frame")
logPanel.Name = "VoidHideLog"
logPanel.Position = UDim2.fromOffset(320, 120)
logPanel.Size = UDim2.fromOffset(340, 260)
logPanel.BackgroundColor3 = COLORS.bg
logPanel.BackgroundTransparency = 0.03
logPanel.BorderSizePixel = 0
logPanel.Active = true
logPanel.Visible = false
logPanel.Parent = gui
corner(logPanel, 8)
local logStroke = outline(logPanel)

local logTitle = Instance.new("TextLabel")
logTitle.Position = UDim2.fromOffset(10, 6)
logTitle.Size = UDim2.fromOffset(120, 18)
logTitle.BackgroundTransparency = 1
logTitle.Font = Enum.Font.GothamBold
logTitle.TextSize = 11
logTitle.TextXAlignment = Enum.TextXAlignment.Left
logTitle.TextColor3 = COLORS.dim
logTitle.Text = "REMOTE LOG"
logTitle.Parent = logPanel

local copyButton = Instance.new("TextButton")
copyButton.Position = UDim2.new(1, -104, 0, 5)
copyButton.Size = UDim2.fromOffset(48, 20)
copyButton.BackgroundColor3 = COLORS.panel
copyButton.BorderSizePixel = 0
copyButton.Font = Enum.Font.GothamMedium
copyButton.TextSize = 10
copyButton.AutoButtonColor = false
copyButton.TextColor3 = COLORS.text
copyButton.Text = "Copy"
copyButton.Parent = logPanel
corner(copyButton, 4)
outline(copyButton)

local clearButton = Instance.new("TextButton")
clearButton.Position = UDim2.new(1, -52, 0, 5)
clearButton.Size = UDim2.fromOffset(44, 20)
clearButton.BackgroundColor3 = COLORS.panel
clearButton.BorderSizePixel = 0
clearButton.Font = Enum.Font.GothamMedium
clearButton.TextSize = 10
clearButton.AutoButtonColor = false
clearButton.TextColor3 = COLORS.text
clearButton.Text = "Clear"
clearButton.Parent = logPanel
corner(clearButton, 4)
outline(clearButton)

local logScroll = Instance.new("ScrollingFrame")
logScroll.Position = UDim2.fromOffset(8, 30)
logScroll.Size = UDim2.new(1, -16, 1, -38)
logScroll.BackgroundColor3 = COLORS.panel
logScroll.BackgroundTransparency = 0.35
logScroll.BorderSizePixel = 0
logScroll.ScrollBarThickness = 4
logScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
logScroll.Parent = logPanel
corner(logScroll, 4)

local logText = Instance.new("TextLabel")
logText.Position = UDim2.fromOffset(6, 4)
logText.Size = UDim2.new(1, -14, 0, 0)
logText.AutomaticSize = Enum.AutomaticSize.Y
logText.BackgroundTransparency = 1
logText.Font = Enum.Font.Code
logText.TextSize = 10
logText.TextXAlignment = Enum.TextXAlignment.Left
logText.TextYAlignment = Enum.TextYAlignment.Top
logText.TextWrapped = true
logText.TextColor3 = COLORS.text
logText.Text = ""
logText.Parent = logScroll

local function logTextNow()
	if #debugLines == 0 then
		return "(nothing yet - fire a shot while Silent is ON)"
	end
	return table.concat(debugLines, "\n")
end

local lastLogText = nil
task.spawn(function()
	while alive and gui.Parent do
		if logPanel.Visible then
			local text = logTextNow()
			if text ~= lastLogText then
				lastLogText = text
				logText.Text = text
				logScroll.CanvasSize = UDim2.new(0, 0, 0, logText.AbsoluteSize.Y + 12)
				logScroll.CanvasPosition = Vector2.new(0, math.max(0, logText.AbsoluteSize.Y))
			end
		end
		task.wait(0.2)
	end
end)

copyButton.MouseButton1Click:Connect(function()
	local text = logTextNow()
	local copied = false
	pcall(function()
		if type(setclipboard) == "function" then
			setclipboard(text)
			copied = true
		elseif type(toclipboard) == "function" then
			toclipboard(text)
			copied = true
		end
	end)
	if copied then
		copyButton.Text = "OK"
		task.delay(0.8, function() copyButton.Text = "Copy" end)
	else
		copyButton.Text = "n/a"
		task.delay(0.8, function() copyButton.Text = "Copy" end)
	end
end)

clearButton.MouseButton1Click:Connect(function()
	resetLog()
	lastLogText = nil
	logText.Text = ""
	logScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
end)

local function refreshDebug()
	if state.SilentDebug then
		debugButton.Text = "Silent Debug: ON"
		debugButton.BackgroundColor3 = COLORS.accent
		debugButton.TextColor3 = Color3.fromRGB(12, 18, 28)
	else
		debugButton.Text = "Silent Debug: OFF"
		debugButton.BackgroundColor3 = COLORS.panel
		debugButton.TextColor3 = COLORS.text
	end
	logPanel.Visible = state.SilentDebug
end

debugButton.MouseButton1Click:Connect(function()
	state.SilentDebug = not state.SilentDebug
	refreshDebug()
	markDirty()
end)

refreshDebug()
state._ui[#state._ui + 1] = refreshDebug

-- drag the log panel by its title bar
local logDragging = false
local logDragOffset = Vector2.zero

logPanel.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		logDragging = true
		logDragOffset = Vector2.new(input.Position.X, input.Position.Y) - logPanel.AbsolutePosition
	end
end)

UIS.InputChanged:Connect(function(input)
	if not logDragging then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement
		or input.UserInputType == Enum.UserInputType.Touch then
		logPanel.Position = UDim2.fromOffset(
			input.Position.X - logDragOffset.X,
			input.Position.Y - logDragOffset.Y
		)
	end
end)

UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		logDragging = false
	end
end)
end

local AIM_PARTS = { "Head", "Torso", "Root" }

aimButton.MouseButton1Click:Connect(function()
	state.AimOn = not state.AimOn
	refreshAim()
	markDirty()
end)

aimTargetButton.MouseButton1Click:Connect(function()
	local list = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= player then
			table.insert(list, p)
		end
	end

	if #list == 0 then
		state.AimTarget = nil
		refreshAimTarget()
		return
	end

	if not (state.AimTarget and state.AimTarget.Parent) then
		state.AimTarget = list[1]            -- Auto -> first player
		refreshAimTarget()
		return
	end

	local idx = 1
	for i, p in ipairs(list) do
		if p == state.AimTarget then
			idx = i + 1
			break
		end
	end

	-- one step past the end clears the pick and drops back to Auto
	state.AimTarget = list[idx]
	refreshAimTarget()
end)

aimPartButton.MouseButton1Click:Connect(function()
	local pos = 1
	for i, name in ipairs(AIM_PARTS) do
		if name == state.AimPart then
			pos = (i % #AIM_PARTS) + 1
			break
		end
	end
	state.AimPart = AIM_PARTS[pos]
	refreshAimPart()
	markDirty()
end)

refreshAim()
refreshAimTarget()
refreshAimPart()

-- ============================================================
-- position readout (child of main -> follows the drag)
-- ============================================================
do
local posFrame = Instance.new("Frame")
posFrame.Size = UDim2.fromOffset(150, 124)
posFrame.Position = UDim2.new(1, 8, 0, 0)
posFrame.BackgroundColor3 = COLORS.bg
posFrame.BorderSizePixel = 0
posFrame.Parent = main
corner(posFrame, 10)
outline(posFrame)

local posTitle = Instance.new("TextLabel")
posTitle.Position = UDim2.fromOffset(10, 8)
posTitle.Size = UDim2.new(1, -20, 0, 14)
posTitle.BackgroundTransparency = 1
posTitle.Font = Enum.Font.GothamBold
posTitle.TextSize = 11
posTitle.TextXAlignment = Enum.TextXAlignment.Left
posTitle.TextColor3 = COLORS.dim
posTitle.Text = "POSITION"
posTitle.Parent = posFrame

local function coordRow(y, tag)
	local l = Instance.new("TextLabel")
	l.Position = UDim2.fromOffset(10, y)
	l.Size = UDim2.new(1, -20, 0, 16)
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.Code
	l.TextSize = 13
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3 = COLORS.text
	l.Text = tag .. "   0"
	l.Parent = posFrame
	return l
end

local xLabel = coordRow(28, "X")
local yLabel = coordRow(46, "Y")
local zLabel = coordRow(64, "Z")
local movesLabel = coordRow(82, "MOVES")
local snapsLabel = coordRow(100, "SNAPS")

task.spawn(function()
	while alive do
		if root and root.Parent then
			local p = root.Position
			xLabel.Text = string.format("X   %d", math.floor(p.X + 0.5))
			yLabel.Text = string.format("Y   %d", math.floor(p.Y + 0.5))
			zLabel.Text = string.format("Z   %d", math.floor(p.Z + 0.5))
			movesLabel.Text = string.format("MOVES  %d", moveCount)
			snapsLabel.Text = string.format("SNAPS  %d", snapCount)
		end
		if state.RageTarget and not state.RageTarget.Parent then
			state.RageTarget = nil
			refreshTarget()
		end
		if state.AimTarget and not state.AimTarget.Parent then
			state.AimTarget = nil
			refreshAimTarget()
		end
		task.wait(0.1)
	end
end)
end

-- ============================================================
-- target hp hud (screen center, rage only)
-- quiet chrome: one surface step, one hairline, a 4px bar that
-- carries the only color. no percent overlay, no hue gradient.
-- ============================================================
do
local HP_OK   = Color3.fromRGB(96, 156, 110)
local HP_WARN = Color3.fromRGB(178, 146, 70)
local HP_LOW  = Color3.fromRGB(170, 84, 84)

local hud = Instance.new("Frame")
hud.AnchorPoint = Vector2.new(0.5, 0)
hud.Position = UDim2.new(0.5, 0, 0, 96)
hud.Size = UDim2.fromOffset(232, 50)
hud.BackgroundColor3 = COLORS.bg
hud.BackgroundTransparency = 0.05
hud.BorderSizePixel = 0
hud.Visible = false
hud.ZIndex = 20           -- whole subtree above the menu, whatever its ZIndex
hud.Parent = gui
corner(hud, 6)
local hudStroke = outline(hud)
hudStroke.Transparency = 0.25

local hudName = Instance.new("TextLabel")
hudName.Position = UDim2.fromOffset(12, 10)
hudName.Size = UDim2.new(1, -124, 0, 16)
hudName.BackgroundTransparency = 1
hudName.Font = Enum.Font.GothamMedium
hudName.TextSize = 13
hudName.TextXAlignment = Enum.TextXAlignment.Left
hudName.TextTruncate = Enum.TextTruncate.AtEnd
hudName.TextColor3 = COLORS.text
hudName.Text = ""
hudName.Parent = hud

local hudHp = Instance.new("TextLabel")
hudHp.AnchorPoint = Vector2.new(1, 0)
hudHp.Position = UDim2.new(1, -12, 0, 10)
hudHp.Size = UDim2.fromOffset(96, 16)
hudHp.BackgroundTransparency = 1
hudHp.Font = Enum.Font.Code
hudHp.TextSize = 12
hudHp.TextXAlignment = Enum.TextXAlignment.Right
hudHp.TextColor3 = COLORS.dim
hudHp.Text = ""
hudHp.Parent = hud

local hudBar = Instance.new("Frame")
hudBar.Position = UDim2.fromOffset(12, 32)
hudBar.Size = UDim2.new(1, -24, 0, 4)
hudBar.BackgroundColor3 = Color3.fromRGB(38, 38, 44)
hudBar.BorderSizePixel = 0
hudBar.Parent = hud
corner(hudBar, 2)

local hudFill = Instance.new("Frame")
hudFill.Size = UDim2.fromScale(1, 1)
hudFill.BackgroundColor3 = HP_OK
hudFill.BorderSizePixel = 0
hudFill.Parent = hudBar
corner(hudFill, 2)

local function hudSetBar(ratio)
	hudFill.Size = UDim2.fromScale(ratio, 1)
	if ratio > 0.5 then
		hudFill.BackgroundColor3 = HP_OK
	elseif ratio > 0.25 then
		hudFill.BackgroundColor3 = HP_WARN
	else
		hudFill.BackgroundColor3 = HP_LOW
	end
end

-- The panel is bound to the selected target, not to the rage toggle, so
-- it cannot silently disappear when auto-switch fails or rage drops.
-- Auto-switch replaces a dead target the same frame it dies, so the dead
-- body is held empty for a beat first: once per humanoid, not forever.
local shownTarget = nil
local shownHum    = nil
local shownLabel  = ""
local shownMax    = 1
local frozenHum   = nil
local deadHold    = 0
local warned      = false

local function hudShow(label, hpText, ratio)
	hud.Visible  = true
	hudName.Text = label
	hudHp.Text   = hpText
	hudSetBar(ratio)
end

local function hudHide()
	shownTarget = nil
	shownHum    = nil
	shownLabel  = ""
	shownMax    = 1
	frozenHum   = nil
	deadHold    = 0
	hud.Visible = false
end

-- ---- health source ------------------------------------------------
-- plenty of games never move Humanoid.Health: damage lives in an
-- attribute, a ValueBase child, or leaderstats. first match wins,
-- the humanoid is the last resort
local HP_NAMES = { "Health", "health", "HP", "Hp", "hp" }
local HP_MAX   = { "MaxHealth", "maxHealth", "MaxHP", "MaxHp", "maxHP", "maxhp" }

local function attrNum(inst, names)
	for _, n in ipairs(names) do
		local v = inst:GetAttribute(n)
		if type(v) == "number" then
			return v
		end
	end
	return nil
end

local function childNum(inst, names)
	for _, n in ipairs(names) do
		local c = inst:FindFirstChild(n)
		if c and c:IsA("ValueBase") and type(c.Value) == "number" then
			return c.Value
		end
	end
	return nil
end

local function readHp(char, hum, plr)
	local hp = attrNum(char, HP_NAMES)
	if hp then
		return hp, attrNum(char, HP_MAX) or (hum and hum.MaxHealth) or 100
	end

	hp = childNum(char, HP_NAMES)
	if hp then
		return hp, childNum(char, HP_MAX) or (hum and hum.MaxHealth) or 100
	end

	local ls = plr and plr:FindFirstChild("leaderstats")
	if ls then
		hp = childNum(ls, HP_NAMES)
		if hp then
			return hp, childNum(ls, HP_MAX) or 100
		end
	end

	if hum then
		if hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then
			return 0, hum.MaxHealth
		end
		return hum.Health, hum.MaxHealth
	end
	return nil
end

-- one line per target, so we can see where this game keeps health
local probed = nil
local function probeHealth(target, char, hum)
	if probed == target then return end
	probed = target

	local parts = {
		string.format("hum=%s/%s dead=%s",
			tostring(hum.Health), tostring(hum.MaxHealth), tostring(hum.Health <= 0)),
	}
	for k, v in pairs(char:GetAttributes()) do
		parts[#parts + 1] = string.format("attr %s=%s", k, tostring(v))
	end
	for _, c in ipairs(char:GetChildren()) do
		if c:IsA("ValueBase") then
			parts[#parts + 1] = string.format("val %s=%s", c.Name, tostring(c.Value))
		end
	end
	print("[VoidHide] health probe " .. target.Name .. ": " .. table.concat(parts, " | "))
end

task.spawn(function()
	while alive do
		local ok, err = pcall(function()
			local now    = os.clock()
			local target = state.RageTarget

			-- arm the death freeze exactly once per humanoid; without
			-- this guard a corpse still in the world would re-arm the
			-- hold every tick and the bar would sit at zero forever
			if shownHum and (not shownHum.Parent or shownHum.Health <= 0)
				and shownHum ~= frozenHum then
				frozenHum = shownHum
				deadHold  = now + 1.2
			end

			if now < deadHold then
				hudShow(shownLabel,
					string.format("0 / %d", math.floor(shownMax + 0.5)), 0)
				return
			end

			if not (target and target.Parent) then
				if state.RageOn then
					-- rage without a target: say so instead of going blank
					shownHum   = nil
					shownLabel = "no target"
					shownMax   = 1
					hudShow("no target", "", 0)
				else
					hudHide()
				end
				return
			end

			-- a new target means the old body's freeze no longer applies
			if target ~= shownTarget then
				shownTarget = target
				shownHum    = nil
				frozenHum   = nil
				deadHold    = 0
			end

			local char = target.Character

			if not char or not char.Parent then
				-- body is gone from the world: dead, not still loading
				shownHum   = nil
				shownLabel = target.Name
				shownMax   = 1
				hudShow(shownLabel, "0", 0)
				return
			end

			local hum = char:FindFirstChildOfClass("Humanoid")

			if not hum then
				-- selected, body still streaming in: keep the frame up
				shownHum   = nil
				shownLabel = target.Name
				shownMax   = 1
				hudShow(shownLabel, "-", 0)
				return
			end

			probeHealth(target, char, hum)

			local hp, maxHp = readHp(char, hum, target)
			if not hp then
				shownHum = nil
				hudShow(target.Name, "-", 0)
				return
			end

			shownHum   = hum
			shownLabel = target.Name
			shownMax   = math.max(1, maxHp)
			hudShow(shownLabel,
				string.format("%d / %d",
					math.floor(hp + 0.5), math.floor(shownMax + 0.5)),
				math.clamp(hp / shownMax, 0, 1))
		end)

		if not ok and not warned then
			warned = true
			warn("[VoidHide] hud: " .. tostring(err))
		end

		task.wait(0.05)
	end
end)
end

-- ============================================================
-- universal ragebot runtime
-- camera lock covers everything that aims with the camera or the
-- mouse ray. silent aim covers everything that sends a target to
-- the server through FireServer/InvokeServer.
-- ============================================================
local camera = workspace.CurrentCamera
local camFrozenPos  = nil
-- ============================================================
-- camera park
-- BindToRenderStep at Camera priority + 1 runs after the game's own
-- camera update, so nothing snaps the view back to the character.
-- position is frozen and rotation is ours: accumulated from raw
-- mouse delta only. game writes (respawn aim, tp angle, cutscene
-- tween, first-person head lock) cannot touch the view at all.
-- ============================================================
-- block so the park state and helpers stop counting against the
-- chunk's 200-local budget; panic only needs camFrozenPos and camera
do
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	camera = workspace.CurrentCamera
end)

local camPrevType   = nil
local camPrevSubject = nil

local CAM_DEFAULT_K = 0.004        -- radians per pixel, default camera
local CAM_PITCH_MAX = math.rad(89)

local camYaw, camPitch = 0, 0      -- owned rotation while parked
local camLastRot       = nil       -- last owned rotation, for release
local camSensLive      = nil       -- measured from the game, rad/px
local camLastLiveRot   = nil
local camDx, camDy     = 0, 0      -- raw mouse movement, accumulated
local camDbgAt         = 0

-- device-level mouse movement, not the polled delta. a game that
-- warps the cursor (lock center, spectate, tool) shows up in
-- GetMouseDelta as movement; InputChanged only sees the hand.
UIS.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		camDx = camDx + input.Delta.X
		camDy = camDy + input.Delta.Y
	end
end)

local function camAngle(a, b)
	return math.acos(math.clamp(a.LookVector:Dot(b.LookVector), -1, 1))
end

local function camSens()
	local base = camSensLive or CAM_DEFAULT_K
	return base * (state.CamSens / 100)
end

-- the game only rotates the camera from mouse input while the cursor
-- is held by the engine (first person / drag), not when it is free
local function camInputActive()
	if player.CameraMode == Enum.CameraMode.LockFirstPerson then
		return true
	end
	if UIS.MouseBehavior ~= Enum.MouseBehavior.Default then
		return true
	end
	if UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		return true
	end
	return false
end

-- learn the game's radians-per-pixel while unparked, so the parked
-- view turns at the same speed the game would have turned it
local function camCalibrate(mdx, mdy)
	local now = camera.CFrame.Rotation
	local m = math.sqrt(mdx * mdx + mdy * mdy)

	if camLastLiveRot and m >= 1 and m <= 120 and camInputActive() then
		local jump = camAngle(now, camLastLiveRot)
		if jump > math.rad(0.05) and jump < math.rad(15) then
			local k = jump / m
			if k > 0.0003 and k < 0.03 then
				if camSensLive then
					camSensLive = camSensLive * 0.85 + k * 0.15
				else
					camSensLive = k
				end
			end
		end
	end
	camLastLiveRot = now
end

setCamLock = function(on)
	if not camera then return end
	if on then
		camFrozenPos   = camera.CFrame.Position
		local rx, ry   = camera.CFrame:ToOrientation()
		camYaw, camPitch = ry, rx
		camLastRot     = camera.CFrame.Rotation
		camPrevType    = camera.CameraType
		camPrevSubject = camera.CameraSubject
		camera.CameraType = Enum.CameraType.Scriptable
		logDebug(string.format("CAM park pitch=%.0f yaw=%.0f mode=%s mb=%s",
			math.deg(camPitch), math.deg(camYaw),
			tostring(player.CameraMode), tostring(UIS.MouseBehavior)))
	else
		local keepRot = camLastRot or camera.CFrame.Rotation
		camFrozenPos = nil
		camLastRot   = nil
		camLastLiveRot = nil
		pcall(function()
			-- a parked camera can capture Scriptable as its "previous"
			-- type, which would restore the lock forever. never do that.
			local t = camPrevType
			if t == nil or t == Enum.CameraType.Scriptable then
				t = Enum.CameraType.Custom
			end

			local char = player.Character
			local hum  = char and char:FindFirstChildOfClass("Humanoid")
			local rt   = char and char:FindFirstChild("HumanoidRootPart")

			if hum then
				camera.CameraSubject = hum
			elseif camPrevSubject then
				camera.CameraSubject = camPrevSubject
			end

			camera.CameraType = t

			-- nudge the default camera module so it wakes up and takes
			-- over on this frame instead of waiting for a subject change.
			-- place it behind the character along the angle you were
			-- already looking, never along a hardcoded one: a fixed
			-- restore angle is what yanks the view on release.
			if rt then
				local look = keepRot.LookVector
				local flat = Vector3.new(look.X, 0, look.Z)
				if flat.Magnitude < 1e-3 then
					flat = Vector3.new(0, 0, -1)
				end
				flat = flat.Unit

				camera.CFrame = CFrame.lookAt(
					rt.Position - flat * 12 + Vector3.new(0, 7, 0),
					rt.Position + Vector3.new(0, 1, 0))
			else
				camera.CFrame = CFrame.new(camera.CFrame.Position) * keepRot
			end
		end)
	end
end

RunService:BindToRenderStep("VoidHideCamPark",
	Enum.RenderPriority.Camera.Value + 1, function()
		if not camera then return end

		-- always drain the accumulator, even when the gate is closed:
		-- stale movement must never fire later as a jump
		local mdx, mdy = camDx, camDy
		camDx, camDy = 0, 0

		if not camFrozenPos then
			camCalibrate(mdx, mdy)
			return
		end

		if camera.CameraType ~= Enum.CameraType.Scriptable then
			camera.CameraType = Enum.CameraType.Scriptable
		end

		-- raw mouse only. pitch clamped, no roll, no game influence.
		-- a single frame of input is capped so nothing can peg the view.
		if camInputActive() then
			local k = camSens()
			local dx = math.clamp(mdx * k, -math.rad(18), math.rad(18))
			local dy = math.clamp(mdy * k, -math.rad(18), math.rad(18))
			camYaw   = camYaw   - dx
			camPitch = math.clamp(camPitch - dy,
				-CAM_PITCH_MAX, CAM_PITCH_MAX)
		end

		camLastRot = CFrame.fromOrientation(camPitch, camYaw, 0)
		camera.CFrame = CFrame.new(camFrozenPos) * camLastRot

		-- live numbers in the log panel, only while Silent Debug is on
		if state.SilentDebug and os.clock() - camDbgAt > 1.5 then
			camDbgAt = os.clock()
			logDebug(string.format(
				"CAM p=%.0f y=%.0f k=%.4f in=%s mb=%s warm=%s",
				math.deg(camPitch), math.deg(camYaw), camSens(),
				tostring(camInputActive()), tostring(UIS.MouseBehavior),
				tostring(camSensLive ~= nil)))
		end
	end)

-- park only if the auto switch is on and the feature is jittering
if state.AutoCam and state.Enabled then
	pcall(setCamLock, true)
end
refreshCamFromState()

-- last-resort unstick: if the camera ends up Scriptable while the
-- feature is off (respawning under a parked camera, a game script
-- that latched the type, a failed restore), hand it back
task.spawn(function()
	while alive do
		task.wait(1)
		if camFrozenPos == nil and camera
			and camera.CameraType == Enum.CameraType.Scriptable then
			pcall(function()
				camera.CameraType = Enum.CameraType.Custom
				local char = player.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hum then
					camera.CameraSubject = hum
				end
			end)
		end
	end
end)
end

-- aim + silent runtime helpers are only used by the hooks/render
-- callback below; own block keeps them off the main chunk's locals
do
local PART_NAMES = {
	Head  = { "Head" },
	Torso = { "UpperTorso", "Torso" },
	Root  = { "HumanoidRootPart" },
}

local function aliveChar(plr)
	local char = plr.Character
	if not char or not char.Parent then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then return nil end
	return char
end

local function aimPartOf(plr)
	local char = aliveChar(plr)
	if not char then return nil end
	for _, name in ipairs(PART_NAMES[state.AimPart] or PART_NAMES.Head) do
		local p = char:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			return p
		end
	end
	return nil
end

local function isTeammate(plr)
	if not state.AimTeam then return false end
	return plr.Team ~= nil and plr.Team == player.Team
end

local function angleTo(pos)
	if not camera then return 999 end
	local origin = camera.CFrame.Position
	local delta  = pos - origin
	if delta.Magnitude < 0.001 then return 0 end
	return math.deg(math.acos(math.clamp(camera.CFrame.LookVector:Dot(delta.Unit), -1, 1)))
end

local function visible(part)
	if not state.AimWall or not camera then return true end
	local params = RaycastParams.new()
	pcall(function() params.FilterType = Enum.RaycastFilterType.Exclude end)
	if params.FilterType ~= Enum.RaycastFilterType.Exclude then
		pcall(function() params.FilterType = Enum.RaycastFilterType.Blacklist end)
	end
	params.FilterDescendantsInstances = player.Character and { player.Character } or {}
	params.IgnoreWater = true

	local hit = workspace:Raycast(camera.CFrame.Position, part.Position - camera.CFrame.Position, params)
	return hit == nil or hit.Instance:IsDescendantOf(part.Parent)
end

local function aimPoint(part)
	if state.AimPredict > 0 then
		return part.Position + part.AssemblyLinearVelocity * state.AimPredict
	end
	return part.Position
end

-- focused target when one is picked, otherwise nearest to the crosshair
local function pickAim(fovDeg)
	if not camera then return nil end
	local focus = state.AimTarget
	if focus and focus.Parent then
		local part = aimPartOf(focus)
		if part and (part.Position - camera.CFrame.Position).Magnitude <= AimRange then
			return part
		end
		return nil
	end

	local best, bestAng = nil, fovDeg
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player and not isTeammate(plr) then
			local part = aimPartOf(plr)
			if part and (part.Position - camera.CFrame.Position).Magnitude <= AimRange then
				local ang = angleTo(part.Position)
				if ang <= bestAng and visible(part) then
					best, bestAng = part, ang
				end
			end
		end
	end
	return best
end

-- silent aim does not care where you look or how far the target is:
-- the server validates the remote call, not your camera. no range cap
-- and no wall raycast here, otherwise a target parked millions of
-- studs out of the map is invisible to the hook. cached briefly:
-- games read Mouse.Hit every frame, and re-walking the player list
-- per property read is what made the menu feel dead.
local silentCache, silentCacheAt = nil, 0

local function pickSilent()
	local now = os.clock()
	if silentCache and now - silentCacheAt < 0.02 and silentCache.Parent then
		local hum = silentCache.Parent:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			return silentCache
		end
	end

	-- rage target first, then hand-picked aim target; fall through if
	-- the focus is dead so a rage+silent setup rolls to the next kill
	local focus
	if state.RageOn and state.RageTarget and state.RageTarget.Parent then
		focus = state.RageTarget
	elseif state.AimTarget and state.AimTarget.Parent then
		focus = state.AimTarget
	end
	if focus then
		local part = aimPartOf(focus)
		if part then
			silentCache, silentCacheAt = part, now
			return part
		end
	end

	local origin = camera and camera.CFrame.Position or Vector3.zero
	local best, bestDist = nil, math.huge
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player and not isTeammate(plr) then
			local part = aimPartOf(plr)
			if part then
				local d = (part.Position - origin).Magnitude
				if d < bestDist then
					best, bestDist = part, d
				end
			end
		end
	end
	silentCache, silentCacheAt = best, now
	return best
end

-- camera lock
RunService.RenderStepped:Connect(function()
	if not state.AimOn or not camera then return end
	pcall(function()
		local part = pickAim(state.AimFov)
		if not part then return end

		local goal = aimPoint(part)
		if (goal - camera.CFrame.Position).Magnitude < 0.01 then
			return   -- target is inside the camera: lookAt would throw
		end

		local desired = CFrame.lookAt(camera.CFrame.Position, goal)
		local alpha   = math.clamp(1 / math.max(state.AimSmooth, 1), 0, 1)
		camera.CFrame = camera.CFrame:Lerp(desired, alpha)
	end)
end)

-- silent aim: swap whatever the game thinks it is shooting at
do
	local installed = pcall(function()
		if type(getrawmetatable) ~= "function"
			or type(getnamecallmethod) ~= "function"
			or type(newcclosure) ~= "function" then
			error("executor missing hook primitives")
		end

		local mt = getrawmetatable(game)
		local oldNamecall = mt.__namecall
		if not oldNamecall then error("no __namecall to hook") end

		setreadonly(mt, false)

		-- walk up to the character model, then to the player
		local function ownerOf(inst)
			local node = inst
			while node and node ~= workspace do
				if node:IsA("Model") then
					local plr = Players:GetPlayerFromCharacter(node)
					if plr then return plr end
				end
				node = node.Parent
			end
			return nil
		end

		local function enemyNear(pos, tolerance)
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= player and not isTeammate(plr) then
					local char = plr.Character
					if char then
						for _, d in ipairs(char:GetDescendants()) do
							if d:IsA("BasePart")
								and (d.Position - pos).Magnitude <= tolerance then
								return plr
							end
						end
					end
				end
			end
			return nil
		end

		local function rewrite(v, target, depth)
			depth = depth or 0
			if depth > 3 then return v end   -- bounded, no self-referential loop
			local tv = typeof(v)
			if tv == "Instance" then
				if v:IsA("BasePart") then
					local owner = ownerOf(v)
					if owner and owner ~= player then
						return target
					end
				end
			elseif tv == "CFrame" then
				if state.SilentVec and enemyNear(v.Position, 24) then
					return CFrame.new(target.Position) * (v - v.Position)
				end
			elseif tv == "Vector3" then
				if state.SilentVec and enemyNear(v, 24) then
					return target.Position
				end
			elseif type(v) == "table" then
				local copy = {}
				for k, x in pairs(v) do
					copy[k] = rewrite(x, target, depth + 1)
				end
				return copy
			end
			return v
		end

		local debugCount = 0

		local function describe(v)
			local t = typeof(v)
			if t == "Instance" then
				return v.ClassName .. (v.Name ~= "" and (" '" .. v.Name .. "'") or "")
			elseif t == "Vector3" then
				return string.format("Vector3(%.0f, %.0f, %.0f)", v.X, v.Y, v.Z)
			elseif t == "CFrame" then
				return string.format("CFrame(%.0f, %.0f, %.0f)", v.X, v.Y, v.Z)
			end
			return t
		end

		mt.__namecall = newcclosure(function(self, ...)
			local method = getnamecallmethod()
			if method ~= "FireServer" and method ~= "InvokeServer" and method ~= "Fire" then
				return oldNamecall(self, ...)
			end
			if not (state.SilentOn or state.SilentDebug) then
				return oldNamecall(self, ...)
			end

			-- only touch real remote objects, never unrelated methods
			if not (self:IsA("RemoteEvent")
				or self:IsA("RemoteFunction")
				or self:IsA("UnreliableRemoteEvent")) then
				return oldNamecall(self, ...)
			end

			local args = table.pack(...)

			if state.SilentDebug and debugCount < 200 then
				debugCount = debugCount + 1
				local sig = {}
				for i = 1, args.n do
					sig[i] = describe(args[i])
				end
				logDebug(string.format("%s:%s(%s)",
					tostring(self.Name), method, table.concat(sig, ", ")))
			end

			if not state.SilentOn then
				return oldNamecall(self, table.unpack(args, 1, args.n))
			end

			local okCall, target = pcall(pickSilent)
			if not okCall or not target then
				return oldNamecall(self, table.unpack(args, 1, args.n))
			end

			for i = 1, args.n do
				local okW, replaced = pcall(rewrite, args[i], target, 0)
				if okW then
					args[i] = replaced
				end
			end
			return oldNamecall(self, table.unpack(args, 1, args.n))
		end)

		-- second half of silent aim: games that build their own ray from
		-- Mouse.Hit / Mouse.Target / Mouse.UnitRay never send a target at
		-- all, they send a direction. spoof the mouse, not the remote.
		-- the hook is only in the metatable while the feature is on:
		-- a permanent __index hook makes the whole game index through Lua
		local mouseObj = player:GetMouse()
		local oldIndex = mt.__index
		local mouseHooked = false

		local mouseSpoof = newcclosure(function(self, key)
			if self == mouseObj
				and (key == "Hit" or key == "Target" or key == "UnitRay") then
				local ok, target = pcall(pickSilent)
				if ok and target and camera then
					local origin = camera.CFrame.Position
					local delta  = target.Position - origin
					if delta.Magnitude > 0.001 then
						if key == "Hit" then
							return CFrame.lookAt(target.Position, target.Position + delta.Unit)
						elseif key == "Target" then
							return target
						else
							return Ray.new(origin, delta.Unit)
						end
					end
				end
			end
			return oldIndex(self, key)
		end)

		setSilentActive = function(on)
			if not oldIndex or on == mouseHooked then return end
			pcall(function()
				setreadonly(mt, false)
				mt.__index = on and mouseSpoof or oldIndex
				setreadonly(mt, true)
				mouseHooked = on and true or false
			end)
		end

		-- panic path: raw metatable back, no wrapper left behind
		uninstallHooks = function()
			pcall(function()
				setreadonly(mt, false)
				mt.__namecall = oldNamecall
				mt.__index = oldIndex
				setreadonly(mt, true)
			end)
			mouseHooked = false
		end

		setreadonly(mt, true)
		return true
	end)

	if not installed then
		-- silent aim will simply do nothing; the camera lock still works
		state.SilentOn = false
		markDirty()
		warn("[VoidHide] silent aim unavailable in this executor")
	else
		-- config may have loaded Silent ON
		pcall(setSilentActive, state.SilentOn)
	end
end
end

-- ============================================================
-- drag
-- ============================================================
local draggingMenu = false
local dragOffset = Vector2.zero

-- clicks on the tab buttons must not start a drag
local function overControl(screenPos)
	for _, b in ipairs({ tabMainButton, tabRageButton, tabAimButton, TABS.cfg.button }) do
		local p = b.AbsolutePosition
		local s = b.AbsoluteSize
		if screenPos.X >= p.X and screenPos.X <= p.X + s.X
			and screenPos.Y >= p.Y and screenPos.Y <= p.Y + s.Y then
			return true
		end
	end
	return false
end

header.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		if overControl(Vector2.new(input.Position.X, input.Position.Y)) then
			return
		end
		draggingMenu = true
		dragOffset = Vector2.new(input.Position.X, input.Position.Y) - main.AbsolutePosition
	end
end)

UIS.InputChanged:Connect(function(input)
	if not draggingMenu then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement
		or input.UserInputType == Enum.UserInputType.Touch then
		main.Position = UDim2.fromOffset(
			input.Position.X - dragOffset.X,
			input.Position.Y - dragOffset.Y
		)
	end
end)

UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch then
		draggingMenu = false
	end
end)

-- ============================================================
-- panic / unload: one key restores the client state and kills
-- every loop, hook, render binding and the GUI
-- ============================================================
local function panic()
	if not alive then return end
	alive = false

	pcall(setRage, false)
	pcall(setEnabled, false)
	state.Enabled  = false
	state.RageOn   = false
	state.AimOn    = false
	state.SilentOn = false
	state.BlinkHeld = false
	state.BlinkPopUntil = 0

	pcall(setSilentActive, false)
	pcall(uninstallHooks)
	if camFrozenPos then
		pcall(setCamLock, false)
	end
	pcall(function()
		RunService:UnbindFromRenderStep("VoidHideCamPark")
	end)
	if sampleConn then
		pcall(function() sampleConn:Disconnect() end)
		sampleConn = nil
	end
	if historyConn then
		pcall(function() historyConn:Disconnect() end)
		historyConn = nil
	end

	if root and root.Parent then
		pcall(function()
			if savedCFrame then
				root.CFrame = savedCFrame
			end
			root.Anchored = false
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
		if humanoid then
			pcall(function()
				humanoid.AutoRotate = true
				setJitterStates(humanoid, false)
				if humanoid.Health < humanoid.MaxHealth then
					humanoid.Health = humanoid.MaxHealth
				end
			end)
		end
	end
	pcall(syncVelocityNoise)
	pcall(function() gui:Destroy() end)
	print("[VoidHide] panic: restored")
end

UIS.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.Keyboard
		and input.KeyCode == Enum.KeyCode.End then
		panic()
	end
end)

-- ============================================================
-- blink manual controls: hold BlinkHoldKey for a clean expose,
-- left click for a short attack-triggered pop. Both override the
-- timer only while Rage + Blink are on; the loop self-heals the
-- hold flag with UIS:IsKeyDown in case a release event is lost.
-- ============================================================
UIS.InputBegan:Connect(function(input, processed)
	if input.UserInputType == Enum.UserInputType.Keyboard then
		if input.KeyCode == state.BlinkHoldKey and not processed then
			state.BlinkHeld = true
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1
		and not processed and state.RageOn and state.RagePulse then
		local win = math.max(state.PulseStay, netPing * 1000 + 30) / 1000
		state.BlinkPopUntil = math.max(state.BlinkPopUntil, os.clock() + win)
	end
end)

UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.Keyboard
		and input.KeyCode == state.BlinkHoldKey then
		state.BlinkHeld = false
	end
end)

-- ============================================================
-- keybind capture + toggle
-- ============================================================
local capturingKey = false

local function refreshKeybind()
	keyButton.Text = "Key: " .. state.Keybind.Name
end

refreshKeybind()

keyButton.MouseButton1Click:Connect(function()
	capturingKey = true
	keyButton.Text = "Press a key"
end)

UIS.InputBegan:Connect(function(input, processed)
	if processed then return end
	if UIS:GetFocusedTextBox() then return end

	if capturingKey then
		if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		if input.KeyCode == Enum.KeyCode.Escape then
			capturingKey = false
			refreshKeybind()
			return
		end
		if input.KeyCode == Enum.KeyCode.Unknown then return end
		if input.KeyCode == Enum.KeyCode.RightShift then
			keyButton.Text = "Reserved"
			task.delay(0.8, function()
				capturingKey = false
				refreshKeybind()
			end)
			return
		end
		state.Keybind = input.KeyCode
		capturingKey = false
		refreshKeybind()
		markDirty()
		return
	end

	if input.KeyCode == Enum.KeyCode.RightShift then
		main.Visible = not main.Visible
		return
	end

	if input.KeyCode == state.Keybind then
		setEnabled(not state.Enabled)
	end
end)

-- ============================================================
-- config tab: the persisted settings as plain JSON text. Export
-- fills the box from the live state, Copy puts it on the clipboard,
-- Apply parses JSON pasted into the box. Wrapped in an IIFE so the
-- widget locals live in their own function, not the main chunk.
-- ============================================================
;(function()
	local page = Instance.new("Frame")
	page.Position = UDim2.fromOffset(0, 30)
	page.Size = UDim2.new(1, 0, 1, -30)
	page.BackgroundTransparency = 1
	page.Visible = false
	page.Parent = main

	local cfgTabButton = makeTab("Cfg", 158, 46)
	TABS.cfg = { page = page, button = cfgTabButton }
	cfgTabButton.MouseButton1Click:Connect(function()
		selectTab("cfg")
	end)

	local function makeBtn(text, x, y, w)
		local b = Instance.new("TextButton")
		b.Position = UDim2.fromOffset(x, y)
		b.Size = UDim2.fromOffset(w, 24)
		b.BackgroundColor3 = COLORS.panel
		b.BorderSizePixel = 0
		b.Font = Enum.Font.GothamMedium
		b.TextSize = 10
		b.AutoButtonColor = false
		b.TextColor3 = COLORS.text
		b.Text = text
		b.Parent = page
		corner(b, 5)
		outline(b)
		return b
	end

	local box = Instance.new("TextBox")
	box.Position = UDim2.fromOffset(10, 8)
	box.Size = UDim2.new(1, -20, 0, 280)
	box.BackgroundColor3 = COLORS.panel
	box.BorderSizePixel = 0
	box.Font = Enum.Font.Code
	box.TextSize = 10
	box.TextColor3 = COLORS.text
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextYAlignment = Enum.TextYAlignment.Top
	box.TextWrapped = true
	box.MultiLine = true
	box.ClearTextOnFocus = false
	box.PlaceholderText = '{"Version": 2}'
	box.Text = ""
	box.Parent = page
	corner(box, 5)
	outline(box)

	local status = Instance.new("TextLabel")
	status.Position = UDim2.fromOffset(10, 356)
	status.Size = UDim2.new(1, -20, 0, 52)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 10
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.TextWrapped = true
	status.TextColor3 = COLORS.dim
	status.Text = "Export puts the live settings in the box; Copy copies that JSON; Apply loads JSON pasted here. Import never turns Feature, Aimbot or Silent on."
	status.Parent = page

	local exportB = makeBtn("Export", 10, 294, 76)
	local copyB   = makeBtn("Copy", 92, 294, 76)
	local applyB  = makeBtn("Apply", 174, 294, 76)
	local saveB   = makeBtn("Save File", 10, 324, 76)
	local loadB   = makeBtn("Load File", 92, 324, 76)
	local pasteB  = makeBtn("Paste", 174, 324, 76)

	local function say(msg)
		status.Text = msg
	end

	-- same keys, same shape, same clamps as the file loader
	local function encode()
		local data = {}
		for _, spec in ipairs(CONFIG_KEYS) do
			data[spec[1]] = state[spec[1]]
		end
		data.Keybind = state.Keybind and state.Keybind.Name or "V"
		data.Version = 2
		local ok, raw = pcall(function()
			return game:GetService("HttpService"):JSONEncode(data)
		end)
		if ok and type(raw) == "string" then
			return raw
		end
		return "{}"
	end

	-- register every existing widget refresher once so Apply can push the
	-- imported state onto the sliders, mini toggles and custom buttons
	for _, fn in ipairs({
		refreshToggle, refreshVelocity, refreshVertical, refreshCamLock,
		rageRefresh, refreshTarget, refreshAim, refreshAimTarget, refreshAimPart,
		refreshSilent, refreshKeybind,
	}) do
		state._ui[#state._ui + 1] = fn
	end

	local function applyFromText(raw)
		local okDec, data = pcall(function()
			return game:GetService("HttpService"):JSONDecode(raw)
		end)
		if not okDec or type(data) ~= "table" then
			return false, "bad JSON - paste one JSON object (keys in quotes)"
		end

		local applied = 0
		for _, spec in ipairs(CONFIG_KEYS) do
			local name, kind = spec[1], spec[2]
			local v = data[name]
			if kind == "number" then
				if type(v) == "number" and v == v then
					state[name] = math.clamp(v, spec[3], spec[4])
					applied = applied + 1
				end
			elseif kind == "boolean" then
				if type(v) == "boolean" then
					state[name] = v
					applied = applied + 1
				end
			elseif kind == "part" then
				if type(v) == "string" and AIM_PART_SET[v] then
					state.AimPart = v
					applied = applied + 1
				end
			end
		end

		if type(data.Keybind) == "string" then
			local okCode, code = pcall(function()
				return Enum.KeyCode[data.Keybind]
			end)
			if okCode and code then
				state.Keybind = code
			end
		end

		-- Enabled / AimOn / SilentOn are runtime toggles and not in
		-- CONFIG_KEYS, so a pasted JSON cannot arm anything
		for _, fn in ipairs(state._ui) do
			pcall(fn)
		end
		pcall(syncVelocityNoise)
		pcall(applyCamPolicy)
		markDirty()
		return true, applied
	end

	exportB.MouseButton1Click:Connect(function()
		box.Text = encode()
		say("Exported live settings into the box. Copy it or save the file.")
	end)

	copyB.MouseButton1Click:Connect(function()
		local text = box.Text
		local copied = false
		pcall(function()
			if type(setclipboard) == "function" then
				setclipboard(text)
				copied = true
			elseif type(toclipboard) == "function" then
				toclipboard(text)
				copied = true
			elseif type(writeclipboard) == "function" then
				writeclipboard(text)
				copied = true
			end
		end)
		say(copied and "Copied JSON to clipboard." or "No clipboard function in this executor.")
	end)

	applyB.MouseButton1Click:Connect(function()
		local ok, res = applyFromText(box.Text)
		if ok then
			say("Applied " .. tostring(res) .. " fields; sliders and toggles now match. Feature/Aimbot/Silent stayed as they were.")
		else
			say(tostring(res))
		end
	end)

	saveB.MouseButton1Click:Connect(function()
		if type(writefile) ~= "function" then
			say("writefile is not available in this executor; use Copy instead.")
			return
		end
		local okDec, data = pcall(function()
			return game:GetService("HttpService"):JSONDecode(box.Text)
		end)
		if not okDec or type(data) ~= "table" then
			say("Box does not contain a JSON object - nothing saved.")
			return
		end
		local okWrite, err = pcall(writefile, CONFIG_FILE, box.Text)
		if okWrite then
			say("Saved box to " .. CONFIG_FILE .. ". It loads next time the script starts.")
		else
			say("writefile failed: " .. tostring(err))
		end
	end)

	loadB.MouseButton1Click:Connect(function()
		if type(readfile) ~= "function" then
			say("readfile is not available in this executor; paste the JSON instead.")
			return
		end
		if type(isfile) == "function" then
			local okExists, exists = pcall(isfile, CONFIG_FILE)
			if not okExists or not exists then
				say("No " .. CONFIG_FILE .. " in the executor workspace yet.")
				return
			end
		end
		local okRead, raw = pcall(readfile, CONFIG_FILE)
		if okRead and type(raw) == "string" and raw ~= "" then
			box.Text = raw
			say("Loaded " .. CONFIG_FILE .. " into the box. Press Apply to use it.")
		else
			say("Could not read " .. CONFIG_FILE .. ".")
		end
	end)

	pasteB.MouseButton1Click:Connect(function()
		local raw = nil
		pcall(function()
			if type(getclipboard) == "function" then
				raw = getclipboard()
			elseif type(readclipboard) == "function" then
				raw = readclipboard()
			end
		end)
		if type(raw) == "string" and raw ~= "" then
			box.Text = raw
			say("Pasted clipboard into the box. Press Apply.")
		else
			say("No clipboard reader in this executor - tap the box and paste manually, then Apply.")
		end
	end)

	box.Text = encode()
end)()

-- ============================================================
-- start: all UI exists before this point, so nothing that yields
-- can delay it
-- ============================================================
-- ============================================================
-- kill roblox automatic translation
-- text objects default to AutoLocalize = true, so the game's
-- LocalizationTable rewrites our labels into the client language:
-- "FOV" becomes 视野范围, "ms" becomes 毫秒, and the menu comes out
-- half translated. every text object opts out, including late ones.
-- ============================================================
local function noAutoLocalize(inst)
	pcall(function()
		if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
			inst.AutoLocalize = false
		end
	end)
end

for _, d in ipairs(gui:GetDescendants()) do
	noAutoLocalize(d)
end

gui.DescendantAdded:Connect(noAutoLocalize)

print("[VoidHide] ui ready")

-- one-shot layout self-check: if the menu is invisible, this says
-- whether it is unmounted, unparented, or laid out but hidden
task.delay(1, function()
	pcall(function()
		local gsz = main.AbsoluteSize
		local gpos = main.AbsolutePosition
		print(string.format(
			"[VoidHide] check: gui=%s  main=%s  size=%dx%d  pos=%d,%d  visible=%s  enabled=%s",
			gui.Parent and gui.Parent:GetFullName() or "NIL",
			main.Parent and main.Parent:GetFullName() or "NIL",
			gsz.X, gsz.Y, gpos.X, gpos.Y,
			tostring(main.Visible), tostring(gui.Enabled)))
	end)
end)

task.spawn(function()
	if player.Character then
		pcall(voidHide, player.Character)
	end
end)

player.CharacterAdded:Connect(function(char)
	pcall(voidHide, char)
end)

-- games and anti-cheats do sweep PlayerGui; if the ScreenGui is ripped
-- out from under us, put it back instead of losing the whole menu
task.spawn(function()
	while alive do
		task.wait(1)
		local ok = pcall(function()
			if not gui.Parent then
				attachGui(gui)
			end
		end)
		if not ok then
			break   -- gui was destroyed, not just unparented
		end
	end
end)
