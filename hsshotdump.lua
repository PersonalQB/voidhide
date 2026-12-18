-- hsshotdump.lua
-- timeline recorder for the shot path. this is not a counter probe: every
-- shot-shaped Raycast and every remote fire is written in call order with a
-- timestamp, so the real signature (which ray, which remote, which order, what
-- args, which script) can be read instead of guessed.
--
-- use: load with Silent Aim OFF, tap a mark button, fire a few shots of that
-- kind, tap the next mark, shoot, then tap copy and paste the report.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

if getgenv().hsshotdump_loaded then
	warn("[hsshotdump] already loaded")
	return
end
getgenv().hsshotdump_loaded = true

local MAX_EVENTS = 320 -- ring size; oldest dropped first
local MAX_ARGS = 4 -- args shown per remote fire
local MAX_PATH_UP = 5 -- parent hops in instance paths
local RAY_SHOT_UNIT_Y = 0.95 -- |unit.Y| below this counts as shot-shaped
local RAY_NEAR_CAMERA = 15 -- studs; rays born near the camera count as shot-shaped too
local RAY_FIRE_WINDOW = 0.45 -- a shot-shaped ray is kept only this close to a remote fire
local RAY_PRE_BUF = 48 -- shot-shaped rays held briefly until a fire arrives
local STACK_DEPTH = 7

local LocalPlayer = Players.LocalPlayer

------------------------------------------------------------------------------
-- formatting (no namecall inside the hook: every helper below uses plain
-- functions and property reads, never obj:Method(), so oldNamecall is safe)
------------------------------------------------------------------------------
local function parentOf(inst)
	local ok, p = pcall(function()
		return inst.Parent
	end)
	if ok then
		return p
	end
	return nil
end

local function pathOf(inst, up)
	if typeof(inst) ~= "Instance" then
		return tostring(inst)
	end
	local okName, name = pcall(function()
		return inst.Name
	end)
	local parts = { okName and tostring(name) or "?" }
	local cur = inst
	local hops = up or MAX_PATH_UP
	for _ = 1, hops do
		local p = parentOf(cur)
		if p == nil then
			break
		end
		cur = p
		local ok, n = pcall(function()
			return cur.Name
		end)
		table.insert(parts, 1, ok and tostring(n) or "?")
	end
	return table.concat(parts, ".")
end

local function fmtArg(v)
	local t = typeof(v)
	if t == "Vector3" then
		return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
	elseif t == "Vector2" then
		return string.format("V2(%.1f,%.1f)", v.X, v.Y)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
	elseif t == "Instance" then
		return pathOf(v, 3)
	elseif t == "number" then
		return string.format("%.3f", v)
	elseif t == "string" then
		if #v > 32 then
			return string.format("%q..(%d)", string.sub(v, 1, 32), #v)
		end
		return string.format("%q", v)
	elseif t == "boolean" or t == "nil" then
		return tostring(v)
	elseif t == "table" then
		return "{...}"
	end
	return tostring(v)
end

local function stackOf(depth)
	local out = {}
	for lvl = 3, depth or STACK_DEPTH do
		local okS, src = pcall(debug.info, lvl, "s")
		if okS and type(src) == "string" and src ~= "" and not string.find(src, "hsshotdump", 1, true) then
			local okL, line = pcall(debug.info, lvl, "l")
			out[#out + 1] = src .. ":" .. tostring(okL and line or "?")
			if #out >= 3 then
				break
			end
		end
	end
	return out
end

local function paramsText(params)
	if typeof(params) ~= "RaycastParams" then
		return "params=none"
	end
	local okT, ft = pcall(function()
		return params.FilterType
	end)
	local okD, list = pcall(function()
		return params.FilterDescendantsInstances
	end)
	local n = 0
	if okD and type(list) == "table" then
		n = #list
	end
	return string.format("params=%s:%d", tostring(okT and ft or "?"), n)
end

------------------------------------------------------------------------------
-- timeline
------------------------------------------------------------------------------
local events = {}
local evDropped = 0
local rayTotal = 0
local rayShot = 0
local rayLogged = 0
local rayQuiet = 0
local fireTotal = 0
local rayBuf = {} -- buffered shot-shaped rays waiting for a fire remote
local postFireUntil = -1 -- keep rays that land right after a fire
local startClock = os.clock()
local lastEventAt = startClock

local marks = {}
local currentMark = "idle"
local currentMarkId = 0

local function push(at, ev)
	ev.t = at - startClock
	ev.dt = at - lastEventAt
	ev.markId = currentMarkId
	ev.mark = currentMark
	lastEventAt = at
	if #events >= MAX_EVENTS then
		table.remove(events, 1)
		evDropped = evDropped + 1
	end
	events[#events + 1] = ev
end

local function bufferRay(at, ev)
	rayBuf[#rayBuf + 1] = { at = at, ev = ev }
	if #rayBuf > RAY_PRE_BUF then
		table.remove(rayBuf, 1)
		rayQuiet = rayQuiet + 1
	end
end

-- push buffered rays that sit within the window before a fire, in order,
-- and drop the rest so ambient rays never fill the event ring
local function flushRaysBefore(at)
	for i = 1, #rayBuf do
		local r = rayBuf[i]
		if at - r.at <= RAY_FIRE_WINDOW then
			rayLogged = rayLogged + 1
			push(r.at, r.ev)
		else
			rayQuiet = rayQuiet + 1
		end
	end
	rayBuf = {}
end

------------------------------------------------------------------------------
-- hooks
------------------------------------------------------------------------------
local originalNamecall
local hooked = false
local restoring = false

local function namecallHook(self, ...)
	local method = getnamecallmethod()
	if method == "FireServer" or method == "InvokeServer" then
		if not restoring then
			local argc = select("#", ...)
			local args = {}
			for i = 1, math.min(argc, MAX_ARGS) do
				args[i] = fmtArg((select(i, ...)))
			end
			local at = os.clock()
			fireTotal = fireTotal + 1
			flushRaysBefore(at)
			push(at, {
				kind = "FIRE",
				label = method,
				target = pathOf(self, MAX_PATH_UP),
				argc = argc,
				text = table.concat(args, ", "),
				stack = stackOf(),
			})
			postFireUntil = at + RAY_FIRE_WINDOW
		end
	elseif not restoring and method == "Raycast" and self == workspace then
		local origin, dir, params = ...
		if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" then
			rayTotal = rayTotal + 1
			local mag = dir.Magnitude
			local unitY = 1
			if mag > 0.0001 then
				unitY = math.abs(dir.Unit.Y)
			end
			local cam = workspace.CurrentCamera
			local camDist = -1
			if cam then
				camDist = (origin - cam.CFrame.Position).Magnitude
			end
			local shotLike = unitY < RAY_SHOT_UNIT_Y or (camDist >= 0 and camDist < RAY_NEAR_CAMERA)
			if shotLike then
				rayShot = rayShot + 1
				local at = os.clock()
				local res = originalNamecall(self, ...)
				local hit = "nil"
				if type(res) == "table" and res.Instance ~= nil then
					local hp = res.Position
					local dist = typeof(hp) == "Vector3" and (hp - origin).Magnitude or -1
					hit = string.format("%s @ %s d=%.1f", pathOf(res.Instance, 4), fmtArg(hp), dist)
				end
				local ev = {
					kind = "RAY",
					label = string.format("y=%.2f |d|=%.1f cam=%.1f %s", unitY, mag, camDist, paramsText(params)),
					target = fmtArg(origin) .. " -> " .. fmtArg(dir),
					hit = hit,
					stack = stackOf(5),
				}
				if at <= postFireUntil then
					rayLogged = rayLogged + 1
					push(at, ev)
				else
					bufferRay(at, ev)
				end
				return res
			end
		end
	elseif not restoring and (method == "FindPartOnRay"
		or method == "FindPartOnRayWithIgnoreList"
		or method == "FindPartOnRayWithWhitelist") then
		if not restoring then
			local ray = ...
			if typeof(ray) == "Ray" then
				local unitY = ray.Direction.Magnitude > 0.0001 and math.abs(ray.Direction.Unit.Y) or 1
				if unitY < RAY_SHOT_UNIT_Y then
					local at = os.clock()
					local part, pos = originalNamecall(self, ...)
					local hit = "nil"
					if part ~= nil then
						hit = string.format("%s @ %s", pathOf(part, 4), fmtArg(pos))
					end
					local ev = {
						kind = "RAY",
						label = string.format("%s y=%.2f", method, unitY),
						target = fmtArg(ray.Origin) .. " -> " .. fmtArg(ray.Direction),
						hit = hit,
						stack = stackOf(5),
					}
					rayShot = rayShot + 1
					if at <= postFireUntil then
						rayLogged = rayLogged + 1
						push(at, ev)
					else
						bufferRay(at, ev)
					end
					return part, pos
				end
			end
		end
	end
	return originalNamecall(self, ...)
end

local function install()
	if type(getnamecallmethod) ~= "function" then
		return false
	end
	local wrap = type(newcclosure) == "function" and newcclosure or function(f)
		return f
	end
	local wrapper = wrap(namecallHook)
	if type(hookmetamethod) == "function" then
		local ok, orig = pcall(hookmetamethod, game, "__namecall", wrapper)
		if ok and type(orig) == "function" then
			originalNamecall = orig
			return true
		end
	end
	if type(getrawmetatable) == "function" and type(setreadonly) == "function" then
		local ok, raw = pcall(getrawmetatable, game)
		if not ok or type(raw) ~= "table" then
			return false
		end
		local okOrig, orig = pcall(function()
			return raw.__namecall
		end)
		if not okOrig or type(orig) ~= "function" then
			return false
		end
		originalNamecall = orig
		setreadonly(raw, false)
		raw.__namecall = wrapper
		setreadonly(raw, true)
		return true
	end
	return false
end

------------------------------------------------------------------------------
-- report
------------------------------------------------------------------------------
local function buildReport()
	local out = { "hsshotdump report" }
	table.insert(out, string.format(
		"hook=%s events=%d dropped=%d rays=%d shotRays=%d loggedRays=%d quietRays=%d fires=%d",
		tostring(hooked), #events, evDropped, rayTotal, rayShot, rayLogged, rayQuiet, fireTotal
	))
	if #marks == 0 then
		table.insert(out, "marks: none (events are all under mark 0 / idle)")
	end
	for _, m in ipairs(marks) do
		table.insert(out, string.format("mark %d: %s @ t=%.3f", m.id, m.name, m.t))
	end
	for _, ev in ipairs(events) do
		if ev.kind == "RAY" then
			table.insert(out, string.format("[m%d] t=%7.3f dt=%.3f RAY %s", ev.markId, ev.t, ev.dt, ev.label))
			table.insert(out, "      from " .. ev.target)
			table.insert(out, "      hit  " .. ev.hit)
		else
			table.insert(out, string.format("[m%d] t=%7.3f dt=%.3f FIRE %s %s argc=%d",
				ev.markId, ev.t, ev.dt, ev.label, ev.target, ev.argc))
			table.insert(out, "      args [" .. ev.text .. "]")
		end
		if ev.stack and #ev.stack > 0 then
			table.insert(out, "      at " .. table.concat(ev.stack, " < "))
		end
	end
	return table.concat(out, "\n")
end
getgenv().hsshotdump_report = buildReport

local function copyText(txt)
	local fns = {}
	local function add(fn)
		if type(fn) == "function" then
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

local function saveReport(txt)
	if type(writefile) ~= "function" then
		return false
	end
	return pcall(writefile, "hsshotdump.txt", txt)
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

local function previewLine(ev)
	if ev.kind == "RAY" then
		return string.format("RAY  %s", ev.label)
	end
	return string.format("FIRE %s.%s argc=%d", ev.target, ev.label, ev.argc)
end

local function refreshUi()
	if bodyLabel then
		local lines = {}
		for i = math.max(1, #events - 6), #events do
			local ev = events[i]
			if ev then
				table.insert(lines, string.format("t=%.2f %s", ev.t, previewLine(ev)))
			end
		end
		if #lines == 0 then
			lines = { "no events yet - tap a mark, then shoot" }
		end
		bodyLabel.Text = table.concat(lines, "\n")
	end
	if statusLabel then
		statusLabel.Text = string.format("mark: %s  ev=%d fire=%d ray=%d quiet=%d", currentMark, #events, fireTotal, rayLogged, rayQuiet)
	end
end

local function setMark(name)
	currentMarkId = currentMarkId + 1
	currentMark = name
	marks[#marks + 1] = { id = currentMarkId, name = name, t = os.clock() - startClock }
	lastEventAt = os.clock() -- do not carry a huge dt across a mark tap
	refreshUi()
end

local function clearTimeline()
	events = {}
	for i = #marks, 1, -1 do
		marks[i] = nil
	end
	evDropped = 0
	rayTotal = 0
	rayShot = 0
	rayLogged = 0
	rayQuiet = 0
	rayBuf = {}
	postFireUntil = -1
	fireTotal = 0
	currentMarkId = 0
	currentMark = "idle"
	startClock = os.clock()
	lastEventAt = startClock
	refreshUi()
end
getgenv().hsshotdump_clear = clearTimeline
getgenv().hsshotdump_mark = setMark

local function buildUi()
	local dest = game:GetService("CoreGui")
	local okHui, hui = pcall(function()
		return gethui()
	end)
	if okHui and hui then
		dest = hui
	end
	local ok, err = pcall(function()
		sg = Instance.new("ScreenGui")
		sg.Name = "hsshotdump"
		sg.ResetOnSpawn = false
		sg.DisplayOrder = 345
		sg.Parent = dest
	end)
	if not ok then
		sg = Instance.new("ScreenGui")
		sg.Name = "hsshotdump"
		sg.ResetOnSpawn = false
		sg.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	local root = make("Frame", {
		Size = UDim2.new(0, 340, 0, 268),
		Position = UDim2.new(0, 8, 0, 296),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Active = false,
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
		Text = "hsshotdump: mark, shoot, copy",
		TextColor3 = ACCENT,
		TextSize = 10,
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

	local row = make("Frame", {
		Size = UDim2.new(1, -12, 0, 24),
		Position = UDim2.fromOffset(6, 32),
		BackgroundTransparency = 1,
	}, root)
	local labels = { "player", "car", "wall", "clear" }
	for i, label in ipairs(labels) do
		local isClear = label == "clear"
		local btn = make("TextButton", {
			Size = UDim2.new(0.25, -4, 1, 0),
			Position = UDim2.new(0.25 * (i - 1), 2, 0, 0),
			BackgroundColor3 = isClear and Color3.fromRGB(60, 40, 40) or Color3.fromRGB(38, 54, 70),
			BorderSizePixel = 0,
			Text = label,
			TextColor3 = TEXT,
			TextSize = 11,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, row)
		make("UICorner", { CornerRadius = UDim.new(0, 4) }, btn)
		btn.MouseButton1Click:Connect(function()
			if isClear then
				clearTimeline()
			else
				setMark(label)
			end
		end)
	end

	bodyLabel = make("TextLabel", {
		Size = UDim2.new(1, -12, 1, -64),
		Position = UDim2.fromOffset(6, 60),
		BackgroundTransparency = 1,
		Text = "no events yet - tap a mark, then shoot",
		TextColor3 = Color3.fromRGB(214, 214, 220),
		TextSize = 9,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
	}, root)

	closeBtn.MouseButton1Click:Connect(function()
		sg.Enabled = false
	end)
	copyBtn.MouseButton1Click:Connect(function()
		local report = buildReport()
		local saved = saveReport(report)
		if copyText(report) then
			statusLabel.Text = string.format("copied %d chars%s", #report, saved and ", saved" or "")
		else
			statusLabel.Text = "copy failed - screenshot instead"
		end
	end)
end

------------------------------------------------------------------------------
-- lifecycle
------------------------------------------------------------------------------
local function unload()
	if not getgenv().hsshotdump_loaded then
		return
	end
	getgenv().hsshotdump_loaded = nil
	getgenv().hsshotdump_report = nil
	getgenv().hsshotdump_mark = nil
	getgenv().hsshotdump_clear = nil
	restoring = true
	if originalNamecall then
		if type(hookmetamethod) == "function" then
			pcall(hookmetamethod, game, "__namecall", originalNamecall)
		elseif type(getrawmetatable) == "function" and type(setreadonly) == "function" then
			local ok, raw = pcall(getrawmetatable, game)
			if ok and type(raw) == "table" then
				pcall(function()
					setreadonly(raw, false)
					raw.__namecall = originalNamecall
					setreadonly(raw, true)
				end)
			end
		end
	end
	if sg then
		sg:Destroy()
		sg = nil
	end
	print("[hsshotdump] unloaded")
end
getgenv().hsshotdump_unload = unload

buildUi()
hooked = install()

pcall(function()
	UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.End then
			unload()
		elseif input.KeyCode == Enum.KeyCode.F7 then
			setMark("f7")
		end
	end)
end)

task.spawn(function()
	while getgenv().hsshotdump_loaded do
		pcall(refreshUi)
		task.wait(0.4)
	end
end)

print("[hsshotdump] loaded hook=" .. tostring(hooked) .. " - tap a mark, shoot, tap copy")
if not hooked then
	print("[hsshotdump] namecall hook failed; needs hookmetamethod or getrawmetatable")
end
