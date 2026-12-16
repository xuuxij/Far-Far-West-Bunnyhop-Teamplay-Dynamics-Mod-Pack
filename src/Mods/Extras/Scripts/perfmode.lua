-- End-game performance mode: from the moment the extraction train pulls in
-- (when the waves get huge) until the map ends, the game is made lighter on
-- this player's own machine. On by default; switched off in OPTIONS, every
-- change is put back at once.
--   Damage numbers  hidden. The game's own number pool (BP_Pool_Damages) has a
--                   showDamages switch, read from its settings menu at start,
--                   that guards both the number effect and the text; it is set
--                   off and back to what it was afterwards. The damage meter
--                   still counts every hit.
--   Dead bodies     no new ones. The body pool (BP_Pool_Ragdoll) hands out at
--                   most 4 at once and refills one per frame in its own tick;
--                   with that tick stopped and the count at 0 it hands out
--                   none, and the enemy's death code skips the body when it
--                   gets none (it checks). Bodies already down fade as usual.
--   Effects         the engine's effects quality (sg.EffectsQuality) goes to
--                   Low, then back to your own setting. Effects are lowered,
--                   not removed, so enemy attack warnings stay visible.
--   Far animation   its own switch: enemies more than FAR_M from your camera
--                   animate 20 times a second instead of every frame (their
--                   skeleton's tick interval). Close ones are untouched. An
--                   enemy that comes close is set back within about 2 s.
-- "Performance mode always on" (off to start with) runs it from the start of
-- every map, train or not, so it can be tried without waiting for the end.
-- Nothing is sent anywhere: each player's copy does this for their own screen.

local M = {}

local ENEMY_CLASS = "/Game/Enemies/BP_Enemy.BP_Enemy_C"
local LOW_EFFECTS = 0
local FAR_M = 35
local FAR_TICK_S = 0.05     -- 20 animation updates a second
local UNITS_PER_M = 100
local LIST_S = 1            -- the enemy list is fetched again this often
local SWEEP_S = 2           -- every enemy is looked at again within this time

local ctx, FFWUi, log, trainramp
local active = false
local saved = {}            -- what was there before: showDamages, effects
local enemies, idx = {}, 1  -- the current list and where the sweep is in it
local slowed = {}           -- actor address -> { mesh, interval }
local slowedCount = 0
local nextList = 0
local diag = { arrived = false, starts = 0, err = nil, effects = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function gameInstance(pc)
    return try(function() return pc.PlayerState.GameInstance end)
end

local function console(pc, cmd)
    local lib = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return pcall(function() lib:ExecuteConsoleCommand(pc, cmd, pc) end)
end

local function userSettings()
    return try(function() return StaticFindObject("/Script/Engine.Default__GameUserSettings"):GetGameUserSettings() end)
end

---------------------------------------------------------------------------
-- The pieces
---------------------------------------------------------------------------
-- Enforced on every slow tick while active: a pool made later (a new map
-- part, a rebuilt pool) gets the same treatment.
local function holdPools(pc)
    local gi = gameInstance(pc)
    if not valid(gi) then return end
    local dmg = try(function() return gi.refPoolDamages end)
    if valid(dmg) then
        if saved.showDamages == nil then saved.showDamages = try(function() return dmg.showDamages end) end
        if try(function() return dmg.showDamages end) ~= false then pcall(function() dmg.showDamages = false end) end
    end
    local rag = try(function() return gi.refPoolRagdolls end)
    if valid(rag) then
        pcall(function()
            if rag:IsActorTickEnabled() then rag:SetActorTickEnabled(false) end
            if rag.amountAvailableRagdollsRuntime ~= 0 then rag.amountAvailableRagdollsRuntime = 0 end
        end)
    end
end

local function releasePools(pc)
    local gi = gameInstance(pc)
    if not valid(gi) then return end
    local dmg = try(function() return gi.refPoolDamages end)
    if valid(dmg) and saved.showDamages ~= nil then pcall(function() dmg.showDamages = saved.showDamages end) end
    local rag = try(function() return gi.refPoolRagdolls end)
    if valid(rag) then pcall(function() rag:SetActorTickEnabled(true) end) end
end

local function lowerEffects(pc)
    local gus = userSettings()
    saved.effects = try(function() return gus:GetVisualEffectQuality() end)
    if type(saved.effects) ~= "number" then saved.effects = nil return end
    if console(pc, "sg.EffectsQuality " .. LOW_EFFECTS) then diag.effects = LOW_EFFECTS end
end

local function restoreEffects(pc)
    if saved.effects == nil then return end
    if console(pc, "sg.EffectsQuality " .. saved.effects) then diag.effects = saved.effects end
    saved.effects = nil
end

local function unslowAll()
    for addr, s in pairs(slowed) do
        if valid(s.mesh) then pcall(function() s.mesh:SetComponentTickInterval(s.interval) end) end
        slowed[addr] = nil
    end
    slowedCount = 0
end

---------------------------------------------------------------------------
-- On and off
---------------------------------------------------------------------------
local function start(pc)
    active = true
    diag.starts = diag.starts + 1
    saved = {}
    holdPools(pc)
    lowerEffects(pc)
    log("performance mode: on (" .. (ctx.option("perfalways") and "always on" or "the train is in") .. ")")
end

local function stop(pc)
    active = false
    if pc then
        releasePools(pc)
        restoreEffects(pc)
    end
    unslowAll()
    enemies, idx = {}, 1
    log("performance mode: off")
end

---------------------------------------------------------------------------
-- Far animation: a few enemies per frame, so the sweep costs next to nothing
---------------------------------------------------------------------------
local function fetchEnemies(pc)
    local cls = StaticFindObject(ENEMY_CLASS)
    if not valid(cls) then return end
    local out = {}
    StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetAllActorsOfClass(pc, cls, out)
    local list = {}
    for _, e in ipairs(out) do
        local a = try(function() return e:get() end)
        if a then list[#list + 1] = a end
    end
    enemies, idx = list, 1
end

local function sweep(pc, want)
    local n = #enemies
    if n == 0 then return end
    local cam = try(function() return pc.PlayerCameraManager:GetCameraLocation() end)
    if not cam then return end
    local far2 = (FAR_M * UNITS_PER_M) ^ 2
    local per = math.max(4, math.ceil(n / (SWEEP_S / 0.016)))
    for _ = 1, math.min(per, n) do
        if idx > n then idx = 1 end
        local a = enemies[idx]
        idx = idx + 1
        if valid(a) then
            local addr = a:GetAddress()
            local l = try(function() return a:K2_GetActorLocation() end)
            local far = false
            if want and l then
                local dx, dy, dz = l.X - cam.X, l.Y - cam.Y, l.Z - cam.Z
                far = dx * dx + dy * dy + dz * dz > far2
            end
            local s = slowed[addr]
            if far and not s then
                local mesh = try(function() return a.Mesh end)
                if valid(mesh) then
                    local was = try(function() return mesh:GetComponentTickInterval() end) or 0
                    if pcall(function() mesh:SetComponentTickInterval(FAR_TICK_S) end) then
                        slowed[addr] = { mesh = mesh, interval = was }
                        slowedCount = slowedCount + 1
                    end
                end
            elseif not far and s then
                if valid(s.mesh) then pcall(function() s.mesh:SetComponentTickInterval(s.interval) end) end
                slowed[addr] = nil
                slowedCount = slowedCount - 1
            end
        end
    end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.init(c, ramp)
    ctx, FFWUi, log, trainramp = c, c.FFWUi, c.log, ramp
end

function M.tick(pc, t, inGame)
    if not inGame then return end
    local on = ctx.option("perfmode")
    local always = ctx.option("perfalways")
    if on and not always and not diag.arrived then diag.arrived = trainramp.trainArrived(pc) == true end
    local want = on and (always or diag.arrived)
    if want and not active then
        local ok, err = pcall(start, pc)
        if not ok then diag.err = "start: " .. tostring(err) end
    elseif not want and active then
        local ok, err = pcall(stop, pc)
        if not ok then diag.err = "stop: " .. tostring(err) end
    elseif active then
        local ok, err = pcall(holdPools, pc)
        if not ok then diag.err = "pools: " .. tostring(err) end
    end
end

function M.fastTick(pc, t)
    if not active then return end
    local want = ctx.option("perfanim")
    if not want and slowedCount == 0 then return end
    local ok, err = pcall(function()
        if t >= nextList then
            nextList = t + LIST_S
            fetchEnemies(pc)
        end
        sweep(pc, want)
    end)
    if not ok then diag.err = "animation: " .. tostring(err) end
end

-- A switch moved in OPTIONS (game thread): the next tick follows it.
function M.changed(pc)
    local want = ctx.option("perfmode") and (ctx.option("perfalways") or diag.arrived)
    if not want and active then pcall(stop, pc) end
    if not ctx.option("perfanim") then unslowAll() end
end

-- The map went away: its pools and enemies with it. The effects level is the
-- engine's own and outlives the map, so it goes back now.
function M.reset()
    if active then
        pcall(restoreEffects, FFWUi.localController())
        active = false
        log("performance mode: off (map ended)")
    end
    saved, slowed, slowedCount, enemies, idx, nextList = {}, {}, 0, {}, 1, 0
    diag.arrived = false
end

function M.dump()
    log(string.format("  performance mode: on=%s always=%s far animation=%s train in=%s active=%s times on=%d effects level set=%s saved=%s enemies=%d slowed=%d last error=%s",
        tostring(ctx.option("perfmode")), tostring(ctx.option("perfalways")), tostring(ctx.option("perfanim")), tostring(diag.arrived), tostring(active), diag.starts,
        tostring(diag.effects), tostring(saved.effects), #enemies, slowedCount, tostring(diag.err)))
end

return M
