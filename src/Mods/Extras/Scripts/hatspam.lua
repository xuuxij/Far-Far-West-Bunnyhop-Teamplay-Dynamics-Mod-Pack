-- Hat spam: with the emote wheel open (T), every click of the mouse wheel
-- does a real battlecry straight away, as fast as you spin it, and the whole
-- lobby sees every throw.
-- How the game does a battlecry (CL 4994): letting go of the wheel with the
-- mouse where it started calls BP_Player.F_Battlecry. That runs through two
-- DoOnce gates (one reopens 0.2 s later), then AC_PlayerItems.F_SpawnItem(
-- BP_Item_Battlecry, you, bypassClassCheck false, dropCurrentItem true,
-- wildcard 0). F_SpawnItem spawns the item on your machine (F_SpawnItem_Local)
-- and calls the server (F_SpawnItem_Server), which sets the replicated
-- playerCurrentItem { class, wildcard } and runs its OnRep; every other machine
-- gets the OnRep and spawns the item for you there (F_SpawnItem_Local). With
-- bypassClassCheck false a second battlecry while one is in your hands does
-- nothing, and an unchanged playerCurrentItem would not replicate.
-- On each machine the item's animation calls F_SpawnHat 0.35 s in: it spawns
-- the class of your battlecry pick (S_PlayerHat.spawnedActorClass, all
-- children of BP_PhysicObject_Hat_Default) at the hand with a random yaw,
-- calls F_StartPhysic, then AddImpulse(forward x (1024 + speed / 2), velocity
-- change) and a random spin. 0.45 s later your game hands your weapon back
-- (AC_PlayerItems.F_LoadPreviousWep: your persistent item or last main weapon).
-- What this part does:
--   Your clicks: each one calls that same F_SpawnItem, with bypassClassCheck
--   true and a wildcard that is new every time (SPAM_BASE + a counter), so
--   every click is a real battlecry that reaches the server and replicates.
--   Every machine with the pack (yours, the host, the other players): a hook
--   on F_SpawnItem_Local (a Blueprint-to-Blueprint call, so UE4SS sees it, also
--   when it comes from the OnRep) spots a battlecry with a spam wildcard. A tick
--   later that machine throws the player's battlecry at once, the way F_SpawnHat
--   does, and removes the item, so its own throw 0.35 s later never doubles it.
--   Once you stop spinning for RESTORE_S, your game calls F_LoadPreviousWep, as
--   the item would have, and everyone sees your weapon again.
-- Players without this version see the battlecry item come and go, and a throw
-- only when you stop. If two clicks land between two network updates, the
-- other machines see one of them.
-- The clicks themselves: the scroll wheel is IA_ScrollUp / IA_ScrollDown, which
-- BP_Player handles itself (it only zooms the camera during an emote). The
-- wheel's F_SetInput_Ui keeps the pawn's input on (disableInputs false), so
-- those events still run while the wheel is open. The engine calls the input
-- events directly, which UE4SS cannot hook on this build, but each one just
-- calls ExecuteUbergraph_BP_Player with its entry point, a Blueprint call that
-- the hook does see (the jetpack's fix uses the same route). Entry points are
-- from the CL 4994 bytecode; check them after a game update.
-- Hooks only count and remember; spawning happens a tick later, outside them.
-- What flies is that player's battlecry pick (the hat-throwing menu,
-- UI_HatThrowing: selectedHat in their replicated progress, a row of
-- DT_PlayerHats). Known rows come from BATTLECRY_CLASSES (DT_PlayerHats,
-- CL 4994); a new row is tried through its soft class reference, then guessed
-- from the name (hatXyz -> BP_PhysicObject_Hat_Xyz), then the plain cowboy hat.
-- Like the game's own throws they stay on the map (no limit, no timer); at most
-- MAX_PER_TICK of your clicks are sent in one tick.

local M = {}

local PLAYER_CLASS = "/Game/Player/BP_Player.BP_Player_C"
local HOOK_FN = PLAYER_CLASS .. ":ExecuteUbergraph_BP_Player"
local SCROLL_ENTRIES = { [21424] = "down", [21871] = "up" } -- InpActEvt_IA_ScrollDown / _ScrollUp, CL 4994
local ITEMS_CLASS = "/Game/Player/AC_PlayerItems.AC_PlayerItems_C"
local SPAWN_LOCAL_FN = ITEMS_CLASS .. ":F_SpawnItem_Local"
local BATTLECRY_ITEM = "/Game/Items/BP_Item_Battlecry.BP_Item_Battlecry_C"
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

-- A battlecry with a wildcard in [SPAM_BASE, SPAM_BASE + SPAM_SPAN) is a spam
-- throw; the game's own use 0.
local SPAM_BASE, SPAM_SPAN = 1912000000, 1000
local RESTORE_S = 0.3      -- no click for this long: your weapon comes back
local THROW_SPEED = 1024   -- the game's: plus half the thrower's speed
local SPIN_Z = { 1500, 2048 }
local SPIN_XY = 512
local AHEAD = 70           -- the throw starts this far in front of the eyes ...
local DROP = 20            -- ... and this far below them
local LIFT = 0.12          -- a little upward, as from the hand
local EYE_HEIGHT = 64      -- when a remote pawn's BaseEyeHeight can't be read
local MAX_PER_TICK = 8     -- your clicks beyond this in one tick are dropped

local ctx, FFWUi, log
local hooked, hookNextTry = {}, 0
local wheel = nil          -- the newest emote wheel widget
local pending, scheduled = 0, false
local arrivals = {}        -- spam battlecries seen by the hook, thrown next tick
local arrivalsScheduled = false
local counter = 0
local spamActive, lastSpamT = false, 0
local classCache = {}      -- battlecry row -> { cls, source }
local diag = { scrolls = 0, scrollsOpen = 0, polled = 0, sent = 0, sendFails = 0, seen = 0, thrown = 0, mine = 0,
    restores = 0, wheels = 0, lastEntry = nil, source = nil, err = nil }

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

local function isSpam(w)
    return type(w) == "number" and w >= SPAM_BASE and w < SPAM_BASE + SPAM_SPAN
end

local function isBattlecry(item)
    return valid(item) and try(function() return item:GetClass():GetFName():ToString() end) == "BP_Item_Battlecry_C"
end

-- A player's battlecry class: from the table above, else looked up the way
-- BP_Item_Battlecry does, else from the row name, else the plain cowboy hat.
local function battlecryClass(ps, pc)
    local hatName = try(function() return ps.playerProgressReplicated[SELECTED_HAT] end)
    local key = hatName and try(function() return hatName:ToString() end) or "?"
    local hit = classCache[key]
    if hit and valid(hit.cls) then diag.source = hit.source; return hit.cls end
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
        source = key .. " (soft ref)"
        if not valid(cls) then
            cls = try(function() return lib:LoadClassAsset_Blocking(soft) end)
            source = key .. " (soft ref, loaded)"
        end
    end) end
    if not ok then diag.err = "battlecry class: " .. tostring(err) end
    if not valid(cls) and key:match("^hat%w") then
        cls, source = FFWUi.asset(classPath("BP_PhysicObject_Hat_" .. key:sub(4))), key .. " (by name)"
    end
    if not valid(cls) then
        cls, source = FFWUi.asset(DEFAULT_HAT), "default hat (" .. key .. " not found)"
    end
    classCache[key] = { cls = cls, source = source }
    diag.source = source
    return cls
end

local function vec(x, y, z) return { X = x, Y = y, Z = z } end

local function rand(lo, hi) return lo + math.random() * (hi - lo) end

-- Where the throw starts and where it goes: your camera for you; a teammate's
-- eyes and the rotation the game replicates for them (receivedPlayerRotation,
-- what F_SpawnHat reads) for anyone else.
local function aim(pc, owner, mine)
    local at, pitch, yaw
    if mine then
        local cam = pc.PlayerCameraManager
        local loc, rot = cam:GetCameraLocation(), cam:GetCameraRotation()
        at, pitch, yaw = { X = loc.X, Y = loc.Y, Z = loc.Z }, rot.Pitch, rot.Yaw
    else
        local loc = owner:K2_GetActorLocation()
        local eye = try(function() return owner.BaseEyeHeight end) or EYE_HEIGHT
        at = { X = loc.X, Y = loc.Y, Z = loc.Z + eye }
        local rot = try(function()
            local r = owner.receivedPlayerRotation
            return { Pitch = r.Pitch, Yaw = r.Yaw }
        end) or try(function()
            local r = owner:K2_GetActorRotation()
            return { Pitch = 0, Yaw = r.Yaw }
        end)
        pitch, yaw = rot.Pitch, rot.Yaw
    end
    local p, y = math.rad(pitch), math.rad(yaw)
    return at, math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)
end

local function throwOne(pc, owner, mine, cls, gs)
    local at, fx, fy, fz = aim(pc, owner, mine)
    local half = math.rad(rand(0, 360)) / 2
    local tf = {
        Rotation = { X = 0, Y = 0, Z = math.sin(half), W = math.cos(half) },
        Translation = vec(at.X + fx * AHEAD, at.Y + fy * AHEAD, at.Z + fz * AHEAD - DROP),
        Scale3D = vec(1, 1, 1),
    }
    -- The game passes no owner; if this UE4SS will not pass an empty object, the thrower owns it.
    local made = try(function() return gs:BeginDeferredActorSpawnFromClass(pc, cls, tf, 1, nil, 1) end)
    if not valid(made) then made = gs:BeginDeferredActorSpawnFromClass(pc, cls, tf, 1, owner, 1) end
    if not valid(made) then error("spawn gave nothing") end
    local hat = gs:FinishSpawningActor(made, tf, 1)
    if not valid(hat) then hat = made end
    local mesh = hat.StaticMesh
    if not pcall(function() hat:F_StartPhysic(mesh, vec(0, 0, 0), vec(0, 0, 0), 0, nil, 0) end) then
        hat:F_StartPhysic(mesh, vec(0, 0, 0), vec(0, 0, 0), 0, owner, 0)
    end
    local v = owner:GetVelocity()
    local speed = THROW_SPEED + math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) / 2
    local none = FName("None")
    mesh:AddImpulse(vec(fx * speed, fy * speed, (fz + LIFT) * speed), none, true)
    local xy = rand(-SPIN_XY, SPIN_XY)
    mesh:AddAngularImpulseInDegrees(vec(xy, xy, rand(SPIN_Z[1], SPIN_Z[2])), none, true)
    diag.thrown = diag.thrown + 1
end

---------------------------------------------------------------------------
-- Every machine: spam battlecries arriving (yours and everyone else's)
---------------------------------------------------------------------------
local function throwArrivals()
    arrivalsScheduled = false
    local list = arrivals
    arrivals = {}
    local pc = FFWUi.localController()
    local gs = StaticFindObject(GAMEPLAY_STATICS)
    if not (pc and valid(gs)) then return end
    local myPawn = try(function() return pc.Pawn end)
    for _, a in ipairs(list) do
        local ok, err = pcall(function()
            -- The item goes first: its own throw 0.35 s in would double this one.
            if isBattlecry(a.item) then a.item:K2_DestroyActor() end
            if not valid(a.owner) then return end
            local mine = same(a.owner, myPawn)
            local cls = battlecryClass(a.owner.PlayerState, pc)
            if not valid(cls) then error("no battlecry class") end
            throwOne(pc, a.owner, mine, cls, gs)
            if mine then
                diag.mine = diag.mine + 1
                spamActive, lastSpamT = true, FFWUi.now()
            end
        end)
        if not ok then diag.err = "arrival: " .. tostring(err) end
    end
end

-- After F_SpawnItem_Local (self = that player's AC_PlayerItems, which now
-- holds the new item). Return fast: it runs for every item anyone takes out.
local function onSpawnItemLocal(self, class, owner, wildcard)
    local w = wildcard and wildcard:get()
    if not isSpam(w) then return end
    if try(function() return class:get():GetFName():ToString() end) ~= "BP_Item_Battlecry_C" then return end
    local items = self:get()
    diag.seen = diag.seen + 1
    arrivals[#arrivals + 1] = { owner = owner and owner:get() or try(function() return items.owningPlayer end),
        item = try(function() return items.equipedItem end) }
    if not arrivalsScheduled then
        arrivalsScheduled = true
        ExecuteInGameThread(function()
            local ok, err = pcall(throwArrivals)
            if not ok then arrivalsScheduled = false; diag.err = "arrivals: " .. tostring(err) end
        end)
    end
end

---------------------------------------------------------------------------
-- Your clicks: real battlecries, one per click
---------------------------------------------------------------------------
local function send()
    scheduled = false
    local n = math.min(pending, MAX_PER_TICK)
    pending = 0
    if n <= 0 or not ctx.option("hatspam") then return end
    local pc = FFWUi.localController()
    local pawn = pc and try(function() return pc.Pawn end)
    if not (valid(pawn) and FFWUi.inGame(pc)) then return end
    local items = pawn.AC_PlayerItems
    local item = FFWUi.asset(BATTLECRY_ITEM)
    if not (valid(items) and valid(item)) then diag.err = "no AC_PlayerItems or battlecry item class"; return end
    for _ = 1, n do
        counter = (counter + 1) % SPAM_SPAN
        local ok, err = pcall(function() items:F_SpawnItem(item, pawn, true, true, SPAM_BASE + counter) end)
        if ok then diag.sent = diag.sent + 1 else diag.sendFails = diag.sendFails + 1; diag.err = "send: " .. tostring(err); break end
    end
end

local function queue(n)
    pending = pending + n
    if not scheduled then
        scheduled = true
        ExecuteInGameThread(function()
            local ok, err = pcall(send)
            if not ok then scheduled = false; diag.err = "send: " .. tostring(err) end
        end)
    end
end

-- Your weapon back once the clicks stop, as the item would have done. A
-- battlecry still in your hands is a normal one (spam items are removed), and
-- it hands the weapon back itself.
local function restore(pc, t)
    if not spamActive or t - lastSpamT < RESTORE_S then return end
    spamActive = false
    local ok, err = pcall(function()
        local items = pc.Pawn.AC_PlayerItems
        if isBattlecry(try(function() return items.equipedItem end)) then return end
        items:F_LoadPreviousWep()
        diag.restores = diag.restores + 1
    end)
    if not ok then diag.err = "restore: " .. tostring(err) end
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

local HOOKS = {
    { cls = PLAYER_CLASS, fn = HOOK_FN, cb = function(self, entry) return onUbergraph(self, entry) end, mineOnly = true },
    { cls = ITEMS_CLASS, fn = SPAWN_LOCAL_FN, cb = function(self, c, o, w) return onSpawnItemLocal(self, c, o, w) end },
}

-- The scroll hook only matters with the switch on; everyone's throws always show.
local function tryHook(t, wantScroll)
    if t < hookNextTry then return end
    hookNextTry = t + 2
    for i, h in ipairs(HOOKS) do
        if not hooked[i] and (wantScroll or not h.mineOnly) and valid(StaticFindObject(h.cls)) then
            local cb = h.cb
            local ok, err = pcall(RegisterHook, h.fn, function(...)
                local okh, e = pcall(cb, ...)
                if not okh then diag.err = "hook: " .. tostring(e) end
            end)
            hooked[i] = ok
            if ok then log("hat spam: hooked " .. h.fn) else diag.err = "hook: " .. tostring(err) end
        end
    end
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
    if inGame then tryHook(t, ctx.option("hatspam")) end
end

function M.fastTick(pc, t)
    if not FFWUi.inGame(pc) then return end
    restore(pc, t)
    if ctx.option("hatspam") then pollScroll(pc) end
end

function M.reset()
    pending, wheel, arrivals, spamActive = 0, nil, {}, false
    classCache = {}
end

function M.dump()
    log(string.format("  hat spam: on=%s hooked scroll=%s spawn=%s wheels seen=%d wheel open=%s scroll events=%d (last %s) with wheel open=%d polled=%d sent=%d failed=%d spam arrivals=%d thrown=%d (mine %d) weapon restores=%d class=%s last error=%s",
        tostring(ctx.option("hatspam")), tostring(hooked[1] == true), tostring(hooked[2] == true), diag.wheels, tostring(wheelOpen()),
        diag.scrolls, tostring(diag.lastEntry), diag.scrollsOpen, diag.polled, diag.sent, diag.sendFails, diag.seen, diag.thrown, diag.mine,
        diag.restores, tostring(diag.source), tostring(diag.err)))
end

return M
