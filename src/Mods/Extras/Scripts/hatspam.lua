-- Hat spam: with the emote wheel open (T), every click of the mouse wheel
-- throws a hat straight away, as fast as you spin it.
-- How the game throws a hat (CL 4994): letting go of the wheel with the mouse
-- where it started calls BP_Player.F_Battlecry. That runs through two DoOnce
-- gates (one reopens 0.2 s later) and gives you BP_Item_Battlecry, whose
-- animation calls F_SpawnHat 0.35 s in and hands your weapon back 0.45 s
-- after. F_SpawnHat spawns the hat class of your equipped hat
-- (BPFL_PlayerDatas.F_GetHatThrowingData(selectedHat).spawnedActorClass, all
-- children of BP_PhysicObject_Hat_Default) at the hand with a random yaw, calls
-- F_StartPhysic, then AddImpulse(forward x (1024 + your speed / 2), velocity
-- change) and a random spin (AddAngularImpulseInDegrees, Z 1500..2048, X/Y
-- -512..512). Each machine spawns its own hat from the replicated item.
-- This part does that spawn itself, once per wheel click, with no item, no
-- animation and no gate: the hat leaves from just in front of the camera
-- toward where you look. Only your own game spawns these extra hats, so
-- teammates see your normal throws only.
-- The clicks: the scroll wheel is IA_ScrollUp / IA_ScrollDown, which BP_Player
-- handles itself (it only zooms the camera during an emote). The wheel's
-- F_SetInput_Ui keeps the pawn's input on (disableInputs false), so those
-- events still run while the wheel is open. The engine calls the input events
-- directly, which UE4SS cannot hook on this build, but each one just calls
-- ExecuteUbergraph_BP_Player with its entry point, a Blueprint call that the
-- hook does see (the jetpack's fix uses the same route). Entry points are
-- from the CL 4994 bytecode; check them after a game update.
-- The hook only counts; the hats are spawned one tick later, outside it.
-- What flies is your battlecry pick (the hat-throwing menu, UI_HatThrowing:
-- selectedHat, a row of DT_PlayerHats). Known rows come from
-- BATTLECRY_CLASSES (DT_PlayerHats, CL 4994); a new row is tried through its
-- soft class reference, then guessed from the name (hatXyz ->
-- BP_PhysicObject_Hat_Xyz), then the plain cowboy hat.
-- Like the game's own throws they stay on the map (no limit, no timer); at
-- most MAX_PER_TICK are spawned in one tick, so a free-spinning wheel can't
-- stall a frame.

local M = {}

local PLAYER_CLASS = "/Game/Player/BP_Player.BP_Player_C"
local HOOK_FN = PLAYER_CLASS .. ":ExecuteUbergraph_BP_Player"
local SCROLL_ENTRIES = { [21424] = "down", [21871] = "up" } -- InpActEvt_IA_ScrollDown / _ScrollUp, CL 4994
local WHEEL_CLASS = "/Game/Interfaces/Skins/UI_EmoteWheel.UI_EmoteWheel_C"
local DEFAULT_HAT = "/Game/Meshes/PhysicObjects/Assets/BP_PhysicObject_Hat_Default.BP_PhysicObject_Hat_Default_C"
local PLAYER_DATAS = "/Game/Gamework/BPFL_PlayerDatas.Default__BPFL_PlayerDatas_C"
local GAMEPLAY_STATICS = "/Script/Engine.Default__GameplayStatics"
local SYSTEM_LIB = "/Script/Engine.Default__KismetSystemLibrary"
local SELECTED_HAT = "selectedHat_265_2BE7BEFF4AF633A7FD95779E9FE66D83"           -- S_PlayerProgress
local SPAWN_CLASS = "spawnedActorClass_25_539CD0904631DF2E68D3309AAD5B5A11"     -- S_PlayerHat
local HAT_DIR = "/Game/Meshes/PhysicObjects/Assets/"
-- DT_PlayerHats row -> the class its battlecry throws (CL 4994).
local BATTLECRY_CLASSES = {
    hatDefault = "BP_PhysicObject_Hat_Default", hatDefaultFemale = "BP_PhysicObject_Hat_Default_Female",
    hatCone = "BP_PhysicObject_Hat_Cone", hatViejo = "BP_PhysicObject_Hat_Viejo",
    hatLadyGranny = "BP_PhysicObject_Hat_LadyGranny", hatBull = "BP_PhysicObject_Hat_Bull",
    hatFarmer = "BP_PhysicObject_Hat_Farmer", hatGraveskeeper = "BP_PhysicObject_Hat_Graveskeeper",
    hatCryptic = "BP_PhysicObject_Hat_Cryptic", hatWitch = "BP_PhysicObject_Hat_Witch",
    hatRat = "BP_PhysicObject_Hat_Rat",
}
local function classPath(name) return HAT_DIR .. name .. "." .. name .. "_C" end

local THROW_SPEED = 1024   -- the game's: plus half your own speed
local SPIN_Z = { 1500, 2048 }
local SPIN_XY = 512
local AHEAD = 70           -- the hat starts this far in front of the camera ...
local DROP = 20            -- ... and this far below it
local LIFT = 0.12          -- a little upward, as from the hand
local MAX_PER_TICK = 8     -- clicks beyond this in one tick are dropped

local ctx, FFWUi, log
local hooked, hookNextTry = false, 0
local wheel = nil          -- the newest emote wheel widget
local pending, scheduled = 0, false
local classCache = { name = nil, cls = nil, source = nil }
local diag = { scrolls = 0, scrollsOpen = 0, polled = 0, thrown = 0, wheels = 0, lastEntry = nil, source = nil, err = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function same(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function wheelOpen()
    return valid(wheel) and try(function() return wheel:IsInViewport() end) == true
end

-- Your battlecry's class: from the table above, else looked up the way
-- BP_Item_Battlecry does, else from the row name, else the plain cowboy hat.
local function hatClass(pc)
    local hatName = try(function() return pc.PlayerState.playerProgressReplicated[SELECTED_HAT] end)
    local key = hatName and try(function() return hatName:ToString() end) or "?"
    if key == classCache.name and valid(classCache.cls) then return classCache.cls end
    local cls, source = nil, nil
    if BATTLECRY_CLASSES[key] then
        cls, source = FFWUi.asset(classPath(BATTLECRY_CLASSES[key])), key .. " (table)"
    end
    local ok, err = valid(cls), nil
    if not ok then ok, err = pcall(function()
        local datas = StaticFindObject(PLAYER_DATAS)
        if not (hatName and valid(datas)) then return end
        local out = {}
        datas:F_GetHatThrowingData(hatName, pc, out)
        local data = nil
        for k, v in pairs(out) do
            if type(k) == "string" and k:lower() == "hatdata" then data = v end
        end
        if not data then return end
        local soft = data[SPAWN_CLASS]
        local lib = StaticFindObject(SYSTEM_LIB)
        cls = try(function() return lib:Conv_SoftClassReferenceToClass(soft) end)
        source = "hat " .. key
        if not valid(cls) then
            cls = try(function() return lib:LoadClassAsset_Blocking(soft) end)
            source = "hat " .. key .. " (loaded)"
        end
    end) end
    if not ok then diag.err = "hat class: " .. tostring(err) end
    if not valid(cls) and key:match("^hat%w") then
        cls, source = FFWUi.asset(classPath("BP_PhysicObject_Hat_" .. key:sub(4))), key .. " (by name)"
    end
    if not valid(cls) then
        cls, source = FFWUi.asset(DEFAULT_HAT), "default hat (" .. key .. " not found)"
    end
    classCache = { name = key, cls = cls, source = source }
    diag.source = source
    return cls
end

local function vec(x, y, z) return { X = x, Y = y, Z = z } end

local function rand(lo, hi) return lo + math.random() * (hi - lo) end

local function throwOne(pc, pawn, cls, gs)
    local cam = pc.PlayerCameraManager
    local at, rot = cam:GetCameraLocation(), cam:GetCameraRotation()
    local p, y = math.rad(rot.Pitch), math.rad(rot.Yaw)
    local fx, fy, fz = math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)
    local half = math.rad(rand(0, 360)) / 2
    local tf = {
        Rotation = { X = 0, Y = 0, Z = math.sin(half), W = math.cos(half) },
        Translation = vec(at.X + fx * AHEAD, at.Y + fy * AHEAD, at.Z + fz * AHEAD - DROP),
        Scale3D = vec(1, 1, 1),
    }
    -- The game passes no owner; if this UE4SS will not pass an empty object, you own it.
    local made = try(function() return gs:BeginDeferredActorSpawnFromClass(pc, cls, tf, 1, nil, 1) end)
    if not valid(made) then made = gs:BeginDeferredActorSpawnFromClass(pc, cls, tf, 1, pawn, 1) end
    if not valid(made) then error("spawn gave nothing") end
    local hat = gs:FinishSpawningActor(made, tf, 1)
    if not valid(hat) then hat = made end
    local mesh = hat.StaticMesh
    if not pcall(function() hat:F_StartPhysic(mesh, vec(0, 0, 0), vec(0, 0, 0), 0, nil, 0) end) then
        hat:F_StartPhysic(mesh, vec(0, 0, 0), vec(0, 0, 0), 0, pawn, 0)
    end
    local v = pawn:GetVelocity()
    local speed = THROW_SPEED + math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) / 2
    local none = FName("None")
    mesh:AddImpulse(vec(fx * speed, fy * speed, (fz + LIFT) * speed), none, true)
    local xy = rand(-SPIN_XY, SPIN_XY)
    mesh:AddAngularImpulseInDegrees(vec(xy, xy, rand(SPIN_Z[1], SPIN_Z[2])), none, true)
    diag.thrown = diag.thrown + 1
end

-- Game thread, a tick after the clicks: throws one hat per click.
local function flush()
    scheduled = false
    local n = math.min(pending, MAX_PER_TICK)
    pending = 0
    if n <= 0 or not ctx.option("hatspam") then return end
    local pc = FFWUi.localController()
    local pawn = pc and try(function() return pc.Pawn end)
    if not (valid(pawn) and FFWUi.inGame(pc)) then return end
    local cls = hatClass(pc)
    local gs = StaticFindObject(GAMEPLAY_STATICS)
    if not (valid(cls) and valid(gs)) then diag.err = "no hat class or GameplayStatics"; return end
    for _ = 1, n do
        local ok, err = pcall(throwOne, pc, pawn, cls, gs)
        if not ok then diag.err = "throw: " .. tostring(err); break end
    end
end

local function queue(n)
    pending = pending + n
    if not scheduled then
        scheduled = true
        ExecuteInGameThread(function()
            local ok, err = pcall(flush)
            if not ok then scheduled = false; diag.err = "flush: " .. tostring(err) end
        end)
    end
end

-- Runs after every ExecuteUbergraph_BP_Player call, of every player: return fast.
local function onUbergraph(self, entry)
    local e = entry and entry:get()
    if not SCROLL_ENTRIES[e] then return end
    diag.scrolls, diag.lastEntry = diag.scrolls + 1, SCROLL_ENTRIES[e]
    if not ctx.option("hatspam") or not wheelOpen() then return end
    local pc = FFWUi.localController()
    if not (pc and same(self:get(), try(function() return pc.Pawn end))) then return end
    diag.scrollsOpen = diag.scrollsOpen + 1
    queue(1)
end

local function tryHook(t)
    if hooked or t < hookNextTry then return end
    hookNextTry = t + 2
    if not valid(StaticFindObject(PLAYER_CLASS)) then return end
    local ok, err = pcall(RegisterHook, HOOK_FN, function(self, entry)
        local okh, e = pcall(onUbergraph, self, entry)
        if not okh then diag.err = "hook: " .. tostring(e) end
    end)
    hooked = ok
    if ok then log("hat spam: hooked " .. HOOK_FN) else diag.err = "hook: " .. tostring(err) end
end

-- Backup for when the hook never sees a scroll (a game update moved the entry
-- points): the controller's own key state, read every tick, so it can miss
-- clicks between ticks. Off for good once the hook has seen one.
local SCROLL_KEYS = nil
local function pollScroll(pc)
    if diag.scrolls > 0 or not wheelOpen() then return end
    SCROLL_KEYS = SCROLL_KEYS or { { KeyName = FName("MouseScrollUp") }, { KeyName = FName("MouseScrollDown") } }
    for _, k in ipairs(SCROLL_KEYS) do
        if try(function() return pc:WasInputKeyJustPressed(k) end) == true then
            diag.polled = diag.polled + 1
            queue(1)
        end
    end
end

function M.init(c)
    ctx, FFWUi, log = c, c.FFWUi, c.log
    local ok, err = pcall(NotifyOnNewObject, WHEEL_CLASS, function(obj)
        if not tostring(try(function() return obj:GetFName():ToString() end)):find("^Default__") then
            wheel = obj
            diag.wheels = diag.wheels + 1
        end
    end)
    if not ok then log("hat spam: could not watch for the emote wheel: " .. tostring(err)) end
end

function M.tick(pc, t, inGame)
    if inGame and ctx.option("hatspam") then tryHook(t) end
end

function M.fastTick(pc, t)
    if ctx.option("hatspam") and FFWUi.inGame(pc) then pollScroll(pc) end
end

function M.reset()
    pending, wheel = 0, nil
    classCache = { name = nil, cls = nil, source = nil }
end

function M.dump()
    log(string.format("  hat spam: on=%s hooked=%s wheels seen=%d wheel open=%s scroll events=%d (last %s) with wheel open=%d polled=%d hats thrown=%d class=%s last error=%s",
        tostring(ctx.option("hatspam")), tostring(hooked), diag.wheels, tostring(wheelOpen()), diag.scrolls, tostring(diag.lastEntry),
        diag.scrollsOpen, diag.polled, diag.thrown, tostring(diag.source), tostring(diag.err)))
end

return M
