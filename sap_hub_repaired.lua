--[[
	Steal an Anime Pack - Keyless Remote Hub (READ-ONLY BUILD)
	Rayfield UI | Remote and shop diagnostics. No automation, no remote firing.
	The only remote ever called is DungeonShop.State (if it is a RemoteFunction).
	Place: 10701622575 / root 133151378618377
]]
if not game:IsLoaded() then
	game.Loaded:Wait()
end
task.wait(0.4)

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer

-- ============================================================
-- 1. REMOTE INDEX
-- ============================================================
local REMOTE_CLASSES = {
	RemoteEvent = true,
	RemoteFunction = true,
	UnreliableRemoteEvent = true,
}

-- Events are one-way. Only a RemoteFunction can return data to the caller.
local REMOTE_KINDS = {
	RemoteEvent = "RemoteEvent (one-way, no return value)",
	RemoteFunction = "RemoteFunction (request/reply)",
	UnreliableRemoteEvent = "UnreliableRemoteEvent (one-way, may be dropped)",
}

local RemoteList = {}
local scanning = false

local SCAN_MAX_NODES = 40000

-- Scans the WHOLE game (game:GetDescendants-equivalent, breadth-first, capped).
local function indexRemotes()
	-- The scan yields, so a second press must not run over the first one.
	if scanning then
		return false
	end
	scanning = true
	local found = { capped = false }
	local okAll, errAll = pcall(function()
		local queue, qh, qt = {}, 1, 0
		local rsRemotes = RS:FindFirstChild("Remotes")
		if rsRemotes then
			qt = qt + 1
			queue[qt] = { inst = rsRemotes, path = "ReplicatedStorage.Remotes" }
		end
		qt = qt + 1
		queue[qt] = { inst = game, path = "game" }
		local visited = {}
		local nodes = 0
		while qh <= qt do
			local item = queue[qh]
			queue[qh] = nil
			qh = qh + 1
			local inst, path = item.inst, item.path
			if not visited[inst] then
				visited[inst] = true
				local ok, kids = pcall(function()
					return inst:GetChildren()
				end)
				if ok and type(kids) == "table" then
					for _, c in ipairs(kids) do
						nodes = nodes + 1
						if nodes > SCAN_MAX_NODES then
							found.capped = true
							break
						end
						local cls = nil
						local okc, cv = pcall(function()
							return c.ClassName
						end)
						if okc then
							cls = cv
						end
						local p = path .. "." .. tostring(c.Name)
						if cls and REMOTE_CLASSES[cls] then
							table.insert(found, { inst = c, path = p, cls = cls })
						else
							qt = qt + 1
							queue[qt] = { inst = c, path = p }
						end
						if nodes % 400 == 0 then
							task.wait()
						end
					end
				end
			end
			if found.capped then
				break
			end
		end
	end)
	if not okAll then
		warn("[SAP hub] scan error: " .. tostring(errAll))
	end
	-- Keep the previous complete list if a rescan fails part way.
	if okAll or #RemoteList == 0 then
		RemoteList = found
	end
	scanning = false
	return okAll
end

indexRemotes()

-- Strict lookup: path must equal a remote path or a whole dot-separated suffix.
-- There is deliberately NO fallback to "any remote with the same last name".
local function matchRemotes(path)
	local out = {}
	if type(path) ~= "string" or path == "" then
		return out
	end
	local low = path:lower()
	local suffix = "." .. low
	for _, e in ipairs(RemoteList) do
		local p = e.path:lower()
		if p == low or p:sub(-#suffix) == suffix then
			out[#out + 1] = e
		end
	end
	return out
end

-- Returns the single matching entry, or nil plus the reason.
local function resolve(path)
	local found = matchRemotes(path)
	if #found == 1 then
		return found[1]
	end
	if #found == 0 then
		return nil, "not found: " .. tostring(path) .. " (try Scan Remotes)"
	end
	local seen = {}
	for i = 1, math.min(#found, 5) do
		seen[i] = found[i].path
	end
	return nil, "ambiguous, " .. #found .. " matches: " .. table.concat(seen, ", ")
end

-- ============================================================
-- 2. STATE
-- ============================================================
local State = {
	alive = true,
	buyInterval = 30,
	buyStore = "limited",
	buyCurrency = "golden seal",
	buyGrades = {},
	buyCharacter = "",
	buyCharacters = {}, -- raw names, no "? " prefix
	shopCharacters = {}, -- dropdown labels
	shopScan = "press Scan Limited Shop",
	remPath = "",
	remArgs = "",
	remResult = "idle",
	lastResult = "ready",
	lastBuy = "-",
}

-- Fill ONLY after checking in game that every child of a folder is a real
-- character. Key = exact parent path as printed by a scan, value = true.
-- While this is empty, every discovered name is "unverified".
local CONFIRMED_SOURCES = {}

-- ============================================================
-- 3. HELPERS
-- ============================================================
local function playerGui()
	local ok, pg = pcall(function()
		return LP:WaitForChild("PlayerGui", 20)
	end)
	if ok then
		return pg
	end
	return nil
end

-- Reads parent:FindFirstChild(name).Value; returns nil if anything is missing.
local function readValue(parent, name)
	local ok, val = pcall(function()
		local child = parent and parent:FindFirstChild(name)
		if child then
			return child.Value
		end
		return nil
	end)
	if ok then
		return val
	end
	return nil
end

local function statOf(name)
	local ls = nil
	pcall(function()
		ls = LP:FindFirstChild("leaderstats")
	end)
	local v = readValue(ls, name)
	if v == nil then
		v = readValue(LP, name)
	end
	if v == nil then
		v = readValue(LP, name:lower())
	end
	return v
end

local function cashText()
	local c = statOf("Cash") or statOf("Money") or statOf("Coins")
	if c == nil then
		return "-"
	end
	return tostring(c)
end

local function sealText()
	local c = statOf("Golden Seal") or statOf("GoldenSeal") or statOf("Seals")
	if c == nil then
		return "-"
	end
	return tostring(c)
end

local function textOf(d)
	local t = nil
	pcall(function()
		if type(d.Text) == "string" then
			t = d.Text
		end
	end)
	return t
end

local function priceOf(inst)
	local best = 0
	local ok, kids = pcall(function()
		return inst:GetDescendants()
	end)
	if not ok then
		return 0
	end
	for _, d in ipairs(kids) do
		local t = textOf(d)
		if t then
			local n = tonumber((t:gsub("[^%d%.]", "")))
			if n and n > best then
				best = n
			end
		end
	end
	return best
end

local function isTextClass(d)
	local ok, isLbl = pcall(function()
		return d:IsA("TextLabel") or d:IsA("TextButton")
	end)
	return ok and isLbl
end

-- Read buyable tiles (read-only).
local function discoverShop()
	local out = {}
	local pg = playerGui()
	if not pg then
		return out
	end
	local ok, desc = pcall(function()
		return pg:GetDescendants()
	end)
	if not ok then
		return out
	end
	for _, d in ipairs(desc) do
		local isBtn = false
		pcall(function()
			isBtn = d:IsA("GuiButton")
		end)
		if isBtn then
			local txt = textOf(d) or ""
			local hay = (d.Name .. " " .. txt):lower()
			local buyish = hay:find("buy", 1, true) or hay:find("purchase", 1, true)
				or hay:find("hire", 1, true) or hay:find("unlock", 1, true)
			if buyish then
				table.insert(out, { label = (txt ~= "" and txt or d.Name), price = priceOf(d) })
			end
		end
	end
	return out
end

-- Read the limited-units / Golden Seal shop (read-only).
local UI_WORDS = {
	"buy", "free", "sold out", "left", "wave", "boss", "limited", "passes", "cash", "speed",
	"potions", "shop", "exclusive", "exclusive store", "store", "more waves", "pity", "min. income", "income",
	"counts", "close", "claim", "gift", "in ???", "supreme", "units", "x/s", "tier", "seal",
	"essence", "gems", "robux", "cancel", "confirm", "yes", "no", "close", "x",
}

local function isUiWord(low)
	for _, w in ipairs(UI_WORDS) do
		-- Short words ("x", "no", "yes") must match exactly, or they hide real
		-- names that merely contain those letters (for example "Nobara").
		if low == w or (#w >= 4 and #low <= #w + 4 and low:find(w, 1, true)) then
			return true
		end
	end
	return false
end

local function fullName(inst)
	local ok, name = pcall(function()
		return inst:GetFullName()
	end)
	return ok and name or "(path unreadable)"
end

local function parentName(inst)
	local ok, name = pcall(function()
		return inst.Parent:GetFullName()
	end)
	return ok and name or ""
end

-- Adds one sighting of a name, keeping every source path.
local function addEntry(entries, byName, name, inst)
	local e = byName[name]
	if not e then
		e = { name = name, paths = {}, confirmed = false }
		byName[name] = e
		entries[#entries + 1] = e
	end
	e.paths[#e.paths + 1] = fullName(inst)
	if CONFIRMED_SOURCES[parentName(inst)] then
		e.confirmed = true
	end
end

local function sortByName(entries)
	table.sort(entries, function(a, b)
		return a.name < b.name
	end)
end

-- True only if d and every GUI ancestor is visible / enabled.
local function isShown(d)
	local ok, shown = pcall(function()
		local node = d
		while node do
			if node:IsA("GuiObject") and not node.Visible then
				return false
			end
			if node:IsA("LayerCollector") and not node.Enabled then
				return false
			end
			node = node.Parent
		end
		return true
	end)
	return ok and shown
end

-- Reads visible text labels in PlayerGui (read-only).
-- Returns: entries (name candidates with paths), grades (grade words seen)
local function discoverLimited()
	local entries, grades = {}, {}
	local pg = playerGui()
	if not pg then
		return entries, grades
	end
	local ok, desc = pcall(function()
		return pg:GetDescendants()
	end)
	if not ok or type(desc) ~= "table" then
		return entries, grades
	end
	local byName, seenGrade = {}, {}
	for _, d in ipairs(desc) do
		if isTextClass(d) and isShown(d) then
			local t = (textOf(d) or ""):match("^%s*(.-)%s*$") or ""
			local low = t:lower()
			if t ~= "" and #t <= 40 and not low:find("%d") then
				if low == "above all" or low == "divinity" or low == "boundless" or low == "supreme" or low == "immortal" then
					if not seenGrade[low] then
						seenGrade[low] = true
						table.insert(grades, t)
					end
				elseif not isUiWord(low) and t:match("^[%a][%a%s'%.%-%(%)]*$") then
					addEntry(entries, byName, t, d)
				end
			end
		end
	end
	sortByName(entries)
	return entries, grades
end

-- ============================================================
-- 4. ACTIONS (state-changing actions are disabled; shop state is read-only)
-- ============================================================
-- Claim / Sell / Rebirth / Equip / Open / Buy used guessed remote paths and
-- argument shapes. They were removed, not replaced with new guesses.
local DISABLED_MSG = "disabled: remote path and arguments are not verified. Nothing was sent."

local LIMITS = { depth = 8, lines = 600, chars = 30000, str = 200, keys = 200 }
local INVOKE_TRIES = 80 -- x 0.1 s = about 8 s

local Shop = { pending = false, conn = nil, inst = nil, lastPush = nil }

-- Keeps output printable ASCII; other bytes are shown as \ddd.
local function cleanText(s)
	return (tostring(s):gsub("[^\32-\126]", function(c)
		return "\\" .. string.byte(c)
	end))
end

local function describe(v)
	local kind = typeof(v)
	if kind == "string" then
		local extra = ""
		if #v > LIMITS.str then
			extra = " [" .. (#v - LIMITS.str) .. " more bytes cut]"
			v = v:sub(1, LIMITS.str)
		end
		return '"' .. cleanText(v) .. '"' .. extra
	end
	if kind == "Instance" then
		local ok, text = pcall(function()
			return v.ClassName .. " " .. v:GetFullName()
		end)
		return ok and ("[Instance " .. cleanText(text) .. "]") or "[Instance unreadable]"
	end
	local ok, text = pcall(tostring, v)
	if not ok then
		return "[unprintable " .. kind .. "]"
	end
	return cleanText(text) .. " (" .. kind .. ")"
end

local function keyOrder(a, b)
	local na, nb = type(a) == "number", type(b) == "number"
	if na and nb then
		return a < b
	end
	if na ~= nb then
		return na
	end
	return tostring(a) < tostring(b)
end

-- Appends a readable form of value to out, with cycle, depth and size limits.
local function serialize(label, value, out)
	local active, chars, stopped = {}, 0, false
	local function push(line)
		if stopped then
			return false
		end
		if #out >= LIMITS.lines or chars + #line > LIMITS.chars then
			stopped = true
			out[#out + 1] = "[output limit reached, rest omitted]"
			return false
		end
		chars = chars + #line
		out[#out + 1] = line
		return true
	end
	local function walk(name, v, depth, indent)
		if stopped then
			return
		end
		if type(v) ~= "table" then
			push(indent .. name .. " = " .. describe(v))
		elseif active[v] then
			push(indent .. name .. " = [circular reference]")
		elseif next(v) == nil then
			push(indent .. name .. " = {}")
		elseif depth >= LIMITS.depth then
			push(indent .. name .. " = [max depth reached]")
		elseif push(indent .. name .. ":") then
			local keys, total = {}, 0
			for k in pairs(v) do
				total = total + 1
				if #keys < LIMITS.keys then
					keys[#keys + 1] = k
				end
			end
			table.sort(keys, keyOrder)
			active[v] = true
			for _, k in ipairs(keys) do
				local kn = type(k) == "string" and cleanText(k:sub(1, LIMITS.str)) or ("[" .. cleanText(tostring(k)) .. "]")
				walk(kn, v[k], depth + 1, indent .. "  ")
			end
			active[v] = nil
			if total > #keys then
				push(indent .. "  [" .. (total - #keys) .. " more keys omitted]")
			end
		end
	end
	walk(label, value, 1, "")
end

-- Reads DungeonShop.State. Events are never fired; a RemoteFunction is invoked
-- once with no arguments (assumed to be a getter from its name: unverified).
-- Returns: full report text, short status
local function dumpShopState()
	local out = { "DungeonShop.State (read-only inspection)", "Lua execution: OK" }
	local function add(s)
		out[#out + 1] = s
	end
	local function finish(short)
		return table.concat(out, "\n"), short
	end

	local entry, why = resolve("DungeonShop.State")
	if not entry then
		add("Remote invocation: NOT ATTEMPTED, " .. why)
		add("Server-confirmed result: UNKNOWN")
		return finish("remote not resolved")
	end
	add("Path: " .. entry.path)
	add("Type: " .. (REMOTE_KINDS[entry.cls] or entry.cls))

	if entry.cls ~= "RemoteFunction" then
		add("Remote invocation: NOT ATTEMPTED (an event returns nothing, so it is not fired)")
		if Shop.inst ~= entry.inst then
			if Shop.conn then
				Shop.conn:Disconnect()
				Shop.conn, Shop.inst = nil, nil
			end
			Shop.lastPush = nil
			local ok, conn = pcall(function()
				return entry.inst.OnClientEvent:Connect(function(...)
					Shop.lastPush = table.pack(...)
				end)
			end)
			if not ok then
				add("Listener failed: " .. cleanText(conn))
				add("Server-confirmed result: UNKNOWN")
				return finish("listener failed")
			end
			Shop.conn, Shop.inst = conn, entry.inst
		end
		if not Shop.lastPush then
			add("Server-confirmed result: UNKNOWN (now listening; open the shop, then press again)")
			return finish("listening, nothing received")
		end
		add("Server-confirmed result: PUSH RECEIVED from server, " .. Shop.lastPush.n .. " value(s). Latest:")
		for i = 1, Shop.lastPush.n do
			serialize("value" .. i, Shop.lastPush[i], out)
		end
		return finish("server push shown")
	end

	if Shop.pending then
		add("Remote invocation: NOT ATTEMPTED (the previous request has not returned)")
		add("Server-confirmed result: UNKNOWN")
		return finish("still waiting")
	end
	Shop.pending = true
	local reply = nil
	task.spawn(function()
		reply = table.pack(pcall(function()
			return entry.inst:InvokeServer()
		end))
		Shop.pending = false
	end)
	for _ = 1, INVOKE_TRIES do
		if reply then
			break
		end
		task.wait(0.1)
	end
	if not reply then
		add("Remote invocation: TIMED OUT (no reply yet)")
		add("Server-confirmed result: UNKNOWN")
		return finish("timed out")
	end
	if not reply[1] then
		add("Remote invocation: FAILED, " .. cleanText(reply[2]))
		add("Server-confirmed result: UNKNOWN")
		return finish("invoke failed")
	end
	add("Remote invocation: RETURNED")
	local hasData = false
	for i = 2, reply.n do
		if reply[i] ~= nil then
			hasData = true
		end
	end
	if not hasData then
		add("Server-confirmed result: UNKNOWN (reply carried no data)")
		return finish("empty reply")
	end
	add("Server-confirmed result: REPLY RECEIVED, " .. (reply.n - 1) .. " value(s). Field meanings are unverified.")
	for i = 2, reply.n do
		serialize("reply" .. (i - 1), reply[i], out)
	end
	return finish("server reply shown")
end

-- Reads character names from the game's data folders (ReplicatedStorage), read-only.
-- Looks for folders named like units/characters and collects their child names.
local function discoverCharacterNames()
	local entries, byName = {}, {}
	local capped = false
	local pats = { "unit", "character", "anime", "limited", "shop", "seal", "gacha", "summon" }
	local okAll, err = pcall(function()
		local queue, qh, qt = { RS }, 1, 1
		local visited, count = {}, 0
		while qh <= qt do
			if count >= 20000 then
				capped = true
				break
			end
			local inst = queue[qh]
			qh = qh + 1
			if not visited[inst] then
				visited[inst] = true
				local ok, kids = pcall(function()
					return inst:GetChildren()
				end)
				if ok and type(kids) == "table" then
					local lname = tostring(inst.Name):lower()
					local matched = false
					for _, pat in ipairs(pats) do
						if lname:find(pat, 1, true) then
							matched = true
							break
						end
					end
					for _, c in ipairs(kids) do
						count = count + 1
						if matched and not REMOTE_CLASSES[c.ClassName] then
							local n = tostring(c.Name)
							if n ~= "" and #n <= 40 and not n:find("%d") then
								addEntry(entries, byName, n, c)
							end
						end
						qt = qt + 1
						queue[qt] = c
					end
				end
			end
		end
	end)
	if not okAll then
		warn("[SAP hub] character scan error: " .. tostring(err))
	end
	sortByName(entries)
	return entries, capped, okAll
end

-- Builds the list of characters to buy: multi-select picks + manual box (deduped).
local function buyTargets()
	local out, seen = {}, {}
	for _, n in ipairs(State.buyCharacters or {}) do
		n = tostring(n)
		if n ~= "" and n ~= "-" and not seen[n] then
			seen[n] = true
			table.insert(out, n)
		end
	end
	local manual = tostring(State.buyCharacter or "")
	if manual ~= "" and manual ~= "-" and not seen[manual] then
		table.insert(out, manual)
	end
	return out
end

-- Selected rarities (multi-select). Empty list = no rarity filter.
local function selectedGrades()
	local out = {}
	for _, g in ipairs(State.buyGrades or {}) do
		g = tostring(g)
		if g ~= "" and g ~= "-" and g ~= "Any" then
			table.insert(out, g)
		end
	end
	return out
end

-- Forward declaration: buyMany() calls buyOnce(), which is assigned below it.
local buyOnce

-- Expands the character x rarity selection. Returns: sent, message, preview text
local function buyMany()
	local targets = buyTargets()
	local grades = selectedGrades()
	if #targets == 0 and #grades == 0 then
		return false, "pick a character or rarity first", nil
	end
	if #targets == 0 then
		targets = { "(any character)" }
	end
	if #grades == 0 then
		grades = { "Any" }
	end
	local lines = { "Store: " .. State.buyStore .. " | Currency: " .. State.buyCurrency }
	local sent, total = false, 0
	for _, name in ipairs(targets) do
		for _, g in ipairs(grades) do
			total = total + 1
			local ok, note = buyOnce(name, g)
			sent = sent or ok
			lines[#lines + 1] = name .. " | " .. g .. " | " .. note
		end
	end
	return sent, total .. " combination(s) selected. Purchasing " .. DISABLED_MSG, table.concat(lines, "\n")
end

-- No verified purchase remote exists, so this never calls the server.
buyOnce = function(_name, _grade)
	return false, "not sent"
end

-- ============================================================
-- 5. ANTI-AFK (removed: no synthetic input is generated)
-- ============================================================

-- ============================================================
-- 6. LOOPS (removed: there are no automatic actions to run)
-- ============================================================

-- ============================================================
-- 7. UI
-- ============================================================
local Rayfield = nil
local UI = {}
local fallbackGui = nil

local PAGE_LINES, PAGE_CHARS = 20, 1200
local Viewer = { title = "Output viewer", pages = { "nothing to show yet" }, page = 1, full = "" }

local function setPara(handle, title, content)
	if handle and handle.Set then
		local ok, err = pcall(function()
			handle:Set({ Title = title, Content = content })
		end)
		if not ok then
			warn("[SAP hub] UI update failed: " .. tostring(err))
		end
	end
end

local function setStatus(text)
	State.lastResult = text
	setPara(UI.status, "Status", text)
end

-- Wraps a UI callback so errors are reported, not silently lost.
local function guard(label, fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then
			warn("[SAP hub] " .. label .. ": " .. tostring(err))
			setStatus(label .. " error: " .. tostring(err))
		end
	end
end

-- Output viewer (paged, so long dumps stay readable).
local function renderViewer()
	setPara(UI.viewer, Viewer.title .. " (page " .. Viewer.page .. "/" .. #Viewer.pages .. ")", Viewer.pages[Viewer.page])
end

local function showOutput(title, text)
	Viewer.title, Viewer.full, Viewer.pages, Viewer.page = title, text, {}, 1
	local chunk, size = {}, 0
	local function flush()
		if #chunk > 0 then
			Viewer.pages[#Viewer.pages + 1] = table.concat(chunk, "\n")
			chunk, size = {}, 0
		end
	end
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		if #chunk >= PAGE_LINES or size + #line > PAGE_CHARS then
			flush()
		end
		chunk[#chunk + 1] = line
		size = size + #line + 1
	end
	flush()
	if #Viewer.pages == 0 then
		Viewer.pages[1] = "(empty)"
	end
	renderViewer()
end

local function turnPage(step)
	Viewer.page = math.max(1, math.min(#Viewer.pages, Viewer.page + step))
	renderViewer()
end

-- Text report that keeps confirmed names and unverified candidates apart.
local function candidateReport(entries)
	local lines = {}
	local function section(title, confirmed)
		local body, n = {}, 0
		for _, e in ipairs(entries) do
			if e.confirmed == confirmed then
				n = n + 1
				body[#body + 1] = e.name
				for i = 1, math.min(#e.paths, 5) do
					body[#body + 1] = "  <- " .. e.paths[i]
				end
				if #e.paths > 5 then
					body[#body + 1] = "  <- and " .. (#e.paths - 5) .. " more paths"
				end
			end
		end
		lines[#lines + 1] = title .. " (" .. n .. ")"
		for _, line in ipairs(body) do
			lines[#lines + 1] = line
		end
	end
	section("CONFIRMED", true)
	section("UNVERIFIED CANDIDATES", false)
	return table.concat(lines, "\n")
end

-- Dropdown labels: confirmed names first, unverified ones prefixed "? ".
local function candidateLabels(entries)
	local labels = {}
	for _, e in ipairs(entries) do
		if e.confirmed then
			labels[#labels + 1] = e.name
		end
	end
	for _, e in ipairs(entries) do
		if not e.confirmed then
			labels[#labels + 1] = "? " .. e.name
		end
	end
	return labels
end

local function rawName(label)
	return (tostring(label):gsub("^%? ", ""))
end

-- Labels from options whose name is currently selected.
local function selectedLabels(options)
	local wanted, out = {}, {}
	for _, n in ipairs(State.buyCharacters) do
		wanted[n] = true
	end
	for _, label in ipairs(options) do
		if wanted[rawName(label)] then
			out[#out + 1] = label
		end
	end
	return out
end

-- Rayfield passes dropdown selections as a table (also for single select).
local function optionList(o)
	local picked, seen = {}, {}
	if type(o) ~= "table" then
		o = { o }
	end
	for _, v in ipairs(o) do
		local s = tostring(v)
		if s ~= "-" and s ~= "" and not seen[s] then
			seen[s] = true
			picked[#picked + 1] = s
		end
	end
	return picked
end

local function summary()
	return ("Cash: %s | Golden Seals: %s | Server-confirmed actions: none (read-only)"):format(cashText(), sealText())
end

local function remoteListText(full)
	if #RemoteList == 0 then
		return "none found - press Scan Remotes"
	end
	local count = {}
	for _, e in ipairs(RemoteList) do
		count[e.cls] = (count[e.cls] or 0) + 1
	end
	local lines = {
		"Remotes found: " .. #RemoteList .. (RemoteList.capped and " (scan capped)" or ""),
		("RemoteEvent %d | RemoteFunction %d | Unreliable %d"):format(
			count.RemoteEvent or 0, count.RemoteFunction or 0, count.UnreliableRemoteEvent or 0),
		"Only RemoteFunctions can return a value.",
	}
	local limit = full and #RemoteList or 80
	for i, e in ipairs(RemoteList) do
		if i <= limit then
			table.insert(lines, e.path .. "  [" .. e.cls .. "]")
		end
	end
	if #RemoteList > limit then
		table.insert(lines, "... and " .. (#RemoteList - limit) .. " more (use Copy Full Scan)")
	end
	return table.concat(lines, "\n")
end

local function shopText(entries, grades)
	local lines = {}
	if #entries == 0 then
		lines[#lines + 1] = "No candidate labels visible."
		lines[#lines + 1] = "Open the limited shop in game, then press Scan Limited Shop."
	else
		lines[#lines + 1] = "Unverified or confirmed label candidates: " .. #entries
		for i = 1, math.min(#entries, 40) do
			lines[#lines + 1] = "- " .. (entries[i].confirmed and "" or "? ") .. entries[i].name
		end
		lines[#lines + 1] = "Source paths: see Output viewer."
	end
	if #grades > 0 then
		lines[#lines + 1] = "Grades seen: " .. table.concat(grades, ", ")
	end
	return table.concat(lines, "\n")
end

local function reportText()
	local lines = {
		"=== SAP HUB REPORT ===",
		"PlaceId: " .. tostring(game.PlaceId),
		"Cash: " .. cashText() .. " | Golden Seals: " .. sealText(),
		"Settings: store=" .. tostring(State.buyStore)
			.. " currency=" .. tostring(State.buyCurrency)
			.. " characters=" .. table.concat(buyTargets(), ", "),
		"",
		"-- REMOTES --",
		remoteListText(true),
		"",
		"-- LIMITED SHOP --",
	}
	lines[#lines + 1] = candidateReport((discoverLimited()))
	return table.concat(lines, "\n")
end

local function copyText(text)
	-- Build the list without nil holes (a nil first item used to end the loop).
	local tries = {}
	local function add(fn)
		if type(fn) == "function" then
			tries[#tries + 1] = fn
		end
	end
	add(setclipboard)
	add(toclipboard)
	local genv = nil
	pcall(function()
		genv = getgenv and getgenv() or nil
	end)
	if type(genv) == "table" then
		add(genv.setclipboard)
		add(genv.toclipboard)
	end
	for _, fn in ipairs(tries) do
		if pcall(fn, text) then
			return true, "sent to clipboard"
		end
	end
	local ok = pcall(function()
		return writefile("sap_report.txt", text)
	end)
	if ok then
		return true, "saved to sap_report.txt"
	end
	return false, "no clipboard available"
end

local function copyAndReport(text)
	local _, how = copyText(text)
	setStatus("copy: " .. how)
	return how
end

-- Rayfield API: Refresh(list) replaces options, Set(list) sets the selection.
local function setDropdownOptions(dd, options, selected)
	if type(dd) ~= "table" or type(dd.Refresh) ~= "function" then
		return false
	end
	return (pcall(function()
		dd:Refresh(options)
		dd:Set(selected)
	end))
end

local GRADES = { "Any", "Boundless", "Above All", "Divinity", "Supreme", "Immortal" }
local STORES = { "limited", "trails", "coaches", "auras", "dogs" }
local CURRENCIES = { "golden seal", "cash", "essence", "gems" }

-- Forward declarations: rebuildUI() uses both, and they are assigned below.
local buildRayfield, buildFallback

local function destroyRayfield()
	if Rayfield and type(Rayfield.Destroy) == "function" then
		pcall(function()
			Rayfield:Destroy()
		end)
	end
	UI = {}
end

local function startUI()
	local ok, built = pcall(buildRayfield)
	if ok and built then
		return
	end
	if not ok then
		warn("[SAP hub] UI build failed: " .. tostring(built))
	end
	destroyRayfield() -- remove a half-built window
	local okFallback, err = pcall(buildFallback)
	if not okFallback then
		warn("[SAP hub] fallback UI failed: " .. tostring(err))
	end
end

local function rebuildUI()
	destroyRayfield()
	startUI()
end

local function unload()
	State.alive = false
	if Shop.conn then
		pcall(function()
			Shop.conn:Disconnect()
		end)
		Shop.conn, Shop.inst = nil, nil
	end
	destroyRayfield()
end

-- Replaces the character options and keeps selections that still exist.
-- Returns how many selected names were dropped.
local function refreshCharacterDropdown(entries)
	local labels = candidateLabels(entries)
	State.shopCharacters = labels
	local keep = selectedLabels(labels)
	local dropped = #State.buyCharacters - #keep
	local names = {}
	for i, label in ipairs(keep) do
		names[i] = rawName(label)
	end
	State.buyCharacters = names
	if not setDropdownOptions(UI.charDrop, labels, keep) then
		rebuildUI()
	end
	return dropped
end

-- A toggle whose feature is disabled: explains why and switches itself off.
local function disabledToggle(tab, name, flag, reason)
	local handle
	handle = tab:CreateToggle({ Name = name, CurrentValue = false, Flag = flag, Callback = guard(name, function(v)
		if v then
			setStatus(name .. " " .. reason)
			task.defer(function()
				if handle and handle.Set then
					pcall(function()
						handle:Set(false)
					end)
				end
			end)
		end
	end) })
end

local function disabledButton(tab, name)
	tab:CreateButton({ Name = name, Callback = guard(name, function()
		setStatus(name .. " " .. DISABLED_MSG)
	end) })
end

-- The FireServer / InvokeServer buttons now only describe the typed path.
local function inspectPath(buttonName)
	local lines = { buttonName .. " is disabled: arbitrary remote firing was removed. Nothing was sent." }
	local found = matchRemotes(State.remPath)
	if State.remPath == "" then
		lines[#lines + 1] = "Type a remote path above to inspect it."
	elseif #found == 0 then
		lines[#lines + 1] = "No remote matches: " .. State.remPath
	else
		lines[#lines + 1] = "Matches: " .. #found
		for i = 1, math.min(#found, 10) do
			lines[#lines + 1] = found[i].path .. " - " .. REMOTE_KINDS[found[i].cls]
		end
	end
	State.remResult = table.concat(lines, "\n")
	setPara(UI.remResult, "Result", State.remResult)
end

buildRayfield = function()
	local ok, RF = pcall(function()
		return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
	end)
	if not ok or type(RF) ~= "table" then
		return false
	end
	Rayfield = RF

	local Window = Rayfield:CreateWindow({
		Name = "Steal an Anime Pack",
		LoadingTitle = "Keyless Remote Hub",
		LoadingSubtitle = "Read-only diagnostics",
		ConfigurationSaving = { Enabled = true, FolderName = "SAPHub", FileName = "config" },
		KeySystem = false,
		IntroEnabled = false,
	})

	-- ---------- Main ----------
	local main = Window:CreateTab("Main", 4483362458)
	main:CreateParagraph({
		Title = "Steal an Anime Pack",
		Content = "Keyless. Read-only build: action toggles and buttons are disabled.",
	})

	disabledToggle(main, "Anti-AFK", "sap_antiafk", "disabled: automatic AFK evasion was removed.")
	disabledToggle(main, "Auto Claim", "sap_claim", DISABLED_MSG)
	disabledToggle(main, "Auto Sell", "sap_sell", DISABLED_MSG)
	disabledToggle(main, "Auto Rebirth", "sap_rebirth", DISABLED_MSG)
	disabledToggle(main, "Equip Best", "sap_equip", DISABLED_MSG)
	disabledToggle(main, "Auto Open Owned Packs", "sap_open", DISABLED_MSG)

	disabledButton(main, "Claim Now")
	disabledButton(main, "Sell Now")
	disabledButton(main, "Rebirth Now")
	disabledButton(main, "Equip Best Now")

	UI.status = main:CreateParagraph({ Title = "Status", Content = State.lastResult })
	UI.summary = main:CreateParagraph({ Title = "Session", Content = summary() })
	main:CreateButton({ Name = "Copy Session", Callback = guard("Copy Session", function()
		copyAndReport(summary())
	end) })

	-- ---------- Auto Buy ----------
	local buy = Window:CreateTab("Auto Buy", 4483362458)
	buy:CreateParagraph({
		Title = "Auto Buy",
		Content = "Purchasing is disabled. Selections only preview what would be targeted.",
	})

	buy:CreateDropdown({
		Name = "Store",
		Options = STORES,
		CurrentOption = { State.buyStore },
		Flag = "sap_store",
		Callback = guard("Store", function(o)
			State.buyStore = optionList(o)[1] or State.buyStore
		end),
	})

	buy:CreateDropdown({
		Name = "Currency",
		Options = CURRENCIES,
		CurrentOption = { State.buyCurrency },
		Flag = "sap_currency",
		Callback = guard("Currency", function(o)
			State.buyCurrency = optionList(o)[1] or State.buyCurrency
		end),
	})

	buy:CreateDropdown({
		Name = "Grade",
		Options = GRADES,
		MultipleOptions = true,
		CurrentOption = State.buyGrades,
		Flag = "sap_grade",
		Callback = guard("Grade", function(o)
			State.buyGrades = optionList(o)
		end),
	})

	local charOptions = State.shopCharacters
	if #charOptions == 0 then
		charOptions = { "-" }
	end
	UI.charDrop = buy:CreateDropdown({
		Name = "Character",
		Options = charOptions,
		MultipleOptions = true,
		CurrentOption = selectedLabels(charOptions),
		Flag = "sap_char",
		Callback = guard("Character", function(o)
			local names = {}
			for i, label in ipairs(optionList(o)) do
				names[i] = rawName(label)
			end
			State.buyCharacters = names
		end),
	})

	UI.charInput = buy:CreateInput({
		Name = "Character (manual)",
		PlaceholderText = "type a character name",
		Callback = guard("Character (manual)", function(t)
			State.buyCharacter = tostring(t):match("^%s*(.-)%s*$")
		end),
	})

	UI.shopScan = buy:CreateParagraph({ Title = "Limited shop scan", Content = State.shopScan })

	buy:CreateButton({ Name = "Dump Shop State (read-only)", Callback = guard("Shop dump", function()
		local ok, text, short = pcall(dumpShopState)
		if not ok then
			text = "DungeonShop.State\nLua execution: ERROR, " .. tostring(text)
				.. "\nServer-confirmed result: UNKNOWN"
			short = "Lua error"
		end
		showOutput("Shop state", text)
		setStatus("shop dump: " .. short)
		setPara(UI.buyLog, "Buy log", "shop dump: " .. short .. " (see Output viewer below)")
	end) })

	buy:CreateButton({ Name = "Load Character List", Callback = guard("Load Character List", function()
		local entries, capped, scanOk = discoverCharacterNames()
		local msg = "game data: " .. #entries .. " name(s)"
		if #entries == 0 then
			msg = msg .. ", list unchanged"
		else
			msg = msg .. ", " .. refreshCharacterDropdown(entries) .. " old selection(s) dropped"
		end
		if capped then
			msg = msg .. " (scan capped)"
		end
		if not scanOk then
			msg = msg .. " (scan error, results partial)"
		end
		showOutput("Character scan (game data)", candidateReport(entries))
		setStatus(msg)
		setPara(UI.buyLog, "Buy log", msg)
	end) })

	buy:CreateButton({ Name = "Scan Limited Shop", Callback = guard("Scan Limited Shop", function()
		local entries, grades = discoverLimited()
		State.shopScan = shopText(entries, grades)
		local msg = "limited shop: " .. #entries .. " candidate(s), grades seen: "
			.. (#grades > 0 and table.concat(grades, ", ") or "none")
		if #entries > 0 then
			msg = msg .. ", " .. refreshCharacterDropdown(entries) .. " old selection(s) dropped"
		end
		setPara(UI.shopScan, "Limited shop scan", State.shopScan)
		showOutput("Limited shop scan (GUI text)", candidateReport(entries))
		setStatus(msg)
	end) })

	buy:CreateButton({ Name = "Buy Now", Callback = guard("Buy Now", function()
		local _, message, preview = buyMany()
		State.lastBuy = message
		setStatus("buy: " .. message)
		setPara(UI.buyLog, "Buy log", message)
		if preview then
			showOutput("Selection preview (nothing sent)", preview)
		end
	end) })

	buy:CreateSlider({
		Name = "Buy interval (s)",
		Range = { 5, 300 },
		Increment = 5,
		CurrentValue = State.buyInterval,
		Flag = "sap_buyint",
		Callback = guard("Buy interval", function(v)
			State.buyInterval = tonumber(v) or State.buyInterval
		end),
	})

	disabledToggle(buy, "Auto Buy", "sap_autobuy", DISABLED_MSG)

	UI.buyLog = buy:CreateParagraph({ Title = "Buy log", Content = "idle" })
	buy:CreateButton({ Name = "Copy Report", Callback = guard("Copy Report", function()
		setPara(UI.buyLog, "Buy log", "report: " .. copyAndReport(reportText()))
	end) })

	UI.viewer = buy:CreateParagraph({ Title = Viewer.title, Content = Viewer.pages[Viewer.page] })
	renderViewer()
	buy:CreateButton({ Name = "Output: Previous Page", Callback = guard("Previous Page", function()
		turnPage(-1)
	end) })
	buy:CreateButton({ Name = "Output: Next Page", Callback = guard("Next Page", function()
		turnPage(1)
	end) })
	buy:CreateButton({ Name = "Output: Copy All", Callback = guard("Copy All", function()
		copyAndReport(Viewer.full)
	end) })

	-- ---------- Remotes ----------
	local rem = Window:CreateTab("Remotes", 4483362458)
	rem:CreateButton({ Name = "Scan Remotes", Callback = guard("Scan Remotes", function()
		if scanning then
			setStatus("remote scan already running")
			return
		end
		local ok = indexRemotes()
		setPara(UI.remList, "Remote list", remoteListText())
		setStatus("remotes: " .. #RemoteList .. (ok and "" or " (scan error, see console)"))
		if type(Rayfield.Notify) == "function" then
			pcall(function()
				Rayfield:Notify({ Title = "Remotes", Content = #RemoteList .. " found", Duration = 3 })
			end)
		end
	end) })
	rem:CreateButton({ Name = "Copy Full Scan", Callback = guard("Copy Full Scan", function()
		copyAndReport(remoteListText(true))
	end) })
	rem:CreateButton({ Name = "Copy Remote List (short)", Callback = guard("Copy Remote List", function()
		copyAndReport(remoteListText(false))
	end) })

	UI.remList = rem:CreateParagraph({ Title = "Remote list", Content = remoteListText() })

	UI.remPath = rem:CreateInput({
		Name = "Remote path",
		PlaceholderText = "type a path from the list",
		Callback = guard("Remote path", function(t)
			State.remPath = tostring(t):match("^%s*(.-)%s*$")
		end),
	})
	UI.remArgs = rem:CreateInput({
		Name = "Args (comma separated)",
		PlaceholderText = "unused: firing is disabled",
		Callback = guard("Args", function(t)
			State.remArgs = tostring(t)
		end),
	})

	rem:CreateButton({ Name = "FireServer", Callback = guard("FireServer", function()
		inspectPath("FireServer")
	end) })
	rem:CreateButton({ Name = "InvokeServer", Callback = guard("InvokeServer", function()
		inspectPath("InvokeServer")
	end) })
	rem:CreateButton({ Name = "Copy Result", Callback = guard("Copy Result", function()
		copyAndReport(State.remResult)
	end) })

	UI.remResult = rem:CreateParagraph({ Title = "Result", Content = State.remResult })

	-- ---------- Settings ----------
	local cfg = Window:CreateTab("Settings", 4483362458)
	cfg:CreateButton({ Name = "Unload", Callback = guard("Unload", unload) })
	cfg:CreateButton({ Name = "Refresh Status", Callback = guard("Refresh Status", function()
		setPara(UI.summary, "Session", summary())
	end) })

	if Rayfield.LoadConfiguration then
		pcall(function()
			Rayfield:LoadConfiguration()
		end)
	end

	return true
end

buildFallback = function()
	if fallbackGui then
		fallbackGui:Destroy()
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "SAPHUB"
	sg.ResetOnSpawn = false
	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(0, 280, 0, 130)
	frame.Position = UDim2.new(0.5, -140, 0.5, -65)
	frame.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
	frame.Parent = sg
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 1, -34)
	label.BackgroundTransparency = 1
	label.TextColor3 = Color3.fromRGB(235, 235, 235)
	label.Font = Enum.Font.Code
	label.TextSize = 13
	label.Text = "Rayfield failed to load.\nRead-only build (no automation)."
		.. "\nGolden Seals: " .. sealText() .. "\nStatus: " .. State.lastResult
	label.Parent = frame
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 30)
	b.Position = UDim2.new(0, 0, 1, -30)
	b.Text = "Unload"
	b.Parent = frame
	b.MouseButton1Click:Connect(function()
		unload()
		sg:Destroy()
	end)
	sg.Parent = playerGui() or RS
	fallbackGui = sg
end

startUI()

task.spawn(function()
	while State.alive do
		if UI.summary then
			pcall(function()
				setPara(UI.summary, "Session", summary())
			end)
		end
		task.wait(5)
	end
end)
