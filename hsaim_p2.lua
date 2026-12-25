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
