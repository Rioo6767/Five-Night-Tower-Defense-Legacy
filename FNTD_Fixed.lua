--[[
    FNTD Legacy v1.19.10 - Noob Tower Defense
    UI mengikuti ShikiUI style
]]

local SRC = [==[
-- FNTD Legacy (Delta). Data: folder FNTD_Legacy
local VERSION = "1.19.10"
local CONFIG = {
    Folder = "FNTD_Legacy",
    CashGetter = nil,
    WaveGetter = nil,
    TowerContainer = nil,
    AutoexecPaths = { "autoexec/FNTD_Legacy.lua" },
    EnchantDelay = 1.0,
    EnchantMaxRolls = 300,
    EnchantReadRadius = 0.5,
    PlayAgainClickUI = true,
    ClaimInterval = 120,
    Users = {},
    WaitMapReady = true,
    MapReadyTimeout = 45,
    SniffInvoke = true,
    MoveCharacter = true,
    WalkTimeout = 25,
    AnchorName = nil,
    SellSuccessByCash = true,
    EndKeywords = { "play again", "victory", "defeat", "game over", "you win", "you lose", "you lost", "mission complete", "mission failed" },
    VoteKeywords = { "choose game", "choose night" },
    EndRemoteWords = { "gameend", "matchend", "gameover", "victory", "defeat" },
}

-- ========== SERVICES ==========
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")

local genv = (getgenv and getgenv()) or _G
if genv.TDMacro_Cleanup then pcall(genv.TDMacro_Cleanup) end
if genv.FNTD_Cleanup then pcall(genv.FNTD_Cleanup) end
if not game:IsLoaded() then game.Loaded:Wait() end

local LP = Players.LocalPlayer or Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
do
    local ov = CONFIG.Users and (CONFIG.Users[LP.UserId] or CONFIG.Users[LP.Name])
    if type(ov) == "table" then for k, v in pairs(ov) do CONFIG[k] = v end end
end

local unpack = table.unpack or unpack
local ALIVE = true
local conns = {}
local checkcaller = checkcaller or function() return false end
local hasFS = (writefile and readfile and isfile and isfolder and makefolder and listfiles and delfile) and true or false

-- ========== STATE ==========
local state = {
    cash = 0, wave = 0,
    spend = 0, spendLog = {}, claimed = 0, ignoreSpendUntil = 0, lastDropAt = 0, mapReady = false, wave1At = 0,
    matchId = 1,
    recording = false, playing = false, loopRunning = false,
    speedVoted = false,
    ended = false, endedAt = 0, remoteEnded = false, playAgainTries = 0, lastPlayAgain = 0,
    loaded = nil, rec = nil, queue = {}, busy = false, recent = {}, seen = {}, selling = false, autoSellMatch = 0, haltMatch = 0,
    progress = "-",
}

local cfg = {
    autoSpeed = false, autoPlayAgain = false, autoRejoin = false, selected = nil,
    walkToTower = true, antiAfk = true, autoExec = true, autoClaim = true, autoClaimQuest = true, autoEnchant = false, enchantTargets = {}, autoSell = false, autoSellWave = 151,
    autoVote = false, voteMap = "1", voteNight = 1, voteDiff = 1,
    voteMode = "normal", endlessPick = 2,
}

local ourGui, uiAddLog, uiRefresh, uiRefreshList
local logLines = {}

-- ========== THEME (ShikiUI Style) ==========
local C = {
    Window = Color3.fromRGB(23, 23, 25),
    Panel = Color3.fromRGB(31, 31, 34),
    Card = Color3.fromRGB(42, 42, 46),
    CardHover = Color3.fromRGB(50, 50, 55),
    Field = Color3.fromRGB(26, 26, 29),
    Stroke = Color3.fromRGB(68, 68, 75),
    Text = Color3.fromRGB(240, 240, 243),
    Sub = Color3.fromRGB(148, 148, 157),
    Accent = Color3.fromRGB(236, 236, 240),
    AccentText = Color3.fromRGB(22, 22, 24),
    Off = Color3.fromRGB(76, 76, 83),
    Danger = Color3.fromRGB(222, 98, 98),
    red = Color3.fromRGB(239, 68, 68),
    green = Color3.fromRGB(34, 197, 94),
}

local FastTween = TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local SlowTween = TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

-- ========== UI HELPERS (ShikiUI Style) ==========
local function tw(o, props, info)
    pcall(function() TweenService:Create(o, info or FastTween, props):Play() end)
end

local function mk(class, props, parent)
    props = props or {}
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
    if o:IsA("GuiButton") then o.AutoButtonColor = false end
    o.Parent = parent
    return o
end

local function corner(o, r) mk("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end
local function stroke(o, color, tr)
    return mk("UIStroke", {
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = color or C.Stroke,
        Transparency = tr or 0.5, Thickness = 1,
    }, o)
end
local function text(parent, props)
    props.BackgroundTransparency = 1
    props.TextColor3 = props.TextColor3 or C.Text
    props.TextSize = props.TextSize or 13
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    return mk("TextLabel", props, parent)
end

-- ========== LOGGING ==========
local function settingsPath() return CONFIG.Folder .. "/_settings_" .. tostring(LP.UserId) .. ".json" end
local function logPath() return CONFIG.Folder .. "/log_" .. tostring(LP.UserId) .. ".txt" end

local function fmtNum(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return out
end

local function Log(msg, fileOnly)
    local line = ("[%s] [W%d | $%s] %s"):format(os.date("%H:%M:%S"), state.wave, fmtNum(state.cash), tostring(msg))
    if appendfile then pcall(appendfile, logPath(), line .. "\n") end
    if fileOnly then return end
    print("[FNTD Legacy] " .. line)
    logLines[#logLines + 1] = line
    if #logLines > 300 then table.remove(logLines, 1) end
    if uiAddLog then pcall(uiAddLog, line) end
end

-- ========== FILE FUNCTIONS ==========
local function ensureFolder()
    if hasFS and not isfolder(CONFIG.Folder) then makefolder(CONFIG.Folder) end
end

local function sanitize(n)
    n = tostring(n or "")
    n = n:gsub("[^%w_%- ]", "")
    n = n:gsub("^%s+", ""):gsub("%s+$", "")
    return n
end

local function pathOf(name) return CONFIG.Folder .. "/" .. name .. ".json" end

local function saveSettings()
    if not hasFS then return end
    pcall(function()
        ensureFolder()
        writefile(settingsPath(), HttpService:JSONEncode(cfg))
    end)
end

local function loadSettings()
    if not hasFS then return end
    pcall(function()
        ensureFolder()
        local p = settingsPath()
        if isfile(p) then
            local d = HttpService:JSONDecode(readfile(p))
            for k, v in pairs(d) do
                if cfg[k] ~= nil or k == "selected" then cfg[k] = v end
            end
        end
    end)
end

local function listMacros()
    local out = {}
    if not hasFS then return out end
    pcall(function()
        ensureFolder()
        for _, f in ipairs(listfiles(CONFIG.Folder)) do
            local n = f:match("([^/\\]+)%.json$")
            if n and n:sub(1, 1) ~= "_" then out[#out + 1] = n end
        end
    end)
    table.sort(out)
    return out
end

local function saveMacro(name)
    name = sanitize(name)
    if not hasFS then Log("[!] Executor tidak punya file system") return end
    if name == "" then Log("[!] Isi nama makro dulu") return end
    local m = state.loaded
    if not m or #m.steps == 0 then Log("[!] Tidak ada makro untuk disimpan") return end
    local ok, err = pcall(function()
        ensureFolder()
        writefile(pathOf(name), HttpService:JSONEncode({ version = 1, name = name, steps = m.steps }))
    end)
    if not ok then Log("[!] Gagal simpan: " .. tostring(err)) return end
    m.name = name
    cfg.selected = name
    saveSettings()
    Log(("[SAVE] Makro '%s' disimpan (%d step)"):format(name, #m.steps))
    if uiRefreshList then uiRefreshList() end
    if uiRefresh then uiRefresh() end
end

local function loadMacro(name)
    name = sanitize(name)
    if not hasFS then Log("[!] Executor tidak punya file system") return false end
    if name == "" or not isfile(pathOf(name)) then Log("[!] Makro tidak ditemukan: " .. name) return false end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(pathOf(name))) end)
    if not ok or type(data) ~= "table" or type(data.steps) ~= "table" then
        Log("[!] File makro rusak: " .. name) return false
    end
    state.loaded = { name = name, steps = data.steps }
    cfg.selected = name
    saveSettings()
    Log(("[LOAD] Makro '%s' dimuat (%d step)"):format(name, #data.steps))
    if uiRefresh then uiRefresh() end
    return true
end

local function deleteMacro(name)
    name = sanitize(name)
    if not hasFS or name == "" or not isfile(pathOf(name)) then Log("[!] Makro tidak ditemukan: " .. name) return end
    pcall(delfile, pathOf(name))
    if cfg.selected == name then cfg.selected = nil; saveSettings() end
    Log("[DEL] Makro dihapus: " .. name)
    if uiRefreshList then uiRefreshList() end
end

-- ========== REMOTES ==========
local R = {}
local remoteKind = {}
local hookOK = false

local function getRemote(...)
    local cur = RS
    for _, n in ipairs({ ... }) do
        if not cur then return nil end
        cur = cur:WaitForChild(n, 8)
    end
    return cur
end

-- ========== RECORDING / PLAYBACK ==========
local function startRecord()
    if state.recording then return end
    if not (R.Summon and R.Upgrade and R.Sell and R.Target) then
        Log("[!] Remote tower belum ketemu, Record tidak bisa dimulai") return
    end
    if not hookOK then
        Log("[!] Executor tidak mendukung hookmetamethod, Record tidak bisa") return
    end
    if state.playing then
        state.playing = false
        Log("[PLAY] dihentikan karena Record dimulai")
    end
    state.queue = {}
    state.recent = {}
    state.rec = { steps = {} }
    state.recording = true
    Log("[REC] Record dimulai.")
    if uiRefresh then uiRefresh() end
end

local function stopRecord()
    if not state.recording then return end
    state.recording = false
    if uiRefresh then uiRefresh() end
    local rec = state.rec
    state.loaded = { name = "(belum disimpan)", steps = rec.steps }
    Log(("[REC] Record selesai: %d step."):format(#rec.steps))
    if uiRefresh then uiRefresh() end
end

local function startPlay()
    if state.playing then return end
    if state.recording then Log("[!] Hentikan Record dulu") return end
    if not state.loaded or #state.loaded.steps == 0 then
        Log("[!] Belum ada makro.") return
    end
    if not (R.Summon and R.Upgrade and R.Sell and R.Target) then
        Log("[!] Remote tower belum ketemu") return
    end
    state.playing = true
    Log("[PLAY] Aktif.")
    if uiRefresh then uiRefresh() end
end

local function stopPlay()
    if not state.playing then return end
    state.playing = false
    Log("[PLAY] Dihentikan.")
    if uiRefresh then uiRefresh() end
end

-- ========== HOOK INSTALLATION ==========
local function installHook()
    if not (hookmetamethod and getnamecallmethod) then return false end
    if genv.FNTD_HookInstalled then return true end
    
    local old
    local fn = function(self, ...)
        local m = getnamecallmethod()
        if m == "FireServer" or m == "InvokeServer" then
            local h = genv.FNTD_Handler
            if h and not checkcaller() then
                local args = table.pack(...)
                task.defer(h, self, args, m)
            end
        end
        if setnamecallmethod then pcall(setnamecallmethod, m) end
        return old(self, ...)
    end
    old = hookmetamethod(game, "__namecall", newcclosure and newcclosure(fn) or fn)
    genv.FNTD_HookInstalled = true
    return true
end

-- ========== UI BUILD (ShikiUI Style) ==========
local gui, main, mini, recBtn, playBtn, logScroll, listFrame, nameBox
local uiSelected = cfg.selected
local toggleUpdaters = {}
local logLabels, logOrder = {}, 0
local parentIdx = 1

local function parentGui(g)
    local cands = {
        function() return gethui and gethui() end,
        function() return game:GetService("CoreGui") end,
        function() return LP:FindFirstChild("PlayerGui") end,
    }
    for k = 0, 2 do
        local i = ((parentIdx - 1 + k) % 3) + 1
        local ok = pcall(function()
            local par = cands[i]()
            if par then g.Parent = par end
        end)
        if ok and g.Parent then parentIdx = i return end
    end
end

local function buildUI(keepOpen)
    if gui then pcall(function() gui:Destroy() end) end
    logLabels, logOrder, toggleUpdaters = {}, 0, {}
    
    gui = mk("ScreenGui", {
        Name = "FNTD_" .. tostring(math.random(1000, 9999)), ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 9999, IgnoreGuiInset = true,
    })
    pcall(function() if syn and syn.protect_gui then syn.protect_gui(gui) end end)
    parentGui(gui)
    ourGui = gui
    local thisGui = gui
    conns[#conns + 1] = thisGui:GetPropertyChangedSignal("Enabled"):Connect(function()
        if not thisGui.Enabled then thisGui.Enabled = true end
    end)

    -- === MAIN WINDOW ===
    local W, H = 560, 340
    main = mk("Frame", {
        Name = "ShikiUI", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(W, H), BackgroundColor3 = C.Window, Active = true, Visible = false,
    }, gui)
    corner(main, 10)
    stroke(main, C.Stroke, 0.55)

    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
    local fit = math.max(0.5, math.min(1, (vp.X - 16) / W, (vp.Y - 16) / H))
    local scale = mk("UIScale", { Scale = fit * 0.94 }, main)
    tw(scale, { Scale = fit }, SlowTween)

    -- === HEADER ===
    local header = mk("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, Active = true }, main)
    
    text(header, {
        Position = UDim2.fromOffset(14, 7), Size = UDim2.new(1, -114, 0, 18),
        Text = "FNTD Legacy", TextSize = 15, Font = Enum.Font.GothamBold, TextColor3 = C.Accent,
    })
    text(header, {
        Position = UDim2.fromOffset(14, 26), Size = UDim2.new(1, -114, 0, 14),
        Text = "v" .. VERSION .. " | Noob Tower Defense", TextSize = 10, TextColor3 = C.Sub,
    })

    -- Header buttons
    local minB = mk("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -46, 0.5, 0),
        Size = UDim2.fromOffset(30, 30), BackgroundTransparency = 1,
        Text = "—", TextColor3 = C.Sub, TextSize = 14, Font = Enum.Font.GothamBold,
    }, header)
    local closeB = mk("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
        Size = UDim2.fromOffset(30, 30), BackgroundTransparency = 1,
        Text = "✕", TextColor3 = C.Sub, TextSize = 14, Font = Enum.Font.GothamBold,
    }, header)
    minB.MouseEnter:Connect(function() tw(minB, { TextColor3 = C.Text }) end)
    minB.MouseLeave:Connect(function() tw(minB, { TextColor3 = C.Sub }) end)
    closeB.MouseEnter:Connect(function() tw(closeB, { TextColor3 = C.Text }) end)
    closeB.MouseLeave:Connect(function() tw(closeB, { TextColor3 = C.Sub }) end)

    mk("Frame", { Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = C.Stroke, BackgroundTransparency = 0.6 }, main)

    -- === MINI BUTTON ===
    mini = mk("TextButton", {
        Position = UDim2.fromOffset(12, 70), Size = UDim2.fromOffset(52, 52), BackgroundColor3 = C.Window,
        Text = "FN", TextColor3 = C.Text, TextSize = 18, Font = Enum.Font.GothamBold, Visible = false,
    }, gui)
    corner(mini, 12)
    stroke(mini, C.Stroke, 0.35)

    -- === DRAGGING (ShikiUI Style) ===
    local function makeDraggable(handle, target, onTap)
        local dragging, startIn, startPos, moved = false, nil, nil, false
        handle.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging, moved, startIn, startPos = true, false, i.Position, target.Position
                i.Changed:Connect(function()
                    if i.UserInputState == Enum.UserInputState.End then
                        dragging = false
                        if not moved and onTap then onTap() end
                    end
                end)
            end
        end)
        conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
                local d = i.Position - startIn
                if d.Magnitude > 6 then moved = true end
                if moved then
                    target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                                startPos.Y.Scale, startPos.Y.Offset + d.Y)
                end
            end
        end)
    end

    makeDraggable(header, main, nil)
    makeDraggable(mini, mini, nil)

    -- === SHOW/HIDE ===
    local function showMain()
        main.Visible, mini.Visible = true, false
        scale.Scale = fit * 0.94
        tw(scale, { Scale = fit }, SlowTween)
    end
    local function showMini() main.Visible, mini.Visible = false, true end

    -- MINI BUTTON CLICK HANDLER (INI YANG HILANG!)
    conns[#conns + 1] = mini.MouseButton1Click:Connect(showMain)
    conns[#conns + 1] = minB.MouseButton1Click:Connect(showMini)

    local armed = 0
    conns[#conns + 1] = closeB.MouseButton1Click:Connect(function()
        if tick() - armed > 3 then
            armed = tick()
            closeB.Text = "?"
            tw(closeB, { TextColor3 = C.Danger })
            task.delay(3, function()
                if closeB.Parent then closeB.Text = "✕" tw(closeB, { TextColor3 = C.Sub }) end
            end)
            return
        end
        ALIVE = false
        state.recording, state.playing = false, false
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        if gui then pcall(function() gui:Destroy() end) end
    end)

    -- === SIDEBAR ===
    local side = mk("Frame", { Position = UDim2.fromOffset(10, 56), Size = UDim2.fromOffset(142, H - 66), BackgroundTransparency = 1 }, main)
    
    local sbox = mk("TextBox", {
        Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = C.Window,
        Text = "", PlaceholderText = "Search", PlaceholderColor3 = C.Sub,
        TextColor3 = C.Text, TextSize = 12, Font = Enum.Font.GothamMedium,
        ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
    }, side)
    corner(sbox, 8)
    local sst = stroke(sbox, C.Stroke, 0.5)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 12) }, sbox)
    sbox.Focused:Connect(function() tw(sst, { Color = C.Text, Transparency = 0.2 }) end)
    sbox.FocusLost:Connect(function() tw(sst, { Color = C.Stroke, Transparency = 0.5 }) end)

    local tabList = mk("ScrollingFrame", {
        Position = UDim2.fromOffset(0, 40), Size = UDim2.new(1, 0, 1, -40), BackgroundTransparency = 1,
        ScrollBarThickness = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, side)
    mk("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, tabList)

    -- === PANEL KONTEN ===
    local panelFrame = mk("Frame", {
        Position = UDim2.fromOffset(162, 56), Size = UDim2.new(1, -172, 1, -66),
        BackgroundColor3 = C.Panel, ClipsDescendants = true,
    }, main)
    corner(panelFrame, 10)

    -- === TAB SYSTEM ===
    local tabData = {}
    local currentTab = nil

    local function showPage(name)
        currentTab = name
        for n, data in pairs(tabData) do
            local on = (n == name)
            data.page.Visible = on
            tw(data.btn, { BackgroundTransparency = on and 0 or 1 })
            tw(data.btnStroke, { Transparency = on and 0.35 or 1 })
            tw(data.btnLabel, { TextColor3 = on and C.Text or C.Sub })
            if on then
                data.page.Position = UDim2.fromOffset(10, 20)
                tw(data.page, { Position = UDim2.fromOffset(10, 10) }, SlowTween)
            end
        end
    end

    local function addTab(name, order)
        local page = mk("ScrollingFrame", {
            Position = UDim2.fromOffset(10, 10), Size = UDim2.new(1, -20, 1, -20), BackgroundTransparency = 1,
            ScrollBarThickness = 2, ScrollBarImageColor3 = C.Stroke, CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
        }, panelFrame)
        mk("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, page)
        mk("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 4) }, page)

        local btn = mk("TextButton", {
            LayoutOrder = order, Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = C.Window,
            BackgroundTransparency = 1, Text = "",
        }, tabList)
        corner(btn, 8)
        local btnStroke = stroke(btn, C.Stroke, 1)
        local btnLabel = text(btn, {
            Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -16, 1, 0),
            Text = name, TextColor3 = C.Sub, TextSize = 13,
        })

        btn.MouseEnter:Connect(function()
            if currentTab ~= name then tw(btnLabel, { TextColor3 = C.Text }) end
        end)
        btn.MouseLeave:Connect(function()
            if currentTab ~= name then tw(btnLabel, { TextColor3 = C.Sub }) end
        end)
        conns[#conns + 1] = btn.MouseButton1Click:Connect(function() showPage(name) end)

        tabData[name] = { page = page, btn = btn, btnStroke = btnStroke, btnLabel = btnLabel }
        return page
    end

    local function addSection(parent, title)
        text(parent, {
            Size = UDim2.new(1, 0, 0, 20), Text = string.upper(title or ""), TextSize = 10,
            TextColor3 = C.Sub, Font = Enum.Font.GothamBold,
        })
    end

    local function rowCard(parent, height, name, desc)
        local c = mk("Frame", { Size = UDim2.new(1, 0, 0, height), BackgroundColor3 = C.Card }, parent)
        corner(c, 8)
        c.MouseEnter:Connect(function() tw(c, { BackgroundColor3 = C.CardHover }) end)
        c.MouseLeave:Connect(function() tw(c, { BackgroundColor3 = C.Card }) end)
        if name then
            text(c, {
                Position = UDim2.fromOffset(12, desc and 6 or 0), Size = UDim2.new(1, -22, 0, desc and 18 or height),
                Text = name, TextSize = 13,
            })
            if desc then
                text(c, {
                    Position = UDim2.fromOffset(12, 25), Size = UDim2.new(1, -22, 0, 16),
                    Text = desc, TextSize = 10, TextColor3 = C.Sub,
                })
            end
        end
        return c
    end

    local function addToggle(parent, name, desc, key, callback)
        local h = desc and 48 or 38
        local c = rowCard(parent, h, name, desc)
        local track = mk("Frame", {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
            Size = UDim2.fromOffset(40, 22), BackgroundColor3 = C.Off,
        }, c)
        corner(track, 11)
        local knob = mk("Frame", { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(16, 16), BackgroundColor3 = C.Text }, track)
        corner(knob, 8)
        local state = cfg[key] or false
        local function paint(v, instant)
            tw(track, { BackgroundColor3 = v and C.Accent or C.Off }, instant and FastTween or nil)
            tw(knob, { Position = v and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3), BackgroundColor3 = v and C.AccentText or C.Text }, instant and FastTween or nil)
        end
        paint(state, true)
        local click = mk("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, c)
        conns[#conns + 1] = click.MouseButton1Click:Connect(function()
            state = not state
            cfg[key] = state
            saveSettings()
            paint(state)
            Log(name .. " = " .. (state and "ON" or "OFF"))
            if callback then callback(state) end
        end)
        toggleUpdaters[#toggleUpdaters + 1] = function() state = cfg[key] or false; paint(state, true) end
    end

    local function addInput(parent, name, desc, key, numeric, min, max, ph, default)
        local w = numeric and 64 or 124
        local h = desc and 48 or 38
        local c = rowCard(parent, h, name, desc)
        local box = mk("TextBox", {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
            Size = UDim2.fromOffset(w, 26), BackgroundColor3 = C.Field,
            Text = tostring(cfg[key] or default or ""), PlaceholderText = ph or "",
            PlaceholderColor3 = C.Sub, TextColor3 = C.Text, TextSize = 12,
            Font = Enum.Font.GothamMedium, ClearTextOnFocus = false,
        }, c)
        corner(box, 6)
        local st = stroke(box, C.Stroke, 0.5)
        box.Focused:Connect(function() tw(st, { Color = C.Text, Transparency = 0.2 }) end)
        box.FocusLost:Connect(function()
            tw(st, { Color = C.Stroke, Transparency = 0.5 })
            local v = box.Text
            if numeric then
                local n = tonumber((v:gsub(",", ".")))
                if n == nil then box.Text = tostring(cfg[key] or default or "") return end
                if min then n = math.max(min, n) end
                if max then n = math.min(max, n) end
                v = math.floor(n)
            end
            cfg[key] = v
            box.Text = tostring(v)
            saveSettings()
            Log(name .. " = " .. tostring(v))
        end)
    end

    local function addButtons(parent, defs)
        local holder = mk("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1 }, parent)
        mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8) }, holder)
        local n = #defs
        local out = {}
        for i, d in ipairs(defs) do
            local primary = d.Style == "primary"
            local danger = d.Style == "danger"
            local base = primary and C.Accent or (danger and C.Danger or C.Card)
            local b = mk("TextButton", {
                Size = UDim2.new(1/n, -math.floor(8 * (n-1) / n), 1, 0), BackgroundColor3 = base,
                Text = d.Text, TextColor3 = primary and C.AccentText or (danger and C.Danger or C.Text),
                TextSize = 13, Font = Enum.Font.GothamSemibold,
            }, holder)
            corner(b, 8)
            b.MouseEnter:Connect(function() tw(b, { BackgroundColor3 = primary and Color3.fromRGB(255, 255, 255) or C.CardHover }) end)
            b.MouseLeave:Connect(function() tw(b, { BackgroundColor3 = base }) end)
            if d.Callback then conns[#conns + 1] = b.MouseButton1Click:Connect(d.Callback) end
            out[i] = b
        end
        return out
    end

    -- === TAB: KONTROL ===
    local pk = addTab("Kontrol", 1)
    addSection(pk, "Rekaman")
    local recPlay = addButtons(pk, { { Text = "Record", Style = "danger" }, { Text = "Play", Style = "primary" } })
    recBtn, playBtn = recPlay[1], recPlay[2]
    addSection(pk, "Pengaturan")
    addToggle(pk, "Auto Speed", "Vote speed otomatis", "autoSpeed")
    addToggle(pk, "Auto Play Again", "Play again setelah match", "autoPlayAgain")
    addToggle(pk, "Auto Rejoin", "Load ulang saat teleport", "autoRejoin")
    addToggle(pk, "Walk Tower", "Jalan ke tower sebelum aksi", "walkToTower")
    addToggle(pk, "Anti AFK", "Cegah kick idle", "antiAfk")
    addToggle(pk, "Auto Exec", "Load ulang saat teleport", "autoExec")
    addSection(pk, "Reward")
    addToggle(pk, "Claim", "Claim playtime reward", "autoClaim")
    addToggle(pk, "Quest", "Claim quest reward", "autoClaimQuest")

    -- === TAB: MAKRO ===
    local pm = addTab("Makro", 2)
    addSection(pm, "Simpan/Muat")
    nameBox = mk("TextBox", {
        Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = C.Field,
        Text = uiSelected or "", PlaceholderText = "Nama makro",
        PlaceholderColor3 = C.Sub, TextColor3 = C.Text, TextSize = 12,
        Font = Enum.Font.GothamMedium, ClearTextOnFocus = false,
    }, pm)
    corner(nameBox, 6)
    local st = stroke(nameBox, C.Stroke, 0.5)
    nameBox.Focused:Connect(function() tw(st, { Color = C.Text, Transparency = 0.2 }) end)
    nameBox.FocusLost:Connect(function() tw(st, { Color = C.Stroke, Transparency = 0.5 }) end)
    
    local macroBtns = addButtons(pm, { { Text = "Save", Style = "primary" }, { Text = "Load" }, { Text = "Delete", Style = "danger" } })
    local bSave, bLoad, bDel = macroBtns[1], macroBtns[2], macroBtns[3]
    addSection(pm, "Daftar Makro")
    listFrame = mk("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 120), BackgroundColor3 = C.Card,
        ScrollBarThickness = 2, ScrollBarImageColor3 = C.Stroke,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, pm)
    corner(listFrame, 8)
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, listFrame)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 6) }, listFrame)
    
    local function pickName()
        local n = sanitize(nameBox.Text)
        if n == "" then n = uiSelected or "" end
        return n
    end
    conns[#conns + 1] = bSave.MouseButton1Click:Connect(function() saveMacro(pickName()) end)
    conns[#conns + 1] = bLoad.MouseButton1Click:Connect(function() loadMacro(uiSelected or pickName()) end)
    conns[#conns + 1] = bDel.MouseButton1Click:Connect(function() deleteMacro(uiSelected or pickName()) end)

    -- === TAB: LOG ===
    local pl = addTab("Log", 3)
    addSection(pl, "Aktivitas")
    logScroll = mk("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 180), BackgroundColor3 = Color3.fromRGB(10, 10, 15),
        ScrollBarThickness = 2, ScrollBarImageColor3 = C.Stroke,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, pl)
    corner(logScroll, 8)
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1) }, logScroll)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 6) }, logScroll)
    local logBtns = addButtons(pl, { { Text = "Copy Log" }, { Text = "Clear" } })
    conns[#conns + 1] = logBtns[1].MouseButton1Click:Connect(function()
        if setclipboard then setclipboard(table.concat(logLines, "\n")) Log("📋 Log copied") end
    end)
    conns[#conns + 1] = logBtns[2].MouseButton1Click:Connect(function()
        for _, l in ipairs(logLabels) do pcall(function() l:Destroy() end) end
        logLabels, logLines = {}, {}
    end)

    -- === BUTTON HANDLERS ===
    conns[#conns + 1] = recBtn.MouseButton1Click:Connect(function()
        if state.recording then stopRecord() else startRecord() end
    end)
    conns[#conns + 1] = playBtn.MouseButton1Click:Connect(function()
        if state.playing then stopPlay() else startPlay() end
    end)

    -- === UI ADD LOG ===
    uiAddLog = function(line)
        if not logScroll then return end
        logOrder = logOrder + 1
        local col = C.Text
        if line:find("%[X%]") or line:find("%[!%]") then col = Color3.fromRGB(248, 113, 113)
        elseif line:find("%[OK%]") or line:find("%[REC%]") then col = Color3.fromRGB(74, 222, 128)
        elseif line:find("%[WAIT%]") or line:find("%[RETRY%]") then col = Color3.fromRGB(253, 224, 71)
        elseif line:find("%[SEND%]") then col = Color3.fromRGB(96, 165, 250)
        elseif line:find("%[PLAY%]") then col = Color3.fromRGB(167, 139, 250)
        end
        local l = mk("TextLabel", {
            Size = UDim2.new(1, -12, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            TextColor3 = col, Font = Enum.Font.GothamMedium, TextSize = 11, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left, Text = line, LayoutOrder = logOrder,
        }, logScroll)
        logLabels[#logLabels + 1] = l
        if #logLabels > 120 then
            local old = table.remove(logLabels, 1)
            pcall(function() old:Destroy() end)
        end
        task.defer(function() if logScroll then logScroll.CanvasPosition = Vector2.new(0, 1e6) end end)
    end
    for _, line in ipairs(logLines) do uiAddLog(line) end

    -- === UI REFRESH ===
    uiRefresh = function()
        if not gui then return end
        recBtn.Text = state.recording and "Stop Rec" or "Record"
        playBtn.Text = state.playing and "Stop" or "Play"
        mini.BackgroundColor3 = state.recording and C.Danger or (state.playing and C.green or C.Accent)
        for _, u in ipairs(toggleUpdaters) do u() end
    end

    uiRefreshList = function()
        for _, c in ipairs(listFrame:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
        for i, n in ipairs(listMacros()) do
            local sel = (n == uiSelected)
            local b = mk("TextButton", {
                LayoutOrder = i, Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = sel and C.Accent or C.Window,
                BackgroundTransparency = sel and 0 or 0.3, Text = n,
                TextColor3 = sel and C.AccentText or C.Sub, TextSize = 12, Font = Enum.Font.GothamMedium,
                TextXAlignment = Enum.TextXAlignment.Left,
            }, listFrame)
            corner(b, 6)
            mk("UIPadding", { PaddingLeft = UDim.new(0, 8) }, b)
            conns[#conns + 1] = b.MouseButton1Click:Connect(function()
                uiSelected = n
                cfg.selected = n
                saveSettings()
                nameBox.Text = n
                uiRefreshList()
            end)
        end
    end

    showPage("Kontrol")
    uiRefreshList()
    uiRefresh()
    main.Visible = keepOpen and true or false
    mini.Visible = not main.Visible
end

-- ========== INITIALIZATION ==========
loadSettings()
uiSelected = cfg.selected
buildUI()

genv.FNTD_Cleanup = function()
    ALIVE = false
    state.recording, state.playing = false, false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    if gui then pcall(function() gui:Destroy() end) end
end

-- Anti AFK
do
    local okVU, VirtualUser = pcall(function() return game:GetService("VirtualUser") end)
    if okVU and VirtualUser then
        conns[#conns + 1] = LP.Idled:Connect(function()
            if not cfg.antiAfk then return end
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new(0, 0))
            end)
            Log("[AFK] Anti AFK aktif", true)
        end)
    end
end

-- Hook & Remotes
task.spawn(function()
    local hk = installHook()
    R.Summon = getRemote("Remotes", "Towers", "SummonTower")
    R.Upgrade = getRemote("Remotes", "Towers", "Upgrade")
    R.Sell = getRemote("Remotes", "Towers", "Sell")
    R.Target = getRemote("Remotes", "Towers", "Target")
    
    local missing = {}
    for _, n in ipairs({ "Summon", "Upgrade", "Sell", "Target" }) do
        if not R[n] then missing[#missing + 1] = n end
    end
    
    if #missing > 0 then
        hookOK = hk
        Log("[!] Remote tower tidak ketemu: " .. table.concat(missing, ", "))
    else
        remoteKind[R.Summon] = "place"
        remoteKind[R.Upgrade] = "upgrade"
        remoteKind[R.Sell] = "sell"
        remoteKind[R.Target] = "target"
        hookOK = hk
        Log(hookOK and "Remote tower OK, hook aktif." or "[!] Hook tidak bisa dipasang")
    end
end)

genv.FNTD_Version = VERSION
Log("=== FNTD Legacy v" .. VERSION .. " siap ===", true)
Log("Klik tombol 'FN' untuk membuka menu.")

]==]

local g = (getgenv and getgenv()) or _G
g.FNTD_SRC = SRC
local f, err = loadstring(SRC)
if not f then 
    warn("[FNTD Legacy] Gagal memuat: " .. tostring(err))
    return 
end
f()
