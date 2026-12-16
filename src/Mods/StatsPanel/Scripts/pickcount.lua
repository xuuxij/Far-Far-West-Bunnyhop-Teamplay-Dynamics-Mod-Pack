-- Joker pick screen: each offered card says how many of that Joker you
-- already have ("YOU HAVE x2"), or "NEW" when you have none.
-- The screen (UI_JokerPickup, also UI_RandomJoker) makes one
-- UI_SelectableJoker per offered Joker, sets its `joker` name and puts it in
-- a row; the card's own Construct then builds the card picture
-- (uiJokerInGame, a UI_JokerCard_InGame). A line of text is added to that
-- picture's Overlay_Transform, so it moves and grows with the card.
-- "Have" counts what the stats panel lists: picked up this run, on your
-- character, and in the loadout of the weapon in your hands.
-- Only this screen's look changes; nothing is sent anywhere.

local M = {}

local CARD_CLASS = "/Game/Interfaces/Tweaks/UI_SelectableJoker.UI_SelectableJoker_C"
local CHECK_MS = 300
local OWNED_S = 0.5           -- the counts are read again at most this often
local TEXT_SIZE = 24
local H_CENTER, V_BOTTOM = 2, 3
local PAD_BOTTOM = -38         -- under the card picture

local ctx, log, FFWUi
local owned, ownedAt = nil, -1e9
local serial = 0
local diag = { cards = 0, labels = 0, last = nil, err = nil }

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function valid(o)
    return o ~= nil and type(o) == "userdata" and try(function() return o:IsValid() end) == true
end

local function counts()
    local t = FFWUi.now()
    if owned and t - ownedAt < OWNED_S then return owned end
    local pc = FFWUi.localController()
    owned = pc and try(ctx.owned, pc) or nil
    ownedAt = t
    return owned
end

local function newLabel(card)
    local overlay = card.Overlay_Transform
    if not valid(overlay) then return nil end
    serial = serial + 1
    local tb = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), card.WidgetTree, FName("FFWJokerCount" .. serial))
    if not valid(tb) then return nil end
    local font = FFWUi.font("title")
    if font then
        tb.Font.FontObject = font.object
        tb.Font.TypefaceFontName = font.typeface
    end
    tb.Font.Size = TEXT_SIZE
    pcall(function()
        tb.Font.OutlineSettings.OutlineSize = 2
        tb.Font.OutlineSettings.OutlineColor.A = 0.9
    end)
    tb:SetJustification(1)
    tb:SetVisibility(FFWUi.VIS_HIT_TEST_INVISIBLE) -- clicks still reach the card
    local slot = overlay:AddChildToOverlay(tb)
    pcall(function()
        slot:SetHorizontalAlignment(H_CENTER)
        slot:SetVerticalAlignment(V_BOTTOM)
        slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = PAD_BOTTOM })
    end)
    diag.labels = diag.labels + 1
    return { widget = tb, text = nil }
end

local function update(st)
    local w = st.widget
    local card = w.uiJokerInGame
    if not valid(card) then return end -- its Construct has not run yet
    local id = try(function() return w.joker:ToString() end)
    if not id or id == "None" or id == "" then return end
    local have = counts()
    if not have then return end
    if not (st.label and valid(st.label.widget)) then
        st.label = newLabel(card)
        if not st.label then return end
    end
    local n = have[id] or 0
    local text = n > 0 and ("YOU HAVE x" .. n) or "NEW"
    if st.label.text ~= text then
        st.label.widget:SetText(FText(text))
        st.label.widget:SetColorAndOpacity({ SpecifiedColor = n > 0 and FFWUi.COLORS.gold or FFWUi.COLORS.soul, ColorUseRule = 0 })
        st.label.text = text
        diag.last = id .. " " .. text
    end
end

local function watch(w)
    if not valid(w) or w:GetFName():ToString():find("^Default__") then return end
    local st = { widget = w }
    diag.cards = diag.cards + 1
    local function step()
        if not valid(w) then return end
        local ok, err = pcall(update, st)
        if not ok then diag.err = tostring(err) end
        ExecuteInGameThreadWithDelay(CHECK_MS, step)
    end
    step()
end

function M.init(c)
    ctx, log, FFWUi = c, c.log, c.FFWUi
    local ok, err = pcall(NotifyOnNewObject, CARD_CLASS, function(obj)
        ExecuteInGameThreadWithDelay(100, function() pcall(watch, obj) end)
    end)
    if not ok then log("pick counts: could not watch for the Joker pick screen: " .. tostring(err)) end
end

-- Dev: label a card made by hand.
M._watch = watch

function M.dump(out)
    out(string.format("  pick screen: cards seen=%d labels made=%d last=%s error=%s",
        diag.cards, diag.labels, tostring(diag.last), tostring(diag.err)))
end

return M
