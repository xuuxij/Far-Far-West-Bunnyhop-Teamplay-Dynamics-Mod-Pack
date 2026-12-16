-- Rockets on the map: on the big map every player's arrow becomes the same
-- little rocket the teammate rockets use (teamarrows.lua), in that player's
-- own colour, nose pointing the way they face.
-- The map (UI_Map) makes one UI_Map_Player per player: an arrow (Image) over
-- a glow (Image_108) in Overlay_0, and turns the whole widget with the
-- player's facing. Its Construct tints your own marker orange and fades
-- everyone else's to half. Here the arrow is hidden, a rocket is added to the
-- same overlay (so it moves and turns with the marker), and the tint and fade
-- are taken off so the colours show; your own marker keeps the game's larger
-- glow behind it. Switched off in OPTIONS, the game's arrows come back.
-- Your own screen only.

local M = {}

local MARKER_CLASS = "/Game/Interfaces/Map/UI_Map_Player.UI_Map_Player_C"
local GAMEPLAY_LIB = "/Game/Gamework/BPFL_Gameplay.Default__BPFL_Gameplay_C"
local CHECK_MS = 250
local COLOR_S = 2
-- The rocket is drawn pointing right. The game's arrow art points down and the
-- map turns the marker by the player's yaw + 180 (checked in game, CL 4994).
local ANGLE = 90
local LENGTH = 1.6            -- rocket length / the marker box's width
local DEFAULT_BOX = 32        -- when the marker's size can't be read
local VIS_SHOWN, VIS_HIDDEN, VIS_NO_HIT, VIS_COLLAPSED = 0, 2, 3, 1
local WHITE = { R = 1, G = 1, B = 1, A = 1 }
local GAME_OWN_TINT = { R = 1, G = 0.496933, B = 0, A = 1 } -- what the game gives your own marker

local ctx, FFWUi, log, teamarrows
local serial = 0
local diag = { markers = 0, rockets = 0, err = nil, box = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function colorOf(pc, ps)
    return try(function()
        local lib = StaticFindObject(GAMEPLAY_LIB)
        if not valid(lib) or not valid(ps) then return nil end
        local out = {}
        lib:F_GetPlayerColor(ps, pc, out)
        if type(out.R) ~= "number" then return nil end
        return { R = out.R, G = out.G, B = out.B, A = 1 }
    end) or WHITE
end

local function isMine(pc, w)
    local ps = try(function() return w.playerState end)
    local mine = try(function() return pc.PlayerState end)
    return valid(ps) and valid(mine) and ps:GetAddress() == mine:GetAddress()
end

-- The marker's box size (its SizeBox), so the rocket fits whatever the map uses.
local function boxSize(w)
    local n = try(function()
        local sb = w.Image:GetParent():GetParent() -- Image -> Overlay_0 -> SizeBox
        return sb.WidthOverride
    end)
    if type(n) == "number" and n > 4 then return n end
    return DEFAULT_BOX
end

local function build(st, pc)
    local w = st.widget
    -- Overlay_0 is not a variable of the widget: reach it through the arrow.
    local overlay = try(function() return w.Image:GetParent() end)
    if not valid(overlay) then return false end
    serial = serial + 1
    local canvas = StaticConstructObject(StaticFindObject("/Script/UMG.CanvasPanel"), w.WidgetTree, FName("FFWMapRocket" .. serial))
    local slot = overlay:AddChildToOverlay(canvas)
    pcall(function()
        slot:SetHorizontalAlignment(2) -- centre: the canvas is a point in the marker's middle
        slot:SetVerticalAlignment(2)
    end)
    canvas:SetVisibility(VIS_NO_HIT)
    local p = FFWUi.wrapCanvas(w.WidgetTree, canvas, "FFWMapRocket")
    local rk = teamarrows.buildRocket(p, -teamarrows.ROCKET_W / 2, -teamarrows.ROCKET_H / 2)
    FFWUi.setPivot(rk.group, 0.5, 0.5)
    FFWUi.setAngle(rk.group, ANGLE)
    local box = boxSize(w)
    diag.box = box
    local sc = box * LENGTH / teamarrows.ROCKET_W
    rk.group.widget:SetRenderScale({ X = sc, Y = sc })
    st.canvas, st.rocket = { widget = canvas }, rk
    diag.rockets = diag.rockets + 1
    return true
end

local function setOn(st, pc, on)
    local w = st.widget
    if st.on == on then return end
    local mine = isMine(pc, w)
    pcall(function() w.Image:SetVisibility(on and VIS_HIDDEN or VIS_SHOWN) end)
    if st.canvas then FFWUi.setShown(st.canvas, on) end
    pcall(function()
        if on then
            w:SetColorAndOpacity(WHITE)
            w:SetRenderOpacity(1)
        elseif mine then
            w:SetColorAndOpacity(GAME_OWN_TINT)
        else
            w:SetRenderOpacity(0.5)
        end
    end)
    st.on = on
end

local function update(st, pc, t)
    local want = ctx.option("maprockets")
    if want and not st.rocket then
        if not build(st, pc) then return end
    end
    if not st.rocket then return end
    setOn(st, pc, want)
    if want and t >= (st.colorAt or 0) then
        st.colorAt = t + COLOR_S
        teamarrows.tintRocket(st.rocket, colorOf(pc, try(function() return st.widget.playerState end)))
    end
end

local function watch(w)
    if not valid(w) or w:GetFName():ToString():find("^Default__") then return end
    local st = { widget = w }
    diag.markers = diag.markers + 1
    local function step()
        if not valid(w) then return end
        local pc = FFWUi.localController()
        if pc then
            local ok, err = pcall(update, st, pc, FFWUi.now())
            if not ok then diag.err = tostring(err) end
        end
        ExecuteInGameThreadWithDelay(CHECK_MS, step)
    end
    step()
end

function M.init(c, arrows)
    ctx, FFWUi, log, teamarrows = c, c.FFWUi, c.log, arrows
    local ok, err = pcall(NotifyOnNewObject, MARKER_CLASS, function(obj)
        ExecuteInGameThreadWithDelay(100, function() pcall(watch, obj) end)
    end)
    if not ok then log("map rockets: could not watch for the map: " .. tostring(err)) end
end

-- Dev: put a rocket on a marker made by hand.
M._watch = watch

function M.dump()
    log(string.format("  map rockets: on=%s markers seen=%d rockets made=%d marker box=%s last error=%s",
        tostring(ctx.option("maprockets")), diag.markers, diag.rockets, tostring(diag.box), tostring(diag.err)))
end

return M
