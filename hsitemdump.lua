-- hsitemdump.lua
-- probe for world pickups. answers "what is an item when i collect it":
-- the model/part that vanishes next to me, its attributes and hierarchy, the
-- ProximityPrompt it used, the remotes that fired, and the carried push diff
-- that gained the item. load, walk up to / collect a few items, tap copy.
--
-- does not decompile anything. namecall hook only records FireServer /
-- InvokeServer calls and forwards first.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ProximityPromptService = game:GetService("ProximityPromptService")

if getgenv().hsitemdump_loaded then
	local oldUnload = getgenv().hsitemdump_unload
	if type(oldUnload) == "function" then
		pcall(oldUnload)
	else
		warn("[hsitemdump] already loaded")
		return
	end
end
getgenv().hsitemdump_loaded = true

local CONFIG = {
	NEAR_RANGE = 55, -- studs: item-ish models tracked in the near list
	PICKUP_RANGE = 22, -- studs: vanished-within from player counts as collected
	SCAN_INTERVAL = 0.4, -- seconds between near scans
	SCAN_NODES = 900, -- workspace BFS node cap per scan
	SCAN_DEPTH = 3,
	MAX_NEAR = 40, -- near items kept per scan
	MAX_PICKED = 24,
	MAX_PUSHES = 24,
	MAX_PROMPTS = 20,
	MAX_REMOTES = 80,
	MAX_NOISE = 200,
	MAX_ARGS = 6,
	STACK_DEPTH = 7,
	DUMP_DEPTH = 4,
	DUMP_NODES = 90,
	CORRELATE_WINDOW = 3.0, -- picked <-> carried push / prompt seconds apart
	REPORT_MAX = 30000,
	PICKED_DEDUPE = 5.0,
}

local LocalPlayer = Players.LocalPlayer
local t0 = os.clock()

local itemCatalog = {}
local carCatalog = {}

local function buildCatalog()
	local ok, rs = pcall(function()
		return game:GetService("ReplicatedStorage")
	end)
	if not ok or not rs then
		return
	end
	local function readFolder(name, into)
		local okF, folder = pcall(function()
			return rs:FindFirstChild(name)
		end)
		if not okF or not folder then
			return
		end
		local okK, kids = pcall(function()
			return folder:GetChildren()
		end)
		if okK and type(kids) == "table" then
			for _, ch in ipairs(kids) do
				local nm = string.lower(ch.Name)
				if nm ~= "" then
					into[nm] = true
				end
			end
		end
	end
	for _, name in ipairs({ "ToolModels", "WeaponModels", "MeleeModels", "GoodsModels", "FishModels" }) do
		readFolder(name, itemCatalog)
	end
	readFolder("CarBodies", carCatalog)
end

-----------------------------------------------------------------------------
-- formatting (safe to call inside the namecall hook: property reads only)
-----------------------------------------------------------------------------
local function shortStr(s, n)
	if #s > n then
		return string.format("%q..(%d)", string.sub(s, 1, n), #s)
	end
	return string.format("%q", s)
end

local function fmtVal(v, depth, seen)
	depth = depth or 0
	local t = typeof(v)
	if t == "string" then
		return shortStr(v, 60)
	elseif t == "number" then
		if v == math.floor(v) then
			return tostring(v)
		end
		return string.format("%.2f", v)
	elseif t == "boolean" or t == "nil" then
		return tostring(v)
	elseif t == "Vector3" then
		return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
	elseif t == "Vector2" then
		return string.format("V2(%.1f,%.1f)", v.X, v.Y)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
	elseif t == "Instance" then
		local ok, n = pcall(function()
			return v.Name
		end)
		local okC, c = pcall(function()
			return v.ClassName
		end)
		return "<" .. (okC and c or "?") .. ":" .. (ok and n or "?") .. ">"
	elseif t == "table" then
		if depth >= 3 then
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
			if n > 12 then
				parts[#parts + 1] = "..."
				break
			end
			local ks = type(k) == "string" and k or tostring(k)
			parts[#parts + 1] = ks .. "=" .. fmtVal(val, depth + 1, seen)
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(v)
end

local function pathOf(inst, hops)
	local parts = {}
	local cur = inst
	local n = 0
	while cur ~= nil and n < (hops or 6) do
		local okN, nm = pcall(function()
			return cur.Name
		end)
		parts[#parts + 1] = okN and tostring(nm) or "?"
		local okP, par = pcall(function()
			return cur.Parent
		end)
		if not okP then
			break
		end
		cur = par
		n = n + 1
	end
	local out = {}
	for i = #parts, 1, -1 do
		out[#out + 1] = parts[i]
	end
	return table.concat(out, ".")
end

local function stackOf(depth)
	local out = {}
	for lvl = 3, depth or CONFIG.STACK_DEPTH do
		local okS, src = pcall(debug.info, lvl, "s")
		if not okS or type(src) ~= "string" or src == "" then
			break
		end
		if not string.find(src, "hsitemdump", 1, true) then
			local okL, line = pcall(debug.info, lvl, "l")
			out[#out + 1] = src .. ":" .. tostring(okL and line or "?")
			if #out >= 3 then
				break
			end
		end
	end
	return table.concat(out, " < ")
end

local function sortedAttrString(inst, maxN)
	local ok, attrs = pcall(function()
		return inst:GetAttributes()
	end)
	if not ok or type(attrs) ~= "table" then
		return ""
	end
	local keys = {}
	for k in pairs(attrs) do
		keys[#keys + 1] = k
	end
	if #keys == 0 then
		return ""
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local parts = {}
	for i, k in ipairs(keys) do
		if maxN and i > maxN then
			parts[#parts + 1] = "..."
			break
		end
		parts[#parts + 1] = tostring(k) .. "=" .. fmtVal(attrs[k], 0, nil)
	end
	return table.concat(parts, ", ")
end

-----------------------------------------------------------------------------
-- instance tree dump (regular callback code, methods allowed)
-----------------------------------------------------------------------------
local function partProps(inst)
	local pieces = {}
	local okP, pos = pcall(function()
		return inst.Position
	end)
	if okP and typeof(pos) == "Vector3" then
		pieces[#pieces + 1] = string.format("pos=(%.1f,%.1f,%.1f)", pos.X, pos.Y, pos.Z)
	end
	local okS, size = pcall(function()
		return inst.Size
	end)
	if okS and typeof(size) == "Vector3" then
		pieces[#pieces + 1] = string.format("size=(%.1f,%.1f,%.1f)", size.X, size.Y, size.Z)
	end
	for _, prop in ipairs({ "Transparency", "CanCollide", "Anchored" }) do
		local ok, v = pcall(function()
			return inst[prop]
		end)
		if ok and v ~= nil then
			pieces[#pieces + 1] = prop:sub(1, 4) .. "=" .. tostring(v)
		end
	end
	return pieces
end

local function extraProps(inst)
	local cls = inst.ClassName
	local pieces = {}
	local function add(label, prop)
		local ok, v = pcall(function()
			return inst[prop]
		end)
		if ok and type(v) == "string" and v ~= "" then
			pieces[#pieces + 1] = label .. "=" .. shortStr(v, 60)
		elseif ok and type(v) == "number" then
			pieces[#pieces + 1] = label .. "=" .. tostring(v)
		elseif ok and type(v) == "boolean" then
			pieces[#pieces + 1] = label .. "=" .. tostring(v)
		end
	end
	if cls == "ProximityPrompt" then
		add("action", "ActionText")
		add("object", "ObjectText")
		add("hold", "HoldDuration")
		add("maxDist", "MaxActivationDistance")
		add("key", "KeyboardKeyCode")
		add("clickable", "ClickablePrompt")
		add("exclusivity", "Exclusivity")
	elseif cls == "Tool" then
		add("tooltip", "Tooltip")
		add("requiresHandle", "RequiresHandle")
		add("canBeDropped", "CanBeDropped")
	elseif cls == "Accessory" then
		add("type", "AccessoryType")
	elseif cls == "ClickDetector" then
		add("maxDist", "MaxActivationDistance")
	elseif cls == "Decal" or cls == "Texture" then
		add("tex", "Texture")
	elseif cls == "MeshPart" then
		add("mesh", "MeshId")
		add("tex", "TextureID")
	elseif cls == "SpecialMesh" then
		add("mesh", "MeshId")
		add("type", "MeshType")
	elseif cls == "StringValue" or cls == "ObjectValue" then
		local ok, v = pcall(function()
			return inst.Value
		end)
		if ok and v ~= nil then
			pieces[#pieces + 1] = "value=" .. fmtVal(v, 0, nil)
		end
	end
	return pieces
end

local function dumpTree(root)
	local lines = {}
	local nodes = 0
	local function walk(inst, depth, indent)
		if nodes >= CONFIG.DUMP_NODES then
			return
		end
		nodes = nodes + 1
		local parts = { indent .. inst.Name .. " [" .. inst.ClassName .. "]" }
		if inst:IsA("BasePart") then
			local pp = partProps(inst)
			if #pp > 0 then
				parts[#parts + 1] = table.concat(pp, " ")
			end
		else
			local ep = extraProps(inst)
			if #ep > 0 then
				parts[#parts + 1] = table.concat(ep, " ")
			end
		end
		local at = sortedAttrString(inst, 10)
		if at ~= "" then
			parts[#parts + 1] = "attrs{" .. at .. "}"
		end
		lines[#lines + 1] = table.concat(parts, "  ")
		if depth >= CONFIG.DUMP_DEPTH then
			local okK, kids = pcall(function()
				return inst:GetChildren()
			end)
			if okK and type(kids) == "table" and #kids > 0 then
				lines[#lines + 1] = indent .. "  ..."
			end
			return
		end
		local okK, kids = pcall(function()
			return inst:GetChildren()
		end)
		if okK and type(kids) == "table" then
			for _, ch in ipairs(kids) do
				if nodes >= CONFIG.DUMP_NODES then
					lines[#lines + 1] = indent .. "  ..."
					break
				end
				walk(ch, depth + 1, indent .. "  ")
			end
		end
	end
	local ok = pcall(walk, root, 0, "")
	if not ok then
		return "(dump failed)"
	end
	return table.concat(lines, "\n")
end

-----------------------------------------------------------------------------
-- state
-----------------------------------------------------------------------------
local picked = {}
local pickedCount = 0
local pickedDedupe = {}
local nearItems = {}
local nearSnapshot = {}

local carriedPushes = {}
local carriedPushCount = 0
local prevCarried = nil
local prevPayload = nil
local carriedTotal = 0
local carriedHook = false

local prompts = {}
local promptCount = 0

local remoteLog = {}
local remoteCount = 0
local noiseCount = 0

local lastScanAt = 0
local lastError = nil
local conns = {}

-----------------------------------------------------------------------------
-- item classification / near scan
-----------------------------------------------------------------------------
local function getHRP()
	local ch = LocalPlayer.Character
	if not ch then
		return nil
	end
	local hrp = ch:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function catMatch(nm)
	if itemCatalog[nm] then
		return true
	end
	local base = nm:match("^(.-)_%d+$")
	if base and itemCatalog[base] then
		return true
	end
	return false
end

local function hasHumanoidDesc(inst)
	local ok, hum = pcall(function()
		return inst:FindFirstChildOfClass("Humanoid")
	end)
	if ok and hum then
		return true
	end
	ok, hum = pcall(function()
		return inst:FindFirstChildWhichIsA("Humanoid", true)
	end)
	return ok and hum ~= nil
end

local function isVehicleLike(inst)
	local ok, seat = pcall(function()
		return inst:FindFirstChildWhichIsA("VehicleSeat", true)
	end)
	if ok and seat then
		return true
	end
	local nm = string.lower(inst.Name)
	if carCatalog[nm] then
		return true
	end
	local base = nm:match("^(.-)_%d+$")
	return base ~= nil and carCatalog[base] == true
end

local LOOT_WORDS = {
	"item", "items", "drop", "drops", "loot", "pickup", "pickups",
	"goods", "supply", "supplies", "crate", "crates", "bag", "bags",
	"sack", "sacks", "collect", "collectable", "collectible", "worlditem",
}

local function ancestorLooksLooty(inst)
	local cur = inst.Parent
	local hops = 0
	while cur ~= nil and cur ~= workspace and hops < 4 do
		local nm = string.lower(cur.Name)
		for _, w in ipairs(LOOT_WORDS) do
			if string.find(nm, w, 1, true) then
				return true
			end
		end
		cur = cur.Parent
		hops = hops + 1
	end
	return false
end

local function itemish(inst)
	local cls = inst.ClassName
	if cls == "Tool" or cls == "Accessory" then
		return true
	end
	local nm = string.lower(inst.Name)
	if catMatch(nm) then
		return true
	end
	local okP, prompt = pcall(function()
		return inst:FindFirstChildWhichIsA("ProximityPrompt", true)
			or inst:FindFirstChildWhichIsA("ClickDetector", true)
	end)
	if okP and prompt then
		return true
	end
	if sortedAttrString(inst, 1) ~= "" then
		return true
	end
	if ancestorLooksLooty(inst) then
		return true
	end
	return false
end

local function itemPos(inst)
	if inst:IsA("BasePart") then
		return inst.Position
	end
	local ok, p = pcall(function()
		return inst:GetPivot().Position
	end)
	if ok and typeof(p) == "Vector3" then
		return p
	end
	local okP, part = pcall(function()
		return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
	end)
	if okP and part then
		local ok2, pos = pcall(function()
			return part.Position
		end)
		if ok2 then
			return pos
		end
	end
	return nil
end

local function scanNear()
	local hrp = getHRP()
	if not hrp then
		nearItems = {}
		return
	end
	local hrpPos = hrp.Position
	local ownChar = LocalPlayer.Character
	local found = {}
	local count = 0
	local queue = {}
	local okK, kids = pcall(function()
		return workspace:GetChildren()
	end)
	if not okK or type(kids) ~= "table" then
		return
	end
	for _, ch in ipairs(kids) do
		if ch ~= ownChar and not ch:IsA("BasePart") then
			queue[#queue + 1] = { inst = ch, depth = 0 }
		end
	end
	local head = 1
	local scanned = 0
	while head <= #queue and scanned < CONFIG.SCAN_NODES and count < CONFIG.MAX_NEAR do
		local node = queue[head]
		head = head + 1
		local inst = node.inst
		if inst and inst.Parent then
			local cls = inst.ClassName
			if cls == "Model" or cls == "Tool" or cls == "Accessory" then
				scanned = scanned + 1
				local skip = hasHumanoidDesc(inst) or isVehicleLike(inst)
				if not skip then
					local pos = itemPos(inst)
					if pos then
						local dist = (pos - hrpPos).Magnitude
						if dist <= CONFIG.NEAR_RANGE then
							local isItem = itemish(inst)
							if isItem then
								count = count + 1
								local rec = nearItems[inst]
								if not rec then
									rec = {
										inst = inst,
										path = pathOf(inst, 5),
										dist = dist,
										pos = pos,
										dump = dumpTree(inst),
										firstSeen = os.clock(),
									}
								else
									rec.dist = dist
									rec.pos = pos
								end
								rec.lastSeen = os.clock()
								found[inst] = rec
							elseif node.depth < CONFIG.SCAN_DEPTH then
								local okC, ckids = pcall(function()
									return inst:GetChildren()
								end)
								if okC and type(ckids) == "table" then
									for _, c in ipairs(ckids) do
										if not c:IsA("BasePart") then
											queue[#queue + 1] = { inst = c, depth = node.depth + 1 }
										end
									end
								end
							end
						end
					end
				end
			elseif (cls == "Folder" or cls == "Configuration") and node.depth < CONFIG.SCAN_DEPTH then
				local okC, ckids = pcall(function()
					return inst:GetChildren()
				end)
				if okC and type(ckids) == "table" then
					for _, c in ipairs(ckids) do
						if not c:IsA("BasePart") then
							queue[#queue + 1] = { inst = c, depth = node.depth + 1 }
						end
					end
				end
			end
		end
	end

	local now = os.clock()
	for inst, rec in pairs(nearItems) do
		if not found[inst] then
			nearItems[inst] = nil
			local hrpNow = getHRP()
			local hrpNowPos = hrpNow and hrpNow.Position or nil
			local distNow = hrpNowPos and (rec.pos - hrpNowPos).Magnitude or 999
			if hrpNowPos and distNow <= CONFIG.PICKUP_RANGE then
				local parentNow = nil
				pcall(function()
					parentNow = inst.Parent
				end)
				local stillInWs = false
				if parentNow ~= nil then
					local okD, inWs = pcall(function()
						return inst:IsDescendantOf(workspace)
					end)
					stillInWs = okD and inWs == true
				end
				if not stillInWs then
					local dkey = rec.path
					local last = pickedDedupe[dkey]
					if not last or os.clock() - last > CONFIG.PICKED_DEDUPE then
						pickedDedupe[dkey] = os.clock()
						pickedCount = pickedCount + 1
						picked[#picked + 1] = {
							n = pickedCount,
							t = now - t0,
							dist = distNow,
							path = rec.path,
							parentNow = parentNow and parentNow.Name or nil,
							dump = rec.dump or "(no dump)",
							pushN = nil,
							pushT = nil,
						}
						if #picked > CONFIG.MAX_PICKED then
							table.remove(picked, 1)
						end
					end
				end
			end
		end
	end
	for inst, rec in pairs(found) do
		nearItems[inst] = rec
	end
	-- drop stale entries (scan cap / unknown)
	for inst in pairs(nearItems) do
		if not found[inst] and (nearItems[inst].lastSeen and now - nearItems[inst].lastSeen > 2.5) then
			nearItems[inst] = nil
		end
	end
	nearSnapshot = found
	-- annotate picked with the nearest new carried push if not yet matched
	for _, pk in ipairs(picked) do
		if pk.pushN == nil then
			for _, push in ipairs(carriedPushes) do
				if push.hasNew and push.t >= pk.t - CONFIG.CORRELATE_WINDOW and push.t <= pk.t + CONFIG.CORRELATE_WINDOW then
					pk.pushN = push.n
					pk.pushT = push.t
					break
				end
			end
		end
	end
end

-----------------------------------------------------------------------------
-- carried push listener (Remotes.Data -> "carried")
-----------------------------------------------------------------------------
local function itemLine(v, maxFields)
	local keys = {}
	for k, val in pairs(v) do
		if type(k) == "string" and type(val) ~= "table" then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	local parts = {}
	for i, k in ipairs(keys) do
		if maxFields and i > maxFields then
			parts[#parts + 1] = "..."
			break
		end
		parts[#parts + 1] = k .. "=" .. fmtVal(v[k], 0, nil)
	end
	return table.concat(parts, ", ")
end

local function itemSig(v)
	return table.concat({
		tostring(v.key), tostring(v.kind), tostring(v.id), tostring(v.seq),
		tostring(v.qty), tostring(v.ammo), tostring(v.dur), tostring(v.hp),
	}, "|")
end

local function flattenCarried(payload)
	local map = {}
	if type(payload) ~= "table" then
		return map
	end
	for k, v in pairs(payload) do
		if type(k) == "string" and type(v) == "table" and (v.key or v.id or v.kind) then
			local low = string.lower(k)
			if low:match("^e%d+$") or low:match("^b%d+$") then
				map[low] = v
			end
		end
	end
	if type(payload.backpack) == "table" then
		for k, v in pairs(payload.backpack) do
			if type(v) == "table" and (v.key or v.id or v.kind) then
				local slot
				if type(k) == "number" then
					slot = "b" .. tostring(k)
				else
					slot = tostring(k)
				end
				map[slot] = v
			end
		end
	end
	return map
end

local function onCarried(payload)
	if type(payload) ~= "table" then
		return
	end
	local now = os.clock()
	local map = flattenCarried(payload)
	local size = tonumber(payload.size) or 14
	local used = 0
	for _ in pairs(map) do
		used = used + 1
	end
	carriedTotal = carriedTotal + 1
	carriedPushCount = carriedPushCount + 1
	local entry = {
		n = carriedPushCount,
		t = now - t0,
		size = size,
		used = used,
		lines = {},
		hasNew = false,
	}
	if prevCarried == nil then
		entry.lines[#entry.lines + 1] = string.format("baseline  size=%d used=%d", size, used)
		local slots = {}
		for slot in pairs(map) do
			slots[#slots + 1] = slot
		end
		table.sort(slots)
		for _, slot in ipairs(slots) do
			local v = map[slot]
			entry.hasNew = true
			entry.lines[#entry.lines + 1] = string.format("  base %s: %s", slot, itemLine(v, 12))
		end
		if used == 0 then
			entry.lines[#entry.lines + 1] = "  (empty)"
		end
	else
		local slots = {}
		for slot in pairs(map) do
			slots[#slots + 1] = slot
		end
		for slot in pairs(prevCarried) do
			if not map[slot] then
				slots[#slots + 1] = slot
			end
		end
		table.sort(slots)
		for _, slot in ipairs(slots) do
			local cur = map[slot]
			local old = prevCarried[slot]
			if cur and not old then
				entry.hasNew = true
				entry.lines[#entry.lines + 1] = string.format("  + NEW     %s: %s", slot, itemLine(cur, 14))
			elseif old and not cur then
				entry.lines[#entry.lines + 1] = string.format("  - REMOVED %s: %s", slot, itemLine(old, 8))
			elseif cur and old and itemSig(cur) ~= itemSig(old) then
				entry.lines[#entry.lines + 1] = string.format("  ~ CHANGED %s: %s", slot, itemLine(cur, 14))
				entry.lines[#entry.lines + 1] = string.format("            was: %s", itemLine(old, 14))
			end
		end
		if #entry.lines == 0 then
			entry.lines[#entry.lines + 1] = "  (no slot change)"
		end
	end
	-- annotate picked within window
	for _, pk in ipairs(picked) do
		if pk.pushN == nil and entry.hasNew and math.abs(entry.t - pk.t) <= CONFIG.CORRELATE_WINDOW then
			pk.pushN = entry.n
			pk.pushT = entry.t
		end
	end
	prevCarried = map
	prevPayload = payload
	carriedPushes[#carriedPushes + 1] = entry
	if #carriedPushes > CONFIG.MAX_PUSHES then
		table.remove(carriedPushes, 1)
	end
end

local function wireCarried()
	local ok, rs = pcall(function()
		return game:GetService("ReplicatedStorage")
	end)
	if not ok or not rs then
		return false
	end
	local okD, data = pcall(function()
		return rs.Remotes.Data
	end)
	if not okD or not data then
		return false
	end
	local okC, conn = pcall(function()
		return data.OnClientEvent:Connect(function(...)
			local args = { ... }
			if args[1] == "carried" then
				pcall(onCarried, args[2])
			end
		end)
	end)
	if okC and conn then
		conns[#conns + 1] = conn
		return true
	end
	return false
end

-----------------------------------------------------------------------------
-- proximity prompt log
-----------------------------------------------------------------------------
local function onPrompt(prompt)
	if not prompt then
		return
	end
	promptCount = promptCount + 1
	local info = {
		n = promptCount,
		t = os.clock() - t0,
		path = pathOf(prompt, 6),
		parts = {},
	}
	local function add(label, prop)
		local ok, v = pcall(function()
			return prompt[prop]
		end)
		if ok and v ~= nil then
			info.parts[#info.parts + 1] = label .. "=" .. fmtVal(v, 0, nil)
		end
	end
	add("action", "ActionText")
	add("object", "ObjectText")
	add("hold", "HoldDuration")
	add("maxDist", "MaxActivationDistance")
	add("key", "KeyboardKeyCode")
	add("clickable", "ClickablePrompt")
	local at = sortedAttrString(prompt, 8)
	if at ~= "" then
		info.parts[#info.parts + 1] = "attrs{" .. at .. "}"
	end
	prompts[#prompts + 1] = info
	if #prompts > CONFIG.MAX_PROMPTS then
		table.remove(prompts, 1)
	end
end

-----------------------------------------------------------------------------
-- namecall hook: FireServer / InvokeServer calls (forward first, namecall-free)
-----------------------------------------------------------------------------
local originalNamecall
local wrapperFn
local restoring = false
local hooked = false

local NOISE_LEAF = {
	track = true,
	aim = true,
	ping = true,
	heartbeat = true,
}

local function recordRemote(self, method, ...)
	local argc = select("#", ...)
	local args = {}
	local shown = math.min(argc, CONFIG.MAX_ARGS)
	for i = 1, shown do
		local v = select(i, ...)
		local ok, s = pcall(fmtVal, v, 0, nil)
		args[i] = ok and s or "?"
	end
	if argc > shown then
		args[#args + 1] = "..."
	end
	remoteCount = remoteCount + 1
	remoteLog[#remoteLog + 1] = {
		t = os.clock() - t0,
		path = pathOf(self, 5),
		method = method,
		text = table.concat(args, ", "),
		stack = stackOf(6),
	}
	if #remoteLog > CONFIG.MAX_REMOTES then
		table.remove(remoteLog, 1)
	end
end

local function namecallHook(self, ...)
	local method = getnamecallmethod()
	if not restoring and (method == "FireServer" or method == "InvokeServer") then
		local okP, path = pcall(pathOf, self, 5)
		local leaf = okP and type(path) == "string" and (string.lower(path):match("([^%.]+)$") or "") or ""
		if NOISE_LEAF[leaf] then
			noiseCount = noiseCount + 1
			if noiseCount > CONFIG.MAX_NOISE then
				noiseCount = 0
			end
			return originalNamecall(self, ...)
		end
		-- forward FIRST so the game's remote returns normally
		if method == "InvokeServer" and type(table.pack) == "function" then
			local res = table.pack(originalNamecall(self, ...))
			pcall(recordRemote, self, method, ...)
			return table.unpack(res, 1, res.n or #res)
		end
		local res = originalNamecall(self, ...)
		pcall(recordRemote, self, method, ...)
		return res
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
	wrapperFn = wrap(namecallHook)
	if type(hookmetamethod) == "function" then
		local ok, orig = pcall(hookmetamethod, game, "__namecall", wrapperFn)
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
		raw.__namecall = wrapperFn
		setreadonly(raw, true)
		return true
	end
	return false
end

-----------------------------------------------------------------------------
-- report
-----------------------------------------------------------------------------
local function buildReport()
	local out = { "hsitemdump report" }
	out[#out + 1] = string.format(
		"t=%.1f near=%d picked=%d carriedPushes=%d carriedTotal=%d prompts=%d remotes=%d noise=%d hook=%s carriedHook=%s catalog=%d carCatalog=%d",
		os.clock() - t0, #nearItems, #picked, #carriedPushes, carriedTotal, #prompts, #remoteLog, noiseCount,
		tostring(hooked), tostring(carriedHook), (function()
			local n = 0
			for _ in pairs(itemCatalog) do
				n = n + 1
			end
			return n
		end)(), (function()
			local n = 0
			for _ in pairs(carCatalog) do
				n = n + 1
			end
			return n
		end)()
	)
	out[#out + 1] = "flow: load, walk up to an item (it appears in near), collect it, repeat, copy."

	out[#out + 1] = ""
	out[#out + 1] = string.format("== picked up (vanished near player) (%d)", #picked)
	if #picked == 0 then
		out[#out + 1] = "  none yet - stand next to an item and collect it"
	else
		for _, pk in ipairs(picked) do
			local head = string.format("  #%d t=%.2f dist=%.1f %s", pk.n, pk.t, pk.dist, pk.path)
			if pk.pushN then
				head = head .. string.format("  -> carried push #%d (dt=%.2fs)", pk.pushN, pk.pushT - pk.t)
			end
			out[#out + 1] = head
			local treeLines = string.split(pk.dump, "\n")
			for _, line in ipairs(treeLines) do
				out[#out + 1] = "      " .. line
			end
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = string.format("== carried pushes (Remotes.Data \"carried\") (%d)", #carriedPushes)
	if #carriedPushes == 0 then
		out[#out + 1] = "  none yet - no carried push arrived while loaded"
	else
		for _, push in ipairs(carriedPushes) do
			out[#out + 1] = string.format("  push #%d t=%.2f size=%d used=%d", push.n, push.t, push.size, push.used)
			for _, line in ipairs(push.lines) do
				out[#out + 1] = "    " .. line
			end
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = string.format("== prompt interactions (%d)", #prompts)
	if #prompts == 0 then
		out[#out + 1] = "  none yet - no ProximityPrompt was held while loaded"
	else
		for _, pr in ipairs(prompts) do
			out[#out + 1] = string.format("  t=%.2f %s  %s", pr.t, pr.path, table.concat(pr.parts, " "))
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = string.format("== remotes FireServer/InvokeServer (last %d, noise skipped %d)", #remoteLog, noiseCount)
	if #remoteLog == 0 then
		out[#out + 1] = "  none yet"
	else
		for _, r in ipairs(remoteLog) do
			out[#out + 1] = string.format("  t=%.2f %s %s [%s]", r.t, r.path, r.method, r.text)
			if r.stack ~= "" then
				out[#out + 1] = "      at " .. r.stack
			end
		end
	end

	out[#out + 1] = ""
	out[#out + 1] = string.format("== near player now (%d)", #nearItems)
	if #nearItems == 0 then
		out[#out + 1] = "  none - no item-ish model nearby (or not scanned yet)"
	else
		local list = {}
		for _, rec in pairs(nearItems) do
			list[#list + 1] = rec
		end
		table.sort(list, function(a, b)
			return a.dist < b.dist
		end)
		for i, rec in ipairs(list) do
			if i > 12 then
				out[#out + 1] = string.format("  ... and %d more", #list - 12)
				break
			end
			out[#out + 1] = string.format("  dist=%.1f %s", rec.dist, rec.path)
			local treeLines = string.split(rec.dump, "\n")
			for _, line in ipairs(treeLines) do
				out[#out + 1] = "      " .. line
			end
		end
	end

	local txt = table.concat(out, "\n")
	if #txt > CONFIG.REPORT_MAX then
		txt = string.sub(txt, 1, CONFIG.REPORT_MAX) .. "\n...(truncated)"
	end
	return txt
end
getgenv().hsitemdump_report = buildReport

-----------------------------------------------------------------------------
-- gui
-----------------------------------------------------------------------------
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

local function copyText(txt)
	local fns = {}
	local function add(fn)
		if type(fn) == "function" then
			fns[#fns + 1] = fn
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
	return pcall(writefile, "hsitemdump.txt", txt)
end

local function refreshUi()
	if bodyLabel then
		local lines = {}
		for _, pk in ipairs(picked) do
			lines[#lines + 1] = string.format("PICK t=%.1f d=%.1f %s", pk.t, pk.dist, pk.path)
			if pk.pushN then
				lines[#lines + 1] = string.format("     -> push #%d", pk.pushN)
			end
		end
		for _, push in ipairs(carriedPushes) do
			for _, line in ipairs(push.lines) do
				if string.find(line, "+ NEW", 1, true) or string.find(line, "REMOVED", 1, true) then
					lines[#lines + 1] = string.format("PUSH #%d t=%.1f %s", push.n, push.t, line)
				end
			end
		end
		for _, pr in ipairs(prompts) do
			lines[#lines + 1] = string.format("PROMPT t=%.1f %s", pr.t, pr.path:sub(-34))
		end
		if #lines == 0 then
			lines = { "no pickup yet - walk to an item, collect it" }
		end
		while #lines > 10 do
			table.remove(lines, 1)
		end
		bodyLabel.Text = table.concat(lines, "\n")
	end
	if statusLabel then
		statusLabel.Text = string.format("near=%d picked=%d pushes=%d prompts=%d", #nearItems, #picked, carriedPushes and #carriedPushes or 0, #prompts)
	end
end

local function clearAll()
	picked = {}
	pickedCount = 0
	pickedDedupe = {}
	carriedPushes = {}
	carriedPushCount = 0
	prompts = {}
	promptCount = 0
	remoteLog = {}
	remoteCount = 0
	noiseCount = 0
	prevCarried = prevPayload and flattenCarried(prevPayload) or nil
	refreshUi()
end
getgenv().hsitemdump_clear = clearAll

local function buildUi()
	local dest = game:GetService("CoreGui")
	local okHui, hui = pcall(function()
		return gethui()
	end)
	if okHui and hui then
		dest = hui
	end
	local ok = pcall(function()
		sg = Instance.new("ScreenGui")
		sg.Name = "hsitemdump"
		sg.ResetOnSpawn = false
		sg.DisplayOrder = 346
		sg.Parent = dest
	end)
	if not ok then
		sg = Instance.new("ScreenGui")
		sg.Name = "hsitemdump"
		sg.ResetOnSpawn = false
		sg.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end

	local root = make("Frame", {
		Size = UDim2.new(0, 340, 0, 268),
		Position = UDim2.new(0, 360, 0, 8),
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
		Text = "hsitemdump: collect item, copy",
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

	local clearBtn = make("TextButton", {
		Size = UDim2.new(0, 70, 0, 20),
		Position = UDim2.fromOffset(8, 32),
		BackgroundColor3 = Color3.fromRGB(60, 40, 40),
		BorderSizePixel = 0,
		Text = "clear",
		TextColor3 = TEXT,
		TextSize = 11,
		Font = Enum.Font.Code,
		AutoButtonColor = false,
	}, root)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, clearBtn)

	local hint = make("TextLabel", {
		Size = UDim2.new(1, -100, 0, 20),
		Position = UDim2.fromOffset(88, 32),
		BackgroundTransparency = 1,
		Text = "stand by item -> collect -> copy",
		TextColor3 = DIM,
		TextSize = 10,
		Font = Enum.Font.Code,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, root)

	bodyLabel = make("TextLabel", {
		Size = UDim2.new(1, -12, 1, -64),
		Position = UDim2.fromOffset(6, 60),
		BackgroundTransparency = 1,
		Text = "",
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
	clearBtn.MouseButton1Click:Connect(function()
		clearAll()
		statusLabel.Text = "cleared"
	end)
	copyBtn.MouseButton1Click:Connect(function()
		pcall(scanNear)
		local report = buildReport()
		local saved = saveReport(report)
		if copyText(report) then
			statusLabel.Text = string.format("copied %d chars%s", #report, saved and ", saved" or "")
		else
			statusLabel.Text = "copy failed - screenshot instead"
		end
	end)
	hint:SetText("stand by item -> collect -> copy")
end

-----------------------------------------------------------------------------
-- lifecycle
-----------------------------------------------------------------------------
local function unload()
	if not getgenv().hsitemdump_loaded then
		return
	end
	getgenv().hsitemdump_loaded = nil
	getgenv().hsitemdump_report = nil
	getgenv().hsitemdump_clear = nil
	getgenv().hsitemdump_unload = nil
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
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	conns = {}
	if sg then
		sg:Destroy()
		sg = nil
	end
	print("[hsitemdump] unloaded")
end
getgenv().hsitemdump_unload = unload

buildCatalog()
buildUi()
carriedHook = wireCarried()
hooked = install()

pcall(function()
	ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt)
		pcall(onPrompt, prompt)
	end)
end)

pcall(function()
	local c = UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.End then
			unload()
		end
	end)
	conns[#conns + 1] = c
end)

pcall(scanNear)

task.spawn(function()
	while getgenv().hsitemdump_loaded do
		local ok, err = pcall(function()
			if os.clock() - lastScanAt >= CONFIG.SCAN_INTERVAL then
				lastScanAt = os.clock()
				scanNear()
			end
			refreshUi()
		end)
		if not ok then
			lastError = tostring(err)
		end
		task.wait(0.2)
	end
end)

print(string.format(
	"[hsitemdump] v1 loaded - hook=%s carried=%s near=%d catalog=%d - walk up to an item, collect it, tap copy",
	tostring(hooked), tostring(carriedHook), #nearItems,
	(function()
		local n = 0
		for _ in pairs(itemCatalog) do
			n = n + 1
		end
		return n
	end)()
))
if not hooked then
	print("[hsitemdump] namecall hook failed; remote section will be empty")
end
if not carriedHook then
	print("[hsitemdump] Remotes.Data not found; carried pushes will be empty")
end
