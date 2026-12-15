-- hsprobe.lua
-- runtime shot-path probe. does not decompile anything: it wraps __namecall and
-- watches which ray/mouse/remote methods the game calls while you shoot.
-- panel counts every call; "copy" produces a report with counts + samples.
-- load, play a round, shoot a few times, tap copy, paste.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

if getgenv().hsprobe_loaded then
	warn("[hsprobe] already loaded")
	return
end
getgenv().hsprobe_loaded = true

local CONFIG = {
	-- methods worth counting; extend if the report shows nothing useful
	Watch = {
		Raycast = true,
		ScreenPointToRay = true,
		ViewportPointToRay = true,
		GetMouseLocation = true,
		FindPartOnRay = true,
		FindPartOnRayWithIgnoreList = true,
		FindPartOnRayWithWhitelist = true,
		GetPartBoundsInBox = true,
		GetPartBoundsInRadius = true,
		FireServer = true,
		InvokeServer = true,
	},
	MaxSamples = 6, -- arg samples kept per method
	MaxRemotes = 40, -- distinct remotes tracked
	Round = 2, -- decimals for numbers in samples
}

local LocalPlayer = Players.LocalPlayer

local function isFn(v)
	return type(v) == "function"
end

local function copyText(txt)
	local fns = {}
	local function add(fn)
		if isFn(fn) then
			table.insert(fns, fn)
		end
	end
	local okEnv, env = pcall(getfenv)
	if okEnv and env then
		add(rawget(env, "setclipboard"))
		add(rawget(env, "toclipboard"))
		add(rawget(env, "writeclipboard"))
	end
	add(setclipboard)
	add(toclipboard)
	add(writeclipboard)
	for _, fn in ipairs(fns) do
		if pcall(fn, txt) then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------------
-- counters
------------------------------------------------------------------------------
local counts = {} -- key -> n
local samples = {} -- key -> { string, ... }
local order = {} -- keys in first-seen order

local function round(n)
	local m = 10 ^ CONFIG.Round
	return math.floor(n * m + 0.5) / m
end

local function fmtValue(v)
	local t = typeof and typeof(v) or type(v)
	if t == "Vector3" then
		return string.format("V3(%.1f, %.1f, %.1f)", v.X, v.Y, v.Z)
	elseif t == "Vector2" then
		return string.format("V2(%.1f, %.1f)", v.X, v.Y)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CF(%0.1f, %.1f, %.1f)", p.X, p.Y, p.Z)
	elseif t == "number" then
		return tostring(round(v))
	elseif t == "Instance" then
		local ok, n = pcall(function()
			return v:GetFullName()
		end)
		return ok and n or v.ClassName
	elseif t == "Ray" then
		return "Ray(origin=" .. fmtValue(v.Origin) .. " dir=" .. fmtValue(v.Direction) .. ")"
	elseif t == "string" then
		return #v > 40 and (v:sub(1, 40) .. "...") or v
	elseif t == "table" then
		local parts = {}
		for i = 1, math.min(#v, 4) do
			table.insert(parts, fmtValue(v[i]))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(v)
end

local function record(key, args)
	if counts[key] == nil then
		counts[key] = 0
		samples[key] = {}
		table.insert(order, key)
	end
	counts[key] = counts[key] + 1
	local list = samples[key]
	if #list < CONFIG.MaxSamples and args then
		local parts = {}
		for i = 1, math.min(#args, 6) do
			table.insert(parts, fmtValue(args[i]))
		end
		table.insert(list, table.concat(parts, ", "))
	end
end

local remotes = {} -- path -> n, capped
local remoteOrder = {}
local remoteDropped = 0

local function recordRemote(name, args)
	if remotes[name] == nil then
		if #remoteOrder >= CONFIG.MaxRemotes then
			remoteDropped = remoteDropped + 1
			return
		end
		remotes[name] = 0
		table.insert(remoteOrder, name)
	end
	remotes[name] = remotes[name] + 1
	local key = "remote:" .. name
	if counts[key] == nil then
		counts[key] = 0
		samples[key] = {}
		table.insert(order, key)
	end
	counts[key] = counts[key] + 1
	if #samples[key] < CONFIG.MaxSamples then
		local parts = {}
		for i = 1, math.min(#args, 6) do
			table.insert(parts, fmtValue(args[i]))
		end
		table.insert(samples[key], table.concat(parts, ", "))
	end
end

------------------------------------------------------------------------------
-- hooks
------------------------------------------------------------------------------
local mt
local originalNamecall

local function safePath(inst)
	local ok, n = pcall(function()
		return inst:GetFullName()
	end)
	return ok and n or (inst.ClassName .. "?")
end

local function installHooks()
	-- __namecall is the only door that sees engine method calls, so require it
	if not (isFn(getrawmetatable) and isFn(setreadonly) and isFn(getnamecallmethod)) then
		return false
	end
	local ok, raw = pcall(getrawmetatable, game)
	if not ok or not raw then
		return false
	end
	local okOrig, orig = pcall(function()
		return raw.__namecall
	end)
	if not okOrig or not orig then
		return false
	end
	mt = raw
	originalNamecall = orig
	local wrap = isFn(newcclosure) and newcclosure or function(f)
		return f
	end
	setreadonly(mt, false)
	mt.__namecall = wrap(function(self, ...)
		local name = getnamecallmethod()
		if name and CONFIG.Watch[name] then
			local args = { ... }
			if name == "FireServer" or name == "InvokeServer" then
				if typeof(self) == "Instance" and (self:IsA("RemoteEvent") or self:IsA("RemoteFunction")) then
					recordRemote(safePath(self), args)
				end
			elseif name == "Raycast" then
				record(name, args)
				-- ground/stair checks point almost straight down; shots do not
				local dir = args[2]
				if typeof(dir) == "Vector3" and math.abs(dir.Unit.Y) < 0.9 then
					record("Raycast(aim-ish)", args)
				end
			else
				record(name, args)
			end
		end
		return originalNamecall(self, ...)
	end)
	setreadonly(mt, true)
	return true
end

------------------------------------------------------------------------------
-- gui
------------------------------------------------------------------------------
local BG = Color3.fromRGB(18, 18, 22)
local TEXT = Color3.fromRGB(228, 228, 232)
local ACCENT = Color3.fromRGB(120, 190, 255)
local DIM = Color3.fromRGB(150, 150, 160)

local function make(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local sg
local statusLabel
local bodyLabel

local function buildUi()
	local dest = game:GetService("CoreGui")
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and hui then
		dest = hui
	end
	ok = pcall(function()
		sg = Instance.new("ScreenGui")
		sg.Name = "hsprobe"
		sg.ResetOnSpawn = false
		sg.DisplayOrder = 340
		sg.Parent = dest
	end)
	if not ok or not sg then
		sg = Instance.new("ScreenGui")
		sg.Name = "hsprobe"
		sg.ResetOnSpawn = false
		sg.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	local root = make("Frame", {
		Size = UDim2.new(0, 330, 0, 220),
		Position = UDim2.new(0, 8, 0, 60),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Active = false, -- never steal focus from the game's key handling
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, root)
	make("UIStroke", { Color = Color3.fromRGB(48, 48, 56), Thickness = 1 }, root)

	local bar = make("Frame", {
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundColor3 = Color3.fromRGB(26, 26, 32),
		BorderSizePixel = 0,
	}, root)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, bar)

	statusLabel = make("TextLabel", {
		Size = UDim2.new(1, -140, 1, 0),
		Position = UDim2.fromOffset(8, 0),
		BackgroundTransparency = 1,
		Text = "hsprobe: shoot a few times",
		TextColor3 = ACCENT,
		TextSize = 11,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, bar)

	local copyBtn = make("TextButton", {
		Size = UDim2.new(0, 60, 0, 20),
		Position = UDim2.new(1, -68, 0, 3),
		BackgroundColor3 = Color3.fromRGB(40, 70, 100),
		BorderSizePixel = 0,
		Text = "copy",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, copyBtn)

	local closeBtn = make("TextButton", {
		Size = UDim2.new(0, 60, 0, 20),
		Position = UDim2.new(1, -132, 0, 3),
		BackgroundColor3 = Color3.fromRGB(60, 40, 40),
		BorderSizePixel = 0,
		Text = "close",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, closeBtn)

	bodyLabel = make("TextLabel", {
		Size = UDim2.new(1, -12, 1, -34),
		Position = UDim2.fromOffset(6, 30),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = Color3.fromRGB(214, 214, 220),
		TextSize = 10,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
	}, root)

	closeBtn.MouseButton1Click:Connect(function()
		sg.Enabled = false
	end)	copyBtn.MouseButton1Click:Connect(function()
		local report = getgenv().hsprobe_report and getgenv().hsprobe_report() or ""
		if report ~= "" and copyText(report) then
			statusLabel.Text = string.format("copied %d chars", #report)
		else
			statusLabel.Text = "copy failed - screenshot instead"
		end
	end)
end

------------------------------------------------------------------------------
-- report
------------------------------------------------------------------------------
local function buildReport()
	local out = { "hsprobe report" }
	table.insert(out, string.format("watched: %d methods, %d distinct remotes", #order, #remoteOrder))
	for _, key in ipairs(order) do
		local n = counts[key] or 0
		if key:sub(1, 7) ~= "remote:" then
			table.insert(out, string.format("== %s  x%d", key, n))
			for _, s in ipairs(samples[key] or {}) do
				table.insert(out, "   " .. s)
			end
		end
	end
	if #remoteOrder > 0 then
		table.insert(out, "")
		table.insert(out, "== remotes fired (path xcount)")
		for _, path in ipairs(remoteOrder) do
			table.insert(out, string.format("   %s x%d", path, remotes[path]))
			local key = "remote:" .. path
			for _, s in ipairs(samples[key] or {}) do
				table.insert(out, "      " .. s)
			end
		end
		if remoteDropped > 0 then
			table.insert(out, string.format("   (%d more remotes over cap)", remoteDropped))
		end
	end
	return table.concat(out, "\n")
end
getgenv().hsprobe_report = buildReport

local function refresh()
	local lines = {}
	local shown = 0
	for _, key in ipairs(order) do
		if key:sub(1, 7) ~= "remote:" then
			table.insert(lines, string.format("%s  x%d", key, counts[key] or 0))
			shown = shown + 1
			if shown >= 12 then
				break
			end
		end
	end
	if #lines == 0 then
		lines = { "no watched calls yet - fire your gun" }
	end
	if bodyLabel then
		bodyLabel.Text = table.concat(lines, "\n")
	end
	if statusLabel and statusLabel.Text:find("hsprobe:") then
		statusLabel.Text = string.format("hsprobe: %d remotes seen", #remoteOrder)
	end
end

------------------------------------------------------------------------------
-- lifecycle
------------------------------------------------------------------------------
local conns = {}
local function addConn(c)
	table.insert(conns, c)
	return c
end

local function unload()
	if not getgenv().hsprobe_loaded then
		return
	end
	getgenv().hsprobe_loaded = nil
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	conns = {}
	if mt and originalNamecall then
		pcall(function()
			setreadonly(mt, false)
			mt.__namecall = originalNamecall
			setreadonly(mt, true)
		end)
	end
	if sg then
		sg:Destroy()
		sg = nil
	end
	print("[hsprobe] unloaded")
end
getgenv().hsprobe_unload = unload
getgenv().hsprobe_open = function()
	if sg then
		sg.Enabled = not sg.Enabled
	end
end

buildUi()

local hooked = installHooks()

addConn(UserInputService.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.End then
		unload()
	end
end))

task.spawn(function()
	while getgenv().hsprobe_loaded do
		pcall(refresh)
		task.wait(1)
	end
end)

print("[hsprobe] loaded - hooks=" .. tostring(hooked) .. ", END unload, tap copy when done")
if not hooked then
	print("[hsprobe] namecall hook failed; this probe needs hookmetamethod + getrawmetatable")
end
