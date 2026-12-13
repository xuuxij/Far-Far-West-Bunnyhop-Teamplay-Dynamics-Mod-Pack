-- Jetpack keeps speed: flying the jetpack no longer drags a fast player back
-- down to the jetpack's own speed, however long you fly.
-- On every frame it flies, BP_Item_Jetpack_C's tick sets the player's velocity
-- with LaunchCharacter(F_ApplyMomentumTransition(VInterpTo(velocity, target,
-- delta, 8)), override XY and Z). The target is 1024 along the camera's
-- heading (flattened unless you look up) plus lift. Since CL 4785 the game
-- softens that itself: F_ApplyMomentumTransition eases the launch from the
-- velocity the flight started with (startVelocity) to the VInterpTo result
-- over currentTransitionDuration (transitionDuration x speed / 1422.22, at
-- least x1), so a fast player keeps speed for a second or two, then drops to
-- 1024 anyway.
-- A hook that runs after that tick (UE4SS runs Blueprint hooks after the
-- function) changes the launch the tick just asked for
-- (CharacterMovement.PendingLaunchVelocity): it adds speed toward where you
-- look until your horizontal speed is the held speed again.
-- Which hook: since CL 4785 a hook on ReceiveTick never fires. UE4SS sees
-- Blueprint code only through ProcessLocalScriptFunction, and in this build
-- the copy of it that runs events the engine calls itself (the tick, through
-- ProcessEvent and ProcessInternal) is inlined, so only Blueprint-to-Blueprint
-- calls reach the hook. ReceiveTick does nothing but call
-- ExecuteUbergraph_BP_Item_Jetpack (a Blueprint call), so the hook is on that
-- (checked in game 2026-12-13: ReceiveTick 0 calls, the ubergraph about 72 a
-- second for the tick alone). The ubergraph also runs the jetpack's other
-- events (the fuel timeline every frame, start, stop ...); a second call in
-- the same frame finds the launch already topped up and changes nothing, and
-- the loss check runs at most once per frame. ReceiveTick is still hooked
-- too, in case a later UE4SS sees it again.
-- 1.12.0 had only the ReceiveTick hook, so it never ran on CL 4785 and up:
-- the game's own momentum transition was all there was.
--   - The held speed is your speed when the flight started. It never rises,
--     so this never adds speed, and it is only above the jetpack's own 1024
--     that anything happens, so normal flying is unchanged.
--   - It only drops when you really lose speed faster than LOSS_RATE: a
--     crash, a scrape along the ground, or a hard turn. Before 1.12 it
--     followed every small loss down (the speed toward where you look, as
--     it was last frame), so the game's drag and the momentum transition
--     still wore it down to 1024 after a couple of seconds.
--   - Only while you fly within 60 degrees of where you look: steering with
--     the camera carves the turn at full speed; a harder turn gets the game's
--     own drag and costs speed.
-- The take-off boost and teammates' jetpacks are left alone. The dive needs no
-- care: it turns the jetpack off (and its tick with it) before it launches you.
-- (hasJustStartedDive is no dive: the game sets it for the first 0.2 s of every
-- flight, to hold the dive back until then.)

local M = {}

local CLASS = "/Game/Items/BP_Item_Jetpack.BP_Item_Jetpack_C"
local HOOK_FNS = { CLASS .. ":ExecuteUbergraph_BP_Item_Jetpack", CLASS .. ":ReceiveTick" }
local CRUISE = 1024       -- the jetpack's own speed (a constant in its tick)
local NEW_FLIGHT_S = 0.3  -- no flight frame for this long: the next one starts a new flight
local SUPPORT_COS = 0.5   -- the speed is held while you fly within 60 degrees of where you look
local LOSS_RATE = 2       -- per second: losing speed faster than this (a crash, the ground, a hard turn) lowers the held speed
local SAME_FRAME_S = 0.003 -- calls closer than this are the same frame: no second loss check (os.clock is 1 ms here)

local ctx, FFWUi, log
local hooked, hookNextTry = {}, 0
local lastFlightT, lastCheckT, held = -1e9, -1e9, 0
local diag = { calls = 0, frames = 0, flights = 0, kept = 0, writeFails = 0, lastEntry = 0, lastKeep = 0, lost = 0, err = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

-- One flight frame, plain numbers only (the dev harness drives it with a
-- simulated flight). t: seconds; (vx, vy) the horizontal velocity now;
-- (px, py) the launch the game just asked for; (dx, dy) where you look,
-- flattened and of length 1, or nil. Returns the launch to use instead, or nil.
local function adjust(t, vx, vy, px, py, dx, dy)
    local speed = math.sqrt(vx * vx + vy * vy)
    if t - lastFlightT > NEW_FLIGHT_S then
        held = speed
        lastCheckT = t
        diag.flights, diag.lastEntry = diag.flights + 1, held
    elseif t - lastCheckT >= SAME_FRAME_S then
        local dt = math.min(0.1, t - lastCheckT)
        if speed < held * math.exp(-LOSS_RATE * dt) then -- a crash, the ground, a hard turn: that speed is gone
            held = speed
            diag.lost = diag.lost + 1
        end
        lastCheckT = t
    end
    lastFlightT = t
    if held <= CRUISE or not dx then return nil end
    local launch = math.sqrt(px * px + py * py)
    if launch >= held then return nil end
    local along = px * dx + py * dy
    if along <= SUPPORT_COS * launch then return nil end -- turning hard: the game's own drag
    -- Add a along (dx, dy) so that |launch + a (dx, dy)| = held.
    local a = -along + math.sqrt(along * along - launch * launch + held * held)
    return px + dx * a, py + dy * a
end
M._adjust = adjust
function M._held() return held end

local function onFlightTick(self)
    diag.calls = diag.calls + 1
    if not ctx.option("jetkeep") then return end
    local item = self:get()
    if item.isJetpacking ~= true or item.isUsingInitialBoost == true then return end
    local pc = FFWUi.localController()
    if not pc then return end
    local pawn, mine = item.owningPlayer, try(function() return pc.Pawn end)
    if not (valid(pawn) and valid(mine)) or pawn:GetAddress() ~= mine:GetAddress() then return end
    local cmc = pawn.CharacterMovement
    local v, p = cmc.Velocity, cmc.PendingLaunchVelocity
    local px, py = p.X, p.Y
    if px == 0 and py == 0 and p.Z == 0 then return end -- the tick launched nothing this frame
    diag.frames = diag.frames + 1
    local f = pc.PlayerCameraManager:GetActorForwardVector()
    local fl = math.sqrt(f.X * f.X + f.Y * f.Y)
    local dx, dy = nil, nil
    if fl >= 0.01 then dx, dy = f.X / fl, f.Y / fl end -- looking straight up or down: no heading
    local nx, ny = adjust(FFWUi.now(), v.X, v.Y, px, py, dx, dy)
    if not nx then return end
    if ctx.setXY(cmc, "PendingLaunchVelocity", nx, ny) then
        diag.kept, diag.lastKeep = diag.kept + 1, held
    else
        diag.writeFails = diag.writeFails + 1
    end
end

-- The jetpack's class loads with the first jetpack; tried every 2 s until then.
local function tryHook(t)
    if hooked[1] or t < hookNextTry then return end
    hookNextTry = t + 2
    for i, fn in ipairs(HOOK_FNS) do
        if not hooked[i] and valid(StaticFindObject(fn)) then
            local ok, err = pcall(function()
                RegisterHook(fn, function(self)
                    local okh, e = pcall(onFlightTick, self)
                    if not okh then diag.err = "flight: " .. tostring(e) end
                end)
            end)
            hooked[i] = ok
            if ok then log("jetpack: hooked " .. fn) else diag.err = "hook: " .. tostring(err) end
        end
    end
end

function M.init(c)
    ctx, FFWUi, log = c, c.FFWUi, c.log
end

function M.tick(pc, t, inGame)
    if inGame and ctx.option("jetkeep") then tryHook(t) end
end

function M.dump()
    log(string.format("  jetpack keeps speed: on=%s hooked ubergraph=%s tick=%s hook calls=%d flight frames=%d flights=%d kept=%d real losses=%d writes failed=%d last start speed=%.0f last kept=%.0f held now=%.0f last error=%s",
        tostring(ctx.option("jetkeep")), tostring(hooked[1] == true), tostring(hooked[2] == true), diag.calls, diag.frames, diag.flights, diag.kept, diag.lost, diag.writeFails,
        diag.lastEntry, diag.lastKeep, held, tostring(diag.err)))
end

return M
