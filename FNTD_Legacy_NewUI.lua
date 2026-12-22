local SRC = [==[
-- FNTD Legacy (Delta). Data: folder FNTD_Legacy
local VERSION = "1.19.10"
local CONFIG = {
    Folder = "FNTD_Legacy",
    CashGetter = nil,        -- contoh: function() return game.Players.LocalPlayer.leaderstats.Money.Value end
    WaveGetter = nil,        -- contoh: function() return game.ReplicatedStorage.Values.Wave.Value end
    TowerContainer = nil,    -- contoh: workspace.Towers (opsional, mempercepat scan)
    AutoexecPaths = { "autoexec/FNTD_Legacy.lua" }, -- (opsional) lokasi stub autoexec yang dicoba ditulis; sesuaikan dengan executor Anda, kosongkan { } untuk menonaktifkan
    EnchantDelay = 1.0,      -- jeda (detik) antar enchant otomatis
    EnchantMaxRolls = 300,   -- batas jumlah enchant per sesi UI (pengaman agar resource tidak habis)
    EnchantReadRadius = 0.5,  -- jarak maksimum (rasio layar) label enchant dari tombol ENCHANT
    PlayAgainClickUI = true, -- true = Auto Play Again klik tombol YES di layar dulu, baru memanggil remote
    ClaimInterval = 120,     -- jeda (detik) antar percobaan auto claim playtime reward
    Users = {},              -- override CONFIG per akun, contoh: Users = { [123456789] = { AnchorName = "Map" }, ["NamaAkun"] = { SellSuccessByCash = false } }
    WaitMapReady = true,     -- true = makro menunggu sinyal MapReady (map selesai dimuat) sebelum mulai
    MapReadyTimeout = 45,    -- batas tunggu MapReady (detik)
    SniffInvoke = true,      -- true = catat juga panggilan RemoteFunction (InvokeServer) untuk diagnosa; matikan jika game bermasalah
    MoveCharacter = true,    -- false = matikan total fitur jalan ke tower (mengabaikan tombol di tab Kontrol)
    WalkTimeout = 25,        -- batas waktu (detik) berjalan ke lokasi per step
    AnchorName = nil,        -- contoh: "Map" (nama objek di workspace sebagai patokan posisi peta; nil = auto)
    SellSuccessByCash = true,  -- true = Sell juga dianggap sukses jika cash naik (refund). Matikan jika sering salah catat
    EndKeywords = { "play again", "victory", "defeat", "game over", "you win", "you lose", "you lost", "mission complete", "mission failed" },
    VoteKeywords = { "choose game", "choose night" }, -- teks layar vote map
    EndRemoteWords = { "gameend", "matchend", "gameover", "victory", "defeat" },
}
local genv = (getgenv and getgenv()) or _G
if genv.TDMacro_Cleanup then pcall(genv.TDMacro_Cleanup) end
if genv.FNTD_Cleanup then pcall(genv.FNTD_Cleanup) end
if not game:IsLoaded() then game.Loaded:Wait() end
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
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
local function parseNum(s)
 if type(s) ~= "string" then return nil end
 s = (s:gsub(",", ""))
 local n, suf, rest = s:match("(%d+%.?%d*)%s*([KkMmBb]?)(%a?)")
 n = tonumber(n)
 if not n then return nil end
 if rest and rest ~= "" then suf = "" end
 local mul = ({ k = 1e3, m = 1e6, b = 1e9 })[(suf or ""):lower()] or 1
 return n * mul
end
local function toNum(v)
 if type(v) == "number" then return v end
 if type(v) == "string" then return parseNum(v) end
 return nil
end
local function guiVisible(o)
 local cur = o
 while cur and cur ~= game do
  if cur:IsA("GuiObject") then
   if not cur.Visible then return false end
  elseif cur:IsA("ScreenGui") then
   if not cur.Enabled then return false end
  end
  cur = cur.Parent
 end
 return true
end
local function isOurs(o)
 return ourGui and o:IsDescendantOf(ourGui)
end
local CASH_NAMES = { "Cash", "Money", "Coins", "Gold" }
local WAVE_NAMES = { "Wave", "CurrentWave", "Round" }
local function detectCashGui()
 local pg = LP:FindFirstChild("PlayerGui")
 if pg then
  for _, o in ipairs(pg:GetDescendants()) do
   if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOurs(o) then
    local ln = o.Name:lower()
    if (ln:find("cash") or ln:find("money") or ln:find("coin")) and not o:GetFullName():lower():find("boost") and not o.Text:lower():match("^%s*x%d") and parseNum(o.Text) then
     return function() return parseNum(o.Text) end, o:GetFullName()
    end
   end
  end
 end
end
local function describeCashLabels()
 local out = {}
 local pg = LP:FindFirstChild("PlayerGui")
 if pg then
  for _, o in ipairs(pg:GetDescendants()) do
   if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOurs(o) and o.Text:match("^%s*%$") and guiVisible(o) then
    out[#out + 1] = o:GetFullName() .. "=" .. o.Text
    if #out >= 6 then break end
   end
  end
 end
 return table.concat(out, " | ")
end
local function detectCash()
 local ls = LP:FindFirstChild("leaderstats")
 for _, n in ipairs(CASH_NAMES) do
  local v = ls and ls:FindFirstChild(n)
  if v and v:IsA("ValueBase") then
   return function() return toNum(v.Value) end, "leaderstats." .. n, v
  end
 end
 for _, n in ipairs(CASH_NAMES) do
  if LP:GetAttribute(n) ~= nil then
   return function() return toNum(LP:GetAttribute(n)) end, "Player attribute " .. n
  end
  local v = LP:FindFirstChild(n)
  if v and v:IsA("ValueBase") then
   return function() return toNum(v.Value) end, "Player." .. n, v
  end
 end
 return detectCashGui()
end
local function detectWave()
 for _, root in ipairs({ RS, workspace, LP }) do
  for _, n in ipairs(WAVE_NAMES) do
   if root:GetAttribute(n) ~= nil then
    return function() return tonumber(root:GetAttribute(n)) end, root.Name .. " attribute " .. n
   end
   local v = root:FindFirstChild(n, true)
   if v and v:IsA("ValueBase") then
    return function() return tonumber(v.Value) end, v:GetFullName()
   end
  end
 end
 local pg = LP:FindFirstChild("PlayerGui")
 if pg then
  local function waveFromText(t)
   return tonumber(t:match("[Ww][Aa][Vv][Ee]%D*(%d+)"))
  end
  for _, o in ipairs(pg:GetDescendants()) do
   if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOurs(o) then
    if o.Name:lower():find("wave") and waveFromText(o.Text) then
     return function() return waveFromText(o.Text) end, o:GetFullName()
    end
   end
  end
  for _, o in ipairs(pg:GetDescendants()) do
   if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOurs(o) then
    if o.Text:match("^%s*[Ww]ave%s*:?%s*%d+") then
     return function() return waveFromText(o.Text) end, o:GetFullName()
    end
   end
  end
 end
end
local function newMatch(reason)
 state.matchId = state.matchId + 1
 state.speedVoted = false
 state.ended = false
 state.remoteEnded = false
 state.playAgainTries = 0
 state.ignoreSpendUntil = os.clock() + 1.5
 state.claimed = state.spend
 Log("=== Match baru (" .. reason .. ") ===")
end
local function setWave(w)
 if w == state.wave then return end
 if w >= 1 and state.wave < 1 then state.wave1At = os.clock() end
 if w <= 0 and state.wave > 0 then state.mapReady = false end
 if w < state.wave and w <= 1 then
  state.wave = w
  newMatch("wave reset")
 else
  state.wave = w
  Log("Wave " .. w)
 end
end
local function claimSpend(base)
 local s = math.max(base, state.claimed) + 1
 if state.spend >= s then
  if s == state.spend and os.clock() - state.lastDropAt < 0.45 then return nil end
  state.claimed = s
  return state.spendLog[s] or 1
 end
 return nil
end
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
local function getnil()
 local ok, r = pcall(getnilinstances)
 if ok and type(r) == "table" then return r end
 return {}
end
local function towerRoot()
 if CONFIG.TowerContainer then return CONFIG.TowerContainer end
 for _, n in ipairs({ "Towers", "Tower", "Units" }) do
  local f = workspace:FindFirstChild(n)
  if f then return f end
 end
 return workspace
end
local function collect(name)
 local out = {}
 pcall(function()
  for _, o in ipairs(getnil()) do
   if o.Name == name and (o:IsA("Model") or o:IsA("BasePart")) then out[#out + 1] = o end
  end
 end)
 pcall(function()
  for _, o in ipairs(towerRoot():GetDescendants()) do
   if o.Name == name and o:IsA("Model") then out[#out + 1] = o end
  end
 end)
 return out
end
local function collectSet(name)
 local set = {}
 for _, o in ipairs(collect(name)) do set[o] = true end
 return set
end
local function getPivot(o)
 local ok, p = pcall(function()
  if o:IsA("Model") then return o:GetPivot().Position end
  return o.Position
 end)
 if ok and typeof(p) == "Vector3" then return p end
 return nil
end
local function alive(o)
 if typeof(o) ~= "Instance" then return false end
 local ok, parent = pcall(function() return o.Parent end)
 if not ok then return false end
 if parent then return true end
 return (pcall(function() o.Parent = nil end))
end
local SIG_NAMES = { level = true, upgrade = true, upgradelevel = true, upgrades = true, lvl = true, tier = true }
local function signature(inst)
 local parts = {}
 pcall(function()
  for k, v in pairs(inst:GetAttributes()) do
   if SIG_NAMES[k:lower()] then parts[#parts + 1] = k .. "=" .. tostring(v) end
  end
  for _, c in ipairs(inst:GetChildren()) do
   if c:IsA("ValueBase") and SIG_NAMES[c.Name:lower()] then
    parts[#parts + 1] = c.Name .. "=" .. tostring(c.Value)
   end
  end
 end)
 table.sort(parts)
 return table.concat(parts, ";")
end
local ANCHOR_NAMES = { "map", "currentmap", "maps", "stage", "arena", "level", "waypoints", "path", "paths", "spawns", "spawn" }
local function instPos(o)
 if not o then return nil end
 if o:IsA("Model") then
  local ok, p = pcall(function() return o:GetPivot().Position end)
  if ok and typeof(p) == "Vector3" then return p end
 end
 local ok, p = pcall(function()
  local sum, n = Vector3.new(0, 0, 0), 0
  for _, d in ipairs(o:GetDescendants()) do
   if d:IsA("BasePart") then
    sum = sum + d.Position
    n = n + 1
    if n >= 60 then break end
   end
  end
  if n > 0 then return sum / n end
 end)
 if ok and typeof(p) == "Vector3" then return p end
 return nil
end
local function anchorCandidates()
 local out = {}
 local tr = CONFIG.TowerContainer
 for _, c in ipairs(workspace:GetChildren()) do
  local ln = c.Name:lower()
  if ln ~= "camera" and ln ~= "terrain" and (c:IsA("Model") or c:IsA("Folder"))
   and not Players:GetPlayerFromCharacter(c) and not isOurs(c) and c ~= tr
   and ln ~= "towers" and ln ~= "tower" and ln ~= "units" and ln ~= "enemies" then
   out[#out + 1] = c
  end
 end
 return out
end
local function pickAnchor()
 if CONFIG.AnchorName then
  local c = workspace:FindFirstChild(CONFIG.AnchorName)
  if c then return c, instPos(c) end
 end
 local cands = anchorCandidates()
 for _, nm in ipairs(ANCHOR_NAMES) do
  for _, c in ipairs(cands) do
   if c.Name:lower() == nm then return c, instPos(c) end
  end
 end
 return nil
end
local function describeCands()
 local t = {}
 for i, c in ipairs(anchorCandidates()) do
  if i > 10 then break end
  local p = instPos(c)
  t[#t + 1] = p and ("%s(%.0f,%.0f,%.0f)"):format(c.Name, p.X, p.Y, p.Z) or c.Name
 end
 return table.concat(t, "; ")
end
local function charPos()
 local ch = LP.Character
 local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
 return hrp and hrp.Position
end
local ZERO = Vector3.new(0, 0, 0)
local function anchorDelta(st)
 local a = st.anchor
 if not a then return ZERO end
 local inst = workspace:FindFirstChild(a.name)
 local cur = inst and instPos(inst)
 if not cur then
  Log("[ANCHOR] Anchor '" .. tostring(a.name) .. "' tidak ditemukan saat play, posisi dipakai apa adanya")
  return ZERO
 end
 local d = cur - Vector3.new(a.p[1], a.p[2], a.p[3])
 if d.Magnitude < 1 then return ZERO end
 Log(("[ANCHOR] Peta bergeser (%.1f, %.1f, %.1f) dari rekaman, posisi disesuaikan"):format(d.X, d.Y, d.Z))
 return d
end
local function hdist(a, b)
 local d = a - b
 return math.sqrt(d.X * d.X + d.Z * d.Z)
end
local function followPath(hum, hrp, target, deadline)
 local PathfindingService = game:GetService("PathfindingService")
 local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
 local ok = pcall(function() path:ComputeAsync(hrp.Position, target) end)
 if not ok or path.Status ~= Enum.PathStatus.Success then return false end
 for _, wp in ipairs(path:GetWaypoints()) do
  if os.clock() > deadline or not ALIVE or not state.playing then return false end
  if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
  hum:MoveTo(wp.Position)
  local t1 = os.clock()
  while os.clock() - t1 < 2 and hdist(hrp.Position, wp.Position) > 3 do task.wait(0.1) end
 end
 return true
end
local function walkTo(target, stopDist, timeout)
 local ch = LP.Character
 local hum = ch and ch:FindFirstChildOfClass("Humanoid")
 local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
 if not (hum and hrp) or hum.Health <= 0 then return false end
 local myMatch = state.matchId
 local t0 = os.clock()
 local usedPath = false
 local lastPos, lastMoved = hrp.Position, os.clock()
 hum:MoveTo(target)
 while os.clock() - t0 < timeout do
  if not ALIVE or not state.playing or state.matchId ~= myMatch or hum.Health <= 0 then return false end
  if hdist(hrp.Position, target) <= stopDist then
   hum:MoveTo(hrp.Position)
   return true
  end
  if (hrp.Position - lastPos).Magnitude > 1 then
   lastPos, lastMoved = hrp.Position, os.clock()
  elseif os.clock() - lastMoved > 1.5 then
   if not usedPath then
    usedPath = true
    followPath(hum, hrp, target, t0 + timeout)
   else
    hum.Jump = true
   end
   lastPos, lastMoved = hrp.Position, os.clock()
  end
  hum:MoveTo(target)
  task.wait(0.1)
 end
 return hdist(hrp.Position, target) <= stopDist + 2
end
local S
local function newSession() S = { towers = {}, instToId = {} } end
newSession()
local function register(id, inst)
 local t = S.towers[id]
 if not t then return end
 t.insts[inst] = true
 S.instToId[inst] = id
end
local function diffNew(name, baseline, pos)
 local out = {}
 for _, o in ipairs(collect(name)) do
  if not baseline[o] and not S.instToId[o] then
   local p = getPivot(o)
   if (not p) or (not pos) or (p - pos).Magnitude <= 15 then out[#out + 1] = o end
  end
 end
 return out
end
local function idOfInst(inst)
 local id = S.instToId[inst]
 if id then return id end
 local p = getPivot(inst)
 if p then
  local best, bd
  for i, t in ipairs(S.towers) do
   if t.name == inst.Name and not t.sold then
    local d = (t.pos - p).Magnitude
    if d <= 15 and (not bd or d < bd) then best, bd = i, d end
   end
  end
  if best then register(best, inst) return best end
 end
 return nil
end
local function snapAlive()
 local snap = {}
 for inst, id in pairs(S.instToId) do
  if alive(inst) then snap[inst] = id end
 end
 return snap
end
local function anyDied(snap, id)
 for inst, i in pairs(snap) do
  if i == id and not alive(inst) then return true end
 end
 return false
end
local function pickInst(t, preferNil)
 local nilPick, parPick
 for inst in pairs(t.insts) do
  if alive(inst) then
   if inst.Parent == nil then nilPick = nilPick or inst else parPick = parPick or inst end
  end
 end
 if preferNil == false then return parPick or nilPick end
 return nilPick or parPick
end
local function resolveTower(id, preferNil)
 local t = S.towers[id]
 if not t then return nil end
 for inst in pairs(t.insts) do
  if not alive(inst) then t.insts[inst] = nil; S.instToId[inst] = nil end
 end
 local p = pickInst(t, preferNil)
 if p then return p end
 for _, o in ipairs(collect(t.name)) do
  if not S.instToId[o] and alive(o) then
   local pv = getPivot(o)
   if pv and (pv - t.pos).Magnitude <= 15 then register(id, o) end
  end
 end
 return pickInst(t, preferNil)
end
local function pollUntil(timeout, fn)
 local t0 = os.clock()
 while os.clock() - t0 < timeout do
  local r = fn()
  if r then return r end
  task.wait(0.15)
 end
 return fn()
end
local function sellGone(inst, snap, id, cashBase, inWorld)
 if anyDied(snap, id) or (not alive(inst)) then return true end
 if inWorld then
  local ok, inGame = pcall(function() return inst:IsDescendantOf(game) end)
  if ok and not inGame then return true end
 end
 if CONFIG.SellSuccessByCash and state.cash > cashBase + 0.5 then return true end
 return false
end
local function encodeArg(v)
 local tv = typeof(v)
 if tv == "string" or tv == "number" or tv == "boolean" then return v, true end
 if tv == "Vector3" then return { _t = "V3", v = { v.X, v.Y, v.Z } }, true end
 if tv == "Vector2" then return { _t = "V2", v = { v.X, v.Y } }, true end
 if tv == "CFrame" then return { _t = "CF", v = { v:GetComponents() } }, true end
 if tv == "Color3" then return { _t = "C3", v = { v.R, v.G, v.B } }, true end
 if tv == "Instance" then
  local ok, path = pcall(function() return v:GetFullName() end)
  local okP, par = pcall(function() return v.Parent end)
  if ok and okP and par ~= nil then return { _t = "I", path = path }, true end
  return { _t = "X", info = "Instance(nil-parent)" }, false
 end
 return { _t = "X", info = tv }, false
end
local function describeArg(v)
 local tv = typeof(v)
 if tv == "string" then return 'string("' .. v .. '")' end
 if tv == "number" or tv == "boolean" then return tv .. "(" .. tostring(v) .. ")" end
 if tv == "Vector3" then return ("Vector3(%.1f, %.1f, %.1f)"):format(v.X, v.Y, v.Z) end
 if tv == "Vector2" then return ("Vector2(%.1f, %.1f)"):format(v.X, v.Y) end
 if tv == "CFrame" then local pp = v.Position return ("CFrame(%.1f, %.1f, %.1f)"):format(pp.X, pp.Y, pp.Z) end
 if tv == "Instance" then
  local ok, n = pcall(function() return v:GetFullName() end)
  return "Instance(" .. (ok and n or "?") .. (v.Parent == nil and ", nil-parent" or "") .. ")"
 end
 return tv
end
local function decodeArg(v)
 if type(v) == "table" and v._t then
  if v._t == "V3" then return Vector3.new(unpack(v.v)) end
  if v._t == "V2" then return Vector2.new(unpack(v.v)) end
  if v._t == "CF" then return CFrame.new(unpack(v.v)) end
  if v._t == "C3" then return Color3.new(unpack(v.v)) end
  if v._t == "I" then
   local cur = game
   for part in tostring(v.path):gmatch("[^%.]+") do
    cur = cur and cur:FindFirstChild(part)
   end
   return cur
  end
  return nil
 end
 return v
end
local function processEvent(ev)
 local rec = state.rec
 if not rec then return end
 if ev.kind == "place" then
  local pos = ev.cf.Position
  local newI = {}
  local ok = pollUntil(3, function()
   newI = diffNew(ev.name, ev.baseline, pos)
   return #newI > 0
  end)
  local cost
  if ok then
   cost = pollUntil(0.8, function() return claimSpend(ev.baseSpend) end)
  else
   cost = claimSpend(ev.baseSpend)
   ok = cost ~= nil
  end
  if not ok then
   Log("[X] Place " .. ev.name .. " GAGAL (tidak dicatat)")
   return
  end
  task.wait(0.35)
  local id = #S.towers + 1
  S.towers[id] = { name = ev.name, pos = pos, insts = {} }
  for _, o in ipairs(newI) do register(id, o) end
  for _, o in ipairs(diffNew(ev.name, ev.baseline, pos)) do register(id, o) end
  cost = (type(cost) == "number") and cost or 0
  local prePack = {}
  for _, e in ipairs(ev.pre or {}) do
   local encArgs, allOk, descs = {}, true, {}
   local n = e.args.n or #e.args
   for i = 1, n do
    local enc, okEnc = encodeArg(e.args[i])
    encArgs[i] = enc
    if not okEnc then allOk = false end
    descs[i] = describeArg(e.args[i])
   end
   Log(("[REC] Sebelum place: %s (%s)%s"):format(e.path, table.concat(descs, ", "), allOk and "" or " [argumen tidak bisa disimpan, dilewati]"))
   if allOk then prePack[#prePack + 1] = { path = e.path, args = encArgs, n = n } end
  end
  if #(ev.pre or {}) == 0 then Log("[REC] Tidak ada remote lain sebelum place (6 detik terakhir)") end
  rec.steps[#rec.steps + 1] = {
   t = "place", id = id, name = ev.name, cf = { ev.cf:GetComponents() },
   wave = ev.wave, cash = ev.cash, cost = cost,
   ex = (ev.extra and #ev.extra > 0) and ev.extra or nil, exn = ev.extra and #ev.extra or 0, pre = (#prePack > 0) and prePack or nil,
  }
  Log(("[REC] #%d Place %s (%.1f, %.1f, %.1f) cost $%s"):format(#rec.steps, ev.name, pos.X, pos.Y, pos.Z, fmtNum(cost)))
  Log("[REC] Place args: " .. table.concat(ev.argInfo or {}, ", "))
  do
   local a, apos = pickAnchor()
   if a and apos then
    rec.steps[#rec.steps].anchor = { name = a.Name, p = { apos.X, apos.Y, apos.Z } }
    Log(("[ANCHOR] Record: %s (%.1f, %.1f, %.1f)"):format(a.Name, apos.X, apos.Y, apos.Z))
   else
    Log("[ANCHOR] Record: anchor peta tidak terdeteksi. Kandidat: " .. describeCands())
   end
   local cp = charPos()
   if cp then
    Log(("[POS] Karakter di (%.1f, %.1f, %.1f), jarak ke CFrame %.1f"):format(cp.X, cp.Y, cp.Z, (cp - pos).Magnitude))
   end
  end
  if ev.skipped and ev.skipped > 0 then
   Log(("[!] %d argumen place tidak bisa disimpan (mis. Instance), posisi bisa tidak sesuai"):format(ev.skipped))
  end
  local first = newI[1]
  local pv0 = first and getPivot(first)
  if pv0 then
   Log(("[POS] Record: CFrame (%.1f, %.1f, %.1f) | tower muncul di (%.1f, %.1f, %.1f)"):format(pos.X, pos.Y, pos.Z, pv0.X, pv0.Y, pv0.Z))
  end
  return
 end
 local id = idOfInst(ev.inst)
 if not id then
  Log("[X] " .. ev.kind .. ": tower tidak dikenal (bukan hasil place saat record) - tidak dicatat")
  return
 end
 local tname = S.towers[id].name
 if ev.kind == "upgrade" then
  local cost
  local ok = pollUntil(2.5, function()
   local c = claimSpend(ev.baseSpend)
   if c then cost = c return true end
   local s = signature(ev.inst)
   return ev.baseSig ~= "" and s ~= ev.baseSig
  end)
  if not ok then
   Log(("[X] Upgrade %s #%d GAGAL (tidak dicatat)"):format(tname, id))
   return
  end
  rec.steps[#rec.steps + 1] = { t = "upgrade", id = id, nilArg = ev.nilArg, wave = ev.wave, cash = ev.cash, cost = cost or 0 }
  Log(("[REC] #%d Upgrade %s (tower #%d) cost $%s"):format(#rec.steps, tname, id, fmtNum(cost or 0)))
 elseif ev.kind == "sell" then
  local ok = pollUntil(4, function()
   return sellGone(ev.inst, ev.snap, id, ev.cashBase, ev.inWorld)
  end)
  if not ok then
   Log(("[X] Sell %s #%d GAGAL (tidak dicatat)"):format(tname, id))
   return
  end
  S.towers[id].sold = true
  rec.steps[#rec.steps + 1] = { t = "sell", id = id, nilArg = ev.nilArg, wave = ev.wave, cash = ev.cash, cost = 0 }
  Log(("[REC] #%d Sell %s (tower #%d)"):format(#rec.steps, tname, id))
 elseif ev.kind == "target" then
  rec.steps[#rec.steps + 1] = { t = "target", id = id, nilArg = ev.nilArg, wave = ev.wave, cash = ev.cash, cost = 0 }
  Log(("[REC] #%d Target %s (tower #%d)"):format(#rec.steps, tname, id))
 end
end
local PRE_SKIP = { "vote", "speed", "playagain", "ping" }
local SEEN_SKIP = { "move", "mouse", "camera", "ping", "heartbeat", "cursor", "look" }
local function noteOther(remote, args, method)
 local ok, path = pcall(function() return remote:GetFullName() end)
 if not ok then return end
 local lp = path:lower()
 local now = os.clock()
 if (method == nil or method == "FireServer") and lp:sub(-12) == "misc.enchant" then
  state.enchantArgs = args
  state.enchantCaptures = (state.enchantCaptures or 0) + 1
  Log("[ENCHANT] Unit ditangkap dari klik manual")
 end
 if (method == nil or method == "FireServer") and lp:find("mapready", 1, true) and not state.mapReady then
  state.mapReady = true
  if state.wave >= 1 and state.wave1At > 0 then
   Log(("[EVENT] MapReady terdeteksi (%.0f detik setelah Wave 1)"):format(now - state.wave1At))
  else
   Log("[EVENT] MapReady terdeteksi (sebelum Wave 1)")
  end
 end
 local spam = false
 for _, k in ipairs(SEEN_SKIP) do if lp:find(k, 1, true) then spam = true break end end
 if not spam then
  local e = state.seen[path]
  if not e then e = { n = 0 }; state.seen[path] = e end
  e.n, e.t, e.args, e.m = e.n + 1, now, args, method or "FireServer"
 end
 if method == "InvokeServer" then return end
 for _, k in ipairs(PRE_SKIP) do if lp:find(k, 1, true) then return end end
 if not (state.recording and remote:IsDescendantOf(RS)) then return end
 local r = state.recent
 for i = #r, 1, -1 do
  if r[i].remote == remote then
   if now - r[i].t < 0.25 then
    r[i].t, r[i].args = now, args
    return
   end
   break
  end
 end
 r[#r + 1] = { t = now, remote = remote, path = path, args = args }
 while #r > 40 do table.remove(r, 1) end
end
local function dumpSeen()
 local list = {}
 for path, e in pairs(state.seen) do list[#list + 1] = { path = path, e = e } end
 table.sort(list, function(x, y) return x.e.t > y.e.t end)
 if #list == 0 then Log("[SNIFF] Tidak ada remote lain yang terlihat") return end
 for i = 1, math.min(#list, 20) do
  local e = list[i].e
  local d = {}
  for k = 1, (e.args and (e.args.n or #e.args) or 0) do d[k] = describeArg(e.args[k]) end
  Log(("[SNIFF] %s x%d [%s] (%s)"):format(list[i].path, e.n, e.m == "InvokeServer" and "Invoke" or "Fire", table.concat(d, ", ")))
 end
end
local function snapshotPre()
 local now, out, seen = os.clock(), {}, {}
 local r = state.recent
 for i = #r, 1, -1 do
  local e = r[i]
  if now - e.t <= 6 and not seen[e.remote] then
   seen[e.remote] = true
   table.insert(out, 1, e)
  end
 end
 while #out > 8 do table.remove(out, 1) end
 return out
end
genv.FNTD_Handler = function(remote, args, method)
 local kind = remoteKind[remote]
 if not kind or (method and method ~= "FireServer") then noteOther(remote, args, method) return end
 if not state.recording then return end
 local ev = { kind = kind, wave = state.wave, cash = state.cash, cashBase = state.cash, baseSpend = state.spend }
 ev.char = charPos()
 if kind == "place" then
  local name, cf = args[1], args[2]
  if type(name) ~= "string" or typeof(cf) ~= "CFrame" then return end
  ev.name, ev.cf = name, cf
  ev.extra, ev.skipped, ev.argInfo = {}, 0, {}
  local n = args.n or #args
  for i = 1, n do ev.argInfo[i] = describeArg(args[i]) end
  for i = 3, n do
   local enc, okEnc = encodeArg(args[i])
   ev.extra[#ev.extra + 1] = enc
   if not okEnc then ev.skipped = ev.skipped + 1 end
  end
  ev.baseline = collectSet(name)
  ev.pre = snapshotPre()
 else
  local inst = args[1]
  if typeof(inst) ~= "Instance" then return end
  ev.inst = inst
  ev.inWorld = inst:IsDescendantOf(game)
  ev.nilArg = (inst.Parent == nil)
  ev.baseSig = signature(inst)
  ev.snap = snapAlive()
 end
 state.queue[#state.queue + 1] = ev
end
local function installHook()
 if not (hookmetamethod and getnamecallmethod) then return genv.FNTD_HookInstalled and true or false end
 local function layer(methods)
  local old
  local fn = function(self, ...)
   local m = getnamecallmethod()
   if methods[m] then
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
 end
 if not genv.FNTD_HookInstalled then
  layer({ FireServer = true })
  genv.FNTD_HookInstalled = true
 end
 if CONFIG.SniffInvoke and not genv.FNTD_InvokeHooked then
  layer({ InvokeServer = true })
  genv.FNTD_InvokeHooked = true
 end
 return true
end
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
 newSession()
 state.queue = {}
 state.recent = {}
 state.rec = { steps = {} }
 state.recording = true
 Log("[REC] Record dimulai. Place/Upgrade/Sell/Target yang BERHASIL akan dicatat.")
 Log("[ANCHOR] Record kandidat: " .. describeCands())
 if uiRefresh then uiRefresh() end
end
local function stopRecord()
 if not state.recording then return end
 state.recording = false
 if uiRefresh then uiRefresh() end
 task.spawn(function()
  local t0 = os.clock()
  while (#state.queue > 0 or state.busy) and os.clock() - t0 < 8 do task.wait(0.1) end
  local rec = state.rec
  state.loaded = { name = "(belum disimpan)", steps = rec.steps }
  Log(("[REC] Record selesai: %d step. Simpan di tab Makro."):format(#rec.steps))
  dumpSeen()
  if uiRefresh then uiRefresh() end
 end)
end
task.spawn(function()
 while ALIVE do
  local ev = table.remove(state.queue, 1)
  if ev then
   state.busy = true
   local nBefore = state.rec and #state.rec.steps or 0
   local ok, err = pcall(processEvent, ev)
   if state.rec and #state.rec.steps > nBefore then
    local stp = state.rec.steps[#state.rec.steps]
    if ev.char then stp.char = { ev.char.X, ev.char.Y, ev.char.Z } end
    if not stp.anchor then
     local a, ap = pickAnchor()
     if a and ap then stp.anchor = { name = a.Name, p = { ap.X, ap.Y, ap.Z } } end
    end
   end
   if not ok then Log("[!] Error record: " .. tostring(err)) end
   state.busy = false
  else
   task.wait(0.05)
  end
 end
end)
local function execPlace(st, ctx)
 if not ctx.cf then ctx.cf = CFrame.new(unpack(st.cf)) + (ctx.delta or anchorDelta(st)) end
 local cf = ctx.cf
 local pos = cf.Position
 if not ctx.baseline then ctx.baseline = collectSet(st.name) end
 local late = diffNew(st.name, ctx.baseline, pos)
 local ok = #late > 0
 local baseSpend = state.spend
 if not ok then
  ctx.try = (ctx.try or 0) + 1
  local mode = (ctx.try - 1) % 3
  ctx.mode = mode
  local extra, n = {}, 0
  local total = st.exn or (st.ex and #st.ex) or 0
  if mode ~= 2 then
   for i = 1, total do
    local val = decodeArg(st.ex and st.ex[i])
    if val ~= nil or mode == 0 then
     n = n + 1
     extra[n] = val
    end
   end
  end
  if mode == 0 and st.pre then
   for _, e in ipairs(st.pre) do
    local rem = decodeArg({ _t = "I", path = e.path })
    if rem and rem:IsA("RemoteEvent") then
     local a, na = {}, (e.n or #e.args)
     for i = 1, na do a[i] = decodeArg(e.args[i]) end
     pcall(function() rem:FireServer(unpack(a, 1, na)) end)
     Log("[SEND] pre-remote " .. e.path)
     task.wait(0.1)
    else
     Log("[!] pre-remote tidak ditemukan: " .. tostring(e.path))
    end
   end
  end
  local desc = { describeArg(st.name), describeArg(cf) }
  for i = 1, n do desc[#desc + 1] = describeArg(extra[i]) end
  Log(("[SEND] Place mode %d: %s"):format(mode, table.concat(desc, ", ")))
  R.Summon:FireServer(st.name, cf, unpack(extra, 1, n))
  ok = pollUntil(2.5, function()
   local n = diffNew(st.name, ctx.baseline, pos)
   if #n > 0 then late = n return true end
   return false
  end)
  if not ok and claimSpend(baseSpend) then ok = true end
 else
  claimSpend(baseSpend)
 end
 if not ok then
  Log(("[!] Place %s: perintah terkirim tapi tower tidak muncul & cash tidak turun (mode %s, cash=$%s, biaya rekaman=$%s, jarak karakter=%s)"):format(
   st.name, tostring(ctx.mode), fmtNum(state.cash), fmtNum(st.cost or 0),
   charPos() and ("%.1f"):format((charPos() - pos).Magnitude) or "?"))
  return false
 end
 S.towers[st.id] = S.towers[st.id] or { name = st.name, pos = pos, insts = {} }
 for _, o in ipairs(late) do register(st.id, o) end
 task.wait(0.35)
 local later = diffNew(st.name, ctx.baseline, pos)
 for _, o in ipairs(later) do register(st.id, o) end
 claimSpend(baseSpend)
 if ctx.mode ~= nil then Log(("[PLACE] Berhasil dengan mode %d"):format(ctx.mode)) end
 local first = late[1] or later[1]
 local pv = first and getPivot(first)
 if pv then
  Log(("[POS] Play: target (%.1f, %.1f, %.1f) | tower muncul di (%.1f, %.1f, %.1f) | selisih %.1f stud"):format(
   pos.X, pos.Y, pos.Z, pv.X, pv.Y, pv.Z, (pv - pos).Magnitude))
 end
 return true
end
local function execUpgrade(st, ctx)
 local inst = resolveTower(st.id, st.nilArg)
 if not inst then Log("[!] Upgrade: tower #" .. st.id .. " belum ketemu, menunggu...") return false end
 if ctx.baseSig == nil then ctx.baseSig = signature(inst) end
 if ctx.baseSig ~= "" and signature(inst) ~= ctx.baseSig then return true end
 local baseSpend = state.spend
 R.Upgrade:FireServer(inst)
 return pollUntil(2, function()
  if claimSpend(baseSpend) then return true end
  return ctx.baseSig ~= "" and signature(inst) ~= ctx.baseSig
 end) and true or false
end
local function execSell(st, ctx)
 local inst = resolveTower(st.id, st.nilArg)
 if not inst then
  if ctx.fired then return true end
  Log("[!] Sell: tower #" .. st.id .. " tidak ketemu, menunggu...")
  return false
 end
 local snap = snapAlive()
 local cashBase = state.cash
 local inWorld = inst:IsDescendantOf(game)
 R.Sell:FireServer(inst)
 ctx.fired = true
 local ok = pollUntil(3, function()
  return sellGone(inst, snap, st.id, cashBase, inWorld)
 end)
 if ok then
  S.towers[st.id].sold = true
  return true
 end
 return false
end
local function execTarget(st, ctx)
 local inst = resolveTower(st.id, st.nilArg)
 if not inst then Log("[!] Target: tower #" .. st.id .. " belum ketemu, menunggu...") return false end
 R.Target:FireServer(inst)
 task.wait(0.2)
 return true
end
local function approach(st, ctx)
 ctx.delta = ctx.delta or anchorDelta(st)
 local target, stop
 if st.t == "place" and st.cf then
  target = (ctx.cf and ctx.cf.Position) or (CFrame.new(unpack(st.cf)).Position + ctx.delta)
  stop = 2.5
 else
  local inst = resolveTower(st.id, st.nilArg)
  local pv = inst and getPivot(inst)
  if pv then target, stop = pv, 4 end
 end
 if not target and st.char then
  target, stop = Vector3.new(st.char[1], st.char[2], st.char[3]) + ctx.delta, 4
 end
 if not target then return end
 local cp = charPos()
 if cp and hdist(cp, target) > stop + 1.5 then
  Log(("[WALK] Karakter berjalan ke (%.1f, %.1f, %.1f), jarak %.0f stud"):format(target.X, target.Y, target.Z, hdist(cp, target)))
  local okW = walkTo(target, stop, CONFIG.WalkTimeout or 25)
  local cp2 = charPos()
  if okW then
   Log(("[WALK] Sampai (jarak ke target %.1f stud)"):format(cp2 and hdist(cp2, target) or -1))
  else
   Log("[!] [WALK] Belum sampai (timeout/terhalang), step tetap dicoba")
  end
  task.wait(0.2)
 end
end
local EXEC = { place = execPlace, upgrade = execUpgrade, sell = execSell, target = execTarget }
local function runMacro(macro, myMatch)
 newSession()
 local total = #macro.steps
 local function aborted()
  return (not ALIVE) or (not state.playing) or state.matchId ~= myMatch or state.haltMatch == myMatch
 end
 Log(("[PLAY] Mulai makro '%s' (%d step)"):format(tostring(macro.name), total))
 Log("[ANCHOR] Play kandidat: " .. describeCands())
 if CONFIG.WaitMapReady and not state.mapReady and state.wave <= 1
  and state.wave1At > 0 and os.clock() - state.wave1At < 60 then
  local t0, lastWait = os.clock(), 0
  while not aborted() and not state.mapReady and os.clock() - t0 < (CONFIG.MapReadyTimeout or 45) do
   if os.clock() - lastWait > 8 then
    lastWait = os.clock()
    Log("[WAIT] Menunggu sinyal MapReady (map selesai dimuat)...")
   end
   task.wait(0.25)
  end
  if not state.mapReady and not aborted() then
   Log("[!] MapReady tidak terdeteksi, makro tetap dijalankan")
  end
 end
 for i, st in ipairs(macro.steps) do
  if aborted() then return "abort" end
  local label = ("%s%s"):format(st.t, st.name and (" " .. st.name) or (" #" .. tostring(st.id)))
  state.progress = ("%d/%d  %s"):format(i, total, label)
  local lastLog = 0
  while not aborted() do
   if state.wave >= (st.wave or 0) and state.cash >= (st.cost or 0) then break end
   if os.clock() - lastLog > 8 then
    lastLog = os.clock()
    Log(("[WAIT] Step %d/%d %s: butuh wave>=%d & cash>=$%s"):format(i, total, label, st.wave or 0, fmtNum(st.cost or 0)))
   end
   task.wait(0.1)
  end
  if aborted() then return "abort" end
  local ctx, attempts = {}, 0
  while not aborted() do
   attempts = attempts + 1
   if cfg.walkToTower and CONFIG.MoveCharacter ~= false then pcall(approach, st, ctx) end
   local okRun, res = pcall(EXEC[st.t], st, ctx)
   if okRun and res then
    Log(("[OK] [%d/%d] %s%s"):format(i, total, label, (st.cost and st.cost > 0) and (" ($" .. fmtNum(st.cost) .. ")") or ""))
    break
   end
   if not okRun then Log("[!] Error step: " .. tostring(res)) end
   if attempts % 4 == 1 then
    Log(("[RETRY] Step %d/%d %s belum berhasil, menunggu cash/ulang (percobaan %d)"):format(i, total, label, attempts))
   end
   task.wait(0.5)
   while not aborted() and state.cash < (st.cost or 0) do task.wait(0.1) end
  end
 end
 if aborted() then return "abort" end
 state.progress = ("selesai (%d/%d)"):format(total, total)
 Log("[PLAY] Makro selesai untuk match ini. Menunggu match berikutnya...")
 return "done"
end
local function playLoop()
 while ALIVE and state.playing do
  local m = state.loaded
  if not m or #m.steps == 0 then
   Log("[!] Tidak ada makro. Record atau Muat dulu.")
   state.playing = false
   if uiRefresh then uiRefresh() end
   break
  end
  while ALIVE and state.playing and genv.FNTD_WaveKnown and state.wave < 1 do task.wait(0.25) end
  if not (ALIVE and state.playing) then break end
  local myMatch = state.matchId
  local res = runMacro(m, myMatch)
  if res == "done" or state.haltMatch == myMatch then
   while ALIVE and state.playing and state.matchId == myMatch do task.wait(0.25) end
  end
  task.wait(0.3)
 end
end
local function stopPlay()
 if not state.playing then return end
 state.playing = false
 Log("[PLAY] Dihentikan.")
 if uiRefresh then uiRefresh() end
end
local function startPlay()
 if state.playing then return end
 if state.recording then Log("[!] Hentikan Record dulu") return end
 if not state.loaded or #state.loaded.steps == 0 then
  Log("[!] Belum ada makro. Record atau Muat dulu.") return
 end
 if not (R.Summon and R.Upgrade and R.Sell and R.Target) then
  Log("[!] Remote tower belum ketemu") return
 end
 state.playing = true
 Log("[PLAY] Aktif. Makro akan jalan di match ini / match berikutnya.")
 if uiRefresh then uiRefresh() end
 if not state.loopRunning then
  state.loopRunning = true
  task.spawn(function()
   local ok, err = pcall(playLoop)
   if not ok then Log("[!] Error playLoop: " .. tostring(err)) end
   state.loopRunning = false
  end)
 end
end
local OWNER_KEYS = { owner = true, ownerid = true, player = true, playername = true, userid = true, placedby = true, ownername = true }
local function ownedByOther(inst)
 local known, mine = false, false
 local function check(v)
  known = true
  if v == LP or v == LP.UserId or v == LP.Name or tostring(v) == tostring(LP.UserId) then mine = true end
 end
 pcall(function()
  for k, v in pairs(inst:GetAttributes()) do
   if OWNER_KEYS[k:lower()] then check(v) end
  end
  for _, c in ipairs(inst:GetChildren()) do
   if c:IsA("ValueBase") and OWNER_KEYS[c.Name:lower()] then check(c.Value) end
  end
 end)
 return known and not mine
end
local function knownTowerNames()
 local set = {}
 local m = state.loaded
 if m then
  for _, st in ipairs(m.steps) do
   if st.t == "place" and st.name then set[st.name] = true end
  end
 end
 for _, t in ipairs(S.towers) do if t.name then set[t.name] = true end end
 return set
end
local function collectAllTowers()
 local groups = {}
 local names = knownTowerNames()
 local function add(inst)
  if not alive(inst) or ownedByOther(inst) then return end
  local pos = getPivot(inst)
  for _, g in ipairs(groups) do
   if g.name == inst.Name and pos and g.pos and (g.pos - pos).Magnitude <= 3 then
    g.insts[#g.insts + 1] = inst
    return
   end
  end
  groups[#groups + 1] = { name = inst.Name, pos = pos, insts = { inst } }
 end
 local root = towerRoot()
 if root ~= workspace then
  for _, c in ipairs(root:GetChildren()) do
   if c:IsA("Model") then
    add(c)
   elseif c:IsA("Folder") and not (Players:FindFirstChild(c.Name) and c.Name ~= LP.Name) then
    for _, d in ipairs(c:GetChildren()) do
     if d:IsA("Model") then add(d) end
    end
   end
  end
 else
  for _, o in ipairs(workspace:GetDescendants()) do
   if o:IsA("Model") and names[o.Name] then add(o) end
  end
 end
 for _, o in ipairs(getnil()) do
  if names[o.Name] and (o:IsA("Model") or o:IsA("BasePart")) then add(o) end
 end
 return groups
end
local function detectArgNil()
 local m = state.loaded
 local t, f = 0, 0
 if m then
  for _, st in ipairs(m.steps) do
   if st.nilArg == true then t = t + 1 elseif st.nilArg == false then f = f + 1 end
  end
 end
 if t + f == 0 then return true end
 return t >= f
end
local function trySell(inst)
 local cashBase = state.cash
 local inWorld = inst.Parent ~= nil
 R.Sell:FireServer(inst)
 return pollUntil(2, function()
  if not alive(inst) then return true end
  if inWorld and not inst:IsDescendantOf(game) then return true end
  return state.cash > cashBase + 0.5
 end) and true or false
end
local function nilArgById()
 local map = {}
 local m = state.loaded
 if m then
  for _, st in ipairs(m.steps) do
   if st.id and st.nilArg ~= nil and map[st.id] == nil then map[st.id] = st.nilArg end
  end
 end
 return map
end
local function groupAlreadySold(g)
 for _, inst in ipairs(g.insts) do
  local id = S.instToId[inst]
  if id and S.towers[id] and S.towers[id].sold then return true end
 end
 return false
end
local function sellAllTowers(reason)
 if state.selling then return end
 if not R.Sell then Log("[!] [AUTOSELL] Remote Sell belum ketemu") return end
 state.selling = true
 local myMatch = state.matchId
 local preferNil = detectArgNil()
 Log("[AUTOSELL] Mulai sell semua tower (" .. tostring(reason) .. ")")
 local sold1, failed1, missing1 = 0, 0, 0
 local nilMap = nilArgById()
 local ids = {}
 for id in pairs(S.towers) do ids[#ids + 1] = id end
 table.sort(ids)
 for pass = 1, 2 do
  failed1, missing1 = 0, 0
  for _, id in ipairs(ids) do
   if not ALIVE or state.matchId ~= myMatch then break end
   local t = S.towers[id]
   if t and not t.sold then
    local want = nilMap[id]
    if want == nil then want = preferNil end
    local inst = resolveTower(id, want)
    if not inst then
     missing1 = missing1 + 1
    else
     local ok = trySell(inst)
     if not ok then
      local alt = resolveTower(id, not want)
      if alt and alt ~= inst then ok = trySell(alt) end
     end
     if ok then t.sold = true; sold1 = sold1 + 1 else failed1 = failed1 + 1 end
     task.wait(0.1)
    end
   end
  end
  if failed1 == 0 then break end
 end
 Log(("[AUTOSELL] Fase 1 (tower makro): %d terjual, %d gagal, %d tidak ditemukan"):format(sold1, failed1, missing1))
 local sold2, failed2 = 0, 0
 for pass = 1, 3 do
  if not ALIVE or state.matchId ~= myMatch then break end
  local groups = {}
  for _, g in ipairs(collectAllTowers()) do
   if not groupAlreadySold(g) then groups[#groups + 1] = g end
  end
  if #groups == 0 then break end
  Log(("[AUTOSELL] Fase 2 pass %d: %d tower tersisa"):format(pass, #groups))
  failed2 = 0
  for _, g in ipairs(groups) do
   if not ALIVE or state.matchId ~= myMatch then break end
   local order = {}
   for _, inst in ipairs(g.insts) do order[#order + 1] = inst end
   table.sort(order, function(a, b)
    local an, bn = (a.Parent == nil), (b.Parent == nil)
    if an == bn then return false end
    if preferNil then return an else return not an end
   end)
   local ok = false
   for _, inst in ipairs(order) do
    ok = trySell(inst)
    if ok then break end
   end
   if ok then sold2 = sold2 + 1 else failed2 = failed2 + 1 end
   task.wait(0.1)
  end
  if failed2 == 0 then break end
 end
 Log(("[AUTOSELL] Fase 2 (pemindaian): %d terjual, %d gagal"):format(sold2, failed2))
 Log(("[AUTOSELL] Selesai: total %d terjual, %d gagal"):format(sold1 + sold2, failed1 + failed2))
 state.selling = false
 if uiRefresh then uiRefresh() end
end
task.spawn(function()
 while ALIVE do
  task.wait(1)
  pcall(function()
   if not cfg.autoSell or state.selling then return end
   if state.autoSellMatch == state.matchId then return end
   local w = tonumber(cfg.autoSellWave) or 0
   if w > 0 and state.wave >= w then
    state.autoSellMatch = state.matchId
    state.haltMatch = state.matchId
    task.spawn(sellAllTowers, "wave " .. state.wave)
   end
  end)
 end
end)
local function sanitize(n)
 n = tostring(n or "")
 n = n:gsub("[^%w_%- ]", "")
 n = n:gsub("^%s+", "")
 n = n:gsub("%s+$", "")
 return n
end
local function ensureFolder()
 if hasFS and not isfolder(CONFIG.Folder) then makefolder(CONFIG.Folder) end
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
  local legacy = CONFIG.Folder .. "/_settings.json"
  if not isfile(p) and isfile(legacy) then
   writefile(p, readfile(legacy))
  end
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
 if not hasFS then Log("[!] Executor tidak punya file system, tidak bisa Save") return end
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
local DIFF_NAMES = { "Easy", "Medium", "Hard", "Impossible", "Nightmare" }
local ENDLESS_ID = "99"
local function sendVote()
 local r = getRemote("Remotes", "Main", "Vote")
 if not r then Log("[!] Remote Vote tidak ditemukan") return end
 if cfg.voteMode == "endless" then
  local pick = math.clamp(math.floor(tonumber(cfg.endlessPick) or 2), 1, 9)
  r:FireServer(ENDLESS_ID, pick, 1)
  Log(("[VOTE] Endless | Map %d"):format(pick))
  return
 end
 local night = math.clamp(math.floor(tonumber(cfg.voteNight) or 1), 1, 6)
 local diff = math.clamp(math.floor(tonumber(cfg.voteDiff) or 1), 1, 5)
 r:FireServer(tostring(cfg.voteMap or "1"), night, diff)
 Log(("[VOTE] Normal | Map %s | Night %d | %s"):format(tostring(cfg.voteMap), night, DIFF_NAMES[diff]))
end
local guiCache = { endText = nil, vote = false, t = 0 }
local function scanGui()
 local pg = LP:FindFirstChild("PlayerGui")
 if not pg then return nil, false end
 local endText, vote, n = nil, false, 0
 for _, o in ipairs(pg:GetDescendants()) do
  n = n + 1
  if n % 400 == 0 then task.wait() end
  if (o:IsA("TextLabel") or o:IsA("TextButton")) and o.Text ~= "" and #o.Text <= 40 and not isOurs(o) then
   local t = o.Text:lower()
   if not endText then
    for _, k in ipairs(CONFIG.EndKeywords) do
     if t:find(k, 1, true) and guiVisible(o) then endText = o.Text break end
    end
   end
   if not vote then
    for _, k in ipairs(CONFIG.VoteKeywords) do
     if t:find(k, 1, true) and guiVisible(o) then vote = true break end
    end
   end
  end
  if endText and vote then break end
 end
 return endText, vote
end
local function refreshGuiCache()
 if os.clock() - guiCache.t < 2.4 then return end
 guiCache.t = os.clock()
 guiCache.endText, guiCache.vote = scanGui()
end
local function votePresent() refreshGuiCache() return guiCache.vote end
local function endPresentText() refreshGuiCache() return guiCache.endText end
local ENCH_VARIANTS = { "Damage I", "Damage II", "Damage III", "Range I", "Range II", "Range III", "Speed I", "Speed II", "Speed III", "Boss Killer", "Withered", "Puppets Nightmare", "Shadow" }
local ROMAN_TIER = { i = "I", ii = "II", iii = "III", ["1"] = "I", ["2"] = "II", ["3"] = "III" }
local function plainLower(t) return (tostring(t):gsub("<[^>]->", ""):lower():gsub("[^%a]", "")) end
local function matchEnchant(text)
 local t = tostring(text or ""):gsub("<[^>]->", "")
 t = t:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
 if t == "boss killer" then return "Boss Killer" end
 if t == "withered" then return "Withered" end
 if t == "puppets nightmare" or t == "puppet's nightmare" then return "Puppets Nightmare" end
 if t == "shadow" then return "Shadow" end
 local kind, tier = t:match("^(%a+)%s+([ivx%d]+)")
 if (kind == "damage" or kind == "range" or kind == "speed") and ROMAN_TIER[tier] then
  return kind:sub(1, 1):upper() .. kind:sub(2) .. " " .. ROMAN_TIER[tier]
 end
 return nil
end
local ench = { rolls = 0, open = false, last = "-", same = 0, hinted = false }
local enchUI
local function viewMax()
 local cam = workspace.CurrentCamera
 local vp = cam and cam.ViewportSize or Vector2.new(1000, 500)
 return math.max(vp.X, vp.Y)
end
local function findEnchantUI()
 if enchUI and enchUI.btn.Parent and guiVisible(enchUI.btn) then return enchUI.btn end
 enchUI = nil
 local pg = LP:FindFirstChild("PlayerGui")
 if not pg then return nil end
 local btn, title, n = nil, nil, 0
 local names = {}
 for _, o in ipairs(pg:GetDescendants()) do
  n = n + 1
  if n % 500 == 0 then task.wait() end
  if (o:IsA("TextButton") or o:IsA("TextLabel")) and #o.Text > 0 and #o.Text <= 40 and not isOurs(o) and guiVisible(o) then
   local pl = plainLower(o.Text)
   if pl == "enchant" and not btn then btn = o
   elseif pl == "enchants" and not title then title = o
   elseif #names < 30 and matchEnchant(o.Text) then names[#names + 1] = o end
  end
 end
 if not btn then return nil end
 local ok = title ~= nil
 if not ok then
  local maxD = (CONFIG.EnchantReadRadius or 0.5) * viewMax()
  local bpos = btn.AbsolutePosition + btn.AbsoluteSize / 2
  for _, o in ipairs(names) do
   if (o.AbsolutePosition + o.AbsoluteSize / 2 - bpos).Magnitude <= maxD then ok = true break end
  end
 end
 if not ok then return nil end
 enchUI = { btn = btn, title = title or btn }
 return btn
end
local function inChances(o)
 local p = o.Parent
 while p and p ~= game do
  if p.Name:lower():find("chance") then return true end
  p = p.Parent
 end
 return false
end
local function readEnchant()
 local btn = findEnchantUI()
 if not btn then return nil, nil end
 local maxD = (CONFIG.EnchantReadRadius or 0.5) * viewMax()
 local bpos = btn.AbsolutePosition + btn.AbsoluteSize / 2
 local anc = btn.Parent
 for _ = 1, 8 do
  if not anc or anc:IsA("PlayerGui") then break end
  local best, bd
  for _, o in ipairs(anc:GetDescendants()) do
   if o ~= btn and (o:IsA("TextLabel") or o:IsA("TextButton")) and guiVisible(o) then
    local m = matchEnchant(o.Text)
    if m and not inChances(o) then
     local d = (o.AbsolutePosition + o.AbsoluteSize / 2 - bpos).Magnitude
     if o.Name == "Enchant" then d = d - 1e6 end
     if d <= maxD and (not bd or d < bd) then best, bd = m, d end
    end
   end
  end
  if best then return best, btn end
  anc = anc.Parent
 end
 return nil, btn
end
local function describeEnchantCands(btn)
 local out = {}
 local maxD = (CONFIG.EnchantReadRadius or 0.5) * viewMax()
 local bpos = btn.AbsolutePosition + btn.AbsoluteSize / 2
 local anc = btn.Parent
 for _ = 1, 3 do if anc and anc.Parent and not anc.Parent:IsA("PlayerGui") then anc = anc.Parent end end
 if anc then
  for _, o in ipairs(anc:GetDescendants()) do
   if (o:IsA("TextLabel") or o:IsA("TextButton")) and #o.Text > 0 and #o.Text <= 24 and guiVisible(o)
    and (o.AbsolutePosition + o.AbsoluteSize / 2 - bpos).Magnitude <= maxD then
    out[#out + 1] = o.Name .. "=" .. o.Text
    if #out >= 10 then break end
   end
  end
 end
 return table.concat(out, " | ")
end
local function enchantStop(reason, success)
 cfg.autoEnchant = false
 saveSettings()
 Log("[ENCHANT] " .. (success and "SELESAI: " or "Berhenti: ") .. reason)
 if success then
  pcall(function()
   game:GetService("StarterGui"):SetCore("SendNotification", { Title = "FNTD Legacy", Text = "Enchant didapat: " .. reason, Duration = 8 })
  end)
 end
 if uiRefresh then uiRefresh() end
end
local function enchantTick()
 local btn = findEnchantUI()
 if not btn then
  if ench.open then
   ench.open = false
   state.enchantArgs = nil
   ench.rolls, ench.same, ench.hinted = 0, 0, false
   Log("[ENCHANT] UI enchant ditutup" .. (cfg.autoEnchant and ". Buka lagi dan tekan ENCHANT sekali untuk melanjutkan" or ""))
  end
  return
 end
 if not ench.open then Log("[ENCHANT] UI enchant terbuka") end
 ench.open = true
 if not cfg.autoEnchant then return end
 local targets = 0
 for _ in pairs(cfg.enchantTargets) do targets = targets + 1 end
 if targets == 0 then enchantStop("belum ada target enchant yang dipilih") return end
 if not state.enchantArgs then
  if not ench.hinted then
   ench.hinted = true
   Log("[ENCHANT] UI enchant terdeteksi. Tekan tombol ENCHANT sekali secara manual agar skrip mengenali unitnya")
  end
  return
 end
 local cur = readEnchant()
 if not cur then
  enchantStop("tidak bisa membaca enchant saat ini. Kandidat label: " .. describeEnchantCands(btn))
  return
 end
 ench.last = cur
 if cfg.enchantTargets[cur] then enchantStop(cur, true) return end
 if ench.rolls >= (CONFIG.EnchantMaxRolls or 300) then enchantStop("batas " .. ench.rolls .. " enchant tercapai") return end
 local r = getRemote("Remotes", "Misc", "Enchant")
 if not r then enchantStop("remote Enchant tidak ditemukan") return end
 local args = state.enchantArgs
 r:FireServer(unpack(args, 1, args.n or #args))
 ench.rolls = ench.rolls + 1
 local t0, new = os.clock(), nil
 repeat
  task.wait(0.2)
  new = (readEnchant())
 until (new and new ~= cur) or os.clock() - t0 > 2.5 or not cfg.autoEnchant
 if new and new ~= cur then ench.same = 0 else ench.same = ench.same + 1 end
 if new then ench.last = new end
 Log(("[ENCHANT] Roll #%d: %s"):format(ench.rolls, new or cur))
 if new and cfg.enchantTargets[new] then enchantStop(new, true) return end
 if ench.same >= 6 then enchantStop("hasil tidak berubah 6x berturut-turut (resource habis atau ditolak server?)") return end
 task.wait(CONFIG.EnchantDelay or 1)
end
local function enchantStatusText()
 local names = {}
 for _, v in ipairs(ENCH_VARIANTS) do if cfg.enchantTargets[v] then names[#names + 1] = v end end
 local tgt = #names == 0 and "(belum dipilih)" or (#names <= 3 and table.concat(names, ", ") or (#names .. " target dipilih"))
 return ("Target: %s\nUI: %s | Klik: %d | Unit: %s | Roll: %d\nTerakhir: %s"):format(
  tgt, ench.open and "terbuka" or "tertutup", state.enchantCaptures or 0, state.enchantArgs and "siap" or "belum", ench.rolls, ench.last)
end
local function shortPath(o)
 local parts, cur = {}, o
 for _ = 1, 4 do
  if not cur or cur == game then break end
  table.insert(parts, 1, cur.Name)
  cur = cur.Parent
 end
 return table.concat(parts, ".")
end
local function enchantDiag()
 Log(("[DIAG] Hook terpasang: %s | klik ENCHANT tertangkap: %d | unit siap: %s"):format(
  tostring(genv.FNTD_HookInstalled), state.enchantCaptures or 0, tostring(state.enchantArgs ~= nil)))
 if state.enchantArgs then
  local d = {}
  for i = 1, (state.enchantArgs.n or #state.enchantArgs) do d[i] = describeArg(state.enchantArgs[i]) end
  Log("[DIAG] Argumen Enchant: " .. table.concat(d, ", "))
 end
 local r = getRemote("Remotes", "Misc", "Enchant")
 Log("[DIAG] Remote Enchant: " .. (r and r:GetFullName() or "TIDAK ADA"))
 local pg = LP:FindFirstChild("PlayerGui")
 if not pg then return end
 local found, names, n = {}, {}, 0
 for _, o in ipairs(pg:GetDescendants()) do
  n = n + 1
  if n % 500 == 0 then task.wait() end
  if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOurs(o) and #o.Text > 0 and #o.Text <= 40 and guiVisible(o) then
   if o.Text:lower():find("enchant", 1, true) and #found < 10 then found[#found + 1] = shortPath(o) .. "='" .. o.Text .. "'" end
   local m = matchEnchant(o.Text)
   if m and #names < 10 then names[#names + 1] = shortPath(o) .. "='" .. o.Text .. "'->" .. m end
  end
 end
 Log("[DIAG] Label berisi 'enchant': " .. (#found > 0 and table.concat(found, " | ") or "tidak ada"))
 Log("[DIAG] Label nama enchant: " .. (#names > 0 and table.concat(names, " | ") or "tidak ada"))
 local cur, btn = readEnchant()
 Log(("[DIAG] UI terdeteksi: %s | enchant terbaca: %s"):format(tostring(btn ~= nil), tostring(cur)))
end
task.spawn(function()
 while ALIVE do
  pcall(enchantTick)
  task.wait(cfg.autoEnchant and 0.5 or 2)
 end
end)

-- === NEW SIDEBAR UI ===
local C = {
 bg = Color3.fromRGB(18, 18, 22), panel = Color3.fromRGB(28, 28, 35),
 acc = Color3.fromRGB(0, 122, 255), accent = Color3.fromRGB(0, 122, 255),
 red = Color3.fromRGB(200, 60, 60), green = Color3.fromRGB(46, 160, 90),
 txt = Color3.fromRGB(235, 235, 240), dim = Color3.fromRGB(150, 150, 165),
 sidebar = Color3.fromRGB(22, 22, 28), hover = Color3.fromRGB(40, 40, 50),
}
local function mk(class, props, parent)
 local o = Instance.new(class)
 for k, v in pairs(props) do o[k] = v end
 o.Parent = parent
 return o
end
local function corner(o, r) mk("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end
local function btn(parent, text, pos, size, color)
 local b = mk("TextButton", {
  Text = text, Position = pos, Size = size, BackgroundColor3 = color or C.acc,
  TextColor3 = C.txt, Font = Enum.Font.GothamBold, TextSize = 13, BorderSizePixel = 0,
  AutoButtonColor = false,
 }, parent)
 corner(b, 8)
 return b
end
local function label(parent, text, pos, size, ts)
 return mk("TextLabel", {
  Text = text, Position = pos, Size = size, BackgroundTransparency = 1, TextColor3 = C.txt,
  Font = Enum.Font.GothamMedium, TextSize = ts or 12, TextXAlignment = Enum.TextXAlignment.Left,
  TextWrapped = true,
 }, parent)
end

-- Sidebar state
local sidebarExpanded = true
local SIDEBAR_WIDTH = 180
local SIDEBAR_COLLAPSED = 50
local currentTab = "Kontrol"

local function makeDraggable(handle, target, onTap)
 local dragging, moved, startIn, startPos = false, false, nil, nil
 conns[#conns + 1] = handle.InputBegan:Connect(function(input)
  if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
   dragging, moved = true, false
   startIn, startPos = input.Position, target.Position
   local c
   c = input.Changed:Connect(function()
    if input.UserInputState == Enum.UserInputState.End then
     dragging = false
     if c then c:Disconnect() end
     if not moved and onTap then onTap() end
    end
   end)
  end
 end)
 conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
  if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
   local d = input.Position - startIn
   if d.Magnitude > 6 then moved = true end
   if moved then
    target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
   end
  end
 end)
end

local gui, mainFrame, sidebar, contentFrame, mini, statusLbl, infoLbl, recBtn, playBtn, logScroll, listFrame, nameBox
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

local menuItems = {"Kontrol", "Makro", "Vote", "Sell", "Ench", "Log"}
local menuIcons = {Kontrol="⌨", Makro="📁", Vote="🗳", Sell="💰", Ench="✨", Log="📋"}
local menuButtons = {}
local pages = {}

local function updateSidebarSize()
 if not sidebar or not mainFrame then return end
 local targetWidth = sidebarExpanded and SIDEBAR_WIDTH or SIDEBAR_COLLAPSED
 sidebar.Size = UDim2.fromOffset(targetWidth, 360)
 contentFrame.Size = UDim2.fromOffset(310 - targetWidth, 360)
 contentFrame.Position = UDim2.fromOffset(targetWidth, 0)
 
 -- Update menu button text visibility
 for name, btnData in pairs(menuButtons) do
  if btnData.lbl then
   btnData.lbl.Visible = sidebarExpanded
  end
 end
 
 -- Update toggle button
 if menuButtons._toggle then
  menuButtons._toggle.Text = sidebarExpanded and "◀" or "▶"
 end
 
 -- Update logo text
 if menuButtons._logoLbl then
  menuButtons._logoLbl.Visible = sidebarExpanded
 end
end

local function showPage(pageName)
 currentTab = pageName
 for name, p in pairs(pages) do
  p.Visible = (name == pageName)
 end
 for name, btnData in pairs(menuButtons) do
  if name:sub(1,1) ~= "_" and btnData.btn then
   btnData.btn.BackgroundColor3 = (name == pageName) and C.acc or C.sidebar
   btnData.btn.TextColor3 = (name == pageName) and C.txt or C.dim
  end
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
 
 -- Main container (hidden by default, shown when mini clicked)
 mainFrame = mk("Frame", {
  Size = UDim2.fromOffset(310, 360), Position = UDim2.fromOffset(16, 70),
  BackgroundColor3 = C.bg, BorderSizePixel = 0, Active = true, Visible = false,
 }, gui)
 corner(mainFrame, 12)
 mk("UIStroke", { Color = C.acc, Thickness = 1.5 }, mainFrame)
 
 -- Left Sidebar
 sidebar = mk("Frame", {
  Size = UDim2.fromOffset(SIDEBAR_WIDTH, 360), Position = UDim2.fromOffset(0, 0),
  BackgroundColor3 = C.sidebar, BorderSizePixel = 0,
 }, mainFrame)
 corner(sidebar, 12)
 
 -- Logo button at top
 local logoBtn = mk("TextButton", {
  Text = "", Size = UDim2.fromOffset(SIDEBAR_WIDTH - 10, 44), Position = UDim2.fromOffset(5, 8),
  BackgroundColor3 = C.panel, BorderSizePixel = 0, AutoButtonColor = false,
 }, sidebar)
 corner(logoBtn, 8)
 
 local logoIcon = mk("TextLabel", {
  Text = "FN", Size = UDim2.fromOffset(36, 36), Position = UDim2.fromOffset(4, 4),
  BackgroundColor3 = C.acc, TextColor3 = C.txt, Font = Enum.Font.GothamBold,
  TextSize = 14, BorderSizePixel = 0,
 }, logoBtn)
 corner(logoIcon, 6)
 
 local logoLbl = mk("TextLabel", {
  Text = "FNTD Legacy", Size = UDim2.fromOffset(120, 36), Position = UDim2.fromOffset(44, 4),
  BackgroundTransparency = 1, TextColor3 = C.txt, Font = Enum.Font.GothamBold,
  TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
 }, logoBtn)
 menuButtons._logoLbl = logoLbl
 
 -- Version label
 local verLbl = mk("TextLabel", {
  Text = "v" .. VERSION, Size = UDim2.fromOffset(100, 16), Position = UDim2.fromOffset(44, 26),
  BackgroundTransparency = 1, TextColor3 = C.dim, Font = Enum.Font.Gotham,
  TextSize = 10, TextXAlignment = Enum.TextXAlignment.Left,
 }, logoBtn)
 verLbl.Visible = sidebarExpanded
 
 -- Menu items container
 local menuContainer = mk("Frame", {
  Size = UDim2.fromOffset(SIDEBAR_WIDTH - 10, 220), Position = UDim2.fromOffset(5, 60),
  BackgroundTransparency = 1,
 }, sidebar)
 
 -- Create menu buttons
 for i, name in ipairs(menuItems) do
  local yPos = (i - 1) * 36
  local menuBtn = mk("TextButton", {
   Text = "", Size = UDim2.fromOffset(SIDEBAR_WIDTH - 10, 32), Position = UDim2.fromOffset(0, yPos),
   BackgroundColor3 = C.sidebar, BorderSizePixel = 0, AutoButtonColor = false,
  }, menuContainer)
  corner(menuBtn, 6)
  
  local iconLbl = mk("TextLabel", {
   Text = menuIcons[name] or "?", Size = UDim2.fromOffset(28, 32), Position = UDim2.fromOffset(4, 0),
   BackgroundTransparency = 1, TextColor3 = C.dim, Font = Enum.Font.GothamBold,
   TextSize = 16, TextXAlignment = Enum.TextXAlignment.Center,
  }, menuBtn)
  
  local nameLbl = mk("TextLabel", {
   Text = name, Size = UDim2.fromOffset(SIDEBAR_WIDTH - 50, 32), Position = UDim2.fromOffset(32, 0),
   BackgroundTransparency = 1, TextColor3 = C.dim, Font = Enum.Font.GothamMedium,
   TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
  }, menuBtn)
  
  menuButtons[name] = {btn = menuBtn, lbl = nameLbl, icon = iconLbl}
  
  conns[#conns + 1] = menuBtn.Activated:Connect(function()
   showPage(name)
  end)
  
  -- Hover effect
  conns[#conns + 1] = menuBtn.MouseEnter:Connect(function()
   if currentTab ~= name then
    menuBtn.BackgroundColor3 = C.hover
   end
  end)
  conns[#conns + 1] = menuBtn.MouseLeave:Connect(function()
   if currentTab ~= name then
    menuBtn.BackgroundColor3 = C.sidebar
   end
  end)
 end
 
 -- Toggle sidebar button
 local toggleBtn = mk("TextButton", {
  Text = "◀", Size = UDim2.fromOffset(32, 32), Position = UDim2.fromOffset(SIDEBAR_WIDTH - 38, 320),
  BackgroundColor3 = C.panel, TextColor3 = C.dim, Font = Enum.Font.GothamBold,
  TextSize = 12, BorderSizePixel = 0, AutoButtonColor = false,
 }, sidebar)
 corner(toggleBtn, 6)
 menuButtons._toggle = toggleBtn
 
 conns[#conns + 1] = toggleBtn.Activated:Connect(function()
  sidebarExpanded = not sidebarExpanded
  updateSidebarSize()
 end)
 
 -- Right content area
 contentFrame = mk("Frame", {
  Size = UDim2.fromOffset(310 - SIDEBAR_WIDTH, 360), Position = UDim2.fromOffset(SIDEBAR_WIDTH, 0),
  BackgroundTransparency = 1,
 }, mainFrame)
 
 -- Status bar at top of content
 local statusFrame = mk("Frame", {
  Size = UDim2.new(1, 0, 0, 32), Position = UDim2.fromOffset(0, 0),
  BackgroundColor3 = C.panel, BorderSizePixel = 0,
 }, contentFrame)
 corner(statusFrame, 0)
 
 statusLbl = label(statusFrame, "W0 | $0", UDim2.fromOffset(8, 0), UDim2.fromOffset(200, 32), 12)
 statusLbl.TextColor3 = C.dim
 
 local minBtn = btn(statusFrame, "−", UDim2.fromOffset(105, 4), UDim2.fromOffset(24, 24), C.panel)
 minBtn.TextSize = 16
 
 -- Mini button (shown when main is hidden)
 mini = mk("TextButton", {
  Text = "FN", Size = UDim2.fromOffset(46, 46), Position = UDim2.fromOffset(10, 140),
  BackgroundColor3 = C.acc, TextColor3 = C.txt, Font = Enum.Font.GothamBold, TextSize = 16,
  BorderSizePixel = 0, AutoButtonColor = false,
 }, gui)
 corner(mini, 23)
 
 local function clampPos(pos, size)
  local cam = workspace.CurrentCamera
  local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
  local x = math.clamp(pos.X.Offset, 0, math.max(0, vp.X - size.X))
  local y = math.clamp(pos.Y.Offset, 0, math.max(0, vp.Y - size.Y))
  return UDim2.fromOffset(x, y)
 end
 
 local function showMain()
  mainFrame.Position = clampPos(mini.Position, Vector2.new(310, 360))
  mainFrame.Visible, mini.Visible = true, false
 end
 local function showMini()
  mini.Position = clampPos(mainFrame.Position, Vector2.new(46, 46))
  mainFrame.Visible, mini.Visible = false, true
 end
 
 conns[#conns + 1] = minBtn.Activated:Connect(showMini)
 conns[#conns + 1] = logoBtn.Activated:Connect(showMini)
 makeDraggable(mini, mini, showMain)
 makeDraggable(statusFrame, mainFrame, nil)
 
 -- Page containers
 for i, name in ipairs(menuItems) do
  local pageFrame = mk("Frame", {
   Size = UDim2.fromOffset(310 - SIDEBAR_WIDTH, 328), Position = UDim2.fromOffset(0, 32),
   BackgroundTransparency = 1, Visible = false,
  }, contentFrame)
  pages[name] = pageFrame
 end
 
 -- === KONTROL PAGE ===
 local pk = pages["Kontrol"]
 recBtn = btn(pk, "REC", UDim2.fromOffset(4, 4), UDim2.fromOffset(60, 36), C.red)
 playBtn = btn(pk, "PLAY", UDim2.fromOffset(68, 4), UDim2.fromOffset(60, 36), C.green)
 infoLbl = label(pk, "", UDim2.fromOffset(4, 46), UDim2.fromOffset(120, 40), 11)
 infoLbl.TextColor3 = C.dim
 
 local function toggle(y, text, key, x, w)
  local b = btn(pk, "", UDim2.fromOffset(x or 4, y), UDim2.fromOffset(w or 122, 22), C.panel)
  b.TextSize = 10
  local function upd()
   b.Text = text .. ": " .. (cfg[key] and "ON" or "OFF")
   b.BackgroundColor3 = cfg[key] and C.green or C.panel
  end
  conns[#conns + 1] = b.Activated:Connect(function()
   cfg[key] = not cfg[key]
   saveSettings()
   upd()
   Log(text .. " = " .. (cfg[key] and "ON" or "OFF"))
  end)
  toggleUpdaters[#toggleUpdaters + 1] = upd
  upd()
 end
 
 toggle(90, "Auto Speed", "autoSpeed")
 toggle(116, "Auto Play Again", "autoPlayAgain", 64, 122)
 toggle(142, "Auto Rejoin", "autoRejoin")
 toggle(168, "Walk to Tower", "walkToTower", 64, 122)
 toggle(194, "Anti AFK", "antiAfk")
 toggle(220, "Auto Execute", "autoExec", 64, 122)
 toggle(246, "Claim Playtime", "autoClaim")
 toggle(272, "Claim Quest", "autoClaimQuest", 64, 122)
 
 conns[#conns + 1] = recBtn.Activated:Connect(function()
  if state.recording then stopRecord() else startRecord() end
 end)
 conns[#conns + 1] = playBtn.Activated:Connect(function()
  if state.playing then stopPlay() else startPlay() end
 end)
 
 -- === MAKRO PAGE ===
 local pm = pages["Makro"]
 nameBox = mk("TextBox", {
  Size = UDim2.fromOffset(122, 28), Position = UDim2.fromOffset(4, 4), BackgroundColor3 = C.panel,
  TextColor3 = C.txt, PlaceholderText = "Nama", PlaceholderColor3 = C.dim, Text = cfg.selected or "",
  Font = Enum.Font.Gotham, TextSize = 11, ClearTextOnFocus = false, BorderSizePixel = 0,
 }, pm)
 corner(nameBox, 6)
 
 local bSave = btn(pm, "S", UDim2.fromOffset(4, 36), UDim2.fromOffset(38, 24), C.green)
 bSave.TextSize = 11
 local bLoad = btn(pm, "M", UDim2.fromOffset(46, 36), UDim2.fromOffset(38, 24), C.acc)
 bLoad.TextSize = 11
 local bDel = btn(pm, "X", UDim2.fromOffset(88, 36), UDim2.fromOffset(38, 24), C.red)
 bDel.TextSize = 11
 
 listFrame = mk("ScrollingFrame", {
  Size = UDim2.fromOffset(122, 200), Position = UDim2.fromOffset(4, 66), BackgroundColor3 = C.panel,
  BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
 }, pm)
 corner(listFrame, 6)
 mk("UIListLayout", { Padding = UDim.new(0, 2) }, listFrame)
 mk("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }, listFrame)
 
 local function pickName()
  local n = sanitize(nameBox.Text)
  if n == "" then n = uiSelected or "" end
  return n
 end
 conns[#conns + 1] = bSave.Activated:Connect(function() saveMacro(pickName()) end)
 conns[#conns + 1] = bLoad.Activated:Connect(function() loadMacro(uiSelected or pickName()) end)
 conns[#conns + 1] = bDel.Activated:Connect(function() deleteMacro(uiSelected or pickName()) end)
 
 uiRefreshList = function()
  for _, c in ipairs(listFrame:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
  for i, n in ipairs(listMacros()) do
   local b = btn(listFrame, n, UDim2.new(), UDim2.new(1, -4, 0, 24), (n == uiSelected) and C.acc or C.bg)
   b.TextSize = 10
   b.LayoutOrder = i
   b.Activated:Connect(function()
    uiSelected = n
    cfg.selected = n
    saveSettings()
    nameBox.Text = n
    uiRefreshList()
   end)
  end
 end
 
 -- === VOTE PAGE ===
 local pv = pages["Vote"]
 local voteInfo
 local stepUpdaters = {}
 local function isEndless() return cfg.voteMode == "endless" end
 local function updInfo()
  if not voteInfo then return end
  if isEndless() then
   voteInfo.Text = ("Endless: Map %d"):format(cfg.endlessPick)
  else
   voteInfo.Text = ("Map %s | N%d | %s"):format(tostring(cfg.voteMap), cfg.voteNight, DIFF_NAMES[cfg.voteDiff])
  end
 end
 
 local vt = btn(pv, "", UDim2.fromOffset(4, 4), UDim2.fromOffset(122, 26), C.panel)
 vt.TextSize = 10
 local function updVT()
  vt.Text = "Auto Vote: " .. (cfg.autoVote and "ON" or "OFF")
  vt.BackgroundColor3 = cfg.autoVote and C.green or C.panel
 end
 conns[#conns + 1] = vt.Activated:Connect(function()
  cfg.autoVote = not cfg.autoVote
  saveSettings(); updVT()
  Log("Auto Vote = " .. (cfg.autoVote and "ON" or "OFF"))
 end)
 toggleUpdaters[#toggleUpdaters + 1] = updVT
 updVT()
 
 local vm = btn(pv, "", UDim2.fromOffset(4, 34), UDim2.fromOffset(122, 26), C.panel)
 vm.TextSize = 10
 local function updVM()
  vm.Text = "Mode: " .. (isEndless() and "Endless" or "Normal")
  vm.BackgroundColor3 = isEndless() and C.acc or C.panel
 end
 toggleUpdaters[#toggleUpdaters + 1] = updVM
 updVM()
 
 local normalF = mk("Frame", { Size = UDim2.fromOffset(122, 100), Position = UDim2.fromOffset(4, 64), BackgroundTransparency = 1 }, pv)
 local endlessF = mk("Frame", { Size = UDim2.fromOffset(122, 100), Position = UDim2.fromOffset(4, 64), BackgroundTransparency = 1 }, pv)
 
 local function stepper(parent, y, title, get, set, textFn)
  label(parent, title, UDim2.fromOffset(0, y), UDim2.fromOffset(40, 24), 10)
  local bm = btn(parent, "-", UDim2.fromOffset(42, y), UDim2.fromOffset(24, 24), C.panel)
  bm.TextSize = 12
  local val = label(parent, "", UDim2.fromOffset(68, y), UDim2.fromOffset(40, 24), 11)
  val.TextXAlignment = Enum.TextXAlignment.Center
  val.Font = Enum.Font.GothamBold
  local bp = btn(parent, "+", UDim2.fromOffset(100, y), UDim2.fromOffset(24, 24), C.panel)
  bp.TextSize = 12
  local function upd() val.Text = textFn(get()) end
  conns[#conns + 1] = bm.Activated:Connect(function() set(get() - 1); upd(); saveSettings(); updInfo() end)
  conns[#conns + 1] = bp.Activated:Connect(function() set(get() + 1); upd(); saveSettings(); updInfo() end)
  stepUpdaters[#stepUpdaters + 1] = upd
  upd()
 end
 
 label(normalF, "Map", UDim2.fromOffset(0, 0), UDim2.fromOffset(30, 24), 10)
 local mapBox = mk("TextBox", {
  Size = UDim2.fromOffset(80, 24), Position = UDim2.fromOffset(42, 0), BackgroundColor3 = C.panel,
  TextColor3 = C.txt, Text = tostring(cfg.voteMap), Font = Enum.Font.GothamBold, TextSize = 11,
  ClearTextOnFocus = false, BorderSizePixel = 0,
 }, normalF)
 corner(mapBox, 6)
 conns[#conns + 1] = mapBox.FocusLost:Connect(function()
  local v = (mapBox.Text:gsub("%s", ""))
  if v == "" then v = "1" end
  cfg.voteMap = v; mapBox.Text = v
  saveSettings(); updInfo()
 end)
 
 stepper(normalF, 28, "Night", function() return cfg.voteNight end,
  function(v) cfg.voteNight = math.clamp(v, 1, 6) end, function(v) return "N"..v end)
 stepper(normalF, 56, "Diff", function() return cfg.voteDiff end,
  function(v) cfg.voteDiff = math.clamp(v, 1, 5) end, function(v) return DIFF_NAMES[v]:sub(1,4) end)
 
 stepper(endlessF, 0, "Map", function() return cfg.endlessPick end,
  function(v) cfg.endlessPick = math.clamp(v, 1, 9) end, function(v) return "M"..v end)
 
 local function showModeUI()
  normalF.Visible = not isEndless()
  endlessF.Visible = isEndless()
 end
 showModeUI()
 
 conns[#conns + 1] = vm.Activated:Connect(function()
  cfg.voteMode = isEndless() and "normal" or "endless"
  saveSettings()
  updVM(); showModeUI(); updInfo()
  Log("Mode Vote = " .. (isEndless() and "Endless" or "Normal"))
 end)
 
 local bNow = btn(pv, "Vote", UDim2.fromOffset(4, 168), UDim2.fromOffset(122, 28), C.acc)
 bNow.TextSize = 11
 conns[#conns + 1] = bNow.Activated:Connect(function() task.spawn(sendVote) end)
 voteInfo = label(pv, "", UDim2.fromOffset(4, 200), UDim2.fromOffset(120, 36), 10)
 voteInfo.TextColor3 = C.dim
 updInfo()
 
 -- === SELL PAGE ===
 local ps = pages["Sell"]
 local sellInfo
 local function updSellInfo()
  if sellInfo then
   sellInfo.Text = ("Wave %d: sell all"):format(tonumber(cfg.autoSellWave) or 0)
  end
 end
 
 local sa = btn(ps, "", UDim2.fromOffset(4, 4), UDim2.fromOffset(122, 26), C.panel)
 sa.TextSize = 10
 local function updSA()
  sa.Text = "Auto Sell: " .. (cfg.autoSell and "ON" or "OFF")
  sa.BackgroundColor3 = cfg.autoSell and C.green or C.panel
  updSellInfo()
 end
 conns[#conns + 1] = sa.Activated:Connect(function()
  cfg.autoSell = not cfg.autoSell
  saveSettings(); updSA()
  Log("Auto Sell = " .. (cfg.autoSell and "ON" or "OFF"))
 end)
 toggleUpdaters[#toggleUpdaters + 1] = updSA
 
 label(ps, "Wave", UDim2.fromOffset(4, 36), UDim2.fromOffset(40, 24), 10)
 local waveBox = mk("TextBox", {
  Size = UDim2.fromOffset(80, 24), Position = UDim2.fromOffset(42, 36), BackgroundColor3 = C.panel,
  TextColor3 = C.txt, Text = tostring(cfg.autoSellWave), Font = Enum.Font.GothamBold, TextSize = 11,
  ClearTextOnFocus = false, BorderSizePixel = 0,
 }, ps)
 corner(waveBox, 6)
 conns[#conns + 1] = waveBox.FocusLost:Connect(function()
  local n = tonumber((waveBox.Text:gsub("%D", "")))
  if not n or n < 1 then n = 151 end
  cfg.autoSellWave = n
  waveBox.Text = tostring(n)
  saveSettings(); updSellInfo()
 end)
 
 local bSell = btn(ps, "SELL ALL", UDim2.fromOffset(4, 68), UDim2.fromOffset(122, 28), C.red)
 bSell.TextSize = 11
 conns[#conns + 1] = bSell.Activated:Connect(function()
  state.haltMatch = state.matchId
  task.spawn(sellAllTowers, "manual")
 end)
 
 sellInfo = label(ps, "", UDim2.fromOffset(4, 100), UDim2.fromOffset(120, 60), 10)
 sellInfo.TextColor3 = C.dim
 updSA()
 
 -- === ENCH PAGE ===
 local pe = pages["Ench"]
 local enchInfo
 local ae = btn(pe, "", UDim2.fromOffset(4, 4), UDim2.fromOffset(90, 24), C.panel)
 ae.TextSize = 10
 local bDiag = btn(pe, "Diag", UDim2.fromOffset(98, 4), UDim2.fromOffset(30, 24), C.acc)
 bDiag.TextSize = 9
 conns[#conns + 1] = bDiag.Activated:Connect(function() task.spawn(enchantDiag) end)
 
 local function updAE()
  ae.Text = "Auto: " .. (cfg.autoEnchant and "ON" or "OFF")
  ae.BackgroundColor3 = cfg.autoEnchant and C.green or C.panel
  if enchInfo then enchInfo.Text = enchantStatusText() end
 end
 conns[#conns + 1] = ae.Activated:Connect(function()
  cfg.autoEnchant = not cfg.autoEnchant
  ench.rolls, ench.same, ench.hinted = 0, 0, false
  saveSettings(); updAE()
  Log("Auto Enchant = " .. (cfg.autoEnchant and "ON" or "OFF"))
 end)
 toggleUpdaters[#toggleUpdaters + 1] = updAE
 
 enchInfo = label(pe, "", UDim2.fromOffset(4, 32), UDim2.fromOffset(120, 28), 9)
 enchInfo.TextColor3 = C.dim
 
 local enchantY = 64
 for i, name in ipairs(ENCH_VARIANTS) do
  local col = (i - 1) % 2
  local row = math.floor((i - 1) / 2)
  local tb = btn(pe, name:sub(1,6), UDim2.fromOffset(4 + col * 62, enchantY + row * 24), UDim2.fromOffset(58, 22), C.panel)
  tb.TextSize = 9
  local function upd() tb.BackgroundColor3 = cfg.enchantTargets[name] and C.green or C.panel end
  conns[#conns + 1] = tb.Activated:Connect(function()
   cfg.enchantTargets[name] = (not cfg.enchantTargets[name]) or nil
   saveSettings(); upd(); updAE()
  end)
  toggleUpdaters[#toggleUpdaters + 1] = upd
  upd()
 end
 updAE()
 
 -- === LOG PAGE ===
 local pl = pages["Log"]
 logScroll = mk("ScrollingFrame", {
  Size = UDim2.fromOffset(122, 260), Position = UDim2.fromOffset(4, 4), BackgroundColor3 = Color3.fromRGB(14, 14, 18),
  BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
 }, pl)
 corner(logScroll, 6)
 mk("UIListLayout", { Padding = UDim.new(0, 2) }, logScroll)
 mk("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingTop = UDim.new(0, 2) }, logScroll)
 
 local bClear = btn(pl, "Clear", UDim2.fromOffset(4, 268), UDim2.fromOffset(58, 24), C.panel)
 bClear.TextSize = 10
 local bCopy = btn(pl, "Copy", UDim2.fromOffset(66, 268), UDim2.fromOffset(58, 24), C.panel)
 bCopy.TextSize = 10
 
 conns[#conns + 1] = bClear.Activated:Connect(function()
  for _, l in ipairs(logLabels) do pcall(function() l:Destroy() end) end
  logLabels, logLines = {}, {}
 end)
 conns[#conns + 1] = bCopy.Activated:Connect(function()
  if setclipboard then
   setclipboard(table.concat(logLines, "\n"))
   Log("[LOG] Log disalin")
  else
   Log("[!] setclipboard tidak tersedia")
  end
 end)
 
 uiAddLog = function(line)
  if not logScroll then return end
  logOrder = logOrder + 1
  local col = C.txt
  if line:find("%[X%]") or line:find("%[!%]") then col = Color3.fromRGB(255, 120, 110)
  elseif line:find("%[OK%]") or line:find("%[REC%]") then col = Color3.fromRGB(120, 230, 150)
  elseif line:find("%[WAIT%]") or line:find("%[RETRY%]") then col = Color3.fromRGB(255, 210, 110) end
  local l = mk("TextLabel", {
   Size = UDim2.new(1, -4, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
   TextColor3 = col, Font = Enum.Font.SourceSans, TextSize = 12, TextWrapped = true,
   TextXAlignment = Enum.TextXAlignment.Left, Text = line, LayoutOrder = logOrder,
  }, logScroll)
  logLabels[#logLabels + 1] = l
  if #logLabels > 80 then
   local old = table.remove(logLabels, 1)
   pcall(function() old:Destroy() end)
  end
  task.defer(function()
   if logScroll then logScroll.CanvasPosition = Vector2.new(0, 1e6) end
  end)
 end
 
 for _, line in ipairs(logLines) do uiAddLog(line) end
 
 uiRefresh = function()
  if not gui then return end
  recBtn.Text = state.recording and "STOP" or "REC"
  recBtn.BackgroundColor3 = state.recording and Color3.fromRGB(255, 70, 70) or C.red
  playBtn.Text = state.playing and "STOP" or "PLAY"
  playBtn.BackgroundColor3 = state.playing and Color3.fromRGB(70, 200, 110) or C.green
  mini.BackgroundColor3 = state.recording and C.red or (state.playing and C.green or C.acc)
  local m = state.loaded
  infoLbl.Text = ("Makro: %s\n%d step | %s"):format(m and tostring(m.name) or "-", m and #m.steps or 0, state.progress)
  for _, u in ipairs(toggleUpdaters) do u() end
 end
 
 showPage("Kontrol")
 uiRefreshList()
 uiRefresh()
 updateSidebarSize()
 mainFrame.Visible = keepOpen and true or false
 mini.Visible = not mainFrame.Visible
end

local getCash, getWave, cashInst, cashSrc
task.spawn(function()
 local lastCashDet, lastWaveDet, lastCashWarn, lastWaveWarn, lastUI = 0, 0, 0, 0, 0
 local badCash, badWave = 0, 0
 while ALIVE do
  local now = os.clock()
  pcall(function()
   if getCash and cashSrc and cashSrc:sub(1, 8) == "Players." and not CONFIG.CashGetter and now - lastCashDet > 15 then
    lastCashDet = now
    local g2, src2, inst2 = detectCash()
    if g2 and src2:sub(1, 8) ~= "Players." then
     getCash, cashInst, cashSrc = g2, inst2, src2
     Log("Cash pindah ke sumber: " .. src2)
    end
   end
   if not getCash and now - lastCashDet > 3 then
    lastCashDet = now
    if CONFIG.CashGetter then
     getCash = CONFIG.CashGetter
    else
     local g, src, inst = detectCash()
     if g then getCash = g; cashInst = inst; cashSrc = src; Log("Cash terdeteksi dari: " .. src)
     elseif now - lastCashWarn > 20 then lastCashWarn = now; Log("[!] Cash belum ketemu (isi CONFIG.CashGetter jika perlu)") end
    end
   end
   if not getWave and now - lastWaveDet > 3 then
    lastWaveDet = now
    if CONFIG.WaveGetter then
     getWave = CONFIG.WaveGetter
     genv.FNTD_WaveKnown = true
    else
     local g, src = detectWave()
     if g then getWave = g; genv.FNTD_WaveKnown = true; Log("Wave terdeteksi dari: " .. src)
     elseif now - lastWaveWarn > 20 then lastWaveWarn = now; Log("[!] Wave belum ketemu (isi CONFIG.WaveGetter jika perlu)") end
    end
   end
   if getCash then
    local ok, c = pcall(getCash)
    if ok and type(c) == "number" then
     if c < state.cash and now > state.ignoreSpendUntil then
      local drop = state.cash - c
      if state.claimed < state.spend and state.spendLog[state.spend]
       and now - state.lastDropAt < 0.35 then
       state.spendLog[state.spend] = state.spendLog[state.spend] + drop
      else
       state.spend = state.spend + 1
       state.spendLog[state.spend] = drop
       state.spendLog[state.spend - 200] = nil
      end
      state.lastDropAt = now
     end
     state.cash = c
     badCash = 0
    else
     badCash = badCash + 1
     if badCash == 10 and cashInst then
      local okR, raw = pcall(function() return cashInst.Value end)
      Log(("[!] Cash '%s' tidak terbaca sebagai angka: %s (%s)"):format(cashInst:GetFullName(), tostring(raw), typeof(raw)))
     end
     if badCash == 40 and not CONFIG.CashGetter then
      local g, src = detectCashGui()
      if g then
       getCash, cashInst, badCash, cashSrc = g, nil, 0, src
       Log("[!] Sumber cash lama tidak terbaca, pindah ke label GUI: " .. src)
      else
       Log("[!] Cash tidak terbaca. Kandidat label GUI: " .. describeCashLabels())
      end
     end
     if badCash > 200 then getCash = nil; badCash = 0 end
    end
   end
   if getWave then
    local ok, w = pcall(getWave)
    if ok and type(w) == "number" then
     setWave(math.floor(w))
     badWave = 0
    else
     badWave = badWave + 1
     if badWave > 200 then getWave = nil; genv.FNTD_WaveKnown = false; badWave = 0 end
    end
   end
   if cfg.autoSpeed and state.wave == 1 and not state.speedVoted then
    state.speedVoted = true
    task.spawn(function()
     local r = getRemote("Remotes", "Main", "Speed")
     if r then
      r:FireServer("Toggle")
      Log("Auto Speed: vote 1x klik (Toggle)")
     else
      Log("[!] Remote Speed tidak ditemukan")
     end
    end)
   end
   if statusLbl and now - lastUI > 0.25 then
    lastUI = now
    statusLbl.Text = ("W%d | $%s%s"):format(state.wave, fmtNum(state.cash),
     state.recording and " | REC" or (state.playing and " | PLAY" or ""))
    if infoLbl and uiRefresh then uiRefresh() end
   end
  end)
  task.wait(0.05)
 end
end)
local function findPlayAgainYes()
 local pg = LP:FindFirstChild("PlayerGui")
 if not pg then return nil end
 local yes, anchors, n = {}, {}, 0
 for _, o in ipairs(pg:GetDescendants()) do
  n = n + 1
  if n % 500 == 0 then task.wait() end
  if (o:IsA("TextLabel") or o:IsA("TextButton")) and #o.Text > 0 and #o.Text <= 24 and not isOurs(o) and guiVisible(o) then
   local pl = plainLower(o.Text)
   if pl == "yes" then yes[#yes + 1] = o
   elseif pl == "playagain" then anchors[#anchors + 1] = o end
  end
 end
 for _, y in ipairs(yes) do
  local anc = y.Parent
  for _ = 1, 5 do
   if not anc or anc:IsA("PlayerGui") then break end
   for _, a in ipairs(anchors) do
    if a:IsDescendantOf(anc) then return y end
   end
   anc = anc.Parent
  end
 end
 return nil
end
local function clickGui(o)
 local target, t = o, o
 for _ = 1, 4 do
  if t and t:IsA("GuiButton") then target = t break end
  t = t and t.Parent
 end
 local used = {}
 for _, sigName in ipairs({ "Activated", "MouseButton1Click" }) do
  local ok = pcall(function()
   local sig = target[sigName]
   if firesignal then
    firesignal(sig)
   elseif getconnections then
    for _, c in ipairs(getconnections(sig)) do c:Fire() end
   else
    error("tidak ada API sinyal")
   end
  end)
  if ok then used[#used + 1] = sigName end
 end
 if #used > 0 then return "sinyal " .. table.concat(used, "+") end
 local ok2 = pcall(function()
  local vim = game:GetService("VirtualInputManager")
  local pos = target.AbsolutePosition + target.AbsoluteSize / 2
  local inset = game:GetService("GuiService"):GetGuiInset()
  vim:SendMouseButtonEvent(pos.X + inset.X, pos.Y + inset.Y, 0, true, game, 1)
  task.wait(0.05)
  vim:SendMouseButtonEvent(pos.X + inset.X, pos.Y + inset.Y, 0, false, game, 1)
 end)
 if ok2 then return "VirtualInputManager" end
 return nil
end
local function clickPlayAgainYes()
 local yes = findPlayAgainYes()
 if not yes then
  Log("[PLAYAGAIN] Tombol YES tidak ditemukan di layar, lanjut ke remote")
  return false
 end
 local how = clickGui(yes)
 if how then
  Log("[PLAYAGAIN] Klik tombol YES (" .. how .. ")")
  return true
 end
 Log("[!] [PLAYAGAIN] Gagal mengklik tombol YES (executor tanpa firesignal/VirtualInputManager)")
 return false
end
task.spawn(function()
 while ALIVE do
  task.wait(1.5)
  pcall(function()
   if not (cfg.autoPlayAgain or state.playing) then return end
   local present = endPresentText()
   if (present or state.remoteEnded) and not state.ended then
    state.ended = true
    state.endedAt = os.clock()
    Log("Match selesai terdeteksi" .. (present and (": '" .. present .. "'") or " (remote)"))
   end
   if state.ended then
    local now = os.clock()
    if cfg.autoPlayAgain and state.playAgainTries < 5 and now - state.lastPlayAgain > 6 and now - state.endedAt >= 2 then
     state.playAgainTries = state.playAgainTries + 1
     state.lastPlayAgain = now
     if CONFIG.PlayAgainClickUI ~= false then
      local okc, clicked = pcall(clickPlayAgainYes)
      if okc and clicked then task.wait(1) end
     end
     local r = getRemote("Remotes", "Main", "PlayAgain", "Event")
     if r then
      r:FireServer(true)
      Log(("Auto Play Again terkirim via remote (%d)"):format(state.playAgainTries))
     else
      Log("[!] Remote PlayAgain.Event tidak ditemukan")
     end
    end
    if not present and not state.remoteEnded and now - state.endedAt > 3 then
     newMatch("layar akhir hilang")
    end
   end
  end)
 end
end)
local function watchEndRemotes()
 local rem = RS:FindFirstChild("Remotes")
 if not rem then return end
 local names = {}
 for _, d in ipairs(rem:GetDescendants()) do
  if d:IsA("RemoteEvent") then
   local ln = d.Name:lower()
   for _, w in ipairs(CONFIG.EndRemoteWords) do
    if ln:find(w, 1, true) then
     names[#names + 1] = d.Name
     conns[#conns + 1] = d.OnClientEvent:Connect(function()
      state.remoteEnded = true
     end)
     break
    end
   end
  end
 end
 if #names > 0 then Log("Memantau remote akhir match: " .. table.concat(names, ", ")) end
end
task.spawn(function()
 local tries, lastSend, wasPresent = 0, 0, false
 while ALIVE do
  task.wait(1)
  pcall(function()
   if not cfg.autoVote then tries, wasPresent = 0, false return end
   if votePresent() then
    if not wasPresent then
     wasPresent, tries = true, 0
     lastSend = os.clock() - 5
     Log("Layar vote map terdeteksi")
    end
    if tries < 3 and os.clock() - lastSend >= 6 then
     tries = tries + 1
     lastSend = os.clock()
     sendVote()
    end
   else
    wasPresent = false
   end
  end)
 end
end)
pcall(function()
 if hasFS and isfolder("TDMacro") then
  ensureFolder()
  for _, f in ipairs(listfiles("TDMacro")) do
   local n = f:match("([^/\\]+%.json)$")
   if n and not isfile(CONFIG.Folder .. "/" .. n) then
    writefile(CONFIG.Folder .. "/" .. n, readfile(f))
   end
  end
 end
end)
pcall(function()
 ensureFolder()
 local p = logPath()
 if isfile(p) then
  local d = readfile(p)
  if #d > 200000 then writefile(p, d:sub(-100000)) end
 end
end)
loadSettings()
uiSelected = cfg.selected
buildUI()
genv.FNTD_Cleanup = function()
 ALIVE = false
 genv.FNTD_Beat = 0
 state.recording, state.playing = false, false
 genv.FNTD_Handler = nil
 for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
 if gui then pcall(function() gui:Destroy() end) end
end
do
 local okVU, VirtualUser = pcall(function() return game:GetService("VirtualUser") end)
 if okVU and VirtualUser then
  local function ping()
   pcall(function()
    VirtualUser:CaptureController()
    VirtualUser:ClickButton2(Vector2.new(0, 0))
   end)
  end
  conns[#conns + 1] = LP.Idled:Connect(function()
   if not cfg.antiAfk then return end
   ping()
   Log("[AFK] Roblox mendeteksi idle, input virtual dikirim")
  end)
  task.spawn(function()
   while ALIVE do
    for _ = 1, 300 do
     if not ALIVE then return end
     task.wait(1)
    end
    if cfg.antiAfk then
     ping()
     Log("[AFK] ping berkala", true)
    end
   end
  end)
 else
  Log("[!] VirtualUser tidak tersedia, Anti AFK tidak berfungsi")
 end
end
genv.FNTD_Version = VERSION
Log("=== SESSION START (script dijalankan) v" .. VERSION .. " ===", true)
Log("FNTD Legacy v" .. VERSION .. " siap. UI diminimize otomatis - tap ikon 'FN' untuk membuka.")
Log(("Akun: %s (%d) | setting: %s"):format(LP.Name, LP.UserId, settingsPath()))
if not hasFS then Log("[!] File system tidak tersedia: Save/Load tidak jalan") end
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
  Log("[!] Remote tower tidak ketemu: " .. table.concat(missing, ", ") .. (hk and " (normal di lobi; hook tetap aktif untuk fitur lain)" or ""))
 else
  remoteKind[R.Summon] = "place"
  remoteKind[R.Upgrade] = "upgrade"
  remoteKind[R.Sell] = "sell"
  remoteKind[R.Target] = "target"
  hookOK = hk
  Log(hookOK and "Remote tower OK, hook record aktif (standby)." or "[!] hookmetamethod tidak ada, Record tidak bisa dipakai")
 end
 pcall(watchEndRemotes)
 if cfg.autoRejoin then
  if cfg.selected and cfg.selected ~= "" then
   Log("Auto Play saat rejoin: memuat makro '" .. cfg.selected .. "'")
   if loadMacro(cfg.selected) then
    startPlay()
   else
    Log("[!] Auto Play rejoin gagal: makro '" .. cfg.selected .. "' tidak bisa dimuat")
   end
  else
   Log("[!] Auto Play rejoin aktif tapi belum ada makro yang dipilih/disimpan")
  end
 end
end)
task.spawn(function()
 local lastRebuild, lastHB = 0, os.clock()
 while ALIVE do
  task.wait(1)
  pcall(function()
   if gui and gui.Parent and gui.Enabled == false then gui.Enabled = true end
   local bad = (not gui) or (not gui.Parent) or (not gui:IsDescendantOf(game))
   if bad then
    if os.clock() - lastRebuild < 15 then parentIdx = parentIdx % 3 + 1 end
    lastRebuild = os.clock()
    local wasOpen = false
    pcall(function() wasOpen = main and main.Visible end)
    local ok, err = pcall(buildUI, wasOpen)
    Log(ok and "[!] UI sempat hilang, dibuat ulang otomatis" or ("[!] Gagal buat ulang UI: " .. tostring(err)))
   end
   if os.clock() - lastHB > 30 then
    lastHB = os.clock()
    Log(("hb aktif rec=%s play=%s match=%d"):format(tostring(state.recording), tostring(state.playing), state.matchId), true)
   end
  end)
 end
end)
task.spawn(function()
 while ALIVE do
  genv.FNTD_Beat = tick()
  task.wait(1)
 end
end)
local questNoted = false
local function claimAllQuests()
 local ok, r = pcall(function()
  return RS:WaitForChild("Remotes", 5):WaitForChild("Quests", 5):WaitForChild("Claim", 5)
 end)
 if not ok or not r then
  Log("[!] [QUEST] Remote Quests.Claim tidak ditemukan", questNoted)
  questNoted = true
  return
 end
 for i = 1, 5 do
  if not ALIVE or not cfg.autoClaimQuest then return end
  task.spawn(function()
   local okI, res = pcall(function() return r:InvokeServer(i) end)
   Log(("[QUEST] #%d -> %s"):format(i, okI and tostring(res) or "error"), true)
  end)
  task.wait(0.5)
 end
 Log("[QUEST] Claim quest reward 1-5 dikirim", questNoted)
 questNoted = true
end
local claimNoted = false
local function claimAllGifts()
 local ok, r = pcall(function()
  return RS:WaitForChild("Remotes", 5):WaitForChild("Misc", 5):WaitForChild("FreeGift", 5)
 end)
 if not ok or not r then
  Log("[!] [CLAIM] Remote FreeGift tidak ditemukan", claimNoted)
  claimNoted = true
  return
 end
 for i = 1, 12 do
  if not ALIVE or not cfg.autoClaim then return end
  r:FireServer(i)
  task.wait(0.4)
 end
 Log("[CLAIM] Claim playtime reward 1-12 dikirim", claimNoted)
 claimNoted = true
end
task.spawn(function()
 task.wait(10)
 while ALIVE do
  if cfg.autoClaim then pcall(claimAllGifts) end
  if cfg.autoClaimQuest then pcall(claimAllQuests) end
  for _ = 1, (CONFIG.ClaimInterval or 120) do
   if not ALIVE then return end
   task.wait(1)
  end
 end
end)
local SCRIPT_FILE = CONFIG.Folder .. "/FNTD_Legacy.lua"
local function loaderStr()
 return ('local g=(getgenv and getgenv()) or _G if g.FNTD_Beat and tick()-g.FNTD_Beat<6 then return end local ok,d=pcall(function() return game:GetService("HttpService"):JSONDecode(readfile("%s")) end) if ok and type(d)=="table" and d.autoExec==false then return end if not game:IsLoaded() then game.Loaded:Wait() end loadstring(readfile("%s"))()'):format(settingsPath(), SCRIPT_FILE)
end
local autoExecNoted = false
local function applyAutoExec()
 if not cfg.autoExec or not hasFS then return end
 pcall(function()
  local src = genv.FNTD_SRC
  if type(src) == "string" and #src > 1000 then
   ensureFolder()
   if not (isfile(SCRIPT_FILE) and readfile(SCRIPT_FILE) == src) then
    writefile(SCRIPT_FILE, src)
    Log("[AUTOEXEC] Salinan skrip disimpan ke " .. SCRIPT_FILE)
   end
  end
 end)
 if not isfile(SCRIPT_FILE) then
  if not autoExecNoted then
   autoExecNoted = true
   Log("[!] [AUTOEXEC] Salinan skrip tidak ada. Jalankan skrip lewat file yang dibungkus loader, atau simpan sebagai " .. SCRIPT_FILE)
  end
  return
 end
 if queue_on_teleport then pcall(queue_on_teleport, loaderStr()) end
 for _, path in ipairs(CONFIG.AutoexecPaths or {}) do
  pcall(function()
   local dir = path:match("^(.*)/[^/]+$")
   if dir and dir ~= "" and dir ~= ".." and not isfolder(dir) then makefolder(dir) end
   writefile(path, loaderStr())
  end)
 end
 if not autoExecNoted then
  autoExecNoted = true
  Log("[AUTOEXEC] Aktif: skrip dimuat ulang setelah teleport/Play Again")
 end
end
conns[#conns + 1] = LP.OnTeleport:Connect(function(st)
 Log("Teleport state: " .. tostring(st), true)
 genv.FNTD_Beat = 0
 applyAutoExec()
end)
task.spawn(function()
 local last
 while ALIVE do
  if cfg.autoExec ~= last then
   local prev = last
   last = cfg.autoExec
   if last then
    pcall(applyAutoExec)
   elseif prev ~= nil then
    Log("[AUTOEXEC] OFF: skrip tidak dimuat otomatis setelah teleport/restart")
   end
  end
  task.wait(2)
 end
end)
conns[#conns + 1] = Players.PlayerRemoving:Connect(function(pl)
 if pl == LP then Log("LocalPlayer keluar dari game", true) end
end)
]==]
local g = (getgenv and getgenv()) or _G
g.FNTD_SRC = SRC
local f, err = loadstring(SRC)
if not f then warn("[FNTD Legacy] gagal memuat skrip: " .. tostring(err)) return end
f()
