local api = require("api")

-- Map Timers: countdowns for larders, trees, geodes, crops. You set the
-- time by hand, or point at the object first: the game's tooltip tells the
-- addon its name and how long it still needs. The list with the time left is
-- always on screen; each timer keeps the place where you made it, shown on a
-- small map next to you, and on the ground when you are near.
local addon = {
    name = "Map Timers",
    author = "Ako/Defou1t",
    desc = "Countdowns for larders, trees and crops, always on screen and on a map.",
    version = "1.2.0"
}

local DATA_FILE = "map_timers_data.lua"
local OLD_DATA_FILE = "harvest_timers_data.lua"     -- up to 1.1.0 this was "Harvest Timers"
local OWNER_FILE = "map_timers_owner.lua"
local DEBUG_FILE = "map_timers_debug.lua"
local IMAGES = tostring(api.baseDir or "") .. "/MapTimers/images/"
-- The map picture is the one of the addon Open Sat Navigation, read from its
-- own folder when it is installed (nothing of it is copied here).
local SATNAV_CHECK = "WorldSatNav/data/calibration.dat"
local MAP_IMAGES = tostring(api.baseDir or "") .. "/WorldSatNav/images/map2/"

local C = {
    MAX_TIMERS = 30,
    ROWS = 12,               -- timers listed on screen at most
    MAX_SECONDS = 180 * 86400,
    -- The client's Lua numbers are 32-bit floats: a unix time does not fit in
    -- one. Times are kept as two parts, hi * 100000 + lo, both small.
    SPLIT = 100000,
    HOVER_MS = 60000,        -- an object pointed at this recently fills the form
    GROUND_RANGE = 80,       -- metres: labels on the ground
    GROUND_LABELS = 8,
    SEC_M = 0.284437,        -- metres in one second of the sextant
    NAME_MAX = 32,
    RECENT = 8,
    MAP_ROWS = 16,           -- timers listed on the game's map at most
    TOAST_MS = 9000,         -- a "soon" message stays this long
    LAST_CONTENT = 300,      -- client windows are looked through up to this number
}

local state = {
    timers = {},             -- {id, name, hi, lo, secs, lon, lat, x, y, z, told, warned, kind}
    -- quick buttons of the form: the names used last, with their time
    recent = {{name = "Forest", secs = 1800}, {name = "Crops", secs = 10800}, {name = "Larders", secs = 0},
        {name = "Geodes", secs = 0}, {name = "Trees", secs = 0}},
    nextId = 1,
    x = 300, y = 200,        -- the list
    compact = false,
    mapX = 500, mapY = 120, mapOpen = false, zoom = 1, mapW = 780, mapH = 836,
    ground = true,
    -- the list on the game's own map: its place as a part of that window
    -- (right of the continents), and the window's number once it was found
    listX = 0.6, listY = 0.2, gameMap = 0,
    notMap = "",             -- windows closed with X there: they are not the map
    warn60 = true, warn10 = true, warn5 = true,   -- say it an hour / 10 / 5 minutes before
}

-- Small round pictures, guessed from the name and changed in the form. Lua's
-- lower() knows Latin letters only: Russian words are given without the first.
local KINDS = {"clock", "larder", "tree", "stump", "crop", "flower", "geode", "animal"}
local KIND_WORDS = {
    {"larder", "larder", "cheese", "honey", "aging", "авес", "сыр", "Сыр", "мед", "Мед"},
    {"stump", "forest", "stump", "trunk", "пен", "Пен", "лес", "Лес"},
    {"tree", "tree", "sapling", "ерев", "аженец"},
    {"geode", "geode", "crystal", "vein", "mine", "ore ", "еод", "руд", "Руд"},
    {"flower", "flower", "rose", "lily", "iris", "herb", "цвет", "Цвет"},
    {"animal", "cow", "goat", "sheep", "chicken", "pig", "duck", "goose", "livestock", "оров", "коз", "Коз", "овц", "Овц"},
    {"crop", "crop", "harvest", "farm", "wheat", "barley", "rice", "corn", "potato", "seed", "рожа", "рядк", "ферм", "Ферм"},
}
local WARNINGS = {{key = "warn5", secs = 300}, {key = "warn10", secs = 600}, {key = "warn60", secs = 3600}}

local ui = {rows = {}, marks = {}, ground = {}}
local alive = true
local idSuffix, instanceId = "", ""
local lastOwnerCheckMs = -100000
local hover = nil            -- {name, secs, ms}: the last object pointed at
local queue = {}             -- ids of timers whose "ready" window waits its turn
local journal = {}

local function log(message)
    pcall(function() api.Log:Info("[Map Timers] " .. tostring(message)) end)
end

local function nowMs()
    local ok, value = pcall(function() return api.Time:GetUiMsec() end)
    return ok and tonumber(value) or 0
end

-- ============================================================ time

-- Now as {hi, lo}, from the digits the client gives (never as one number).
local function nowParts()
    local ok, raw = pcall(function() return api.Time:GetLocalTime() end)
    if not ok or raw == nil then return nil end
    if type(raw) == "number" then raw = string.format("%.0f", raw) end
    local digits = tostring(raw):match("^%s*(%d+)")
    if not digits then return nil end
    if #digits >= 12 then digits = digits:sub(1, -4) end   -- milliseconds
    if #digits < 6 then return nil end
    return tonumber(digits:sub(1, -6)), tonumber(digits:sub(-5))
end

local function dueIn(secs)
    local hi, lo = nowParts()
    if not hi then return nil end
    local total = lo + math.floor(secs + 0.5)
    return hi + math.floor(total / C.SPLIT), total % C.SPLIT
end

local function secondsLeft(t)
    local hi, lo = nowParts()
    if not hi then return nil end
    return (t.hi - hi) * C.SPLIT + (t.lo - lo)
end

local function split(secs)
    secs = math.max(0, math.floor(secs))
    return math.floor(secs / 86400), math.floor(secs % 86400 / 3600), math.floor(secs % 3600 / 60), secs % 60
end

local function short(secs)
    local d, h, m, s = split(secs)
    if d > 0 then return string.format("%dd %dh", d, h) end
    if h > 0 then return string.format("%dh %02dm", h, m) end
    return string.format("%dm %02ds", m, s)
end

local function timeText(t)
    local left = secondsLeft(t)
    if not left then return "?" end
    return left > 0 and short(left) or "READY", left <= 0
end

-- ============================================================ storage

local function ownedByOther()
    local ok, onDisk = pcall(api.File.Read, api.File, OWNER_FILE)
    return ok and type(onDisk) == "table" and onDisk.owner ~= nil and tostring(onDisk.owner) ~= instanceId
end

local function hideAll()
    for _, w in ipairs({ui.hud, ui.form, ui.alert, ui.toast, ui.map, ui.holder, ui.mapList}) do
        pcall(function() w:Show(false) end)
    end
end

local function clearFocus()
    for _, e in pairs(ui.edits or {}) do pcall(function() e:ClearFocus() end) end
end

local function retire()
    if not alive then return end
    alive = false
    clearFocus()
    hideAll()
    log("An older copy switched itself off: a newer one is running.")
end

local function save()
    if ownedByOther() then return retire() end
    local ok, err = pcall(api.File.Write, api.File, DATA_FILE, state)
    if not ok then log("Save failed: " .. tostring(err)) end
end

local function cleanName(text)
    text = tostring(text or ""):gsub("[%c\"\\]", " "):match("^%s*(.-)%s*$")
    return text ~= "" and text or "Timer"
end

local function guessKind(name)
    local text = name:lower()
    for _, words in ipairs(KIND_WORDS) do
        for i = 2, #words do
            if text:find(words[i], 1, true) then return words[1] end
        end
    end
    return "clock"
end

local function goodKind(kind, name)
    for _, k in ipairs(KINDS) do if k == kind then return kind end end
    return guessKind(name)
end

local function load()
    local ok, loaded = pcall(api.File.Read, api.File, DATA_FILE)
    if not ok or type(loaded) ~= "table" then ok, loaded = pcall(api.File.Read, api.File, OLD_DATA_FILE) end
    if not ok or type(loaded) ~= "table" then return end
    for key, value in pairs(state) do
        if type(value) ~= "table" and type(loaded[key]) == type(value) then state[key] = loaded[key] end
    end
    if state.zoom < 0 or state.zoom > 3 then state.zoom = 1 end
    if loaded.mapSize == 3 and not loaded.mapW then state.mapW, state.mapH = 980, 1051 end   -- 1.1.0
    for _, t in ipairs(type(loaded.timers) == "table" and loaded.timers or {}) do
        if type(t) == "table" and tonumber(t.hi) and tonumber(t.lo) then
            local id = tonumber(t.id) or state.nextId
            state.nextId = math.max(state.nextId, id + 1)
            state.timers[#state.timers + 1] = {id = id, name = cleanName(t.name), hi = tonumber(t.hi), lo = tonumber(t.lo),
                secs = tonumber(t.secs) or 0, lon = tonumber(t.lon), lat = tonumber(t.lat),
                x = tonumber(t.x), y = tonumber(t.y), z = tonumber(t.z), told = t.told == true,
                warned = tonumber(t.warned), kind = goodKind(t.kind, cleanName(t.name))}
        end
    end
    if type(loaded.recent) == "table" and loaded.recent[1] then
        state.recent = {}
        for _, r in ipairs(loaded.recent) do
            if type(r) == "table" and #state.recent < C.RECENT then
                state.recent[#state.recent + 1] = {name = cleanName(r.name), secs = tonumber(r.secs) or 0,
                    kind = goodKind(r.kind, cleanName(r.name))}
            end
        end
    end
end

local function guarded(fn, loop)
    return function(...)
        if not alive then return end
        local ms = nowMs()
        if not loop or ms - lastOwnerCheckMs >= 2000 then
            lastOwnerCheckMs = ms
            if ownedByOther() then return retire() end
        end
        local ok, err = pcall(fn, ...)
        if not ok then
            -- a mistake in the loop would repeat every frame: say it once
            err = tostring(err)
            if ui.lastError ~= err then ui.lastError = err log("Error: " .. err) end
        end
    end
end

-- ============================================================ places

-- Where you are on the sextant, in whole seconds: east and north positive.
local function sextant()
    local ok, s = pcall(function() return api.Map:GetPlayerSextants() end)
    if not ok or type(s) ~= "table" then return nil end
    local function part(dir, d, m, sec, negative)
        d, m, sec = tonumber(d), tonumber(m) or 0, tonumber(sec) or 0
        if not d or type(dir) ~= "string" then return nil end
        local v = d * 3600 + m * 60 + sec
        return dir == negative and -v or v
    end
    local lon = part(s.longitudeDir or s.longitude, s.longitudeDeg or s.deg_long, s.longitudeMin or s.min_long,
        s.longitudeSec or s.sec_long, "W")
    local lat = part(s.latitudeDir or s.latitude, s.latitudeDeg or s.deg_lat, s.latitudeMin or s.min_lat,
        s.latitudeSec or s.sec_lat, "S")
    if not lon or not lat then return nil end
    return lon, lat
end

local function worldPos()
    local ok, a, b, c = pcall(function() return api.Unit:UnitWorldPosition("player") end)
    if not ok then return nil end
    if type(a) == "table" then a, b, c = a.x or a[1], a.y or a[2], a.z or a[3] end
    a, b, c = tonumber(a), tonumber(b), tonumber(c)
    if not (a and b and c) then return nil end
    return a, b, c
end

local function placeHere(t)
    t.lon, t.lat = sextant()
    t.x, t.y, t.z = worldPos()
end

local function findTimer(id)
    for i, t in ipairs(state.timers) do
        if t.id == id then return t, i end
    end
end

-- Ready first, then the soonest.
local function sorted()
    local list = {}
    for _, t in ipairs(state.timers) do list[#list + 1] = {t = t, left = secondsLeft(t) or 0} end
    table.sort(list, function(a, b)
        if a.left ~= b.left then return a.left < b.left end
        return a.t.id < b.t.id
    end)
    return list
end

-- The game's own world map with a pin at the timer.
local function pinOnGameMap(t)
    if not t or not t.lon then return log("This timer has no place.") end
    local coef = 0.000976573638945
    pcall(function()
        api.Map:ToggleMapWithPortal(323, (t.lon / 3600 + 21) / coef, (t.lat / 3600 + 28) / coef, 100)
    end)
end

-- Cuts a name to n characters without splitting a UTF-8 one.
local function cut(text, n)
    local count, i = 0, 1
    while i <= #text do
        local b = text:byte(i)
        local len = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
        count = count + 1
        if count > n then return text:sub(1, i - 1) .. ".." end
        i = i + len
    end
    return text
end

-- ============================================================ widgets

local INK = {0.08, 0.035, 0.01}

local function makeLabel(parent, id, text, x, y, width, height, size, align, color)
    local label = parent:CreateChildWidget("label", id .. idSuffix, 0, true)
    label:SetExtent(width, height)
    label:RemoveAllAnchors()
    label:AddAnchor("TOPLEFT", parent, x, y)
    label:SetText(text or "")
    color = color or INK
    pcall(function()
        label.style:SetAlign(align or ALIGN.LEFT)
        label.style:SetFontSize(size or 14)
        label.style:SetColor(color[1], color[2], color[3], 1)
    end)
    pcall(function() label:Clickable(false) end)
    label:Show(true)
    return label
end

local function setColor(label, key, r, g, b)
    if label.colorKey == key then return end
    label.colorKey = key
    pcall(function() label.style:SetColor(r, g, b, 1) end)
end

local function setText(label, text)
    if label.lastText == text then return end
    label.lastText = text
    label:SetText(text)
end

local function setShown(widget, shown)
    if widget.isShown == shown then return end
    widget.isShown = shown
    widget:Show(shown)
end

local function makePicture(win, id, x, y, size, layer)
    local picture = win:CreateImageDrawable(id .. idSuffix, layer or "artwork")
    picture:SetExtent(size, size)
    picture:AddAnchor("TOPLEFT", win, x, y)
    picture:Show(false)
    return picture
end

local function setPicture(picture, kind, isReady)
    local file = kind .. (isReady and "_ready.png" or ".png")
    if picture.file == file then return end
    picture.file = file
    picture:SetTexture(IMAGES .. file)
end

local function makeButton(parent, id, text, x, y, width, height, callback)
    local button = parent:CreateChildWidget("button", id .. idSuffix, 0, true)
    pcall(function() api.Interface:ApplyButtonSkin(button, BUTTON_BASIC.DEFAULT) end)
    button:SetExtent(width, height)
    button:RemoveAllAnchors()
    button:AddAnchor("TOPLEFT", parent, x, y)
    button:SetText(text)
    button:SetHandler("OnClick", guarded(callback))
    button:Show(true)
    return button
end

local function makeEdit(parent, id, x, y, width, maxLength)
    local edit = W_CTRL and W_CTRL.CreateEdit and W_CTRL.CreateEdit(id .. idSuffix, parent)
        or parent:CreateChildWidget("edit", id .. idSuffix, 0, true)
    edit:SetExtent(width, 26)
    edit:RemoveAllAnchors()
    edit:AddAnchor("TOPLEFT", parent, x, y)
    pcall(function() edit:SetMaxTextLength(maxLength) end)
    edit:SetText("")
    edit:Show(true)
    ui.edits = ui.edits or {}
    ui.edits[id] = edit
    return edit
end

local function makeWindow(id, width, height, x, y, dark)
    local win = api.Interface:CreateEmptyWindow(id .. idSuffix, "UIParent")
    win:SetExtent(width, height)
    local bg
    if dark then bg = win:CreateColorDrawable(0, 0, 0, 0.5, "background")
    else bg = win:CreateColorDrawable(0.93, 0.86, 0.69, 0.97, "background") end
    bg:AddAnchor("TOPLEFT", win, 0, 0)
    bg:AddAnchor("BOTTOMRIGHT", win, 0, 0)
    win:RemoveAllAnchors()
    win:AddAnchor("TOPLEFT", "UIParent", x, y)
    return win
end

-- A strip that moves the window; moved(x, y) gets the new place.
-- The mouse and GetEffectiveOffset count screen pixels, sizes and anchors UI units.
local function uiScale()
    local ok, scale = pcall(function() return api.Interface:GetUIScale() end)
    scale = ok and tonumber(scale) or 1
    return scale > 0 and scale or 1
end

local function placeOf(win)
    local ok, x, y = pcall(function() return win:GetEffectiveOffset() end)
    x, y = ok and tonumber(x), ok and tonumber(y)
    if x and y then return x / uiScale(), y / uiScale() end
end

local function makeHandle(win, id, width, height, moved, left)
    local handle = win:CreateChildWidget("emptywidget", id .. idSuffix, 0, true)
    handle:SetExtent(width, height)
    handle:AddAnchor("TOPLEFT", win, left or 0, 0)
    pcall(function() handle:EnableDrag(true) end)
    handle:SetHandler("OnDragStart", guarded(function() win:StartMoving() end))
    handle:SetHandler("OnDragStop", guarded(function()
        win:StopMovingOrSizing()
        local x, y = placeOf(win)
        if moved and x then
            moved(x, y)
            save()
        end
    end))
    handle:Show(true)
    return handle
end

local function screenMiddle(width)
    local ok, w = pcall(function() return api.Interface:GetScreenWidth() / (tonumber(api.Interface:GetUIScale()) or 1) end)
    return math.max(0, math.floor(((ok and tonumber(w) or 1920) - width) / 2))
end

-- ============================================================ the form

local refresh, showMap       -- defined below

local function fillTime(secs)
    local d, h, m = split(secs)
    -- under a minute would round down to nothing
    if secs > 0 and d + h + m == 0 then m = 1 end
    ui.edits.ht_days:SetText(d > 0 and tostring(d) or "")
    ui.edits.ht_hours:SetText(h > 0 and tostring(h) or "")
    ui.edits.ht_mins:SetText(m > 0 and tostring(m) or "")
end

-- What the object you pointed at still needs now, or nil when that is old.
local function hoverLeft()
    if not hover then return nil end
    local age = nowMs() - hover.ms
    if age > C.HOVER_MS then return nil end
    local left = hover.secs - age / 1000
    return left > 0 and left or nil
end

-- The picture chosen by hand stays, otherwise it follows the name.
local function formKind()
    return ui.formKind or guessKind(cleanName(ui.edits.ht_name:GetText()))
end

local function refreshKinds()
    local now = formKind()
    for i, kind in ipairs(KINDS) do setShown(ui.kindFrames[i], kind == now) end
end

local function useHover()
    local left = hoverLeft()
    if not left then return false end
    ui.edits.ht_name:SetText(hover.name)
    ui.formKind = nil
    fillTime(left)
    ui.formExact = {secs = left, ms = nowMs(), text = nil}
    return true
end

-- The three boxes as typed: tells a hand-typed time from the exact one.
local function typed()
    local e = ui.edits
    return tostring(e.ht_days:GetText() or "") .. "|" .. tostring(e.ht_hours:GetText() or "") .. "|" .. tostring(e.ht_mins:GetText() or "")
end

local function formSeconds()
    local total = 0
    for id, unit in pairs({ht_days = 86400, ht_hours = 3600, ht_mins = 60}) do
        local text = tostring(ui.edits[id]:GetText() or ""):gsub("%s", "")
        if text ~= "" then
            if not text:match("^%d+$") then return nil end
            total = total + tonumber(text) * unit
        end
    end
    return total
end

local function closeForm()
    clearFocus()
    if ui.form then ui.form:Show(false) end
end

local function remember(name, secs, kind)
    for i = #state.recent, 1, -1 do
        if state.recent[i].name == name then table.remove(state.recent, i) end
    end
    table.insert(state.recent, 1, {name = name, secs = secs, kind = kind})
    while #state.recent > C.RECENT do table.remove(state.recent) end
end

local function removeTimer(id)
    local _, i = findTimer(id)
    if i then table.remove(state.timers, i) end
    if ui.mapFocus == id then ui.mapFocus = nil end
    save()
    refresh()
end

-- Warnings that lie further ahead than the whole time left are not given.
local function skipWarnings(t, left)
    t.warned = nil
    for i = #WARNINGS, 1, -1 do
        if WARNINGS[i].secs >= left then t.warned = WARNINGS[i].secs end
    end
end

local function saveForm()
    local secs = formSeconds()
    if not secs then return log("Days, hours and minutes must be whole numbers.") end
    local exact = ui.formExact
    if exact and exact.text == typed() then
        -- taken from the object and not changed: keep it to the second
        secs = math.max(1, exact.secs - (nowMs() - exact.ms) / 1000)
    end
    if secs <= 0 then return log("Set the time: days, hours or minutes.") end
    if secs > C.MAX_SECONDS then return log("180 days at most.") end
    local hi, lo = dueIn(secs)
    if not hi then return log("The game clock does not answer, try again.") end
    local t = ui.formId and findTimer(ui.formId)
    if not t then
        if #state.timers >= C.MAX_TIMERS then return log("Too many timers: remove one first.") end
        t = {id = state.nextId}
        state.nextId = state.nextId + 1
        placeHere(t)
        state.timers[#state.timers + 1] = t
    end
    t.name = cleanName(ui.edits.ht_name:GetText())
    t.kind = formKind()
    t.hi, t.lo, t.told = hi, lo, false
    skipWarnings(t, secs)
    -- a running timer only renamed keeps its full time for "Again"
    if not (exact and exact.running and exact.text == typed()) then
        t.secs = math.floor(secs + 0.5)
        remember(t.name, t.secs, t.kind)
    end
    save()
    closeForm()
    log(t.name .. ": ready in " .. short(secs) .. (t.lon and "" or " (the place is not known here)"))
    refresh()
end

local FORM_W, FORM_H = 330, 396

local function createForm()
    local win = makeWindow("ht_form", FORM_W, FORM_H, screenMiddle(FORM_W), 220)
    ui.form = win
    ui.formTitle = makeLabel(win, "ht_form_title", "", 14, 8, 250, 24, 18)
    makeHandle(win, "ht_form_drag", FORM_W - 40, 36)
    makeButton(win, "ht_form_x", "X", FORM_W - 34, 6, 27, 27, closeForm)
    makeLabel(win, "ht_l_name", "Name", 14, 46, 60, 20, 14)
    makeEdit(win, "ht_name", 70, 42, FORM_W - 84, C.NAME_MAX)
    ui.recentButtons = {}
    for i = 1, C.RECENT do
        ui.recentButtons[i] = makeButton(win, "ht_recent" .. i, "", 14 + (i - 1) % 4 * 76,
            76 + math.floor((i - 1) / 4) * 28, 74, 26, function()
            local r = state.recent[i]
            if not r then return end
            ui.edits.ht_name:SetText(r.name)
            fillTime(r.secs)
            ui.formExact, ui.formKind = nil, r.kind
            refreshKinds()
        end)
    end
    -- the picture: a click chooses it, the frame shows the one in use
    ui.kindFrames = {}
    for i, kind in ipairs(KINDS) do
        local x = 14 + (i - 1) * 38
        local frame = win:CreateColorDrawable(0.75, 0.2, 0.05, 0.9, "background")
        frame:SetExtent(32, 32)
        frame:AddAnchor("TOPLEFT", win, x - 1, 135)
        ui.kindFrames[i] = frame
        local picture = makePicture(win, "ht_kind_p" .. i, x + 1, 137, 28)
        setPicture(picture, kind)
        picture:Show(true)
        -- a button without a skin over the picture takes the click
        local button = win:CreateChildWidget("button", "ht_kind" .. i .. idSuffix, 0, true)
        button:SetExtent(32, 32)
        button:RemoveAllAnchors()
        button:AddAnchor("TOPLEFT", win, x - 1, 135)
        button:SetHandler("OnClick", guarded(function()
            ui.formKind = kind
            refreshKinds()
        end))
        button:Show(true)
    end
    makeLabel(win, "ht_l_in", "Ready in", 14, 178, 60, 20, 14)
    local x = 78
    for _, f in ipairs({{"ht_days", "d"}, {"ht_hours", "h"}, {"ht_mins", "min"}}) do
        makeEdit(win, f[1], x, 174, 46, 3)
        makeLabel(win, f[1] .. "_l", f[2], x + 50, 178, 30, 20, 14)
        x = x + 78
    end
    ui.hoverLabel = makeLabel(win, "ht_hover", "", 14, 212, FORM_W - 90, 20, 13)
    ui.hoverButton = makeButton(win, "ht_hover_use", "Use", FORM_W - 70, 208, 56, 26, function()
        if useHover() then ui.formExact.text = typed() end
    end)
    ui.placeLabel = makeLabel(win, "ht_place", "", 14, 242, FORM_W - 110, 20, 13)
    ui.hereButton = makeButton(win, "ht_here", "Move here", FORM_W - 94, 238, 80, 26, function()
        local t = ui.formId and findTimer(ui.formId)
        if not t then return end
        placeHere(t)
        save()
        log(t.name .. ": the place is where you stand now.")
        refresh()
    end)
    makeButton(win, "ht_save", "Start", 14, 278, 146, 30, saveForm)
    ui.mapButton = makeButton(win, "ht_form_map", "On the map", 170, 278, 146, 30, function() showMap(ui.formId) end)
    ui.removeButton = makeButton(win, "ht_remove", "Remove", 14, 316, 146, 30, function()
        if not ui.formId then return end
        if not ui.removeAsked then
            ui.removeAsked = true
            ui.removeButton:SetText("Sure? Click again")
            return
        end
        removeTimer(ui.formId)
        closeForm()
    end)
    makeLabel(win, "ht_l_warn", "Warn before:", 14, 358, 90, 20, 14)
    ui.warnButtons = {}
    for i, w in ipairs({{"warn60", "1 h"}, {"warn10", "10 min"}, {"warn5", "5 min"}}) do
        ui.warnButtons[w[1]] = makeButton(win, "ht_" .. w[1], "", 104 + (i - 1) * 72, 354, 70, 26, function()
            state[w[1]] = not state[w[1]]
            save()
            ui.setWarnTexts()
        end)
    end
    ui.setWarnTexts = function()
        for key, text in pairs({warn60 = "1h", warn10 = "10m", warn5 = "5m"}) do
            ui.warnButtons[key]:SetText(text .. (state[key] and ": On" or ": Off"))
        end
    end
    win:Show(false)
end

local function openForm(id)
    if not ui.form then createForm() end
    local t = id and findTimer(id)
    ui.formId = t and id or nil
    ui.formExact, ui.removeAsked, ui.formKind = nil, nil, t and t.kind or nil
    ui.setWarnTexts()
    ui.formTitle:SetText(t and "Timer" or "New timer")
    ui.removeButton:SetText("Remove")
    ui.removeButton:Show(t ~= nil)
    ui.mapButton:Show(t ~= nil and t.lon ~= nil)
    ui.hereButton:Show(t ~= nil)
    ui.placeLabel:SetText(t and "Place: where it was made" or "Place: where you stand now")
    for i, b in ipairs(ui.recentButtons) do
        b:SetText(state.recent[i] and cut(state.recent[i].name, 9) or "")
        b:Show(state.recent[i] ~= nil)
    end
    if t then
        ui.edits.ht_name:SetText(t.name)
        local left = secondsLeft(t) or 0
        -- still running: the time left; ready: the full time again
        fillTime(left > 0 and left or t.secs)
        if left > 0 then ui.formExact = {secs = left, ms = nowMs(), text = typed(), running = true} end
    elseif useHover() then
        ui.formExact.text = typed()
    else
        ui.edits.ht_name:SetText("")
        fillTime(0)
    end
    ui.form:Show(true)
    refresh()
end

-- ============================================================ "ready" window

local ALERT_W, ALERT_H = 330, 130

-- No call plays a sound, but a window plays the sound set on it when it
-- opens: the same trick (and sound names) as in Open Sat Navigation.
local function playSound(key)
    pcall(function()
        if not ui.sound then
            ui.sound = api.Interface:CreateEmptyWindow("ht_sound" .. idSuffix, "UIParent")
            ui.sound:AddAnchor("TOPLEFT", "UIParent", 0, 0)
            ui.sound:SetExtent(1, 1)
        end
        ui.sound:SetSounds("")
        ui.sound:Show(false)
        ui.sound:SetSounds(key)
        ui.sound:Show(true)
    end)
end

local function nextAlert()
    while queue[1] and not findTimer(queue[1]) do table.remove(queue, 1) end
    local t = queue[1] and findTimer(queue[1])
    if not t then
        if ui.alert then ui.alert:Show(false) end
        return
    end
    if not ui.alert then
        local win = makeWindow("ht_alert", ALERT_W, ALERT_H, screenMiddle(ALERT_W), 120)
        ui.alert = win
        makeHandle(win, "ht_alert_drag", ALERT_W, 80)
        ui.alertTitle = makeLabel(win, "ht_alert_title", "", 10, 14, ALERT_W - 20, 28, 20, ALIGN.CENTER, {0.05, 0.35, 0.05})
        ui.alertText = makeLabel(win, "ht_alert_text", "", 10, 48, ALERT_W - 20, 20, 14, ALIGN.CENTER)
        local function shift(fn)
            return function()
                local id = table.remove(queue, 1)
                if id then fn(id) end
                nextAlert()
            end
        end
        makeButton(win, "ht_a_again", "Again", 10, 86, 74, 30, shift(function(id) openForm(id) end))
        makeButton(win, "ht_a_map", "Map", 88, 86, 74, 30, shift(function(id) showMap(id) end))
        makeButton(win, "ht_a_remove", "Remove", 166, 86, 74, 30, shift(removeTimer))
        makeButton(win, "ht_a_later", "Later", 244, 86, 74, 30, shift(function() end))
    end
    ui.alertTitle:SetText(t.name .. " - ready!")
    local late = -(secondsLeft(t) or 0)
    ui.alertText:SetText((late >= 60 and "Ready since " .. short(late) .. " ago" or "Ready now")
        .. (#queue > 1 and string.format("  (+%d more)", #queue - 1) or ""))
    ui.alert:Show(true)
end

-- "Soon": a line at the top of the screen that goes away by itself.
local function showToast(text)
    if not ui.toast then
        ui.toast = makeWindow("ht_toast", 380, 34, screenMiddle(380), 84, true)
        ui.toastText = makeLabel(ui.toast, "ht_toast_text", "", 6, 7, 368, 20, 16, ALIGN.CENTER, {1, 0.8, 0.3})
    end
    ui.toastText:SetText(text)
    ui.toast:Show(true)
    ui.toastUntil = nowMs() + C.TOAST_MS
end

-- One message per threshold; several timers at once share it. After a break
-- only the nearest threshold passed meanwhile is told.
local function checkSoon()
    local first, more, changed = nil, 0, false
    for _, e in ipairs(sorted()) do
        local t, left = e.t, secondsLeft(e.t)
        if left and left > 0 then
            for _, w in ipairs(WARNINGS) do
                if left <= w.secs then
                    if not t.warned or w.secs < t.warned then
                        t.warned, changed = w.secs, true
                        if state[w.key] then
                            if first then more = more + 1 else first = t.name .. " in " .. short(left) end
                            log(t.name .. " will be ready in " .. short(left))
                        end
                    end
                    break
                end
            end
        end
    end
    if changed then save() end
    if first then
        showToast("Soon: " .. first .. (more > 0 and string.format("  (+%d more)", more) or ""))
        playSound("skill_book")
    end
    if ui.toastUntil and nowMs() >= ui.toastUntil then
        ui.toastUntil = nil
        ui.toast:Show(false)
    end
end

local function checkReady()
    local found = false
    for _, t in ipairs(state.timers) do
        local left = secondsLeft(t)
        if left and left <= 0 and not t.told then
            t.told, found = true, true
            queue[#queue + 1] = t.id
            log(t.name .. " is ready!")
        end
    end
    if found then
        save()
        playSound("ranking")
        nextAlert()
    end
end

-- ============================================================ the list

local HUD_W, HEAD_H, ROW_H = 252, 30, 24

local function createHud()
    local win = makeWindow("ht_hud", HUD_W, HEAD_H, state.x, state.y, true)
    ui.hud = win
    local light = {1, 0.9, 0.6}
    ui.hudTitle = makeLabel(win, "ht_hud_title", "", 8, 5, 104, 20, 14, nil, light)
    makeHandle(win, "ht_hud_drag", 128, HEAD_H, function(x, y) state.x, state.y = x, y end)
    makeButton(win, "ht_add", "+", 130, 2, 30, 26, function() openForm(nil) end)
    makeButton(win, "ht_map_open", "Map", 162, 2, 50, 26, function()
        if state.mapOpen then
            state.mapOpen = false
            ui.map:Show(false)
            save()
        else
            showMap(nil)
        end
    end)
    ui.foldButton = makeButton(win, "ht_fold", "", 214, 2, 32, 26, function()
        state.compact = not state.compact
        save()
        refresh()
    end)
    for i = 1, C.ROWS do
        local y = HEAD_H + (i - 1) * ROW_H
        local row = {}
        row.picture = makePicture(win, "ht_row_p" .. i, 6, y + 2, 20)
        row.name = makeLabel(win, "ht_row_n" .. i, "", 30, y + 2, 110, 20, 13, nil, {1, 1, 1})
        row.time = makeLabel(win, "ht_row_t" .. i, "", 142, y + 2, 70, 20, 13, nil, {1, 1, 1})
        row.open = makeButton(win, "ht_row_b" .. i, "...", 214, y, 32, 22, function() openForm(row.id) end)
        ui.rows[i] = row
    end
    win:Show(true)
end

local function refreshHud(list)
    local ready = 0
    for _, e in ipairs(list) do if e.left <= 0 then ready = ready + 1 end end
    -- folded, the header itself tells the nearest one
    local title = "Timers"
    if ready > 0 then title = "Ready: " .. ready
    elseif state.compact and list[1] then title = "Next " .. short(list[1].left)
    elseif not list[1] then title = "No timers" end
    setText(ui.hudTitle, title)
    setColor(ui.hudTitle, ready > 0 and "ready" or "plain", ready > 0 and 0.4 or 1, ready > 0 and 1 or 0.9, ready > 0 and 0.4 or 0.6)
    setText(ui.foldButton, state.compact and "v" or "^")
    local count = state.compact and 0 or math.min(#list, C.ROWS)
    for i, row in ipairs(ui.rows) do
        local e = i <= count and list[i] or nil
        setShown(row.name, e ~= nil)
        setShown(row.time, e ~= nil)
        setShown(row.open, e ~= nil)
        setShown(row.picture, e ~= nil)
        if e then
            row.id = e.t.id
            local text, isReady = timeText(e.t)
            setPicture(row.picture, e.t.kind, isReady)
            setText(row.name, cut(e.t.name, 15))
            setText(row.time, text)
            local key = isReady and "ready" or e.left < 600 and "soon" or "plain"
            local r, g, b = 1, 1, 1
            if key == "ready" then r, g, b = 0.4, 1, 0.4 elseif key == "soon" then r, g, b = 1, 0.75, 0.2 end
            setColor(row.time, key, r, g, b)
            setColor(row.name, key, r, g, b)
        end
    end
    local height = HEAD_H + count * ROW_H + (count > 0 and 4 or 0)
    if ui.hudHeight ~= height then
        ui.hudHeight = height
        ui.hud:SetExtent(HUD_W, height)
    end
end

-- ============================================================ the map

-- Levels of the Open Sat Navigation map picture: size, the part shown and
-- where 0 deg E / 0 deg N lies (its own published constants, per level).
-- The window is sized by its right and lower edges and the corner.
local MAP_W, MAP_H, MAP_TOP = 780, 836, 34
local MIN_W, MIN_H = 480, 280
local GRIP = 18
local TAG_W, TAG_H = 160, 13          -- a timer's text on the map
local function level(texture, w, h, factor, divisor)
    return {texture = texture, w = w, h = h, area = (w / factor) * (h / factor),
        zeroX = (2514.2 - (divisor > 1 and 25 or 0)) / divisor, zeroY = 993.2 / divisor,
        perX = 116.44 / divisor / 3600, perY = 115.17 / divisor / 3600}
end
local LEVELS = {
    [0] = level("ns-zoom-1.png", 948, 1017, 1, 4),
    [1] = level("ns-zoom-2.png", 1897, 2023, 3, 2),
    [2] = level("ns-zoom-3.png", 3819, 4047, 5, 1),
    [3] = level("ns-zoom-3.png", 3819, 4047, 9, 1),
}

local function mapPixel(lon, lat)
    local l = LEVELS[state.zoom]
    return l.zeroX + lon * l.perX, l.zeroY - lat * l.perY
end

-- The part of the picture shown has the window's proportions and the level's
-- area; larger than the picture it cannot be.
local function fitView()
    local l = LEVELS[state.zoom]
    local ratio = MAP_W / MAP_H
    local w = math.min(math.sqrt(l.area * ratio), l.w, l.h * ratio)
    ui.viewW, ui.viewH = math.floor(w), math.floor(w / ratio)
end

local function setView(x, y)
    local l = LEVELS[state.zoom]
    ui.viewX = math.floor(math.min(math.max(x, 0), l.w - ui.viewW))
    ui.viewY = math.floor(math.min(math.max(y, 0), l.h - ui.viewH))
    pcall(function() ui.mapImage:SetCoords(ui.viewX, ui.viewY, ui.viewW, ui.viewH) end)
end

-- Shows a place at the part fx, fy of the picture (the middle by default).
local function centerOn(lon, lat, fx, fy)
    local l = LEVELS[state.zoom]
    local x, y = l.w / 2, l.h / 2
    if lon then x, y = mapPixel(lon, lat) end
    setView(x - ui.viewW * (fx or 0.5), y - ui.viewH * (fy or 0.5))
end

local function placeMark(mark, x, y, size)
    if mark.lastX ~= x or mark.lastY ~= y then
        mark.lastX, mark.lastY = x, y
        mark.icon:RemoveAllAnchors()
        mark.icon:AddAnchor("TOPLEFT", ui.map, x - size / 2, y - size / 2)
    end
    setShown(mark.icon, true)
end

local function refreshMap(list)
    if not state.mapOpen or not ui.map then return end
    local l = LEVELS[state.zoom]
    local sx, sy = MAP_W / ui.viewW, MAP_H / ui.viewH
    local function spot(lon, lat)
        local x, y = mapPixel(lon, lat)
        x, y = (x - ui.viewX) * sx, (y - ui.viewY) * sy
        if x < 4 or y < 4 or x > MAP_W - 4 or y > MAP_H - 4 then return nil end
        return x, y + MAP_TOP
    end
    local lon, lat = sextant()
    local x, y
    if lon then x, y = spot(lon, lat) end
    if x then placeMark(ui.me, x, y, 16) else setShown(ui.me.icon, false) end
    local labels = {}
    for i, mark in ipairs(ui.marks) do
        local e = list[i]
        x, y = nil, nil
        if e and e.t.lon then x, y = spot(e.t.lon, e.t.lat) end
        setShown(mark.label, x ~= nil)
        if x then
            local text, isReady = timeText(e.t)
            setPicture(mark.icon, e.t.kind, isReady)
            placeMark(mark, x, y, 20)
            -- several timers at one farm: their texts go under each other
            -- Whole numbers and a limited count: with the client's inexact
            -- fractions "13 lower" could stay "less than 13 away" for ever,
            -- which froze the game in 1.0.0.
            local lx, ly = math.floor(math.min(x + 12, MAP_W - TAG_W - 4)), math.floor(y - 8)
            for _ = 1, C.MAX_TIMERS do
                local moved = false
                for _, o in ipairs(labels) do
                    if math.abs(o[1] - lx) < TAG_W and math.abs(o[2] - ly) < TAG_H then ly, moved = o[2] + TAG_H, true end
                end
                if not moved then break end
            end
            labels[#labels + 1] = {lx, ly}
            if mark.labelX ~= lx or mark.labelY ~= ly then
                mark.labelX, mark.labelY = lx, ly
                mark.label:RemoveAllAnchors()
                mark.label:AddAnchor("TOPLEFT", ui.map, lx, ly)
            end
            setText(mark.label, cut(e.t.name, 20) .. " " .. text)
            local focus = ui.mapFocus == e.t.id
            if isReady then setColor(mark.label, "ready", 0, 0.38, 0.05)
            elseif focus then setColor(mark.label, "focus", 0.6, 0.05, 0.02)
            else setColor(mark.label, "plain", INK[1], INK[2], INK[3]) end
        else
            setShown(mark.icon, false)
        end
    end
end

local function applyZoom(zoom, lon, lat, fx, fy)
    state.zoom = math.max(0, math.min(3, zoom))
    local file = LEVELS[state.zoom].texture
    if ui.mapFile ~= file then          -- the large pictures take a moment to load
        ui.mapFile = file
        pcall(function() ui.mapImage:SetTexture(MAP_IMAGES .. file) end)
    end
    fitView()
    centerOn(lon, lat, fx, fy)
    save()
    refresh()
end

local function mousePos()
    local ok, x, y = pcall(function() return api.Input:GetMousePos() end)
    if ok and tonumber(x) and tonumber(y) then return tonumber(x) / uiScale(), tonumber(y) / uiScale() end
end

-- The buttons zoom at the chosen timer or at you (when in view), the wheel at
-- the cursor: that place stays where it is on the screen.
local function zoomBy(step, atMouse)
    local l = LEVELS[state.zoom]
    local fx, fy = 0.5, 0.5      -- part of the picture, 0..1
    if atMouse then
        local mx, my = mousePos()
        local wx, wy = placeOf(ui.map)
        if mx and wx then
            fx, fy = (mx - wx) / MAP_W, (my - wy - MAP_TOP) / MAP_H
            if fx < 0 or fx > 1 or fy < 0 or fy > 1 then fx, fy = 0.5, 0.5 end
        end
    end
    local lon = (ui.viewX + fx * ui.viewW - l.zeroX) / l.perX
    local lat = (l.zeroY - ui.viewY - fy * ui.viewH) / l.perY
    if not atMouse then
        local t = ui.mapFocus and findTimer(ui.mapFocus)
        if t and t.lon then lon, lat = t.lon, t.lat
        elseif ui.me.icon.isShown then
            local a, b = sextant()
            if a then lon, lat = a, b end
        end
    end
    applyZoom(state.zoom + step, lon, lat, fx, fy)
end

-- Gives the window and what is in it the size width x height (of the picture).
local HEAD_END = 428             -- where the buttons of the title bar end
local function setMapSize(width, height)
    local ok, sw, sh = pcall(function()
        return api.Interface:GetScreenWidth() / uiScale(), api.Interface:GetScreenHeight() / uiScale()
    end)
    sw, sh = ok and tonumber(sw) or 1920, ok and tonumber(sh) or 1080
    MAP_W = math.floor(math.max(MIN_W, math.min(width, sw)))
    MAP_H = math.floor(math.max(MIN_H, math.min(height, sh - MAP_TOP)))
    state.mapW, state.mapH = MAP_W, MAP_H
    ui.map:SetExtent(MAP_W, MAP_H + MAP_TOP)
    ui.mapImage:SetExtent(MAP_W, MAP_H)
    ui.mapPad:SetExtent(MAP_W, MAP_H)
    ui.mapHead:SetExtent(MAP_W - 36 - HEAD_END, MAP_TOP)
    ui.lineRight:SetExtent(3, MAP_H)
    ui.lineDown:SetExtent(MAP_W, 3)
    ui.edgeRight:SetExtent(8, MAP_H - GRIP)
    ui.edgeDown:SetExtent(MAP_W - GRIP, 8)
    ui.mapClose:RemoveAllAnchors()
    ui.mapClose:AddAnchor("TOPLEFT", ui.map, MAP_W - 34, 4)
    return sw, sh
end

-- At its place, or nearer to the middle when it would stick out of the screen.
local function placeMap()
    local sw, sh = setMapSize(state.mapW, state.mapH)
    state.mapX = math.floor(math.max(0, math.min(state.mapX, sw - MAP_W)))
    state.mapY = math.floor(math.max(0, math.min(state.mapY, sh - MAP_H - MAP_TOP)))
    ui.map:RemoveAllAnchors()
    ui.map:AddAnchor("TOPLEFT", "UIParent", state.mapX, state.mapY)
end

-- A part of the edge that sizes the window while it is dragged.
local function makeEdge(win, id, point, x, y, wide, high)
    local edge = win:CreateChildWidget("emptywidget", id .. idSuffix, 0, true)
    edge:SetExtent(GRIP, GRIP)
    edge:AddAnchor(point, win, x, y)
    pcall(function() edge:EnableDrag(true) end)
    edge:SetHandler("OnDragStart", guarded(function()
        local mx, my = mousePos()
        if not mx then return end
        ui.sizing = {x = mx, y = my, w = MAP_W, h = MAP_H, wide = wide, high = high,
            midX = ui.viewX + ui.viewW / 2, midY = ui.viewY + ui.viewH / 2}
    end))
    edge:SetHandler("OnDragStop", guarded(function()
        ui.sizing = nil
        save()
    end))
    edge:Show(true)
    return edge
end

local function createMap()
    local win = makeWindow("ht_map", MAP_W, MAP_H + MAP_TOP, state.mapX, state.mapY)
    ui.map = win
    ui.mapImage = win:CreateImageDrawable("ht_map_image" .. idSuffix, "background")
    ui.mapImage:SetExtent(MAP_W, MAP_H)
    ui.mapImage:AddAnchor("TOPLEFT", win, 0, MAP_TOP)
    ui.mapImage:Show(true)
    makeLabel(win, "ht_map_title", "Timers", 10, 7, 60, 20, 16)
    makeHandle(win, "ht_map_drag", 74, MAP_TOP, function(x, y) state.mapX, state.mapY = x, y end)
    ui.mapHead = makeHandle(win, "ht_map_drag2", 100, MAP_TOP, function(x, y) state.mapX, state.mapY = x, y end, HEAD_END)
    makeButton(win, "ht_zoom_out", "-", 76, 4, 30, 26, function() zoomBy(-1) end)
    makeButton(win, "ht_zoom_in", "+", 108, 4, 30, 26, function() zoomBy(1) end)
    makeButton(win, "ht_map_me", "Me", 142, 4, 44, 26, function()
        ui.mapFocus = nil
        centerOn(sextant())
        refresh()
    end)
    makeButton(win, "ht_game_map", "Game map", 190, 4, 90, 26, function()
        -- the timer opened with "Map", or else the first one listed
        local first = sorted()[1]
        pinOnGameMap(ui.mapFocus and findTimer(ui.mapFocus) or first and first.t)
    end)
    ui.groundButton = makeButton(win, "ht_ground", "", 284, 4, 140, 26, function()
        state.ground = not state.ground
        ui.groundButton:SetText(state.ground and "Ground labels: On" or "Ground labels: Off")
        save()
    end)
    ui.groundButton:SetText(state.ground and "Ground labels: On" or "Ground labels: Off")
    ui.mapClose = makeButton(win, "ht_map_x", "X", MAP_W - 34, 4, 27, 26, function()
        state.mapOpen = false
        win:Show(false)
        save()
    end)
    -- the picture is dragged with the mouse and zoomed with the wheel
    local pad = win:CreateChildWidget("emptywidget", "ht_map_pad" .. idSuffix, 0, true)
    ui.mapPad = pad
    pad:SetExtent(MAP_W, MAP_H)
    pad:AddAnchor("TOPLEFT", win, 0, MAP_TOP)
    pcall(function() pad:EnableDrag(true) end)
    pad:SetHandler("OnDragStart", guarded(function()
        local x, y = mousePos()
        if x then ui.pan = {x = x, y = y, viewX = ui.viewX, viewY = ui.viewY} end
    end))
    pad:SetHandler("OnDragStop", guarded(function() ui.pan = nil end))
    pad:SetHandler("OnWheelUp", guarded(function() zoomBy(1, true) end))
    pad:SetHandler("OnWheelDown", guarded(function() zoomBy(-1, true) end))
    pad:Show(true)
    for i = 1, C.MAX_TIMERS do
        local mark = {icon = makePicture(win, "ht_mark" .. i, 0, 0, 20, "overlay")}
        mark.label = makeLabel(win, "ht_mark_l" .. i, "", 0, 0, TAG_W, 16, 12)
        mark.label:Show(false)
        ui.marks[i] = mark
    end
    ui.me = {icon = makePicture(win, "ht_me", 0, 0, 16, "overlay")}
    setPicture(ui.me.icon, "me")
    local ok, installed = pcall(api.File.Read, api.File, SATNAV_CHECK)
    if not ok or type(installed) ~= "table" then
        makeLabel(win, "ht_no_map", "Install the addon Open Sat Navigation for the map picture.", 10, MAP_TOP + 6, MAP_W - 20, 20, 13)
    end
    -- over the picture and the marks, so created last
    ui.lineRight = win:CreateColorDrawable(0.45, 0.3, 0.15, 0.9, "overlay")
    ui.lineRight:AddAnchor("TOPRIGHT", win, 0, MAP_TOP)
    ui.lineDown = win:CreateColorDrawable(0.45, 0.3, 0.15, 0.9, "overlay")
    ui.lineDown:AddAnchor("BOTTOMLEFT", win, 0, 0)
    local corner = win:CreateImageDrawable("ht_map_corner" .. idSuffix, "overlay")
    corner:SetExtent(GRIP, GRIP)
    corner:SetTexture(IMAGES .. "grip.png")
    corner:AddAnchor("BOTTOMRIGHT", win, 0, 0)
    corner:Show(true)
    ui.edgeRight = makeEdge(win, "ht_edge_right", "TOPRIGHT", 0, MAP_TOP, true, false)
    ui.edgeDown = makeEdge(win, "ht_edge_down", "BOTTOMLEFT", 0, 0, false, true)
    makeEdge(win, "ht_edge_corner", "BOTTOMRIGHT", 0, 0, true, true)
    placeMap()
    win:Show(false)
end

showMap = function(id)
    if not ui.map then createMap() end
    local t = id and findTimer(id)
    ui.mapFocus = t and id or nil
    state.mapOpen = true
    ui.map:Show(true)
    local lon, lat
    if t and t.lon then lon, lat = t.lon, t.lat else lon, lat = sextant() end
    applyZoom(t and math.max(state.zoom, 2) or state.zoom, lon, lat)
end

local function panMap()
    if not ui.pan or not state.mapOpen then return end
    local x, y = mousePos()
    if not x then return end
    local l = LEVELS[state.zoom]
    local before, beforeY = ui.viewX, ui.viewY
    setView(ui.pan.viewX - (x - ui.pan.x) * ui.viewW / MAP_W, ui.pan.viewY - (y - ui.pan.y) * ui.viewH / MAP_H)
    if before ~= ui.viewX or beforeY ~= ui.viewY then refreshMap(sorted()) end
end

local function sizeMap()
    local z = ui.sizing
    if not z then return end
    if not state.mapOpen then ui.sizing = nil return end
    local x, y = mousePos()
    if not x then return end
    local w, h = MAP_W, MAP_H
    setMapSize(z.wide and z.w + x - z.x or z.w, z.high and z.h + y - z.y or z.h)
    if w == MAP_W and h == MAP_H then return end
    fitView()
    setView(z.midX - ui.viewW / 2, z.midY - ui.viewH / 2)
    refreshMap(sorted())
end

-- ============================================================ on the ground

local function createGround()
    local holder = api.Interface:CreateEmptyWindow("ht_ground_holder" .. idSuffix, "UIParent")
    holder:SetExtent(1, 1)
    holder:AddAnchor("TOPLEFT", "UIParent", 0, 0)
    pcall(function() holder:Clickable(false) end)
    holder:Show(true)
    ui.holder = holder
    for i = 1, C.GROUND_LABELS do
        local label = makeLabel(holder, "ht_ground_l" .. i, "", 0, 0, 200, 18, 15, ALIGN.CENTER, {1, 1, 1})
        pcall(function() label.style:SetOutline(true) end)
        label:Show(false)
        ui.ground[i] = label
    end
end

-- Which timers are near, a few times a second; their screen place every frame.
local function findNear(list)
    ui.near = {}
    if not state.ground then return end
    local lon, lat = sextant()
    local px, py = worldPos()
    if not lon or not px then return end
    local stacked = {}
    for _, e in ipairs(list) do
        local t = e.t
        if t.lon and t.z and #ui.near < C.GROUND_LABELS then
            local dx, dy = (t.lon - lon) * C.SEC_M, (t.lat - lat) * C.SEC_M
            if dx * dx + dy * dy <= C.GROUND_RANGE * C.GROUND_RANGE then
                -- the stored world place is exact; if it does not agree with
                -- the sextant (another world origin), the sextant decides
                local x, y = t.x, t.y
                if math.abs(x - px - dx) > 4 or math.abs(y - py - dy) > 4 then x, y = px + dx, py + dy end
                local up = 0
                for _, o in ipairs(stacked) do
                    if math.abs(o[1] - x) < 4 and math.abs(o[2] - y) < 4 then up = up + 1 end
                end
                stacked[#stacked + 1] = {x, y}
                local text, isReady = timeText(t)
                ui.near[#ui.near + 1] = {x = x, y = y, z = t.z, up = up, text = t.name .. "  " .. text, ready = isReady}
            end
        end
    end
end

local function drawGround()
    local scale
    for i, label in ipairs(ui.ground) do
        local n = ui.near and ui.near[i]
        local ok, sx, sy, depth
        if n then
            ok, sx, sy, depth = pcall(function() return X2Util:ConvertWorldToScreen(n.x, n.y, n.z) end)
            sx, sy, depth = tonumber(ok and sx), tonumber(ok and sy), tonumber(ok and depth)
        end
        if n and sx and sy and depth and depth > 0.2 then
            scale = scale or tonumber(api.Interface:GetUIScale()) or 1
            local x, y = math.floor(sx / scale - 100), math.floor(sy / scale - 9 - n.up * 18)
            if label.lastX ~= x or label.lastY ~= y then
                label.lastX, label.lastY = x, y
                label:RemoveAllAnchors()
                label:AddAnchor("TOPLEFT", "UIParent", x, y)
            end
            setText(label, n.text)
            setColor(label, n.ready and "ready" or "plain", n.ready and 0.4 or 1, 1, n.ready and 0.4 or 1)
            setShown(label, true)
        else
            setShown(label, false)
        end
    end
end

-- ============================================================ on the game's map

-- The client names only some of its windows for addons (UIC) and the world map
-- is not among them, but ADDON:GetContent takes a number too. In game those
-- windows have no readable names (GetId gives "40ff"), so the map is known by
-- its shape while it is open: large, about 1.84 times as wide as high, not one
-- of the named windows and not the whole screen. Should the list sit on some
-- other window, its X says "not this one". All seen goes to the journal.
local contents = {}          -- [number] = true: there was a window
local contentNotes = {}

local function isNamed(id)
    if ui.named == nil then
        ui.named = {}
        pcall(function()
            for key, value in pairs(UIC) do ui.named[tonumber(value) or 0] = tostring(key) end
        end)
    end
    return ui.named[id]
end

local function size(frame)
    local ok, w, h, open = pcall(function() return frame:GetWidth(), frame:GetHeight(), frame:IsVisible() end)
    if not ok then return nil end
    w, h = tonumber(w), tonumber(h)
    if w and h and w > 0 and h > 0 then return w, h, open and true or false end
end

local function isMapShaped(w, h)
    local ok, sw = pcall(function() return api.Interface:GetScreenWidth() end)
    sw = ok and tonumber(sw) or 1920
    return w >= 600 and h >= 320 and w / h > 1.7 and w / h < 1.98 and w < sw * 0.9
end

local function noteContent(id, w, h)
    local text = string.format("%d%s %dx%d", id, isNamed(id) and "(" .. isNamed(id) .. ")" or "", w, h)
    if contentNotes[id] == text then return end
    contentNotes[id] = text
    ui.contentNews = true
end

-- The open map window, or nil.
local function openGameMap()
    for _ = 1, 10 do
        ui.contentId = (ui.contentId or 0) % C.LAST_CONTENT + 1
        local id = ui.contentId
        local ok, frame = pcall(function() return ADDON:GetContent(id) end)
        contents[id] = ok and frame ~= nil or nil
    end
    -- the one found before is looked at first
    if state.gameMap > 0 then contents[state.gameMap] = true end
    local found, foundFrame
    for id in pairs(contents) do
        local ok, frame = pcall(function() return ADDON:GetContent(id) end)
        local w, h, open
        if ok and frame then w, h, open = size(frame) end
        if open then
            noteContent(id, w, h)
            if not isNamed(id) and isMapShaped(w, h) and not state.notMap:find("," .. id .. ",", 1, true)
                and (not found or id == state.gameMap) then found, foundFrame = id, frame end
        end
    end
    if ui.contentNews and ui.contentId >= C.LAST_CONTENT - 9 then
        ui.contentNews = nil
        ui.windows = {}
        for id = 1, C.LAST_CONTENT do ui.windows[#ui.windows + 1] = contentNotes[id] end
        pcall(api.File.Write, api.File, DEBUG_FILE, {tooltips = journal, windows = ui.windows})
    end
    if found and state.gameMap ~= found then
        state.gameMap = found
        save()
    end
    return foundFrame
end

local LIST_W, LIST_ROW = 224, 20

local function placeMapList()
    local ok, w, h = pcall(function() return ui.gameMap:GetWidth(), ui.gameMap:GetHeight() end)
    w, h = tonumber(ok and w), tonumber(ok and h)
    if not w or not h then return end
    local x, y = math.floor(w * state.listX), math.floor(h * state.listY)
    if ui.listAtX == x and ui.listAtY == y then return end
    ui.listAtX, ui.listAtY = x, y
    ui.mapList:RemoveAllAnchors()
    ui.mapList:AddAnchor("TOPLEFT", ui.gameMap, x, y)
end

local function createMapList()
    local win = makeWindow("ht_list", LIST_W, 60, 0, 0)
    ui.mapList = win
    -- above the map, which is an ordinary window
    pcall(function() win:SetUILayer("dialog") end)
    ui.listTitle = makeLabel(win, "ht_list_title", "Timers", 10, 6, 120, 20, 15)
    local handle = makeHandle(win, "ht_list_drag", LIST_W - 74, 28)
    handle:SetHandler("OnDragStop", guarded(function()
        win:StopMovingOrSizing()
        local x, y = placeOf(win)
        local mx, my = placeOf(ui.gameMap)
        local ok, w, h = pcall(function() return ui.gameMap:GetWidth(), ui.gameMap:GetHeight() end)
        if ok and x and mx and tonumber(w) and w > 0 and tonumber(h) and h > 0 then
            state.listX = math.max(0, math.min(0.95, (x - mx) / w))
            state.listY = math.max(0, math.min(0.95, (y - my) / h))
            save()
        end
        ui.listAtX = nil
        placeMapList()
    end))
    makeButton(win, "ht_list_add", "+", LIST_W - 68, 4, 30, 24, function() openForm(nil) end)
    makeButton(win, "ht_list_x", "X", LIST_W - 36, 4, 30, 24, function()
        state.notMap = (state.notMap == "" and "," or state.notMap) .. state.gameMap .. ","
        state.gameMap = 0
        setShown(ui.mapList, false)
        save()
        log("No list on this window any more. The settings button in the Addons window brings it back.")
    end)
    ui.listRows = {}
    for i = 1, C.MAP_ROWS do
        local y = 32 + (i - 1) * LIST_ROW
        ui.listRows[i] = {
            picture = makePicture(win, "ht_list_p" .. i, 8, y, 18),
            name = makeLabel(win, "ht_list_n" .. i, "", 30, y, 114, 18, 13),
            time = makeLabel(win, "ht_list_t" .. i, "", 148, y, 72, 18, 13),
        }
    end
    win:Show(false)
    win.isShown = false
end

local function refreshMapList(list)
    local frame = openGameMap()
    if frame ~= ui.gameMap then ui.gameMap, ui.listAtX = frame, nil end
    if not frame then
        if ui.mapList then setShown(ui.mapList, false) end
        return
    end
    if not ui.mapList then createMapList() end
    local count = math.min(#list, C.MAP_ROWS)
    setText(ui.listTitle, #list == 0 and "No timers" or #list > count and "Timers (" .. #list .. ")" or "Timers")
    for i, row in ipairs(ui.listRows) do
        local e = i <= count and list[i] or nil
        setShown(row.name, e ~= nil)
        setShown(row.time, e ~= nil)
        setShown(row.picture, e ~= nil)
        if e then
            local text, isReady = timeText(e.t)
            setPicture(row.picture, e.t.kind, isReady)
            setText(row.name, cut(e.t.name, 15))
            setText(row.time, text)
            for _, label in ipairs({row.name, row.time}) do
                if isReady then setColor(label, "ready", 0, 0.38, 0.05)
                else setColor(label, "plain", INK[1], INK[2], INK[3]) end
            end
        end
    end
    local height = 36 + count * LIST_ROW
    if ui.listHeight ~= height then
        ui.listHeight = height
        ui.mapList:SetExtent(LIST_W, height)
    end
    placeMapList()
    setShown(ui.mapList, true)
end

-- ============================================================ loop

refresh = function()
    local list = sorted()
    refreshHud(list)
    refreshMap(list)
    refreshMapList(list)
    findNear(list)
    if ui.form and ui.form:IsVisible() then
        local left = hoverLeft()
        ui.hoverLabel:SetText(left and ("Pointed at: " .. cut(hover.name, 18) .. ", " .. short(left))
            or "Point at an object to take its time")
        ui.hoverButton:Show(left ~= nil)
        refreshKinds()
    end
end

-- The game's tooltip of an object in the world: {name, owner, displayTime
-- (seconds it still needs), isFree}. The first ones go to the journal.
local function onGameEvent(event, info)
    if event ~= "DRAW_DOODAD_TOOLTIP" or type(info) ~= "table" then return end
    local name, secs = info.name, tonumber(info.displayTime)
    if #journal < 40 and ui.lastLogged ~= name then
        ui.lastLogged = name
        local parts = {}
        for k, v in pairs(info) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
        table.sort(parts)
        journal[#journal + 1] = table.concat(parts, " ")
        pcall(api.File.Write, api.File, DEBUG_FILE, {tooltips = journal, windows = ui.windows})
    end
    if type(name) == "string" and name ~= "" and secs and secs > 0 and secs <= C.MAX_SECONDS then
        hover = {name = cleanName(name), secs = secs, ms = nowMs()}
    end
end

local function createListener()
    local listener = api.Interface:CreateEmptyWindow("ht_events" .. idSuffix, "UIParent")
    listener:SetHandler("OnEvent", guarded(function(_, event, ...) onGameEvent(event, ...) end, true))
    listener:RegisterEvent("DRAW_DOODAD_TOOLTIP")
    ui.listener = listener
end

local function onUpdate()
    local ms = nowMs()
    if ms - (ui.refreshMs or -100000) >= 250 then
        ui.refreshMs = ms
        checkReady()
        checkSoon()
        refresh()
    end
    panMap()
    sizeMap()
    drawGround()
end

local function OnLoad()
    idSuffix = "_" .. tostring(nowMs())
    instanceId = addon.version .. idSuffix
    pcall(api.File.Write, api.File, OWNER_FILE, {owner = instanceId})
    load()
    createHud()
    local ok, err = pcall(createGround)
    if not ok then log("Ground labels failed: " .. tostring(err)) end
    ok, err = pcall(createListener)
    if not ok then log("Tooltips cannot be read: " .. tostring(err)) end
    if state.mapOpen then
        ok, err = pcall(function() showMap(nil) end)
        if not ok then log("Map failed: " .. tostring(err)) end
    end
    refresh()
    api.On("UPDATE", guarded(onUpdate, true))
    log(addon.version .. " loaded. + adds a timer (point at the object first), Map shows them.")
end

local function OnUnload()
    alive = false
    api.On("UPDATE", function() end)
    clearFocus()
    hideAll()
end

addon.OnLoad = OnLoad
addon.OnUnload = OnUnload
-- The Addons window's settings button brings the list back if it got lost.
addon.OnSettingToggle = guarded(function()
    state.x, state.y, state.compact, state.notMap = 300, 200, false, ""
    state.mapX, state.mapY, state.mapW, state.mapH = 500, 120, 780, 836
    if ui.map then
        placeMap()
        fitView()
        centerOn(sextant())
    end
    ui.hud:RemoveAllAnchors()
    ui.hud:AddAnchor("TOPLEFT", "UIParent", state.x, state.y)
    save()
    refresh()
end)

return addon
