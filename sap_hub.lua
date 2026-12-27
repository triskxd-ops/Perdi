--[[
	Steal an Anime Pack - Keyless Remote Hub
	Rayfield UI | Anti-AFK | Auto Buy | remote-fired actions (no clicking/tapping)
	Place: 10701622575 / root 133151378618377
]]
if not game:IsLoaded() then
	game.Loaded:Wait()
end
task.wait(0.4)

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local LP = Players.LocalPlayer

local unpackFn = table.unpack or unpack

-- ============================================================
-- 1. REMOTE INDEX
-- ============================================================
local REMOTE_CLASSES = {
	RemoteEvent = true,
	RemoteFunction = true,
	UnreliableRemoteEvent = true,
}

local RemoteList = {}
local RemoteByLeaf = {}

local function indexRemotes()
	RemoteList, RemoteByLeaf = {}, {}
	local root = RS:FindFirstChild("Remotes") or RS
	local base = "ReplicatedStorage"
	if root.Name == "Remotes" then
		base = "Remotes"
	end

	local function walk(inst, path)
		local ok, kids = pcall(function()
			return inst:GetChildren()
		end)
		if not ok then
			return
		end
		for _, c in ipairs(kids) do
			local p = path .. "." .. c.Name
			local cls = nil
			pcall(function()
				cls = c.ClassName
			end)
			if cls and REMOTE_CLASSES[cls] then
				local e = { inst = c, path = p, leaf = c.Name:lower(), cls = cls }
				table.insert(RemoteList, e)
				RemoteByLeaf[e.leaf] = RemoteByLeaf[e.leaf] or {}
				table.insert(RemoteByLeaf[e.leaf], e)
			else
				walk(c, p)
			end
		end
	end

	walk(root, base)
end

indexRemotes()

local function resolve(path)
	if type(path) ~= "string" or path == "" then
		return nil
	end
	local leaf = path:match("([^%.]+)$")
	if not leaf then
		return nil
	end
	leaf = leaf:lower()
	local short = RemoteByLeaf[leaf]
	if not short or #short == 0 then
		return nil
	end
	local low = path:lower()
	for _, e in ipairs(short) do
		if e.path:lower():sub(-#low) == low then
			return e.inst, e.path
		end
	end
	return short[1].inst, short[1].path
end

local function fire(path, args, forceInvoke)
	local inst, rpath = resolve(path)
	if not inst then
		return false, "no remote: " .. tostring(path)
	end
	local list = args or {}
	local ok, err = pcall(function()
		if forceInvoke or inst:IsA("RemoteFunction") then
			return inst:InvokeServer(unpackFn(list, 1, #list))
		end
		return inst:FireServer(unpackFn(list, 1, #list))
	end)
	if ok then
		if err == nil then
			return true, "fired"
		end
		return true, tostring(err)
	end
	return false, tostring(err)
end

-- ============================================================
-- 2. GAME HELPERS
-- ============================================================
local State = {
	antiAfk = true,
	autoClaim = false,
	autoSell = false,
	autoRebirth = false,
	autoEquip = false,
	autoOpen = false,
	autoBuy = false,
	buyInterval = 30,
	buyCategory = "trails",
	buyValue = "",
	lastBuy = "-",
	counts = {
		claims = 0,
		sells = 0,
		rebirths = 0,
		equips = 0,
		opens = 0,
		buys = 0,
	},
	lastResult = "ready",
}

local function playerGui()
	local ok, pg = pcall(function()
		return LP:WaitForChild("PlayerGui", 20)
	end)
	if ok then
		return pg
	end
	return nil
end

local function statOf(name)
	local ok, ls = pcall(function()
		return LP:FindFirstChild("leaderstats")
	end)
	if ok and ls then
		local v = ls:FindFirstChild(name)
		if v and v.Value ~= nil then
			return v.Value
		end
	end
	for _, d in ipairs({ name, name:lower() }) do
		local ok2, v = pcall(function()
			return LP:FindFirstChild(d)
		end)
		if ok2 and v and v.Value ~= nil then
			return v.Value
		end
	end
	return nil
end

local function cashText()
	local c = statOf("Cash") or statOf("Money") or statOf("Coins")
	if c == nil then
		return "-"
	end
	return tostring(c)
end

local function priceOf(button)
	local best = 0
	local ok, kids = pcall(function()
		return button:GetDescendants()
	end)
	if not ok then
		return 0
	end
	for _, d in ipairs(kids) do
		local t = nil
		pcall(function()
			if type(d.Text) == "string" then
				t = d.Text
			end
		end)
		if t then
			local n = tonumber((t:gsub("[^%d%.]", "")))
			if n and n > best then
				best = n
			end
		end
	end
	return best
end

-- Read the shop's buyable tiles (read-only: no pressing, no tapping).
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
			local txt = ""
			pcall(function()
				if type(d.Text) == "string" then
					txt = d.Text
				end
			end)
			local hay = (d.Name .. " " .. txt):lower()
			local buyish = hay:find("buy", 1, true) or hay:find("purchase", 1, true)
				or hay:find("hire", 1, true) or hay:find("unlock", 1, true)
			if buyish then
				table.insert(out, {
					label = (txt ~= "" and txt or d.Name),
					price = priceOf(d),
				})
			end
		end
	end
	return out
end

-- ============================================================
-- 3. ACTIONS (all remote-fired)
-- ============================================================
local function claimAll()
	local paths = { "Daily.Claim", "FreeGift.Claim", "Offline.Claim", "Index.ClaimReward" }
	local got, okCount = {}, 0
	for _, p in ipairs(paths) do
		local ok, res = fire(p)
		if ok then
			okCount = okCount + 1
		end
		table.insert(got, p .. "=" .. tostring(res))
	end
	if okCount > 0 then
		State.counts.claims = State.counts.claims + 1
	end
	return table.concat(got, " | ")
end

local function sellHeld()
	local ok, res = fire("Economy.SellHeld")
	if not ok then
		ok, res = fire("Economy.SellInventory")
	end
	if not ok then
		ok, res = fire("Economy.SellItems")
	end
	if ok then
		State.counts.sells = State.counts.sells + 1
	end
	return tostring(res)
end

local function rebirthNow()
	local ok, res = fire("Rebirth.Request")
	if ok then
		State.counts.rebirths = State.counts.rebirths + 1
	end
	return tostring(res)
end

local function equipBest()
	local ok, res = fire("Packs.EquipBest", {}, true)
	if not ok then
		ok, res = fire("Packs.EquipBest")
	end
	if ok then
		State.counts.equips = State.counts.equips + 1
	end
	return tostring(res)
end

local function openOwned()
	local ok, res = fire("Packs.OpenOwned")
	if ok then
		State.counts.opens = State.counts.opens + 1
	end
	return tostring(res)
end

local BUY_PATHS = {
	trails = { "Trails.Purchase", "Trails.Buy", "Trail.Purchase", "Trail.Buy" },
	coaches = { "Coaches.Purchase", "Coaches.Buy", "Coaches.Hire", "Coaches.Upgrade" },
	auras = { "Auras.Purchase", "Auras.Buy" },
	dogs = { "Dogs.Purchase", "Dogs.Buy" },
	perks = { "Perks.Purchase", "Perks.Buy" },
	grades = { "Grades.Purchase", "Grades.Buy" },
	traits = { "Traits.Purchase", "Traits.Buy" },
}

local function argConventions(value)
	local out = { { value } }
	local n = tonumber(value)
	if n then
		table.insert(out, { n })
	end
	table.insert(out, { Id = value })
	table.insert(out, { Item = value })
	table.insert(out, { Name = value })
	table.insert(out, { value, 1 })
	return out
end

-- Returns ok, description of what the server answered.
local function buyOnce(category, value)
	local paths = BUY_PATHS[category] or BUY_PATHS.trails
	local convs = argConventions(value)
	for _, p in ipairs(paths) do
		for _, c in ipairs(convs) do
			local ok, res = fire(p, c)
			if ok then
				State.counts.buys = State.counts.buys + 1
				return true, p .. " " .. tostring(res)
			end
		end
	end
	return false, "no purchase remote accepted"
end

-- ============================================================
-- 4. ANTI-AFK  (mouse micro-move + harmless key, no character change)
-- ============================================================
local function afkPulse()
	local ok, pos = pcall(function()
		return UIS:GetMouseLocation()
	end)
	if ok and pos then
		pcall(function()
			VIM:SendMouseMoveEvent(pos.X + 3, pos.Y, game)
		end)
		task.wait(0.12)
		pcall(function()
			VIM:SendMouseMoveEvent(pos.X, pos.Y, game)
		end)
	end
	pcall(function()
		VIM:SendKeyEvent(true, Enum.KeyCode.LeftShift, false, game)
	end)
	pcall(function()
		VIM:SendKeyEvent(false, Enum.KeyCode.LeftShift, false, game)
	end)
end

task.spawn(function()
	while true do
		if State.antiAfk then
			afkPulse()
		end
		task.wait(45 + math.random() * 15)
	end
end)

-- ============================================================
-- 5. LOOPS
-- ============================================================
task.spawn(function()
	while true do
		if State.autoClaim then
			local ok, res = pcall(claimAll)
			State.lastResult = "claim: " .. tostring(res)
			task.wait(120)
		else
			task.wait(1)
		end
	end
end)

task.spawn(function()
	while true do
		if State.autoSell then
			local ok, res = pcall(sellHeld)
			State.lastResult = "sell: " .. tostring(res)
			task.wait(20)
		else
			task.wait(1)
		end
	end
end)

task.spawn(function()
	while true do
		if State.autoRebirth then
			local ok, res = pcall(rebirthNow)
			State.lastResult = "rebirth: " .. tostring(res)
			task.wait(90)
		else
			task.wait(1)
		end
	end
end)

task.spawn(function()
	while true do
		if State.autoEquip then
			local ok, res = pcall(equipBest)
			State.lastResult = "equip: " .. tostring(res)
			task.wait(10)
		else
			task.wait(1)
		end
	end
end)

task.spawn(function()
	while true do
		if State.autoOpen then
			local ok, res = pcall(openOwned)
			State.lastResult = "open: " .. tostring(res)
			task.wait(60)
		else
			task.wait(1)
		end
	end
end)

task.spawn(function()
	while true do
		if State.autoBuy and State.buyValue ~= "" then
			local ok, res = pcall(buyOnce, State.buyCategory, State.buyValue)
			State.lastBuy = tostring(res)
			task.wait(math.max(5, State.buyInterval))
		else
			task.wait(1)
		end
	end
end)

-- ============================================================
-- 6. UI
-- ============================================================
local Rayfield = nil
local UI = {}

local function setStatus(text)
	State.lastResult = text
	if UI.status and UI.status.Set then
		pcall(function()
			UI.status:Set({ Title = "Status", Content = text })
		end)
	end
end

local function summary()
	return ("Cash: %s | Claims %d | Sells %d | Rebirths %d | Buys %d"):format(
		cashText(),
		State.counts.claims,
		State.counts.sells,
		State.counts.rebirths,
		State.counts.buys
	)
end

local function remoteListText()
	if #RemoteList == 0 then
		return "none found - press Scan Remotes"
	end
	local lines = { "Remotes found: " .. #RemoteList }
	for i, e in ipairs(RemoteList) do
		if i <= 60 then
			table.insert(lines, e.path .. "  [" .. e.cls .. "]")
		end
	end
	if #RemoteList > 60 then
		table.insert(lines, "... and " .. (#RemoteList - 60) .. " more")
	end
	return table.concat(lines, "\n")
end

local function shopText(items)
	if #items == 0 then
		return "No buyable tiles visible. Open the shop in game, then press Scan Shop."
	end
	local lines = { "Buyable tiles: " .. #items }
	for i, it in ipairs(items) do
		if i <= 25 then
			table.insert(lines, "- " .. tostring(it.label) .. (it.price > 0 and (" (~" .. it.price .. ")") or ""))
		end
	end
	return table.concat(lines, "\n")
end

local function buildRayfield()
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
		LoadingSubtitle = "Anti-AFK | Auto Buy | remote actions",
		ConfigurationSaving = { Enabled = true, FolderName = "SAPHub", FileName = "config" },
		KeySystem = false,
		IntroEnabled = false,
	})

	-- ---------- Main ----------
	local main = Window:CreateTab("Main", 4483362458)
	main:CreateParagraph({ Title = "Steal an Anime Pack", Content = "Keyless. Fires game remotes - no clicking, no tapping." })

	main:CreateToggle({
		Name = "Anti-AFK",
		CurrentValue = State.antiAfk,
		Flag = "sap_antiafk",
		Callback = function(v)
			State.antiAfk = v
			setStatus("anti-afk " .. (v and "on" or "off"))
		end,
	})

	main:CreateToggle({
		Name = "Auto Claim",
		CurrentValue = false,
		Flag = "sap_claim",
		Callback = function(v)
			State.autoClaim = v
		end,
	})

	main:CreateToggle({
		Name = "Auto Sell",
		CurrentValue = false,
		Flag = "sap_sell",
		Callback = function(v)
			State.autoSell = v
		end,
	})

	main:CreateToggle({
		Name = "Auto Rebirth",
		CurrentValue = false,
		Flag = "sap_rebirth",
		Callback = function(v)
			State.autoRebirth = v
		end,
	})

	main:CreateToggle({
		Name = "Equip Best",
		CurrentValue = false,
		Flag = "sap_equip",
		Callback = function(v)
			State.autoEquip = v
		end,
	})

	main:CreateToggle({
		Name = "Auto Open Owned Packs",
		CurrentValue = false,
		Flag = "sap_open",
		Callback = function(v)
			State.autoOpen = v
		end,
	})

	main:CreateButton({ Name = "Claim Now", Callback = function()
		setStatus("claim: " .. tostring(pcall(claimAll)))
	end })
	main:CreateButton({ Name = "Sell Now", Callback = function()
		setStatus("sell: " .. tostring(pcall(sellHeld)))
	end })
	main:CreateButton({ Name = "Rebirth Now", Callback = function()
		setStatus("rebirth: " .. tostring(pcall(rebirthNow)))
	end })
	main:CreateButton({ Name = "Equip Best Now", Callback = function()
		setStatus("equip: " .. tostring(pcall(equipBest)))
	end })

	UI.status = main:CreateParagraph({ Title = "Status", Content = "ready" })
	UI.summary = main:CreateParagraph({ Title = "Session", Content = summary() })

	-- ---------- Auto Buy ----------
	local buy = Window:CreateTab("Auto Buy", 4483362458)
	buy:CreateParagraph({
		Title = "Auto Buy",
		Content = "Buys by firing the shop purchase remote with the item name. No clicking.",
	})

	UI.buyCat = buy:CreateDropdown({
		Name = "Category",
		Options = { "trails", "coaches", "auras", "dogs", "perks", "grades", "traits" },
		CurrentOption = "trails",
		Flag = "sap_cat",
		Callback = function(o)
			State.buyCategory = tostring(o)
		end,
	})

	UI.buyValue = buy:CreateInput({
		Name = "Item name / id",
		PlaceholderText = "e.g. Flame Trail",
		Callback = function(t)
			State.buyValue = tostring(t)
		end,
	})

	UI.shopList = buy:CreateParagraph({ Title = "Shop scan", Content = "press Scan Shop" })
	buy:CreateButton({ Name = "Scan Shop", Callback = function()
		local items = discoverShop()
		UI.shopList:Set({ Title = "Shop scan", Content = shopText(items) })
		setStatus("shop tiles: " .. #items)
	end })

	buy:CreateButton({ Name = "Buy Now", Callback = function()
		if State.buyValue == "" then
			setStatus("buy: type an item name first")
			return
		end
		local ok, res = pcall(buyOnce, State.buyCategory, State.buyValue)
		setStatus("buy: " .. tostring(res))
	end })

	buy:CreateSlider({
		Name = "Buy interval (s)",
		Range = { 5, 300 },
		Increment = 5,
		CurrentValue = State.buyInterval,
		Flag = "sap_buyint",
		Callback = function(v)
			State.buyInterval = v
		end,
	})

	buy:CreateToggle({
		Name = "Auto Buy",
		CurrentValue = false,
		Flag = "sap_autobuy",
		Callback = function(v)
			State.autoBuy = v
		end,
	})

	UI.buyLog = buy:CreateParagraph({ Title = "Buy log", Content = "idle" })

	-- ---------- Remotes ----------
	local rem = Window:CreateTab("Remotes", 4483362458)
	rem:CreateButton({ Name = "Scan Remotes", Callback = function()
		indexRemotes()
		UI.remList:Set({ Title = "Remote list", Content = remoteListText() })
		setStatus("remotes: " .. #RemoteList)
		if type(Rayfield.Notify) == "function" then
			pcall(function()
				Rayfield:Notify({ Title = "Remotes", Content = #RemoteList .. " found", Duration = 3 })
			end)
		end
	end })

	UI.remList = rem:CreateParagraph({ Title = "Remote list", Content = remoteListText() })

	UI.remPath = rem:CreateInput({
		Name = "Remote path",
		PlaceholderText = "Economy.SellHeld",
		Callback = function(t)
			State.remPath = tostring(t)
		end,
	})

	UI.remArgs = rem:CreateInput({
		Name = "Args (comma separated)",
		PlaceholderText = "e.g. 123  or  Name",
		Callback = function(t)
			State.remArgs = tostring(t)
		end,
	})

	rem:CreateButton({ Name = "FireServer", Callback = function()
		local args = parseArgs(State.remArgs or "")
		local ok, res = pcall(fire, State.remPath or "", args, false)
		UI.remResult:Set({ Title = "Result", Content = tostring(res) })
	end })
	rem:CreateButton({ Name = "InvokeServer", Callback = function()
		local args = parseArgs(State.remArgs or "")
		local ok, res = pcall(fire, State.remPath or "", args, true)
		UI.remResult:Set({ Title = "Result", Content = tostring(res) })
	end })

	UI.remResult = rem:CreateParagraph({ Title = "Result", Content = "idle" })

	-- ---------- Settings ----------
	local cfg = Window:CreateTab("Settings", 4483362458)
	cfg:CreateButton({ Name = "Unload", Callback = function()
		if Rayfield.Destroy then
			pcall(function()
				Rayfield:Destroy()
			end)
		end
	end })
	cfg:CreateButton({ Name = "Refresh Status", Callback = function()
		UI.summary:Set({ Title = "Session", Content = summary() })
	end })

	if Rayfield.LoadConfiguration then
		pcall(function()
			Rayfield:LoadConfiguration()
		end)
	end

	return true
end

function parseArgs(text)
	local out = {}
	for part in tostring(text):gmatch("[^,]+") do
		local s = part:match("^%s*(.-)%s*$")
		if s ~= "" then
			local n = tonumber(s)
			if n then
				table.insert(out, n)
			elseif s:lower() == "true" then
				table.insert(out, true)
			elseif s:lower() == "false" then
				table.insert(out, false)
			else
				table.insert(out, s)
			end
		end
	end
	return out
end

local function buildFallback()
	local sg = Instance.new("ScreenGui")
	sg.Name = "SAPHUB"
	sg.ResetOnSpawn = false
	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(0, 260, 0, 120)
	frame.Position = UDim2.new(0.5, -130, 0.5, -60)
	frame.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
	frame.Parent = sg
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 1, -34)
	label.BackgroundTransparency = 1
	label.TextColor3 = Color3.fromRGB(235, 235, 235)
	label.Font = Enum.Font.Code
	label.TextSize = 13
	label.Text = "Rayfield failed to load.\nAnti-AFK: on\nStatus: " .. State.lastResult
	label.Parent = frame
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 30)
	b.Position = UDim2.new(0, 0, 1, -30)
	b.Text = "Unload"
	b.Parent = frame
	b.MouseButton1Click:Connect(function()
		sg:Destroy()
	end)
	sg.Parent = playerGui() or RS
end

local okUI = buildRayfield()
if not okUI then
	buildFallback()
end

-- keep the session line fresh
task.spawn(function()
	while true do
		if UI.summary then
			pcall(function()
				UI.summary:Set({ Title = "Session", Content = summary() })
			end)
		end
		task.wait(5)
	end
end)
