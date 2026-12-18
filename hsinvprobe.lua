-- hsinvprobe.lua
-- runtime probe for a hidden inventory. does not decompile anything: it watches
-- FireServer / InvokeServer calls (args + InvokeServer return values) while you
-- open your inventory / equip items, and snapshots the places a client-side
-- inventory could live (Player hierarchy, attributes, ReplicatedStorage folders,
-- PlayerGui text labels).
--
-- load -> open inventory in game -> switch/equip an item -> tap copy -> paste.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")

if getgenv().hsinvprobe_loaded then
	-- a fresh load must replace the old instance, not silently no-op (that left
	-- players copying from a stale v1/v2 panel after loading a newer file)
	local oldUnload = getgenv().hsinvprobe_unload
	if type(oldUnload) == "function" then
		pcall(oldUnload)
	else
		warn("[hsinvprobe] already loaded")
		return
	end
end
getgenv().hsinvprobe_loaded = true

local CONFIG = {
	MaxRemotes = 80, -- distinct remote paths tracked
	MaxKeySamples = 6, -- arg samples for inventory-ish remotes
	MaxOtherSamples = 2, -- arg samples for everything else
	MaxKeyReturns = 5, -- InvokeServer return samples for inventory-ish remotes
	MaxOtherReturns = 2,
	RequestSamples = 24, -- Remotes.Request carries the op protocol ("inv.drop" ...)
	RequestReturns = 12,
	IncomingMax = 60, -- distinct OnClientEvent remotes tracked
	IncomingKeySamples = 20, -- OnClientEvent arg samples for inventory-ish remotes / event buses
	IncomingOtherSamples = 3,
	MaxNodes = 140, -- GUI node rows (Screens tree, image slots)
	ReportMax = 32000, -- chars; mobile clipboard / paste friendly
	LogMax = 40, -- attribute / child-added ring
	LabelMax = 250, -- visible PlayerGui text rows
	ScreensMax = 24, -- active ScreenGuis listed
	GuiAttrMax = 60, -- attributes on active GUI descendants
	DescMax = 6000, -- PlayerGui descendant walk cap
	SnapEvery = 2.5, -- seconds between automatic snapshots
	Round = 2,
}

local LocalPlayer = Players.LocalPlayer
local probeSG -- forward-declared so snapshot scans can skip the probe's own GUI

-- leaf names known to be high-rate noise on Hoodside, never worth sampling
local NOISE_LEAF = {
	track = true,
	aim = true,
	ping = true,
	heartbeat = true,
}

local INVENTORY_WORDS = {
	"inventory",
	"inv",
	"item",
	"shop",
	"buy",
	"purchase",
	"equip",
	"unequip",
	"loadout",
	"gun",
	"weapon",
	"tool",
	"backpack",
	"bag",
	"storage",
	"crate",
	"case",
	"skin",
	"ammo",
	"clip",
	"own",
	"unlock",
	"garage",
	"car",
	"vehicle",
	"catalog",
	"market",
	"trade",
	"stash",
	"hotbar",
	"select",
	"slot",
	"gear",
	"supply",
	"reward",
	"claim",
	"profile",
	"data",
	"load",
	"get",
	"index",
	"list",
}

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

local function round(n)
	local m = 10 ^ CONFIG.Round
	return math.floor(n * m + 0.5) / m
end

-- property-only path walk: safe to call from inside the __namecall hook
local function safePath(inst)
	local parts = {}
	local cur = inst
	local hops = 0
	while cur ~= nil and hops < 6 do
		parts[#parts + 1] = cur.Name
		cur = cur.Parent
		hops = hops + 1
	end
	local out = {}
	for i = #parts, 1, -1 do
		out[#out + 1] = parts[i]
	end
	return table.concat(out, ".")
end

-- namecall-free formatter (only typeof / properties / table pairs)
local function fmtVal(v, depth, seen)
	depth = depth or 0
	local t = typeof and typeof(v) or type(v)
	if t == "string" then
		if #v > 100 then
			return string.format("%q..(%d chars)", v:sub(1, 100), #v)
		end
		return string.format("%q", v)
	elseif t == "number" then
		return tostring(round(v))
	elseif t == "boolean" or t == "nil" then
		return tostring(v)
	elseif t == "Vector3" then
		return string.format("V3(%.1f, %.1f, %.1f)", v.X, v.Y, v.Z)
	elseif t == "Vector2" then
		return string.format("V2(%.1f, %.1f)", v.X, v.Y)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CF(%.1f, %.1f, %.1f)", p.X, p.Y, p.Z)
	elseif t == "Instance" then
		local ok, p = pcall(safePath, v)
		return ok and p or (v.ClassName .. "?")
	elseif t == "table" then
		if depth >= 4 then
			return "{...}"
		end
		if type(seen) ~= "table" then
			seen = {}
		end
		if seen[v] then
			return "{rec}"
		end
		seen[v] = true
		local parts = {}
		local n = 0
		for k, val in pairs(v) do
			n = n + 1
			if n > 20 then
				parts[#parts + 1] = "..."
				break
			end
			local ks
			if type(k) == "string" then
				ks = k
			else
				ks = tostring(k)
			end
			parts[#parts + 1] = ks .. "=" .. fmtVal(val, depth + 1, seen)
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(v)
end

local function fmtArgs(args, maxN)
	local parts = {}
	local n = 0
	for i = 1, #args do
		n = n + 1
		if n > (maxN or 8) then
			parts[#parts + 1] = "..."
			break
		end
		local ok, s = pcall(fmtVal, args[i], 0, nil)
		parts[#parts + 1] = ok and s or "?"
	end
	return "[" .. table.concat(parts, ", ") .. "]"
end

-- first few caller frames, so an inventory op points at the script that sent it
local function stackInfo()
	if type(debug) ~= "table" or type(debug.info) ~= "function" then
		return ""
	end
	local parts = {}
	for lvl = 3, 7 do
		local ok, src, line = pcall(debug.info, lvl, "sl")
		if not ok or src == nil then
			break
		end
		parts[#parts + 1] = tostring(src) .. ":" .. tostring(line)
		if #parts >= 3 then
			break
		end
	end
	return table.concat(parts, " < ")
end

local function looksInventory(low)
	for _, w in ipairs(INVENTORY_WORDS) do
		if string.find(low, w, 1, true) then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------------
-- remote log
------------------------------------------------------------------------------
local t0 = os.clock()
local remotes = {}
local remoteOrder = {}
local invCount = 0
local remoteDropped = 0
local noiseCount = 0

local function recordRemote(path, method, args, res, stk)
	local low = string.lower(path)
	local leaf = low:match("([^%.]+)$") or low
	if NOISE_LEAF[leaf] then
		noiseCount = noiseCount + 1
		return
	end
	local req = (leaf == "request")
	local rec = remotes[path]
	if not rec then
		if #remoteOrder >= CONFIG.MaxRemotes then
			remoteDropped = remoteDropped + 1
			return
		end
		local key = looksInventory(low) or req
		rec = {
			path = path,
			low = low,
			key = key,
			req = req,
			count = 0,
			samples = {},
			returns = {},
			ops = {},
			stack = stk or "",
			first = os.clock() - t0,
		}
		remotes[path] = rec
		remoteOrder[#remoteOrder + 1] = rec
		if key then
			invCount = invCount + 1
		end
	end
	rec.count = rec.count + 1
	rec.last = os.clock() - t0
	if rec.stack == "" and stk and stk ~= "" then
		rec.stack = stk
	end
	if args and type(args[1]) == "string" then
		local op = args[1]
		if #op > 48 then
			op = op:sub(1, 48) .. "..."
		end
		rec.ops[op] = (rec.ops[op] or 0) + 1
	end
	local sampleCap
	if req then
		sampleCap = CONFIG.RequestSamples
	elseif rec.key then
		sampleCap = CONFIG.MaxKeySamples
	else
		sampleCap = CONFIG.MaxOtherSamples
	end
	if #rec.samples < sampleCap and args then
		local ok, s = pcall(fmtArgs, args, 8)
		if ok then
			rec.samples[#rec.samples + 1] = string.format("t=%.2f %s %s", rec.last, method, s)
		end
	end
	if method == "InvokeServer" then
		local retCap
		if req then
			retCap = CONFIG.RequestReturns
		elseif rec.key then
			retCap = CONFIG.MaxKeyReturns
		else
			retCap = CONFIG.MaxOtherReturns
		end
		if #rec.returns < retCap then
			local ok, s = pcall(fmtVal, res, 0, nil)
			if ok then
				rec.returns[#rec.returns + 1] = string.format("t=%.2f ret=%s", rec.last, s)
			end
		end
	end
end

local conns = {}
local function addConn(c)
	table.insert(conns, c)
	return c
end

------------------------------------------------------------------------------
-- incoming server pushes (RemoteEvent:OnClientEvent): server -> client state
-- such as inventory updates arrive here, not through FireServer/InvokeServer
------------------------------------------------------------------------------
local incoming = {}
local incomingOrder = {}
local incomingDropped = 0

local function recordIncoming(path, args)
	local low = string.lower(path)
	local leaf = low:match("([^%.]+)$") or low
	-- generic "Event" buses carry op-name first args just like Request
	local bus = (leaf == "event")
	local rec = incoming[path]
	if not rec then
		if #incomingOrder >= CONFIG.IncomingMax then
			incomingDropped = incomingDropped + 1
			return
		end
		rec = {
			path = path,
			low = low,
			bus = bus,
			key = looksInventory(low) or bus,
			count = 0,
			samples = {},
			ops = {},
			first = os.clock() - t0,
		}
		incoming[path] = rec
		incomingOrder[#incomingOrder + 1] = rec
	end
	rec.count = rec.count + 1
	rec.last = os.clock() - t0
	if args and type(args[1]) == "string" then
		local op = args[1]
		if #op > 48 then
			op = op:sub(1, 48) .. "..."
		end
		rec.ops[op] = (rec.ops[op] or 0) + 1
	end
	local cap = rec.key and CONFIG.IncomingKeySamples or CONFIG.IncomingOtherSamples
	if #rec.samples < cap and args then
		local ok, s = pcall(fmtArgs, args, 6)
		if ok then
			rec.samples[#rec.samples + 1] = string.format("t=%.2f %s", rec.last, s)
		end
	end
end

local INCOMING_HOOKED = 0

local function wireIncoming()
	local RS = game:GetService("ReplicatedStorage")
	local ok, desc = pcall(function()
		return RS:GetDescendants()
	end)
	if not ok or type(desc) ~= "table" then
		return 0
	end
	local hookedN = 0
	for _, d in ipairs(desc) do
		local cls = d.ClassName
		if cls == "RemoteEvent" or cls == "UnreliableRemoteEvent" then
			if hookedN >= 200 then
				break
			end
			local path = safePath(d)
			local cok, conn = pcall(function()
				return d.OnClientEvent:Connect(function(...)
					local args = { ... }
					pcall(recordIncoming, path, args)
				end)
			end)
			if cok and conn then
				addConn(conn)
				hookedN = hookedN + 1
			end
		end
	end
	return hookedN
end

------------------------------------------------------------------------------
-- attribute / child-added logs
------------------------------------------------------------------------------
local attrLog = {}
local childLog = {}
local attrChanged = 0
local childAdded = 0

local function pushRing(ring, line)
	ring[#ring + 1] = string.format("t=%.1f %s", os.clock() - t0, line)
	while #ring > CONFIG.LogMax do
		table.remove(ring, 1)
	end
end

local function hookAttrs(inst, label)
	if not inst then
		return
	end
	local ok, conn = pcall(function()
		return inst.AttributeChanged:Connect(function(name)
			attrChanged = attrChanged + 1
			local aok, v = pcall(function()
				return inst:GetAttribute(name)
			end)
			pushRing(attrLog, string.format("attr %s %s=%s", label, tostring(name), aok and fmtVal(v, 0, nil) or "?"))
		end)
	end)
	if ok and conn then
		addConn(conn)
	end
end

local function hookChildren(inst, label)
	if not inst then
		return
	end
	local ok, conn = pcall(function()
		return inst.ChildAdded:Connect(function(ch)
			childAdded = childAdded + 1
			pushRing(childLog, string.format("%s + %s:%s", label, ch.Name, ch.ClassName))
		end)
	end)
	if ok and conn then
		addConn(conn)
	end
end

local function wirePlayerEvents()
	hookAttrs(LocalPlayer, "Player")
	hookChildren(LocalPlayer, "Player")
	hookChildren(LocalPlayer:FindFirstChild("Backpack"), "Backpack")
	local ch = LocalPlayer.Character
	if ch then
		hookAttrs(ch, "Char")
		hookChildren(ch, "Char")
	end
	addConn(LocalPlayer.CharacterAdded:Connect(function(newCh)
		hookAttrs(newCh, "Char")
		hookChildren(newCh, "Char")
	end))
	addConn(LocalPlayer.ChildAdded:Connect(function(ch)
		if ch.Name == "Backpack" then
			hookChildren(ch, "Backpack")
		end
	end))
end

------------------------------------------------------------------------------
-- snapshot of client-visible places
------------------------------------------------------------------------------
local lastSnap = nil
local lastSnapAt = 0
local lastSnapErr = nil

local function describeChildren(root, limit)
	local out = {}
	if not root then
		return out
	end
	local ok, kids = pcall(function()
		return root:GetChildren()
	end)
	if not ok or type(kids) ~= "table" then
		return out
	end
	for _, ch in ipairs(kids) do
		if #out >= limit then
			out[#out + 1] = "..."
			break
		end
		out[#out + 1] = ch.Name .. ":" .. ch.ClassName
	end
	return out
end

local GUI_CLASSES = {
	Frame = true,
	ImageLabel = true,
	ImageButton = true,
	TextLabel = true,
	TextButton = true,
	TextBox = true,
	ViewportFrame = true,
	ScrollingFrame = true,
	CanvasGroup = true,
}

local function underProbe(inst)
	local cur = inst
	local hops = 0
	while cur ~= nil and hops < 10 do
		if cur == probeSG then
			return true
		end
		cur = cur.Parent
		hops = hops + 1
	end
	return false
end

-- the whole Visible chain up to an Enabled ScreenGui must be true
local function isShown(inst)
	local cur = inst
	local hops = 0
	local reached = false
	while cur ~= nil and hops < 12 do
		local cls = cur.ClassName
		if cls == "ScreenGui" then
			reached = true
			if cur.Enabled == false then
				return false
			end
		elseif cls == "PlayerGui" or cls == "CoreGui" then
			break
		else
			-- parents can be Folders (no Visible property); never let that throw
			local ok, vis = pcall(function()
				return cur.Visible
			end)
			if ok and vis == false then
				return false
			end
		end
		cur = cur.Parent
		hops = hops + 1
	end
	return reached
end

local function screenOf(inst)
	local cur = inst
	local hops = 0
	while cur ~= nil and hops < 12 do
		if cur.ClassName == "ScreenGui" then
			return cur
		end
		cur = cur.Parent
		hops = hops + 1
	end
	return nil
end

local function relPath(inst, top)
	local parts = {}
	local cur = inst
	local hops = 0
	while cur ~= nil and cur ~= top and hops < 8 do
		parts[#parts + 1] = cur.Name
		cur = cur.Parent
		hops = hops + 1
	end
	local out = {}
	for i = #parts, 1, -1 do
		out[#out + 1] = parts[i]
	end
	return table.concat(out, "/")
end

local function takeSnap()
	local snap = {
		at = os.clock() - t0,
		attrs = {},
		tags = {},
		playerKids = describeChildren(LocalPlayer, 40),
		backpackKids = describeChildren(LocalPlayer:FindFirstChild("Backpack"), 30),
		charKids = describeChildren(LocalPlayer.Character, 30),
		rsTotal = 0,
		rsTop = {},
		rsCandidates = {},
		labels = {},
		visibleLabels = 0,
	}
	local ok, attrs = pcall(function()
		return LocalPlayer:GetAttributes()
	end)
	if ok and type(attrs) == "table" then
		local keys = {}
		for k in pairs(attrs) do
			keys[#keys + 1] = tostring(k)
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			local v = attrs[k]
			if v == nil then
				-- key was converted to string above; read back directly
				local aok, av = pcall(function()
					return LocalPlayer:GetAttribute(k)
				end)
				v = aok and av or nil
			end
			snap.attrs[#snap.attrs + 1] = k .. "=" .. fmtVal(v, 0, nil)
		end
	end
	local tok, tags = pcall(function()
		return CollectionService:GetTags(LocalPlayer)
	end)
	if tok and type(tags) == "table" then
		for _, tag in ipairs(tags) do
			snap.tags[#snap.tags + 1] = tostring(tag)
		end
	end

	local RS = game:GetService("ReplicatedStorage")
	local rok, rkids = pcall(function()
		return RS:GetChildren()
	end)
	if rok and type(rkids) == "table" then
		snap.rsTotal = #rkids
		for _, ch in ipairs(rkids) do
			if #snap.rsTop < 60 then
				snap.rsTop[#snap.rsTop + 1] = ch.Name .. ":" .. ch.ClassName
			end
			if looksInventory(string.lower(ch.Name)) and #snap.rsCandidates < 20 then
				local kids = describeChildren(ch, 10)
				local attrsList = {}
				local aok, at = pcall(function()
					return ch:GetAttributes()
				end)
				if aok and type(at) == "table" then
					for k, v in pairs(at) do
						if #attrsList < 6 then
							attrsList[#attrsList + 1] = tostring(k) .. "=" .. fmtVal(v, 0, nil)
						end
					end
				end
				snap.rsCandidates[#snap.rsCandidates + 1] = {
					name = ch.Name .. ":" .. ch.ClassName,
					kids = kids,
					attrs = attrsList,
				}
			end
		end
	end

	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	snap.screens = {}
	snap.guiAttrs = {}
	snap.nodes = {}
	if pg then
		local gok, desc = pcall(function()
			return pg:GetDescendants()
		end)
		if gok and type(desc) == "table" then
			local visited = 0
			local attrReads = 0
			for _, d in ipairs(desc) do
				visited = visited + 1
				if visited > CONFIG.DescMax then
					break
				end
				local cls = d.ClassName
				if cls == "ScreenGui" then
					if d.Enabled ~= false and #snap.screens < CONFIG.ScreensMax then
						local nok, kids = pcall(function()
							return d:GetDescendants()
						end)
						local ok2, cnt = pcall(function()
							return #kids
						end)
						snap.screens[#snap.screens + 1] = d.Name .. ":" .. (ok2 and tostring(cnt) or "?")
					end
				elseif GUI_CLASSES[cls] and not underProbe(d) then
					local scr = screenOf(d)
					if scr ~= nil and scr.Enabled ~= false then
						if cls == "TextLabel" or cls == "TextButton" or cls == "TextBox" then
							local txt = d.Text
							if type(txt) == "string" and #txt > 0 and isShown(d) then
								txt = txt:gsub("%s+", " ")
								txt = txt:match("^%s*(.-)%s*$") or ""
								if #txt > 0 then
									snap.visibleLabels = snap.visibleLabels + 1
									if #snap.labels < CONFIG.LabelMax then
										snap.labels[#snap.labels + 1] = {
											screen = scr.Name,
											cls = cls,
											name = d.Name,
											text = txt:sub(1, 80),
										}
									end
								end
							end
						end
						-- slot/item data is often parked in attributes on frames
						if #snap.guiAttrs < CONFIG.GuiAttrMax and attrReads < 900 and isShown(d) then
							attrReads = attrReads + 1
							local aok, at = pcall(function()
								return d:GetAttributes()
							end)
							if aok and type(at) == "table" and next(at) ~= nil then
								local parts = {}
								local n = 0
								for k, v in pairs(at) do
									n = n + 1
									if n > 5 then
										parts[#parts + 1] = "..."
										break
									end
									parts[#parts + 1] = tostring(k) .. "=" .. fmtVal(v, 0, nil)
								end
								snap.guiAttrs[#snap.guiAttrs + 1] = string.format(
									"[%s] %s %s: %s",
									scr.Name,
									cls,
									relPath(d, scr),
									table.concat(parts, ", ")
								)
							end
						end
						-- structure of the backpack screen: slot frames, icons, buttons
						if #snap.nodes < CONFIG.MaxNodes and scr.Name == "Screens" then
							if
								cls == "Frame"
								or cls == "ImageLabel"
								or cls == "ImageButton"
								or cls == "ViewportFrame"
								or cls == "TextButton"
							then
								if isShown(d) then
									local img = ""
									if cls == "ImageLabel" or cls == "ImageButton" then
										local iok, im = pcall(function()
											return d.Image
										end)
										if iok and type(im) == "string" and im ~= "" then
											img = " img=" .. tostring(im:match("%d+") or im:sub(1, 60))
										end
									end
									local txt = ""
									if cls == "TextButton" then
										local tok2, tval = pcall(function()
											return d.Text
										end)
										if tok2 and type(tval) == "string" and #tval > 0 then
											tok2 = tval:gsub("%s+", " ")
											txt = " text=" .. string.format("%q", tok2:sub(1, 40))
										end
									end
									snap.nodes[#snap.nodes + 1] = string.format(
										"[%s] %s %s (%s)%s%s",
										scr.Name,
										cls,
										relPath(d, scr),
										d.Name,
										img,
										txt
									)
								end
							end
						end
					end
				end
			end
		end
	end

	lastSnap = snap
	lastSnapAt = os.clock()
	lastSnapErr = nil
end

-- never swallow a snapshot error again: past pcall-only calls reported
-- "snapshot: none yet" with no hint of what threw
local function takeSnapSafe()
	local ok, err = pcall(takeSnap)
	if not ok then
		lastSnapErr = tostring(err)
	end
	return ok
end

------------------------------------------------------------------------------
-- report
------------------------------------------------------------------------------
local function buildReport()
	local out = { "hsinvprobe report" }
	local keyCount = 0
	for _, rec in ipairs(remoteOrder) do
		if rec.key then
			keyCount = keyCount + 1
		end
	end
	out[#out + 1] = string.format(
		"remotes=%d inventory-ish=%d dropped=%d noise=%d incoming=%d incomingHooked=%d attrsChanged=%d childrenAdded=%d",
		#remoteOrder,
		keyCount,
		remoteDropped,
		noiseCount,
		#incomingOrder,
		INCOMING_HOOKED,
		attrChanged,
		childAdded
	)
	out[#out + 1] = "flow: open MOCHILA, tap an item, keep it open; equip/unequip/drop once so the server pushes state; copy while open"

	out[#out + 1] = ""
	out[#out + 1] = "== remotes (inventory-ish first, then by first seen)"
	local keyed, other = {}, {}
	for _, rec in ipairs(remoteOrder) do
		if rec.key then
			keyed[#keyed + 1] = rec
		else
			other[#other + 1] = rec
		end
	end
	local function addRec(rec)
		out[#out + 1] = string.format("  %s  x%d  t=%.1f..%.1f", rec.path, rec.count, rec.first, rec.last or rec.first)
		if rec.stack and rec.stack ~= "" then
			out[#out + 1] = "     at " .. rec.stack
		end
		if rec.ops then
			local opKeys = {}
			for op in pairs(rec.ops) do
				opKeys[#opKeys + 1] = op
			end
			if #opKeys > 0 then
				table.sort(opKeys)
				local parts = {}
				for i = 1, math.min(#opKeys, 16) do
					local op = opKeys[i]
					parts[#parts + 1] = op .. " x" .. tostring(rec.ops[op])
				end
				out[#out + 1] = "     ops: " .. table.concat(parts, ", ")
			end
		end
		for _, s in ipairs(rec.samples) do
			out[#out + 1] = "     " .. s
		end
		for _, s in ipairs(rec.returns) do
			out[#out + 1] = "     " .. s
		end
	end
	for _, rec in ipairs(keyed) do
		addRec(rec)
	end
	for _, rec in ipairs(other) do
		addRec(rec)
	end

	out[#out + 1] = ""
	out[#out + 1] = string.format("== incoming OnClientEvent (paths=%d dropped=%d)", #incomingOrder, incomingDropped)
	if #incomingOrder == 0 then
		out[#out + 1] = "  none yet - the server pushed nothing to this client while loaded"
	else
		local kIn, oIn = {}, {}
		for _, rec in ipairs(incomingOrder) do
			if rec.key then
				kIn[#kIn + 1] = rec
			else
				oIn[#oIn + 1] = rec
			end
		end
		local function addIncoming(rec)
			out[#out + 1] = string.format("  %s  x%d  t=%.1f..%.1f", rec.path, rec.count, rec.first, rec.last or rec.first)
			if rec.ops then
				local opKeys = {}
				for op in pairs(rec.ops) do
					opKeys[#opKeys + 1] = op
				end
				if #opKeys > 0 then
					table.sort(opKeys)
					local parts = {}
					for i = 1, math.min(#opKeys, 16) do
						local op = opKeys[i]
						parts[#parts + 1] = op .. " x" .. tostring(rec.ops[op])
					end
					out[#out + 1] = "     ops: " .. table.concat(parts, ", ")
				end
			end
			for _, line in ipairs(rec.samples) do
				out[#out + 1] = "     " .. line
			end
		end
		for _, rec in ipairs(kIn) do
			addIncoming(rec)
		end
		for _, rec in ipairs(oIn) do
			addIncoming(rec)
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = "== live changes"
	if #attrLog == 0 then
		out[#out + 1] = "  attributes: none"
	else
		for _, line in ipairs(attrLog) do
			out[#out + 1] = "  " .. line
		end
	end
	if #childLog == 0 then
		out[#out + 1] = "  children: none"
	else
		for _, line in ipairs(childLog) do
			out[#out + 1] = "  " .. line
		end
	end

	local s = lastSnap
	out[#out + 1] = ""
	if lastSnapErr then
		out[#out + 1] = "== snapshot FAILED: " .. lastSnapErr
	end
	if not s then
		out[#out + 1] = "== snapshot: none yet"
	else
		out[#out + 1] = string.format("== snapshot t=%.1f", s.at)
		out[#out + 1] = "  Player children: " .. (#s.playerKids > 0 and table.concat(s.playerKids, ", ") or "none")
		out[#out + 1] = "  Backpack: " .. (#s.backpackKids > 0 and table.concat(s.backpackKids, ", ") or "none")
		out[#out + 1] = "  Character: " .. (#s.charKids > 0 and table.concat(s.charKids, ", ") or "none")
		out[#out + 1] = "  Player tags: " .. (#s.tags > 0 and table.concat(s.tags, ", ") or "none")
		out[#out + 1] = "  Player attrs: " .. (#s.attrs > 0 and table.concat(s.attrs, ", ") or "none")
		out[#out + 1] = string.format("  ReplicatedStorage children=%d top=%s", s.rsTotal, #s.rsTop > 0 and table.concat(s.rsTop, ", ") or "none")
		if #s.rsCandidates == 0 then
			out[#out + 1] = "  RS inventory-ish folders: none"
		else
			for _, c in ipairs(s.rsCandidates) do
				out[#out + 1] = "  RS candidate " .. c.name
				out[#out + 1] = "     kids: " .. (#c.kids > 0 and table.concat(c.kids, ", ") or "none")
				if #c.attrs > 0 then
					out[#out + 1] = "     attrs: " .. table.concat(c.attrs, ", ")
				end
			end
		end
		out[#out + 1] = "  active ScreenGuis: " .. (#s.screens > 0 and table.concat(s.screens, ", ") or "none")
		out[#out + 1] = string.format("  PlayerGui visible texts=%d (showing %d)", s.visibleLabels, #s.labels)
		for _, l in ipairs(s.labels) do
			out[#out + 1] = string.format("     [%s] %s %s: %s", l.screen, l.cls, l.name, l.text)
		end
		if #s.guiAttrs > 0 then
			out[#out + 1] = "  GUI instance attrs:"
			for _, line in ipairs(s.guiAttrs) do
				out[#out + 1] = "     " .. line
			end
		end
		if #s.nodes > 0 then
			out[#out + 1] = string.format("  GUI nodes (Screens tree, showing %d):", #s.nodes)
			for _, line in ipairs(s.nodes) do
				out[#out + 1] = "     " .. line
			end
		end
	end

	local txt = table.concat(out, "\n")
	if #txt > CONFIG.ReportMax then
		txt = txt:sub(1, CONFIG.ReportMax) .. "\n...(truncated)"
	end
	return txt
end
getgenv().hsinvprobe_report = buildReport
getgenv().hsinvprobe_snap = function()
	takeSnapSafe()
end

------------------------------------------------------------------------------
-- hooks (forward FIRST, then record; recorder is namecall-free + pcall'd)
------------------------------------------------------------------------------
local mt
local originalNamecall
local wrapper
local packFn = table.pack
local unpackFn = table.unpack or unpack

local function installHooks()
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
	wrapper = wrap(function(self, ...)
		local method = getnamecallmethod()
		if method == "FireServer" or method == "InvokeServer" then
			local cls = self.ClassName
			if cls == "RemoteEvent" or cls == "RemoteFunction" then
				local path = safePath(self)
				local leaf = string.lower(path):match("([^%.]+)$") or ""
				if NOISE_LEAF[leaf] then
					noiseCount = noiseCount + 1
					return originalNamecall(self, ...)
				end
				local args = { ... }
				local stk = ""
				if leaf == "request" or looksInventory(string.lower(path)) then
					stk = stackInfo()
				end
				if method == "InvokeServer" and packFn then
					-- preserve every return value the remote function hands back
					local res = packFn(originalNamecall(self, ...))
					pcall(recordRemote, path, method, args, res[1], stk)
					return unpackFn(res, 1, res.n or #res)
				end
				local res = originalNamecall(self, ...)
				pcall(recordRemote, path, method, args, res, stk)
				return res
			end
		end
		return originalNamecall(self, ...)
	end)
	setreadonly(mt, false)
	mt.__namecall = wrapper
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

local statusLabel
local bodyLabel
local refreshPreview

local function buildUi()
	local dest = game:GetService("CoreGui")
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and hui then
		dest = hui
	end
	ok = pcall(function()
		probeSG = Instance.new("ScreenGui")
		probeSG.Name = "hsinvprobe"
		probeSG.ResetOnSpawn = false
		probeSG.DisplayOrder = 341
		probeSG.Parent = dest
	end)
	if not ok or not probeSG then
		probeSG = Instance.new("ScreenGui")
		probeSG.Name = "hsinvprobe"
		probeSG.ResetOnSpawn = false
		probeSG.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	local root = make("Frame", {
		Size = UDim2.new(0, 330, 0, 230),
		Position = UDim2.new(0, 8, 0, 60),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		Active = false, -- never steal focus from the game's key handling
	}, probeSG)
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
		Text = "hsinvprobe: open inventory, then copy",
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

	local snapBtn = make("TextButton", {
		Size = UDim2.new(0, 70, 0, 20),
		Position = UDim2.new(0, 8, 0, 32),
		BackgroundColor3 = Color3.fromRGB(40, 70, 100),
		BorderSizePixel = 0,
		Text = "snap",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, root)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, snapBtn)

	bodyLabel = make("TextLabel", {
		Size = UDim2.new(1, -12, 1, -62),
		Position = UDim2.fromOffset(6, 56),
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
		probeSG.Enabled = false
	end)
	snapBtn.MouseButton1Click:Connect(function()
		takeSnapSafe()
		refreshPreview()
	end)
	copyBtn.MouseButton1Click:Connect(function()
		takeSnapSafe()
		local report = buildReport()
		local wrote = false
		if type(writefile) == "function" then
			wrote = pcall(writefile, "hsinvprobe.txt", report)
		end
		if report ~= "" and copyText(report) then
			statusLabel.Text = string.format("copied %d chars%s", #report, wrote and " + file" or "")
		else
			statusLabel.Text = "copy failed - screenshot instead"
		end
	end)
end

refreshPreview = function()
	local keyCount = 0
	for _, rec in ipairs(remoteOrder) do
		if rec.key then
			keyCount = keyCount + 1
		end
	end
	local lines = {}
	lines[#lines + 1] = string.format(
		"remotes %d, inv-ish %d, incoming %d, attrs %d, children %d, snap t=%s",
		#remoteOrder,
		keyCount,
		#incomingOrder,
		attrChanged,
		childAdded,
		lastSnap and string.format("%.1f", lastSnap.at) or "-"
	)
	lines[#lines + 1] = "open MOCHILA, tap item, equip/drop once, copy while open"
	lines[#lines + 1] = "last remotes:"
	local start = math.max(1, #remoteOrder - 4)
	if #remoteOrder == 0 then
		lines[#lines + 1] = "  none yet"
	else
		for i = start, #remoteOrder do
			local rec = remoteOrder[i]
			lines[#lines + 1] = string.format("  %s%s x%d", rec.key and "* " or "  ", rec.path:sub(-34), rec.count)
		end
	end
	if bodyLabel then
		bodyLabel.Text = table.concat(lines, "\n")
	end
	if statusLabel and statusLabel.Text:find("hsinvprobe:") then
		if #remoteOrder > 0 or (lastSnap and #lastSnap.labels > 0) then
			statusLabel.Text = string.format("hsinvprobe: %d remotes, %d UI texts", #remoteOrder, lastSnap and #lastSnap.labels or 0)
		end
	end
end

------------------------------------------------------------------------------
-- lifecycle
------------------------------------------------------------------------------
local function unload()
	if not getgenv().hsinvprobe_loaded then
		return
	end
	getgenv().hsinvprobe_loaded = nil
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	conns = {}
	if mt and originalNamecall and wrapper then
		pcall(function()
			setreadonly(mt, false)
			-- only unpatch if nothing (e.g. hsaim) wrapped on top of us
			if mt.__namecall == wrapper then
				mt.__namecall = originalNamecall
			end
			setreadonly(mt, true)
		end)
	end
	if probeSG then
		probeSG:Destroy()
		probeSG = nil
	end
	getgenv().hsinvprobe_report = nil
	getgenv().hsinvprobe_snap = nil
	print("[hsinvprobe] unloaded")
end
getgenv().hsinvprobe_unload = unload
getgenv().hsinvprobe_open = function()
	if probeSG then
		probeSG.Enabled = not probeSG.Enabled
	end
end

buildUi()
wirePlayerEvents()
INCOMING_HOOKED = wireIncoming()
local hooked = installHooks()
takeSnapSafe()

addConn(UserInputService.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.End then
		unload()
	end
end))

task.spawn(function()
	local nextSnap = os.clock() + CONFIG.SnapEvery
	while getgenv().hsinvprobe_loaded do
		if os.clock() >= nextSnap then
			nextSnap = os.clock() + CONFIG.SnapEvery
			takeSnapSafe()
		end
		pcall(refreshPreview)
		task.wait(0.5)
	end
end)

print("[hsinvprobe] v5 loaded - hook=" .. tostring(hooked) .. ", incoming=" .. tostring(INCOMING_HOOKED) .. ", open MOCHILA, tap item, copy, END unload")
if not hooked then
	print("[hsinvprobe] namecall hook failed; remote args/returns will be empty, snapshot still works")
end
