--[[
    ╔══════════════════════════════════════════════════════════════╗
    ║                  ARKXI-DUMPERGO v9.0 (FULL)                  ║
    ║            by Arkxi Hub | Single-File Clean Dump             ║
    ╚══════════════════════════════════════════════════════════════╝
    Universal Roblox game dumper. MIT licensed. Works on any executor that
    exposes the usual UNC-style functions; anything missing is skipped and
    reported in the dump header, never a crash.

    OUTPUT (in your executor's workspace folder)
      <GameName> DUMPED.txt     small map: remotes, interaction targets, remote
                                cross-reference, script index. Paste this to
                                any AI or read it yourself.
      <GameName>/Scripts/...    every decompiled script as its own .lua file,
                                grouped by service, each with a path header.
      <GameName> FULL.txt       (optional) everything incl. all sources in one
                                file. Set alsoWriteFullTxt = true.

    USAGE
      loadstring(game:HttpGet("https://raw.githubusercontent.com/OwingSaki/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"))()

    CUSTOMISE WITHOUT EDITING THE FILE (set before running):
      getgenv().ArkxiDumperConfig = { maxDecompiles = 300, scanGC = true }

    USE THE RESULT IN YOUR OWN SCRIPT (the file returns this table and also
    stores it in getgenv().ArkxiDump):
      local Dump = loadstring(game:HttpGet("https://raw.githubusercontent.com/OwingSaki/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"))()
      for _, r in ipairs(Dump.remotes) do print(r.class, r.path) end
      local refs = Dump.xref["BuyItem"]          -- scripts + call lines that use it
      if refs then print(#refs.scripts, "scripts reference BuyItem") end
      Dump.remotes / Dump.worldTargets / Dump.scripts / Dump.xref / Dump.extras / Dump.stats
]]

local VERSION = "9.0"

--------------------------------------------------------------------------------
-- CONFIG
--------------------------------------------------------------------------------
local CONFIG = {
    fileSuffix          = " DUMPED.txt",
    fullSuffix          = " FULL.txt",
    fallbackName        = "RobloxGame",

    -- Output
    writeScriptFolder   = true,       -- <GameName>/Scripts/<Service>/<Script>.lua
    alsoWriteFullTxt    = false,      -- one giant file with every source (auto-on if no folder support)
    scriptsSubfolder    = "Scripts",
    asciiFileName       = true,       -- strip emoji / non-ASCII from the file name
    stripBracketTags    = true,       -- "[UPDATE] Game" -> "Game"

    -- Yielding: scan yields whenever this many seconds of work pile up
    frameBudget         = 0.008,

    -- Decompile control
    dumpScripts         = true,
    maxDecompiles       = 120,        -- hard cap; 0 = unlimited
    maxTotalScriptBytes = 6 * 1024 * 1024,
    decompileTimeout    = 8,          -- seconds per script before giving up
    skipStockScripts    = true,       -- PlayerModule, ChatScript, etc.
    dedupeByHash        = true,       -- uses getscripthash when available

    -- Script discovery beyond the tree
    scanRunning         = true,       -- getrunningscripts() + getloadedmodules() (cheap)
    scanGC              = false,      -- getgc() pass (can freeze big games)
    scanGCLimit         = 250000,
    scanNil             = false,      -- getnilinstances() pass

    -- ModuleScript return values (executes require on matching modules)
    dumpModuleReturns   = false,
    maxModuleReturns    = 25,
    moduleRequireTimeout = 3,
    moduleDumpDepth     = 4,
    moduleDumpMaxNodes  = 400,

    -- Remote cross-reference built from decompiled sources
    buildRemoteXref     = true,
    xrefMaxScriptsPerRemote = 8,
    xrefMaxCallLines    = 3,

    -- Extra intel & output
    fetchGameMeta       = true,
    includeAttributes   = true,
    includeTags         = true,
    includeCoordinates  = true,
    collectFolders      = true,
    collectSounds       = true,
    collectAnimations   = true,
    maxWorldTargets     = 800,
    chunkSize           = 250000,     -- chars per appendfile chunk
}

-- Users can override any option without touching this file:
--   getgenv().ArkxiDumperConfig = { maxDecompiles = 300 }
do
    local okEnv, env = pcall(function() return getgenv() end)
    if okEnv and type(env) == "table" and type(env.ArkxiDumperConfig) == "table" then
        for k, v in pairs(env.ArkxiDumperConfig) do
            if CONFIG[k] ~= nil and type(CONFIG[k]) == type(v) then CONFIG[k] = v end
        end
    end
end

--------------------------------------------------------------------------------
-- CLASS TABLES
--------------------------------------------------------------------------------
local SKIP_CLASSES = {
    ScreenGui = true, BillboardGui = true, SurfaceGui = true,
    Frame = true, ScrollingFrame = true, CanvasGroup = true,
    TextLabel = true, TextButton = true, TextBox = true,
    ImageLabel = true, ImageButton = true, ViewportFrame = true, VideoFrame = true,
    UIListLayout = true, UIGridLayout = true, UITableLayout = true, UIPageLayout = true,
    UIPadding = true, UICorner = true, UIStroke = true, UIScale = true,
    UIAspectRatioConstraint = true, UISizeConstraint = true,
    UITextSizeConstraint = true, UIFlexItem = true, UIGradient = true,

    BloomEffect = true, BlurEffect = true, ColorCorrectionEffect = true,
    DepthOfFieldEffect = true, SunRaysEffect = true, Atmosphere = true, Sky = true,
    Clouds = true, ParticleEmitter = true, Trail = true, Beam = true,
    Fire = true, Smoke = true, Sparkles = true, Highlight = true,
    PointLight = true, SpotLight = true, SurfaceLight = true,
    Decal = true, Texture = true, SpecialMesh = true, BlockMesh = true,
    CylinderMesh = true, FileMesh = true, Weld = true, WeldConstraint = true,
    Motor6D = true, Attachment = true, Bone = true,
}

local WANTED = {
    RemoteEvent = true, RemoteFunction = true,
    BindableEvent = true, BindableFunction = true,
    LocalScript = true, ModuleScript = true, Script = true,
    ProximityPrompt = true, ClickDetector = true,
    Tool = true, HopperBin = true, Seat = true, VehicleSeat = true,
    SpawnLocation = true, Animation = true, Sound = true,
    StringValue = true, IntValue = true, NumberValue = true,
    BoolValue = true, ObjectValue = true, CFrameValue = true, Vector3Value = true,
    Configuration = true, Folder = true,
    StarterCharacterScripts = true, StarterPlayerScripts = true,
}
if not CONFIG.collectFolders    then WANTED.Folder = nil end
if not CONFIG.collectSounds     then WANTED.Sound = nil end
if not CONFIG.collectAnimations then WANTED.Animation = nil end

local VALUE_CLASSES = {
    StringValue = true, IntValue = true, NumberValue = true,
    BoolValue = true, ObjectValue = true, CFrameValue = true, Vector3Value = true,
}
local SCRIPT_CLASSES = { LocalScript = true, ModuleScript = true, Script = true }
local REMOTE_CLASSES = {
    RemoteEvent = true, RemoteFunction = true,
    BindableEvent = true, BindableFunction = true,
}
local DIRECT_WORLD = {
    ProximityPrompt = true, ClickDetector = true, Seat = true,
    VehicleSeat = true, SpawnLocation = true, Tool = true,
}
local POS_FROM_PARENT = { ProximityPrompt = true, ClickDetector = true, Sound = true }

-- Names of stock Roblox scripts / containers whose contents are not worth decompiling
local STOCK_NAMES = {
    PlayerModule = true, RbxCharacterSounds = true, ChatScript = true,
    BubbleChat = true, PlayerScriptsLoader = true, ControlScript = true,
    CameraScript = true,
}

-- Matched against whole words of an instance name (CamelCase and symbols split it)
local INTEREST_KEYWORDS = {
    "shop", "store", "vendor", "merchant", "npc", "quest", "dialog", "dialogue",
    "spawn", "checkpoint", "stage", "obby", "portal", "teleport", "tp", "zone",
    "hitbox", "hurtbox", "damage", "enemy", "mob", "boss", "dummy", "target",
    "crate", "chest", "egg", "pet", "hatch", "roll", "spin", "reward", "drop",
    "coin", "cash", "gem", "money", "farm", "node", "ore", "tree", "plant", "harvest",
    "button", "lever", "switch", "door", "gate", "lock", "key", "collect", "pickup",
    "upgrade", "rebirth", "skill", "ability", "weapon", "gun", "sword", "booth", "plot",
    "remote", "event", "function", "bindable", "config", "setting", "data",
    "items", "item", "stats", "constants", "rarity", "loot",
}
local KEYWORD_SET = {}
for _, kw in ipairs(INTEREST_KEYWORDS) do KEYWORD_SET[kw] = true end

local SERVICES = {
    "Workspace", "ReplicatedStorage", "ReplicatedFirst",
    "StarterPack", "StarterPlayer", "StarterGui", "Lighting", "SoundService",
    "Teams", "TextChatService", "Players",
}

local LUA_KEYWORDS = {
    ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true, ["elseif"] = true,
    ["end"] = true, ["false"] = true, ["for"] = true, ["function"] = true, ["if"] = true,
    ["in"] = true, ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
    ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
    ["until"] = true, ["while"] = true,
}

--------------------------------------------------------------------------------
-- YIELD / TIMEOUT HELPERS
--------------------------------------------------------------------------------
local yieldFn = (typeof(task) == "table" and typeof(task.wait) == "function")
    and task.wait or wait

local lastYield = os.clock()
local tickCount = 0

local function forceYield()
    pcall(yieldFn)
    lastYield = os.clock()
end

-- Call inside hot loops. Yields only when the frame budget is spent.
local function tick()
    tickCount = tickCount + 1
    if tickCount % 32 ~= 0 then return end
    if os.clock() - lastYield >= CONFIG.frameBudget then
        forceYield()
    end
end

-- Runs fn(...) in its own thread; gives up (and tries to cancel) after `timeout`.
-- Returns ok, valueOrError
local function runWithTimeout(timeout, fn, ...)
    if typeof(task) ~= "table" or typeof(task.spawn) ~= "function" then
        return pcall(fn, ...)
    end
    local args = table.pack(...)
    local done, ok, res = false, false, nil
    local th = task.spawn(function()
        ok, res = pcall(fn, table.unpack(args, 1, args.n))
        done = true
    end)
    local t0 = os.clock()
    while not done and os.clock() - t0 < timeout do
        pcall(yieldFn, 0.03)
    end
    if not done then
        if typeof(task.cancel) == "function" then pcall(task.cancel, th) end
        return false, "timeout after " .. tostring(timeout) .. "s"
    end
    return ok, res
end

--------------------------------------------------------------------------------
-- STATE
--------------------------------------------------------------------------------
local entries        = {}   -- tree instances: { service, class, name, path, detail }
local remotes        = {}   -- subset of entries that are remotes/bindables
local worldTargets   = {}   -- { class, path, detail }
local extras         = {}   -- found outside the tree: { origin, class, name, path }
local seenInst       = {}   -- instance -> true (WANTED + extras)
local scriptItems    = {}   -- { inst, class, name, path, origin, running }
local scriptByInst   = {}
local decompiledList = {}   -- { path, class, ok, source|err, dupOf, note }
local moduleReturns  = {}   -- { path, ok, text }
local xref           = {}   -- remoteName -> { scripts, scriptSet, calls, callSet }
local classCounts    = {}
local phaseErrors    = {}
local outputInfo     = { folder = nil, full = nil, scriptFiles = 0, scriptFileFails = 0 }

local totalScriptBytes = 0
local gameMeta = { name = nil, source = "none" }

local stats = {
    scriptsDecompiled = 0, scriptsFailed = 0, scriptsSkipped = 0,
    scriptsStock = 0, scriptsDuplicate = 0, worldTruncated = false,
}

--------------------------------------------------------------------------------
-- ENVIRONMENT
--------------------------------------------------------------------------------
if not game:IsLoaded() then pcall(function() game.Loaded:Wait() end) end

local LP, CollectionSvc, CoreGuiSvc, CorePackagesSvc
pcall(function()
    local Players = game:GetService("Players")
    LP = Players.LocalPlayer
    if not LP then
        local t0 = os.clock()
        while not Players.LocalPlayer and os.clock() - t0 < 5 do pcall(yieldFn, 0.1) end
        LP = Players.LocalPlayer
    end
end)
pcall(function() CollectionSvc = game:GetService("CollectionService") end)
pcall(function() CoreGuiSvc = game:GetService("CoreGui") end)
pcall(function() CorePackagesSvc = game:GetService("CorePackages") end)

--------------------------------------------------------------------------------
-- SAFE HELPERS
--------------------------------------------------------------------------------
local function getprop(inst, key) return inst[key] end

local function readProp(inst, key)
    local ok, v = pcall(getprop, inst, key)
    if ok then return v end
    return nil
end

local function readString(inst, key)
    local v = readProp(inst, key)
    if v == nil then return nil end
    local ok, s = pcall(tostring, v)
    if ok then return s end
    return nil
end

local function safeFullName(inst)
    local ok, n = pcall(inst.GetFullName, inst)
    if ok then return n end
    return nil
end

-- one line, no control chars, capped length
local function clean(s, max)
    s = tostring(s)
    s = (s:gsub("%c", " "))
    max = max or 160
    if #s > max then s = s:sub(1, max - 3) .. "..." end
    return s
end

local function luauKey(name)
    if name:match("^[%a_][%w_]*$") and not LUA_KEYWORDS[name] then
        return "." .. name
    end
    local esc = (name:gsub('[\\"]', "\\%0"))
    esc = (esc:gsub("%c", "?"))
    return '["' .. esc .. '"]'
end

-- game:GetService("Workspace").Map["Gate 1"] style path (copy-paste ready)
local function luauPath(inst)
    local names, cur, guard, root = {}, inst, 0, nil
    while cur ~= nil and guard < 256 do
        if cur == game then root = "game"; break end
        if LP ~= nil and cur == LP then
            root = 'game:GetService("Players").LocalPlayer'
            break
        end
        local parent = cur.Parent
        if parent == game then
            root = 'game:GetService("' .. cur.Name .. '")'
            break
        end
        names[#names + 1] = cur.Name
        cur = parent
        guard = guard + 1
    end
    if root == nil then
        -- detached (nil-parented) chain: topmost ancestor is the last name
        local top = table.remove(names)
        root = "[nil]" .. luauKey(top or "?")
    end
    for i = #names, 1, -1 do
        root = root .. luauKey(names[i])
    end
    return root
end

local function safePath(inst)
    local ok, p = pcall(luauPath, inst)
    if ok and p then return p end
    return safeFullName(inst) or "<unknown>"
end

local function isCoreInstance(inst)
    if CoreGuiSvc and select(2, pcall(inst.IsDescendantOf, inst, CoreGuiSvc)) == true then
        return true
    end
    if CorePackagesSvc and select(2, pcall(inst.IsDescendantOf, inst, CorePackagesSvc)) == true then
        return true
    end
    return false
end

local function isStockScript(inst)
    local cur, guard = inst, 0
    while cur ~= nil and guard < 64 do
        if STOCK_NAMES[cur.Name] then return true end
        cur = cur.Parent
        guard = guard + 1
    end
    return false
end

local partCache = {}
local function isPartLike(inst, cls)
    local c = partCache[cls]
    if c == nil then
        local ok, r = pcall(inst.IsA, inst, "BasePart")
        c = (ok and r == true)
        partCache[cls] = c
    end
    return c
end

local kwCache = {}
local function hasInterestKeyword(name)
    if type(name) ~= "string" or name == "" then return false end
    local cached = kwCache[name]
    if cached ~= nil then return cached end
    local spaced = (name:gsub("(%l)(%u)", "%1 %2")):lower()
    local hit = false
    for tok in spaced:gmatch("%a+") do
        if KEYWORD_SET[tok] then hit = true; break end
        if #tok > 3 and tok:sub(-1) == "s" and KEYWORD_SET[tok:sub(1, -2)] then
            hit = true; break
        end
    end
    kwCache[name] = hit
    return hit
end

--------------------------------------------------------------------------------
-- GAME NAME & METADATA
--------------------------------------------------------------------------------
local function sanitizeFileName(name)
    if type(name) ~= "string" or name == "" then return nil end
    local s = name
    if CONFIG.stripBracketTags then s = (s:gsub("%b[]", " ")) end
    s = (s:gsub('[\\/:*?"<>|]', " "))
    s = (s:gsub("%c", ""))
    if CONFIG.asciiFileName then s = (s:gsub("[\128-\255]", "")) end
    s = (s:gsub("%s+", " "))
    s = s:match("^%s*(.-)%s*$") or ""
    s = (s:gsub("[%. ]+$", ""))
    if #s > 100 then s = (s:sub(1, 100):match("^%s*(.-)%s*$")) or "" end
    if s == "" then return nil end
    return s
end

local function resolveGameName()
    local okMkt, mkt = pcall(function()
        return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId)
    end)
    if okMkt and type(mkt) == "table" and type(mkt.Name) == "string" and mkt.Name ~= "" then
        gameMeta.name, gameMeta.source = mkt.Name, "MarketplaceService"
    end

    -- Games API only as a fallback (extra HttpGet is slow and often blocked)
    if not gameMeta.name and CONFIG.fetchGameMeta
        and tonumber(game.GameId) and tonumber(game.GameId) > 0 then
        local url = "https://games.roblox.com/v1/games?universeIds=" .. tostring(game.GameId)
        local okHttp, res = pcall(function() return game:HttpGet(url) end)
        if okHttp and type(res) == "string" then
            local okJson, data = pcall(function()
                return game:GetService("HttpService"):JSONDecode(res)
            end)
            if okJson and type(data) == "table" and type(data.data) == "table"
                and type(data.data[1]) == "table" and type(data.data[1].name) == "string" then
                gameMeta.name, gameMeta.source = data.data[1].name, "GamesAPI"
            end
        end
    end

    if not gameMeta.name then
        local gName = readString(game, "Name")
        if gName and gName ~= "" and gName ~= "Roblox" then
            gameMeta.name, gameMeta.source = gName, "DataModel"
        else
            gameMeta.name, gameMeta.source = CONFIG.fallbackName, "Fallback"
        end
    end

    local base = sanitizeFileName(gameMeta.name)
        or (CONFIG.fallbackName .. " " .. tostring(game.PlaceId))
    return base, base .. CONFIG.fileSuffix
end

--------------------------------------------------------------------------------
-- DETAIL EXTRACTORS
--------------------------------------------------------------------------------
local function posOf(inst)
    local cls = inst.ClassName
    if isPartLike(inst, cls) then
        local p = readProp(inst, "Position")
        if typeof(p) == "Vector3" then return p end
    elseif cls == "Model" then
        local ok, cf = pcall(inst.GetPivot, inst)
        if ok and typeof(cf) == "CFrame" then return cf.Position end
    elseif cls == "Attachment" then
        local p = readProp(inst, "WorldPosition")
        if typeof(p) == "Vector3" then return p end
    end
    return nil
end

local function formatPosition(inst, cls)
    if not CONFIG.includeCoordinates then return nil end
    local p = posOf(inst)
    local tag = (cls == "Model") and "Pivot" or "Pos"
    if p == nil and POS_FROM_PARENT[cls] then
        local parent = readProp(inst, "Parent")
        if typeof(parent) == "Instance" then
            p = posOf(parent)
            tag = "At"
        end
    end
    if p == nil then return nil end
    return string.format("%s(%.1f, %.1f, %.1f)", tag, p.X, p.Y, p.Z)
end

local function formatAttributes(inst)
    if not CONFIG.includeAttributes then return nil end
    local ok, attrs = pcall(inst.GetAttributes, inst)
    if not ok or type(attrs) ~= "table" then return nil end
    local keys = {}
    for k in pairs(attrs) do keys[#keys + 1] = tostring(k) end
    if #keys == 0 then return nil end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        parts[#parts + 1] = k .. "=" .. clean(attrs[k], 45)
    end
    return "Attrs{" .. table.concat(parts, ", ") .. "}"
end

local function formatTags(inst)
    if not CONFIG.includeTags or not CollectionSvc then return nil end
    local ok, tags = pcall(CollectionSvc.GetTags, CollectionSvc, inst)
    if not ok or type(tags) ~= "table" or #tags == 0 then return nil end
    table.sort(tags)
    return "Tags[" .. table.concat(tags, ", ") .. "]"
end

local EXTRACT = {
    Animation = function(inst)
        local v = readString(inst, "AnimationId")
        if v and v ~= "" then return "AnimId=" .. v end
    end,
    Sound = function(inst)
        local v = readString(inst, "SoundId")
        if v and v ~= "" then return "SoundId=" .. v end
    end,
    ProximityPrompt = function(inst)
        local parts = {}
        local action = readString(inst, "ActionText")
        local obj    = readString(inst, "ObjectText")
        local hold   = readString(inst, "HoldDuration")
        local dist   = readString(inst, "MaxActivationDistance")
        local key    = readString(inst, "KeyboardKeyCode")
        if action and action ~= "" then parts[#parts + 1] = "Action=" .. clean(action, 40) end
        if obj and obj ~= "" then parts[#parts + 1] = "Object=" .. clean(obj, 40) end
        if hold and hold ~= "" and hold ~= "0" then parts[#parts + 1] = "Hold=" .. hold .. "s" end
        if dist and dist ~= "" then parts[#parts + 1] = "Dist=" .. dist end
        if key and key ~= "" and key ~= "Enum.KeyCode.E" then
            parts[#parts + 1] = "Key=" .. key:gsub("^Enum%.KeyCode%.", "")
        end
        if readProp(inst, "Enabled") == false then parts[#parts + 1] = "DISABLED" end
        if #parts > 0 then return table.concat(parts, ", ") end
    end,
    ClickDetector = function(inst)
        local dist = readString(inst, "MaxActivationDistance")
        if dist and dist ~= "" then return "Dist=" .. dist end
    end,
    LocalScript = function(inst)
        if readProp(inst, "Disabled") == true then return "DISABLED" end
    end,
    Script = function(inst)
        local parts = {}
        local rc = readString(inst, "RunContext")
        if rc and rc ~= "" then parts[#parts + 1] = "RunContext=" .. rc:gsub("^Enum%.RunContext%.", "") end
        if readProp(inst, "Disabled") == true then parts[#parts + 1] = "DISABLED" end
        if #parts > 0 then return table.concat(parts, ", ") end
    end,
    ObjectValue = function(inst)
        local v = readProp(inst, "Value")
        if typeof(v) == "Instance" then return "= " .. clean(safeFullName(v) or v.Name, 160) end
        return "= nil"
    end,
}

local function buildDetail(inst, cls)
    local chunks = {}

    local ex = EXTRACT[cls]
    if ex then
        local ok, extra = pcall(ex, inst)
        if ok and extra and extra ~= "" then chunks[#chunks + 1] = extra end
    end
    if VALUE_CLASSES[cls] and cls ~= "ObjectValue" then
        local v = readString(inst, "Value")  -- false / 0 are kept now
        if v ~= nil then chunks[#chunks + 1] = "= " .. clean(v, 160) end
    end

    local coords = formatPosition(inst, cls)
    if coords then chunks[#chunks + 1] = coords end
    local attrs = formatAttributes(inst)
    if attrs then chunks[#chunks + 1] = attrs end
    local tags = formatTags(inst)
    if tags then chunks[#chunks + 1] = tags end

    if #chunks == 0 then return "" end
    return "  |  " .. table.concat(chunks, "  |  ")
end

--------------------------------------------------------------------------------
-- SCRIPT REGISTRY
--------------------------------------------------------------------------------
local function registerScript(inst, cls, path, origin, service)
    local item = scriptByInst[inst]
    if item then return item, false end
    item = {
        inst = inst, class = cls, name = readString(inst, "Name") or "?",
        path = path, origin = origin, running = false,
        service = service or "Detached",
    }
    scriptByInst[inst] = item
    scriptItems[#scriptItems + 1] = item
    return item, true
end

--------------------------------------------------------------------------------
-- TREE SCAN
--------------------------------------------------------------------------------
local function maybeRecordWorldTarget(inst, cls)
    local hit = DIRECT_WORLD[cls]
    if not hit and (cls == "Model" or isPartLike(inst, cls)) then
        hit = hasInterestKeyword(inst.Name)
    end
    if not hit then return end
    if #worldTargets >= CONFIG.maxWorldTargets then
        stats.worldTruncated = true
        return
    end
    worldTargets[#worldTargets + 1] = {
        class = cls, name = inst.Name, path = luauPath(inst),
        detail = buildDetail(inst, cls), inst = inst,
    }
end

local function processInstance(inst, svcName)
    local cls = inst.ClassName
    if SKIP_CLASSES[cls] then return end

    if WANTED[cls] and not seenInst[inst] then
        seenInst[inst] = true
        local path = luauPath(inst)
        classCounts[cls] = (classCounts[cls] or 0) + 1
        local entry = {
            service = svcName, class = cls, name = inst.Name,
            path = path, detail = buildDetail(inst, cls), inst = inst,
        }
        entries[#entries + 1] = entry
        if REMOTE_CLASSES[cls] then remotes[#remotes + 1] = entry end
        if SCRIPT_CLASSES[cls] then registerScript(inst, cls, path, "tree", svcName) end
    end

    if svcName == "Workspace" then maybeRecordWorldTarget(inst, cls) end
end

local function scanAll()
    for _, svcName in ipairs(SERVICES) do
        local okSvc, svc = pcall(game.GetService, game, svcName)
        if okSvc and svc then
            local okD, desc = pcall(svc.GetDescendants, svc)
            if okD and type(desc) == "table" then
                for i = 1, #desc do
                    pcall(processInstance, desc[i], svcName)
                    tick()
                end
            end
            forceYield()
        end
    end
end

--------------------------------------------------------------------------------
-- EXTRA DISCOVERY (running / GC / nil)
--------------------------------------------------------------------------------
local function addExtra(inst, origin)
    local cls = inst.ClassName
    if SCRIPT_CLASSES[cls] then
        if scriptByInst[inst] then return end
        if isCoreInstance(inst) then return end
        local item = registerScript(inst, cls, safePath(inst), origin)
        extras[#extras + 1] = item
    elseif REMOTE_CLASSES[cls] or (origin == "nil" and WANTED[cls]) then
        if seenInst[inst] then return end
        if isCoreInstance(inst) then return end
        seenInst[inst] = true
        extras[#extras + 1] = {
            origin = origin, class = cls, name = inst.Name, path = safePath(inst), inst = inst,
        }
    end
end

local function considerRunning(inst, label)
    if typeof(inst) ~= "Instance" then return end
    local cls = inst.ClassName
    if not SCRIPT_CLASSES[cls] then return end
    local item = scriptByInst[inst]
    if not item then
        if isCoreInstance(inst) then return end
        item = registerScript(inst, cls, safePath(inst), label)
        extras[#extras + 1] = item
    end
    item.running = true
end

local function collectRunning()
    local function eat(fn, label)
        if typeof(fn) ~= "function" then return end
        local ok, list = pcall(fn)
        if not ok or type(list) ~= "table" then return end
        for i = 1, #list do
            pcall(considerRunning, list[i], label)
            tick()
        end
    end
    eat(getrunningscripts, "running")
    eat(getloadedmodules, "loaded")
end

local function runGCScan()
    if typeof(getgc) ~= "function" then return end
    forceYield()
    local ok, gc = pcall(getgc)
    if not ok or type(gc) ~= "table" then return end
    local limit = math.min(#gc, CONFIG.scanGCLimit)
    for i = 1, limit do
        local v = gc[i]
        if typeof(v) == "Instance" then pcall(addExtra, v, "gc") end
        tick()
    end
end

local function runNilScan()
    if typeof(getnilinstances) ~= "function" then return end
    forceYield()
    local ok, list = pcall(getnilinstances)
    if not ok or type(list) ~= "table" then return end
    for i = 1, #list do
        local v = list[i]
        if typeof(v) == "Instance" then pcall(addExtra, v, "nil") end
        tick()
    end
end

--------------------------------------------------------------------------------
-- DECOMPILE (priority, capped, deduped, timeboxed)
--------------------------------------------------------------------------------
local function scriptHash(inst)
    if not CONFIG.dedupeByHash or typeof(getscripthash) ~= "function" then return nil end
    local ok, h = pcall(getscripthash, inst)
    if ok and type(h) == "string" and h ~= "" then return h end
    return nil
end

local function tryDecompile(inst)
    if typeof(decompile) ~= "function" then return nil, "decompile() unavailable" end
    local ok, res = runWithTimeout(CONFIG.decompileTimeout, decompile, inst)
    if not ok then return nil, tostring(res) end
    if type(res) ~= "string" or res == "" then return nil, "empty or non-string source" end
    return res
end

local CLASS_PRIO = { LocalScript = 1, ModuleScript = 2, Script = 3 }

local function runScriptDump()
    if #scriptItems == 0 then return end

    local queue = {}
    for _, item in ipairs(scriptItems) do
        if CONFIG.skipStockScripts and isStockScript(item.inst) then
            stats.scriptsStock = stats.scriptsStock + 1
        else
            item.prio = item.running and 0 or (CLASS_PRIO[item.class] or 4)
            queue[#queue + 1] = item
        end
    end

    table.sort(queue, function(a, b)
        if a.prio ~= b.prio then return a.prio < b.prio end
        return a.path < b.path
    end)

    local cap = (CONFIG.maxDecompiles > 0) and CONFIG.maxDecompiles or #queue
    local seenHash = {}
    local done = 0

    for i = 1, #queue do
        local item = queue[i]
        if done >= cap or totalScriptBytes >= CONFIG.maxTotalScriptBytes then
            stats.scriptsSkipped = stats.scriptsSkipped + 1
            decompiledList[#decompiledList + 1] = {
                path = item.path, class = item.class, ok = false, service = item.service, name = item.name,
                note = "SKIPPED (cap reached)", source = "",
            }
        else
            local h = scriptHash(item.inst)
            if h and seenHash[h] then
                stats.scriptsDuplicate = stats.scriptsDuplicate + 1
                decompiledList[#decompiledList + 1] = {
                    path = item.path, class = item.class, ok = true, service = item.service, name = item.name,
                    dupOf = seenHash[h], source = "",
                }
            else
                local src, err = tryDecompile(item.inst)
                done = done + 1
                if src then
                    if h then seenHash[h] = item.path end
                    totalScriptBytes = totalScriptBytes + #src
                    stats.scriptsDecompiled = stats.scriptsDecompiled + 1
                    decompiledList[#decompiledList + 1] = {
                        path = item.path, class = item.class, ok = true, source = src,
                        service = item.service, name = item.name, running = item.running,
                    }
                else
                    stats.scriptsFailed = stats.scriptsFailed + 1
                    decompiledList[#decompiledList + 1] = {
                        path = item.path, class = item.class, ok = false, service = item.service, name = item.name,
                        source = err or "unknown error",
                    }
                end
                forceYield()
            end
        end
    end
end

--------------------------------------------------------------------------------
-- REMOTE CROSS-REFERENCE
--------------------------------------------------------------------------------
local function buildRemoteXref()
    local names = {}
    for _, r in ipairs(remotes) do names[r.name] = true end
    for _, e in ipairs(extras) do
        if REMOTE_CLASSES[e.class] then names[e.name] = true end
    end

    local function slot(name)
        local s = xref[name]
        if not s then
            s = { scripts = {}, scriptSet = {}, calls = {}, callSet = {} }
            xref[name] = s
        end
        return s
    end

    local CALL_WORDS = { "FireServer", "InvokeServer", "OnClientEvent", "OnClientInvoke" }

    for _, sc in ipairs(decompiledList) do
        if sc.ok and sc.source ~= "" then
            local src = sc.source
            local function lit(l)
                if names[l] then
                    local s = slot(l)
                    if not s.scriptSet[sc.path] and #s.scripts < CONFIG.xrefMaxScriptsPerRemote then
                        s.scriptSet[sc.path] = true
                        s.scripts[#s.scripts + 1] = sc.path
                    end
                end
            end
            for l in src:gmatch('"([^"\n]+)"') do lit(l) end
            for l in src:gmatch("'([^'\n]+)'") do lit(l) end

            for line in src:gmatch("[^\n]+") do
                local isCall = false
                for _, w in ipairs(CALL_WORDS) do
                    if line:find(w, 1, true) then isCall = true; break end
                end
                if isCall then
                    for tok in line:gmatch("[%w_]+") do
                        if names[tok] then
                            local s = slot(tok)
                            if #s.calls < CONFIG.xrefMaxCallLines then
                                local text = line:match("^%s*(.-)%s*$")
                                local key = sc.path .. text
                                if not s.callSet[key] then
                                    s.callSet[key] = true
                                    s.calls[#s.calls + 1] = clean(text, 150) .. "   <" .. sc.path .. ">"
                                end
                            end
                        end
                    end
                end
            end
            tick()
        end
    end
end

--------------------------------------------------------------------------------
-- MODULE RETURN VALUES (opt-in)
--------------------------------------------------------------------------------
local function keyLess(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
end

local function serialize(v, depth, visited, budget)
    local t = typeof(v)
    if t == "string" then
        return '"' .. clean(v, 120):gsub('"', "'") .. '"'
    elseif t == "number" or t == "boolean" or t == "nil" then
        return tostring(v)
    elseif t == "Instance" then
        return "<" .. clean(safeFullName(v) or v.Name, 120) .. ">"
    elseif t == "function" then
        return "<function>"
    elseif t == "table" then
        if visited[v] then return "<cycle>" end
        if depth >= CONFIG.moduleDumpDepth or budget.n >= CONFIG.moduleDumpMaxNodes then
            return "{...}"
        end
        visited[v] = true
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        pcall(table.sort, keys, keyLess)
        if #keys == 0 then visited[v] = nil; return "{}" end
        local pad = string.rep("  ", depth + 1)
        local out = { "{" }
        for i = 1, math.min(#keys, 60) do
            local k = keys[i]
            budget.n = budget.n + 1
            local ks
            if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                ks = k
            else
                ks = "[" .. serialize(k, depth + 1, visited, budget) .. "]"
            end
            out[#out + 1] = pad .. ks .. " = " .. serialize(v[k], depth + 1, visited, budget) .. ","
        end
        if #keys > 60 then out[#out + 1] = pad .. "-- ... " .. (#keys - 60) .. " more" end
        out[#out + 1] = string.rep("  ", depth) .. "}"
        visited[v] = nil
        return table.concat(out, "\n")
    end
    local ok, s = pcall(tostring, v)
    return "<" .. t .. " " .. (ok and clean(s, 60) or "?") .. ">"
end

local function runModuleDump()
    local picked = 0
    for _, item in ipairs(scriptItems) do
        if picked >= CONFIG.maxModuleReturns then break end
        if item.class == "ModuleScript" and hasInterestKeyword(item.name)
            and not (CONFIG.skipStockScripts and isStockScript(item.inst)) then
            picked = picked + 1
            local ok, res = runWithTimeout(CONFIG.moduleRequireTimeout, require, item.inst)
            if ok then
                local okS, text = pcall(serialize, res, 0, {}, { n = 0 })
                moduleReturns[#moduleReturns + 1] = {
                    path = item.path, ok = okS, text = okS and text or tostring(text),
                }
            else
                moduleReturns[#moduleReturns + 1] = { path = item.path, ok = false, text = tostring(res) }
            end
            forceYield()
        end
    end
end

--------------------------------------------------------------------------------
-- REPORT
--------------------------------------------------------------------------------
local SEP = string.rep("-", 80)
local EQ  = string.rep("=", 80)

local function safeSection(name, fn, ...)
    local ok, res = pcall(fn, ...)
    if ok and type(res) == "table" then return res end
    return { "  (section '" .. name .. "' failed: " .. tostring(res) .. ")", "" }
end

local function header(outputFile)
    local L = {}
    local function add(s) L[#L + 1] = s or "" end

    local execName = "Unknown"
    if typeof(identifyexecutor) == "function" then
        local ok, a, b = pcall(identifyexecutor)
        if ok and a then execName = tostring(a) .. (b and (" v" .. tostring(b)) or "") end
    end
    local okDate, nowStr = pcall(os.date, "%Y-%m-%d %H:%M:%S")
    local displayName = gameMeta.name or CONFIG.fallbackName

    local ENV = (typeof(getgenv) == "function" and getgenv()) or _G
    local capNames = {
        "decompile", "getscripthash", "getrunningscripts", "getloadedmodules",
        "getgc", "getnilinstances", "writefile", "appendfile", "makefolder",
        "isfolder", "setclipboard", "identifyexecutor",
    }
    local capParts = {}
    for _, n in ipairs(capNames) do
        capParts[#capParts + 1] = n .. "=" .. ((typeof(ENV[n]) == "function") and "yes" or "NO")
    end

    add(EQ)
    add("  ARKXI-DUMPERGO v" .. VERSION .. "  |  " .. displayName)
    add(EQ)
    add("  Game Name   : " .. displayName .. " (" .. gameMeta.source .. ")")
    add("  PlaceId     : " .. (readString(game, "PlaceId") or "?"))
    add("  GameId      : " .. (readString(game, "GameId") or "?"))
    add("  JobId       : " .. (readString(game, "JobId") or "?"))
    add("  Streaming   : " .. (readString(workspace, "StreamingEnabled") or "?")
        .. "  (true = distant parts are NOT in this dump)")
    add("  Executor    : " .. execName)
    add("  Dumped At   : " .. (okDate and nowStr or "?"))
    add("  Output File : " .. outputFile)
    if outputInfo.folder then
        add("  Script Dir  : " .. outputInfo.folder .. "/" .. CONFIG.scriptsSubfolder .. "/  ("
            .. outputInfo.scriptFiles .. " files)")
    else
        add("  Script Dir  : (not written - sources are inline in section [7] / FULL file)")
    end
    if outputInfo.full then add("  Full Dump   : " .. outputInfo.full) end
    add("  Capabilities: " .. table.concat(capParts, " "))
    add(EQ)
    if #phaseErrors > 0 then
        add("  PHASE ERRORS (dump is partial):")
        for _, e in ipairs(phaseErrors) do add("    - " .. e) end
        add(EQ)
    end
    add("")
    return L
end

local function secSummary()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    add(SEP); add("  [1] CLASS SUMMARY (SORTED A-Z)"); add(SEP)
    local sorted = {}
    for cls in pairs(classCounts) do sorted[#sorted + 1] = cls end
    table.sort(sorted)
    if #sorted == 0 then add("  (No matching instances found)") end
    for _, cls in ipairs(sorted) do
        add("  " .. string.format("%-26s", cls) .. " : " .. classCounts[cls])
    end
    add("")
    return L
end

local function secRemotes()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    local list = {}
    for i = 1, #remotes do list[i] = remotes[i] end
    table.sort(list, function(a, b)
        if a.class ~= b.class then return a.class < b.class end
        return a.path < b.path
    end)
    add(SEP); add("  [2] REMOTES & BINDABLES (" .. #list .. " FOUND - SORTED BY CLASS & PATH)"); add(SEP)
    if #list == 0 then add("  (None found)") end
    for _, r in ipairs(list) do add("  [" .. r.class .. "] " .. r.path .. r.detail) end
    add("")
    return L
end

local function secWorld()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    table.sort(worldTargets, function(a, b)
        if a.path ~= b.path then return a.path < b.path end
        return a.class < b.class
    end)
    add(SEP); add("  [3] WORKSPACE INTERACTION & TARGETS (" .. #worldTargets .. " FOUND - SORTED BY PATH)"); add(SEP)
    if #worldTargets == 0 then add("  (None found)") end
    for _, w in ipairs(worldTargets) do add("  [" .. w.class .. "] " .. w.path .. w.detail) end
    if stats.worldTruncated then add("  ... capped at maxWorldTargets=" .. CONFIG.maxWorldTargets) end
    add("")
    return L
end

local function secTree()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    local order = {}
    for idx, svc in ipairs(SERVICES) do order[svc] = idx end
    local sorted = {}
    for i = 1, #entries do sorted[i] = entries[i] end
    table.sort(sorted, function(a, b)
        local oa, ob = order[a.service] or 999, order[b.service] or 999
        if oa ~= ob then return oa < ob end
        if a.path ~= b.path then return a.path < b.path end
        return a.class < b.class
    end)
    add(SEP); add("  [4] COLLECTED INSTANCES (SORTED BY SERVICE & PATH)"); add(SEP)
    local current
    for _, item in ipairs(sorted) do
        if item.service ~= current then
            current = item.service
            add(""); add("  >>> " .. current)
        end
        add("  [" .. item.class .. "] " .. item.path .. item.detail)
    end
    add("")
    return L
end

local function secExtras()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    local list = {}
    for i = 1, #extras do list[i] = extras[i] end
    table.sort(list, function(a, b)
        if a.origin ~= b.origin then return a.origin < b.origin end
        if a.class ~= b.class then return a.class < b.class end
        return a.path < b.path
    end)
    add(SEP); add("  [5] FOUND OUTSIDE THE TREE: running / loaded / GC / nil (" .. #list .. ")"); add(SEP)
    if #list == 0 then add("  (None found)") end
    for _, e in ipairs(list) do
        add("  [" .. e.origin:upper() .. " " .. e.class .. "] " .. e.path)
    end
    add("")
    return L
end

local function secXref()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    add(SEP)
    add("  [6] REMOTE CROSS-REFERENCE (static; from decompiled sources)")
    add("  scripts = string literal matches | > = FireServer/InvokeServer/OnClientEvent lines")
    add("  Heuristic: a variable named like the remote counts as a hit.")
    add(SEP)
    local names = {}
    for n in pairs(xref) do names[#names + 1] = n end
    table.sort(names)
    if #names == 0 then add("  (No references found - decompile off, or scripts capped)") end
    for _, n in ipairs(names) do
        local s = xref[n]
        add("  " .. n)
        if #s.scripts > 0 then add("      scripts: " .. table.concat(s.scripts, ", ")) end
        for _, c in ipairs(s.calls) do add("      > " .. c) end
    end
    local unref = 0
    for _, r in ipairs(remotes) do if not xref[r.name] then unref = unref + 1 end end
    add("")
    add("  " .. unref .. " remote(s) with no static reference (dynamic lookup, or script not decompiled).")
    add("")
    return L
end

-- includeSource = true  -> every decompiled source inline (FULL.txt / no-folder fallback)
-- includeSource = false -> index only: one line per script + where its .lua file is
local function secScripts(includeSource)
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    add(SEP)
    add("  [7] SCRIPTS (" .. stats.scriptsDecompiled .. " DECOMPILED / "
        .. stats.scriptsFailed .. " FAILED / " .. stats.scriptsSkipped .. " SKIPPED / "
        .. stats.scriptsDuplicate .. " DUPLICATE / " .. stats.scriptsStock .. " STOCK IGNORED)")
    add(SEP)
    if #decompiledList == 0 then add("  (No scripts processed)") end

    if not includeSource then
        for _, sc in ipairs(decompiledList) do
            local status
            if sc.note then status = sc.note
            elseif sc.dupOf then status = "same bytecode as " .. sc.dupOf
            elseif not sc.ok then status = "decompile failed: " .. clean(sc.source, 80)
            elseif sc.file then status = sc.file .. "  (" .. #sc.source .. " bytes)"
            else status = "decompiled (file not written)" end
            add("  [" .. sc.class .. (sc.running and ", running" or "") .. "] " .. sc.path)
            add("      -> " .. status)
        end
        add("")
        return L
    end

    for _, sc in ipairs(decompiledList) do
        add("")
        add("  " .. string.rep("~", 76))
        add("  PATH  : " .. sc.path)
        add("  CLASS : " .. sc.class .. (sc.running and "  (running)" or ""))
        add("  " .. string.rep("~", 76))
        if sc.note then
            add("  -- " .. sc.note)
        elseif sc.dupOf then
            add("  -- identical bytecode to: " .. sc.dupOf)
        elseif sc.ok then
            add(sc.source)
        else
            add("  -- Decompile failed: " .. tostring(sc.source))
        end
    end
    add("")
    return L
end

local function secModules()
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    add(SEP); add("  [8] MODULE RETURN VALUES (" .. #moduleReturns .. ")"); add(SEP)
    for _, m in ipairs(moduleReturns) do
        add("")
        add("  PATH : " .. m.path)
        add(m.ok and m.text or ("  -- failed: " .. m.text))
    end
    add("")
    return L
end

local function secStats(outputFile)
    local L = {}
    local function add(s) L[#L + 1] = s or "" end
    local gcCount, nilCount = 0, 0
    for _, e in ipairs(extras) do
        if e.origin == "gc" then gcCount = gcCount + 1 elseif e.origin == "nil" then nilCount = nilCount + 1 end
    end
    add(EQ); add("  DUMP STATISTICS"); add(EQ)
    add("  Total Instances Dumped : " .. #entries)
    add("  Remotes / Bindables    : " .. #remotes)
    add("  Workspace Targets      : " .. #worldTargets)
    add("  Scripts Decompiled     : " .. stats.scriptsDecompiled)
    add("  Scripts Failed         : " .. stats.scriptsFailed)
    add("  Scripts Skipped        : " .. stats.scriptsSkipped)
    add("  Scripts Duplicate      : " .. stats.scriptsDuplicate)
    add("  Stock Scripts Ignored  : " .. stats.scriptsStock)
    add("  Found Outside Tree     : " .. #extras .. " (gc " .. gcCount .. ", nil " .. nilCount .. ")")
    add("  Decompiled Bytes       : " .. totalScriptBytes)
    add("  Saved File             : " .. outputFile)
    add(EQ)
    return L
end

-- includeSource = false -> small map (script index only)
-- includeSource = true  -> everything, every decompiled source inline
local function buildReport(outputFile, includeSource)
    local lines = {}
    local function append(sec)
        for i = 1, #sec do lines[#lines + 1] = sec[i] end
    end
    append(safeSection("header", header, outputFile))
    append(safeSection("summary", secSummary))
    append(safeSection("remotes", secRemotes))
    append(safeSection("world", secWorld))
    append(safeSection("tree", secTree))
    append(safeSection("extras", secExtras))
    if CONFIG.buildRemoteXref then append(safeSection("xref", secXref)) end
    append(safeSection("scripts", secScripts, includeSource))
    if CONFIG.dumpModuleReturns then append(safeSection("modules", secModules)) end
    append(safeSection("stats", secStats, outputFile))
    return table.concat(lines, "\n")
end

--------------------------------------------------------------------------------
-- SAVE: single files
--------------------------------------------------------------------------------
local function writeOne(fileName, content)
    if typeof(writefile) == "function" then
        if pcall(writefile, fileName, content) then return "file" end
    end
    if typeof(appendfile) == "function" then
        if typeof(isfile) == "function" and typeof(delfile or deletefile) == "function" then
            pcall(function()
                if isfile(fileName) then (delfile or deletefile)(fileName) end
            end)
        end
        local okAll = true
        for i = 1, #content, CONFIG.chunkSize do
            if not pcall(appendfile, fileName, content:sub(i, i + CONFIG.chunkSize - 1)) then
                okAll = false
                break
            end
            if i > CONFIG.chunkSize then pcall(yieldFn) end
        end
        if okAll then return "file (append)" end
    end
    return nil
end

-- Returns mode, actualFileName. `suffix` is used for the plain-name retry.
local function saveText(fileName, content, suffix, allowClipboard)
    local mode = writeOne(fileName, content)
    if mode then return mode, fileName end

    -- filename may be the problem (unicode, odd chars): retry with a plain one
    local plain = "Dump_" .. tostring(game.PlaceId) .. suffix
    if plain ~= fileName then
        mode = writeOne(plain, content)
        if mode then return mode, plain end
    end

    if allowClipboard and typeof(setclipboard) == "function" and pcall(setclipboard, content) then
        return "clipboard", fileName
    end
    return nil, fileName
end

--------------------------------------------------------------------------------
-- SAVE: script folder   <GameName>/Scripts/<Service>/<Script>.lua
--------------------------------------------------------------------------------
local function safePart(name, max)
    max = max or 60
    local s = tostring(name or "")
    s = (s:gsub('[\\/:*?"<>|]', "_"))
    s = (s:gsub("%c", ""))
    if CONFIG.asciiFileName then s = (s:gsub("[\128-\255]", "")) end
    s = (s:gsub("%s+", " "))
    s = s:match("^%s*(.-)%s*$") or ""
    if #s > max then s = s:sub(1, max) end
    s = (s:gsub("[%. ]+$", ""))
    if s == "" then s = "Script" end
    local up = s:upper()
    if up == "CON" or up == "PRN" or up == "AUX" or up == "NUL"
        or up:match("^COM%d$") or up:match("^LPT%d$") then
        s = "_" .. s
    end
    return s
end

local function folderApiAvailable()
    return typeof(makefolder) == "function" and typeof(writefile) == "function"
end

local function ensureFolder(path)
    local hasIs = typeof(isfolder) == "function"
    if hasIs then
        local ok, exists = pcall(isfolder, path)
        if ok and exists then return true end
    end
    if not pcall(makefolder, path) then return false end
    if hasIs then
        local ok, exists = pcall(isfolder, path)
        return ok and exists == true
    end
    return true
end

local function writeScriptFolder(baseName)
    if not CONFIG.writeScriptFolder or not folderApiAvailable() then return end

    local root = baseName
    if not ensureFolder(root) then
        root = "Dump_" .. tostring(game.PlaceId)
        if not ensureFolder(root) then return end
    end
    local scriptsDir = root .. "/" .. CONFIG.scriptsSubfolder
    if not ensureFolder(scriptsDir) then return end
    outputInfo.folder = root

    local used, madeDir = {}, {}
    local written = 0
    for _, sc in ipairs(decompiledList) do
        if sc.ok and not sc.dupOf and not sc.note and sc.source ~= "" then
            local dir = scriptsDir .. "/" .. safePart(sc.service or "Detached", 40)
            if madeDir[dir] == nil then madeDir[dir] = ensureFolder(dir) end
            if madeDir[dir] then
                local rel = dir .. "/" .. safePart(sc.name, 60)
                local file, n = rel .. ".lua", 1
                while used[file:lower()] do
                    n = n + 1
                    file = rel .. "_" .. n .. ".lua"
                end
                used[file:lower()] = true

                local hdr = "-- Path   : " .. sc.path .. "\n"
                    .. "-- Class  : " .. sc.class .. (sc.running and " (running)" or "") .. "\n"
                    .. "-- Dumped : Arkxi-DumperGo v" .. VERSION .. "\n\n"
                if pcall(writefile, file, hdr .. sc.source) then
                    sc.file = file
                    outputInfo.scriptFiles = outputInfo.scriptFiles + 1
                else
                    outputInfo.scriptFileFails = outputInfo.scriptFileFails + 1
                end
                written = written + 1
                if written % 25 == 0 then forceYield() end
            end
        end
    end
end

--------------------------------------------------------------------------------
-- RESULT API  (returned by this file and stored in getgenv().ArkxiDump)
--------------------------------------------------------------------------------
local function buildApi()
    local api = {
        version      = VERSION,
        gameName     = gameMeta.name,
        placeId      = game.PlaceId,
        stats        = stats,
        entries      = entries,       -- every collected instance: { class, name, path, detail, inst, service }
        remotes      = remotes,       -- RemoteEvent / RemoteFunction / Bindable*: { class, name, path, inst }
        worldTargets = worldTargets,  -- workspace prompts, seats, keyword parts: { class, name, path, inst }
        scripts      = scriptItems,   -- { class, name, path, inst, running, service }
        extras       = extras,        -- found outside the tree (running / gc / nil)
        xref         = xref,          -- remoteName -> { scripts = {paths}, calls = {"line   <path>"} }
    }

    local function remoteInstances(name)
        local out = {}
        for _, r in ipairs(remotes) do
            if r.name == name then out[#out + 1] = r.inst end
        end
        for _, e in ipairs(extras) do
            if REMOTE_CLASSES[e.class] and e.name == name then out[#out + 1] = e.inst end
        end
        return out
    end

    -- all remotes/bindables with this name
    function api.getRemotes(name) return remoteInstances(name) end
    -- first remote/bindable with this name (or nil)
    function api.getRemote(name) return remoteInstances(name)[1] end
    -- all world-target instances of a class, e.g. api.getTargets("ProximityPrompt")
    function api.getTargets(class)
        local out = {}
        for _, t in ipairs(worldTargets) do
            if t.class == class then out[#out + 1] = t.inst end
        end
        return out
    end
    return api
end

--------------------------------------------------------------------------------
-- EXECUTION
--------------------------------------------------------------------------------
local function phase(name, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        phaseErrors[#phaseErrors + 1] = name .. ": " .. tostring(err)
        warn("[Arkxi-DumperGo v" .. VERSION .. "] phase '" .. name .. "' failed: " .. tostring(err))
    end
end

local baseName   = CONFIG.fallbackName
local outputFile = baseName .. CONFIG.fileSuffix
phase("name", function() baseName, outputFile = resolveGameName() end)
forceYield()

phase("scan", scanAll)
if CONFIG.scanRunning then phase("running", collectRunning) end
if CONFIG.scanGC      then phase("gc", runGCScan) end
if CONFIG.scanNil     then phase("nil", runNilScan) end
if CONFIG.dumpScripts then phase("decompile", runScriptDump) end
if CONFIG.dumpScripts and CONFIG.buildRemoteXref then phase("xref", buildRemoteXref) end
if CONFIG.dumpModuleReturns then phase("modules", runModuleDump) end
if CONFIG.dumpScripts then phase("script-folder", writeScriptFolder, baseName) end

local canWrite  = (typeof(writefile) == "function") or (typeof(appendfile) == "function")
local fullFile  = baseName .. CONFIG.fullSuffix
-- Sources need a home: FULL.txt when asked, or when the folder could not be written
local needFull  = canWrite and CONFIG.dumpScripts
    and (CONFIG.alsoWriteFullTxt or outputInfo.folder == nil)
if needFull then outputInfo.full = fullFile end

-- With no file API at all the clipboard gets the one complete report
local mapIncludesSources = not canWrite

local report
phase("report", function() report = buildReport(outputFile, mapIncludesSources) end)
if not report then
    report = "ARKXI-DUMPERGO v" .. VERSION .. ": report build failed\n" .. table.concat(phaseErrors, "\n")
end

local saveMode, savedAs = saveText(outputFile, report, CONFIG.fileSuffix, true)

if needFull then
    local fullReport
    phase("full-report", function() fullReport = buildReport(fullFile, true) end)
    if fullReport then
        local fMode, fName = saveText(fullFile, fullReport, CONFIG.fullSuffix, false)
        if fMode then outputInfo.full = fName else outputInfo.full = nil end
    end
end

local api = buildApi()
api.file     = savedAs
api.folder   = outputInfo.folder
api.fullFile = outputInfo.full
pcall(function() getgenv().ArkxiDump = api end)

local tag = "[Arkxi-DumperGo v" .. VERSION .. "] "
if saveMode == nil then
    warn(tag .. "No supported writefile/appendfile/setclipboard API found.")
elseif saveMode == "clipboard" then
    warn(tag .. "File API unavailable - full dump copied to clipboard (" .. savedAs .. ").")
else
    local extra = ""
    if outputInfo.folder then
        extra = extra .. " + " .. outputInfo.scriptFiles .. " scripts in '" .. outputInfo.folder .. "/"
            .. CONFIG.scriptsSubfolder .. "'"
    end
    if outputInfo.full then extra = extra .. " + '" .. outputInfo.full .. "'" end
    warn(tag .. "Complete! " .. #entries .. " instances, " .. #remotes .. " remotes saved to '"
        .. savedAs .. "'" .. extra .. ".")
end

return api
