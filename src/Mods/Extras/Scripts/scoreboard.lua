-- Leaderboard: a live panel with every player's kills and the team's records
-- on this map: highest DPS, fastest movement, biggest single hit and most
-- shots per second, each with who holds it.
-- Where the numbers come from:
--   Kills, damage, shots  the game's own per-player run stats
--                         (FS_PlayerRuntimeLeaderboard, what its end-of-mission
--                         screen shows). Each player's copy lives on their own
--                         machine; the game sends it to the server, which shares
--                         it with everyone, through the player state's
--                         F_SendLocalLeaderboardToServer (the server only stores
--                         it). The game does that at the end; this mod does it
--                         every SEND_S, so everybody's numbers are live.
--   Highest DPS           best WINDOW_S average of a player's damage total.
--   Most shots / s        best WINDOW_S average of their shot count.
--   Fastest movement      each player's over-the-ground speed, read on this
--                         machine from their character (the speedometer's way,
--                         smoothed the same), best seen on this map.
--   Biggest hit           your own: every damage number the game shows you
--                         (BP_Pool_Damages F_ShowDamages, as the damage meter).
--                         Nothing in the game carries another player's biggest
--                         hit, so a new record goes out as a team chat line,
--                         "BIGGEST HIT 12,345": only when it beats the team's
--                         best by RECORD_MARGIN, at most once every POST_GAP_S.
-- The panel is shown or hidden from the OPTIONS list; F9 moves it, and each
-- row can be ticked off there.

local M = {}

local UEHelpers = require("UEHelpers")

local SHOW_DAMAGES_ASSET = "/Game/Interfaces/3dProxies/BP_Pool_Damages.BP_Pool_Damages"
local SHOW_DAMAGES_FN = SHOW_DAMAGES_ASSET .. "_C:F_ShowDamages"
local GAMEPLAY_LIB = "/Game/Gamework/BPFL_Gameplay.Default__BPFL_Gameplay_C"
local LB = {
    kills = "enemies_2_9973937A40A8847C477EFABB3A8ED2FB",
    shots = "shots_10_C6AE8BC44D8C7912EAC7E699B1AF3667",
    itemDamages = "itemDamages_37_459AA0EF4C7AEA0A0B4EEA816F22EDCB",
}
local CHAT = {
    name = "playerName_12_F312750C4535B7687009F18A1D6070C0",
    text = "text_5_B3D2581E44A0B1B9B8DDEA8054C14F28",
    color = "color_10_FA4504B645E6947C5B39F59CAD18D9FE",
    ps = "playerState_15_953D6504499D70822566D9A138F9A95A",
}
local HIT_PREFIX = "BIGGEST HIT "

local SEND_S = 1            -- your stats go to the server this often
local READ_S = 0.25         -- everybody's stats are read this often
local SPEED_S = 0.016       -- speeds are read every frame
local WINDOW_S = 5          -- DPS and shots per second are averaged over this
local RECORD_MARGIN = 1.10  -- a new biggest hit is posted when 10% over the team's best
local POST_GAP_S = 30
local QUIET_START_S = 60    -- no record goes out in a map's first minute (everyone's first hits)
local MAX_SPEED = 20000     -- anything faster is a teleport

local WIDTH, PAD, PITCH, TOP, EDIT_DX = 320, 14, 22, 32, 24
local NAME_X, NAME_W = 112, 118
local MAX_ROWS = 8 + 1 + 4

local ctx, FFWUi, C, log
local overlay
local players = {}          -- player state address -> entry
local mine = { maxHit = 0, posted = 0, postedAt = -1e9 }
local teamHit = 0           -- best hit anyone has posted to chat (yours included)
local chat = { count = nil, last = nil }
local nextSend, nextRead, nextSpeed = 0, 0, 0
local mapStart = nil
local hooked = false
local diag = { sends = 0, posts = 0, heard = 0, err = nil, sendErr = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function str(v)
    return try(function() return v:ToString() end) or tostring(v)
end

local function thousands(n)
    local s = string.format("%d", math.floor(n + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

---------------------------------------------------------------------------
-- Your own biggest hit
---------------------------------------------------------------------------
local function tryHook()
    if hooked then return end
    local fn = StaticFindObject(SHOW_DAMAGES_FN)
    if not valid(fn) then
        pcall(function() LoadAsset(SHOW_DAMAGES_ASSET) end)
        fn = StaticFindObject(SHOW_DAMAGES_FN)
    end
    if not valid(fn) then return end
    local ok, err = pcall(function()
        RegisterHook(SHOW_DAMAGES_FN, function(self, location, color, damages)
            local okv, v = pcall(function() return damages:get() end)
            if okv and type(v) == "number" and v > mine.maxHit then mine.maxHit = v end
        end)
    end)
    if ok then hooked = true else diag.err = "hook: " .. tostring(err) end
end

---------------------------------------------------------------------------
-- Everybody's numbers
---------------------------------------------------------------------------
local function colorOf(pc, ps)
    local c = try(function()
        local out = {}
        StaticFindObject(GAMEPLAY_LIB):F_GetPlayerColor(ps, pc, out)
        if type(out.R) ~= "number" then return nil end
        return out
    end)
    if not c then return C.text end
    -- Linear colours: the strongest channel to 1, so the name reads clearly.
    local m = math.max(c.R, c.G, c.B)
    if m < 0.01 then return C.text end
    return { R = c.R / m, G = c.G / m, B = c.B / m, A = 1 }
end

local function entryFor(pc, ps)
    local addr = ps:GetAddress()
    local e = players[addr]
    if not e then
        e = { ps = ps, dmg = {}, shots = {}, peakDps = 0, peakShots = 0, speed = 0, top = 0, maxHit = 0, kills = 0 }
        players[addr] = e
    end
    return e
end

-- Keeps samples of a counter and returns its best WINDOW_S rate so far.
local function rate(samples, t, v, peak)
    local last = samples[#samples]
    if last and v < last.v then -- the game reset the counter
        for i = #samples, 1, -1 do samples[i] = nil end
    end
    samples[#samples + 1] = { t = t, v = v }
    while #samples > 2 and samples[2].t <= t - WINDOW_S do table.remove(samples, 1) end
    local first = samples[1]
    local span = t - first.t
    if span >= WINDOW_S * 0.8 then
        local r = (v - first.v) / span
        if r > peak then peak = r end
    end
    return peak
end

local function readStats(pc, t)
    local me = try(function() return pc.PlayerState end)
    local arr = try(function() return pc:GetWorld().GameState.PlayerArray end)
    if not arr then return end
    local seen = {}
    for i = 1, #arr do
        local ps = arr[i]
        if valid(ps) then
            local e = entryFor(pc, ps)
            seen[ps:GetAddress()] = true
            local isMe = valid(me) and ps:GetAddress() == me:GetAddress()
            e.isMe = isMe
            e.name = str(try(function() return ps:GetPlayerName() end) or "?")
            if not e.colorAt or t >= e.colorAt then
                e.color, e.colorAt = colorOf(pc, ps), t + 2
            end
            local lb = try(function() return isMe and ps.playerRuntimeLeaderboardLocal or ps.playerRuntimeLeaderboardReplicated end)
            if lb then
                local kills = try(function() return lb[LB.kills] end)
                local shots = try(function() return lb[LB.shots] end)
                local dmg = 0
                pcall(function() lb[LB.itemDamages]:ForEach(function(_, v) dmg = dmg + (tonumber(v:get()) or 0) end) end)
                if type(kills) == "number" then e.kills = kills end
                e.peakDps = rate(e.dmg, t, dmg, e.peakDps)
                if type(shots) == "number" then e.peakShots = rate(e.shots, t, shots, e.peakShots) end
            end
            if isMe then e.maxHit = math.max(e.maxHit, mine.maxHit) end
        end
    end
    for addr in pairs(players) do
        if not seen[addr] then players[addr] = nil end
    end
end

local function readSpeeds()
    for _, e in pairs(players) do
        local v = try(function()
            local vel = e.ps:GetPawn():GetVelocity()
            return math.sqrt(vel.X * vel.X + vel.Y * vel.Y)
        end)
        if type(v) == "number" and v < MAX_SPEED then
            e.speed = e.speed + (v - e.speed) * 0.35
            if e.speed > e.top then e.top = e.speed end
        end
    end
end

local function sendMine(pc)
    local ok, err = pcall(function()
        local ps = pc.PlayerState
        ps:F_SendLocalLeaderboardToServer(ps.playerRuntimeLeaderboardLocal)
    end)
    if ok then diag.sends = diag.sends + 1 else diag.sendErr = tostring(err) end
end

---------------------------------------------------------------------------
-- Biggest-hit records through the team chat
---------------------------------------------------------------------------
local function postRecord(pc, t)
    if mine.maxHit <= 0 or t - mine.postedAt < POST_GAP_S then return end
    if not mapStart or t - mapStart < QUIET_START_S then return end
    if mine.maxHit < math.max(teamHit, mine.posted) * RECORD_MARGIN then return end
    local ok, err = pcall(function()
        local ps = pc.PlayerState
        ps:F_AddMessageToChat_Server({
            [CHAT.name] = str(ps:GetPlayerName()),
            [CHAT.text] = FText(HIT_PREFIX .. thousands(mine.maxHit)),
            [CHAT.color] = C.gold,
            [CHAT.ps] = ps,
        })
    end)
    if ok then
        mine.posted, mine.postedAt = mine.maxHit, t
        teamHit = math.max(teamHit, mine.maxHit)
        diag.posts = diag.posts + 1
    else
        diag.err = "chat send: " .. tostring(err)
    end
end

local function readChat(pc)
    local ok, err = pcall(function()
        local arr = UEHelpers.GetGameInstance().chatMessages
        local n = #arr
        local lastText = (n > 0) and str(arr[n][CHAT.text]) or nil
        if chat.count == nil then -- first look: nothing here is news
            chat.count, chat.last = n, lastText
            return
        end
        local from = chat.count + 1
        if n < chat.count or (n == chat.count and lastText ~= chat.last) then from = n end -- list was trimmed
        chat.count, chat.last = n, lastText
        local me = pc.PlayerState:GetAddress()
        for i = math.max(1, from), n do
            local m = arr[i]
            local sender = try(function() return m[CHAT.ps] end)
            local num = str(m[CHAT.text]):match("^" .. HIT_PREFIX .. "([%d,]+)$")
            local v = num and tonumber((num:gsub(",", "")))
            if v and valid(sender) and sender:GetAddress() ~= me then
                local e = entryFor(pc, sender)
                if v > e.maxHit then e.maxHit = v end
                if v > teamHit then teamHit = v end
                diag.heard = diag.heard + 1
            end
        end
    end)
    if not ok then diag.err = "chat read: " .. tostring(err) end
end

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------
local RECORDS = {
    { key = "dps", label = "Highest DPS", field = "peakDps", fmt = function(v) return thousands(v) end },
    { key = "speed", label = "Fastest", field = "top", fmt = function(v) return thousands(v) end },
    { key = "hit", label = "Biggest hit", field = "maxHit", fmt = function(v) return thousands(v) end },
    { key = "shots", label = "Shots / sec", field = "peakShots", fmt = function(v) return string.format("%.1f", v) end },
}

local function short(name)
    if #name > 14 then return name:sub(1, 13) .. "." end
    return name
end

function M.rows()
    local rows = {}
    local list = {}
    for _, e in pairs(players) do list[#list + 1] = e end
    table.sort(list, function(a, b)
        if a.kills ~= b.kills then return a.kills > b.kills end
        return (a.name or "") < (b.name or "")
    end)
    for _, e in ipairs(list) do
        rows[#rows + 1] = { section = "kills", label = short(e.name or "?"), labelColor = e.color or C.text,
            value = thousands(e.kills), color = C.text }
    end
    for _, r in ipairs(RECORDS) do
        local best = nil
        for _, e in ipairs(list) do
            if (e[r.field] or 0) > 0 and (not best or e[r.field] > best[r.field]) then best = e end
        end
        rows[#rows + 1] = { key = r.key, label = r.label, labelColor = C.soft,
            name = best and short(best.name or "?") or "-", nameColor = best and best.color or C.dim,
            value = best and r.fmt(best[r.field]) or "", color = C.gold }
    end
    return rows
end

local function sampleRows()
    local function p(n, c, k) return { section = "kills", label = n, labelColor = c, value = k, color = C.text } end
    local function rec(key, label, n, c, v) return { key = key, label = label, labelColor = C.soft, name = n, nameColor = c, value = v, color = C.gold } end
    local lime, blue = { R = 0.43, G = 1, B = 0, A = 1 }, { R = 0.2, G = 0.5, B = 1, A = 1 }
    return {
        p("Sveney", lime, "1,204"), p("Friend", blue, "988"),
        rec("dps", "Highest DPS", "Sveney", lime, "3,450"), rec("speed", "Fastest", "Friend", blue, "1,540"),
        rec("hit", "Biggest hit", "Friend", blue, "12,345"), rec("shots", "Shots / sec", "Sveney", lime, "17.3"),
    }
end

local function buildUi(p)
    local u = { panel = p, rows = {}, checks = {}, dx = 0 }
    u.bd = p:backdrop(WIDTH, TOP + PITCH + 8, 0.65, 0.35)
    FFWUi.setText(p:text(PAD, 8, 18, C.gold), "LEADERBOARD")
    u.killsHead = p:text(0, 10, 14, C.dim, { width = WIDTH - PAD, justify = 2, height = 18 })
    FFWUi.setText(u.killsHead, "KILLS")
    local inner = WIDTH - PAD * 2
    for i = 1, MAX_ROWS do
        local g = p:group(PAD, TOP + (i - 1) * PITCH)
        u.rows[i] = {
            group = g,
            label = g:text(0, 0, 17, C.soft, { width = inner, justify = 0, height = PITCH }),
            name = g:text(NAME_X, 0, 17, C.text, { width = NAME_W, justify = 0, height = PITCH }),
            value = g:text(0, 0, 17, C.text, { width = inner, justify = 2, height = PITCH }),
        }
    end
    return u
end

local function render(ui, rows)
    local editing = overlay:editing()
    local dx = editing and EDIT_DX or 0
    if ui.dx ~= dx then
        ui.dx = dx
        for i, w in ipairs(ui.rows) do ui.panel:move(w.group.slot, PAD + dx, TOP + (i - 1) * PITCH) end
    end
    local list = {}
    for _, r in ipairs(rows) do
        local key = r.key or ("section:" .. r.section)
        local on = overlay:itemShown(key, true)
        if on or editing then list[#list + 1] = { row = r, on = on, key = key } end
    end
    local n = math.min(#list, MAX_ROWS)
    local zones, boxedKills = {}, false
    for i = 1, MAX_ROWS do
        local w, e = ui.rows[i], list[i]
        local cb = ui.checks[i]
        if i > n then
            FFWUi.setShown(w.group, false)
            if cb then FFWUi.setShown(cb, false) end
        else
            local r = e.row
            FFWUi.setShown(w.group, true)
            FFWUi.setDim(w.group, not e.on)
            FFWUi.setText(w.label, r.label)
            FFWUi.setTextColor(w.label, r.labelColor or C.soft)
            FFWUi.setText(w.name, r.name or "")
            FFWUi.setTextColor(w.name, r.nameColor or C.text)
            FFWUi.setText(w.value, r.value)
            FFWUi.setTextColor(w.value, r.color or C.text)
            -- One tick box for all the player rows (on the first), one per record.
            local boxed = editing and (r.key ~= nil or not boxedKills)
            if r.key == nil and boxed then boxedKills = true end
            if boxed and not cb then
                cb = ui.panel:checkbox(PAD, TOP + (i - 1) * PITCH + 4)
                ui.checks[i] = cb
            end
            if cb then FFWUi.setShown(cb, boxed) end
            if boxed then
                FFWUi.setCheck(cb, e.on)
                zones[#zones + 1] = { key = e.key, default = true, x = 0, y = TOP + (i - 1) * PITCH, w = PAD + dx, h = PITCH }
            end
        end
    end
    overlay:setToggles(zones)
    ui.panel:move(ui.killsHead.slot, dx, 10)
    local w, h = WIDTH + dx, TOP + math.max(n, 1) * PITCH + 8
    if ui.w ~= w or ui.h ~= h then
        ui.w, ui.h = w, h
        ui.panel:resizeBackdrop(ui.bd, w, h)
        overlay:setSize(w, h)
    end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
function M.init(c)
    ctx, FFWUi, log = c, c.FFWUi, c.log
    C = FFWUi.COLORS
    overlay = FFWUi.overlay({
        id = "Leaderboard", title = "LEADERBOARD", z = 52,
        shown = true, pos = ctx.CONFIG.LEADERBOARD_POSITION,
        width = WIDTH, height = TOP + PITCH + 8,
        settings = ctx.MOD_DIR .. "/settings-leaderboard.txt",
        build = buildUi,
        refresh = function() M.redraw(FFWUi.localController()) end,
    })
    M.overlay = overlay
end

-- Slow tick: the numbers are gathered whether or not the panel is shown, so
-- turning it on mid-map shows the whole map's records.
function M.tick(pc, t, inGame)
    if not pc then return end
    if inGame then
        mapStart = mapStart or t
        tryHook()
        readChat(pc)
        if t >= nextSend then
            nextSend = t + SEND_S
            sendMine(pc)
        end
        if t >= nextRead then
            nextRead = t + READ_S
            local ok, err = pcall(readStats, pc, t)
            if not ok then diag.err = "read: " .. tostring(err) end
        end
        postRecord(pc, t)
    end
    local ui = overlay:update(pc, ctx.active(pc))
    if ui then
        local ok, err = pcall(function()
            render(ui, (ctx.CONFIG.DEV_SHOW and not inGame) and sampleRows() or M.rows())
        end)
        if not ok then diag.err = "draw: " .. tostring(err) end
    end
end

-- Edit-mode clicks: draw again, nothing else.
function M.redraw(pc)
    if not pc then return end
    local ui = overlay:update(pc, ctx.active(pc))
    if ui then
        local inGame = FFWUi.inGame(pc)
        pcall(render, ui, (ctx.CONFIG.DEV_SHOW and not inGame) and sampleRows() or M.rows())
    end
end

function M.fastTick(pc, t)
    if t >= nextSpeed and next(players) then
        nextSpeed = t + SPEED_S
        pcall(readSpeeds)
    end
end

-- New map: every record starts over.
function M.reset()
    players, teamHit = {}, 0
    mine = { maxHit = 0, posted = 0, postedAt = -1e9 }
    chat.count, chat.last = nil, nil
    nextSend, nextRead, mapStart = 0, 0, nil
end

function M.destroy()
    overlay:destroy()
end

function M.dump()
    log(string.format("  leaderboard: players=%d stats sent=%d (last send error=%s) your biggest hit=%.0f posted=%.0f team best=%.0f records posted=%d heard=%d hooked=%s last error=%s",
        (function() local n = 0 for _ in pairs(players) do n = n + 1 end return n end)(), diag.sends, tostring(diag.sendErr),
        mine.maxHit, mine.posted, teamHit, diag.posts, diag.heard, tostring(hooked), tostring(diag.err)))
    for _, r in ipairs(M.rows()) do
        log(string.format("    %-14s %-14s %s", r.label, r.name or "", r.value))
    end
end

return M
