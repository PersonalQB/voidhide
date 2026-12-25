-- hsaim.lua
-- hoodside aim assist + esp + local-only name spoofer :: executor localscript
-- hold RMB to aim at the nearest visible player inside the fov ring
-- RSHIFT menu (aim / names / inv / config tabs), END unload

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = workspace

if getgenv().hsaim_loaded then
	-- running a fresh loadstring should replace the old instance, not silently
	-- return and leave the previous version's menu/ESP on screen
	local oldUnload = getgenv().hsaim_unload
	if type(oldUnload) == "function" then
		pcall(oldUnload)
	else
		return
	end
end
getgenv().hsaim_loaded = true

local CONFIG = {
	AimButton = Enum.UserInputType.MouseButton2, -- Enum.UserInputType or Enum.KeyCode
	AimMode = "Hold", -- "Hold" or "Toggle"
	FOV = 140, -- pixels
	FOVMode = "Auto", -- "Auto", "Cursor" or "Center"
	TargetMode = "Screen", -- "Screen", "Distance" or "Health"
	Smoothness = 18, -- higher = snappier, lower = softer
	Snap = false, -- ignore smoothness, lock instantly every frame
	Prediction = 0.10, -- seconds of target velocity to lead with
	VehicleLead = 0.10, -- seconds: min vehicle lead when shooter or target is seated (capped 8 studs)
	MaxDistance = 1500, -- studs
	TeamCheck = false,
	IgnoreList = "", -- comma-separated UserIds skipped by aim + silent aim (persisted)
	WallCheck = true,
	IgnoreNear = 5, -- studs from camera treated as own gear, not walls
	AimPart = "Head", -- "Head", "Body" or "Random" (per target)
	HeadChance = 50, -- percent of Random picks that go for the head
	Sticky = true, -- keep the locked target until it leaves the ring
	SilentAim = true, -- spoof the aim direction, server sees the target
	SilentRayGate = true, -- only redirect rays that look like shots (not movement/ground checks)
	SilentRayMaxOrigin = 12, -- studs: shot rays start at the camera, not across the map
	SilentPierceDepth = 3, -- vehicle/window layers a redirected shot may open before giving up
	CarWallbang = false, -- legacy toggle; shells are never pierced now: glass is broken first, solid shells skip
	SilentRangeClamp = true, -- never stretch a shot past the game's own ray length (weapon range)
	SilentMaxAngle = 45, -- degrees: only redirect when the real aim is this close to the target (0 = off)
	SilentAccuracy = 100, -- % of redirected shots that stay on target; with Humanize the rest are real spread misses, without it they are raw skips
	SilentJitter = 0.22, -- studs: floor random offset around the target point
	SilentCone = 0.45, -- degrees: angular spread added to every redirected hit (matches real weapon spread)
	Humanize = true, -- reaction delay + spread-cone misses + head-ratio control
	ReactMs = 180, -- ms a freshly engaged target must exist before a redirect is allowed
	HeadRatio = 55, -- rolling headshot share target (capped by HeadChance) for Aim Part = Random
	SessionGuard = true, -- session-long statistical governor (hit share, head share, reaction jitter)
	GuardAccuracy = 68, -- % long-run hit share of redirected shots while SessionGuard + Humanize are on
	GuardHeadShare = 22, -- % long-run headshot share of engagements while SessionGuard + Humanize are on
	AimStreamAlign = false, -- rewrite Aim/Track/AimSync to the target once proven direction-like
	StreamTurnRate = 900, -- deg/s: cap on how fast the aligned aim stream may rotate
	StealthV80 = false, -- migration marker, flipped on first v80 load
	AirGate = 12, -- degrees: max redirect bend while shooter or target is airborne
	SeatGate = 0, -- degrees: seated redirect override (0 = same as SilentMaxAngle; >0 can widen or narrow)
	AirLeadClamp = 1.5, -- studs: cap on prediction lead while airborne (jump arc is never led)
	SpoofMouseLocation = false, -- Hoodside shots use workspace:Raycast, spoofing UIS breaks its UI
	DebugShots = false, -- draw shot ray line + damage dealt on screen
	VisualAim = true, -- move the real camera onto the target
	MouseAim = true, -- drive the game's own camera with mouse deltas instead of writing Camera.CFrame
	ESP = true, -- chams + name/health tags
	ShowFOV = true, -- FOV pixel ring (CONFIG.FOV)
	ShowGate = true, -- extra ring showing the effective silent-aim angle limit (SeatGate/AirGate aware)
	ShowHUD = true,
	UnloadKey = Enum.KeyCode.End,
	MenuKey = Enum.KeyCode.RightShift,
}

local LocalPlayer = Players.LocalPlayer

-- Keep every instance we create out of the game-visible DataModel (PlayerGui,
-- player characters, workspace models). gethui()/CoreGui are not reachable by
-- ordinary LocalScripts; if neither is available the GUI just stays unparented.
local function hiddenContainer()
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and hui then
		return hui
	end
	local ok2, cg = pcall(function()
		return game:GetService("CoreGui")
	end)
	if ok2 and cg then
		return cg
	end
	return nil
end

local HIDDEN = hiddenContainer()

-- Random instance names so nothing the game can enumerate is a fixed fingerprint.
local function randName()
	return string.format("%x", math.random(0x100000, 0x7fffffff))
end

---------------------------------------------------------------------------
-- config persistence: hsaim_config.txt next to the executor workspace
---------------------------------------------------------------------------
local CONFIG_FILE = "hsaim_config.txt"
local fsOK = type(writefile) == "function" and type(readfile) == "function"
local saveQueued = false

local CONFIG_RANGES = {
	FOV = { 20, 400 },
	MaxDistance = { 50, 2000 },
	Smoothness = { 1, 30 },
	Prediction = { 0, 0.4 },
	VehicleLead = { 0, 0.3 },
	IgnoreNear = { 0, 15 },
	HeadChance = { 0, 100 },
	SilentPierceDepth = { 1, 6 },
	SilentRayMaxOrigin = { 4, 40 },
	SilentMaxAngle = { 0, 180 },
	SilentAccuracy = { 10, 100 },
	SilentJitter = { 0, 1.5 },
	SilentCone = { 0, 3 },
	ReactMs = { 0, 400 },
	HeadRatio = { 0, 100 },
	GuardAccuracy = { 30, 95 },
	GuardHeadShare = { 0, 60 },
	StreamTurnRate = { 100, 2000 },
	AirGate = { 0, 45 },
	SeatGate = { 0, 180 },
	AirLeadClamp = { 0, 4 },
}

-- tostring() is the only reliable read here: v.EnumType.Name throws
-- "Name is not a valid member of Enum.KeyCode" on some clients/executors, and
-- that error used to take the whole save down with it.
local function enumParts(v)
	local ok, s = pcall(tostring, v)
	if not ok or type(s) ~= "string" then
		return nil, nil
	end
	return s:match("^Enum%.([%w_]+)%.(.+)$")
end

local function encodeValue(v)
	if typeof(v) == "EnumItem" then
		local kind, name = enumParts(v)
		if not kind or not name then
			return nil
		end
		return "enum:" .. kind .. ":" .. name
	elseif type(v) == "boolean" then
		return v and "true" or "false"
	elseif type(v) == "number" then
		return tostring(v)
	elseif type(v) == "string" then
		return v
	end
	return nil
end

local function decodeValue(existing, raw)
	if typeof(existing) == "EnumItem" then
		local kind, name = raw:match("^enum:([%w_]+):(.+)$")
		if not kind or not name then
			return nil
		end
		local okType, enumType = pcall(function()
			return Enum[kind]
		end)
		if not okType or enumType == nil then
			return nil
		end
		local okItem, item = pcall(function()
			return enumType[name]
		end)
		if okItem and typeof(item) == "EnumItem" then
			return item
		end
		return nil
	elseif type(existing) == "boolean" then
		if raw == "true" then
			return true
		elseif raw == "false" then
			return false
		end
		return nil
	elseif type(existing) == "number" then
		return tonumber(raw)
	elseif type(existing) == "string" then
		return raw
	end
	return nil
end

local saveConfig, loadConfig

-- Player ignore list: ignored UserIds are skipped before resolve() so neither
-- visual aim nor silent aim can pick them; the next non-ignored player in the
-- ring wins instead. Stored in CONFIG.IgnoreList so profiles/export carry it.
local IGNORE = { ids = {} }
function IGNORE.parse(raw)
	local ids = {}
	if type(raw) ~= "string" then
		return ids
	end
	for token in string.gmatch(raw, "[^,]+") do
		local digits = string.match(token, "^%s*(%d+)%s*$")
		if digits then
			ids[digits] = true
		end
	end
	return ids
end
function IGNORE.rebuild()
	IGNORE.ids = IGNORE.parse(CONFIG.IgnoreList)
end
function IGNORE.has(plr)
	if plr == nil then
		return false
	end
	return IGNORE.ids[tostring(plr.UserId)] == true
end
function IGNORE.set(plr, on)
	if plr == nil then
		return
	end
	local id = tostring(plr.UserId)
	if on then
		IGNORE.ids[id] = true
	else
		IGNORE.ids[id] = nil
	end
end
function IGNORE.clear()
	IGNORE.ids = {}
end
function IGNORE.count()
	local n = 0
	for _ in pairs(IGNORE.ids) do
		n = n + 1
	end
	return n
end
function IGNORE.serial()
	local ids = {}
	for id in pairs(IGNORE.ids) do
		ids[#ids + 1] = id
	end
	table.sort(ids, function(a, b)
		local na, nb = tonumber(a), tonumber(b)
		if na and nb then
			return na < nb
		elseif na then
			return true
		elseif nb then
			return false
		end
		return a < b
	end)
	return table.concat(ids, ",")
end

-- In-session copy. Mobile executors swap their workspace folder between runs,
-- so the file can be written and read back in one session and vanish in the
-- next. This table survives the script reloading inside the same game session,
-- which is exactly the path you use (menu -> Reload).
local MEM = getgenv().hsaim_mem
if type(MEM) ~= "table" then
	MEM = {}
	getgenv().hsaim_mem = MEM
end

local function applyConfig(encoded)
	local applied = false
	for key, raw in pairs(encoded) do
		if CONFIG[key] ~= nil then
			local okDecode, decoded = pcall(decodeValue, CONFIG[key], raw)
			if okDecode and decoded ~= nil then
				local range = CONFIG_RANGES[key]
				if range and type(decoded) == "number" then
					decoded = math.clamp(decoded, range[1], range[2])
				end
				CONFIG[key] = decoded
				applied = true
			end
		end
	end
	if applied then
		IGNORE.rebuild()
	end
	return applied
end

local function parseConfig(raw)
	local map = {}
	if type(raw) ~= "string" or #raw == 0 then
		return map
	end
	if not raw:match("^hsaim_config v2") then
		return map
	end
	for line in string.gmatch(raw, "[^\r\n]+") do
		local key, val = line:match("^([%w_]+)=(.*)$")
		if key then
			map[key] = val
		end
	end
	return map
end

if fsOK then
	saveConfig = function()
		local encoded = {}
		local lines = { "hsaim_config v2" }
		for key, v in pairs(CONFIG) do
			-- one unencodable value must not cost the whole save: skip it, keep
			-- writing everything else
			local ok, enc = pcall(encodeValue, v)
			if ok and enc ~= nil then
				encoded[key] = enc
				table.insert(lines, key .. "=" .. enc)
			end
		end
		for key, enc in pairs(encoded) do
			MEM[key] = enc
		end

		local body = table.concat(lines, "\n")
		local wrote = false
		pcall(function()
			writefile(CONFIG_FILE, body)
			wrote = true
		end)

		-- some executors report success and write nothing, or write to a folder
		-- that is wiped on the next execution: read it back and say so
		local verified = false
		if wrote and type(readfile) == "function" then
			pcall(function()
				local back = readfile(CONFIG_FILE)
				verified = type(back) == "string" and #back > 0
			end)
		end
		getgenv().hsaim_config_ok = verified
	end

	loadConfig = function()
		local fromFile = {}
		pcall(function()
			if type(isfile) == "function" and not isfile(CONFIG_FILE) then
				return
			end
			fromFile = parseConfig(readfile(CONFIG_FILE))
		end)

		-- file first, then the in-session copy on top: the copy is newer
		local loaded = applyConfig(fromFile)
		if applyConfig(MEM) then
			loaded = true
		end

		-- reject junk from a hand-edited or truncated file
		if CONFIG.AimMode ~= "Hold" and CONFIG.AimMode ~= "Toggle" then
			CONFIG.AimMode = "Hold"
		end
		if CONFIG.FOVMode ~= "Auto" and CONFIG.FOVMode ~= "Cursor" and CONFIG.FOVMode ~= "Center" then
			CONFIG.FOVMode = "Auto"
		end
		if CONFIG.TargetMode ~= "Screen" and CONFIG.TargetMode ~= "Distance" and CONFIG.TargetMode ~= "Health" then
			CONFIG.TargetMode = "Screen"
		end
		if CONFIG.AimPart ~= "Head" and CONFIG.AimPart ~= "Body" and CONFIG.AimPart ~= "Random" then
			CONFIG.AimPart = "Head"
		end
		return loaded
	end
else
	saveConfig = function()
		local encoded = {}
		for key, v in pairs(CONFIG) do
			local ok, enc = pcall(encodeValue, v)
			if ok and enc ~= nil then
				encoded[key] = enc
			end
		end
		for key, enc in pairs(encoded) do
			MEM[key] = enc
		end
	end
	loadConfig = function()
		return applyConfig(MEM)
	end
end

local function scheduleSave()
	if saveQueued then
		return
	end
	saveQueued = true
	local function flush()
		saveQueued = false
		saveConfig()
	end
	if task and task.delay then
		task.delay(0.25, flush)
	else
		flush()
	end
end

-- loadConfig exists in both branches: file+MEM with fs, MEM only without fs
local configLoaded = loadConfig()

-- One-time v80 migration: v77-era configs saved the conservative stealth
-- values (10 deg gate, 88% accuracy skip, 0.22 jitter). Blatant mode wants the
-- wide gate and cone-based misses, so lift those once; afterwards the sliders
-- are the user's and this block never runs again.
if CONFIG.StealthV80 ~= true then
	CONFIG.StealthV80 = true
	CONFIG.SilentMaxAngle = 45
	CONFIG.SilentAccuracy = 100
	CONFIG.Humanize = true
	CONFIG.AimStreamAlign = false -- stays off until F8 proves the stream shape
	scheduleSave()
end

---------------------------------------------------------------------------
-- config profiles: named snapshots of CONFIG in hsaim_profiles.txt
-- line format: "hsaim_profiles v1", "selected:<name>", then per profile
-- "profile:<name>" followed by "key=encodedValue" lines.
---------------------------------------------------------------------------
local PROFILES = {}
PROFILES.file = "hsaim_profiles.txt"
PROFILES.data = {}
PROFILES.selected = nil

function PROFILES.sanitize(name)
	if type(name) ~= "string" then
		return nil
	end
	name = name:match("^%s*(.-)%s*$") or ""
	if name == "" or #name > 32 or name:find("[%c]") then
		return nil
	end
	return name
end

function PROFILES.sortedNames()
	local names = {}
	for n in pairs(PROFILES.data) do
		names[#names + 1] = n
	end
	table.sort(names)
	return names
end

function PROFILES.load()
	if fsOK then
		pcall(function()
			if type(isfile) == "function" and not isfile(PROFILES.file) then
				return
			end
			local raw = readfile(PROFILES.file)
			if type(raw) ~= "string" or not raw:match("^hsaim_profiles v1") then
				return
			end
			local current = nil
			local selected = nil
			local data = {}
			for line in string.gmatch(raw, "[^\r\n]+") do
				if line:match("^hsaim_profiles v1") then -- header
				elseif line:sub(1, 8) == "profile:" then
					current = line:sub(9)
					if current ~= "" then
						data[current] = data[current] or {}
					end
				elseif line:sub(1, 9) == "selected:" then
					selected = line:sub(10)
				elseif current then
					local k, v = line:match("^([%w_]+)=(.*)$")
					if k then
						data[current][k] = v
					end
				end
			end
			if selected == "" then
				selected = nil
			end
			if selected and not data[selected] then
				selected = nil
			end
			PROFILES.data = data
			PROFILES.selected = selected
		end)
	end
	local mem = getgenv().hsaim_profiles_mem
	if type(mem) == "table" and type(mem.profiles) == "table" then
		PROFILES.data = mem.profiles
		PROFILES.selected = type(mem.selected) == "string" and mem.selected or nil
		if PROFILES.selected and not PROFILES.data[PROFILES.selected] then
			PROFILES.selected = nil
		end
	end
end

function PROFILES.save()
	local lines = { "hsaim_profiles v1", "selected:" .. (PROFILES.selected or "") }
	for _, name in ipairs(PROFILES.sortedNames()) do
		lines[#lines + 1] = "profile:" .. name
		local snap = PROFILES.data[name]
		local keys = {}
		for k in pairs(snap) do
			keys[#keys + 1] = k
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			local v = snap[k]
			if type(v) == "string" and not v:find("[%c]") then
				lines[#lines + 1] = k .. "=" .. v
			end
		end
	end
	getgenv().hsaim_profiles_mem = { profiles = PROFILES.data, selected = PROFILES.selected }
	if fsOK then
		local body = table.concat(lines, "\n")
		pcall(function()
			writefile(PROFILES.file, body)
		end)
	end
end

function PROFILES.snapshot()
	local enc = {}
	for key, v in pairs(CONFIG) do
		local ok, e = pcall(encodeValue, v)
		if ok and type(e) == "string" and not e:find("[%c]") then
			enc[key] = e
		end
	end
	return enc
end

function PROFILES.applyMap(map)
	if type(map) ~= "table" then
		return false, "empty"
	end
	if not applyConfig(map) then
		return false, "nothing applied"
	end
	if CONFIG.AimMode ~= "Hold" and CONFIG.AimMode ~= "Toggle" then
		CONFIG.AimMode = "Hold"
	end
	if CONFIG.FOVMode ~= "Auto" and CONFIG.FOVMode ~= "Cursor" and CONFIG.FOVMode ~= "Center" then
		CONFIG.FOVMode = "Auto"
	end
	if CONFIG.TargetMode ~= "Screen" and CONFIG.TargetMode ~= "Distance" and CONFIG.TargetMode ~= "Health" then
		CONFIG.TargetMode = "Screen"
	end
	if CONFIG.AimPart ~= "Head" and CONFIG.AimPart ~= "Body" and CONFIG.AimPart ~= "Random" then
		CONFIG.AimPart = "Head"
	end
	saveConfig()
	return true
end

function PROFILES.create(name)
	name = PROFILES.sanitize(name)
	if not name then
		return nil, "name required (max 32 chars, no control chars)"
	end
	if PROFILES.data[name] then
		PROFILES.selected = name
		PROFILES.save()
		return nil, "profile already exists - use override"
	end
	PROFILES.data[name] = PROFILES.snapshot()
	PROFILES.selected = name
	PROFILES.save()
	return name
end

function PROFILES.override()
	local name = PROFILES.selected
	if not name or not PROFILES.data[name] then
		return nil, "no profile selected"
	end
	PROFILES.data[name] = PROFILES.snapshot()
	PROFILES.save()
	return name
end

function PROFILES.remove()
	local name = PROFILES.selected
	if not name or not PROFILES.data[name] then
		return nil, "no profile selected"
	end
	PROFILES.data[name] = nil
	PROFILES.selected = nil
	PROFILES.save()
	return name
end

function PROFILES.select(name)
	if not name or not PROFILES.data[name] then
		return nil, "no such profile"
	end
	PROFILES.selected = name
	PROFILES.save()
	return name
end

function PROFILES.applyName(name)
	if not name or not PROFILES.data[name] then
		return nil, "no profile selected"
	end
	PROFILES.selected = name
	PROFILES.save()
	local ok, err = PROFILES.applyMap(PROFILES.data[name])
	if not ok then
		return nil, err
	end
	return name
end

function PROFILES.applySelected()
	return PROFILES.applyName(PROFILES.selected)
end

-- Built-in rage config: everything the live v91 test proved the server lets
-- through (wide silent bends, zero cone/jitter, no humanize) with the stealth
-- knobs that still cost nothing kept on (range clamp, ray gate, no wallbang).
-- It is a normal profile named "rage": seeded once, loadable from the config
-- tab, and overwritten by any other profile load like any saved config.
PROFILES.rageName = "rage"
function PROFILES.rageMap()
	return {
		FOV = "400",
		FOVMode = "Auto",
		TargetMode = "Screen",
		Smoothness = "30",
		Snap = "true",
		Prediction = "0.4",
		VehicleLead = "0.1",
		TeamCheck = "false",
		WallCheck = "false",
		AimPart = "Head",
		HeadChance = "100",
		Sticky = "true",
		SilentAim = "true",
		SilentRayGate = "true",
		SilentRayMaxOrigin = "12",
		SilentPierceDepth = "6",
		CarWallbang = "false",
		SilentRangeClamp = "true",
		SilentMaxAngle = "180",
		SilentAccuracy = "100",
		SilentJitter = "0",
		SilentCone = "0",
		Humanize = "false",
		ReactMs = "0",
		HeadRatio = "100",
		AimStreamAlign = "false",
		AirGate = "45",
		SeatGate = "0",
		AirLeadClamp = "4",
		StealthV80 = "true",
	}
end

function PROFILES.applyRage()
	local name = PROFILES.rageName
	if not PROFILES.data[name] then
		PROFILES.data[name] = PROFILES.rageMap()
		PROFILES.save()
	end
	return PROFILES.applyName(name)
end

PROFILES.load()
getgenv().hsaim_profiles = PROFILES

---------------------------------------------------------------------------
-- draw layer: gui only, works without the Drawing library
---------------------------------------------------------------------------
local drawGui
local ring
local ringStroke
local hudGui

do
	local sg = Instance.new("ScreenGui")
	sg.Name = randName()
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.DisplayOrder = 100
	if HIDDEN then
		pcall(function()
			sg.Parent = HIDDEN
		end)
	end
	drawGui = sg

	ring = Instance.new("Frame")
	ring.Name = "Fov"
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.BackgroundTransparency = 1
	ring.BorderSizePixel = 0
	ring.Visible = CONFIG.ShowFOV
	ringStroke = Instance.new("UIStroke")
	ringStroke.Color = Color3.fromRGB(255, 255, 255)
	ringStroke.Thickness = 2
	ringStroke.Transparency = 0.25
	ringStroke.Parent = ring
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = ring
	ring.Parent = sg

	hudGui = Instance.new("TextLabel")
	hudGui.Name = "Hud"
	hudGui.AnchorPoint = Vector2.new(0, 1)
	hudGui.Position = UDim2.new(0, 12, 1, -8)
	hudGui.Size = UDim2.fromOffset(340, 18)
	hudGui.BackgroundTransparency = 1
	hudGui.Font = Enum.Font.Code
	hudGui.TextSize = 13
	hudGui.TextXAlignment = Enum.TextXAlignment.Left
	hudGui.TextColor3 = Color3.fromRGB(200, 200, 200)
	hudGui.TextStrokeTransparency = 0.4
	hudGui.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	hudGui.Text = "hsaim :: loaded"
	hudGui.Parent = sg
end

-- Shot debug overlay: every shot-like Raycast that reaches the hook draws a
-- line from its origin to the returned hit point and, when the hit belongs to
-- a Humanoid, tracks HP so the damage the game actually applied is shown.
local SHOT_DEBUG_LIFE = 10 -- seconds a line stays on screen (mobile can't read 1.5s)
local SHOT_DEBUG_MAX = 8
local SHOT_REMOTE_WINDOW = 0.5 -- a shot ray and the fire remote must land within this of each other
local shotDebug = {}
-- last shot-like Raycast, committed to a debug line only when the game actually
-- fires a remote near it (ambient aim/camera/wall rays never do)
local pendingShot = nil
local lastFireRemoteName = "none"
local lastShotRemoteName = "none" -- last remote that passed isShotRemote
local lastFireAt = -1e9 -- clock of the last shot remote, either side of the ray
local lastFireConsumed = true -- that remote already produced its one tracer
local shotDebugCommitted = 0
-- Measured shot pair (hsshotdump, Hoodside): the real fire remote is
-- WeaponRemotes.Fire(origin, dir, timestamp, {...}) and the shot's own ray is
-- the Hitbox Raycast 1ms earlier using the SAME origin variable and dir. So
-- Fire arg[1] matches the pending ray's origin exactly; keep a few recent
-- candidates so an ambient ray between the two cannot eat the match.
local SHOT_ORIGIN_EPS = 0.1 -- dump printed 1 decimal, so the real floats can differ slightly
local SHOT_DIR_DOT = 0.99
local SHOT_CANDIDATES = 6
local shotCandidates = {}
local shotMatchInfo = "none" -- last commitShotMatch result for the F8 panel
local shotRecordInfo = "none" -- last recordShot result/error for the F8 panel
local shotRecordMade = 0
-- commitPending runs inside the game's __namecall thread, where task.defer
-- inherits a restricted identity (Instance.new -> "lacking capability
-- Plugin"). Queue the shot here and let the main render loop create the GUI
-- lines; that thread runs with the executor's capability.
local shotQueue = {}

local function clearShotDebug()
	for i = #shotDebug, 1, -1 do
		local e = shotDebug[i]
		if e.frame then
			e.frame:Destroy()
		end
		if e.label then
			e.label:Destroy()
		end
		shotDebug[i] = nil
	end
end

-- Tracers used to be 3D Parts in workspace, named and spawned at the exact
-- moment of firing: a game-side workspace watcher could see them appear and
-- ban on the shot that followed. Everything now lives in the hidden draw GUI
-- as plain screen-space Frames, projected each frame.
local SHOT_LINE_PX = 2

local function recordShot(origin, hitPos, inst)
	if not (CONFIG.DebugShots and typeof(origin) == "Vector3" and typeof(hitPos) == "Vector3") then
		return
	end
	local dist = (hitPos - origin).Magnitude
	if dist < 0.05 or not drawGui then
		return
	end
	-- cap the number of live tracers so automatic fire on mobile cannot keep climbing
	while #shotDebug >= SHOT_DEBUG_MAX do
		local old = table.remove(shotDebug, 1)
		if old then
			if old.frame then
				old.frame:Destroy()
			end
			if old.label then
				old.label:Destroy()
			end
		end
	end
	local hum, hp0, name = nil, nil, "?"
	if inst then
		local okN, n = pcall(function()
			return inst.Name
		end)
		if okN and type(n) == "string" then
			name = n
		end
		local model = inst:FindFirstAncestorOfClass("Model")
		if model then
			local okH, h = pcall(function()
				return model:FindFirstChildOfClass("Humanoid")
			end)
			if okH and h then
				hum = h
				local okP, hp = pcall(function()
					return h.Health
				end)
				if okP and type(hp) == "number" then
					hp0 = hp
				end
			end
		end
	end
	local isCharHit = hum ~= nil and hp0 ~= nil
	local color = isCharHit and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(255, 180, 70)
	local frame = Instance.new("Frame")
	frame.Name = randName()
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.BackgroundTransparency = 0.2
	frame.Size = UDim2.fromOffset(0, SHOT_LINE_PX)
	frame.Visible = false
	frame.ZIndex = 40
	frame.Parent = drawGui

	local label = Instance.new("TextLabel")
	label.Name = randName()
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = UDim2.fromOffset(300, 18)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Code
	label.TextSize = 13
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.2
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.Text = name
	label.Visible = false
	label.ZIndex = 41
	label.Parent = drawGui

	shotRecordMade = shotRecordMade + 1
	shotDebug[#shotDebug + 1] = {
		origin = origin,
		hitPos = hitPos,
		name = name,
		hum = hum,
		hp0 = hp0,
		born = os.clock(),
		frame = frame,
		label = label,
	}
end

local function commitPending(p)
	pendingShot = nil
	for i = #shotCandidates, 1, -1 do
		if shotCandidates[i] == p then
			table.remove(shotCandidates, i)
		end
	end
	shotDebugCommitted = shotDebugCommitted + 1
	shotQueue[#shotQueue + 1] = p
	while #shotQueue > SHOT_DEBUG_MAX do
		table.remove(shotQueue, 1)
	end
end

local function bufferShot(origin, dir, hitPos, inst)
	local p = { origin = origin, dir = dir, hitPos = hitPos, inst = inst, at = os.clock() }
	pendingShot = p
	shotCandidates[#shotCandidates + 1] = p
	while #shotCandidates > SHOT_CANDIDATES do
		table.remove(shotCandidates, 1)
	end
	return p
end

-- Fallback for games whose fire remote does not carry the shot vectors:
-- commit the latest pending ray when a recognized fire remote fired within the
-- symmetric window. Measured Hoodside order is ray -> Fire 1ms later, but the
-- window also covers remote-first games.
local function commitShotIfFresh()
	local p = pendingShot
	if not p then
		return false
	end
	if math.abs(os.clock() - lastFireAt) > SHOT_REMOTE_WINDOW then
		return false
	end
	commitPending(p)
	return true
end

-- Remote-first game: the fire remote arrived before its ray, so commit when
-- that ray is buffered. Only an UNCONSUMED fire may do this once; otherwise
-- every ambient shot-like ray for the next 0.5s after a Fire became its own
-- tracer (one trigger pull showed a fan of lines).
local function commitRayIfPendingFire()
	if lastFireConsumed then
		return
	end
	local p = pendingShot
	if not p then
		return
	end
	if os.clock() - lastFireAt > SHOT_REMOTE_WINDOW then
		return
	end
	lastFireConsumed = true
	commitPending(p)
end

-- Exact match: WeaponRemotes.Fire(origin, dir, ...) hands us the origin and
-- direction the shot ray used. No timing guess, no word list; plain vector
-- math only because :Dot is a namecall and this runs inside __namecall.
local function commitShotMatch(origin, dir)
	if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" then
		shotMatchInfo = "no-vec-args"
		return false
	end
	local bestD, bestDot = 1e6, -1
	for i = #shotCandidates, 1, -1 do
		local p = shotCandidates[i]
		if p.origin then
			local d = (p.origin - origin).Magnitude
			local dot = -1
			local pd = p.dir
			if typeof(pd) == "Vector3" and pd.Magnitude > 0.001 and dir.Magnitude > 0.001 then
				local pu, du = pd.Unit, dir.Unit
				dot = pu.X * du.X + pu.Y * du.Y + pu.Z * du.Z
			end
			if d < bestD then
				bestD = d
			end
			if dot > bestDot then
				bestDot = dot
			end
			if d <= SHOT_ORIGIN_EPS and dot >= SHOT_DIR_DOT then
				shotMatchInfo = string.format("hit d=%.3f dot=%.4f", d, dot)
				commitPending(p)
				return true
			end
		end
	end
	shotMatchInfo = string.format("miss cand=%d d=%.3f dot=%.4f", #shotCandidates, bestD >= 1e5 and -1 or bestD, bestDot)
	return false
end

local function updateShotDebug(cam)
	if not CONFIG.DebugShots then
		if #shotDebug > 0 then
			clearShotDebug()
		end
		if #shotQueue > 0 then
			shotQueue = {}
		end
		return
	end
	while #shotQueue > 0 do
		local p = table.remove(shotQueue, 1)
		local ok, err = pcall(recordShot, p.origin, p.hitPos, p.inst)
		if not ok then
			shotRecordInfo = "err " .. tostring(err)
		else
			shotRecordInfo = string.format("made=%d live=%d", shotRecordMade, #shotDebug)
		end
	end
	if #shotDebug == 0 then
		return
	end
	local now = os.clock()
	for i = #shotDebug, 1, -1 do
		local e = shotDebug[i]
		local age = now - e.born
		if age >= SHOT_DEBUG_LIFE then
			if e.frame then
				e.frame:Destroy()
			end
			if e.label then
				e.label:Destroy()
			end
			table.remove(shotDebug, i)
		else
			local fade = 1 - age / SHOT_DEBUG_LIFE
			local frame = e.frame
			local label = e.label
			if frame and frame.Parent and label and label.Parent then
				local okA, ax, ay, az = pcall(function()
					return cam:WorldToViewportPoint(e.origin)
				end)
				local okB, bx, by, bz = pcall(function()
					return cam:WorldToViewportPoint(e.hitPos)
				end)
				if okA and okB and az and bz and az > 0 and bz > 0 then
					local dx, dy = bx - ax, by - ay
					local len = math.sqrt(dx * dx + dy * dy)
					if len >= 1 then
						frame.Visible = true
						frame.Position = UDim2.fromOffset((ax + bx) * 0.5, (ay + by) * 0.5)
						frame.Size = UDim2.fromOffset(len, SHOT_LINE_PX)
						frame.Rotation = math.deg(math.atan2(dy, dx))
						frame.BackgroundTransparency = math.clamp(1 - 0.85 * fade, 0, 1)
					else
						frame.Visible = false
					end
					label.Visible = true
					label.Position = UDim2.fromOffset(bx, by - 14)
				else
					frame.Visible = false
					label.Visible = false
				end
				label.TextTransparency = math.clamp(1 - fade, 0, 1)
				if e.hum and e.hp0 then
					if e.done then
						-- kill already recorded; a fast respawn would overwrite the 0 with full HP
						label.Text = e.doneText
					else
						local okP, hp = pcall(function()
							return e.hum.Health
						end)
						if okP and type(hp) == "number" then
							local hp1 = math.max(0, hp)
							if hp1 <= 0 and e.hp0 > 0 then
								e.done = true
								e.doneText = string.format("%s  dmg %d  hp %d>0", e.name, math.floor(e.hp0 + 0.5), math.floor(e.hp0 + 0.5))
								label.Text = e.doneText
							else
								local dmg = math.max(0, e.hp0 - hp1)
								label.Text = string.format("%s  dmg %d  hp %d>%d", e.name, math.floor(dmg + 0.5), math.floor(e.hp0 + 0.5), math.floor(hp1 + 0.5))
							end
						else
							label.Text = e.name
						end
					end
				else
					label.Text = e.name .. "  (no dmg)"
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- aim helpers
---------------------------------------------------------------------------
local filterList = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function isCenterMode()
	if CONFIG.FOVMode == "Center" then
		return true
	elseif CONFIG.FOVMode == "Cursor" then
		return false
	end
	-- Auto: games lock / hide the mouse when a weapon is out, crosshair goes to screen center
	if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
		return true
	end
	if not UserInputService.MouseIconEnabled then
		return true
	end
	return false
end

local internalRef = false
-- declared before resolve(): resolve's wall-check Raycast runs through __namecall,
-- and the hook must see this local, not a global shadow
local internalRay = false
local silentScreen = nil -- target position on screen, what we tell the game the mouse is
local hookState = { couldHook = false, namecall = false, mouse = false, vehBox = nil, targetVeh = nil, targetVehChar = nil, targetVehParts = nil, windowPart = nil, windowVeh = nil, windowChar = nil, windowHits = 0, windowBlock = "none", glassBlocked = setmetatable({}, { __mode = "k" }), deadSince = setmetatable({}, { __mode = "k" }) }
-- extra circle for the effective silent-aim angle gate (SilentMaxAngle /
-- SeatGate / AirGate), separate from the FOV pixel ring so both show at once
hookState.gateRing = Instance.new("Frame")
hookState.gateRing.Name = "Gate"
hookState.gateRing.AnchorPoint = Vector2.new(0.5, 0.5)
hookState.gateRing.BackgroundTransparency = 1
hookState.gateRing.BorderSizePixel = 0
hookState.gateRing.Visible = false
hookState.gateStroke = Instance.new("UIStroke")
hookState.gateStroke.Color = Color3.fromRGB(255, 190, 70)
hookState.gateStroke.Thickness = 2
hookState.gateStroke.Transparency = 0.35
hookState.gateStroke.Parent = hookState.gateRing
hookState.gateCorner = Instance.new("UICorner")
hookState.gateCorner.CornerRadius = UDim.new(0.5, 0)
hookState.gateCorner.Parent = hookState.gateRing
hookState.gateRing.Parent = drawGui

local function realMouseLocation()
	internalRef = true
	local v = UserInputService:GetMouseLocation()
	internalRef = false
	return v
end

local function referencePoint(cam, centerMode)
	if centerMode then
		local vp = cam.ViewportSize
		return Vector2.new(vp.X * 0.5, vp.Y * 0.5)
	end
	return realMouseLocation()
end

-- Aim point selection: Head only, Body only, or a per-target random roll that is
-- held for the whole engagement so the reticle does not jump between the two.
local randomPart = setmetatable({}, { __mode = "k" })
local headStreak = 0 -- consecutive head picks, so the random mode cannot train heads
local headShots = 0 -- heads picked over the session, for the rolling ratio
local bodyShots = 0 -- bodies picked over the session

local function bodyPart(char)
	local p = char:FindFirstChild("UpperTorso")
		or char:FindFirstChild("Torso")
		or char:FindFirstChild("LowerTorso")
		or char:FindFirstChild("HumanoidRootPart")
	if p and p:IsA("BasePart") then
		return p
	end
	return nil
end

local function headPart(char)
	local p = char:FindFirstChild("Head")
	if p and p:IsA("BasePart") then
		return p
	end
	return nil
end

local function rollPart(char, plr, mode)
	if mode == "Head" then
		return headPart(char) or bodyPart(char)
	elseif mode == "Body" then
		return bodyPart(char) or headPart(char)
	end
	-- Random: honour the requested headshot share instead of a coin flip
	local choice = randomPart[plr]
	if not choice then
		local pct = math.clamp(CONFIG.HeadChance or 50, 0, 100)
		if CONFIG.Humanize then
			-- A 100% head rate is the single strongest statistical tell. Pull the
			-- roll toward a rolling target share: above the target we bias down,
			-- below it we bias up, so a lucky or unlucky run self-corrects instead
			-- of locking into a fixed cycle the way a hard streak cap does.
			-- Head Chance is the ceiling: a 25% "legit" setting must not be pulled
			-- up to a 50-55% rolling ratio just because Head Ratio is higher.
			local base = pct
			local target = math.clamp(math.min(CONFIG.HeadRatio or 55, base), 0, 100)
			if CONFIG.SessionGuard then
				-- session aggregate, not just this ring: a high per-fight head
				-- rate adds up over an hour of play and becomes the account's
				-- headshot share stat
				target = math.clamp(math.min(target, CONFIG.GuardHeadShare or 22), 0, 100)
			end
			local seen = headShots + bodyShots
			local cur = seen > 0 and (headShots / seen * 100) or target
			pct = math.clamp(base + (target - cur), 0, 100)
			if headStreak >= 3 then
				pct = 0 -- hard backstop, but 3 not 2 so the cycle is not a metronome
			end
		end
		local roll = math.random() * 100
		choice = roll < pct and "Head" or "Body"
		-- no headshot trains: a run of heads is the exact pattern that gets
		-- flagged, so cap the streak even when the percentage says otherwise
		if choice == "Head" and headStreak >= 2 and not CONFIG.Humanize then
			choice = "Body"
		end
		if choice == "Head" then
			headStreak = headStreak + 1
			headShots = headShots + 1
		else
			headStreak = 0
			bodyShots = bodyShots + 1
		end
		randomPart[plr] = choice
	end
	if choice == "Head" then
		return headPart(char) or bodyPart(char)
	end
	return bodyPart(char) or headPart(char)
end

-- Dead detection that survives custom health systems and resets. A one-frame
-- Health = 0 (custom hit systems) is not death; a zero that persists past the
-- debounce is. Dead state and a missing aim part are immediate. Tracking is
-- keyed by the character instance in a weak table, so a respawned/reset
-- character never inherits the old body's death timer.
local function isDead(char, hum)
	if not char or not hum then
		return true
	end
	local now = os.clock()
	local ds = hookState.deadSince
	local ok, state = pcall(function()
		return hum:GetState()
	end)
	if ok and state == Enum.HumanoidStateType.Dead then
		ds[char] = ds[char] or now
		return true
	end
	local okHp, hp = pcall(function()
		return hum.Health
	end)
	local hpDead = okHp and typeof(hp) == "number" and hp <= 0
	-- no part to aim at: the body is either mid-teardown or a corpse
	if not (char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")) then
		ds[char] = ds[char] or now
		return true
	end
	if not hpDead then
		ds[char] = nil
		return false
	end
	local since = ds[char]
	if not since then
		ds[char] = now
		return false
	end
	return (now - since) >= 0.12
end

-- Vehicles: a seated player's torso/head sits behind the car shell, so a ray
-- sent straight at them registers on the vehicle instead. Find the vehicle
-- through Humanoid.SeatPart (or the character's parent when seated) and let
-- the redirected shot pass through it without turning silent aim into a
-- general wallbang.
local function vehicleOf(char, hum)
	local seat
	if hum then
		local ok, sp = pcall(function()
			return hum.SeatPart
		end)
		if ok and sp and sp:IsA("BasePart") then
			seat = sp
		end
	end
	if seat then
		local model = seat:FindFirstAncestorOfClass("Model")
		if model and model ~= char and model ~= Workspace then
			return model
		end
		if seat.Parent and seat.Parent ~= Workspace then
			return seat.Parent
		end
	end
	local parent = char.Parent
	if hum and parent and parent ~= Workspace and not parent:IsA("Players") then
		local ok, has = pcall(function()
			for _, d in ipairs(parent:GetDescendants()) do
				if d:IsA("Seat") then
					local okO, occ = pcall(function()
						return d.Occupant
					end)
					if okO and occ == hum then
						return true
					end
				end
			end
			return false
		end)
		if ok and has then
			return parent
		end
		-- Custom car systems can parent the character under the vehicle and set
		-- Humanoid.Sit without ever exposing a SeatPart. Trust Sit plus the
		-- parent model so the own-vehicle pierce/origin paths still engage.
		local okSit, sit = pcall(function()
			return hum.Sit
		end)
		if okSit and sit then
			if parent:IsA("Model") then
				return parent
			end
			local pm = parent:FindFirstAncestorOfClass("Model")
			if pm and pm ~= Workspace then
				return pm
			end
		end
	end
	return nil
end

-- RaycastParams has no Clone member on this client (calling params:Clone() or
-- params.Clone() throws "Clone is not a valid member of RaycastParams"), so
-- copy the fields into a fresh object instead. pcall per property keeps older
-- clients happy when a newer field is missing.
local function cloneRaycastParams(params)
	if not params then
		return nil
	end
	local okNew, copy = pcall(function()
		return RaycastParams.new()
	end)
	if not okNew or not copy then
		return nil
	end
	local okType, ft = pcall(function()
		return params.FilterType
	end)
	if okType and ft ~= nil then
		pcall(function()
			copy.FilterType = ft
		end)
	end
	local okList, existing = pcall(function()
		return params.FilterDescendantsInstances
	end)
	if okList and type(existing) == "table" then
		local list = {}
		for _, inst in ipairs(existing) do
			if typeof(inst) == "Instance" then
				list[#list + 1] = inst
			end
		end
		pcall(function()
			copy.FilterDescendantsInstances = list
		end)
	end
	local okWater, water = pcall(function()
		return params.IgnoreWater
	end)
	if okWater and water ~= nil then
		pcall(function()
			copy.IgnoreWater = water
		end)
	end
	local okColl, coll = pcall(function()
		return params.CollisionGroup
	end)
	if okColl and coll ~= nil then
		pcall(function()
			copy.CollisionGroup = coll
		end)
	end
	local okResp, resp = pcall(function()
		return params.RespectCanCollide
	end)
	if okResp and resp ~= nil then
		pcall(function()
			copy.RespectCanCollide = resp
		end)
	end
	local okBrute, brute = pcall(function()
		return params.BruteForceAllSlow
	end)
	if okBrute and brute ~= nil then
		pcall(function()
			copy.BruteForceAllSlow = brute
		end)
	end
	return copy
end

-- Returns a copy of the game's RaycastParams with the target's vehicle added
-- to the exclude list, or the original params when there is nothing to exclude.
-- If the character is parented inside the vehicle model, exclude its parts
-- individually so the target itself stays hittable.
local function excludeVehicle(params, vehicle, char)
	if not vehicle or not params then
		return params
	end
	local copy = cloneRaycastParams(params)
	if not copy then
		return params
	end
	local okType, ft = pcall(function()
		return copy.FilterType
	end)
	if okType and ft == Enum.RaycastFilterType.Include then
		return params -- whitelist cannot be extended into an exclusion
	end
	local okList, existing = pcall(function()
		return copy.FilterDescendantsInstances
	end)
	if not okList or type(existing) ~= "table" then
		return params
	end
	local list = {}
	for _, inst in ipairs(existing) do
		if typeof(inst) == "Instance" then
			table.insert(list, inst)
		end
	end
	local containsChar = char and char:IsDescendantOf(vehicle)
	if not containsChar then
		table.insert(list, vehicle)
	else
		local okD, desc = pcall(function()
			return vehicle:GetDescendants()
		end)
		if not okD or not desc then
			return params
		end
		for _, d in ipairs(desc) do
			if d:IsA("BasePart") and not d:IsDescendantOf(char) then
				table.insert(list, d)
			end
		end
	end
	local okSet = pcall(function()
		copy.FilterDescendantsInstances = list
	end)
	if not okSet then
		return params
	end
	return copy
end

-- Fallback when the vehicle could not be found from Humanoid.SeatPart: the
-- redirected ray already hit a part; if that part belongs to a model holding a
-- Seat occupied by the target, exclude that vehicle too and retry once.
local function vehicleFromHit(hitInst, char, hum)
	if not hitInst or not hum then
		return nil
	end
	local candidates = {}
	local model = hitInst:FindFirstAncestorOfClass("Model")
	if model and model ~= char and model ~= Workspace then
		table.insert(candidates, model)
	end
	local p = hitInst.Parent
	if p and p ~= Workspace and p ~= model and p ~= char then
		table.insert(candidates, p)
	end
	for _, node in ipairs(candidates) do
		local ok, seat = pcall(function()
			for _, d in ipairs(node:GetDescendants()) do
				if d:IsA("Seat") then
					local okO, occ = pcall(function()
						return d.Occupant
					end)
					if okO and occ == hum then
						return d
					end
				end
			end
			return nil
		end)
		if ok and seat then
			return seat:FindFirstAncestorOfClass("Model") or seat.Parent or node
		end
	end
	return nil
end

local hookOwnVehicle = nil -- refreshed in render; the namecall hook must not look it up itself
local hookSeated = false -- declared before resolve so seated lead reads the live flag

-- True while the character is jumping / falling. FloorMaterial catches the
-- whole arc (including the apex, where vertical velocity crosses zero) and the
-- root velocity fallback covers rigs that never set FloorMaterial.
local function isCharacterAirborne(char, hum)
	if not char then
		return false
	end
	local seated = false
	if hum then
		-- a seated Humanoid always reports FloorMaterial Air (vehicle physics),
		-- so ignore only that signal while seated
		local okSeat, sit, sp = pcall(function()
			return hum.Sit, hum.SeatPart
		end)
		seated = okSeat and (sit or sp ~= nil)
		if not seated then
			local ok, fm = pcall(function()
				return hum.FloorMaterial
			end)
			if ok and fm == Enum.Material.Air then
				return true
			end
		end
	end
	if seated then
		-- a vehicle's welded character reports the car's AssemblyLinearVelocity,
		-- so curbs/slopes/bumps look like a jump arc; vehicle motion is coherent
		-- (never the sign-flipping jump arc the air gate exists for), so a
		-- seated character is never treated as airborne
		return false
	end
	local root = char.PrimaryPart or char:FindFirstChild("HumanoidRootPart")
	if root then
		local ok, v = pcall(function()
			return root.AssemblyLinearVelocity
		end)
		if ok and typeof(v) == "Vector3" and math.abs(v.Y) > 6 then
			return true
		end
	end
	return false
end

-- returns part, aimPos, screenDistance or nil
local function resolve(plr, cam, fov, ref)
	if plr == LocalPlayer then
		return nil
	end
	if IGNORE.has(plr) then
		return nil
	end
	local char = plr.Character
	if not char or not char.Parent then
		return nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or isDead(char, hum) then
		return nil
	end
	if CONFIG.TeamCheck and LocalPlayer.Team and plr.Team == LocalPlayer.Team then
		return nil
	end

	local part = rollPart(char, plr, CONFIG.AimPart)
	if not (part and part:IsA("BasePart") and part.Parent) then
		return nil
	end

	local origin = cam.CFrame.Position
	local okPos, pos = pcall(function()
		return part.Position
	end)
	if not okPos or typeof(pos) ~= "Vector3" then
		return nil
	end

	local vel
	pcall(function()
		vel = part.AssemblyLinearVelocity
	end)
	local leadTime = CONFIG.Prediction or 0
	local inVehicle = hookSeated
	if not inVehicle and hum then
		local okSeat, sp, sit = pcall(function()
			return hum.SeatPart, hum.Sit
		end)
		inVehicle = okSeat and (sp ~= nil or sit == true)
	end
	if inVehicle and (CONFIG.VehicleLead or 0) > leadTime then
		leadTime = CONFIG.VehicleLead or 0
	end
	if leadTime > 0 and typeof(vel) == "Vector3" and vel.Magnitude > 0.01 then
		local lead = vel * leadTime
		if inVehicle then
			-- vehicle velocity is coherent: lead the car as one object, capped
			-- so a fast car does not pull the aim point through its own shell
			local lm = lead.Magnitude
			if lm > 8 then
				lead = lead * (8 / lm)
			end
		elseif isCharacterAirborne(char, hum) then
			-- never lead the jump arc: vertical velocity flips sign mid-jump, so
			-- leading it aimed 3-5 studs above/below the real body and the
			-- redirected shot visibly bent away from the crosshair
			lead = Vector3.new(lead.X, 0, lead.Z)
			local cap = CONFIG.AirLeadClamp or 0
			local lm = lead.Magnitude
			if cap > 0 and lm > cap then
				lead = lead * (cap / lm)
			end
		end
		pos = pos + lead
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
		internalRay = true
		local vehicle = vehicleOf(char, hum)
		local wp = excludeVehicle(rayParams, vehicle, char)
		-- seated shooters: the camera sits in/behind their own car, so the
		-- camera->target visibility ray was hitting the shooter's own shell and
		-- rejecting every target while in a vehicle
		local myVeh = hookOwnVehicle
		local myChar = LocalPlayer.Character
		if myVeh and myChar and myVeh ~= vehicle then
			wp = excludeVehicle(wp, myVeh, myChar)
		end
		local okRay, hit = pcall(function()
			return Workspace:Raycast(origin, delta, wp)
		end)
		internalRay = false
		if not okRay then
			hit = nil -- a failed ray must not blind the scan
		end
		if hit and hit.Instance and not hit.Instance:IsDescendantOf(char) then
			local hitDist = (hit.Position - origin).Magnitude
			-- own weapon / first person viewmodel sits right in front of the camera
			if hitDist >= CONFIG.IgnoreNear then
				return nil
			end
		end
	end

	return part, pos, dist
end

local aiming = false
local toggled = false
local locked = nil

-- own camera rotation while aiming: games rewrite Camera.CFrame every frame,
-- so lerping from the live camera gets erased and reads as weak + jittery
local aimCFrame = nil
local cameraOwned = false -- true only when aimCamera wrote the camera this frame
local smoothPos = nil
local lastTargetPart = nil
local AIM_POS_STABILIZE = 28 -- per second filter on the target point

-- silent aim state: where the client should claim it is pointing
local silentPos = nil
local silentPart = nil
local silentChar = nil
local silentHum = nil
local silentVehicle = nil
local silentShots = 0
local silentHits = 0
local silentPierced = 0
local silentSkipped = 0
local silentGated = 0 -- shot-like rays left raw by the stealth gates (range/angle/accuracy)
local silentReact = 0 -- redirects held back only by the human reaction delay
local silentFireRewrites = 0 -- Fire remotes whose direction was aligned to the redirected hit
-- Ring of recent redirected hits { origin, hit, at }. Ambient per-frame shot-like
-- raycasts overwrite a single slot before the real trigger Fire arrives, so the
-- Fire rewrite matches its origin against the whole ring instead of the latest.
local recentSilentHits = {}
local silentAcquireAt = -1e9 -- os.clock() when the current silent target was first engaged
-- Aim-stream alignment: the vector Aim/Track/AimSync send is unmeasured. These
-- counters prove at runtime whether it behaves like a camera direction before a
-- single byte is rewritten; the hook reads them directly. One table to keep the
-- top-level local budget under Lua's 200 limit.
local streamState = {
	samples = 0,
	dirHits = 0,
	rewrites = 0, -- Aim/Track/AimSync samples rewritten to the target dir
	aim = nil, -- last aligned unit direction we told the server
	aimAt = 0,
	acquireChar = nil, -- what silentChar was last frame, to detect a new engagement
	lastChar = nil, -- previous non-nil silentChar, so a one-frame drop is not a new engagement
	lastSeen = -1e9, -- os.clock() the current silentChar was last actively tracked
	myAir = false, -- local player is airborne this frame (refreshed in render)
	targetAir = false, -- silent target is airborne this frame
	air = false, -- either side airborne: airborne gate + jump-safe lead apply
	curveDeg = 0, -- last measured angle between the game's shot dir and the redirect
	humanMisses = 0, -- deliberate spread misses added by SilentAccuracy while Humanize is on
	reactNeed = nil, -- per-engagement reaction hold (base ReactMs + random jitter when SessionGuard)
	guardShots = 0, -- redirected body shots decided by the session statistical governor
	guardHits = 0, -- of those, decided hits
	guardMisses = 0, -- of those, decided misses
	guardStreak = 0, -- consecutive hit decisions (forces a miss before it gets long)
}
local silentCarSkip = false
local hookSeatPart = nil -- the Seat/base part the local player sits on (hook-safe cached)
-- Seated-shooter diagnostics for F8: rays = workspace Raycasts seen while
-- seated, shots = passed looksLikeShot, redirects = got a silent aim point,
-- hits = landed on the target char, fires = WeaponRemotes.Fire while seated,
-- reason/detail = why the last seated ray did not land.
local seatedDiag = {
	rays = 0,
	shots = 0,
	redirects = 0,
	hits = 0,
	fires = 0,
	rewrites = 0,
	camGate = 0, -- seated shots the game dir gated but the camera was on target
	probes = 0, -- own-vehicle physics rays (wheel/suspension) left untouched
	ownBlocked = 0, -- seated redirects that would have passed through the own car (raw shot handed back)
	reason = "none",
	detail = "none",
	ray = "none", -- last seated ray: origin and length
}
local refreshHookVehicle = function() end
local setMouseHook = function() end -- installed later, no-op until then

-- Server verdicts on our shots: HitBlocked / HitConfirm are server->client
-- remotes on Hoodside. A climb in blocked right after silent aim turns on means
-- the server is rejecting the redirected trajectories (wall/range/aim check),
-- which is the fingerprint that gets an account banned after a few kills.
local srvFeedback = { blocked = 0, confirmed = 0, lastBlocked = "none" }
local srvConns = {}

-- Shot telemetry for F8: what the game's streamed aim remotes carry and whether
-- the Fire direction points at the same place as the camera aim / aim stream /
-- silent target. Used to tell which server-side check is flagging the account.
-- fmtShort runs inside the namecall hook: property reads and plain functions only.
local shotTelemetry = {
	fireAt = -1e9,
	fireArgc = 0,
	fireA4 = "none",
	fireAimDot = "n/a",
	fireSilentDot = "n/a",
	fireAimStreamDot = "n/a",
	fireRewritten = false,
	aimRemote = "none",
	aimAt = -1e9,
	aimArgc = 0,
	aimVec = "none",
	aimVecDotCam = "n/a",
	aimSample = "none",
	aimVecRaw = nil,
}

local function fmtShort(v, depth)
	local tv = typeof(v)
	if tv == "Vector3" then
		return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
	elseif tv == "Instance" then
		local ok, n = pcall(function()
			return v.Name
		end)
		return "Inst:" .. (ok and tostring(n) or "?")
	elseif type(v) == "table" and (depth or 0) < 2 then
		local parts, n = {}, 0
		for k, val in pairs(v) do
			n = n + 1
			if n > 8 then
				parts[#parts + 1] = "..."
				break
			end
			parts[#parts + 1] = tostring(k) .. "=" .. fmtShort(val, (depth or 0) + 1)
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(v)
end

local function dotUnit(a, b)
	if typeof(a) ~= "Vector3" or typeof(b) ~= "Vector3" then
		return nil
	end
	local am, bm = a.Magnitude, b.Magnitude
	if am < 0.0001 or bm < 0.0001 then
		return nil
	end
	return (a.X * b.X + a.Y * b.Y + a.Z * b.Z) / (am * bm)
end
do
	local attached = {}
	local function attachFeedback(remote)
		if not remote or attached[remote] then
			return
		end
		local rname = remote.Name
		if rname ~= "HitBlocked" and rname ~= "HitConfirm" then
			return
		end
		attached[remote] = true
		pcall(function()
			local conn = remote.OnClientEvent:Connect(function(...)
				if rname == "HitBlocked" then
					srvFeedback.blocked = srvFeedback.blocked + 1
					local a1 = ...
					if typeof(a1) == "string" then
						srvFeedback.lastBlocked = a1
					elseif typeof(a1) == "Instance" then
						srvFeedback.lastBlocked = a1.Name
					else
						srvFeedback.lastBlocked = tostring(a1)
					end
				else
					srvFeedback.confirmed = srvFeedback.confirmed + 1
				end
			end)
			srvConns[#srvConns + 1] = conn
		end)
	end
	pcall(function()
		local rs = game:GetService("ReplicatedStorage")
		local wr = rs:FindFirstChild("WeaponRemotes")
		if wr then
			for _, ch in ipairs(wr:GetChildren()) do
				attachFeedback(ch)
			end
			local conn = wr.ChildAdded:Connect(attachFeedback)
			srvConns[#srvConns + 1] = conn
		end
	end)
end

-- Exposed-part pick for vehicle targets. Piercing the car shell for every
-- seated shot works client-side, but the server can reproduce the real ray
-- and sees a bullet go through the door: that is a wallbang and gets flagged
-- far more than a ground shot. Prefer a body part the camera can see without
-- crossing the car, so the hit is one a legit player could have made.
local vehicleVisChar, vehicleVisPart, vehicleVisPreferred, vehicleVisAt = nil, nil, nil, 0
-- Window-first classification: only a part that is clearly a car window may
-- be targeted to break it. Everything else stays a solid obstruction and the
-- redirect is aborted instead of wallbanging the shell. Kept on hookState so
-- the main chunk does not gain another top-level local (200-local O0 limit).
hookState.isGlassPart = function(part)
	if not part then
		return false
	end
	local okName, name = pcall(function()
		return part.Name
	end)
	if okName and type(name) == "string" then
		local low = string.lower(name)
		for _, w in ipairs({ "glass", "window", "windshield", "vidro", "janela", "ventana", "ventanilla", "parabrisa", "vidrio" }) do
			if string.find(low, w, 1, true) then
				return true
			end
		end
	end
	local okMat, mat = pcall(function()
		return part.Material
	end)
	if okMat and mat == Enum.Material.Glass then
		return true
	end
	local okAttr, br = pcall(function()
		return part:GetAttribute("Breakable") or part:GetAttribute("breakable") or part:GetAttribute("Glass")
	end)
	return okAttr and br ~= nil and br ~= false
end
local function visibleVehiclePart(char, vehicle, cam, preferred)
	local now = os.clock()
	if vehicleVisChar == char and vehicleVisPreferred == preferred and now - vehicleVisAt < 0.1 then
		return vehicleVisPart, hookState.visBlock, hookState.visBlockPos
	end
	vehicleVisChar, vehicleVisPreferred, vehicleVisAt = char, preferred, now
	vehicleVisPart = nil
	hookState.visBlock, hookState.visBlockPos = nil, nil
	local origin = cam.CFrame.Position
	-- the shooter's own car must not count as an obstruction (camera sits inside it)
	local myChar = LocalPlayer.Character
	local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
	local myVeh = myChar and vehicleOf(myChar, myHum) or nil
	local rp = myVeh and excludeVehicle(rayParams, myVeh, myChar) or rayParams
	local cand, seen = {}, {}
	local function add(p)
		if p and not seen[p] and p:IsA("BasePart") then
			seen[p] = true
			cand[#cand + 1] = p
		end
	end
	add(preferred)
	add(char:FindFirstChild("Head"))
	add(char:FindFirstChild("UpperTorso"))
	add(char:FindFirstChild("Torso"))
	add(char:FindFirstChild("LowerTorso"))
	add(char:FindFirstChild("HumanoidRootPart"))
	if #cand == 0 then
		local okD, desc = pcall(function()
			return char:GetDescendants()
		end)
		if okD and desc then
			for _, d in ipairs(desc) do
				if #cand >= 6 then
					break
				end
				add(d)
			end
		end
	end
	for _, p in ipairs(cand) do
		local okP, pos = pcall(function()
			return p.Position
		end)
		if okP and typeof(pos) == "Vector3" then
			local delta = pos - origin
			if delta.Magnitude >= 0.5 then
				-- our own visibility probe: the silent-aim hook must never redirect it
				internalRay = true
				local okR, hit = pcall(function()
					return Workspace:Raycast(origin, delta, rp)
				end)
				internalRay = false
				if okR and hit and hit.Instance then
					if hit.Instance:IsDescendantOf(char) then
						vehicleVisPart = p
						hookState.visBlock, hookState.visBlockPos = nil, nil
						return p
					elseif hit.Instance:IsDescendantOf(vehicle) and not hookState.visBlock then
						-- remember the first car part that blocks a body ray
						hookState.visBlock = hit.Instance
						hookState.visBlockPos = hit.Position
					end
				end
			end
		end
	end
	return nil, hookState.visBlock, hookState.visBlockPos
end

local function scoreFor(plr, pos, dist, camPos)
	if CONFIG.TargetMode == "Distance" then
		return (pos - camPos).Magnitude
	elseif CONFIG.TargetMode == "Health" then
		local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
		return (hum and hum.Health) or math.huge
	end
	return dist
end

local function getTarget(cam, ref)
	local function safeResolve(plr)
		local ok, part, pos, dist = pcall(resolve, plr, cam, CONFIG.FOV, ref)
		if not ok then
			return nil -- one broken character must not kill the whole scan
		end
		return part, pos, dist
	end

	local function safeResolveWide(plr)
		local ok, part, pos, dist = pcall(resolve, plr, cam, CONFIG.FOV * 1.35, ref)
		if not ok then
			return nil
		end
		return part, pos, dist
	end

	local camPos = cam.CFrame.Position

	-- Sticky only wins outright in Screen mode. For Distance / Health the held
	-- target is just a candidate with a 15% grace, otherwise keeping the old
	-- lock early meant a closer player entering the ring was ignored and the
	-- shot kept bending to the far one.
	local stickyPart, stickyPos, stickyScore
	if CONFIG.Sticky and locked then
		local part, pos, dist = safeResolveWide(locked)
		if part then
			if CONFIG.TargetMode == "Screen" then
				return part, pos, locked
			end
			stickyPart, stickyPos, stickyScore = part, pos, scoreFor(locked, pos, dist, camPos)
		else
			locked = nil
		end
	end

	local bestPlr, bestPart, bestPos, bestScore
	bestScore = math.huge
	for _, plr in ipairs(Players:GetPlayers()) do
		local part, pos, dist = safeResolve(plr)
		if part then
			local score = scoreFor(plr, pos, dist, camPos)
			if score < bestScore then
				bestPlr, bestPart, bestPos, bestScore = plr, part, pos, score
			end
		end
	end

	if stickyPart and stickyScore and stickyScore <= bestScore * 1.15 then
		bestPlr, bestPart, bestPos, bestScore = locked, stickyPart, stickyPos, stickyScore
	end

	-- new engagement, new roll: the random pick is per target, not per frame
	if bestPlr and bestPlr ~= locked then
		randomPart[bestPlr] = nil
	end
	if not bestPlr then
		for k in pairs(randomPart) do
			randomPart[k] = nil
		end
	end
	locked = bestPlr
	return bestPart, bestPos, bestPlr
end

---------------------------------------------------------------------------
-- esp: chams + name / health tags
---------------------------------------------------------------------------
local espEntries = {}
local espRoot = nil

-- One hidden folder holds every ESP Highlight/BillboardGui; Adornee drives
-- placement so the target's character tree stays untouched.
local function ensureEspRoot()
	if espRoot and espRoot.Parent then
		return espRoot
	end
	if not HIDDEN then
		return nil
	end
	espRoot = Instance.new("Folder")
	espRoot.Name = randName()
	local ok = pcall(function()
		espRoot.Parent = HIDDEN
	end)
	if not ok then
		espRoot = nil
	end
	return espRoot
end

local function destroyEspEntry(e)
	if e.hl then
		e.hl:Destroy()
	end
	if e.bb then
		e.bb:Destroy()
	end
	if e.hpBb then
		e.hpBb:Destroy()
	end
end

local function clearEsp()
	for plr, e in pairs(espEntries) do
		destroyEspEntry(e)
		espEntries[plr] = nil
	end
end

-- Quiet tag palette: no backdrop, one muted semantic ramp for health.
-- Green -> amber -> red only when the value actually means something.
local function healthColor(frac)
	local healthy = Color3.fromRGB(96, 208, 164)
	local warn = Color3.fromRGB(230, 184, 96)
	local low = Color3.fromRGB(232, 104, 100)
	if frac >= 0.5 then
		return warn:Lerp(healthy, (frac - 0.5) * 2)
	end
	return low:Lerp(warn, frac * 2)
end

-- Health bar ramp: bright green at full, through bright yellow, to bright red.
local function barColor(frac)
	local green = Color3.fromRGB(30, 230, 60)
	local yellow = Color3.fromRGB(240, 220, 50)
	local red = Color3.fromRGB(240, 40, 40)
	if frac >= 0.5 then
		return yellow:Lerp(green, (frac - 0.5) * 2)
	end
	return red:Lerp(yellow, frac * 2)
end

-- Health widget geometry (pixels). Height is recomputed per player so the bar
-- matches the character's on-screen body height at any distance.
local HP_W = 40
local HP_BAR_H = 120
local HP_LABEL_H = 12
local HP_BAR_ANGLE = 0
local HP_SIDE_GAP = 1.75
local HP_BAR_MIN_PX = 8
local HP_BAR_W_RATIO = 0.03

---------------------------------------------------------------------------
-- name spoofer (local only): changes how names render on THIS client only.
-- nothing is sent to the server. menu: names tab, or getgenv().hsaim_names
---------------------------------------------------------------------------
local spoofMenuSG = nil
local refreshNameUi = nil
-- forward handles into the block below so the chunk stays far from Luau's
-- 200 active-local limit
local spoofState, setNameSpoof, unloadNameSpoof, spoofNameFor

do
	local TextChatService = game:GetService("TextChatService")
	local spoofAlive = true

	local NAME_MAX_LEN = 20 -- Roblox DisplayName limit
	local NAME_ALIAS_MAX = 6 -- old fakes remembered per player for label re-sweeps
	local SPOOF_TICK = 0.35 -- seconds between property re-asserts

	spoofState = {
		selfName = nil, -- fake for LocalPlayer
		othersName = nil, -- fake for every other player
		orig = {}, -- [userId] = { name, display, applied, aliases }
		chatHooked = false,
		prevIncoming = nil,
	}
	local state = spoofState
	local spoofConns = {}

	local function spoofTrim(v)
		if type(v) ~= "string" then
			return nil
		end
		v = string.gsub(v, "^%s+", "")
		v = string.gsub(v, "%s+$", "")
		if #v > NAME_MAX_LEN then
			v = string.sub(v, 1, NAME_MAX_LEN)
		end
		if v == "" then
			return nil
		end
		return v
	end

	-- single-pass replace: pats is a list of { token } sorted longest first,
	-- map[token] = dest (or false when dropped). Plain find (names can hold
	-- magic chars); at each position the earliest, then longest whole token
	-- wins, and the written dest is never rescanned, so original "Me" cannot
	-- re-match inside fake "Me20". Current dests are in the plan mapping to
	-- themselves, which protects an existing fake from being re-expanded.
	local function replaceMany(text, pats, map)
		if type(text) ~= "string" or text == "" or #pats == 0 then
			return text
		end
		-- whole-token matches only (neighbors not [%w_]): a short fake like "e"
		-- or a prefix name like "Bob" must not rewrite "hello" or "Bobby"
		local out, pos, n = {}, 1, #text
		local function tokenAt(a, b)
			if a > 1 then
				local c = string.sub(text, a - 1, a - 1)
				if string.find(c, "[%w_]") then
					return false
				end
			end
			if b < n then
				local c = string.sub(text, b + 1, b + 1)
				if string.find(c, "[%w_]") then
					return false
				end
			end
			return true
		end
		while pos <= n do
			local bestS, bestE, bestTo
			for _, p in ipairs(pats) do
				local s = p[1]
				local to = map[s]
				if to then
					local init = pos
					while true do
						local a, b = string.find(text, s, init, true)
						if not a then
							break
						end
						if tokenAt(a, b) then
							if not bestS or a < bestS or (a == bestS and b > bestE) then
								bestS, bestE, bestTo = a, b, to
							end
							break
						end
						init = a + 1
					end
				end
			end
			if not bestS then
				break
			end
			if bestS > pos then
				out[#out + 1] = string.sub(text, pos, bestS - 1)
			end
			out[#out + 1] = bestTo
			pos = bestE + 1
		end
		if #out == 0 then
			return text
		end
		out[#out + 1] = string.sub(text, pos)
		return table.concat(out)
	end

	local function spoofPlayerByUid(uid)
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr.UserId == uid then
				return plr
			end
		end
		return nil
	end

	-- captured once, before any fake name is written, so repeated A->B->C
	-- changes never overwrite the real name that has to be restored later
	local function origOf(plr)
		local uid = plr.UserId
		local info = state.orig[uid]
		if not info then
			info = { name = plr.Name, display = plr.DisplayName, applied = nil, aliases = {} }
			state.orig[uid] = info
		end
		return info
	end

	local function aliasListed(list, s)
		for _, a in ipairs(list) do
			if a == s then
				return true
			end
		end
		return false
	end

	-- old names to rewrite toward the current target, longest first so a short
	-- fake can never eat a longer original before it gets its own pass
	local function sourcesFor(info, target, includeOriginals)
		local sources, seen = {}, {}
		local function add(s)
			if type(s) == "string" and s ~= "" and s ~= target and not seen[s] then
				seen[s] = true
				sources[#sources + 1] = s
			end
		end
		for _, a in ipairs(info.aliases) do
			add(a)
		end
		if includeOriginals then
			add(info.name)
			add(info.display)
		end
		table.sort(sources, function(a, b)
			return #a > #b
		end)
		return sources
	end

	-- explicit if/else: `cond and selfName or othersName` hands othersName to
	-- the local player whenever selfName is nil (cleared), which is wrong
	local function targetFor(plr)
		if plr == LocalPlayer then
			return state.selfName
		end
		return state.othersName
	end

	-- a fake shared by several players (everyone-else spoof) cannot be traced
	-- back to one owner in shared UI (chat/leaderboard) when those owners go to
	-- different names. An alias is only ambiguous when its owners disagree on
	-- the destination (e.g. clearing to each player's own original); changing
	-- one shared fake to another shared fake stays unambiguous and rewrites.
	local function buildAmbiguousAliases()
		local destByAlias, ambiguous = {}, {}
		for _, plr in ipairs(Players:GetPlayers()) do
			local info = state.orig[plr.UserId]
			if info then
				local d = targetFor(plr) or info.display
				for _, a in ipairs(info.aliases) do
					if not ambiguous[a] then
						local prev = destByAlias[a]
						if prev == nil then
							destByAlias[a] = d
						elseif prev ~= d then
							ambiguous[a] = true
						end
					end
				end
			end
		end
		return ambiguous
	end

	-- one GetDescendants walk per root, labels rewritten with a pats/map plan
	local function sweepPlan(root, pats, map)
		if not root or #pats == 0 then
			return
		end
		local ok, list = pcall(function()
			return root:GetDescendants()
		end)
		if not ok or type(list) ~= "table" then
			return
		end
		for _, d in ipairs(list) do
			if d:IsA("TextLabel") then
				local mine = spoofMenuSG ~= nil and (d == spoofMenuSG or d:IsDescendantOf(spoofMenuSG))
				if not mine then
					local okT, t = pcall(function()
						return d.Text
					end)
					if okT and type(t) == "string" and t ~= "" then
						local nt = replaceMany(t, pats, map)
						if nt ~= t then
							pcall(function()
								d.Text = nt
							end)
						end
					end
				end
			end
		end
	end

	-- one player's character labels: sources -> to, with `to` protected
	local function sweepRoot(root, sources, to)
		if not root or type(to) ~= "string" or to == "" or #sources == 0 then
			return
		end
		local map, pats = {}, {}
		map[to] = to
		pats[1] = { to }
		for _, s in ipairs(sources) do
			if type(s) == "string" and s ~= "" and map[s] == nil then
				map[s] = to
				pats[#pats + 1] = { s }
			end
		end
		table.sort(pats, function(a, b)
			return #a[1] > #b[1]
		end)
		sweepPlan(root, pats, map)
	end

	-- ONE PlayerGui walk for every spoofed player. The old code walked the
	-- whole PlayerGui once per spoofed player per tick; with everyone spoofed
	-- that was N full walks every 0.7s and the game hitched about once a
	-- second on mobile. Now it is a single traversal with a combined plan.
	-- includeRestored: also rewrite old fakes of players just restored this
	-- call (their info.applied is already nil by the time sweepGui runs)
	local function sweepGui(ambiguous, includeRestored)
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then
			return
		end
		local function active(info, target)
			if target ~= nil or info.applied ~= nil then
				return true
			end
			return includeRestored == true and #info.aliases > 0
		end
		local map, pats, dests = {}, {}, {}
		for _, plr in ipairs(Players:GetPlayers()) do
			local info = state.orig[plr.UserId]
			if info then
				local target = targetFor(plr)
				local dest = target or info.display
				if type(dest) == "string" and dest ~= "" and active(info, target) then
					dests[dest] = true
				end
			end
		end
		-- current destinations are protected tokens: they beat source prefixes
		for d in pairs(dests) do
			map[d] = d
			pats[#pats + 1] = { d }
		end
		for _, plr in ipairs(Players:GetPlayers()) do
			local info = state.orig[plr.UserId]
			if info then
				local target = targetFor(plr)
				local dest = target or info.display
				if type(dest) == "string" and dest ~= "" and active(info, target) then
					for _, s in ipairs(sourcesFor(info, target, target ~= nil)) do
						if not dests[s] and not (ambiguous and ambiguous[s]) then
							local cur = map[s]
							if cur == nil then
								map[s] = dest
								pats[#pats + 1] = { s }
							elseif cur ~= dest then
								map[s] = false -- owners disagree: leave shared UI alone
							end
						end
					end
				end
			end
		end
		if #pats == 0 then
			return
		end
		table.sort(pats, function(a, b)
			return #a[1] > #b[1]
		end)
		sweepPlan(pg, pats, map)
	end

	local function applyNameProps(plr, target)
		local info = origOf(plr)
		local shown = target or info.display
		pcall(function()
			plr.DisplayName = shown
		end)
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			pcall(function()
				hum.DisplayName = shown
			end)
		end
	end

	-- full pass for one player on a spoof change: bookkeeping + props + char
	-- labels (PlayerGui is swept once for everyone afterwards by sweepGui)
	local function applyOne(plr, target)
		pcall(function()
			local info = origOf(plr)
			local prev = info.applied
			-- prev ~= target: a re-assert of the same fake must not push the
			-- current target into the alias ring (it would erode old aliases)
			if prev and prev ~= target and prev ~= info.display and prev ~= info.name and not aliasListed(info.aliases, prev) then
				table.insert(info.aliases, prev)
				if #info.aliases > NAME_ALIAS_MAX then
					table.remove(info.aliases, 1)
				end
			end
			if target then
				for i = #info.aliases, 1, -1 do
					if info.aliases[i] == target then
						table.remove(info.aliases, i)
					end
				end
			end
			info.applied = target
			applyNameProps(plr, target)

			-- on a restore only the old fakes are rewritten; originals stay put
			local dest = target or info.display
			local sources = sourcesFor(info, target, target ~= nil)
			if type(dest) == "string" and dest ~= "" and #sources > 0 then
				sweepRoot(plr.Character, sources, dest)
			end
		end)
	end

	local function refreshNameSpoof()
		-- ambiguous must be built before applyOne mutates info.applied
		local ambiguous = buildAmbiguousAliases()
		local any = false
		for _, plr in ipairs(Players:GetPlayers()) do
			local target = targetFor(plr)
			local info = state.orig[plr.UserId]
			if target ~= nil or (info and info.applied ~= nil) then
				applyOne(plr, target)
				any = true
			end
		end
		if any then
			sweepGui(ambiguous, true)
		end
	end

	-- periodic re-assert: the game can reset DisplayName on respawn and re-emit
	-- nametag labels from it. Character labels are small; PlayerGui gets ONE
	-- combined walk every second tick.
	local function tickSpoof(doGui)
		local any, restored = false, false
		for _, plr in ipairs(Players:GetPlayers()) do
			local target = targetFor(plr)
			local info = state.orig[plr.UserId]
			if target ~= nil then
				any = true
				if not info or info.applied ~= target then
					applyOne(plr, target)
				else
					applyNameProps(plr, target)
					sweepRoot(plr.Character, sourcesFor(info, target, true), target)
				end
			elseif info and info.applied ~= nil then
				any = true
				restored = true
				applyOne(plr, nil)
			end
		end
		if doGui and any then
			sweepGui(buildAmbiguousAliases(), restored)
		end
	end

	function setNameSpoof(which, raw)
		local v = spoofTrim(raw)
		if which == "me" then
			state.selfName = v
		else
			state.othersName = v
		end
		refreshNameSpoof()
		if refreshNameUi then
			pcall(refreshNameUi)
		end
	end

	local function installNameChat()
		if state.chatHooked then
			return
		end
		pcall(function()
			if TextChatService.ChatVersion ~= Enum.ChatVersion.TextChatService then
				return
			end
			state.prevIncoming = TextChatService.OnIncomingMessage
			TextChatService.OnIncomingMessage = function(message)
				local props = nil
				local prev = state.prevIncoming
				if type(prev) == "function" then
					local okp, p = pcall(prev, message)
					if okp and typeof(p) == "TextChatMessageProperties" then
						props = p
					end
				end
				local src = message and message.TextSource
				local plr = src and spoofPlayerByUid(src.UserId)
				local fake = nil
				if plr then
					fake = targetFor(plr)
				end
				if fake then
					if not props then
						props = Instance.new("TextChatMessageProperties")
					end
					props.PrefixText = fake .. ":"
				end
				return props
			end
			state.chatHooked = true
		end)
	end

	local function restoreNameChat()
		if not state.chatHooked then
			return
		end
		pcall(function()
			if type(state.prevIncoming) == "function" then
				TextChatService.OnIncomingMessage = state.prevIncoming
			else
				TextChatService.OnIncomingMessage = nil
			end
		end)
		state.chatHooked = false
		state.prevIncoming = nil
	end

	local function hookSpoofPlayer(plr)
		local ok, conn = pcall(function()
			return plr.CharacterAdded:Connect(function()
				task.defer(function()
					if spoofAlive and plr.Parent then
						pcall(refreshNameSpoof)
					end
				end)
			end)
		end)
		if ok and conn then
			table.insert(spoofConns, conn)
		end
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		hookSpoofPlayer(plr)
	end
	pcall(function()
		table.insert(spoofConns, Players.PlayerAdded:Connect(function(plr)
			-- capture the real name before an active others-spoof touches it
			pcall(origOf, plr)
			hookSpoofPlayer(plr)
			task.defer(function()
				if spoofAlive then
					pcall(refreshNameSpoof)
				end
			end)
		end))
	end)

	local nameApi = {}

	function unloadNameSpoof()
		spoofAlive = false
		state.selfName = nil
		state.othersName = nil
		pcall(refreshNameSpoof)
		restoreNameChat()
		for _, c in ipairs(spoofConns) do
			pcall(function()
				c:Disconnect()
			end)
		end
		spoofConns = {}
		if getgenv().hsaim_names == nameApi then
			getgenv().hsaim_names = nil
		end
	end

	function nameApi.setSelf(raw)
		setNameSpoof("me", raw)
		return state.selfName
	end
	function nameApi.setOthers(raw)
		setNameSpoof("others", raw)
		return state.othersName
	end
	function nameApi.clearSelf()
		setNameSpoof("me", nil)
	end
	function nameApi.clearOthers()
		setNameSpoof("others", nil)
	end
	function nameApi.clear()
		setNameSpoof("me", nil)
		setNameSpoof("others", nil)
	end
	function nameApi.get()
		return state.selfName, state.othersName
	end
	getgenv().hsaim_names = nameApi

	function spoofNameFor(plr)
		local ok, uid = pcall(function()
			return plr.UserId
		end)
		if not ok or type(uid) ~= "number" then
			return nil
		end
		local info = state.orig[uid]
		if info and type(info.applied) == "string" and info.applied ~= "" then
			return info.applied
		end
		return nil
	end

	installNameChat()

	task.spawn(function()
		local tick = 0
		while spoofAlive do
			if state.selfName ~= nil or state.othersName ~= nil then
				tick = tick + 1
				pcall(tickSpoof, tick % 2 == 0)
			end
			task.wait(SPOOF_TICK)
		end
	end)
end

-- name spoofer bridge: our own spoof wins, then hsname.lua's
-- getgenv().hsname_display, then the replicated name
local function displayNameFor(plr)
	local own = spoofNameFor(plr)
	if own then
		return own
	end
	local hook = getgenv().hsname_display
	if type(hook) == "function" then
		local ok, n = pcall(hook, plr)
		if ok and type(n) == "string" and n ~= "" then
			return n
		end
	end
	return plr.Name
end
local function makeEsp(plr, char, head)
	local folder = ensureEspRoot()
	if not folder then
		return nil
	end

	local hl = Instance.new("Highlight")
	hl.Name = randName()
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.FillColor = Color3.fromRGB(96, 208, 164)
	hl.FillTransparency = 0.84
	hl.OutlineColor = Color3.fromRGB(134, 226, 190)
	hl.OutlineTransparency = 0.28
	hl.Adornee = char
	hl.Parent = folder

	-- name plate: its own billboard, centered above the head
	local bb = Instance.new("BillboardGui")
	bb.Name = randName()
	bb.Size = UDim2.fromOffset(120, 18)
	bb.StudsOffset = Vector3.new(0, 2.2, 0)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Adornee = head
	bb.Parent = folder

	local lbl = Instance.new("TextLabel")
	lbl.Name = "name"
	lbl.Position = UDim2.fromOffset(0, 0)
	lbl.Size = UDim2.new(1, 0, 0, 16)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamMedium
	lbl.TextSize = 13
	lbl.TextColor3 = Color3.fromRGB(240, 242, 245)
	lbl.TextStrokeTransparency = 0.45
	lbl.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	lbl.TextXAlignment = Enum.TextXAlignment.Center
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.Text = displayNameFor(plr)
	lbl.Parent = bb

	-- health widget: separate billboard pinned left of the body, spanning the
	-- projected body height; world offset + pixel height are refreshed in updateEsp
	local hpBb = Instance.new("BillboardGui")
	hpBb.Name = randName()
	hpBb.Size = UDim2.fromOffset(HP_W, HP_BAR_H + HP_LABEL_H + 2)
	hpBb.AlwaysOnTop = true
	hpBb.LightInfluence = 0
	hpBb.Adornee = head
	hpBb.Parent = folder

	local root = Instance.new("Frame")
	root.Name = "root"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(HP_W, HP_BAR_H + HP_LABEL_H + 2)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Parent = hpBb

	local track = Instance.new("Frame")
	track.Name = "bar"
	track.AnchorPoint = Vector2.new(0.5, 0)
	track.Position = UDim2.fromOffset(HP_W * 0.5, 0)
	track.Size = UDim2.fromOffset(5, HP_BAR_H)
	track.Rotation = HP_BAR_ANGLE
	track.BackgroundColor3 = Color3.fromRGB(30, 32, 36)
	track.BackgroundTransparency = 0.35
	track.BorderSizePixel = 0
	track.Parent = root

	local fill = Instance.new("Frame")
	fill.Name = "fill"
	fill.AnchorPoint = Vector2.new(0, 1)
	fill.Position = UDim2.fromScale(0, 1)
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(30, 230, 60)
	fill.BorderSizePixel = 0
	fill.Parent = track

	-- reference look: solid green bar with a thin black outline
	local barStroke = Instance.new("UIStroke")
	barStroke.Name = "outline"
	barStroke.Thickness = 1
	barStroke.Color = Color3.fromRGB(0, 0, 0)
	barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	barStroke.Parent = track

	local hpLbl = Instance.new("TextLabel")
	hpLbl.Name = "hp"
	hpLbl.Position = UDim2.fromOffset(0, HP_BAR_H + 2)
	hpLbl.Size = UDim2.fromOffset(HP_W, HP_LABEL_H)
	hpLbl.BackgroundTransparency = 1
	hpLbl.Font = Enum.Font.GothamMedium
	hpLbl.TextSize = 11
	hpLbl.TextColor3 = Color3.fromRGB(214, 218, 224)
	hpLbl.TextStrokeTransparency = 0.5
	hpLbl.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	hpLbl.TextXAlignment = Enum.TextXAlignment.Center
	hpLbl.Text = ""
	hpLbl.Parent = root

	return { char = char, head = head, hl = hl, bb = bb, hpBb = hpBb, root = root, track = track, lbl = lbl, hpLbl = hpLbl, barFill = fill, worldH = 5.5, dead = false }
end

local function updateEsp()
	if not CONFIG.ESP then
		if next(espEntries) then
			clearEsp()
		end
		return
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		local e = espEntries[plr]
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local head = char and (char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart"))

		local skip = plr == LocalPlayer or not char or not char.Parent or not hum or not head
		if not skip and CONFIG.TeamCheck and LocalPlayer.Team and plr.Team == LocalPlayer.Team then
			skip = true
		end

		if skip then
			if e then
				destroyEspEntry(e)
				espEntries[plr] = nil
			end
		else
			if e and e.char ~= char then
				destroyEspEntry(e)
				espEntries[plr] = nil
				e = nil
			end
			if not e then
				e = makeEsp(plr, char, head)
				if e then
					espEntries[plr] = e
				end
			end

			if e then
				-- the character can swap/rebuild parts on reset; re-adorn on change
				if e.head ~= head or not e.head.Parent then
					e.head = head
					e.bb.Adornee = head
					e.hpBb.Adornee = head
				end
				local dead = isDead(char, hum)
				e.dead = dead
				local nameText = displayNameFor(plr)
				if dead then
					-- dead bodies stay tracked and read as dead instead of
					-- vanishing; respawn flips them back to the live style
					local deadCol = Color3.fromRGB(150, 154, 162)
					e.lbl.Text = nameText .. " [DEAD]"
					e.lbl.TextColor3 = Color3.fromRGB(196, 198, 204)
					e.hpLbl.Text = "DEAD"
					e.hpLbl.TextColor3 = Color3.fromRGB(232, 104, 100)
					e.barFill.Size = UDim2.fromScale(1, 0)
					e.barFill.BackgroundColor3 = Color3.fromRGB(150, 50, 50)
					e.hl.FillColor = deadCol
					e.hl.OutlineColor = deadCol:Lerp(Color3.fromRGB(255, 255, 255), 0.25)
					e.hl.FillTransparency = 0.9
				else
					local hp = hum.Health
					local max = math.max(hum.MaxHealth, 1)
					local frac = math.clamp(hp / max, 0, 1)
					local col = healthColor(frac)

					e.lbl.Text = nameText
					e.lbl.TextColor3 = Color3.fromRGB(240, 242, 245)
					e.hpLbl.Text = tostring(math.ceil(hp))
					e.hpLbl.TextColor3 = Color3.fromRGB(214, 218, 224)
					e.barFill.Size = UDim2.fromScale(1, frac)
					e.barFill.BackgroundColor3 = barColor(frac)
					e.hl.FillColor = col
					e.hl.OutlineColor = col:Lerp(Color3.fromRGB(255, 255, 255), 0.25)
					e.hl.FillTransparency = 0.84
				end

				-- bounding box changes slowly; refresh at ESP rate, the per-frame
				-- widget placement runs in updateHpWidget so it tracks smoothly
				local rootPart = char:FindFirstChild("HumanoidRootPart") or head
				e.rootPart = rootPart
				e.worldH = 5.5
				e.centerOffset = Vector3.new(0, 0, 0)
				local okBox, bboxCF, bboxSize = pcall(function()
					return char:GetBoundingBox()
				end)
				if okBox and bboxCF and bboxSize then
					e.centerOffset = bboxCF.Position - rootPart.Position
					e.worldH = bboxSize.Y
				end
			end
		end
	end

	for plr, e in pairs(espEntries) do
		if not plr.Parent then
			destroyEspEntry(e)
			espEntries[plr] = nil
		end
	end
end

-- Per-frame health widget placement. Runs in render (not the 0.15s ESP tick)
-- so the bar sticks to the moving body smoothly like the engine-attached name.
local function updateHpWidget(e, cam)
	local head = e.head
	if not head or not head.Parent then
		return
	end
	local rootPart = e.rootPart
	local bodyCenter = (rootPart and rootPart.Parent and rootPart.Position or head.Position) + (e.centerOffset or Vector3.new(0, 0, 0))
	local worldH = e.worldH or 5.5
	local camPos = cam.CFrame.Position
	local dist = math.max((bodyCenter - camPos).Magnitude, 1)
	local focal = (math.max(cam.ViewportSize.Y, 1) * 0.5) / math.tan(math.rad(cam.FieldOfView) * 0.5)
	local bodyPx = worldH * focal / dist
	local okProj, topPt, botPt = pcall(function()
		return cam:WorldToViewportPoint(bodyCenter + Vector3.new(0, worldH * 0.5, 0)),
			cam:WorldToViewportPoint(bodyCenter - Vector3.new(0, worldH * 0.5, 0))
	end)
	if okProj and topPt and botPt and topPt.Z > 0 and botPt.Z > 0 then
		local projected = math.abs(botPt.Y - topPt.Y)
		if projected > 4 then
			bodyPx = projected
		end
	end
	-- far targets get a thin, short bar instead of one that dwarfs the player
	bodyPx = math.clamp(bodyPx, HP_BAR_MIN_PX, 600)
	local barW = math.clamp(bodyPx * HP_BAR_W_RATIO, 2, 5)
	local totalH = bodyPx + HP_LABEL_H + 2
	e.hpBb.Size = UDim2.fromOffset(HP_W, totalH)
	e.root.Size = UDim2.fromOffset(HP_W, totalH)
	e.track.Size = UDim2.fromOffset(barW, bodyPx)
	local textSize = math.clamp(math.floor(bodyPx * 0.045), 7, 11)
	if e.hpLbl.TextSize ~= textSize then
		e.hpLbl.TextSize = textSize
	end
	local barBottom = bodyPx * math.cos(math.rad(HP_BAR_ANGLE))
	e.hpLbl.Position = UDim2.fromOffset(0, barBottom + 2)

	-- left of the body on screen (camera-relative so it stays on the left
	-- from every viewing angle), centered on the body height
	local right = cam.CFrame.RightVector
	local flat = Vector3.new(right.X, 0, right.Z)
	if flat.Magnitude > 0.001 then
		flat = flat.Unit
	else
		flat = Vector3.new(1, 0, 0)
	end
	local shiftPx = (HP_LABEL_H + 2) * 0.5
	local shiftWorld = focal > 0 and (shiftPx * dist / focal) or 0
	-- widget center sits half the label strip BELOW body center so the bar
	-- (top portion of the widget) aligns with the body, label hangs under feet
	local desired = bodyCenter - flat * HP_SIDE_GAP - Vector3.new(0, shiftWorld, 0)
	e.hpBb.StudsOffsetWorldSpace = desired - head.Position
end

---------------------------------------------------------------------------
-- render
---------------------------------------------------------------------------

local espClock = 0

-- Rotate our own camera so the target sits exactly on `ref` — the cursor (or
-- the crosshair when the game hides it). That is also the screen point the game
-- turns into a shot, so aiming at the target means aiming at ref.
local function aimCamera(cam, pos, ref, dt)
	local livePos = cam.CFrame.Position
	if not aimCFrame then
		aimCFrame = cam.CFrame
	end
	aimCFrame = CFrame.new(livePos) * (aimCFrame - aimCFrame.Position)
	cam.CFrame = aimCFrame

	local origin = livePos
	local vp = cam.ViewportSize
	local h = math.max(vp.Y, 1)
	local focal = (h * 0.5) / math.tan(math.rad(cam.FieldOfView) * 0.5)
	if focal < 1 then
		focal = 1
	end

	local alpha = CONFIG.Snap and 1 or (1 - math.exp(-CONFIG.Smoothness * dt))

	local sp = cam:WorldToViewportPoint(pos)
	if sp.Z <= 0.01 then
		-- behind the camera: swing the view around, ignore the screen offset
		local dir = pos - origin
		if dir.Magnitude < 0.01 then
			return
		end
		local look = aimCFrame.LookVector:Lerp(dir.Unit, alpha)
		if look.Magnitude > 1e-4 then
			aimCFrame = CFrame.lookAt(origin, origin + look.Unit)
			cam.CFrame = aimCFrame
		end
		return
	end

	local ex = sp.X - ref.X
	local ey = sp.Y - ref.Y
	if math.abs(ex) < 0.75 and math.abs(ey) < 0.75 then
		return
	end

	-- snap onto a target that is far off the crosshair, glide once it is close
	local far = math.abs(ex) > 80 or math.abs(ey) > 80
	local k = far and 1 or alpha

	-- screen offset -> angle, rotate in local space so the offset shrinks
	local yaw = -math.atan(ex / focal) * k
	local pitch = -math.atan(ey / focal) * k
	local limit = 0.75
	yaw = math.clamp(yaw, -limit, limit)
	pitch = math.clamp(pitch, -limit, limit)

	aimCFrame = aimCFrame * CFrame.Angles(pitch, yaw, 0)
	cam.CFrame = aimCFrame
end

-- Drive the game's own camera with relative mouse deltas. Games that own the
-- camera (CameraType.Scriptable, LockCenter cursor) ignore Camera.CFrame writes
-- and keep their own yaw/pitch, but they all consume mouse movement. So: feed
-- the mouse, measure where the target lands, repeat. Gain self-tunes.
local mouseGain = 0.5
local mLastX, mLastY = 0, 0
local mFlips = 0
local mStall = 0
local mStuck = 0
local mFov = nil
local mCamType = nil
local mAccX, mAccY = 0, 0 -- sub-pixel leftover, spent on later frames

local function steerMouse(pos)
	if not pos or type(mousemoverel) ~= "function" then
		return false
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return false
	end
	local sp = cam:WorldToViewportPoint(pos)
	if sp.Z <= 0 then
		return false
	end

	-- ADS swaps the camera (third person shoulder, scriptable, narrower fov) and
	-- that changes how many degrees one pixel of mouse buys. re-tune instead of
	-- reading the new sensitivity as a stall.
	if cam.FieldOfView ~= mFov or cam.CameraType ~= mCamType then
		mFov = cam.FieldOfView
		mCamType = cam.CameraType
		mouseGain = 0.5
		mStuck = 0
		mFlips = 0
		mStall = 0
		mLastX, mLastY = 0, 0
		mAccX, mAccY = 0, 0
	end

	local cur = realMouseLocation()
	local ex = sp.X - cur.X
	local ey = sp.Y - cur.Y

	-- Tolerance in pixels, derived from how much of a stud one pixel is worth at
	-- this range. Near: sub-pixel is plenty. Far: a pixel is half a metre, so the
	-- controller has to chase fractions of a pixel instead of settling 3 px off.
	local camPos = cam.CFrame.Position
	local dist3d = (pos - camPos).Magnitude
	local vp = cam.ViewportSize
	local focal = (vp.Y * 0.5) / math.tan(math.rad(cam.FieldOfView) * 0.5)
	if focal < 1 then
		focal = 1
	end
	local tolPx = math.max(0.35, math.atan(0.45 / math.max(dist3d, 1)) * focal)

	if math.abs(ex) <= tolPx and math.abs(ey) <= tolPx then
		mLastX, mLastY = 0, 0
		mStall = 0
		mFlips = 0
		mAccX, mAccY = 0, 0
		return true
	end

	local flipped = (mLastX ~= 0 and ex * mLastX < 0) or (mLastY ~= 0 and ey * mLastY < 0)
	local shrinking = (math.abs(ex) + math.abs(ey)) < (math.abs(mLastX) + math.abs(mLastY))

	if flipped and not shrinking then
		mFlips = mFlips + 1
		if mFlips >= 2 then
			mouseGain = math.max(0.06, mouseGain * 0.6)
			mFlips = 0
		end
	elseif shrinking then
		mFlips = 0
		mStall = 0
	else
		mStall = mStall + 1
		if mStall >= 8 then
			mouseGain = math.min(3, mouseGain * 1.3)
			mStall = 0
		end
	end

	-- the game is not reacting to injected mouse movement at all: hand it back
	-- to the camera writer instead of spinning the pointer forever
	if shrinking then
		mStuck = 0
	else
		mStuck = mStuck + 1
		if mStuck > 90 then
			mStuck = 0
			mouseGain = 0.5
			return false
		end
	end

	mLastX, mLastY = ex, ey

	-- Whole pixels only: the pointer and every game reading it move in integers,
	-- so a 0.4 px correction would be thrown away every frame and the aim would
	-- park a couple of pixels off the head. At 200 studs two pixels is metres.
	-- Accumulate the fraction across frames and spend it when it adds up.
	local stepX = ex * mouseGain + mAccX
	local stepY = ey * mouseGain + mAccY
	local d = math.sqrt(stepX * stepX + stepY * stepY)
	local maxStep = 90
	if d > maxStep then
		local k = maxStep / d
		stepX, stepY = stepX * k, stepY * k
		mAccX, mAccY = 0, 0
	end

	local ix = stepX >= 0 and math.floor(stepX + 0.5) or math.ceil(stepX - 0.5)
	local iy = stepY >= 0 and math.floor(stepY + 0.5) or math.ceil(stepY - 0.5)
	mAccX = stepX - ix
	mAccY = stepY - iy
	if ix ~= 0 or iy ~= 0 then
		pcall(mousemoverel, ix, iy)
	end
	return true
end

-- Screen radius (px) of a cone of `deg` half-angle around the camera axis.
-- Camera.FieldOfView is vertical, so focal = (viewportHeight/2)/tan(fov/2).
local function gateRadiusPx(cam, deg)
	local vp = cam.ViewportSize
	local fov = tonumber(cam.FieldOfView) or 70
	local focal = (vp.Y * 0.5) / math.tan(math.rad(fov) * 0.5)
	return math.tan(math.rad(deg)) * focal
end

local function render(dt)
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	-- clear ownership first: if anything below errors, PreRender must not keep
	-- stamping a stale aimCFrame over the game's camera
	cameraOwned = false

	filterList = {}
	local myChar = LocalPlayer.Character
	if myChar then
		table.insert(filterList, myChar)
	end
	table.insert(filterList, Workspace.CurrentCamera)
	rayParams.FilterDescendantsInstances = filterList

	-- A dead/reset target must not keep the lock, the acquire-grace slot, or a
	-- pending Fire rewrite alive. Clearing lastChar makes the respawned body a
	-- fresh engagement, so the reaction clock re-arms instead of treating the
	-- death gap as a flicker. recentSilentHits entries carry their char.
	do
		local prevChar = streamState.lastChar
		if prevChar then
			local ph = prevChar.Parent and prevChar:FindFirstChildOfClass("Humanoid")
			if not prevChar.Parent or (ph and isDead(prevChar, ph)) then
				streamState.lastChar = nil
				streamState.lastSeen = -1e9
				if locked and locked.Character == prevChar then
					locked = nil
				end
			end
		end
		for i = #recentSilentHits, 1, -1 do
			local c = recentSilentHits[i].char
			if c then
				local h = c.Parent and c:FindFirstChildOfClass("Humanoid")
				if not c.Parent or (h and isDead(c, h)) then
					table.remove(recentSilentHits, i)
				end
			end
		end
	end

	-- refresh own seat/car before target resolution: resolve() wall-check
	-- excludes the shooter's own vehicle through hookOwnVehicle
	hookOwnVehicle = refreshHookVehicle()
	-- cache the shooter's own car shell (non-character parts) so a seated
	-- redirect can exclude the whole own vehicle in one cast instead of
	-- peeling it one part per cast and running out of budget on big cars
	if hookOwnVehicle and myChar then
		if hookState.ownVeh ~= hookOwnVehicle or hookState.ownVehChar ~= myChar then
			local ownParts = {}
			local okOwn, ownDesc = pcall(function()
				return hookOwnVehicle:GetDescendants()
			end)
			if okOwn and ownDesc then
				for _, d in ipairs(ownDesc) do
					if d:IsA("BasePart") and not d:IsDescendantOf(myChar) then
						ownParts[#ownParts + 1] = d
					end
				end
			end
			hookState.ownVeh = hookOwnVehicle
			hookState.ownVehChar = myChar
			hookState.ownVehParts = ownParts
		end
	else
		hookState.ownVeh = nil
		hookState.ownVehChar = nil
		hookState.ownVehParts = nil
	end

	local centerMode = isCenterMode()
	local ref = referencePoint(cam, centerMode)
	local targetPart, targetPos, targetPlr
	if aiming then
		targetPart, targetPos, targetPlr = getTarget(cam, ref)
	end

	if targetPos then
		if targetPart ~= lastTargetPart or not smoothPos then
			smoothPos = targetPos
			lastTargetPart = targetPart
		else
			local sa = 1 - math.exp(-AIM_POS_STABILIZE * dt)
			smoothPos = smoothPos:Lerp(targetPos, sa)
		end
	else
		smoothPos = nil
		lastTargetPart = nil
	end

	-- Visual aim gets the same acquire beat as silent aim. Humanize's ReactMs
	-- used to gate only the redirect, so the camera still locked and tracked a
	-- new target instantly - zero-reaction camera tracking on the aim stream.
	local visHold = false
	if targetPart then
		local nowV = os.clock()
		if targetPlr ~= streamState.visChar then
			streamState.visChar = targetPlr
			streamState.visAt = nowV
			streamState.reactNeedJitter = CONFIG.SessionGuard and (math.random() * 0.16) or 0
		end
		local reactHold = (CONFIG.ReactMs or 0) / 1000
		if CONFIG.SessionGuard then
			reactHold = reactHold + (streamState.reactNeedJitter or 0)
		end
		if CONFIG.Humanize and reactHold > 0
			and (nowV - (streamState.visAt or -1e9)) < reactHold then
			visHold = true
		end
	else
		streamState.visChar = nil
	end

	-- The game only owns the camera while the weapon is actually up (cursor
	-- locked or hidden). With a free cursor (weapon down / no aim state) mouse
	-- injection just drags the desktop cursor and writing Camera.CFrame freezes
	-- the real camera forever, so camera driving is gated on the game's state.
	-- Silent aim still resolves targets; only the visual write/injection stops.
	local gameOwnsCamera = UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default
		or not UserInputService.MouseIconEnabled

	local mouseDriven = false
	if targetPos and CONFIG.MouseAim and not visHold then
		-- mouse steering is safe with a free cursor: it only moves the pointer
		-- (that is the cursor-follow behavior); the camera freeze came from
		-- aimCamera writing Camera.CFrame while the game was not aiming
		mouseDriven = steerMouse(smoothPos)
	end

	if targetPos and not mouseDriven and CONFIG.VisualAim and gameOwnsCamera and not visHold then
		local vp = cam.ViewportSize
		aimCamera(cam, smoothPos, Vector2.new(vp.X * 0.5, vp.Y * 0.5), dt)
		cameraOwned = true
	else
		-- no aim write: keep our state glued to the live camera so re-lock starts clean
		aimCFrame = cam.CFrame
		cameraOwned = false
	end

	-- silent aim uses the live target position, not the smoothed camera point:
	-- the 28/s filter lags fast strafers and cars by studs, which is enough to
	-- turn a headshot into a miss or clip the car shell
	silentPart = (CONFIG.SilentAim and targetPart) or nil
	silentPos = (CONFIG.SilentAim and targetPos) or nil
	silentChar = nil
	silentHum = nil
	silentVehicle = nil
	if silentPart then
		-- ask the Player for its Character instead of walking ancestors: car
		-- systems parent the seated character under the car model, so the
		-- nearest Model ancestor is the vehicle, not the player (that bug left
		-- silentChar pointing at the car, no Humanoid, no vehicle exclusion and
		-- the shot died on the door).
		local char = targetPlr and targetPlr.Character
		if not (char and char.Parent) then
			char = silentPart:FindFirstAncestorOfClass("Model")
		end
		if char and char ~= Workspace and char:FindFirstChildOfClass("Humanoid") then
			local hum = char:FindFirstChildOfClass("Humanoid")
			silentChar = char
			silentHum = hum
			silentVehicle = vehicleOf(char, hum)
		end
	end
	silentCarSkip = false
	-- window-first state: recomputed from the live camera ray each frame.
	-- windowHits counts real Fire rewrites into the glass (not ambient rays).
	local prevWin = hookState.windowPart
	local prevWinHits = hookState.windowHits or 0
	hookState.windowPart = nil
	hookState.windowVeh = nil
	hookState.windowChar = nil
	hookState.windowBlock = "none"
	if silentPart and silentVehicle then
		local exposed, vehBlock, vehBlockPos = visibleVehiclePart(silentChar, silentVehicle, cam, silentPart)
		if exposed then
			if exposed ~= silentPart then
				silentPart = exposed
				local p = exposed.Position
				if CONFIG.Prediction > 0 then
					local okV, v = pcall(function()
						return exposed.AssemblyLinearVelocity
					end)
					if okV and typeof(v) == "Vector3" and v.Magnitude > 0.01 then
						p = p + v * CONFIG.Prediction
					end
				end
				silentPos = p
			end
			hookState.windowHits = 0
			hookState.windowBlock = "exposed"
		else
			-- no exposed body part: aim at the target car's breakable window
			-- and break it first. A door wallbang is the loudest shot this
			-- script can take, so Car Wallbang no longer peels the shell:
			-- an unbreakable or non-glass blocker skips the target instead.
			local glass = vehBlock ~= nil and vehBlock.Parent ~= nil and vehBlockPos ~= nil
				and hookState.isGlassPart(vehBlock) and not hookState.glassBlocked[vehBlock]
			local hits = (prevWin == vehBlock) and prevWinHits or 0
			if glass and hits >= 3 then
				-- did not break after three real shots: never keep shooting it
				hookState.glassBlocked[vehBlock] = true
				hookState.windowBlock = tostring(vehBlock.Name) .. ":" .. tostring(vehBlock.Material) .. ":unbroken"
				glass = false
			end
			if glass then
				hookState.windowPart = vehBlock
				hookState.windowVeh = silentVehicle
				hookState.windowChar = silentChar
				hookState.windowHits = hits
				hookState.windowBlock = tostring(vehBlock.Name) .. ":" .. tostring(vehBlock.Material) .. ":glass"
				silentPart = vehBlock
				local gp = vehBlockPos
				local leadTime = CONFIG.Prediction or 0
				if (CONFIG.VehicleLead or 0) > leadTime then
					leadTime = CONFIG.VehicleLead
				end
				if leadTime > 0 then
					local okGV, gv = pcall(function()
						return vehBlock.AssemblyLinearVelocity
					end)
					if okGV and typeof(gv) == "Vector3" and gv.Magnitude > 0.01 then
						local lead = gv * leadTime
						local lm = lead.Magnitude
						if lm > 8 then
							lead = lead * (8 / lm)
						end
						gp = gp + lead
					end
				end
				silentPos = gp
			else
				if vehBlock and hookState.windowBlock == "none" then
					hookState.windowBlock = tostring(vehBlock.Name) .. ":" .. tostring(vehBlock.Material) .. ":solid"
				end
				hookState.windowHits = 0
				silentPart = nil
				silentPos = nil
				silentChar = nil
				silentHum = nil
				silentVehicle = nil
				silentCarSkip = true
			end
		end
	else
		hookState.windowHits = 0
	end
	silentScreen = nil
	if CONFIG.SilentAim and targetPos then
		local sp = cam:WorldToViewportPoint(targetPos)
		if sp.Z > 0 then
			silentScreen = Vector2.new(sp.X, sp.Y)
		end
	end
	-- a new engagement restarts the reaction clock; the same target does not,
	-- and a brief drop (target clipped by the ring edge mid-jump) within 0.2s
	-- counts as the same engagement so the reaction hold does not re-arm on
	-- every hop; longer peeks back onto the same body are a fresh engagement
	local acqNow = os.clock()
	if silentChar then
		if silentChar ~= streamState.acquireChar then
			local gap = acqNow - (streamState.lastSeen or -1e9)
			local flicker = streamState.acquireChar == nil and streamState.lastChar == silentChar and gap <= 0.2
			streamState.acquireChar = silentChar
			if not flicker then
				silentAcquireAt = acqNow
				-- a fixed reaction time is its own signature (every engagement
				-- answered at exactly ReactMs); sample a fresh hold per target
				streamState.reactNeed = (CONFIG.ReactMs or 0) / 1000
					+ (CONFIG.SessionGuard and (math.random() * 0.16) or 0)
				streamState.reactNeedJitter = streamState.reactNeed - (CONFIG.ReactMs or 0) / 1000
			end
		end
		streamState.lastChar = silentChar
		streamState.lastSeen = acqNow
	else
		streamState.acquireChar = nil
	end
	-- airborne state for the jump-safe gate and prediction: read after the
	-- target/silent character refresh so both sides of the fight are known
	do
		local myCh = LocalPlayer.Character
		local myHum = myCh and myCh:FindFirstChildOfClass("Humanoid")
		streamState.myAir = (myCh and isCharacterAirborne(myCh, myHum)) and true or false
		streamState.targetAir = (silentChar and isCharacterAirborne(silentChar, silentHum)) and true or false
		streamState.air = streamState.myAir or streamState.targetAir
	end
	setMouseHook(CONFIG.SilentAim)

	-- FOV ring: plain pixel radius circle around the reference point.
	if ring then
		ring.Position = UDim2.fromOffset(ref.X, ref.Y)
		ring.Size = UDim2.fromOffset(CONFIG.FOV * 2, CONFIG.FOV * 2)
		ring.Visible = CONFIG.ShowFOV
		if ringStroke then
			ringStroke.Color = targetPart and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(255, 255, 255)
		end
	end

	-- Extra circle for the actual silent-aim angle limit. Mirrors the hook's
	-- effective gate: SilentMaxAngle, replaced by SeatGate when seated and >0,
	-- then tightened by AirGate while either side is airborne. Green when the
	-- current target sits inside the gate, amber otherwise.
	local gRing, gStroke = hookState.gateRing, hookState.gateStroke
	if gRing then
		local gateDeg = CONFIG.SilentMaxAngle or 0
		local seatGate = CONFIG.SeatGate or 0
		if hookSeated and seatGate > 0 then
			gateDeg = seatGate
		end
		local airGate = CONFIG.AirGate or 0
		if streamState.air and airGate > 0 and (gateDeg <= 0 or airGate < gateDeg) then
			gateDeg = airGate
		end
		local showGate = CONFIG.ShowGate and CONFIG.SilentAim and gateDeg > 0
		local gRadius = 0
		if showGate then
			local r = gateRadiusPx(cam, gateDeg)
			local vp = cam.ViewportSize
			local maxR = math.max(vp.X, vp.Y) * 2
			if r > 4 and r < maxR then
				gRadius = r
			end
		end
		if showGate and gRadius > 0 then
			gRing.Visible = true
			gRing.Position = UDim2.fromOffset(ref.X, ref.Y)
			gRing.Size = UDim2.fromOffset(gRadius * 2, gRadius * 2)
			if gStroke then
				local inGate = false
				local aimTarget = silentPos or targetPos
				if aimTarget then
					local okR, ray = pcall(function()
						return cam:ScreenPointToRay(ref.X, ref.Y)
					end)
					local dir = okR and ray and ray.Direction or nil
					if dir and dir.Magnitude > 0.001 then
						local to = aimTarget - cam.CFrame.Position
						local len = to.Magnitude
						if len > 0.01 then
							local dot = (dir.X * to.X + dir.Y * to.Y + dir.Z * to.Z) / (dir.Magnitude * len)
							if dot > 1 then
								dot = 1
							elseif dot < -1 then
								dot = -1
							end
							inGate = math.deg(math.acos(dot)) <= gateDeg
						end
					end
				end
				gStroke.Color = inGate and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(255, 190, 70)
			end
		else
			gRing.Visible = false
		end
	end

	-- an overlay error must never abort render mid-frame and leave the camera pinned
	local okDraw, errDraw = pcall(updateShotDebug, cam)
	if not okDraw then
		shotRecordInfo = "draw " .. tostring(errDraw)
	end

	if hudGui then
		hudGui.Visible = CONFIG.ShowHUD
		hudGui.Text = string.format(
			"hsaim :: %s :: %s :: %s :: %s%s%s",
			centerMode and "center" or "cursor",
			aiming and "aim" or "idle",
			targetPart and "lock" or "sweep",
			(CONFIG.AimPart == "Random") and string.format("random %d%%", math.floor(CONFIG.HeadChance + 0.5)) or string.lower(CONFIG.AimPart),
			mouseDriven and " :: mouse" or "",
			CONFIG.SilentAim and " :: silent" or ""
		)
		hudGui.TextColor3 = targetPart and Color3.fromRGB(70, 255, 130) or Color3.fromRGB(200, 200, 200)
	end

	if CONFIG.ESP and next(espEntries) then
		for _, e in pairs(espEntries) do
			pcall(updateHpWidget, e, cam)
		end
	end
	espClock = espClock + dt
	if espClock >= 0.15 then
		espClock = 0
		updateEsp()
	end
end

---------------------------------------------------------------------------
-- menu
---------------------------------------------------------------------------
local BG = Color3.fromRGB(20, 20, 24)
local ROWBG = Color3.fromRGB(30, 30, 36)
local TEXT = Color3.fromRGB(225, 225, 225)
local DIM = Color3.fromRGB(150, 150, 158)
local ACCENT = Color3.fromRGB(70, 255, 130)
local OFF = Color3.fromRGB(52, 52, 60)

local MOUSE_NAMES = {
	[Enum.UserInputType.MouseButton1] = "LMB",
	[Enum.UserInputType.MouseButton2] = "RMB",
	[Enum.UserInputType.MouseButton3] = "MMB",
}

local menuSG
local menuMain
local menuConns = {}
local bindPending = nil

local function make(class, props, parent)
	local obj = Instance.new(class)
	for k, v in pairs(props) do
		obj[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function prettyKey(b)
	if not b then
		return "?"
	end
	if b.EnumType == Enum.UserInputType and MOUSE_NAMES[b] then
		return MOUSE_NAMES[b]
	end
	return b.Name
end

local function buildMenu()
	local sg = Instance.new("ScreenGui")
	sg.Name = randName()
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.IgnoreGuiInset = false
	if HIDDEN then
		pcall(function()
			sg.Parent = HIDDEN
		end)
	end
	menuSG = sg
	spoofMenuSG = sg

	local main = make("Frame", {
		Name = "Main",
		Size = UDim2.new(0, 300, 0, 450),
		Position = UDim2.new(0, 20, 0, 60),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Active = true,
	}, sg)
	menuMain = main
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, main)
	make("UIStroke", { Color = Color3.fromRGB(45, 45, 52), Thickness = 1 }, main)

	local title = make("Frame", {
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(28, 28, 33),
		BorderSizePixel = 0,
		Active = true,
	}, main)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, title)
	make("Frame", {
		Size = UDim2.new(1, 0, 0, 10),
		Position = UDim2.new(0, 0, 1, -10),
		BackgroundColor3 = Color3.fromRGB(28, 28, 33),
		BorderSizePixel = 0,
	}, title)

	local titleLabel = make("TextLabel", {
		Name = "Label",
		Size = UDim2.new(1, -40, 1, 0),
		Position = UDim2.new(0, 10, 0, 0),
		BackgroundTransparency = 1,
		Text = "hsaim   [RSHIFT]   [END]",
		TextColor3 = ACCENT,
		TextSize = 13,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, title)

	local close = make("TextButton", {
		Name = "Close",
		Size = UDim2.new(0, 20, 0, 20),
		Position = UDim2.new(1, -25, 0, 5),
		BackgroundColor3 = ROWBG,
		BorderSizePixel = 0,
		Text = "x",
		TextColor3 = DIM,
		TextSize = 13,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, title)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, close)
	close.MouseButton1Click:Connect(function()
		sg.Enabled = false
	end)

	-- tab strip: aim / names / inv / rage / ignore / config
	local tabBar = make("Frame", {
		Name = "Tabs",
		Size = UDim2.new(1, -20, 0, 24),
		Position = UDim2.new(0, 10, 0, 33),
		BackgroundTransparency = 1,
	}, main)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 3),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, tabBar)

	local pages = {}
	local tabButtons = {}

	local function addTab(key, label)
		local btn = make("TextButton", {
			Name = "tab_" .. key,
			LayoutOrder = #tabButtons + 1,
			Size = UDim2.new(0, 44, 1, 0),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = label,
			TextColor3 = DIM,
			TextSize = 11,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, tabBar)
		make("UICorner", { CornerRadius = UDim.new(0, 5) }, btn)
		tabButtons[key] = btn
		return btn
	end

	local function addPage(key)
		local page = make("ScrollingFrame", {
			Name = "Page_" .. key,
			Size = UDim2.new(1, -20, 1, -66),
			Position = UDim2.new(0, 10, 0, 60),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = OFF,
			Visible = false,
		}, main)
		make("UIListLayout", {
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}, page)
		pages[key] = page
		return page
	end

	local function selectTab(key)
		for k, page in pairs(pages) do
			page.Visible = (k == key)
		end
		for k, btn in pairs(tabButtons) do
			local on = (k == key)
			btn.BackgroundColor3 = on and ACCENT or ROWBG
			btn.TextColor3 = on and Color3.fromRGB(10, 10, 12) or DIM
		end
	end

	local aimTabBtn = addTab("aim", "aim")
	local namesTabBtn = addTab("names", "names")
	local invTabBtn = addTab("inv", "inv")
	local rageTabBtn = addTab("rage", "rage")
	local ignoreTabBtn = addTab("ignore", "ignore")
	local configTabBtn = addTab("config", "config")
	local content = addPage("aim")
	local namesPage = addPage("names")
	local invPage = addPage("inv")
	local ragePage = addPage("rage")
	local ignorePage = addPage("ignore")
	local configPage = addPage("config")
	aimTabBtn.MouseButton1Click:Connect(function()
		selectTab("aim")
	end)
	namesTabBtn.MouseButton1Click:Connect(function()
		selectTab("names")
	end)
	invTabBtn.MouseButton1Click:Connect(function()
		selectTab("inv")
	end)
	rageTabBtn.MouseButton1Click:Connect(function()
		selectTab("rage")
	end)
	ignoreTabBtn.MouseButton1Click:Connect(function()
		selectTab("ignore")
	end)

	-- config tab: live dump of CONFIG in the same hsaim_config v2 format the
	-- saver writes, clipboard button, and named config profiles.
	local refreshControls = {}
	local configRefresh = nil
	local profileRefresh = nil
	local function applyProfileThenUi(ok, res)
		if not ok then
			return false, res
		end
		-- same side effects the individual controls run on change
		if CONFIG.AimMode == "Hold" then
			toggled = false
			aiming = false
		end
		headStreak = 0
		bindPending = nil
		if not CONFIG.DebugShots then
			clearShotDebug()
			pendingShot = nil
			shotCandidates = {}
			shotQueue = {}
		end
		for _, fn in ipairs(refreshControls) do
			pcall(fn)
		end
		if configRefresh then
			pcall(configRefresh)
		end
		return true, res
	end
	local function addConfigTab()
		local status = make("TextLabel", {
			LayoutOrder = 1,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = DIM,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, configPage)
		local copyBtn = make("TextButton", {
			LayoutOrder = 2,
			Size = UDim2.new(1, -4, 0, 30),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = "export config",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, configPage)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, copyBtn)
		local preview = make("TextLabel", {
			LayoutOrder = 3,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = TEXT,
			TextSize = 10,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, configPage)
		-- import target: paste an exported hsaim_config v2 block and apply it
		local importHdr = make("TextLabel", {
			LayoutOrder = 4,
			Size = UDim2.new(1, -4, 0, 20),
			BackgroundTransparency = 1,
			Text = "import config",
			TextColor3 = ACCENT,
			TextSize = 12,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, configPage)
		local importBox = make("TextBox", {
			LayoutOrder = 5,
			Size = UDim2.new(1, -4, 0, 84),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = "",
			PlaceholderText = "paste exported config here (hsaim_config v2...)",
			PlaceholderColor3 = DIM,
			ClearTextOnFocus = false,
			MultiLine = true,
			TextColor3 = TEXT,
			TextSize = 10,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, configPage)
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, importBox)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, importBox)

		local function configText()
			local keys = {}
			for key, v in pairs(CONFIG) do
				local ok, enc = pcall(encodeValue, v)
				if ok and enc ~= nil then
					keys[#keys + 1] = key
				end
			end
			table.sort(keys)
			local lines = { "hsaim_config v2" }
			for _, key in ipairs(keys) do
				local ok, enc = pcall(encodeValue, CONFIG[key])
				if ok and enc ~= nil then
					lines[#lines + 1] = key .. "=" .. enc
				end
			end
			return table.concat(lines, "\n")
		end

		configRefresh = function()
			local txt = configText()
			local _, newlines = txt:gsub("\n", "\n")
			preview.Text = txt
			status.Text = string.format(
				"current config  %d keys  (hsaim_config v2, same format as hsaim_config.txt)\nexport copies it; paste an export into the box below to import",
				newlines + 1
			)
			if profileRefresh then
				profileRefresh()
			end
		end

		copyBtn.MouseButton1Click:Connect(function()
			local txt = configText()
			local fns = {}
			if type(setclipboard) == "function" then
				fns[#fns + 1] = setclipboard
			end
			if type(toclipboard) == "function" then
				fns[#fns + 1] = toclipboard
			end
			if type(writeclipboard) == "function" then
				fns[#fns + 1] = writeclipboard
			end
			local res = "no clipboard"
			for _, fn in ipairs(fns) do
				if pcall(fn, txt) then
					res = "copied"
					break
				end
			end
			copyBtn.Text = res
			task.delay(1.2, function()
				if copyBtn and copyBtn.Parent then
					copyBtn.Text = "export config"
				end
			end)
		end)
		-- named config profiles: create from current settings, load, override, delete
		local profHdr = make("TextLabel", {
			LayoutOrder = 7,
			Size = UDim2.new(1, -4, 0, 20),
			BackgroundTransparency = 1,
			Text = "config profiles",
			TextColor3 = ACCENT,
			TextSize = 12,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, configPage)
		local nameBox = make("TextBox", {
			LayoutOrder = 8,
			Size = UDim2.new(1, -4, 0, 30),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = "",
			PlaceholderText = "profile name (e.g. car, foot, shotgun)",
			PlaceholderColor3 = DIM,
			ClearTextOnFocus = false,
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, configPage)
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, nameBox)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, nameBox)

		local function profileButton(label, order, bg, onClick)
			local b = make("TextButton", {
				LayoutOrder = order,
				Size = UDim2.new(1, -4, 0, 30),
				BackgroundColor3 = bg,
				BorderSizePixel = 0,
				Text = label,
				TextColor3 = TEXT,
				TextSize = 13,
				Font = Enum.Font.Code,
				AutoButtonColor = false,
			}, configPage)
			make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
			b.MouseButton1Click:Connect(function()
				onClick(b)
			end)
			return b
		end

		local profSummary = make("TextLabel", {
			LayoutOrder = 13,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = DIM,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, configPage)
		local profMsg = make("TextLabel", {
			LayoutOrder = 14,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = ACCENT,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, configPage)
		local profList = make("Frame", {
			LayoutOrder = 15,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
		}, configPage)
		make("UIListLayout", {
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}, profList)

		local function profileMsg(text, color)
			profMsg.Text = text or ""
			profMsg.TextColor3 = color or ACCENT
		end

		profileRefresh = function()
			for _, child in ipairs(profList:GetChildren()) do
				if child:IsA("TextButton") or child.Name == "empty" then
					child:Destroy()
				end
			end
			local names = PROFILES.sortedNames()
			profSummary.Text = string.format(
				"selected: %s   profiles: %d\nstore: %s (+ session memory)\ntap a profile to load and select it",
				PROFILES.selected or "none",
				#names,
				PROFILES.file
			)
			if #names == 0 then
				local empty = make("TextLabel", {
					LayoutOrder = 1,
					Size = UDim2.new(1, 0, 0, 20),
					BackgroundTransparency = 1,
					Text = "no profiles yet - type a name and save",
					TextColor3 = DIM,
					TextSize = 11,
					Font = Enum.Font.Code,
					TextXAlignment = Enum.TextXAlignment.Left,
				}, profList)
				empty.Name = "empty"
				return
			end
			for i, name in ipairs(names) do
				local on = (name == PROFILES.selected)
				local btn = make("TextButton", {
					LayoutOrder = i,
					Size = UDim2.new(1, 0, 0, 28),
					BackgroundColor3 = on and ACCENT or ROWBG,
					BorderSizePixel = 0,
					Text = (on and "* " or "  ") .. name,
					TextColor3 = on and Color3.fromRGB(10, 10, 12) or TEXT,
					TextSize = 12,
					Font = Enum.Font.Code,
					AutoButtonColor = false,
					TextXAlignment = Enum.TextXAlignment.Left,
				}, profList)
				make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, btn)
				make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
				btn.MouseButton1Click:Connect(function()
					local okName, err = PROFILES.applyName(name)
					if okName then
						applyProfileThenUi(true, okName)
						profileMsg("loaded profile: " .. okName)
					else
						profileMsg("load failed: " .. tostring(err), DIM)
						configRefresh()
					end
				end)
			end
		end

		profileButton("save current as new", 9, Color3.fromRGB(36, 84, 56), function()
			local created, err = PROFILES.create(nameBox.Text)
			if created then
				nameBox.Text = ""
				profileMsg("saved current settings into: " .. created)
			else
				profileMsg("not saved: " .. tostring(err), DIM)
			end
			configRefresh()
		end)
		profileButton("apply selected to current settings", 10, Color3.fromRGB(44, 62, 96), function()
			local okName, err = PROFILES.applySelected()
			if okName then
				applyProfileThenUi(true, okName)
				profileMsg("loaded profile: " .. okName)
			else
				profileMsg("not loaded: " .. tostring(err), DIM)
				configRefresh()
			end
		end)
		profileButton("override selected with current settings", 11, Color3.fromRGB(96, 74, 36), function()
			local okName, err = PROFILES.override()
			if okName then
				profileMsg("overwrote profile: " .. okName .. " with current settings")
			else
				profileMsg("not overwritten: " .. tostring(err), DIM)
			end
			configRefresh()
		end)
		profileButton("delete selected profile", 12, Color3.fromRGB(104, 42, 42), function()
			local okName, err = PROFILES.remove()
			if okName then
				profileMsg("deleted profile: " .. okName)
			else
				profileMsg("not deleted: " .. tostring(err), DIM)
			end
			configRefresh()
		end)
		profileButton("import config", 6, Color3.fromRGB(44, 62, 96), function()
			local raw = type(importBox.Text) == "string" and importBox.Text or ""
			raw = raw:gsub("^%s+", "")
			if not raw:match("^hsaim_config v2") then
				profileMsg("import failed: paste exported hsaim_config v2 text", DIM)
				return
			end
			local map = parseConfig(raw)
			local count = 0
			for _ in pairs(map) do
				count = count + 1
			end
			if count == 0 then
				profileMsg("import failed: no key=value lines found", DIM)
				return
			end
			local ok, err = PROFILES.applyMap(map)
			if not ok then
				profileMsg("import failed: " .. tostring(err), DIM)
				configRefresh()
				return
			end
			applyProfileThenUi(true, count)
			importBox.Text = ""
			profileMsg("imported config: " .. count .. " keys applied and saved")
			configRefresh()
		end)

		configTabBtn.MouseButton1Click:Connect(function()
			configRefresh()
			selectTab("config")
		end)
		configRefresh()
	end
	addConfigTab()

	-- rage tab: one-tap built-in "rage" profile, editable/overridable like any
	-- other profile from the config tab
	local function addRageTab()
		local info = make("TextLabel", {
			LayoutOrder = 1,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "rage mode\nsilent aim on, aim gate 180, cone 0, jitter 0, humanize off, head only, snap, fov 400, prediction 0.4, air gate 45, air lead 4. keeps range clamp + ray gate on.\nstored as profile \"rage\": loading any other profile or config replaces these settings like any saved config.",
			TextColor3 = DIM,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, ragePage)
		local loadBtn = make("TextButton", {
			LayoutOrder = 2,
			Size = UDim2.new(1, -4, 0, 36),
			BackgroundColor3 = Color3.fromRGB(120, 44, 44),
			BorderSizePixel = 0,
			Text = "load rage config",
			TextColor3 = TEXT,
			TextSize = 14,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, ragePage)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, loadBtn)
		local msg = make("TextLabel", {
			LayoutOrder = 3,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = ACCENT,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, ragePage)
		local function refreshRageTab()
			if PROFILES.data[PROFILES.rageName] then
				info.Text = "rage mode - profile \"rage\" exists, tap to load it.\nsilent aim on, aim gate 180, cone 0, jitter 0, humanize off, head only, snap, fov 400, prediction 0.4, air gate 45, air lead 4. keeps range clamp + ray gate on.\nloading any other profile or config replaces these settings like any saved config."
			else
				info.Text = "rage mode - seeds profile \"rage\" with the built-in rage config and loads it.\nsilent aim on, aim gate 180, cone 0, jitter 0, humanize off, head only, snap, fov 400, prediction 0.4, air gate 45, air lead 4. keeps range clamp + ray gate on.\nloading any other profile or config replaces these settings like any saved config."
			end
		end
		loadBtn.MouseButton1Click:Connect(function()
			local okName, err = PROFILES.applyRage()
			if okName then
				applyProfileThenUi(true, okName)
				msg.Text = "loaded profile: " .. okName .. " (settings saved)"
				msg.TextColor3 = ACCENT
				refreshRageTab()
				if configRefresh then
					pcall(configRefresh)
				end
			else
				msg.Text = "rage load failed: " .. tostring(err)
				msg.TextColor3 = Color3.fromRGB(230, 120, 100)
			end
		end)
		rageTabBtn.MouseButton1Click:Connect(refreshRageTab)
		refreshRageTab()
	end
	addRageTab()

	-- ignore tab: tap a player to skip them in target picking (aim + silent aim).
	-- Ignored players are removed before scoring, so a non-ignored enemy in the
	-- same ring is picked instead of the ignored friend.
	local function addIgnoreTab()
		local info = make("TextLabel", {
			LayoutOrder = 1,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "ignored players are skipped by aim and silent aim. when an ignored friend and an enemy are both in the ring, only the enemy is picked. saved by user id in CONFIG.IgnoreList.",
			TextColor3 = DIM,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, ignorePage)
		local status = make("TextLabel", {
			LayoutOrder = 2,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = ACCENT,
			TextSize = 11,
			Font = Enum.Font.Code,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, ignorePage)
		local list = make("Frame", {
			LayoutOrder = 3,
			Size = UDim2.new(1, -4, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
		}, ignorePage)
		make("UIListLayout", {
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}, list)
		local clearBtn = make("TextButton", {
			LayoutOrder = 4,
			Size = UDim2.new(1, -4, 0, 30),
			BackgroundColor3 = Color3.fromRGB(104, 42, 42),
			BorderSizePixel = 0,
			Text = "clear ignore list",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, ignorePage)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, clearBtn)

		local lastSig = ""
		local function playerLabel(plr)
			local label = plr.Name
			pcall(function()
				local dn = plr.DisplayName
				if type(dn) == "string" and dn ~= "" and dn ~= plr.Name then
					label = dn .. " (@" .. plr.Name .. ")"
				end
			end)
			return label
		end

		local ignoreRefresh
		ignoreRefresh = function(force)
			local players = {}
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= LocalPlayer then
					players[#players + 1] = plr
				end
			end
			table.sort(players, function(a, b)
				return string.lower(a.Name) < string.lower(b.Name)
			end)
			local sigParts = { tostring(IGNORE.count()), tostring(CONFIG.IgnoreList or "") }
			for _, plr in ipairs(players) do
				sigParts[#sigParts + 1] = tostring(plr.UserId) .. ":" .. (IGNORE.has(plr) and "1" or "0")
			end
			local sig = table.concat(sigParts, "|")
			status.Text = string.format(
				"ignored ids: %d   other players online: %d\ntap a player below to toggle ignore",
				IGNORE.count(),
				#players
			)
			if not force and sig == lastSig then
				return
			end
			lastSig = sig
			for _, child in ipairs(list:GetChildren()) do
				if child:IsA("TextButton") or child.Name == "empty" then
					child:Destroy()
				end
			end
			if #players == 0 then
				local empty = make("TextLabel", {
					LayoutOrder = 1,
					Size = UDim2.new(1, 0, 0, 24),
					BackgroundTransparency = 1,
					Text = "no other players online",
					TextColor3 = DIM,
					TextSize = 11,
					Font = Enum.Font.Code,
					TextXAlignment = Enum.TextXAlignment.Left,
				}, list)
				empty.Name = "empty"
				return
			end
			for i, plr in ipairs(players) do
				local ignored = IGNORE.has(plr)
				local btn = make("TextButton", {
					LayoutOrder = i,
					Size = UDim2.new(1, 0, 0, 30),
					BackgroundColor3 = ignored and Color3.fromRGB(104, 42, 42) or ROWBG,
					BorderSizePixel = 0,
					Text = (ignored and "[IGNORED] " or "          ") .. playerLabel(plr),
					TextColor3 = TEXT,
					TextSize = 12,
					Font = Enum.Font.Code,
					AutoButtonColor = false,
					TextXAlignment = Enum.TextXAlignment.Left,
				}, list)
				make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, btn)
				make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
				btn.MouseButton1Click:Connect(function()
					IGNORE.set(plr, not IGNORE.has(plr))
					CONFIG.IgnoreList = IGNORE.serial()
					if locked == plr and IGNORE.has(plr) then
						locked = nil
					end
					scheduleSave()
					ignoreRefresh(true)
					if configRefresh then
						pcall(configRefresh)
					end
				end)
			end
		end

		clearBtn.MouseButton1Click:Connect(function()
			IGNORE.clear()
			CONFIG.IgnoreList = ""
			scheduleSave()
			ignoreRefresh(true)
			if configRefresh then
				pcall(configRefresh)
			end
		end)
		ignoreTabBtn.MouseButton1Click:Connect(function()
			ignoreRefresh(true)
		end)
		refreshControls[#refreshControls + 1] = function()
			ignoreRefresh(true)
		end
		ignoreRefresh(true)
		task.spawn(function()
			while ignorePage and ignorePage.Parent and menuSG and menuSG.Parent do
				task.wait(1)
				if ignorePage.Visible then
					pcall(ignoreRefresh, false)
				end
			end
		end)
	end
	addIgnoreTab()
	selectTab("aim")

	-- drag
	local function beginDrag(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
			return
		end
		local start = realMouseLocation()
		local startPos = main.Position
		local conn
		local stop
		conn = UserInputService.InputChanged:Connect(function(changed)
			if not main.Parent then
				conn:Disconnect()
				return
			end
			if changed.UserInputType ~= Enum.UserInputType.MouseMovement then
				return
			end
			local delta = realMouseLocation() - start
			local vp = Workspace.CurrentCamera.ViewportSize
			local x = math.clamp(startPos.X.Offset + delta.X, -main.AbsoluteSize.X + 60, vp.X - 60)
			local y = math.clamp(startPos.Y.Offset + delta.Y, 0, vp.Y - 30)
			main.Position = UDim2.new(0, x, 0, y)
		end)
		stop = UserInputService.InputEnded:Connect(function(changed)
			if changed.UserInputType == Enum.UserInputType.MouseButton1 then
				conn:Disconnect()
				stop:Disconnect()
			end
		end)
	end

	title.InputBegan:Connect(beginDrag)
	titleLabel.InputBegan:Connect(beginDrag)

	-- rows
	local function addAimMode()
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -90, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = "Aim Mode",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 74, 0, 22),
			Position = UDim2.new(1, -78, 0.5, -11),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = CONFIG.AimMode,
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseButton1Click:Connect(function()
			CONFIG.AimMode = CONFIG.AimMode == "Hold" and "Toggle" or "Hold"
			btn.Text = CONFIG.AimMode
			if CONFIG.AimMode == "Hold" then
				toggled = false
				aiming = false
			end
			scheduleSave()
		end)
		refreshControls[#refreshControls + 1] = function()
			btn.Text = CONFIG.AimMode
		end
	end

	local function addFovMode()
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -90, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = "FOV Mode",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 74, 0, 22),
			Position = UDim2.new(1, -78, 0.5, -11),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = CONFIG.FOVMode,
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseButton1Click:Connect(function()
			if CONFIG.FOVMode == "Auto" then
				CONFIG.FOVMode = "Cursor"
			elseif CONFIG.FOVMode == "Cursor" then
				CONFIG.FOVMode = "Center"
			else
				CONFIG.FOVMode = "Auto"
			end
			btn.Text = CONFIG.FOVMode
			scheduleSave()
		end)
		refreshControls[#refreshControls + 1] = function()
			btn.Text = CONFIG.FOVMode
		end
	end

	local function addTargetMode()
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -90, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = "Target Pick",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 74, 0, 22),
			Position = UDim2.new(1, -78, 0.5, -11),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = CONFIG.TargetMode,
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseButton1Click:Connect(function()
			if CONFIG.TargetMode == "Screen" then
				CONFIG.TargetMode = "Distance"
			elseif CONFIG.TargetMode == "Distance" then
				CONFIG.TargetMode = "Health"
			else
				CONFIG.TargetMode = "Screen"
			end
			btn.Text = CONFIG.TargetMode
			scheduleSave()
		end)
		refreshControls[#refreshControls + 1] = function()
			btn.Text = CONFIG.TargetMode
		end
	end

	local function addAimPart()
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -90, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = "Aim Part",
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 74, 0, 22),
			Position = UDim2.new(1, -78, 0.5, -11),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = CONFIG.AimPart,
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseButton1Click:Connect(function()
			if CONFIG.AimPart == "Head" then
				CONFIG.AimPart = "Body"
			elseif CONFIG.AimPart == "Body" then
				CONFIG.AimPart = "Random"
			else
				CONFIG.AimPart = "Head"
			end
			btn.Text = CONFIG.AimPart
			headStreak = 0
			scheduleSave()
		end)
		refreshControls[#refreshControls + 1] = function()
			btn.Text = CONFIG.AimPart
		end
	end

	local function addToggle(name, key, onChange)
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -70, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 48, 0, 22),
			Position = UDim2.new(1, -52, 0.5, -11),
			BackgroundColor3 = OFF,
			BorderSizePixel = 0,
			Text = "OFF",
			TextColor3 = DIM,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)

		local function paint()
			local on = CONFIG[key]
			btn.BackgroundColor3 = on and ACCENT or OFF
			btn.Text = on and "ON" or "OFF"
			btn.TextColor3 = on and Color3.fromRGB(10, 10, 12) or DIM
		end

		btn.MouseButton1Click:Connect(function()
			CONFIG[key] = not CONFIG[key]
			paint()
			scheduleSave()
			if onChange then
				onChange(CONFIG[key])
			end
		end)
		paint()
		refreshControls[#refreshControls + 1] = paint
	end

	local function addBind(name, key)
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 28), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Size = UDim2.new(1, -110, 1, 0),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local btn = make("TextButton", {
			Size = UDim2.new(0, 94, 0, 22),
			Position = UDim2.new(1, -98, 0.5, -11),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = prettyKey(CONFIG[key]),
			TextColor3 = TEXT,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)

		local function paint()
			btn.Text = prettyKey(CONFIG[key])
			btn.TextColor3 = TEXT
		end

		btn.MouseButton1Click:Connect(function()
			bindPending = { key = key, btn = btn }
			btn.Text = "press key"
			btn.TextColor3 = ACCENT
		end)
		paint()
		refreshControls[#refreshControls + 1] = paint
	end

	local function addSlider(name, min, max, step, key, fmt)
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 46), BackgroundTransparency = 1 }, content)
		make("TextLabel", {
			Position = UDim2.new(0, 4, 0, 0),
			Size = UDim2.new(1, -70, 0, 22),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local value = make("TextLabel", {
			Position = UDim2.new(1, -66, 0, 0),
			Size = UDim2.new(0, 62, 0, 22),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = ACCENT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Right,
		}, row)

		local track = make("Frame", {
			Position = UDim2.new(0, 4, 0, 30),
			Size = UDim2.new(1, -8, 0, 4),
			BackgroundColor3 = OFF,
			BorderSizePixel = 0,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 2) }, track)
		local fill = make("Frame", {
			Size = UDim2.new(0, 0, 1, 0),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
		}, track)
		make("UICorner", { CornerRadius = UDim.new(0, 2) }, fill)
		local knob = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(10, 10),
			Position = UDim2.new(0, 0, 0.5, 0),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
			ZIndex = 3,
		}, track)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, knob)
		local hit = make("Frame", {
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			Active = true,
			ZIndex = 5,
		}, row)

		local function refresh(v)
			value.Text = fmt(v)
			local a = math.clamp((v - min) / (max - min), 0, 1)
			fill.Size = UDim2.new(a, 0, 1, 0)
			knob.Position = UDim2.new(a, 0, 0.5, 0)
		end

		local function apply(v)
			CONFIG[key] = v
			refresh(v)
			scheduleSave()
		end

		local function fromX(x)
			local ap = track.AbsolutePosition
			local asz = track.AbsoluteSize
			local a = math.clamp((x - ap.X) / math.max(asz.X, 1), 0, 1)
			local raw = min + a * (max - min)
			local snapped = math.floor(raw / step + 0.5) * step
			apply(math.clamp(snapped, min, max))
		end

		local dragging = false
		local function press(x)
			dragging = true
			fromX(x)
		end
		hit.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				press(realMouseLocation().X)
			elseif input.UserInputType == Enum.UserInputType.Touch then
				press(input.Position.X)
			end
		end)
		table.insert(menuConns, UserInputService.InputChanged:Connect(function(input)
			if not dragging then
				return
			end
			if input.UserInputType == Enum.UserInputType.MouseMovement then
				fromX(realMouseLocation().X)
			elseif input.UserInputType == Enum.UserInputType.Touch then
				fromX(input.Position.X)
			end
		end))
		table.insert(menuConns, UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end))

		apply(CONFIG[key])
		refreshControls[#refreshControls + 1] = function()
			refresh(CONFIG[key])
		end
	end

	table.insert(menuConns, UserInputService.InputBegan:Connect(function(input, processed)
		if not bindPending or processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			return
		end

		local chosen
		if input.UserInputType == Enum.UserInputType.Keyboard then
			if input.KeyCode == Enum.KeyCode.Escape then
				bindPending.btn.Text = prettyKey(CONFIG[bindPending.key])
				bindPending.btn.TextColor3 = TEXT
				bindPending = nil
				return
			end
			chosen = input.KeyCode
		elseif input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.MouseButton2
			or input.UserInputType == Enum.UserInputType.MouseButton3 then
			chosen = input.UserInputType
		end

		if chosen then
			if bindPending.key == "MenuKey" and typeof(chosen) == "EnumItem" and chosen.EnumType == Enum.UserInputType then
				return
			end
			CONFIG[bindPending.key] = chosen
			bindPending.btn.Text = prettyKey(chosen)
			bindPending.btn.TextColor3 = TEXT
			bindPending = nil
			scheduleSave()
		end
	end))

	addAimMode()
	addFovMode()
	addTargetMode()
	addAimPart()
	addToggle("Wall Check", "WallCheck")
	addToggle("Team Check", "TeamCheck")
	addToggle("Sticky Lock", "Sticky")
	addToggle("Snap Aim", "Snap")
	addToggle("Silent Aim", "SilentAim")
	addToggle("Car Wallbang", "CarWallbang")
	addToggle("Range Clamp (stealth)", "SilentRangeClamp")
	addToggle("Humanize (reaction+spread)", "Humanize")
	addToggle("Session Guard (stats)", "SessionGuard")
	addToggle("Aim Stream Align", "AimStreamAlign")
	addToggle("Visual Aim", "VisualAim")
	addToggle("Mouse Aim", "MouseAim")
	addToggle("ESP (chams + hp)", "ESP")
	addToggle("FOV Ring", "ShowFOV")
	addToggle("Angle Gate Ring", "ShowGate")
	addToggle("HUD", "ShowHUD")
	addToggle("Debug Shots (ray+dmg)", "DebugShots", function(on)
		if not on then
			clearShotDebug()
			pendingShot = nil
			shotCandidates = {}
			shotQueue = {}
		end
	end)
	addBind("Aim Key", "AimButton")
	addBind("Menu Key", "MenuKey")
	addSlider("FOV", 20, 400, 5, "FOV", function(v)
		return string.format("%d px", v)
	end)
	addSlider("Max Distance", 50, 2000, 25, "MaxDistance", function(v)
		return string.format("%d st", v)
	end)
	addSlider("Smoothness", 1, 30, 1, "Smoothness", function(v)
		return string.format("%d", v)
	end)
	addSlider("Prediction", 0, 0.4, 0.01, "Prediction", function(v)
		return string.format("%.2f s", v)
	end)
	addSlider("Vehicle Lead", 0, 0.3, 0.01, "VehicleLead", function(v)
		return string.format("%.2f s", v)
	end)
	addSlider("Near Ignore", 0, 15, 1, "IgnoreNear", function(v)
		return string.format("%d st", v)
	end)
	addSlider("Head Chance", 0, 100, 5, "HeadChance", function(v)
		headStreak = 0
		return string.format("%d%%", v)
	end)
	addSlider("Head Ratio (humanize)", 0, 100, 5, "HeadRatio", function(v)
		return string.format("%d%%", v)
	end)
	addSlider("Aim Gate (deg)", 0, 180, 5, "SilentMaxAngle", function(v)
		return string.format("%d deg", v)
	end)
	addSlider("Air Gate (deg)", 0, 45, 1, "AirGate", function(v)
		return string.format("%d deg", v)
	end)
	addSlider("Seat Gate (deg)", 0, 180, 5, "SeatGate", function(v)
		if v <= 0 then
			return "same as gate"
		end
		return string.format("%d deg", v)
	end)
	addSlider("Air Lead (st)", 0, 4, 0.1, "AirLeadClamp", function(v)
		return string.format("%.2f st", v)
	end)
	addSlider("Silent Accuracy", 10, 100, 5, "SilentAccuracy", function(v)
		return string.format("%d%%", v)
	end)
	addSlider("Silent Jitter", 0, 1.5, 0.05, "SilentJitter", function(v)
		return string.format("%.2f st", v)
	end)
	addSlider("Spread Cone (deg)", 0, 3, 0.05, "SilentCone", function(v)
		return string.format("%.2f deg", v)
	end)
	addSlider("Reaction (ms)", 0, 400, 10, "ReactMs", function(v)
		return string.format("%d ms", v)
	end)
	addSlider("Guard Accuracy", 30, 95, 5, "GuardAccuracy", function(v)
		return string.format("%d%%", v)
	end)
	addSlider("Guard Head Ratio", 0, 60, 5, "GuardHeadShare", function(v)
		return string.format("%d%%", v)
	end)

	-- mobile keyboards have no END key and no console, so the two lifecycle
	-- actions live in the menu too
	local function addButton(label, bg, onClick)
		local btn = make("TextButton", {
			Size = UDim2.new(1, -4, 0, 30),
			BackgroundColor3 = bg,
			BorderSizePixel = 0,
			Text = label,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, content)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		btn.MouseButton1Click:Connect(function()
			onClick(btn)
		end)
		return btn
	end

	addButton("Reload (fetch latest)", Color3.fromRGB(36, 84, 56), function(btn)
		if type(getgenv().hsaim_reload) ~= "function" then
			return
		end
		btn.Text = "fetching..."
		task.spawn(function()
			local status = getgenv().hsaim_reload()
			-- only reached when nothing was unloaded: say why and stay usable
			if status and status ~= "ok" and status ~= "busy" then
				btn.Text = "reload failed: " .. status
				task.delay(2.5, function()
					if btn and btn.Parent then
						btn.Text = "Reload (fetch latest)"
					end
				end)
			end
		end)
	end)
	addButton("Unload", Color3.fromRGB(104, 42, 42), function()
		if type(getgenv().hsaim_unload) == "function" then
			getgenv().hsaim_unload()
		end
	end)

	-- names page: two fields, one for your character, one for everyone else
	local function addNameField(title, placeholder, which)
		local row = make("Frame", { Size = UDim2.new(1, -4, 0, 72), BackgroundTransparency = 1 }, namesPage)
		make("TextLabel", {
			Size = UDim2.new(1, -8, 0, 20),
			Position = UDim2.new(0, 4, 0, 0),
			BackgroundTransparency = 1,
			Text = title,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local box = make("TextBox", {
			Size = UDim2.new(1, -68, 0, 28),
			Position = UDim2.new(0, 4, 0, 22),
			BackgroundColor3 = ROWBG,
			BorderSizePixel = 0,
			Text = "",
			PlaceholderText = placeholder,
			PlaceholderColor3 = DIM,
			ClearTextOnFocus = false,
			TextColor3 = TEXT,
			TextSize = 13,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 6),
		}, box)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, box)
		local clearBtn = make("TextButton", {
			Size = UDim2.new(0, 54, 0, 28),
			Position = UDim2.new(1, -58, 0, 22),
			BackgroundColor3 = OFF,
			BorderSizePixel = 0,
			Text = "clear",
			TextColor3 = DIM,
			TextSize = 12,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, clearBtn)
		box.FocusLost:Connect(function()
			setNameSpoof(which, box.Text)
			-- empty box, blank entry and "off" all mean: no spoof
			if which == "me" then
				box.Text = spoofState.selfName or ""
			else
				box.Text = spoofState.othersName or ""
			end
		end)
		clearBtn.MouseButton1Click:Connect(function()
			setNameSpoof(which, nil)
			box.Text = ""
			box:ReleaseFocus()
		end)
		return box
	end

	local selfBox = addNameField("my character name", "type a name, enter to apply", "me")
	local othersBox = addNameField("everyone else's name", "one name for all other players", "others")

	local statusLbl = make("TextLabel", {
		Size = UDim2.new(1, -8, 0, 40),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = DIM,
		TextSize = 11,
		Font = Enum.Font.Code,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, namesPage)

	local clearBothBtn = make("TextButton", {
		Size = UDim2.new(1, -4, 0, 28),
		BackgroundColor3 = OFF,
		BorderSizePixel = 0,
		Text = "clear both names",
		TextColor3 = TEXT,
		TextSize = 13,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, namesPage)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, clearBothBtn)
	clearBothBtn.MouseButton1Click:Connect(function()
		setNameSpoof("me", nil)
		setNameSpoof("others", nil)
		selfBox.Text = ""
		othersBox.Text = ""
	end)

	refreshNameUi = function()
		local me = spoofState.selfName or "off"
		local others = spoofState.othersName or "off"
		statusLbl.Text = string.format(
			"local only, nothing leaves this client\nme: %s   others: %s\nchange it as often as you like, original is restored on clear",
			me,
			others
		)
	end
	refreshNameUi()

	-- inventory viewer: tools the client can actually see (own backpack, held
	-- tools, other players' replicated backpacks) plus any custom item folder a
	-- game puts on the Player. Server-only inventories simply show nothing.
	local INV_REFRESH = 1.0 -- seconds between scans while the tab is open
	local INV_MAX_PLAYERS = 24
	local INV_SHOW_ITEMS = 10 -- per player; the rest collapses into "+N more"
	local INV_CONTAINERS = {
		inventory = true,
		items = true,
		bag = true,
		backpack = true,
		storage = true,
		loadout = true,
		weapons = true,
		arsenal = true,
		stash = true,
		hotbar = true,
	}
	local INV_ATTRS = {
		amount = true,
		count = true,
		qty = true,
		quantity = true,
		ammo = true,
		clip = true,
		mag = true,
		magazine = true,
		rarity = true,
		tier = true,
		level = true,
		value = true,
		price = true,
		weight = true,
		damage = true,
		stack = true,
		equipped = true,
	}

	local function invAttrText(inst)
		local out = {}
		local ok, attrs = pcall(function()
			return inst:GetAttributes()
		end)
		if ok and type(attrs) == "table" then
			for k, v in pairs(attrs) do
				local key = string.lower(tostring(k))
				local vt = type(v)
				if INV_ATTRS[key] and (vt == "number" or vt == "string" or vt == "boolean") then
					out[#out + 1] = tostring(k) .. " " .. tostring(v)
				end
			end
		end
		table.sort(out)
		if #out == 0 then
			return ""
		end
		if #out > 3 then
			out = { out[1], out[2], out[3] }
		end
		return " [" .. table.concat(out, ", ") .. "]"
	end

	local function invValueText(inst)
		local ok, v = pcall(function()
			if inst:IsA("StringValue") or inst:IsA("NumberValue") or inst:IsA("IntValue") then
				return inst.Value
			end
			return nil
		end)
		if ok and v ~= nil and tostring(v) ~= "" then
			return " = " .. tostring(v)
		end
		return ""
	end

	-- Collects one player's visible items into a name-keyed table. Duplicate
	-- tools of the same name merge into one row with a count.
	local function invCollect(plr)
		local items, order, seen = {}, {}, {}
		local function add(inst, held)
			if not inst or seen[inst] then
				return
			end
			seen[inst] = true
			local name = inst.Name
			if name == "" then
				name = inst.ClassName
			end
			local rec = items[name]
			if not rec then
				rec = {
					name = name,
					count = 0,
					held = false,
					extra = invAttrText(inst) .. invValueText(inst),
				}
				items[name] = rec
				order[#order + 1] = rec
			end
			rec.count = rec.count + 1
			if held then
				rec.held = true
			end
		end
		local function addChildren(root, held, custom)
			if not root then
				return
			end
			local ok, kids = pcall(function()
				return root:GetChildren()
			end)
			if not ok or type(kids) ~= "table" then
				return
			end
			for _, ch in ipairs(kids) do
				if ch:IsA("Tool") then
					add(ch, held)
				elseif custom and (
					ch:IsA("StringValue")
					or ch:IsA("NumberValue")
					or ch:IsA("IntValue")
					or ch:IsA("BoolValue")
					or ch:IsA("Configuration")
					or ch:IsA("Folder")
				) then
					add(ch, false)
				end
			end
		end

		addChildren(plr:FindFirstChild("Backpack"), false, false)
		addChildren(plr.Character, true, false)

		-- custom inventory folders some games put directly on the Player
		local ok, kids = pcall(function()
			return plr:GetChildren()
		end)
		if ok and type(kids) == "table" then
			for _, ch in ipairs(kids) do
				if
					ch.Name ~= "Backpack"
					and INV_CONTAINERS[string.lower(ch.Name)]
					and (ch:IsA("Folder") or ch:IsA("Configuration"))
				then
					addChildren(ch, false, true)
				end
			end
		end

		table.sort(order, function(a, b)
			return string.lower(a.name) < string.lower(b.name)
		end)
		return order
	end

	local function invLabelFor(plr)
		local ok, name = pcall(displayNameFor, plr)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
		return plr.Name
	end

	-- Hoodside keeps real inventory server-side and pushes it on
	-- Remotes.Data.OnClientEvent("carried", {size, e1..e3, backpack={...}}).
	-- Cache the last push; the generic tool scan is only a fallback for other
	-- games or before the first carried push arrives.
	local invCarried = nil
	local invCarriedAt = 0
	local invCarriedSeq = 0
	local invPushConnected = false
	local invSyncState = "idle"
	local invRefresh

	local function invCopyEntry(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, val in pairs(v) do
			local vt = type(val)
			if vt ~= "table" and vt ~= "function" and vt ~= "userdata" and vt ~= "thread" then
				out[k] = val
			end
		end
		return out
	end

	local function invEntryIsItem(v)
		return type(v) == "table" and (v.key ~= nil or v.id ~= nil or v.kind ~= nil)
	end

	local function invOnCarried(payload)
		local fresh = { backpack = {} }
		local sz = tonumber(payload.size)
		fresh.size = sz and sz > 0 and sz or 14
		for k, v in pairs(payload) do
			if k ~= "backpack" then
				if type(v) == "table" then
					fresh[k] = invCopyEntry(v)
				else
					local vt = type(v)
					if vt ~= "function" and vt ~= "userdata" and vt ~= "thread" then
						fresh[k] = v
					end
				end
			end
		end
		if type(payload.backpack) == "table" then
			for k, v in pairs(payload.backpack) do
				if type(v) == "table" then
					fresh.backpack[k] = invCopyEntry(v)
				elseif v ~= nil then
					fresh.backpack[k] = v
				end
			end
		end
		invCarried = fresh
		invCarriedAt = os.clock()
		invCarriedSeq = invCarriedSeq + 1
		invSyncState = "done"
		if invRefresh then
			pcall(invRefresh)
		end
	end

	local function invItemText(slot, it, full)
		local key = it.key
		if key == nil or key == "" then
			key = it.id or "?"
		end
		local name = string.upper(tostring(key):gsub("_", " "))
		local parts = { string.format("%-3s %s", slot, name) }
		local qty = tonumber(it.qty)
		if qty and qty > 1 then
			parts[#parts + 1] = "x" .. tostring(qty)
		end
		if it.kind ~= nil then
			parts[#parts + 1] = "[" .. tostring(it.kind) .. "]"
		end
		if tonumber(it.ammo) then
			parts[#parts + 1] = "ammo " .. tostring(it.ammo)
		end
		if tonumber(it.dur) then
			parts[#parts + 1] = "dur " .. tostring(it.dur)
		end
		if tonumber(it.hp) then
			parts[#parts + 1] = "hp " .. tostring(it.hp)
		end
		if tonumber(it.seq) then
			parts[#parts + 1] = "seq " .. tostring(it.seq)
		end
		if it.id ~= nil then
			local id = tostring(it.id)
			if not full and #id > 8 then
				id = id:sub(1, 8)
			end
			parts[#parts + 1] = "id " .. id
		end
		return table.concat(parts, "  ")
	end

	local function invHotKeys(carried)
		local seen, list = {}, {}
		local function add(k)
			if not seen[k] then
				seen[k] = true
				list[#list + 1] = k
			end
		end
		add("e1")
		add("e2")
		add("e3")
		for k, v in pairs(carried) do
			if type(k) == "string" and invEntryIsItem(v) then
				add(k)
			end
		end
		table.sort(list, function(a, b)
			local na = tonumber(tostring(a):match("^e(%d+)$"))
			local nb = tonumber(tostring(b):match("^e(%d+)$"))
			if na and nb then
				if na == nb then
					return a < b
				end
				return na < nb
			end
			if na then
				return true
			end
			if nb then
				return false
			end
			return tostring(a) < tostring(b)
		end)
		return list
	end

	local function invCountCarried(carried)
		local n = 0
		for k, v in pairs(carried) do
			if k ~= "backpack" and k ~= "size" and invEntryIsItem(v) then
				n = n + 1
			end
		end
		if type(carried.backpack) == "table" then
			for _, v in pairs(carried.backpack) do
				if invEntryIsItem(v) then
					n = n + 1
				end
			end
		end
		return n
	end

	local function invHeldKey(plr)
		local char
		local cok, c = pcall(function()
			return plr.Character
		end)
		if cok then
			char = c
		end
		local sources = {}
		if char then
			sources[#sources + 1] = char
			sources[#sources + 1] = "Weapon"
		end
		sources[#sources + 1] = plr
		for _, src in ipairs(sources) do
			if src ~= "Weapon" then
				local ok, v = pcall(function()
					return src:GetAttribute("WeaponId")
				end)
				if ok and v ~= nil and tostring(v) ~= "" and string.lower(tostring(v)) ~= "fists" then
					return tostring(v)
				end
			elseif char then
				local ok, w = pcall(function()
					return char:FindFirstChild("Weapon")
				end)
				if ok and w then
					local aok, id = pcall(function()
						return w:GetAttribute("WeaponId") or w:GetAttribute("Id") or w:GetAttribute("Key")
					end)
					if aok and id ~= nil and tostring(id) ~= "" then
						return tostring(id)
					end
					if w.Name ~= "Weapon" then
						return w.Name
					end
				end
			end
		end
		return nil
	end

	-- Other players' bags are server-side; only visible equipment replicates.
	local function invOtherSummary(plr)
		local parts = {}
		local held = invHeldKey(plr)
		if held then
			parts[#parts + 1] = "holding " .. string.upper(tostring(held):gsub("_", " "))
		end
		local vok, veh = pcall(function()
			local ch = plr.Character
			if not ch then
				return nil
			end
			local hum = ch:FindFirstChildOfClass("Humanoid")
			if not hum then
				return nil
			end
			local seat = hum.SeatPart
			if not seat then
				return nil
			end
			local v = seat.Parent
			if v and v ~= ch then
				return v
			end
			return nil
		end)
		if vok and veh then
			local n = veh.Name
			if n ~= "" and n ~= "VehicleSeat" then
				parts[#parts + 1] = "driving " .. n
			end
		end
		local items = invCollect(plr)
		if #items > 0 then
			local names = {}
			for i, rec in ipairs(items) do
				if i > 4 then
					break
				end
				names[#names + 1] = rec.name .. (rec.count > 1 and (" x" .. rec.count) or "")
			end
			local more = #items > 4 and (" +" .. (#items - 4)) or ""
			parts[#parts + 1] = "visible " .. table.concat(names, ", ") .. more
		end
		return table.concat(parts, "  ")
	end

	local invStatus = make("TextLabel", {
		Name = "InvStatus",
		LayoutOrder = 1,
		Size = UDim2.new(1, -4, 0, 30),
		BackgroundTransparency = 1,
		Text = "inventory: waiting",
		TextColor3 = DIM,
		TextSize = 11,
		Font = Enum.Font.Code,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, invPage)

	local invBar = make("Frame", {
		Name = "InvBar",
		LayoutOrder = 2,
		Size = UDim2.new(1, -4, 0, 28),
		BackgroundTransparency = 1,
	}, invPage)
	local invRefreshBtn = make("TextButton", {
		Size = UDim2.new(0, 88, 1, 0),
		BackgroundColor3 = ROWBG,
		BorderSizePixel = 0,
		Text = "refresh",
		TextColor3 = TEXT,
		TextSize = 12,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, invBar)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, invRefreshBtn)
	local invCopyBtn = make("TextButton", {
		Size = UDim2.new(0, 88, 1, 0),
		Position = UDim2.new(0, 94, 0, 0),
		BackgroundColor3 = OFF,
		BorderSizePixel = 0,
		Text = "copy list",
		TextColor3 = TEXT,
		TextSize = 12,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, invBar)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, invCopyBtn)

	local invRows = {}
	local invSig = ""
	local invLastText = ""

	local function invClearRows()
		for _, r in ipairs(invRows) do
			if r and r.Parent then
				r:Destroy()
			end
		end
		invRows = {}
	end

	local function invAddRow(text, color, height)
		local lbl = make("TextLabel", {
			LayoutOrder = 100 + #invRows,
			Size = UDim2.new(1, -4, 0, height or 16),
			BackgroundTransparency = 1,
			Text = text,
			TextColor3 = color,
			TextSize = 12,
			Font = Enum.Font.Code,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, invPage)
		invRows[#invRows + 1] = lbl
	end

	invRefresh = function()
		local groups = {}
		local sigParts = {}
		local total = 0

		if invCarried then
			local carried = invCarried
			local size = tonumber(carried.size) or 14
			if size < 1 then
				size = 14
			end
			total = invCountCarried(carried)
			sigParts[#sigParts + 1] = "carried|" .. tostring(invCarriedSeq)
			groups[#groups + 1] = {
				head = true,
				text = string.format("you  [hoodside carried]  %d/%d", total, size),
			}
			groups[#groups + 1] = { text = "  HOTBAR", dim = true }
			for _, slot in ipairs(invHotKeys(carried)) do
				local it = carried[slot]
				if invEntryIsItem(it) then
					local line = invItemText(slot, it, false)
					sigParts[#sigParts + 1] = slot .. "=" .. invItemText(slot, it, true)
					groups[#groups + 1] = { text = "  " .. line }
				else
					groups[#groups + 1] = { text = string.format("  %-3s empty", tostring(slot)), dim = true }
				end
			end
			groups[#groups + 1] = { text = "  BAG", dim = true }
			local bp = type(carried.backpack) == "table" and carried.backpack or {}
			local bpSize = size
			for k in pairs(bp) do
				local n = tonumber(k)
				if n and n > bpSize then
					bpSize = n
				end
			end
			if bpSize > 60 then
				bpSize = 60
			end
			local i = 1
			while i <= bpSize do
				local it = bp[i]
				if invEntryIsItem(it) then
					local slot = "b" .. i
					sigParts[#sigParts + 1] = slot .. "=" .. invItemText(slot, it, true)
					groups[#groups + 1] = { text = "  " .. invItemText(slot, it, false) }
					i = i + 1
				else
					local j = i
					while j + 1 <= bpSize and not invEntryIsItem(bp[j + 1]) do
						j = j + 1
					end
					if j > i then
						local range = string.format("b%d..b%d", i, j)
						sigParts[#sigParts + 1] = range .. "=empty"
						groups[#groups + 1] = { text = "  " .. range .. "  empty", dim = true }
					else
						local slot = "b" .. i
						sigParts[#sigParts + 1] = slot .. "=empty"
						groups[#groups + 1] = { text = "  " .. slot .. "  empty", dim = true }
					end
					i = j + 1
				end
			end
			groups[#groups + 1] = { text = "  OTHERS  (visible equipment only)", dim = true }
			local others = {}
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= LocalPlayer then
					others[#others + 1] = plr
				end
			end
			table.sort(others, function(a, b)
				return string.lower(invLabelFor(a)) < string.lower(invLabelFor(b))
			end)
			local shown = 0
			for _, plr in ipairs(others) do
				if shown >= INV_MAX_PLAYERS then
					break
				end
				shown = shown + 1
				local summary = invOtherSummary(plr)
				sigParts[#sigParts + 1] = "other:" .. plr.Name .. "=" .. summary
				if summary == "" then
					groups[#groups + 1] = {
						text = "  " .. invLabelFor(plr) .. "  nothing visible",
						dim = true,
					}
				else
					groups[#groups + 1] = {
						text = "  " .. invLabelFor(plr) .. "  " .. summary,
					}
				end
			end
			if shown == 0 then
				groups[#groups + 1] = { text = "  no other players", dim = true }
			end
			invStatus.Text = string.format(
				"hoodside Remotes.Data \"carried\" push #%d  %d/%d slots  last push %.1fs ago\nothers: visible equipment only - their bags stay server-side",
				invCarriedSeq,
				total,
				size,
				os.clock() - invCarriedAt
			)
		else
			local players = Players:GetPlayers()
			local sorted = {}
			for _, p in ipairs(players) do
				sorted[#sorted + 1] = p
				if #sorted >= INV_MAX_PLAYERS then
					break
				end
			end
			table.sort(sorted, function(a, b)
				if a == LocalPlayer then
					return true
				end
				if b == LocalPlayer then
					return false
				end
				return string.lower(a.Name) < string.lower(b.Name)
			end)

			for _, plr in ipairs(sorted) do
				local items = invCollect(plr)
				local count = 0
				sigParts[#sigParts + 1] = plr.Name .. "|" .. #items
				for _, rec in ipairs(items) do
					count = count + rec.count
					sigParts[#sigParts + 1] = plr.Name
						.. "|"
						.. rec.name
						.. "|"
						.. rec.count
						.. "|"
						.. rec.extra
						.. "|"
						.. tostring(rec.held)
				end
				total = total + count
				local head = invLabelFor(plr)
				if plr == LocalPlayer then
					head = head .. "  [you]"
				end
				groups[#groups + 1] = { head = true, text = string.format("%s  (%d)", head, #items) }
				if #items == 0 then
					groups[#groups + 1] = { text = "  no tools replicated", dim = true }
				else
					local cap = math.min(#items, INV_SHOW_ITEMS)
					for i = 1, cap do
						local rec = items[i]
						local suffix = rec.held and "  (held)" or ""
						local times = rec.count > 1 and (" x" .. rec.count) or ""
						groups[#groups + 1] = { text = "  " .. rec.name .. times .. rec.extra .. suffix }
					end
					if #items > cap then
						groups[#groups + 1] = { text = string.format("  +%d more", #items - cap), dim = true }
					end
				end
			end

			if #sorted == 0 then
				groups[#groups + 1] = { text = "  no players", dim = true }
			end
			if total == 0 and #sorted > 0 then
				groups[#groups + 1] = {
					text = "  nothing replicated - this game may keep inventory server-side",
					dim = true,
				}
			end

			local firstLine
			if invSyncState == "running" then
				firstLine = "syncing carried state from server..."
			elseif invSyncState == "failed" then
				firstLine = "carried sync failed - tap refresh or equip/unequip once"
			else
				firstLine = string.format(
					"waiting for hoodside carried push (Remotes.Data -> %s)",
					invPushConnected and "listening" or "remote not found"
				)
			end
			invStatus.Text = string.format(
				"%s\nfallback visible tools: %d players, %d items - auto %gs",
				firstLine,
				#sorted,
				total,
				INV_REFRESH
			)
		end

		local textLines = {}
		for _, g in ipairs(groups) do
			textLines[#textLines + 1] = g.text
		end
		invLastText = table.concat(textLines, "\n")

		local sig = table.concat(sigParts, ";")
		if sig ~= invSig then
			invSig = sig
			invClearRows()
			for _, g in ipairs(groups) do
				if g.head then
					invAddRow(g.text, ACCENT, 18)
				elseif g.dim then
					invAddRow(g.text, OFF, 16)
				else
					invAddRow(g.text, TEXT, 16)
				end
			end
		end
	end

	do
		local dataRemote
		local rok, rs = pcall(function()
			return game:GetService("ReplicatedStorage")
		end)
		if rok and rs then
			local remotes = rs:FindFirstChild("Remotes")
			if remotes then
				dataRemote = remotes:FindFirstChild("Data")
			end
		end
		if dataRemote then
			local cok, conn = pcall(function()
				return dataRemote.OnClientEvent:Connect(function(...)
					local args = { ... }
					if args[1] == "carried" and type(args[2]) == "table" then
						pcall(invOnCarried, args[2])
					end
				end)
			end)
			if cok and conn then
				menuConns[#menuConns + 1] = conn
				invPushConnected = true
			end
		end
	end

	local invSyncing = false
	local function invRequestRemote()
		local ok, rs = pcall(function()
			return game:GetService("ReplicatedStorage")
		end)
		if not ok or not rs then
			return nil
		end
		local remotes = rs:FindFirstChild("Remotes")
		if not remotes then
			return nil
		end
		return remotes:FindFirstChild("Request")
	end

	-- Hoodside only pushes carried after a server-side inventory op. Ask for a
	-- same-slot move on occupied-looking slots as a no-op trigger so the tab
	-- can populate before the player equips or unequips anything.
	local function invSync()
		if invCarried then
			return true
		end
		if invSyncing then
			return true
		end
		local req = invRequestRemote()
		if not req then
			invSyncState = "failed"
			return false
		end
		invSyncing = true
		invSyncState = "running"
		task.spawn(function()
			pcall(function()
				local cands, seen = {}, {}
				local function add(slot)
					if type(slot) == "string" and slot ~= "" and not seen[slot] then
						seen[slot] = true
						cands[#cands + 1] = slot
					end
				end
				local lp = LocalPlayer
				if lp then
					local hok, held = pcall(function()
						return lp:GetAttribute("HeldSlot")
					end)
					if hok then
						add(held)
					end
				end
				add("e1")
				add("e2")
				add("e3")
				for i = 1, 14 do
					add("b" .. i)
				end
				for _, slot in ipairs(cands) do
					if invCarried or not (invPage and invPage.Parent) then
						break
					end
					pcall(function()
						return req:InvokeServer("inv.move", { from = slot, to = slot })
					end)
					if not invCarried then
						task.wait(0.2)
					end
				end
				if not invCarried and invPage and invPage.Parent then
					task.wait(0.2)
				end
			end)
			invSyncing = false
			if invCarried then
				invSyncState = "done"
			else
				invSyncState = "failed"
			end
			if invRefresh then
				pcall(invRefresh)
			end
		end)
		return true
	end

	local function invCopy()
		local txt = invLastText
		if type(txt) ~= "string" or txt == "" then
			return "empty"
		end
		local fns = {}
		if type(setclipboard) == "function" then
			fns[#fns + 1] = setclipboard
		end
		if type(toclipboard) == "function" then
			fns[#fns + 1] = toclipboard
		end
		if type(writeclipboard) == "function" then
			fns[#fns + 1] = writeclipboard
		end
		for _, fn in ipairs(fns) do
			if pcall(fn, txt) then
				return "copied"
			end
		end
		return "no clipboard"
	end

	invRefreshBtn.MouseButton1Click:Connect(function()
		pcall(invRefresh)
	end)
	invCopyBtn.MouseButton1Click:Connect(function()
		local res = invCopy()
		invCopyBtn.Text = res
		task.delay(1.2, function()
			if invCopyBtn and invCopyBtn.Parent then
				invCopyBtn.Text = "copy list"
			end
		end)
	end)
	invTabBtn.MouseButton1Click:Connect(function()
		pcall(invRefresh)
	end)

	getgenv().hsaim_inv = {
		refresh = invRefresh,
		sync = invSync,
		page = invPage,
		carried = function()
			return invCarried
		end,
		pushConnected = function()
			return invPushConnected
		end,
		syncState = function()
			return invSyncState
		end,
	}

	task.spawn(function()
		while invPage and invPage.Parent and menuSG and menuSG.Parent do
			task.wait(INV_REFRESH)
			if invPage.Visible then
				pcall(invRefresh)
			end
		end
		local api = getgenv().hsaim_inv
		if type(api) == "table" and api.page == invPage then
			getgenv().hsaim_inv = nil
		end
	end)
end

local okMenu = pcall(buildMenu)

local function overMenu()
	if not menuSG or not menuSG.Enabled or not menuMain then
		return false
	end
	local m = realMouseLocation()
	local ap = menuMain.AbsolutePosition
	local asz = menuMain.AbsoluteSize
	return m.X >= ap.X and m.X <= ap.X + asz.X and m.Y >= ap.Y and m.Y <= ap.Y + asz.Y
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
local preRenderConn
local RENDER_BIND = "hsaim_render"
local boundOK = false
local renderConn

-- F8 opens an on-screen dump with a copy button (mobile consoles can't copy)
local debugGui
local debugLabel

local function isFn(v)
	return type(v) == "function"
end

local function collectDump()
	local cam = Workspace.CurrentCamera
	local mouse = LocalPlayer:GetMouse()
	local L = {}
	local function add(...)
		table.insert(L, table.concat({ ... }, ""))
	end
	add("hsaim dump")
	add("executor: hookmetamethod=", tostring(isFn(hookmetamethod)), " rawmt=", tostring(isFn(getrawmetatable)), " setreadonly=", tostring(isFn(setreadonly)))
	add("hooks live: namecall=", tostring(hookState.namecall), " mouse=", tostring(hookState.mouse), " canHook=", tostring(hookState.couldHook))
	add("cursor api: mousemoverel=", tostring(isFn(mousemoverel)), " mousemoveabs=", tostring(isFn(mousemoveabs)), " clipboard=", tostring(isFn(setclipboard) or isFn(toclipboard)))
	add("fs=", tostring(fsOK), " configLoaded=", tostring(configLoaded), " verified=", tostring(getgenv().hsaim_config_ok))
	add("config file: exists=", tostring(type(isfile) == "function" and isfile(CONFIG_FILE) or "?"), " size=", tostring((function()
		if type(readfile) ~= "function" then
			return "?"
		end
		local ok, txt = pcall(readfile, CONFIG_FILE)
		return (ok and type(txt) == "string") and #txt or "err"
	end)()), " mem=", tostring((function()
		local n = 0
		for _ in pairs(MEM) do
			n = n + 1
		end
		return n
	end)()))
	add("mouse: behavior=", tostring(UserInputService.MouseBehavior), " icon=", tostring(UserInputService.MouseIconEnabled))
	add("mouse real=", tostring(realMouseLocation()), " mouse.X/Y=", tostring(mouse.X), ",", tostring(mouse.Y))
	add("camera: type=", tostring(cam and cam.CameraType), " fov=", tostring(cam and cam.FieldOfView), " vp=", tostring(cam and cam.ViewportSize))
	add("state: aiming=", tostring(aiming), " target=", tostring(locked and locked.Name), " silentPos=", tostring(silentPos), " silentScreen=", tostring(silentScreen))
	add("silent: vehicle=", tostring(silentVehicle and silentVehicle.Name or "none"), " char=", tostring(silentChar and silentChar.Name or "none"), " shots=", tostring(silentShots), " hits=", tostring(silentHits), " pierced=", tostring(silentPierced), " skipped=", tostring(silentSkipped), " gated=", tostring(silentGated), " rewrites=", tostring(silentFireRewrites))
	add("server: blocked=", tostring(srvFeedback.blocked), " confirmed=", tostring(srvFeedback.confirmed), " lastBlocked=", tostring(srvFeedback.lastBlocked))
	add("telemetry: fireAgo=", string.format("%.2f", os.clock() - shotTelemetry.fireAt), " argc=", tostring(shotTelemetry.fireArgc), " fireDir.AimCam=", tostring(shotTelemetry.fireAimDot), " fireDir.Silent=", tostring(shotTelemetry.fireSilentDot), " fireDir.AimStream=", tostring(shotTelemetry.fireAimStreamDot), " rewritten=", tostring(shotTelemetry.fireRewritten), " a4=", tostring(shotTelemetry.fireA4))
	add("aimstream: remote=", tostring(shotTelemetry.aimRemote), " ago=", string.format("%.2f", os.clock() - shotTelemetry.aimAt), " argc=", tostring(shotTelemetry.aimArgc), " vec=", tostring(shotTelemetry.aimVec), " vec.AimCam=", tostring(shotTelemetry.aimVecDotCam), " args=", tostring(shotTelemetry.aimSample))
	add("debugshots: pending=", tostring(pendingShot ~= nil), " committed=", tostring(shotDebugCommitted), " lines=", tostring(#shotDebug), " remote=", tostring(lastFireRemoteName), " shotremote=", tostring(lastShotRemoteName), " fireAgo=", string.format("%.2f", os.clock() - lastFireAt), " match=", tostring(shotMatchInfo), " rec=", tostring(shotRecordInfo), " cand=", tostring(#shotCandidates))
	add("config: silent=", tostring(CONFIG.SilentAim), " visual=", tostring(CONFIG.VisualAim), " mouseAim=", tostring(CONFIG.MouseAim), " fovMode=", tostring(CONFIG.FOVMode), " target=", tostring(CONFIG.TargetMode), " part=", tostring(CONFIG.AimPart), " head%=", tostring(CONFIG.HeadChance), " fov=", tostring(CONFIG.FOV))
	add("stealth: rangeClamp=", tostring(CONFIG.SilentRangeClamp), " maxAngle=", tostring(CONFIG.SilentMaxAngle), " accuracy=", tostring(CONFIG.SilentAccuracy), " jitter=", tostring(CONFIG.SilentJitter), " humanize=", tostring(CONFIG.Humanize), " reactMs=", tostring(CONFIG.ReactMs), " cone=", tostring(CONFIG.SilentCone), " headRatio=", tostring(CONFIG.HeadRatio), " reactHeld=", tostring(silentReact), " airGate=", tostring(CONFIG.AirGate))
	add("guard: on=", tostring(CONFIG.SessionGuard), " targetAcc=", tostring(CONFIG.GuardAccuracy), " targetHead=", tostring(CONFIG.GuardHeadShare), " shots=", tostring(streamState.guardShots), " hits=", tostring(streamState.guardHits), " misses=", tostring(streamState.guardMisses), " streak=", tostring(streamState.guardStreak), " headPicks=", tostring(headShots), " bodyPicks=", tostring(bodyShots), " reactNeed=", string.format("%.0fms", ((streamState.reactNeed or 0) * 1000)))
	add("jump: air=", tostring(streamState.air), " myAir=", tostring(streamState.myAir), " targetAir=", tostring(streamState.targetAir), " airGate=", tostring(CONFIG.AirGate), " airLeadClamp=", tostring(CONFIG.AirLeadClamp), " curveDeg=", string.format("%.1f", streamState.curveDeg or 0))
	add("seat: seated=", tostring(hookSeated), " seat=", tostring(hookSeatPart and hookSeatPart.Name or "none"), " ownVeh=", tostring(hookOwnVehicle and hookOwnVehicle.Name or "none"), " vehBox=", tostring(hookState.vehBox ~= nil))
	add("seatdiag: rays=", tostring(seatedDiag.rays), " shots=", tostring(seatedDiag.shots), " redirects=", tostring(seatedDiag.redirects), " hits=", tostring(seatedDiag.hits), " fires=", tostring(seatedDiag.fires), " rewrites=", tostring(seatedDiag.rewrites), " camGate=", tostring(seatedDiag.camGate), " probes=", tostring(seatedDiag.probes), " ownBlocked=", tostring(seatedDiag.ownBlocked), " reason=", tostring(seatedDiag.reason), " detail=", tostring(seatedDiag.detail), " ray=", tostring(seatedDiag.ray))
	add("streamAlign: toggle=", tostring(CONFIG.AimStreamAlign), " samples=", tostring(streamState.samples), " dirHits=", tostring(streamState.dirHits), " armed=", tostring(streamState.samples >= 15 and streamState.dirHits >= streamState.samples * 0.8), " rewrites=", tostring(streamState.rewrites), " turnRate=", tostring(CONFIG.StreamTurnRate), " headShots=", tostring(headShots), " bodyShots=", tostring(bodyShots))
	add("ignore: count=", tostring(IGNORE.count()), " targetIgnored=", tostring(locked ~= nil and IGNORE.has(locked)))
	add("bind: aim=", tostring(CONFIG.AimButton and CONFIG.AimButton.Name), " menu=", tostring(CONFIG.MenuKey and CONFIG.MenuKey.Name), " mode=", tostring(CONFIG.AimMode))
	return table.concat(L, "\n")
end

local function copyText(txt)
	if isFn(setclipboard) and pcall(setclipboard, txt) then
		return true
	end
	if isFn(toclipboard) and pcall(toclipboard, txt) then
		return true
	end
	if isFn(writeclipboard) and pcall(writeclipboard, txt) then
		return true
	end
	return false
end

local function buildDebug()
	local sg = Instance.new("ScreenGui")
	sg.Name = randName()
	sg.ResetOnSpawn = false
	sg.DisplayOrder = 300
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	if HIDDEN then
		pcall(function()
			sg.Parent = HIDDEN
		end)
	end
	debugGui = sg

	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0, 560, 0.7, 0),
		BackgroundColor3 = Color3.fromRGB(18, 18, 22),
		BorderSizePixel = 0,
		Active = true,
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	make("UIStroke", { Color = Color3.fromRGB(45, 45, 52), Thickness = 1 }, panel)

	local bar = make("Frame", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(28, 28, 33),
		BorderSizePixel = 0,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, bar)

	make("TextLabel", {
		Size = UDim2.new(1, -180, 1, 0),
		Position = UDim2.new(0, 10, 0, 0),
		BackgroundTransparency = 1,
		Text = "hsaim debug  [F8]",
		TextColor3 = Color3.fromRGB(70, 255, 130),
		TextSize = 13,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, bar)

	local copy = make("TextButton", {
		Size = UDim2.new(0, 70, 0, 22),
		Position = UDim2.new(1, -150, 0, 4),
		BackgroundColor3 = Color3.fromRGB(40, 40, 48),
		BorderSizePixel = 0,
		Text = "copy",
		TextColor3 = Color3.fromRGB(225, 225, 225),
		TextSize = 12,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, copy)

	local close = make("TextButton", {
		Size = UDim2.new(0, 70, 0, 22),
		Position = UDim2.new(1, -76, 0, 4),
		BackgroundColor3 = Color3.fromRGB(40, 40, 48),
		BorderSizePixel = 0,
		Text = "close",
		TextColor3 = Color3.fromRGB(200, 200, 200),
		TextSize = 12,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, close)

	local scroll = make("ScrollingFrame", {
		Size = UDim2.new(1, -16, 1, -46),
		Position = UDim2.new(0, 8, 0, 38),
		BackgroundColor3 = Color3.fromRGB(12, 12, 15),
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Color3.fromRGB(60, 60, 70),
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, scroll)
	make("UIPadding", {
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
	}, scroll)

	debugLabel = make("TextLabel", {
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = Color3.fromRGB(210, 210, 215),
		TextSize = 13,
		Font = Enum.Font.Code,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, scroll)

	local function flash(txt)
		copy.Text = txt
		task.delay(1.4, function()
			if copy and copy.Parent then
				copy.Text = "copy"
			end
		end)
	end

	copy.MouseButton1Click:Connect(function()
		if copyText(debugLabel.Text) then
			flash("copied")
		else
			flash("no clip")
		end
	end)
	close.MouseButton1Click:Connect(function()
		sg.Enabled = false
	end)
end

local function dumpInfo()
	local txt = collectDump()
	local first = not debugGui
	if first then
		local ok = pcall(buildDebug)
		if not ok or not debugGui then
			return
		end
	end
	if not first and debugGui.Enabled then
		debugGui.Enabled = false
		return
	end
	debugLabel.Text = txt
	debugGui.Enabled = true
end
getgenv().hsaim_dump = dumpInfo

inputBeganConn = UserInputService.InputBegan:Connect(function(input, processed)
	if input.KeyCode == Enum.KeyCode.F8 then
		dumpInfo()
		return
	end
	if input.KeyCode == CONFIG.MenuKey and not processed then
		if menuSG then
			menuSG.Enabled = not menuSG.Enabled
		end
		return
	end
	-- not gated on `processed`: some games swallow every key press, and an unload
	-- that the game can block is worse than no unload at all
	if input.KeyCode == CONFIG.UnloadKey then
		unload()
		return
	end
	if isAimInput(input) then
		if processed or overMenu() then
			return
		end
		if CONFIG.AimMode == "Toggle" then
			toggled = not toggled
			aiming = toggled
		else
			aiming = true
		end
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
-- silent aim hooks: the server only sees what the client's own rays report
--------------------------------------------------------------------------
local restoreHooks = function() end

do
	local hasHook = type(hookmetamethod) == "function" or type(getrawmetatable) == "function"
	hookState.couldHook = hasHook
	if not hasHook then
		hookState.couldHook = false
	else
		-- Hook body lives in its own function: these ~30 locals would otherwise
		-- stack onto the main chunk's ~181 top-level locals and trip the
		-- Lua/Luau 200-local-per-function register limit at compile time.
		local function installHooks()
		local function wrap(fn)
			if type(newcclosure) == "function" then
				local ok, c = pcall(newcclosure, fn)
				if ok and c then
					return c
				end
			end
			return fn
		end

		local mt
		do
			local ok, raw = pcall(function()
				return getrawmetatable(game)
			end)
			if ok then
				mt = raw
			end
		end

		local oldNamecall = mt and mt.__namecall or nil
		local savedIndex = mt and mt.__index or nil
		local mouse = LocalPlayer:GetMouse()

		-- Every Instance method call (`obj:FindFirstChild(...)`) is a namecall,
		-- and a namecall made inside our hook overwrites the thread's current
		-- namecall method that oldNamecall still reads. The next oldNamecall then
		-- fires the wrong method (`argument #1 expects a string, but Vector3 was
		-- passed`). Anything the hook runs before forwarding must therefore fetch
		-- methods through the saved __index and call them as plain functions.
		local function safeCall(obj, name, ...)
			if obj == nil or savedIndex == nil then
				return nil
			end
			local okK, fn = pcall(savedIndex, obj, name)
			if not okK or type(fn) ~= "function" then
				return nil
			end
			local okC, res = pcall(fn, obj, ...)
			if not okC then
				return nil
			end
			return res
		end

		-- Effective redirect bend: seated SeatGate is a true override (can
		-- widen past SilentMaxAngle or narrow it); 0 means follow the base gate.
		local function effectiveGate()
			local m = CONFIG.SilentMaxAngle or 0
			local g = CONFIG.SeatGate or 0
			if hookSeated and g > 0 then
				m = g
			end
			return m
		end

		-- Does this ray actually aim at the current silent target? Used to
		-- separate real seated shots from vehicle physics probes: a wheel or
		-- suspension cast points at the ground, never through the target.
		local function rayAimsAtSilent(origin, dir, gateDeg)
			if not silentPos or typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" then
				return false
			end
			local dm = dir.Magnitude
			if dm < 0.001 then
				return false
			end
			local tx, ty, tz = silentPos.X - origin.X, silentPos.Y - origin.Y, silentPos.Z - origin.Z
			local tl = math.sqrt(tx * tx + ty * ty + tz * tz)
			if tl < 0.01 then
				return false
			end
			local dot = (dir.X * tx + dir.Y * ty + dir.Z * tz) / (dm * tl)
			local lim = 0
			if gateDeg and gateDeg > 0 then
				lim = gateDeg >= 180 and -2 or math.cos(math.rad(gateDeg))
			end
			return dot >= lim
		end

		-- Is a point on or inside the shooter's own vehicle model? Used by the
		-- seated Fire match: the game may report the Fire origin at a car
		-- muzzle/seat part rather than the camera ray origin.
		local function pointInOwnVehicle(p)
			if typeof(p) ~= "Vector3" then
				return false
			end
			local box = hookState.vehBox
			if box then
				local dx, dy, dz = p.X - box.x, p.Y - box.y, p.Z - box.z
				local rr = box.r + 4
				if dx * dx + dy * dy + dz * dz <= rr * rr then
					return true
				end
			end
			local op = hookState.ownVehParts
			if type(op) == "table" then
				for _, part in ipairs(op) do
					local okP, pos, sz = pcall(function()
						return part.Position, part.Size
					end)
					if okP and typeof(pos) == "Vector3" and typeof(sz) == "Vector3" then
						local r = sz.Magnitude * 0.5 + 1.5
						local dx, dy, dz = p.X - pos.X, p.Y - pos.Y, p.Z - pos.Z
						if dx * dx + dy * dy + dz * dz <= r * r then
							return true
						end
					end
				end
			end
			return false
		end

		-- Seated Fire consistency: the game passes its hit claim in Fire arg[4]
		-- ({1={part=..., pos=V3(...)}} on Hoodside). If it carries a position and
		-- that position is not the candidate redirect hit, this Fire's raycast
		-- was NOT redirected (raw shot / own-car abort / stale ambient ray), so
		-- rewriting its dir toward a stale hit is exactly what produced ghost
		-- bullets. Missing/unknown shapes are accepted as before.
		local function fireHitMatches(a4, hit)
			if typeof(a4) ~= "table" or typeof(hit) ~= "Vector3" then
				return true
			end
			local okP, p = pcall(function()
				local e = a4[1]
				if type(e) == "table" then
					return e.pos or e.position or e.Position
				end
				return nil
			end)
			if okP and typeof(p) == "Vector3" then
				return (p - hit).Magnitude <= 2
			end
			return true
		end

		-- namecall-free twin of vehicleFromHit for use inside pierce
		local function vehicleFromHitSafe(hitInst, char, hum)
			if not hitInst or not hum then
				return nil
			end
			local candidates = {}
			local model = safeCall(hitInst, "FindFirstAncestorOfClass", "Model")
			if model and model ~= char and model ~= Workspace then
				table.insert(candidates, model)
			end
			local p = hitInst.Parent
			if p and p ~= Workspace and p ~= model and p ~= char then
				table.insert(candidates, p)
			end
			for _, node in ipairs(candidates) do
				local desc = safeCall(node, "GetDescendants")
				if type(desc) == "table" then
					for _, d in ipairs(desc) do
						if safeCall(d, "IsA", "Seat") and d.Occupant == hum then
							return safeCall(d, "FindFirstAncestorOfClass", "Model") or d.Parent or node
						end
					end
				end
			end
			return nil
		end

		local function rayTo()
			local cam = Workspace.CurrentCamera
			if not cam then
				return nil
			end
			local o = cam.CFrame.Position
			local d = silentPos - o
			if d.Magnitude < 0.01 then
				return nil
			end
			return o, d
		end

		-- Stealth gates for every redirected shot. A redirect that jumps far off
		-- the streamed aim direction, reaches past the weapon's own ray length,
		-- or lands on the exact center of the same part every shot is what gets
		-- accounts flagged after a few eliminations. Math only: this runs inside
		-- the namecall hook, so no :Dot / :Cross method calls.
		local function jitterTarget(origin, target, amount, minFrac)
			local dx, dy, dz = target.X - origin.X, target.Y - origin.Y, target.Z - origin.Z
			local len = math.sqrt(dx * dx + dy * dy + dz * dz)
			if len < 0.01 or amount <= 0 then
				return target
			end
			local ux, uy, uz = dx / len, dy / len, dz / len
			local rx, ry, rz = 0, 1, 0
			if math.abs(uy) > 0.9 then
				rx, ry, rz = 1, 0, 0
			end
			-- t1 = u x r, t2 = u x t1: orthonormal basis facing the shot
			local t1x, t1y, t1z = uy * rz - uz * ry, uz * rx - ux * rz, ux * ry - uy * rx
			local l1 = math.sqrt(t1x * t1x + t1y * t1y + t1z * t1z)
			if l1 < 0.001 then
				return target
			end
			t1x, t1y, t1z = t1x / l1, t1y / l1, t1z / l1
			local t2x, t2y, t2z = uy * t1z - uz * t1y, uz * t1x - ux * t1z, ux * t1y - uy * t1x
			local frac = math.sqrt(math.random())
			if minFrac then
				-- deliberate miss: keep the offset outside the inner disk so it
				-- cannot land back on the target by bad luck
				frac = minFrac + (1 - minFrac) * math.random()
			end
			local r = frac * amount
			local ang = math.random() * math.pi * 2
			local a, b = math.cos(ang) * r, math.sin(ang) * r
			return Vector3.new(
				target.X + t1x * a + t2x * b,
				target.Y + t1y * a + t2y * b,
				target.Z + t1z * a + t2z * b
			)
		end

		local function silentAimPoint(origin, origDir)
			if silentPos == nil or typeof(origDir) ~= "Vector3" then
				return nil
			end
			local target = silentPos
			local dx, dy, dz = target.X - origin.X, target.Y - origin.Y, target.Z - origin.Z
			local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
			if dist < 0.01 then
				return nil
			end
			local origLen = origDir.Magnitude
			if CONFIG.SilentRangeClamp and origLen >= 5 and dist > origLen + 0.01 then
				-- 5+ means the game passed a real range vector; unit vectors are left alone
				silentGated = silentGated + 1
				if hookSeated then
					seatedDiag.reason = "range"
					seatedDiag.detail = string.format("%.1f>%.1f", dist, origLen)
				end
				return nil
			end
			local maxA = CONFIG.SilentMaxAngle or 0
			local seatGate = CONFIG.SeatGate or 0
			if hookSeated and seatGate > 0 then
				-- seated override: can widen past the on-foot gate or narrow it
				maxA = seatGate
			end
			local airGate = CONFIG.AirGate or 0
			if streamState.air and airGate > 0 and (maxA <= 0 or airGate < maxA) then
				-- while either player is genuinely airborne the camera lags the
				-- jump arc; keep the tighter jump gate even from a vehicle
				maxA = airGate
			end
			local camGateUsed = false
			if origLen > 0.001 then
				local dot = (origDir.X * dx + origDir.Y * dy + origDir.Z * dz) / (origLen * dist)
				if dot > 1 then
					dot = 1
				elseif dot < -1 then
					dot = -1
				end
				streamState.curveDeg = math.deg(math.acos(dot))
				if maxA > 0 and dot < math.cos(math.rad(maxA)) then
					-- Seated: the game's shot dir can come from the vehicle/its
					-- high-behind camera rig rather than the shoulder view the
					-- player sees, so a shot the crosshair is clearly on can be
					-- rejected on the game dir alone. If the visible camera is
					-- on the target within the same gate, redirect anyway.
					local camOk = false
					if hookSeated then
						local cam = Workspace.CurrentCamera
						if cam then
							local co = cam.CFrame.Position
							local cx, cy, cz = target.X - co.X, target.Y - co.Y, target.Z - co.Z
							local cl = math.sqrt(cx * cx + cy * cy + cz * cz)
							local look = cam.CFrame.LookVector
							if cl > 0.01 then
								local cd = (look.X * cx + look.Y * cy + look.Z * cz) / cl
								if cd >= math.cos(math.rad(maxA)) then
									camOk = true
								end
							end
						end
					end
					if camOk then
						seatedDiag.camGate = seatedDiag.camGate + 1
						camGateUsed = true
					else
						silentGated = silentGated + 1
						if hookSeated then
							seatedDiag.reason = "angle"
							seatedDiag.detail = string.format("%.1f>%.0f", streamState.curveDeg, maxA)
						end
						return nil
					end
				end
			end
			local acc = CONFIG.SilentAccuracy
			if not CONFIG.Humanize and acc and acc < 100 then
				if math.random() * 100 >= acc then
					-- let the game's own shot play out raw: real misses in the telemetry
					silentGated = silentGated + 1
					return nil
				end
			end
			if CONFIG.Humanize then
				-- A human needs a beat to acquire a target. Zero-reaction snaps are
				-- the most reliably detected aim statistic there is, so a target
				-- that just entered the ring cannot be redirected until ReactMs.
				-- SessionGuard adds a per-engagement random hold so the delay is
				-- never the same number twice.
				local react = (CONFIG.SessionGuard and streamState.reactNeed) or ((CONFIG.ReactMs or 0) / 1000)
				if react > 0 and (os.clock() - silentAcquireAt) < react then
					silentReact = silentReact + 1
					if hookSeated then
						seatedDiag.reason = "react"
					end
					return nil
				end
			end
			local jit = CONFIG.SilentJitter or 0
			if CONFIG.Humanize then
				-- Always redirect, never skip: a perfect shot followed by a wild
				-- miss is not a human pattern. Real spread is angular, so sample an
				-- offset inside the cone and convert it to studs at this distance.
				local cone = CONFIG.SilentCone or 0
				if cone > 0 then
					jit = jit + math.tan(math.rad(cone * math.sqrt(math.random()))) * dist
				end
				if jit > 0 then
					target = jitterTarget(origin, target, jit)
				end
				-- Silent Accuracy used to be skipped entirely while Humanize was
				-- on, so "95" redirected 100% of shots. Roll the configured miss
				-- and push it outside the body as a real spread miss instead of
				-- handing the game a raw shot (a raw shot on a centred crosshair
				-- still hits, which is not a miss in the server's stats).
				local acc = CONFIG.SilentAccuracy
				if acc and acc < 100 and math.random() * 100 >= acc then
					local missDeg = 3.5 + math.random() * 3.5
					target = jitterTarget(origin, target, math.tan(math.rad(missDeg)) * dist, 0.7)
					streamState.humanMisses = streamState.humanMisses + 1
				end
				-- Session statistical governor: per-fight humanization still adds up
				-- to a ~100% hit rate over an hour. Keep the session hit share near
				-- GuardAccuracy with a deficit controller and force a miss after a
				-- run of consecutive hit decisions. Glass shots are exempt: they
				-- have to land to break the window. Counted at decision time, so
				-- an unlucky real miss only lowers observed accuracy (safe side).
				if CONFIG.SessionGuard and hookState.windowPart ~= silentPart then
					local targetAcc = math.clamp(CONFIG.GuardAccuracy or 68, 0, 100) / 100
					local shots = streamState.guardShots
					local hits = streamState.guardHits
					local cur = shots > 0 and (hits / shots) or targetAcc
					local pMiss = 1 - targetAcc + (cur - targetAcc) * 2
					if pMiss < 0 then
						pMiss = 0
					elseif pMiss > 0.95 then
						pMiss = 0.95
					end
					if streamState.guardStreak >= (4 + math.random() * 2 + math.random() * 1) or math.random() < pMiss then
						streamState.guardShots = shots + 1
						streamState.guardMisses = streamState.guardMisses + 1
						streamState.guardStreak = 0
						local missDeg = 3.5 + math.random() * 3.5
						local off = math.max(math.tan(math.rad(missDeg)) * dist, 2.4)
						target = jitterTarget(origin, target, off, 0.7)
					else
						streamState.guardShots = shots + 1
						streamState.guardHits = hits + 1
						streamState.guardStreak = streamState.guardStreak + 1
					end
				end
				return target, camGateUsed
			end
			if jit > 0 then
				target = jitterTarget(origin, target, jit)
			end
			return target, camGateUsed
		end

		-- Vehicle physics casts (wheel/suspension ground probes) must never be
		-- redirected: feeding the car's own probe a player or target point makes
		-- the wheels lose ground contact and clip through the map. Two signals:
		-- car scripts exclude their own vehicle model/parts from their casts
		-- (shot rays only exclude the character), and probes start low inside
		-- the hull (below the seat), where no camera/muzzle shot can originate.
		local function originInsideOwnVehicle(origin)
			local box = hookState.vehBox
			if not box then
				return false
			end
			local dx, dy, dz = origin.X - box.x, origin.Y - box.y, origin.Z - box.z
			local rr = box.r + 2
			return dx * dx + dy * dy + dz * dz <= rr * rr
		end

		local function ownVehicleProbeOrigin(origin, dir)
			if not hookSeated or not originInsideOwnVehicle(origin) then
				return false
			end
			-- a real seated shot can start low inside the hull too. If the ray
			-- is shot-length and aims at the silent target inside the effective
			-- gate, it is not a wheel/suspension probe (those point mostly down)
			if typeof(dir) == "Vector3" and dir.Magnitude >= 5
				and rayAimsAtSilent(origin, dir, effectiveGate()) then
				return false
			end
			local seat = hookSeatPart
			if seat then
				local okY, seatY = pcall(function()
					return seat.Position.Y
				end)
				if okY and typeof(seatY) == "number" and origin.Y < seatY - 0.75 then
					return true
				end
			end
			local box = hookState.vehBox
			local uy = 0
			if typeof(dir) == "Vector3" and dir.Magnitude > 0.001 then
				uy = dir.Unit.Y
			end
			if box and origin.Y < box.y - box.r * 0.2 and math.abs(uy) > 0.35 then
				return true
			end
			return false
		end

		local function paramsExcludeOwnVehicle(params, origin, dir)
			if not hookSeated or not params then
				return false
			end
			-- if the game's own shot params exclude the car and the ray still
			-- aims at the target at shot length, treat it as a shot, not a probe
			if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and dir.Magnitude >= 5
				and rayAimsAtSilent(origin, dir, effectiveGate()) then
				return false
			end
			local veh = hookOwnVehicle
			if not veh then
				return false
			end
			local ok, list = pcall(function()
				return params.FilterDescendantsInstances
			end)
			if not ok or type(list) ~= "table" then
				return false
			end
			local ownChar = LocalPlayer.Character
			for _, inst in ipairs(list) do
				if typeof(inst) == "Instance" and inst ~= ownChar then
					if inst == veh then
						return true
					end
					if not (ownChar and safeCall(inst, "IsDescendantOf", ownChar))
						and safeCall(inst, "IsDescendantOf", veh) then
						return true
					end
				end
			end
			return false
		end

		-- Hoodside raycasts ~25k times per session for stairs/movement, all
		-- pointing near-straight down from the feet. Redirecting those makes
		-- the player climb invisible walls, so only shot-shaped rays are hit.
		local function nearShotOrigin(origin, cam)
			if not cam then
				return true
			end
			local tol = CONFIG.SilentRayMaxOrigin
			-- seated the camera floats above/behind the car, so the game can cast
			-- the shot from a muzzle/seat that is farther from the camera than the
			-- on-foot tolerance; double it while seated (the car box below is the
			-- tighter check when the vehicle is known)
			local rtol = hookSeated and (tol * 2) or tol
			if (origin - cam.CFrame.Position).Magnitude <= rtol then
				return true
			end
			-- seated shots are cast from the seat or a muzzle part on the car,
			-- which can sit well outside the camera tolerance
			local ch = LocalPlayer.Character
			if not ch then
				return false
			end
			local root = safeCall(ch, "FindFirstChild", "HumanoidRootPart") or ch.PrimaryPart
			if root and (origin - root.Position).Magnitude <= rtol then
				return true
			end
			local hum = safeCall(ch, "FindFirstChildOfClass", "Humanoid")
			local seat = hookSeatPart or (hum and hum.SeatPart)
			if seat and (origin - seat.Position).Magnitude <= tol then
				return true
			end
			-- seated shooters: the game can cast from a vehicle muzzle part that
			-- sits far from the camera, root and seat. Accept any origin inside
			-- the own vehicle's cached bounds, whether the car seats the Humanoid
			-- or only parents the character. Gated on actually being seated.
			if hookSeated or seat then
				local box = hookState.vehBox
				if box then
					local dx, dy, dz = origin.X - box.x, origin.Y - box.y, origin.Z - box.z
					local rr = box.r + tol
					if dx * dx + dy * dy + dz * dz <= rr * rr then
						return true
					end
				end
				local veh = hookOwnVehicle
				if veh then
					local size = safeCall(veh, "GetExtentsSize")
					local pivot = safeCall(veh, "GetPivot")
					if typeof(size) == "Vector3" and typeof(pivot) == "CFrame" then
						local radius = size.Magnitude * 0.5 + tol
						if (origin - pivot.Position).Magnitude <= radius then
							return true
						end
					end
				end
				if seat and (origin - seat.Position).Magnitude <= tol * 2 then
					return true
				end
			end
			return false
		end

		local function looksLikeShot(origin, dir)
			if ownVehicleProbeOrigin(origin, dir) then
				if hookSeated then
					seatedDiag.probes = seatedDiag.probes + 1
					seatedDiag.reason = "probe"
				end
				return false
			end
			if not CONFIG.SilentRayGate then
				return true
			end
			if dir.Magnitude < 1 or (hookSeated and dir.Magnitude < 5) then
				if hookSeated then
					seatedDiag.reason = "shortdir"
					seatedDiag.detail = string.format("%.2f", dir.Magnitude)
				end
				return false
			end
			local u = dir.Unit
			local seatCos = 0.9
			if hookSeated then
				-- wheel/suspension probes are short vertical rays; a seated shot
				-- that happens to point down is only a shot when it points at the
				-- target inside the effective seated bend gate, not just loosely
				local eff = effectiveGate()
				if eff > 0 then
					seatCos = eff >= 180 and -2 or math.cos(math.rad(eff))
				end
			end
			if math.abs(u.Y) > 0.9 then
				-- ground / step / slope probe, unless a seated shot from a high
				-- third-person car camera is genuinely aimed down at the target
				local ok = false
				if hookSeated and silentPos then
					local tx, ty, tz = silentPos.X - origin.X, silentPos.Y - origin.Y, silentPos.Z - origin.Z
					local tl = math.sqrt(tx * tx + ty * ty + tz * tz)
					if tl > 0.01 then
						ok = (u.X * tx + u.Y * ty + u.Z * tz) / tl >= seatCos
					end
					if not ok then
						-- the game's shot dir in a car can come from the vehicle, not
						-- the camera; accept when the visible camera aims down at the
						-- target (crosshair on target)
						local cam = Workspace.CurrentCamera
						if cam then
							local co = cam.CFrame.Position
							local cx, cy, cz = silentPos.X - co.X, silentPos.Y - co.Y, silentPos.Z - co.Z
							local cl = math.sqrt(cx * cx + cy * cy + cz * cz)
							local lk = cam.CFrame.LookVector
							if cl > 0.01 then
								ok = (lk.X * cx + lk.Y * cy + lk.Z * cz) / cl >= seatCos
							end
						end
					end
				end
				if not ok then
					if hookSeated then
						seatedDiag.reason = "vert"
						seatedDiag.detail = string.format("%.2f", u.Y)
					end
					return false
				end
			end
			local okO = nearShotOrigin(origin, Workspace.CurrentCamera)
			if not okO and hookSeated then
				seatedDiag.reason = "origin"
				seatedDiag.ray = string.format("%.1f,%.1f,%.1f", origin.X, origin.Y, origin.Z)
			end
			return okO
		end

		-- The game's camera collision module (PlayerModule.CameraModule /
		-- ZoomController.Popper) raycasts every frame while aiming. Redirecting
		-- or spoofing those calls feeds the camera bogus hits and freezes its
		-- position in third person, so any call originating from the camera
		-- scripts is handed straight to the original namecall untouched.
		local function fromCameraModule()
			if type(debug) ~= "table" or type(debug.info) ~= "function" then
				return false
			end
			for level = 2, 7 do
				local ok, src = pcall(debug.info, level, "s")
				if ok and type(src) == "string" then
					if string.find(src, "CameraModule", 1, true) or string.find(src, "ZoomController", 1, true) then
						return true
					end
				end
			end
			return false
		end

		-- screen rays are used by UI occlusion checks at the viewport corners;
		-- only a point near the middle can plausibly be a shot
		local function isAimPoint(x, y)
			local cam = Workspace.CurrentCamera
			if not cam then
				return false
			end
			local vp = cam.ViewportSize
			local dx = x - vp.X / 2
			local dy = y - vp.Y / 2
			return dx * dx + dy * dy <= 160 * 160
		end

		-- Copy of the game's params with extra instances excluded. Returns nil
		-- when the params are an include list (nothing to append to) or cannot
		-- be copied, so callers can fall back instead of guessing.
		local function paramsWith(params, extra)
			if not params or #extra == 0 then
				return params
			end
			-- RaycastParams has no Clone member on this client, and a namecall
			-- on this datatype inside the hook would overwrite the thread's
			-- namecall method that oldNamecall reads. cloneRaycastParams builds
			-- a fresh RaycastParams field by field with no namecall at all.
			local copy = cloneRaycastParams(params)
			if not copy then
				return nil
			end
			local okType, ft = pcall(function()
				return copy.FilterType
			end)
			if okType and ft == Enum.RaycastFilterType.Include then
				return nil
			end
			local okList, existing = pcall(function()
				return copy.FilterDescendantsInstances
			end)
			if not okList or type(existing) ~= "table" then
				return nil
			end
			local list = {}
			for _, inst in ipairs(existing) do
				if typeof(inst) == "Instance" then
					list[#list + 1] = inst
				end
			end
			for _, inst in ipairs(extra) do
				list[#list + 1] = inst
			end
			if not pcall(function()
				copy.FilterDescendantsInstances = list
			end) then
				return nil
			end
			return copy
		end

		-- Vehicle lookup for car systems that do not seat the Humanoid at all.
		-- Scanned once per target and remembered, a GetDescendants sweep on
		-- every shot stutters mobile.
		local learnedVehicle = setmetatable({}, { __mode = "k" })

		-- Bounding sphere of the shooter's car, computed in render (never inside
		-- the namecall hook) so the hook only compares one vector. Model
		-- GetBoundingBox covers the normal case; folders/custom rigs fall back
		-- to a point-cloud AABB over descendant BaseParts.
		local function vehicleBoxOf(veh)
			if not veh then
				return nil
			end
			local okBB, cf, size = pcall(function()
				return veh:GetBoundingBox()
			end)
			if okBB and typeof(cf) == "CFrame" and typeof(size) == "Vector3" then
				local r = size.Magnitude * 0.5
				if r > 0.5 then
					local p = cf.Position
					return { x = p.X, y = p.Y, z = p.Z, r = r }
				end
			end
			local desc = safeCall(veh, "GetDescendants")
			if type(desc) ~= "table" then
				return nil
			end
			local minX, minY, minZ = math.huge, math.huge, math.huge
			local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
			local any = false
			for _, d in ipairs(desc) do
				if safeCall(d, "IsA", "BasePart") then
					local okP, p, s = pcall(function()
						return d.Position, d.Size
					end)
					if okP and typeof(p) == "Vector3" and typeof(s) == "Vector3" then
						local r = s.Magnitude * 0.5
						minX, maxX = math.min(minX, p.X - r), math.max(maxX, p.X + r)
						minY, maxY = math.min(minY, p.Y - r), math.max(maxY, p.Y + r)
						minZ, maxZ = math.min(minZ, p.Z - r), math.max(maxZ, p.Z + r)
						any = true
					end
				end
			end
			if not any then
				return nil
			end
			local cx, cy, cz = (minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5
			local hx, hy, hz = maxX - cx, maxY - cy, maxZ - cz
			local r = math.sqrt(hx * hx + hy * hy + hz * hz)
			return { x = cx, y = cy, z = cz, r = r }
		end

		-- the car the shooter is sitting in is usually not excluded from the
		-- game's params (it excludes the character, not the interior), so a
		-- shot fired from inside a car died on its own roof. Memoised: the
		-- SeatPart walk is not cheap enough for every cast.
		local ownVehicleCache, ownVehicleAt = nil, 0
		local ownVehicleParent, ownVehicleChar = nil, nil
		local function ownVehicle()
			local ch = LocalPlayer.Character
			local hum = ch and ch:FindFirstChildOfClass("Humanoid")
			local seat = nil
			if hum then
				local okS, sp = pcall(function()
					return hum.SeatPart
				end)
				if okS and typeof(sp) == "Instance" then
					seat = sp
				end
			end
			local parent = ch and ch.Parent or nil
			if parent ~= ownVehicleParent or ch ~= ownVehicleChar or seat ~= hookSeatPart then
				-- entering/leaving a seat or reparenting into a vehicle invalidates
				-- the cache immediately; a stale nil rejected the first seated shot
				ownVehicleParent = parent
				ownVehicleChar = ch
				ownVehicleAt = 0
				ownVehicleCache = nil
				hookState.vehBox = nil
			end
			hookSeatPart = seat
			local now = os.clock()
			if now - ownVehicleAt >= 0.5 then
				ownVehicleAt = now
				ownVehicleCache = (ch and vehicleOf(ch, hum)) or nil
				hookState.vehBox = ownVehicleCache and vehicleBoxOf(ownVehicleCache) or nil
			end
			-- seated also when a custom car only parents the character and sets
			-- Humanoid.Sit without ever filling SeatPart
			hookSeated = seat ~= nil or ownVehicleCache ~= nil
			return ownVehicleCache
		end
		-- render calls this once a frame; the hook only reads hookOwnVehicle so it
		-- never runs vehicleOf / FindFirstChildOfClass inside a namecall
		refreshHookVehicle = ownVehicle

		-- A seated target sits behind the car shell, so the redirected ray lands
		-- on the door instead of the player. v29 solved that by excluding the
		-- whole vehicle model, which is what broke things: the game got nil or a
		-- distant hit where its own shot would have returned the car, its fire
		-- loop stopped resetting, and the weapon refused to shoot again after
		-- the first shot. Open one layer at a time instead - only the exact part
		-- the shot is standing on - and always hand back a real result.
		-- The shooter's own car shell can sit between a seated shooter and the
		-- world (third-person camera outside the roof). It gets its own layer
		-- budget so it cannot starve the target vehicle's depth and silently
		-- drop the redirect on the first roof/window part.
		local OWN_PIERCE_BONUS = 3
		local SEATED_PIERCE_BONUS = 6
		-- Own-car shell stays peelable: aborting on it handed every seated shot
		-- back raw, so silent aim stopped redirecting. Ghost shots came from a
		-- Fire rewrite onto a stale/unrelated ray, handled by fireHitMatches.
		local function pierce(self, origin, dir, params, char, vehicle, hum, myVehicle)
			local layers = {}
			local last = nil
			local depth = math.max(1, math.floor(CONFIG.SilentPierceDepth))
			-- fall back to the seat's car (or the character's parent model for a
			-- custom car without SeatPart) when render has not resolved it yet
			if not myVehicle and hookSeated then
				if hookSeatPart then
					myVehicle = safeCall(hookSeatPart, "FindFirstAncestorOfClass", "Model")
					if not myVehicle then
						local p = hookSeatPart.Parent
						if p and p ~= Workspace then
							myVehicle = p
						end
					end
				else
					local ch = LocalPlayer.Character
					local p = ch and ch.Parent
					if p and p ~= Workspace then
						myVehicle = safeCall(p, "IsA", "Model") and p or safeCall(p, "FindFirstAncestorOfClass", "Model")
					end
				end
			end
			local ownDepth = myVehicle and (depth + OWN_PIERCE_BONUS + (hookSeated and SEATED_PIERCE_BONUS or 0)) or 0
			local targetUsed, ownUsed = 0, 0
			-- own-car bulk exclusion: skip the whole shooter shell in one cast
			-- (never when the target rides in the same car, the target stays in
			-- the exclusion-free character; parts list already omits own char)
			if myVehicle and myVehicle ~= vehicle and hookState.ownVeh == myVehicle then
				local op = hookState.ownVehParts
				if type(op) == "table" and #op > 0 then
					local added = 0
					for _, p in ipairs(op) do
						-- the window-first target must stay hittable so the shot
						-- actually breaks the shooter's own glass instead of
						-- skipping it via the bulk exclusion
						if p ~= hookState.windowPart then
							layers[#layers + 1] = p
							added = added + 1
						end
					end
					silentPierced = silentPierced + added
				end
			end
			local maxSteps = depth + ownDepth
			local steps = 0
			while steps < maxSteps do
				steps = steps + 1
				local rp = paramsWith(params, layers)
				if rp == nil and #layers > 0 then
					return last -- cannot copy the params: keep what we got
				end
				local ok, res = pcall(oldNamecall, self, origin, dir, rp)
				if not ok then
					return last
				end
				if not res then
					return last -- never hand a nil where the game had a body
				end
				last = res
				local inst = res.Instance
				if not inst then
					return res
				end
				-- window-first: this shot is aimed at the breakable glass (own or
				-- target car). Return the glass hit untouched so the game's own
				-- break logic runs; never peel past it to the occupant.
				if hookState.windowPart and inst == hookState.windowPart then
					return res
				end
				-- namecall-free checks: the next loop iteration calls oldNamecall
				if char and safeCall(inst, "IsDescendantOf", char) then
					return res -- that is the target, shot lands
				end
				-- own car parts are tested first: a seated shooter's own shell
				-- spends the extra budget, never the target vehicle's depth
				local blocker, ownPart = nil, false
				if myVehicle and safeCall(inst, "IsDescendantOf", myVehicle) then
					blocker, ownPart = inst, true
				elseif hookSeated and hookSeatPart and char then
					-- own car parts not under the resolved model (split/folder rig):
					-- compare the model the blocker belongs to with the seat's car
					local seatModel = safeCall(hookSeatPart, "FindFirstAncestorOfClass", "Model")
					if seatModel and seatModel ~= char and seatModel ~= Workspace then
						local im = safeCall(inst, "FindFirstAncestorOfClass", "Model")
						if im == seatModel and not safeCall(inst, "IsDescendantOf", char) then
							blocker, ownPart = inst, true
						end
					end
				end
				if not blocker and vehicle and safeCall(inst, "IsDescendantOf", vehicle) then
					blocker = inst
				elseif not blocker and char and hum and not vehicle and res.Position and silentPos
					and (res.Position - silentPos).Magnitude <= 24 then
					-- only worth a descendant sweep when the hit is right next to
					-- the target (a car shell), not on some distant wall
					local v = vehicleFromHitSafe(inst, char, hum)
					if v then
						learnedVehicle[char] = v
						vehicle = v
						blocker = inst
					end
				end
				if not blocker then
					return res -- real obstruction, not part of the target's car
				end
				if ownPart then
					if ownUsed >= ownDepth then
						return res
					end
					ownUsed = ownUsed + 1
				else
					if targetUsed >= depth then
						return res
					end
					targetUsed = targetUsed + 1
				end
				layers[#layers + 1] = blocker
				silentPierced = silentPierced + 1
			end
			return last
		end

		local function remoteLabel(obj)
			if not obj then
				return "?"
			end
			local ok, label = pcall(function()
				local p = obj.Parent
				return (p and (p.Name .. ".") or "") .. tostring(obj.Name)
			end)
			return ok and label or "?"
		end

		-- Measured fire remotes (hsshotdump):
		--   shot:   WeaponRemotes.Fire(origin, dir, timestamp, {...})
		--   spam:   WeaponRemotes.Track / .Aim fire 30-60x/s and are not shots
		--   noise:  Remotes.Event("here") from Presence every ~1s
		-- so a bare Remotes child or an `Event` only counts when it fired with
		-- no args (the old probed shape); the arg-carrying Presence ping is not
		-- a fire remote. Shot-ish names still trace renamed remotes.
		local SHOT_REMOTE_WORDS = { "shot", "fire", "shoot", "gun", "weapon", "bullet", "damage" }
		local function isShotRemote(obj, argc, a1, a2)
			if not obj then
				return false
			end
			local ok, yes = pcall(function()
				local n = obj.Name
				local p = obj.Parent
				local pname = p and p.Name or ""
				-- exact measured shot remote
				if n == "Fire" and pname == "WeaponRemotes" then
					return true
				end
				if n == "Event" or n == "WeaponEvent" then
					return argc == 0
				end
				if pname == "Remotes" then
					return argc == 0
				end
				local low = string.lower(n)
				for _, word in ipairs(SHOT_REMOTE_WORDS) do
					if string.find(low, word, 1, true) then
						return true
					end
				end
				if argc == 0 then
					return safeCall(obj, "IsA", "RemoteEvent") == true
						or safeCall(obj, "IsA", "RemoteFunction") == true
				end
				return false
			end)
			return ok and yes
		end

		-- Aim-stream alignment. Aim/Track/AimSync stream the camera aim at 30-60 Hz;
		-- v77 already rewrote Fire to the redirected hit dir, but an unaligned
		-- stream still disagrees with Fire by the whole aim gate - that mismatch
		-- is exactly what the gate exists to hide. We only rewrite once the
		-- stream is PROVEN to carry a direction (dot with Camera.LookVector >= 0.9
		-- on 80% of 15+ samples). Rewriting a position vector would corrupt a
		-- remote whose shape we have not measured.
		local function streamIsDirection()
			return streamState.samples >= 15 and streamState.dirHits >= streamState.samples * 0.8
		end

		-- Follow the silent target at a capped angular rate so the streamed aim
		-- turns like a hand on a stick, not a 180 deg pop in one 16 ms sample.
		local function alignAimStream(v)
			local cam = Workspace.CurrentCamera
			if not cam or silentPos == nil then
				return nil
			end
			local mag = v.Magnitude
			if mag < 0.0001 then
				return nil
			end
			local o = cam.CFrame.Position
			local dx, dy, dz = silentPos.X - o.X, silentPos.Y - o.Y, silentPos.Z - o.Z
			local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
			if dl < 0.01 then
				return nil
			end
			local ux, uy, uz = dx / dl, dy / dl, dz / dl
			local now = os.clock()
			local cur = streamState.aim
			local dt = 0.016
			if cur then
				dt = math.clamp(now - streamState.aimAt, 0.001, 0.1)
			else
				cur = Vector3.new(v.X / mag, v.Y / mag, v.Z / mag)
			end
			streamState.aimAt = now
			local dot = cur.X * ux + cur.Y * uy + cur.Z * uz
			if dot > 1 then
				dot = 1
			elseif dot < -1 then
				dot = -1
			end
			local ang = math.acos(dot)
			local maxStep = math.rad(CONFIG.StreamTurnRate or 900) * dt
			local ax, ay, az
			if ang <= maxStep or ang < 0.0001 then
				ax, ay, az = ux, uy, uz
			else
				local t = maxStep / ang
				ax = cur.X + (ux - cur.X) * t
				ay = cur.Y + (uy - cur.Y) * t
				az = cur.Z + (uz - cur.Z) * t
				local al = math.sqrt(ax * ax + ay * ay + az * az)
				if al < 0.01 then
					-- antipodal: trimmed lerp collapses, take the target directly
					ax, ay, az = ux, uy, uz
				else
					ax, ay, az = ax / al, ay / al, az / al
				end
			end
			streamState.aim = Vector3.new(ax, ay, az)
			return Vector3.new(ax * mag, ay * mag, az * mag)
		end

		local namecallHook = function(self, ...)
			if type(getnamecallmethod) ~= "function" then
				return oldNamecall(self, ...)
			end
			local method = getnamecallmethod()
			-- hookmetamethod(game, "__namecall") intercepts method calls on EVERY
			-- datatype, not just Instances. Forwarding a datatype call such as
			-- RaycastParams:Clone() to oldNamecall (the Instance namecall) throws
			-- "Clone is not a valid member of RaycastParams" in the GAME's own
			-- Hitbox/CameraController raycasts. Resolve the method via __index and
			-- call it as a plain function so the game's datatype calls keep working.
			if typeof(self) ~= "Instance" then
				local okGet, fn = pcall(function()
					return self[method]
				end)
				if okGet and type(fn) == "function" then
					return fn(self, ...)
				end
				return oldNamecall(self, ...)
			end
			-- fromCameraModule() runs debug.info up to 6 levels deep. It used to run
			-- on EVERY namecall in the game; now each branch calls it only for the
			-- methods the camera-collision skip actually applies to (Raycast,
			-- ScreenPointToRay/ViewportPointToRay, FindPartOnRay*). Less per-call
			-- work and a smaller hook footprint during unrelated game calls.
			local cameraCall = false
			if method == "Raycast" or method == "ScreenPointToRay" or method == "ViewportPointToRay"
				or method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRayWithWhitelist" then
				cameraCall = fromCameraModule()
			end
			-- a fire remote marks the shot; the shot-like ray that follows it (or
			-- preceded it, the game fires before raycasting on some weapons)
			-- within the window is the one that gets drawn
			if method == "FireServer" or method == "InvokeServer" then
				local argc = select("#", ...)
				local a1, a2, a3, a4 = ...
				lastFireRemoteName = remoteLabel(self)
				local rewriteDir = nil
				local rewriteArg, rewriteVal = nil, nil
				-- measured Hoodside remotes: Fire(origin, dir, ts, {...}) is the shot;
				-- Aim / Track / AimSync stream aim at 30-60 Hz and are sampled for F8
				local okLeaf, leaf = pcall(function()
					return self.Name
				end)
				local pname = ""
				if okLeaf then
					local pp = self.Parent
					if pp then
						pname = pp.Name or ""
					end
				end
				local camNow = Workspace.CurrentCamera
				if okLeaf and leaf == "Fire" and pname == "WeaponRemotes" then
					local fd = (typeof(a2) == "Vector3" and a2.Magnitude > 0.0001) and a2 or nil
					if hookSeated then
						seatedDiag.fires = seatedDiag.fires + 1
					end
					shotTelemetry.fireAt = os.clock()
					shotTelemetry.fireArgc = argc
					shotTelemetry.fireA4 = fmtShort(a4, 0)
					shotTelemetry.fireRewritten = false
					local dCam = (fd and camNow) and dotUnit(fd, camNow.CFrame.LookVector) or nil
					shotTelemetry.fireAimDot = dCam and string.format("%.3f", dCam) or "n/a"
					local sdir = (fd and silentPos and typeof(a1) == "Vector3") and (silentPos - a1) or nil
					local dSil = sdir and dotUnit(fd, sdir) or nil
					shotTelemetry.fireSilentDot = dSil and string.format("%.3f", dSil) or "n/a"
					local dStream = (fd and shotTelemetry.aimVecRaw) and dotUnit(fd, shotTelemetry.aimVecRaw) or nil
					shotTelemetry.fireAimStreamDot = dStream and string.format("%.3f", dStream) or "n/a"
					-- Align the outgoing Fire direction with the redirected hit. The game
					-- builds Fire from its own (camera) aim dir, so without this a silent
					-- shot goes to the server aimed away from the victim while the hit info
					-- says otherwise; with it, dir + hit agree and stay within the aim gate.
					-- Drop stale candidates, then pick the best origin match in the
					-- ring. A single-slot version was overwritten by ambient per-frame
					-- shot-like rays before the real trigger Fire arrived, so the Fire
					-- direction could stay on the camera aim while the hit claim
					-- pointed at the target (the exact mismatch the rewrite exists
					-- to prevent).
					local sh = nil
					if #recentSilentHits > 0 then
						local nowT = os.clock()
						for i = #recentSilentHits, 1, -1 do
							if nowT - recentSilentHits[i].at > 0.35 then
								table.remove(recentSilentHits, i)
							end
						end
						if typeof(a1) == "Vector3" and typeof(a2) == "Vector3" and a2.Magnitude > 0.0001 then
							local bestOd = math.huge
							for i = #recentSilentHits, 1, -1 do
								local cand = recentSilentHits[i]
								local age = nowT - cand.at
								local od = (a1 - cand.origin).Magnitude
								-- on foot Fire carries the exact ray origin. Seated it can
								-- carry a car muzzle/seat part, so accept only the
								-- recorded origin or a point on/inside the shooter's own
								-- vehicle model, and only when the redirect is fresh;
								-- never any Fire within 60 studs. The matched candidate
								-- is consumed once below.
								local okOrigin
								if hookSeated then
									if age <= 0.15 then
										okOrigin = (od <= 0.25 or pointInOwnVehicle(a1)) and fireHitMatches(a4, cand.hit)
									end
								else
									-- on foot too: an ambient shot-like redirected ray that
									-- landed in the ring between the shot Raycast and Fire has
									-- the same camera origin, so only trust a candidate whose
									-- hit matches the Fire's own arg[4] hit claim when present
									okOrigin = (od <= 0.25 or (od <= 1.5 and age <= 0.05)) and fireHitMatches(a4, cand.hit)
								end
								if okOrigin then
									local toHit = cand.hit - a1
									-- Seated Fire is always rewritten toward the hit:
									-- the game builds its shot dir from the car rig,
									-- not the shoulder camera the player sees, so the
									-- raw Fire dir is not a valid reference to check.
									local okDir = toHit.Magnitude > 0.05
									if okDir and od < bestOd then
										bestOd, sh = od, cand
									end
								end
							end
						end
					end
					if sh then
						for i = #recentSilentHits, 1, -1 do
							if recentSilentHits[i] == sh then
								table.remove(recentSilentHits, i)
								break
							end
						end
						local toHit = sh.hit - a1
						rewriteDir = toHit.Unit * a2.Magnitude
						silentFireRewrites = silentFireRewrites + 1
						shotTelemetry.fireRewritten = true
						if sh.glass then
							hookState.windowHits = (hookState.windowHits or 0) + 1
						end
						if hookSeated then
							seatedDiag.rewrites = seatedDiag.rewrites + 1
						end
					end
				elseif okLeaf and (leaf == "Aim" or leaf == "Track" or leaf == "AimSync") and pname == "WeaponRemotes" then
					-- Pick the direction-like arg: a unit vector (0.85-1.15 mag)
					-- with the highest dot against Camera.LookVector. The old code
					-- always sampled the first Vector3, which on Track is a position
					-- vector while arg2 looks like a direction; that made
					-- streamAlign: armed=false and fireDir.AimStream meaningless.
					local v, vIdx = nil, 0
					local bestUnit, bestDot = false, -2
					local function consider(arg, idx)
						if typeof(arg) ~= "Vector3" then
							return
						end
						local m = arg.Magnitude
						local unitish = m >= 0.85 and m <= 1.15
						local dv = (camNow and dotUnit(arg, camNow.CFrame.LookVector)) or -2
						if v == nil or (unitish and not bestUnit) or (unitish == bestUnit and dv > bestDot) then
							v, vIdx, bestUnit, bestDot = arg, idx, unitish, dv
						end
					end
					consider(a1, 1)
					consider(a2, 2)
					consider(a3, 3)
					shotTelemetry.aimRemote = leaf
					shotTelemetry.aimAt = os.clock()
					shotTelemetry.aimArgc = argc
					shotTelemetry.aimArgIdx = vIdx
					shotTelemetry.aimVecRaw = v
					shotTelemetry.aimVec = v and fmtShort(v, 0) or "none"
					local dCam = (v and camNow) and dotUnit(v, camNow.CFrame.LookVector) or nil
					shotTelemetry.aimVecDotCam = dCam and string.format("%.3f", dCam) or "n/a"
					shotTelemetry.aimSample = fmtShort(a1, 0) .. " | " .. fmtShort(a2, 0) .. " | " .. fmtShort(a3, 0)
					if v and camNow then
						-- prove the shape before trusting it: a camera-direction
						-- stream tracks Camera.LookVector every sample
						local dv = dotUnit(v, camNow.CFrame.LookVector)
						streamState.samples = streamState.samples + 1
						if dv and dv >= 0.9 then
							streamState.dirHits = streamState.dirHits + 1
						end
						if CONFIG.AimStreamAlign and streamIsDirection() then
							local aligned = alignAimStream(v)
							if aligned and vIdx > 0 then
								rewriteArg, rewriteVal = vIdx, aligned
								streamState.rewrites = streamState.rewrites + 1
							end
						end
					end
				end
				if isShotRemote(self, argc, a1, a2) then
					lastShotRemoteName = lastFireRemoteName
					lastFireAt = os.clock()
					local matched = false
					if typeof(a1) == "Vector3" and typeof(a2) == "Vector3" then
						matched = commitShotMatch(a1, a2)
					end
					-- one fire remote -> at most one tracer. Exact pair first;
					-- only an unmatched remote arms the loose window fallback.
					if matched then
						lastFireConsumed = true
					else
						lastFireConsumed = commitShotIfFresh()
					end
				end
				if rewriteDir or rewriteArg then
					local packed = table.pack(...)
					if rewriteDir then
						packed[2] = rewriteDir
					end
					if rewriteArg and rewriteVal then
						packed[rewriteArg] = rewriteVal
					end
					return oldNamecall(self, table.unpack(packed, 1, packed.n))
				end
			end
			if silentPos == nil then
				if hookSeated and method == "Raycast" and self == Workspace and not internalRay and not cameraCall then
					local o0, d0 = ...
					if typeof(o0) == "Vector3" and typeof(d0) == "Vector3" then
						seatedDiag.rays = seatedDiag.rays + 1
						seatedDiag.ray = string.format("%.1f,%.1f,%.1f L%.0f", o0.X, o0.Y, o0.Z, d0.Magnitude)
						if looksLikeShot(o0, d0) then
							seatedDiag.reason = "no-target"
						end
					end
				end
				-- no silent target (or fully enclosed car): still trace real shots when debugging
				if CONFIG.DebugShots and not cameraCall and method == "Raycast" and self == Workspace and not internalRay then
					local origin, dir = ...
					if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and looksLikeShot(origin, dir) then
						if silentCarSkip then
							silentSkipped = silentSkipped + 1
						end
						-- forward the exact varargs: rebuilding them can break some bindings
						local res = oldNamecall(self, ...)
						if res then
							bufferShot(origin, dir, res.Position, res.Instance)
							commitRayIfPendingFire()
						end
						return res
					end
				end
				return oldNamecall(self, ...)
			end

			if method == "ScreenPointToRay" or method == "ViewportPointToRay" then
				local cam = Workspace.CurrentCamera
				if cam and self == cam and not cameraCall then
					local x, y = ...
					if type(x) == "number" and type(y) == "number" and isAimPoint(x, y) then
						local o, d = rayTo()
						if o then
							return Ray.new(o, d)
						end
					end
				end
			elseif method == "GetMouseLocation" then
				if CONFIG.SpoofMouseLocation and self == UserInputService and silentScreen and not internalRef then
					return silentScreen
				end
			elseif method == "Raycast" then
				if self == Workspace and not internalRay and not cameraCall then
					local origin, dir, params = ...
					if hookSeated and typeof(origin) == "Vector3" and typeof(dir) == "Vector3" then
						seatedDiag.rays = seatedDiag.rays + 1
						seatedDiag.ray = string.format("%.1f,%.1f,%.1f L%.0f", origin.X, origin.Y, origin.Z, dir.Magnitude)
					end
					local probeParams = paramsExcludeOwnVehicle(params, origin, dir)
					if probeParams then
						seatedDiag.probes = seatedDiag.probes + 1
						seatedDiag.reason = "probe"
					end
					if not probeParams and typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and looksLikeShot(origin, dir) then
						if hookSeated then
							seatedDiag.shots = seatedDiag.shots + 1
						end
						local aim, viaCamGate = silentAimPoint(origin, dir)
						local nd = aim and (aim - origin) or nil
						if nd and nd.Magnitude > 0.01 then
							local vehicle = silentVehicle or (silentChar and learnedVehicle[silentChar]) or nil
							local res = pierce(self, origin, nd, params, silentChar, vehicle, silentHum, hookOwnVehicle)
							if res == nil then
								-- the redirected shot found nothing the game can use
								-- (sky, no shell to pierce): hand its own shot back
								-- untouched so the fire loop never wedges on a nil
								local own = oldNamecall(self, ...)
								if CONFIG.DebugShots and own then
									bufferShot(origin, dir, own.Position, own.Instance)
									commitRayIfPendingFire()
								end
								if hookSeated then
									seatedDiag.reason = "pierce-nil"
								end
								return own
							end
							if hookSeated then
								seatedDiag.redirects = seatedDiag.redirects + 1
							end
							silentShots = silentShots + 1
							local inst = res.Instance
							if inst and silentChar and safeCall(inst, "IsDescendantOf", silentChar) then
								silentHits = silentHits + 1
								local hitNow = os.clock()
								recentSilentHits[#recentSilentHits + 1] = { origin = origin, hit = res.Position, at = hitNow, camGate = viaCamGate == true, char = silentChar }
								if #recentSilentHits > 8 then
									table.remove(recentSilentHits, 1)
								end
								if hookSeated then
									seatedDiag.hits = seatedDiag.hits + 1
									seatedDiag.reason = "hit"
									seatedDiag.detail = tostring(inst.Name)
								end
							elseif inst and hookState.windowPart and inst == hookState.windowPart then
								-- window-first target: the redirect is aimed at the
								-- breakable glass, so Fire must be rewritten toward
								-- the glass too. Not counted as a body hit; the
								-- Fire rewrite increments hookState.windowHits.
								local hitNow = os.clock()
								recentSilentHits[#recentSilentHits + 1] = { origin = origin, hit = res.Position, at = hitNow, glass = true, char = silentChar }
								if #recentSilentHits > 8 then
									table.remove(recentSilentHits, 1)
								end
								-- count every redirected shot into the glass so a window that
								-- never breaks is blacklisted even when Fire is not seen
								hookState.windowHits = (hookState.windowHits or 0) + 1
								if hookSeated then
									seatedDiag.reason = "glass"
									seatedDiag.detail = tostring(inst.Name)
								end
							elseif hookSeated then
								seatedDiag.reason = "blocker"
								seatedDiag.detail = inst and tostring(inst.Name) or "nil"
							end
							if CONFIG.DebugShots then
								bufferShot(origin, dir, res.Position, inst)
								commitRayIfPendingFire()
							end
							return res
						end
					end
				end
			elseif method == "FindPartOnRay"
				or method == "FindPartOnRayWithIgnoreList"
				or method == "FindPartOnRayWithWhitelist" then
				if not internalRay and not cameraCall then
					local ray = ...
					if typeof(ray) == "Ray" and looksLikeShot(ray.Origin, ray.Direction) then
						local aim = silentAimPoint(ray.Origin, ray.Direction)
						local nd = aim and (aim - ray.Origin) or nil
						if nd and nd.Magnitude > 0.01 then
							return oldNamecall(self, Ray.new(ray.Origin, nd), select(2, ...))
						end
					end
				end
			end

			return oldNamecall(self, ...)
		end

		local indexHook = function(self, key)
			if silentPos == nil or self ~= mouse then
				return savedIndex(self, key)
			end
			local o, d = rayTo()
			if not o then
				return savedIndex(self, key)
			end
			if key == "Hit" then
				return CFrame.lookAt(silentPos, silentPos + d.Unit)
			elseif key == "Target" then
				return silentPart
			elseif key == "UnitRay" then
				return Ray.new(o, d)
			elseif key == "Origin" then
				return CFrame.lookAt(o, silentPos)
			elseif key == "X" and silentScreen then
				return silentScreen.X
			elseif key == "Y" and silentScreen then
				return silentScreen.Y
			end
			return savedIndex(self, key)
		end

		local namecallInstalled = false
		local indexInstalled = false
		local indexWrapped = wrap(indexHook)
		-- __namecall carries the silent-aim shot logic, so it only lives while
		-- SilentAim is on. Earlier versions installed it at load and left it
		-- wrapped for the whole session even with SilentAim off - an always-on
		-- metatable tamper a client-side scan could see at any moment.
		local oldNamecallBase = oldNamecall
		local namecallWrapped = type(oldNamecall) == "function" and wrap(namecallHook) or nil
		local function installNamecall()
			if namecallInstalled or not oldNamecallBase or not namecallWrapped then
				return
			end
			if type(hookmetamethod) == "function" then
				local ok, prev = pcall(hookmetamethod, game, "__namecall", namecallWrapped)
				if ok and type(prev) == "function" then
					oldNamecall = prev
					namecallInstalled = true
				end
			end
			if not namecallInstalled and mt then
				local ok = pcall(function()
					setreadonly(mt, false)
					mt.__namecall = namecallWrapped
					setreadonly(mt, true)
				end)
				if ok then
					oldNamecall = oldNamecallBase
					namecallInstalled = true
				end
			end
			hookState.namecall = namecallInstalled
		end
		local function removeNamecall()
			if not namecallInstalled then
				return
			end
			if mt then
				pcall(function()
					setreadonly(mt, false)
					mt.__namecall = oldNamecall
					setreadonly(mt, true)
				end)
			end
			namecallInstalled = false
			oldNamecall = oldNamecallBase
			hookState.namecall = false
		end

		-- property reads are the hot path, so the mouse hook only lives while silent aim is on
		setMouseHook = function(on)
			if on then
				installNamecall()
			else
				removeNamecall()
			end
			if type(savedIndex) ~= "function" then
				return
			end
			if on and not indexInstalled then
				if type(hookmetamethod) == "function" then
					local ok, prev = pcall(hookmetamethod, game, "__index", indexWrapped)
					if ok and type(prev) == "function" then
						savedIndex = prev
						indexInstalled = true
						hookState.mouse = true
						return
					end
				end
				if mt then
					local ok = pcall(function()
						setreadonly(mt, false)
						mt.__index = indexWrapped
						setreadonly(mt, true)
					end)
					if ok then
						indexInstalled = true
						hookState.mouse = true
					end
				end
			elseif not on and indexInstalled then
				if mt then
					pcall(function()
						setreadonly(mt, false)
						mt.__index = savedIndex
						setreadonly(mt, true)
					end)
				end
				indexInstalled = false
				hookState.mouse = false
			end
		end

		restoreHooks = function()
			silentPos = nil
			silentPart = nil
			silentChar = nil
			silentHum = nil
			silentVehicle = nil
			setMouseHook(false)
		end
		end
		installHooks()
	end
end

---------------------------------------------------------------------------
-- teardown
---------------------------------------------------------------------------
unload = function()
	if not getgenv().hsaim_loaded then
		return
	end
	getgenv().hsaim_loaded = nil

	saveConfig()
	clearShotDebug()
	restoreHooks()
	pcall(unloadNameSpoof)

	aiming = false
	toggled = false
	locked = nil
	aimCFrame = nil
	smoothPos = nil
	lastTargetPart = nil
	bindPending = nil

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
	if preRenderConn then
		preRenderConn:Disconnect()
		preRenderConn = nil
	end
	for _, conn in ipairs(menuConns) do
		conn:Disconnect()
	end
	menuConns = {}
	for _, conn in ipairs(srvConns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	srvConns = {}

	clearEsp()
	if espRoot then
		espRoot:Destroy()
		espRoot = nil
	end

	if drawGui then
		drawGui:Destroy()
		drawGui = nil
		ring = nil
		ringStroke = nil
		hookState.gateRing = nil
		hookState.gateStroke = nil
		hookState.gateCorner = nil
		hudGui = nil
	end
	if menuSG then
		menuSG:Destroy()
		menuSG = nil
		menuMain = nil
	end
	if debugGui then
		debugGui:Destroy()
		debugGui = nil
		debugLabel = nil
	end
end

getgenv().hsaim_unload = unload

-- Pull the newest file and run it in this same session. Two rules learned the
-- hard way on mobile: fetch BEFORE unloading (a dead fetch used to leave the
-- game with no menu and no script), and try every HTTP entry point the
-- executor might have, because game:HttpGet can simply never return.
local SELF_URL = "https://raw.githubusercontent.com/PersonalQB/voidhide/main/hsaim.lua"

local function pickRequest()
	if type(request) == "function" then
		return request
	end
	if type(http_request) == "function" then
		return http_request
	end
	if type(syn) == "table" and syn and type(syn.request) == "function" then
		return syn.request
	end
	if type(http) == "table" and http and type(http.request) == "function" then
		return http.request
	end
	return nil
end

local function fetchSource(url)
	local attempts = {
		function()
			return game:HttpGet(url, true)
		end,
		function()
			return game:HttpGet(url)
		end,
	}
	local req = pickRequest()
	if req then
		table.insert(attempts, function()
			local r = req({ Url = url, Method = "GET" })
			if type(r) == "table" then
				return r.Body or r.body or r.ResponseBody
			end
			return r
		end)
	end
	for _, fn in ipairs(attempts) do
		local ok, src = pcall(fn)
		if ok and type(src) == "string" and #src > 200 then
			return src
		end
	end
	return nil
end

getgenv().hsaim_reload = function(url)
	url = url or SELF_URL
	if getgenv().hsaim_reloading then
		return "busy"
	end
	getgenv().hsaim_reloading = true

	local function stop()
		getgenv().hsaim_reloading = nil
	end

	local stamp = tostring(os.time()) .. tostring(math.random(1000, 9999))
	local fetchURL = url .. (url:find("?") and "&" or "?") .. "t=" .. stamp

	local finished = false
	task.delay(9, function()
		if not finished then
			stop()
		end
	end)

	local src = fetchSource(fetchURL)
	finished = true
	if not src then
		stop()
		return "fetch failed"
	end

	local fn, err = loadstring(src)
	if not fn then
		stop()
		return "bad source"
	end

	unload()
	task.wait(0.1)
	local ran = pcall(fn)
	if not ran then
		stop()
		return "run failed"
	end
	stop()
	return "ok"
end
getgenv().hsaim_url = SELF_URL

---------------------------------------------------------------------------
-- start
---------------------------------------------------------------------------
local bindPriority = Enum.RenderPriority.Camera.Value + 1
do
	local ok, last = pcall(function()
		return Enum.RenderPriority.Last.Value
	end)
	if ok and type(last) == "number" then
		bindPriority = last
	end
end

boundOK = pcall(function()
	RunService:BindToRenderStep(RENDER_BIND, bindPriority, render)
end)

if not boundOK then
	renderConn = RunService.RenderStepped:Connect(render)
end

-- second write right before the frame is drawn, in case the game's weapon
-- camera pokes Camera.CFrame after our render step
pcall(function()
	preRenderConn = RunService.PreRender:Connect(function()
		-- only rewrite when aimCamera actually owns the camera this frame; never
		-- pin Camera.CFrame while idle, mouse-driven, or with the cursor free
		if not aiming or not cameraOwned or not aimCFrame then
			return
		end
		local cam = Workspace.CurrentCamera
		if cam then
			cam.CFrame = aimCFrame
		end
	end)
end)

print("[hsaim] v107 loaded")
