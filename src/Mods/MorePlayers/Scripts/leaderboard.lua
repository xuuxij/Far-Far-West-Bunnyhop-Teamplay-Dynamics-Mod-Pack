-- End-of-mission score cards for players 5..8.
-- The leaderboard (UI_Leaderboard_C) has four player cards built into its
-- layout, Player_A..Player_D in a centred row (HorizontalBox_3, auto-size,
-- anchored in the middle). Its F_UpdatePlayerStats walks the game state's
-- PlayerArray and fills card i for player i, so a 5th..8th player gets no
-- card. This adds one card (UI_Leaderboard_Player_C, the game's own) per extra
-- player to the same row, with the same slot settings as Player_A, gives it
-- that player's state and lets it fill itself in (the card's
-- F_UpdatePlayerStats only sets its texts and icon). With more than four cards
-- the row is scaled down around its middle so every card fits the screen.
-- Each copy of the mod does this on its own screen; nothing is sent anywhere.
-- Only the leaderboard's look changes: its own code (quests, contracts,
-- challenges) is left alone.

local M = {}

local BOARD_CLASS = "/Game/Interfaces/Leaderboard/UI_Leaderboard.UI_Leaderboard_C"
local CARD_CLASS = "/Game/Interfaces/Leaderboard/UI_Leaderboard_Player.UI_Leaderboard_Player_C"
local GAME_CARDS = { "Player_A", "Player_B", "Player_C", "Player_D" }
local CHECK_MS = 500
local FIT_SHARE = 0.96        -- the row may use this share of the screen's width
local SHOWN, HIDDEN = 0, 1    -- ESlateVisibility Visible / Collapsed, what the game sets on its own cards

local ctx, log
local boards = {}             -- address -> { board, extra = { card ... }, ps = { [i] = address }, scale }
local diag = { boards = 0, cards = 0, fitted = nil, err = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function cardClass()
    local c = StaticFindObject(CARD_CLASS)
    if valid(c) then return c end
    pcall(function() LoadAsset("/Game/Interfaces/Leaderboard/UI_Leaderboard_Player") end)
    c = StaticFindObject(CARD_CLASS)
    return valid(c) and c or nil
end

-- The players the leaderboard shows: the game state's PlayerArray, as the game reads it.
local function playersOf(board)
    local list = {}
    pcall(function()
        local arr = board:GetWorld().GameState.PlayerArray
        for i = 1, #arr do
            local ps = arr[i]
            if valid(ps) then list[#list + 1] = ps end
        end
    end)
    return list
end

-- Scales the row so it fits the screen's width (never up).
local function fit(st, row, pc)
    local size = try(function() return row:GetDesiredSize() end)
    local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local vp = try(function() return wll:GetViewportSize(pc) end)
    local vs = try(function() return wll:GetViewportScale(pc) end)
    if not (size and vp and type(vs) == "number" and vs > 0 and size.X and size.X > 0) then return end
    -- The desired size is at scale 1, whatever render scale is set now.
    local s = math.min(1, (vp.X / vs) * FIT_SHARE / size.X)
    s = math.floor(s * 100 + 0.5) / 100
    if st.scale ~= s then
        row:SetRenderScale({ X = s, Y = s })
        st.scale = s
        diag.fitted = s
        log(string.format("leaderboard: %d cards, row %.0f wide, scaled x%.2f to fit", #st.extra + 4, size.X, s))
    end
end

-- One look at one leaderboard: a card per player past the fourth, then the fit.
local function update(st, pc)
    local board = st.board
    local first = board[GAME_CARDS[1]]
    if not valid(first) then return end
    local row = first:GetParent()
    if not valid(row) then return end
    local players = playersOf(board)
    local want = math.max(0, #players - #GAME_CARDS)
    if want == 0 and #st.extra == 0 then return end
    local ref = first.Slot
    local pad, size = ref.Padding, ref.Size
    local look = {
        pad = { Left = pad.Left, Top = pad.Top, Right = pad.Right, Bottom = pad.Bottom },
        size = { Value = size.Value, SizeRule = size.SizeRule },
        h = ref.HorizontalAlignment, v = ref.VerticalAlignment,
    }
    for i = 1, want do
        local card = st.extra[i]
        if not valid(card) then
            local cls = cardClass()
            if not cls then diag.err = "card class not found" return end
            card = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(board, cls, pc)
            if not valid(card) then diag.err = "card not created" return end
            local slot = row:AddChildToHorizontalBox(card)
            local ok, err = pcall(function()
                slot:SetPadding(look.pad)
                slot:SetSize(look.size)
                slot:SetHorizontalAlignment(look.h)
                slot:SetVerticalAlignment(look.v)
            end)
            if not ok then diag.err = "slot: " .. tostring(err) end
            st.extra[i] = card
            diag.cards = diag.cards + 1
            log(string.format("leaderboard: card %d added", #GAME_CARDS + i))
        end
        local ps = players[#GAME_CARDS + i]
        local addr = ps:GetAddress()
        if st.ps[i] ~= addr then
            card.playerState = ps
            card:F_UpdatePlayerStats()
            st.ps[i] = addr
        end
        if card:GetVisibility() ~= SHOWN then card:SetVisibility(SHOWN) end
    end
    for i = want + 1, #st.extra do -- a player left: their card goes
        local card = st.extra[i]
        if valid(card) and card:GetVisibility() ~= HIDDEN then card:SetVisibility(HIDDEN) end
        st.ps[i] = nil
    end
    if want > 0 then
        fit(st, row, pc)
    elseif st.scale and st.scale ~= 1 then
        row:SetRenderScale({ X = 1, Y = 1 })
        st.scale = 1
    end
end

-- Watches one leaderboard until it is gone.
local function watch(board)
    if not valid(board) or board:GetFName():ToString():find("^Default__") then return end -- the class's own template
    local key = board:GetAddress()
    if boards[key] then return end
    local st = { board = board, extra = {}, ps = {} }
    boards[key] = st
    diag.boards = diag.boards + 1
    log("leaderboard: watching " .. board:GetFName():ToString())
    local function step()
        if not valid(board) then boards[key] = nil return end
        local pc = ctx.localController()
        -- On screen: in the viewport, or inside another widget that is.
        if pc and (try(function() return board:IsInViewport() end) or valid(try(function() return board:GetParent() end))) then
            local ok, err = pcall(update, st, pc)
            if not ok then diag.err = tostring(err) end
        end
        ExecuteInGameThreadWithDelay(CHECK_MS, step)
    end
    ExecuteInGameThreadWithDelay(CHECK_MS, step)
end

function M.init(c)
    ctx, log = c, c.log
    local ok, err = pcall(NotifyOnNewObject, BOARD_CLASS, function(obj)
        ExecuteInGameThreadWithDelay(100, function() pcall(watch, obj) end)
    end)
    if ok then ctx.hooks.leaderboard = true else log("leaderboard: could not watch for it: " .. tostring(err)) end
end

-- Dev: does to `board` what a real leaderboard gets, with `players` instead of the game's list.
-- Pass the returned state back in to look again.
function M._update(board, players, pc, st)
    st = st or { board = board, extra = {}, ps = {} }
    local real = playersOf
    playersOf = function() return players end
    local ok, err = pcall(update, st, pc)
    playersOf = real
    return ok and st or err
end

function M.state() return diag end

return M
