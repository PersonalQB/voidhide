-- hsdump.lua
-- client script browser :: executor localscript
-- lists every script that replicated to your client, decompiles on tap,
-- searches inside them, and copies the match to the clipboard so it can be
-- pasted somewhere useful. RSHIFT menu, END unload.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = workspace

if getgenv().hsdump_loaded then
	warn("[hsdump] already loaded")
	return
end
getgenv().hsdump_loaded = true

local CONFIG = {
	MenuKey = Enum.KeyCode.RightControl, -- hsaim uses RSHIFT, END unloads both
	ScanYield = true, -- give the scheduler a breath every N instances, mobile dies otherwise
	ScanBatch = 150,
	UnloadKey = Enum.KeyCode.End,
	MaxCopy = 120000, -- chars; clipboard chokes past this on mobile
	Preview = 40, -- lines shown per hit
	MaxList = 300, -- rows rendered at once; this game has 42k modulescripts
	ScanRemotes = true, -- also list RemoteEvents / RemoteFunctions under ReplicatedStorage
}

local LocalPlayer = Players.LocalPlayer

-- wall-less script: this tool never touches gameplay

local function isFn(v)
	return type(v) == "function"
end

local function copyText(txt)
	if type(txt) ~= "string" then
		return false
	end
	if #txt > CONFIG.MaxCopy then
		txt = txt:sub(1, CONFIG.MaxCopy) .. "\n\n-- truncated --"
	end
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

----------------------------------------------------------------------------
-- source access: executors disagree wildly, so try every door
----------------------------------------------------------------------------
local SOURCE = { ok = false, mode = "none" }

local function getSource(inst)
	local attempts = {
		function()
			return decompile(inst)
		end,
		function()
			return getscriptbytecode(inst)
		end,
		function()
			return getsource(inst)
		end,
	}
	for i, fn in ipairs(attempts) do
		if isFn(fn) then
			local ok, res = pcall(fn, inst)
			if ok and type(res) == "string" and #res > 0 then
				SOURCE.ok = true
				SOURCE.mode = ({ "decompile", "getscriptbytecode", "getsource" })[i]
				-- bytecode is not readable; say so instead of showing garbage
				if SOURCE.mode == "getscriptbytecode" then
					if isFn(decompile) then
						local ok2, dec = pcall(decompile, res)
						if ok2 and type(dec) == "string" and #dec > 0 then
							return dec
						end
					end
					return nil
				end
				return res
			end
		end
	end
	return nil
end

local SELF_NAMES = {
	hsaim = true,
	hsdump = true,
	hsaim_debug = true,
}

local function isSelf(inst)
	local parent = inst
	for _ = 1, 4 do
		if not parent then
			break
		end
		local n = parent.Name
		if tostring(n):find("^hsaim") or tostring(n):find("^hsdump") then
			return true
		end
		parent = parent.Parent
	end
	return false
end

local entries = {}
local entryByKey = {}

-- forward declaration: the scan loop runs before the gui exists
local setProgress = function() end

local function scan()
	entries = {}
	entryByKey = {}
	local all = game:GetDescendants()
	local total = #all
	local n = 0
	for _, inst in ipairs(all) do
		local kind = inst.ClassName
		if (kind == "LocalScript" or kind == "ModuleScript") and not isSelf(inst) then
			local path = inst:GetFullName()
			local e = { inst = inst, name = inst.Name, path = path, kind = kind, src = nil }
			table.insert(entries, e)
			entryByKey[path] = e
		elseif CONFIG.ScanRemotes and (kind == "RemoteEvent" or kind == "RemoteFunction" or kind == "UnreliableRemoteEvent") then
			local path = inst:GetFullName()
			local e = { inst = inst, name = inst.Name, path = path, kind = kind, src = nil, remote = true }
			table.insert(entries, e)
			entryByKey[e.path] = e
		end
		n = n + 1
		-- yielding keeps the client alive on big maps; without it the first
		-- scan freezes the main thread long enough for the game to disconnect
		if CONFIG.ScanYield and n % CONFIG.ScanBatch == 0 then
			setProgress(n, total)
			task.wait()
		end
	end
	setProgress(total, total)
	table.sort(entries, function(a, b)
		return a.path < b.path
	end)
	return entries
end

----------------------------------------------------------------------------
-- gui
----------------------------------------------------------------------------
local function make(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local BG = Color3.fromRGB(18, 18, 22)
local ROWBG = Color3.fromRGB(28, 28, 34)
local TEXT = Color3.fromRGB(228, 228, 232)
local DIM = Color3.fromRGB(150, 150, 160)
local ACCENT = Color3.fromRGB(120, 190, 255)

local sg
local root
local listScroll
local codeLabel
local statusLabel
local searchBox
local infoLabel
local progressBar
local progressFill

local current = nil

local function setStatus(txt, color)
	if statusLabel then
		statusLabel.Text = txt
		statusLabel.TextColor3 = color or DIM
	end
end

-- scan progress: thin bar under the status text + "n/total (pct)" in it
setProgress = function(done, total)
	if not progressBar then
		return
	end
	-- hide on completion so the bar does not sit full forever
	if not total or total <= 0 or done >= total then
		progressBar.Visible = false
		return
	end
	progressBar.Visible = true
	progressFill.Size = UDim2.fromScale(done / total, 1)
	setStatus(string.format("scanning... %d/%d (%d%%)", done, total, math.floor(done / total * 100)), ACCENT)
end

local function showSource(e)
	current = e
	if not e then
		return
	end
	if e.remote then
		codeLabel.Text = string.format("%s\nclass: %s\nremote, no source\n\nchildren:\n%s", e.path, e.kind, (function()
			local t = {}
			for _, c in ipairs(e.inst:GetChildren()) do
				table.insert(t, "  " .. c.ClassName .. " " .. c.Name)
			end
			return #t > 0 and table.concat(t, "\n") or "  (none)"
		end)())
		return
	end
	if e.src == nil then
		e.src = getSource(e.inst)
	end
	if e.src then
		codeLabel.Text = string.format("-- %s (%s)\n%s", e.path, e.kind, e.src)
	else
		codeLabel.Text = string.format(
			"-- %s (%s)\n-- source unavailable on this executor%s",
			e.path,
			e.kind,
			SOURCE.ok and "" or " (no decompile / getscriptbytecode / getsource)"
		)
	end
end

local function matches(e, needle)
	if needle == "" then
		return true
	end
	if e.path:lower():find(needle, 1, true) then
		return true
	end
	if e.remote then
		return false
	end
	if e.src == nil then
		e.src = getSource(e.inst)
	end
	if not e.src then
		return false
	end
	return e.src:lower():find(needle, 1, true) ~= nil
end

local hits = {}

local function rebuildList()
	if not listScroll then
		return
	end
	for _, c in ipairs(listScroll:GetChildren()) do
		if c:IsA("TextButton") then
			c:Destroy()
		end
	end
	hits = {}

	local needle = searchBox and searchBox.Text:lower() or ""
	local y = 0
	local shown = 0
	local scanned = 0
	local capped = false
	for _, e in ipairs(entries) do
		scanned = scanned + 1
		if scanned % 8 == 0 then
			task.wait()
		end
		if matches(e, needle) then
			-- never build more than MaxList buttons: 42k gui rows locks mobile
			if shown >= CONFIG.MaxList then
				capped = true
				break
			end
			shown = shown + 1
			table.insert(hits, e)
			local btn = make("TextButton", {
				Size = UDim2.new(1, 0, 0, 22),
				Position = UDim2.fromOffset(0, y),
				BackgroundColor3 = ROWBG,
				BackgroundTransparency = 0.35,
				BorderSizePixel = 0,
				Text = "",
				AutoButtonColor = false,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, listScroll)
			make("TextLabel", {
				Size = UDim2.new(1, -8, 1, 0),
				Position = UDim2.fromOffset(6, 0),
				BackgroundTransparency = 1,
				Text = (e.remote and "[R] " or "") .. e.name,
				TextColor3 = e.remote and Color3.fromRGB(255, 210, 120) or TEXT,
				TextSize = 12,
				Font = Enum.Font.Code,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
			}, btn)
			btn.MouseButton1Click:Connect(function()
				showSource(e)
				if infoLabel then
					infoLabel.Text = e.path
				end
			end)
			y = y + 24
		end
	end
	listScroll.CanvasSize = UDim2.fromOffset(0, y + 8)
	if capped then
		setStatus(string.format("%d shown of %d matches, capped at %d - search to narrow", shown, #entries, CONFIG.MaxList), ACCENT)
	else
		setStatus(string.format("%d / %d entries", shown, #entries), DIM)
	end
end

local function search()
	local needle = searchBox.Text:lower()
	if needle == "" then
		rebuildList()
		return
	end
	rebuildList()
	if #hits == 0 then
		codeLabel.Text = "-- no matches for: " .. needle
		return
	end

	-- build a small report: which script, which line, a few lines of context
	local out = { "-- search: " .. needle }
	local lines = 0
	local scanned = 0
	for _, e in ipairs(hits) do
		if lines > CONFIG.Preview * 6 then
			table.insert(out, "\n-- (more hits, narrow the search)")
			break
		end
		-- decompile one script per tick, not the whole tree in one go
		scanned = scanned + 1
		if scanned % 4 == 0 then
			task.wait()
		end
		if e.remote then
			table.insert(out, string.format("\n== %s [remote]", e.path))
		else
			if e.src == nil then
				e.src = getSource(e.inst)
			end
			if not e.src then
				table.insert(out, string.format("\n== %s (no source)", e.path))
			else
				table.insert(out, string.format("\n== %s", e.path))
				local n = 0
				for line in e.src:gmatch("[^\n]*") do
					n = n + 1
					if line:lower():find(needle, 1, true) then
						table.insert(out, string.format("%5d| %s", n, line:sub(1, 220)))
						lines = lines + 1
						if lines > CONFIG.Preview * 6 then
							break
						end
					end
				end
			end
		end
	end
	codeLabel.Text = table.concat(out, "\n")
	setStatus(string.format("%d hits in %d entries", #hits, #entries), ACCENT)
end

local built = false

local function build()
	local dest
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and hui then
		dest = hui
	else
		dest = game:GetService("CoreGui")
	end

	local okBuild = pcall(function()
		sg = Instance.new("ScreenGui")
		sg.Name = "hsdump"
		sg.ResetOnSpawn = false
		sg.DisplayOrder = 320
		sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		sg.Enabled = false -- open() toggles; a visible build would be closed by the first call
		sg.Parent = dest
	end)
	if not okBuild or not sg then
		sg = Instance.new("ScreenGui")
		sg.Name = "hsdump"
		sg.ResetOnSpawn = false
		sg.Enabled = false
		sg.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	root = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.94, 0, 0.9, 0),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Active = true,
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, root)
	make("UIStroke", { Color = Color3.fromRGB(48, 48, 56), Thickness = 1 }, root)

	local bar = make("Frame", {
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundColor3 = Color3.fromRGB(26, 26, 32),
		BorderSizePixel = 0,
	}, root)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, bar)

	make("TextLabel", {
		Size = UDim2.new(0, 110, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		BackgroundTransparency = 1,
		Text = "hsdump",
		TextColor3 = ACCENT,
		TextSize = 13,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, bar)

	statusLabel = make("TextLabel", {
		Size = UDim2.new(1, -420, 1, 0),
		Position = UDim2.fromOffset(100, 0),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = DIM,
		TextSize = 11,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, bar)

	progressBar = make("Frame", {
		Size = UDim2.new(1, -420, 0, 3),
		Position = UDim2.fromOffset(100, 27),
		BackgroundColor3 = Color3.fromRGB(40, 40, 48),
		BorderSizePixel = 0,
		Visible = false,
	}, bar)
	progressFill = make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
	}, progressBar)

	local function barButton(text, x, w, onClick, color)
		local b = make("TextButton", {
			Size = UDim2.new(0, w, 0, 22),
			Position = UDim2.new(1, x, 0, 5),
			BackgroundColor3 = Color3.fromRGB(38, 38, 46),
			BorderSizePixel = 0,
			Text = text,
			TextColor3 = color or TEXT,
			TextSize = 11,
			Font = Enum.Font.Code,
			AutoButtonColor = false,
		}, bar)
		make("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		b.MouseButton1Click:Connect(onClick)
		return b
	end

	barButton("copy", -74, 64, function()
		if copyText(codeLabel.Text) then
			setStatus("copied " .. #codeLabel.Text .. " chars", ACCENT)
		else
			setStatus("no clipboard on this executor", Color3.fromRGB(255, 120, 120))
		end
	end)
	barButton("close", -142, 62, function()
		sg.Enabled = false
	end)

	searchBox = make("TextBox", {
		Size = UDim2.new(0, 210, 0, 22),
		Position = UDim2.new(1, -362, 0, 5),
		BackgroundColor3 = Color3.fromRGB(14, 14, 18),
		BorderSizePixel = 0,
		Text = "",
		PlaceholderText = "search: raycast, mouse, fire",
		PlaceholderColor3 = Color3.fromRGB(110, 110, 120),
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		ClearTextOnFocus = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, searchBox)
	make("UIPadding", { PaddingLeft = UDim.new(0, 6) }, searchBox)

	local goBtn = make("TextButton", {
		Size = UDim2.new(0, 46, 0, 22),
		Position = UDim2.new(1, -404, 0, 5),
		BackgroundColor3 = Color3.fromRGB(40, 70, 100),
		BorderSizePixel = 0,
		Text = "find",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, bar)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, goBtn)
	goBtn.MouseButton1Click:Connect(search)
	searchBox.FocusLost:Connect(search)

	local split = make("Frame", {
		Size = UDim2.new(1, -16, 1, -76),
		Position = UDim2.fromOffset(8, 38),
		BackgroundTransparency = 1,
	}, root)

	local listPane = make("Frame", {
		Size = UDim2.new(0, 240, 1, 0),
		BackgroundColor3 = Color3.fromRGB(12, 12, 16),
		BorderSizePixel = 0,
	}, split)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, listPane)

	listScroll = make("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Color3.fromRGB(60, 60, 72),
	}, listPane)
	make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingTop = UDim.new(0, 4) }, listScroll)

	local codePane = make("Frame", {
		Size = UDim2.new(1, -248, 1, 0),
		Position = UDim2.fromOffset(248, 0),
		BackgroundColor3 = Color3.fromRGB(12, 12, 16),
		BorderSizePixel = 0,
	}, split)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, codePane)

	infoLabel = make("TextLabel", {
		Size = UDim2.new(1, -8, 0, 18),
		Position = UDim2.fromOffset(6, 2),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = DIM,
		TextSize = 10,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, codePane)

	local codeScroll = make("ScrollingFrame", {
		Size = UDim2.new(1, -8, 1, -24),
		Position = UDim2.fromOffset(4, 20),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Color3.fromRGB(60, 60, 72),
	}, codePane)

	codeLabel = make("TextLabel", {
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Text = "-- tap a script on the left",
		TextColor3 = Color3.fromRGB(214, 214, 220),
		TextSize = 11,
		Font = Enum.Font.Code,
		TextWrapped = false,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, codeScroll)

	built = true
end

local function open()
	if not built then
		build()
	end
	if not sg then
		return
	end
	sg.Enabled = not sg.Enabled
	if not sg.Enabled then
		return
	end
	if #entries == 0 then
		setStatus("scanning...", DIM)
		task.spawn(function()
			scan()
			rebuildList()
			setStatus(string.format("%d entries, source=%s", #entries, SOURCE.ok and SOURCE.mode or "unavailable"),
				SOURCE.ok and ACCENT or Color3.fromRGB(255, 150, 120))
			-- no decompiler: say so loudly, one line in the code pane
			if not SOURCE.ok then
				codeLabel.Text = "-- this executor has no decompile / getscriptbytecode / getsource.\n"
					.. "-- the list below is still useful: it gives script names, paths, and remotes.\n"
					.. "-- send the names that sound like weapons, guns, camera or combat."
			end
		end)
	end
end

getgenv().hsdump_open = open
getgenv().hsdump_scan = function()
	scan()
	return #entries
end

----------------------------------------------------------------------------
-- input
----------------------------------------------------------------------------
local conns = {}
local function addConn(c)
	table.insert(conns, c)
	return c
end

addConn(UserInputService.InputBegan:Connect(function(input, processed)
	if input.KeyCode == CONFIG.MenuKey then
		open()
		return
	end
	if input.KeyCode == CONFIG.UnloadKey then
		if getgenv().hsdump_unload then
			getgenv().hsdump_unload()
		end
	end
end))

local unload = function()
	if not getgenv().hsdump_loaded then
		return
	end
	getgenv().hsdump_loaded = nil
	getgenv().hsdump_open = nil
	getgenv().hsdump_scan = nil
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	conns = {}
	if sg then
		sg:Destroy()
		sg = nil
	end
	print("[hsdump] unloaded")
end
getgenv().hsdump_unload = unload

print("[hsdump] loaded - RightControl menu, END unload, getgenv().hsdump_open() on mobile")

-- mobile has no F7, so the panel opens itself once and lives until closed
task.delay(0.5, function()
	if getgenv().hsdump_loaded and getgenv().hsdump_open then
		pcall(getgenv().hsdump_open)
	end
end)
