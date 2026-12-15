-- hsgrep.lua
-- automatic source grep across every replicated LocalScript / ModuleScript.
-- decompiles each one, greps a fixed term list, builds one report, copies it
-- to the clipboard (and to hsgrep_report.txt when writefile exists).
-- no menu, no taps: load it, wait for the bar, paste. END unloads.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

if getgenv().hsgrep_running then
	warn("[hsgrep] already running")
	return
end
getgenv().hsgrep_running = true

local CONFIG = {
	-- terms are matched case-insensitively as plain substrings
	Terms = {
		"screenpointtoray",
		"viewportpointtoray",
		"fireserver",
		"raycast",
		"mouse.hit",
		"getmouse",
		"shoot",
		"bullet",
		"weapon",
		"tool",
	},
	MaxReport = 140000, -- clipboard chokes past this on mobile
	MaxHitsPerScriptPerTerm = 8,
	YieldEvery = 10, -- decompile is the expensive part; breathe often
	MaxSourcePerScript = 400000, -- ignore absurd dumps; they also blow up memory
	MaxDecompile = 400, -- hard cap: 42k decompiles crashes mobile executors
	PathFilter = nil, -- e.g. "weapon" to only decompile scripts whose path matches
	-- paths containing any of these get the decompile budget first
	PathTerms = {
		"weapon", "gun", "arms", "shoot", "bullet", "combat", "aim",
		"ray", "camera", "mouse", "tool", "hit", "damage",
	},
	ShowLines = 20, -- report lines kept per term in the panel (clipboard keeps all)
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
		local ok = pcall(fn, txt)
		if ok then
			return true
		end
	end
	return false
end

-- same door-order as hsdump: executors disagree on which API exists
local function getSource(inst)
	local ok, s
	if isFn(decompile) then
		ok, s = pcall(decompile, inst)
		if ok and type(s) == "string" and #s > 0 then
			return s, "decompile"
		end
	end
	if isFn(getscriptbytecode) then
		ok, s = pcall(getscriptbytecode, inst)
		if ok and type(s) == "string" and #s > 0 then
			if isFn(decompile) then
				local ok2, s2 = pcall(decompile, s)
				if ok2 and type(s2) == "string" and #s2 > 0 then
					return s2, "getscriptbytecode+decompile"
				end
			end
			return s, "getscriptbytecode"
		end
	end
	if isFn(getsource) then
		ok, s = pcall(getsource, inst)
		if ok and type(s) == "string" and #s > 0 then
			return s, "getsource"
		end
	end
	return nil, "unavailable"
end

local function isSelf(inst)
	local node = inst
	while node and node ~= game do
		local n = node.Name
		if n == "hsaim" or n == "hsdump" or n == "hsgrep" or n == "hsaim.lua" or n == "hsdump.lua" or n == "hsgrep.lua" then
			return true
		end
		node = node.Parent
	end
	return false
end

------------------------------------------------------------------------------
-- gui: one small panel, nothing to tap except "copy" and "stop"
------------------------------------------------------------------------------
local BG = Color3.fromRGB(18, 18, 22)
local TEXT = Color3.fromRGB(228, 228, 232)
local DIM = Color3.fromRGB(150, 150, 160)
local ACCENT = Color3.fromRGB(120, 190, 255)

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
local barFill
local outLabel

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
		sg.Name = "hsgrep"
		sg.ResetOnSpawn = false
		sg.DisplayOrder = 330
		sg.Enabled = false
		sg.Parent = dest
	end)
	if not ok or not sg then
		sg = Instance.new("ScreenGui")
		sg.Name = "hsgrep"
		sg.ResetOnSpawn = false
		sg.Enabled = false
		sg.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	local root = make("Frame", {
		Size = UDim2.new(0, 360, 0, 240),
		Position = UDim2.new(0.5, -180, 0, 90),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, root)
	make("UIStroke", { Color = Color3.fromRGB(48, 48, 56), Thickness = 1 }, root)

	local bar = make("Frame", {
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundColor3 = Color3.fromRGB(26, 26, 32),
		BorderSizePixel = 0,
	}, root)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, bar)

	statusLabel = make("TextLabel", {
		Size = UDim2.new(1, -160, 1, 0),
		Position = UDim2.fromOffset(8, 0),
		BackgroundTransparency = 1,
		Text = "hsgrep starting...",
		TextColor3 = ACCENT,
		TextSize = 11,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, bar)

	local copyBtn
	copyBtn = make("TextButton", {
		Size = UDim2.new(0, 60, 0, 20),
		Position = UDim2.new(1, -68, 0, 4),
		BackgroundColor3 = Color3.fromRGB(40, 70, 100),
		BorderSizePixel = 0,
		Text = "copy",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, copyBtn)

	local stopBtn = make("TextButton", {
		Size = UDim2.new(0, 60, 0, 20),
		Position = UDim2.new(1, -132, 0, 4),
		BackgroundColor3 = Color3.fromRGB(70, 40, 40),
		BorderSizePixel = 0,
		Text = "stop",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, stopBtn)

	local track = make("Frame", {
		Size = UDim2.new(1, -12, 0, 3),
		Position = UDim2.fromOffset(6, 24),
		BackgroundColor3 = Color3.fromRGB(44, 44, 52),
		BorderSizePixel = 0,
	}, bar)
	barFill = make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
	}, track)

	outLabel = make("TextLabel", {
		Size = UDim2.new(1, -12, 1, -36),
		Position = UDim2.fromOffset(6, 32),
		BackgroundTransparency = 1,
		Text = "waiting...",
		TextColor3 = Color3.fromRGB(214, 214, 220),
		TextSize = 11,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
	}, root)

	stopBtn.MouseButton1Click:Connect(function()
		getgenv().hsgrep_cancel = true
		statusLabel.Text = "stopping..."
	end)
	copyBtn.MouseButton1Click:Connect(function()
		local report = getgenv().hsgrep_report or ""
		if report ~= "" and copyText(report) then
			statusLabel.Text = string.format("copied %d chars", #report)
		else
			statusLabel.Text = "no clipboard / empty report"
		end
	end)

	sg.Enabled = true
end

------------------------------------------------------------------------------
-- the grep pass
------------------------------------------------------------------------------
local function setProgress(done, total, note)
	if barFill then
		barFill.Size = UDim2.fromScale(total > 0 and done / total or 0, 1)
	end
	if statusLabel then
		statusLabel.Text = string.format("%d/%d %s", done, total, note or "")
	end
end

local function run()
	local terms = {}
	for _, t in ipairs(CONFIG.Terms) do
		table.insert(terms, t:lower())
	end

	-- collect candidates in two buckets: name/path looks combat-related, and the rest
	-- decompiling all 42k modulescript instakills a mobile executor, so the
	-- interesting paths get the budget and the rest only fill the remainder
	local priority, rest = {}, {}
	local pathTerms = CONFIG.PathTerms
	local filter = CONFIG.PathFilter and CONFIG.PathFilter:lower() or nil
	for _, inst in ipairs(game:GetDescendants()) do
		local kind = inst.ClassName
		if (kind == "LocalScript" or kind == "ModuleScript") and not isSelf(inst) then
			local path = inst:GetFullName()
			local lp = path:lower()
			local hot = false
			if filter and lp:find(filter, 1, true) then
				hot = true
			else
				for _, t in ipairs(pathTerms) do
					if lp:find(t, 1, true) then
						hot = true
						break
					end
				end
			end
			table.insert(hot and priority or rest, inst)
		end
	end
	task.wait()

	local targets = {}
	local prioUsed = 0
	for _, inst in ipairs(priority) do
		if #targets >= CONFIG.MaxDecompile then
			break
		end
		table.insert(targets, inst)
		prioUsed = prioUsed + 1
	end
	for _, inst in ipairs(rest) do
		if #targets >= CONFIG.MaxDecompile then
			break
		end
		table.insert(targets, inst)
	end
	priority, rest = nil, nil

	local total = #targets
	local hits = {} -- term -> { {path=, line=, code=} }
	for _, t in ipairs(terms) do
		hits[t] = {}
	end
	local scanned, readable, matched = 0, 0, 0
	local mode = "?"

	for _, inst in ipairs(targets) do
		if getgenv().hsgrep_cancel then
			break
		end
		scanned = scanned + 1
		local src, m = getSource(inst)
		mode = m
		if src and #src <= CONFIG.MaxSourcePerScript then
			readable = readable + 1
			local lower = src:lower()
			local any = false
			for _, t in ipairs(terms) do
				if lower:find(t, 1, true) then
					any = true
					break
				end
			end
			if any then
				matched = matched + 1
				local path = inst:GetFullName()
				local lineno = 0
				local perTerm = {}
				for line in (src .. "\n"):gmatch("([^\n]*)\n") do
					lineno = lineno + 1
					local llow = line:lower()
					for _, t in ipairs(terms) do
						if llow:find(t, 1, true) then
							perTerm[t] = perTerm[t] or {}
							if #perTerm[t] < CONFIG.MaxHitsPerScriptPerTerm then
								table.insert(perTerm[t], { path = path, line = lineno, code = line })
							end
						end
					end
				end
				for t, list in pairs(perTerm) do
					for _, h in ipairs(list) do
						table.insert(hits[t], h)
					end
				end
			end
		end
		if scanned % CONFIG.YieldEvery == 0 then
			setProgress(scanned, total, string.format("readable=%d matched=%d", readable, matched))
			task.wait()
		end
	end

	-- build one clipboard report, grouped by term
	local out = { string.format("hsgrep: %d targets (%d priority, cap %d), %d readable, %d matched, source=%s", total, prioUsed, CONFIG.MaxDecompile, readable, matched, mode) }
	local truncated = false
	local size = #out[1]
	for _, t in ipairs(terms) do
		local list = hits[t]
		if #list > 0 then
			local head = string.format("\n== %s (%d hits)\n", t, #list)
			if size + #head > CONFIG.MaxReport then
				truncated = true
				break
			end
			table.insert(out, head)
			size = size + #head
			for _, h in ipairs(list) do
				local row = string.format("-- %s:%d\n   %s\n", h.path, h.line, h.code)
				if size + #row > CONFIG.MaxReport then
					truncated = true
					break
				end
				table.insert(out, row)
				size = size + #row
			end
			if truncated then
				break
			end
		end
	end
	if truncated then
		table.insert(out, "\n[report truncated at " .. CONFIG.MaxReport .. " chars]")
	end

	local report = table.concat(out)
	getgenv().hsgrep_report = report

	local copied = copyText(report)
	local saved = false
	if isFn(writefile) then
		saved = pcall(writefile, "hsgrep_report.txt", report)
	end

	if outLabel then
		outLabel.Text = string.format("done: %d targets (%d priority), %d readable, %d matched\nsource=%s\ncopied=%s saved=%s%s",
			total, prioUsed, readable, matched, mode, tostring(copied), tostring(saved), truncated and "\ntruncated" or "")
	end
	if statusLabel then
		statusLabel.Text = copied and "done - report in clipboard" or "done - tap copy"
	end
	print("[hsgrep] done: " .. tostring(total) .. " targets (" .. tostring(prioUsed) .. " priority), " .. tostring(matched) .. " matched, copied=" .. tostring(copied) .. " saved=" .. tostring(saved))
	print(report)
end

local conn

local function unload()
	if not getgenv().hsgrep_running then
		return
	end
	getgenv().hsgrep_running = nil
	getgenv().hsgrep_cancel = true
	if conn then
		conn:Disconnect()
		conn = nil
	end
	if sg then
		sg:Destroy()
		sg = nil
	end
	print("[hsgrep] unloaded - report kept in getgenv().hsgrep_report")
end
getgenv().hsgrep_unload = unload

conn = UserInputService.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.End then
		unload()
	end
end)

buildUi()
setProgress(0, 1, "starting")
task.spawn(function()
	local ok, err = pcall(run)
	if not ok then
		if statusLabel then
			statusLabel.Text = "error: " .. tostring(err)
		end
		warn("[hsgrep] " .. tostring(err))
	end
	if conn then
		conn:Disconnect()
		conn = nil
	end
end)
