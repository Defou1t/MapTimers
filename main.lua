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
    version = "1.13.2"
}

local DATA_FILE = "map_timers_data.lua"
local OLD_DATA_FILE = "harvest_timers_data.lua"     -- up to 1.1.0 this was "Harvest Timers"
local OWNER_FILE = "map_timers_owner.lua"
local DEBUG_FILE = "map_timers_debug.lua"
local IMAGES = tostring(api.baseDir or "") .. "/MapTimers/images/"
-- The map picture is the one of the addon Open Sat Navigation, read from its
-- own folder when it is installed (nothing of it is copied here).
local SATNAV_CHECK = "WorldSatNav/data/calibration.dat"
local ANCHORS_FILE = "WorldSatNav/data/calibration.dat"
local MAP_IMAGES = tostring(api.baseDir or "") .. "/WorldSatNav/images/map2/"

local C = {
    MAX_TIMERS = 50,
    MAX_PLACES = 30,
    MAX_MARKS = 80,          -- both, on the map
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
    LAST_CONTENT = 1200,     -- client windows are looked through up to this number,
    CONTENT_STEP = 40,       -- so many in a second
    MAX_PACKS = 40,          -- timers of packs, besides MAX_TIMERS
    PACK_SECS = 7200,        -- a pack that melts or spoils: 2 h from when it was made
    GROUND_SECS = 1200,      -- and 20 min lying on the ground, where nothing else is known
    PACK_DAY = 86400,        -- a longer time on an item is not such a pack
    BACK_MS = 250,           -- how often the back is looked at
    TAP_MS = 450,            -- two presses of the key within this
    STILL = 80,              -- the mouse is still on the object: moved less (pixels)
    CURSOR_RANGE = 50,       -- metres: farther the place under the mouse is not trusted
    HIT = 12,                -- the mouse is on a picture of the map this near its middle
    NEAR = 24,               -- pictures this near each other share the list a click opens
    PICK_ROWS = 10,          -- timers in that list at most
    ORIGIN = 1024,           -- metres: the world's zero point jumps by this
    PACK_NEAR = 6,           -- metres: a pack pointed at this near is the one put down here
    SAME_OBJECT = 60,        -- metres: old timers stand where you stood, not at the object
    ICEBERG_SECS = 3600,     -- an iceberg stays an hour
    ICE_BUFF = 16324,        -- "Drift Ice": the buff that counts that hour down
    MAX_BUFFS = 40,          -- buffs of a target looked through at most
    CODE_MAX = 150,          -- letters in one shared code: a chat message takes about 160
    SHARE_ROWS = 10,         -- timers on one page of the share window
    CAST_MS = 4000,          -- a cast this recent explains what happened to the pack
}

local state = {
    -- {id, name, hi, lo, secs, lon, lat, x, y, z, told, warned, kind}, a pack
    -- also {pack = its item name, where = back / ground / stored, ghi, glo =
    -- when it is gone from the ground, exact = the time was told by the game}
    timers = {},
    packs = {},              -- {name, secs}: packs that get a timer by themselves
    offers = true,           -- codes of others in the chat are offered
    recordKey = "ctrl",      -- pressed twice over an object: its timer starts (shift / ctrl / alt / off)
    lifeSeconds = false,     -- the game's lifeSpan of an item was seen to run in seconds
    -- how long a pack of this name lies on the ground: {name, secs}, learned
    lies = {{name = "Fish Food Supply Pack", secs = 900}},
    places = {},             -- marks without a time (scarecrows): {id, name, lon, lat, x, y, z, kind}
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
local KINDS = {"clock", "larder", "tree", "stump", "crop", "flower", "geode", "animal", "farm", "pack", "ice"}
local KIND_WORDS = {
    {"pack", "dropped "},
    {"ice", "iceberg", "drift ice", "йсберг"},
    {"farm", "scarecrow", "farm", "garden", "угал", "ферм", "Ферм"},
    {"larder", "larder", "cheese", "honey", "aging", "авес", "сыр", "Сыр", "мед", "Мед"},
    {"stump", "forest", "stump", "trunk", "пен", "Пен", "лес", "Лес"},
    {"tree", "tree", "sapling", "ерев", "аженец"},
    {"geode", "geode", "crystal", "vein", "mine", "ore ", "еод", "руд", "Руд"},
    {"flower", "flower", "rose", "lily", "iris", "herb", "цвет", "Цвет"},
    {"animal", "cow", "goat", "sheep", "chicken", "pig", "duck", "goose", "livestock", "оров", "коз", "Коз", "овц", "Овц"},
    {"crop", "crop", "harvest", "wheat", "barley", "rice", "corn", "potato", "seed", "рожа", "рядк"},
}
local WARNINGS = {{key = "warn5", secs = 300}, {key = "warn10", secs = 600}, {key = "warn60", secs = 3600}}

local ui = {rows = {}, marks = {}, ground = {}}
local alive = true
local idSuffix, instanceId = "", ""
local lastOwnerCheckMs = -100000
local hover = nil            -- {name, secs, ms, spot}: the last object with a time pointed at
local pointed = nil          -- {name, secs, ms, mx, my, spot}: the last object of any kind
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

-- A pack on the ground is gone at the end of its own time or of the time on
-- the ground, whichever is first; life = true asks for its own time only.
local function secondsLeft(t, life)
    local hi, lo = nowParts()
    if not hi then return nil end
    local left = (t.hi - hi) * C.SPLIT + (t.lo - lo)
    if t.ghi and not life then left = math.min(left, (t.ghi - hi) * C.SPLIT + (t.glo - lo)) end
    return left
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

-- A pack on the ground has two times: until it is gone from there, and its own.
local function groundLeft(t)
    local hi, lo = nowParts()
    if not hi or not t.ghi then return nil end
    return (t.ghi - hi) * C.SPLIT + (t.glo - lo)
end

local function bothTimes(t, words)
    local ground, life = groundLeft(t), secondsLeft(t, true)
    if not ground or not life then return timeText(t) end
    if words then return "on the ground " .. short(ground) .. ", in all " .. short(life), false end
    return short(ground) .. " / " .. short(life), false
end

-- ============================================================ storage

local function ownedByOther()
    local ok, onDisk = pcall(api.File.Read, api.File, OWNER_FILE)
    return ok and type(onDisk) == "table" and onDisk.owner ~= nil and tostring(onDisk.owner) ~= instanceId
end

local function hideAll()
    for _, w in ipairs({ui.hud, ui.form, ui.alert, ui.toast, ui.map, ui.holder, ui.mapList, ui.share, ui.offer, ui.board}) do
        pcall(function() w:Show(false) end)
    end
    for _, label in ipairs(ui.ground) do pcall(function() label.win:Show(false) label.below:Show(false) end) end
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

-- How long a pack of this name lies on the ground: told by its description or
-- by the tooltip of one that was put down here. True: that was news.
function ui.learnGround(name, secs)
    for _, p in ipairs(state.lies) do
        if p.name == name then
            local news = p.secs ~= secs
            p.secs = secs
            return news
        end
    end
    state.lies[#state.lies + 1] = {name = name, secs = secs}
    return true
end

function ui.groundSecs(name)
    for _, p in ipairs(state.lies) do if p.name == name then return p.secs end end
    return C.GROUND_SECS
end

local function load()
    local ok, loaded = pcall(api.File.Read, api.File, DATA_FILE)
    if not ok or type(loaded) ~= "table" then ok, loaded = pcall(api.File.Read, api.File, OLD_DATA_FILE) end
    if not ok or type(loaded) ~= "table" then return end
    for key, value in pairs(state) do
        if type(value) ~= "table" and type(loaded[key]) == type(value) then state[key] = loaded[key] end
    end
    if state.zoom < 0 or state.zoom > 6 then state.zoom = 1 end
    if loaded.mapSize == 3 and not loaded.mapW then state.mapW, state.mapH = 980, 1051 end   -- 1.1.0
    for _, t in ipairs(type(loaded.timers) == "table" and loaded.timers or {}) do
        if type(t) == "table" and tonumber(t.hi) and tonumber(t.lo) then
            local id = tonumber(t.id) or state.nextId
            state.nextId = math.max(state.nextId, id + 1)
            state.timers[#state.timers + 1] = {id = id, name = cleanName(t.name), hi = tonumber(t.hi), lo = tonumber(t.lo),
                secs = tonumber(t.secs) or 0, lon = tonumber(t.lon), lat = tonumber(t.lat),
                x = tonumber(t.x), y = tonumber(t.y), z = tonumber(t.z), told = t.told == true,
                from = type(t.from) == "string" and t.from or nil,
                warned = tonumber(t.warned), kind = goodKind(t.kind, cleanName(t.name)),
                pack = type(t.pack) == "string" and t.pack or nil, where = t.where, exact = t.exact == true or nil, spot = t.spot == true or nil, fragile = t.fragile == true or nil,
                ghi = tonumber(t.ghi) and tonumber(t.glo) and tonumber(t.ghi), glo = tonumber(t.glo), gsecs = tonumber(t.gsecs)}
        end
    end
    for _, t in ipairs(type(loaded.places) == "table" and loaded.places or {}) do
        if type(t) == "table" and (tonumber(t.lon) and tonumber(t.lat) or tonumber(t.x) and tonumber(t.y)) then
            local id = tonumber(t.id) or state.nextId
            state.nextId = math.max(state.nextId, id + 1)
            state.places[#state.places + 1] = {id = id, name = cleanName(t.name), lon = tonumber(t.lon), lat = tonumber(t.lat),
                x = tonumber(t.x), y = tonumber(t.y), z = tonumber(t.z), kind = goodKind(t.kind, cleanName(t.name))}
        end
    end
    for _, p in ipairs(type(loaded.packs) == "table" and loaded.packs or {}) do
        if type(p) == "table" and type(p.name) == "string" and tonumber(p.secs) then
            state.packs[#state.packs + 1] = {name = p.name, secs = tonumber(p.secs)}
        end
    end
    for _, p in ipairs(type(loaded.lies) == "table" and loaded.lies or {}) do
        if type(p) == "table" and type(p.name) == "string" and tonumber(p.secs) then ui.learnGround(p.name, tonumber(p.secs)) end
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
    if not t.lon and not ui.noSextant then       -- what the game says instead, once
        ui.noSextant = true
        local ok, s = pcall(function() return api.Map:GetPlayerSextants() end)
        local parts = {}
        if ok and type(s) == "table" then for k, v in pairs(s) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end end
        ui.notePack("no sextant here: " .. tostring(s) .. " " .. table.concat(parts, " "))
    end
end

-- Some areas have no sextant. There only the world place is known, and its
-- zero point jumps by 1024 m as you travel: differences are taken within that.
local function jump(d)
    return (d + C.ORIGIN / 2) % C.ORIGIN - C.ORIGIN / 2
end

-- Metres between two places, nil when they cannot be compared.
local function apart(a, b)
    local dx, dy
    if a.lon and b.lon then dx, dy = (a.lon - b.lon) * C.SEC_M, (a.lat - b.lat) * C.SEC_M
    elseif not a.lon and not b.lon and a.x and b.x then dx, dy = jump(a.x - b.x), jump(a.y - b.y)
    else return nil end
    return math.sqrt(dx * dx + dy * dy)
end

-- The world place under the mouse, taken as being at your height: the client
-- only turns places into screen points, so the point is searched by steps.
local function cursorSpot()
    local okMouse, mx, my = pcall(function() return api.Input:GetMousePos() end)
    mx, my = tonumber(okMouse and mx), tonumber(okMouse and my)
    local px, py, pz = worldPos()
    if not mx or not my or not px then return nil end
    local function screen(x, y)
        local ok, sx, sy, depth = pcall(function() return X2Util:ConvertWorldToScreen(x, y, pz) end)
        sx, sy, depth = tonumber(ok and sx), tonumber(ok and sy), tonumber(ok and depth)
        if sx and sy and depth and depth > 0.2 then return sx, sy end
    end
    local x, y = px, py
    for _ = 1, 20 do
        local sx, sy = screen(x, y)
        local ax, ay = screen(x + 0.5, y)
        local bx, by = screen(x, y + 0.5)
        if not sx or not ax or not bx then return nil end
        local ex, ey = mx - sx, my - sy
        if ex * ex + ey * ey < 9 then
            local dx, dy = x - px, y - py
            if dx * dx + dy * dy > C.CURSOR_RANGE * C.CURSOR_RANGE then return nil end
            return {x = x, y = y, z = pz, dx = dx, dy = dy}
        end
        ax, ay, bx, by = (ax - sx) * 2, (ay - sy) * 2, (bx - sx) * 2, (by - sy) * 2
        local det = ax * by - bx * ay
        if det > -0.01 and det < 0.01 then return nil end
        local stepX, stepY = (ex * by - bx * ey) / det, (ax * ey - ex * ay) / det
        local far = math.sqrt(stepX * stepX + stepY * stepY)
        if far > 8 then stepX, stepY = stepX * 8 / far, stepY * 8 / far end
        x, y = x + stepX, y + stepY
    end
    return nil
end

-- Up to 1.4.0 a timer stood where you stood, so the same object recorded again
-- became a second one. Same name, same end, a little apart: the newer stays.
function ui.mergeOld()
    for i = #state.timers, 1, -1 do
        local t = state.timers[i]
        for _, o in ipairs(state.timers) do
            if o.id > t.id and o.name == t.name and not (o.pack or t.pack or o.from or t.from or o.spot or t.spot) then
                local far = apart(o, t)
                if far and far >= 1 and far < C.SAME_OBJECT and math.abs((o.hi - t.hi) * C.SPLIT + o.lo - t.lo) <= 2 then
                    table.remove(state.timers, i)
                    break
                end
            end
        end
    end
end

-- The place of an object pointed at: where the mouse was, else where you are.
local function placeAtSpot(t, spot)
    placeHere(t)
    if not spot then return end
    t.spot = true                -- the object's own place
    t.lon, t.lat, t.x, t.y, t.z = spot.lon, spot.lat, spot.x, spot.y, spot.z
end

-- For a unit that UnitName does not name: by its number, else by its buff.
function ui.targetName()
    local ok, id = pcall(function() return api.Unit:GetUnitId("target") end)
    if not ok or not id then return nil end
    local okName, name = pcall(function() return api.Unit:GetUnitNameById(id) end)
    if okName and type(name) == "string" and name ~= "" then return name end
    local okInfo, info = pcall(function() return api.Unit:GetUnitInfoById(id) end)
    if okInfo and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then return info.name end
    local _, own = ui.iceLife("no name")
    return own and "Drift Ice" or nil
end

-- The unit you have targeted (an iceberg, say): its name and its place, from
-- how far it is from you in the world. No place = the game does not tell it.
local function targetSpot()
    local ok, name = pcall(function() return api.Unit:UnitName("target") end)
    if not ok or type(name) ~= "string" or name == "" then name = ui.targetName() end
    if not name then return nil end
    local okMe, me = pcall(function() return api.Unit:UnitName("player") end)
    if okMe and me == name then return nil end
    name = cleanName(name)
    local okPos, a, b, c = pcall(function() return api.Unit:UnitWorldPosition("target") end)
    if type(a) == "table" then a, b, c = a.x or a[1], a.y or a[2], a.z or a[3] end
    a, b, c = tonumber(okPos and a), tonumber(okPos and b), tonumber(okPos and c)
    local px, py = worldPos()
    local lon, lat = sextant()
    if not (a and b and c and px) or (a == 0 and b == 0) then return name end
    local dx, dy = a - px, b - py
    if dx * dx + dy * dy > 1000 * 1000 then return name end
    return name, {x = a, y = b, z = c, lon = lon and lon + dx / C.SEC_M, lat = lon and lat + dy / C.SEC_M}
end

function ui.isIce(name)
    name = name:lower()
    return name:find("iceberg", 1, true) ~= nil or name:find("drift ice", 1, true) ~= nil
end

-- How long the targeted ice still stands: the time left of its own buff, else
-- of its longest one. timeLeft is in milliseconds. The second result: it has
-- the buff of drift ice.
function ui.iceLife(name)
    local okCount, count = pcall(function() return api.Unit:UnitBuffCount("target") end)
    count = math.min(tonumber(okCount and count) or 0, C.MAX_BUFFS)
    local best, own, seen = nil, false, {}
    for i = 1, count do
        local ok, buff = pcall(function() return api.Unit:UnitBuff("target", i) end)
        if ok and type(buff) == "table" then
            local left = (tonumber(buff.timeLeft) or 0) / 1000
            seen[#seen + 1] = tostring(buff.buff_id) .. "=" .. tostring(buff.timeLeft)
            if left <= 0 or left > C.PACK_DAY then left = nil end
            if tonumber(buff.buff_id) == C.ICE_BUFF then own, best = true, left or best break end
            if left and (not best or left > best) then best = left end
        end
    end
    if ui.iceNoted ~= name then
        ui.iceNoted = name
        ui.notePack("target '" .. name .. "' buffs: " .. (#seen > 0 and table.concat(seen, " ") or "none"))
    end
    return best, own
end

-- The targeted ice in the form of an object pointed at, or nil.
function ui.targetIce()
    local name, spot = targetSpot()
    if not name then return nil end
    local life, own = ui.iceLife(name)
    if not own and not ui.isIce(name) then return nil end
    return {name = name, secs = life, ms = nowMs(), spot = spot, ice = true}
end

local function findTimer(id)
    for i, t in ipairs(state.timers) do
        if t.id == id then return t, i end
    end
end

-- A timer or a place without a time, and the list it is in.
local function findAny(id)
    local t, i = findTimer(id)
    if t then return t, i, state.timers end
    for n, place in ipairs(state.places) do
        if place.id == id then return place, n, state.places end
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

-- For the lists: packs of one kind that are in the same state share a line,
-- the one with the least time; n tells how many they are.
local function grouped(list)
    local out, seen = {}, {}
    for _, e in ipairs(list) do
        local key = e.t.pack and e.t.pack .. "|" .. tostring(e.t.where)
        local first = key and seen[key]
        local ground, life = groundLeft(e.t), secondsLeft(e.t, true) or 0
        if first then
            first.n = first.n + 1
            first.life = math.min(first.life, life)
            if ground then first.ground = math.min(first.ground, ground) end
        else
            local line = {t = e.t, left = e.left, n = 1, life = life, ground = ground}
            if key then seen[key] = line end
            out[#out + 1] = line
        end
    end
    return out
end

-- As shown: packs on the ground take a second line, for the time there.
local function lines(list)
    local out = {}
    for _, e in ipairs(grouped(list)) do
        out[#out + 1] = e
        if e.ground then out[#out + 1] = {t = e.t, left = e.ground, n = 1, sub = true} end
    end
    return out
end

local function lineTime(e)
    if e.sub then return short(e.left), false end
    if e.ground then return short(e.life), false end
    return timeText(e.t)
end

local function lineName(e, cutTo)
    if e.sub then return "- on the ground" end
    if e.n < 2 then return cutTo(e.t.name, 15) end
    return cutTo(e.t.name, 11) .. " x" .. e.n
end

local function countTimers(packs)
    local n = 0
    for _, t in ipairs(state.timers) do if (t.pack ~= nil) == packs then n = n + 1 end end
    return n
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

-- How wide a text is drawn at most, for what lies under or around it.
local function textWidth(label, text, perLetter)
    local ok, w = pcall(function() return label.style:GetTextWidth(text) end)
    local _, letters = text:gsub("[^\128-\191]", "")
    -- what the client says is too little for outlined texts
    return math.ceil(math.max(tonumber(ok and w) or 0, letters * perLetter))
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

-- The pack on your back when it has no timer yet.
local onBack = nil           -- {name, timer id}, set by the part about packs
local function freePack()
    return onBack and onBack.pack and not (onBack.id and findTimer(onBack.id)) and onBack.name or nil
end

local function useHover()
    local left = hoverLeft()
    ui.formPack = nil
    if not left then return false end
    ui.edits.ht_name:SetText(hover.name)
    ui.formKind = nil
    fillTime(left)
    ui.formExact = {secs = left, ms = nowMs(), text = nil, spot = hover.spot}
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
    ui.formShown = false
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
    local _, i, from = findAny(id)
    if i then table.remove(from, i) end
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
    local unchanged = exact and exact.running and exact.text == typed()
    if secs <= 0 then return log("Set the time: days, hours or minutes.") end
    if secs > C.MAX_SECONDS then return log("180 days at most.") end
    local hi, lo = dueIn(secs)
    if not hi then return log("The game clock does not answer, try again.") end
    local t, index, from = nil, nil, nil
    if ui.formId then t, index, from = findAny(ui.formId) end
    if from ~= state.timers then            -- new, or a place that gets a time
        if countTimers(false) >= C.MAX_TIMERS then return log("Too many timers: remove one first.") end
        if t then
            table.remove(from, index)
        else
            t = {id = state.nextId}
            state.nextId = state.nextId + 1
            placeAtSpot(t, ui.formSpot or exact and exact.spot)
        end
        state.timers[#state.timers + 1] = t
    end
    t.name = cleanName(ui.edits.ht_name:GetText())
    t.kind = formKind()
    -- a running timer only renamed keeps its time, and its full one for "Again"
    if not unchanged then
        t.hi, t.lo, t.told = hi, lo, false
        t.secs = math.floor(secs + 0.5)
        skipWarnings(t, secs)
        if ui.formPack and ui.formPack == freePack() then
            ui.trackPack(t, ui.formPack)
        elseif not t.pack then
            remember(t.name, t.secs, t.kind)
        end
    end
    save()
    closeForm()
    log(t.name .. (t.pack and ": time left " or ": ready in ") .. short(secs) .. ((t.lon or t.pack) and "" or " (no coordinates here: shown on the ground, not on the map)"))
    refresh()
end

-- Only a mark on the map: a scarecrow, a house, a spot to come back to.
local function savePlace()
    local t, index, from = nil, nil, nil
    if ui.formId then t, index, from = findAny(ui.formId) end
    if from ~= state.places then
        if #state.places >= C.MAX_PLACES then return ui.say("Too many places: remove one first") end
        if not t then
            t = {id = state.nextId}
            placeAtSpot(t, ui.formSpot or ui.formExact and ui.formExact.spot)
        end
        if not t.lon and not t.x then return ui.say("The game does not tell the place here, try again") end
        if from then table.remove(from, index) else state.nextId = state.nextId + 1 end
        t.hi, t.lo, t.secs, t.told, t.warned = nil, nil, nil, nil, nil
        state.places[#state.places + 1] = t
    end
    local typedName = ui.edits.ht_name:GetText()
    t.name = tostring(typedName or ""):match("%S") and cleanName(typedName) or "Scarecrow"
    t.kind = ui.formKind or guessKind(t.name)
    if t.kind == "clock" and not ui.formKind then t.kind = "farm" end
    save()
    closeForm()
    log(t.name .. ": marked on the map.")
    ui.say(t.lon and "Marked on the map: " .. cut(t.name, 24) or cut(t.name, 16) .. ": on the ground only, no map here")
    refresh()
end

-- The form for the unit you have targeted: its name, place and, for ice, time.
function ui.fillTarget()
    local name, spot = targetSpot()
    if not name then return end
    ui.notePack("target '" .. name .. "' " .. (spot and string.format("%.0f %.0f %.0f", spot.x, spot.y, spot.z) or "has no place"))
    ui.edits.ht_name:SetText(name)
    ui.formExact, ui.formKind, ui.formPack, ui.formSpot = nil, nil, nil, spot
    local life, ice = ui.iceLife(name)
    ice = ice or ui.isIce(name)
    if ice then ui.formKind = "ice" else life = nil end
    local secs = life or ice and C.ICEBERG_SECS or 0
    for _, r in ipairs(state.recent) do
        if r.name == name then
            if not ice then secs, ui.formKind = r.secs, r.kind end
            break
        end
    end
    fillTime(secs)
    if life then ui.formExact = {secs = life, ms = nowMs(), text = typed(), spot = spot} end
    ui.placeLabel:SetText(spot and "Place: " .. cut(name, 20) or "Place unknown, so where you stand")
    refreshKinds()
end

local FORM_W, FORM_H = 330, 428
local share = {}             -- timers for others, defined below
local board = {}             -- the full list, too

local function createForm()
    local win = makeWindow("ht_form", FORM_W, FORM_H, screenMiddle(FORM_W), 220)
    ui.form = win
    ui.formTitle = makeLabel(win, "ht_form_title", "", 14, 8, 250, 24, 18)
    makeHandle(win, "ht_form_drag", FORM_W - 40, 36)
    makeButton(win, "ht_form_x", "X", FORM_W - 34, 6, 27, 27, closeForm)
    makeButton(win, "ht_form_share", "Share", FORM_W - 102, 6, 62, 27, function() share.open(ui.formId) end)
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
        local x = 12 + (i - 1) * 28
        local frame = win:CreateColorDrawable(0.75, 0.2, 0.05, 0.9, "background")
        frame:SetExtent(28, 30)
        frame:AddAnchor("TOPLEFT", win, x - 1, 136)
        ui.kindFrames[i] = frame
        local picture = makePicture(win, "ht_kind_p" .. i, x, 138, 26)
        setPicture(picture, kind)
        picture:Show(true)
        -- a button without a skin over the picture takes the click
        local button = win:CreateChildWidget("button", "ht_kind" .. i .. idSuffix, 0, true)
        button:SetExtent(28, 30)
        button:RemoveAllAnchors()
        button:AddAnchor("TOPLEFT", win, x - 1, 136)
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
        if useHover() then ui.formExact.text = typed() return end
        local name = freePack()
        if not name then return end
        ui.edits.ht_name:SetText(name)
        fillTime(C.PACK_SECS)
        ui.formExact, ui.formKind, ui.formPack = nil, "pack", name
        refreshKinds()
    end)
    ui.placeLabel = makeLabel(win, "ht_place", "", 14, 242, FORM_W - 110, 20, 13)
    ui.hereButton = makeButton(win, "ht_here", "Move here", FORM_W - 94, 238, 80, 26, function()
        local t = ui.formId and findAny(ui.formId)
        if not t then return end
        placeHere(t)
        save()
        log(t.name .. ": the place is where you stand now.")
        refresh()
    end)
    -- a new timer or mark goes to the targeted unit instead of to you
    ui.targetButton = makeButton(win, "ht_target", "At target", FORM_W - 94, 238, 80, 26, ui.fillTarget)
    makeButton(win, "ht_save", "Start", 14, 278, 146, 30, saveForm)
    ui.mapButton = makeButton(win, "ht_form_map", "On the map", 170, 278, 146, 30, function() showMap(ui.formId) end)
    ui.removeButton = makeButton(win, "ht_remove", "Remove", 14, 316, 146, 30, function()
        if not ui.formId then return end
        if not ui.removeAsked then
            ui.removeAsked = true
            ui.removeButton:SetText("Sure? Click again")
            return
        end
        -- packs that share a line go together
        local t = findTimer(ui.formId)
        for i = #state.timers, 1, -1 do
            local o = state.timers[i]
            if t and t.pack and o ~= t and o.pack == t.pack and o.where == t.where then table.remove(state.timers, i) end
        end
        -- removed while it is on your back: this kind is not timed any more
        for i = #state.packs, 1, -1 do
            if t and t.where == "back" and state.packs[i].name == t.pack then table.remove(state.packs, i) end
        end
        removeTimer(ui.formId)
        closeForm()
    end)
    makeButton(win, "ht_place_only", "Place, no timer", 170, 316, 146, 30, savePlace)
    makeLabel(win, "ht_l_warn", "Warn before:", 14, 358, 90, 20, 14)
    ui.warnButtons = {}
    for i, w in ipairs({{"warn60", "1 h"}, {"warn10", "10 min"}, {"warn5", "5 min"}}) do
        ui.warnButtons[w[1]] = makeButton(win, "ht_" .. w[1], "", 104 + (i - 1) * 72, 354, 70, 26, function()
            state[w[1]] = not state[w[1]]
            save()
            ui.setWarnTexts()
        end)
    end
    makeLabel(win, "ht_l_key", "Record what is pointed at:", 14, 390, 180, 20, 14)
    ui.keyButton = makeButton(win, "ht_key", "", 200, 386, 116, 26, function()
        local nextKey = {ctrl = "shift", shift = "alt", alt = "off", off = "ctrl"}
        state.recordKey = nextKey[state.recordKey] or "ctrl"
        save()
        ui.setWarnTexts()
    end)
    ui.setWarnTexts = function()
        local titles = {ctrl = "Ctrl twice", shift = "Shift twice", alt = "Alt twice"}
        ui.keyButton:SetText(titles[state.recordKey] or "Off")
        for key, text in pairs({warn60 = "1h", warn10 = "10m", warn5 = "5m"}) do
            ui.warnButtons[key]:SetText(text .. (state[key] and ": On" or ": Off"))
        end
    end
    win:Show(false)
end

local function openForm(id)
    if not ui.form then createForm() end
    local t = id and findAny(id)
    ui.formId = t and id or nil
    ui.formSpot, ui.iceFilled = nil, false
    ui.formExact, ui.removeAsked, ui.formKind, ui.formPack = nil, nil, t and t.kind or nil, nil
    ui.setWarnTexts()
    ui.formTitle:SetText(not t and "New timer" or t.hi and "Timer" or "Place")
    local same = 0
    for _, o in ipairs(state.timers) do
        if t and t.pack and o.pack == t.pack and o.where == t.where then same = same + 1 end
    end
    ui.removeButton:SetText(same > 1 and "Remove " .. same or "Remove")
    ui.removeButton:Show(t ~= nil)
    ui.mapButton:Show(t ~= nil and t.lon ~= nil)
    ui.hereButton:Show(t ~= nil)
    ui.placeLabel:SetText(t and t.pack and (t.where == "ground" and "Lies on the ground" or t.where == "back" and "On your back"
        or "Put away (vehicle, storage)") or t and t.from and "Place: told by " .. cut(t.from, 14) or t and "Place: where it was made" or "Place: where you stand now")
    for i, b in ipairs(ui.recentButtons) do
        b:SetText(state.recent[i] and cut(state.recent[i].name, 9) or "")
        b:Show(state.recent[i] ~= nil)
    end
    if t then
        ui.edits.ht_name:SetText(t.name)
        local left = t.hi and secondsLeft(t, true) or 0
        -- still running: the time left; ready: the full time again
        fillTime(left > 0 and left or t.secs or 0)
        if left > 0 then ui.formExact = {secs = left, ms = nowMs(), text = typed(), running = true} end
    elseif ui.targetIce() then
        ui.iceFilled = true
        ui.fillTarget()                      -- ice is targeted for a reason: no button needed
    elseif useHover() then
        ui.formExact.text = typed()
    else
        ui.edits.ht_name:SetText("")
        fillTime(0)
    end
    ui.form:Show(true)
    ui.formShown = true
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

ui.say = showToast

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
                        -- packs made one after another are told once
                        local key = t.pack and t.pack .. w.key .. tostring(t.where)
                        ui.packTold = ui.packTold or {}
                        local again = key and ui.packTold[key] and nowMs() - ui.packTold[key] < 300000
                        local lies = t.ghi and groundLeft(t) <= left     -- which of its two times it is
                        if state[w.key] and not again then
                            if key then ui.packTold[key] = nowMs() end
                            if first then more = more + 1 else first = t.name .. (lies and " on the ground" or "") .. " in " .. short(left) end
                            log(t.name .. (t.pack and (lies and " on the ground: gone in " or " spoils in ") or " will be ready in ") .. short(left))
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

-- A pack whose time is up is simply gone: a line, a sound, no window.
local function checkPacks()
    local gone, more = nil, 0
    for i = #state.timers, 1, -1 do
        local t = state.timers[i]
        local left = t.pack and secondsLeft(t)
        if left and left <= 0 then
            table.remove(state.timers, i)
            if gone then more = more + 1 else gone = t.name end
            log(t.name .. ": its time is up.")
        end
    end
    if gone then
        save()
        showToast("Time is up: " .. gone .. (more > 0 and string.format("  (+%d more)", more) or ""))
        playSound("ranking")
    end
end

local function checkReady()
    checkPacks()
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
    ui.hudTitle = makeLabel(win, "ht_hud_title", "", 8, 5, 84, 20, 14, nil, light)
    makeHandle(win, "ht_hud_drag", 92, HEAD_H, function(x, y) state.x, state.y = x, y end)
    makeButton(win, "ht_add", "+", 94, 2, 28, 26, function() openForm(nil) end)
    makeButton(win, "ht_hud_list", "List", 123, 2, 44, 26, function() board.toggle() end)
    makeButton(win, "ht_map_open", "Map", 168, 2, 45, 26, function()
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
    -- below the last line, when there are more: opens the full list
    ui.moreLabel = makeLabel(win, "ht_hud_more", "", 30, HEAD_H + C.ROWS * ROW_H + 2, 180, 20, 13, nil, light)
    ui.moreButton = win:CreateChildWidget("button", "ht_hud_more_b" .. idSuffix, 0, true)
    ui.moreButton:SetExtent(HUD_W, ROW_H)
    ui.moreButton:AddAnchor("TOPLEFT", win, 0, HEAD_H + C.ROWS * ROW_H)
    ui.moreButton:SetHandler("OnClick", guarded(function() if not board.shown then board.toggle() end end))
    win:Show(true)
end

local function refreshHud(list)
    list = lines(list)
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
        setShown(row.open, e ~= nil and not e.sub)
        setShown(row.picture, e ~= nil and not e.sub)
        if e then
            row.id = e.t.id
            local text, isReady = lineTime(e)
            setPicture(row.picture, e.t.kind, isReady)
            setText(row.name, lineName(e, cut))
            setText(row.time, text)
            local key = isReady and "ready" or (e.sub or (e.ground and e.life or e.left) < 600) and "soon" or "plain"
            local r, g, b = 1, 1, 1
            if key == "ready" then r, g, b = 0.4, 1, 0.4 elseif key == "soon" then r, g, b = 1, 0.75, 0.2 end
            setColor(row.time, key, r, g, b)
            -- pointed at on the map: found in the list too
            if state.mapOpen and ui.mapHover == e.t.id then key, r, g, b = "hover", 0.5, 0.85, 1 end
            setColor(row.name, key, r, g, b)
        end
    end
    local more = 0
    if not state.compact then for i = C.ROWS + 1, #list do if not list[i].sub then more = more + 1 end end end
    setShown(ui.moreLabel, more > 0)
    setShown(ui.moreButton, more > 0)
    if more > 0 then setText(ui.moreLabel, "and " .. more .. " more: show all") end
    local height = HEAD_H + (count + (more > 0 and 1 or 0)) * ROW_H + (count > 0 and 4 or 0)
    if ui.hudHeight ~= height then
        ui.hudHeight = height
        ui.hud:SetExtent(HUD_W, height)
    end
end

-- ============================================================ sharing

-- Addons cannot write to the chat or to other players, so timers travel as a
-- code: copied from the share window, pasted in the chat (or Discord) by you.
-- Who has this addon gets an offer when such a message appears in the chat.
--   MT1:<entry>/<entry>...:<check>:MT
-- An entry is 19 letters - picture 1, sextant 4 + 4, height 2, end 5 (none = a
-- place), full time in minutes 3 - and the name, left out when it is the same
-- as before. Every number stays below 2^24, exact in the client's floats. The
-- end is unix time, the same for everybody.
share.W, share.H = 400, 436
share.LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
share.HI = 17000             -- unix times are counted from hi = 17000 (2023)
share.chosen, share.page, share.part, share.codes = {}, 1, 1, {}

function share.number(value, letters)
    local out = ""
    value = math.floor(value + 0.5)
    for _ = 1, letters do
        local n = value % 64
        out = share.LETTERS:sub(n + 1, n + 1) .. out
        value = math.floor(value / 64)
    end
    return out
end

function share.value(text)
    local value = 0
    for i = 1, #text do value = value * 64 + share.LETTERS:find(text:sub(i, i), 1, true) - 1 end
    return value
end

function share.check(body)
    local sum = 7
    for i = 1, #body do sum = (sum * 31 + body:byte(i)) % 4093 end
    return share.number(sum, 2)
end

-- "/" and ":" part the code, "|" starts a color in the chat.
function share.name(text)
    return cleanName(cleanName(text):gsub("[/:|]", " "):gsub("%s+", " "))
end

function share.encode(list)
    local entries, codes = {}, {}
    for _, t in ipairs(list) do entries[#entries + 1] = {t = t, name = share.name(t.name)} end
    table.sort(entries, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.t.id < b.t.id
    end)
    local body, last = "", nil
    local function flush()
        if body ~= "" then codes[#codes + 1] = "MT1:" .. body .. ":" .. share.check(body) .. ":MT" end
        body, last = "", nil
    end
    for _, e in ipairs(entries) do
        local t, kind = e.t, 1
        for i, k in ipairs(KINDS) do if k == t.kind then kind = i end end
        local head = share.number(kind, 1)
            .. (t.lon and share.number(t.lon + 648000, 4) .. share.number(t.lat + 324000, 4) or "AAAAAAAA")
            .. share.number(t.z and math.max(1, math.min(4095, t.z + 1000)) or 0, 2)
            .. (t.hi and share.number(math.max(1, math.min(4095, t.hi - share.HI)), 2) .. share.number(t.lo, 3) or "AAAAA")
            .. share.number(math.ceil((t.secs or 0) / 60), 3)
        local piece = head .. (e.name == last and "" or e.name)
        if #body + #piece + 11 > C.CODE_MAX then
            flush()
            piece = head .. e.name
        end
        body, last = body .. (body ~= "" and "/" or "") .. piece, e.name
    end
    flush()
    return codes
end

-- All entries of all codes in a text; the second result: a code was damaged.
function share.decode(text)
    local list, broken = {}, false
    local _, begun = text:gsub("MT1:", "")
    local whole = 0
    for body, check in text:gmatch("MT1:([^:]*):([%w%-_][%w%-_]):MT") do
        whole = whole + 1
        if share.check(body) ~= check then
            broken = true
        else
            local last = "Timer"
            for piece in (body .. "/"):gmatch("([^/]*)/") do
                local head, name = piece:sub(1, 19), piece:sub(20)
                if #head < 19 or head:find("[^%w%-_]") then broken = true break end
                if name ~= "" then last = cut(share.name(name), C.NAME_MAX) end
                local function part(from, to) return share.value(head:sub(from, to)) end
                local e = {name = last, kind = goodKind(KINDS[part(1, 1)], last)}
                local lon, lat, z, hi, lo = part(2, 5), part(6, 9), part(10, 11), part(12, 13), part(14, 16)
                if lon > 0 and lon <= 1296000 and lat <= 648000 then
                    e.lon, e.lat = lon - 648000, lat - 324000
                    if z > 0 then e.z = z - 1000 end
                end
                if hi > 0 and lo < C.SPLIT then e.hi, e.lo, e.secs = hi + share.HI, lo, part(17, 19) * 60 end
                if (e.hi or e.lon) and #list < 200 then list[#list + 1] = e end
            end
        end
    end
    return list, broken or begun > whole
end

-- What of a list is not here yet. A timer that is READY here is renewed by a
-- running one of the same name at the same spot.
function share.fresh(list)
    local new = {}
    for _, e in ipairs(list) do
        local left = e.hi and secondsLeft(e)
        local known = e.hi and (not left or left < -C.PACK_DAY or left > C.MAX_SECONDS)     -- out of date, or nonsense
        for _, o in ipairs(e.hi and state.timers or state.places) do
            local far = o.lon and e.lon and math.max(math.abs(o.lon - e.lon), math.abs(o.lat - e.lat)) * C.SEC_M
                or (o.lon or e.lon) and 1000 or 0
            if not known and not o.pack and share.name(o.name) == e.name and far < 15 then
                local mine = e.hi and secondsLeft(o)
                if not e.hi then known = far < 5
                elseif math.abs(mine - left) <= 90 then known = true
                elseif far < 3 and mine <= 0 then
                    if left > 0 then e.renews = o.id else known = true end
                end
            end
        end
        -- the same thing told twice in one text
        for _, o in ipairs(new) do
            if o.name == e.name and o.lon == e.lon and o.lat == e.lat and o.hi == e.hi and o.lo == e.lo then known = true end
        end
        if not known then new[#new + 1] = e end
    end
    return new
end

function share.add(list, from)
    local new = share.fresh(list)
    local added, noRoom = 0, 0
    for _, e in ipairs(new) do
        local t = e.renews and findTimer(e.renews)
        local full
        if e.hi then full = countTimers(false) >= C.MAX_TIMERS else full = #state.places >= C.MAX_PLACES end
        if not t and full then
            noRoom = noRoom + 1
        else
            if not t then
                t = {id = state.nextId, name = e.name, kind = e.kind, lon = e.lon, lat = e.lat, z = e.z, from = from}
                state.nextId = state.nextId + 1
                local into = e.hi and state.timers or state.places
                into[#into + 1] = t
            end
            if e.hi then
                local left = secondsLeft(e)
                t.hi, t.lo, t.secs = e.hi, e.lo, e.secs
                t.told = left <= 0             -- ready already: no window about it
                skipWarnings(t, left)
            end
            added = added + 1
        end
    end
    if added > 0 then save() end
    showToast(added == 0 and noRoom == 0 and "Nothing new: you have these already"
        or "Added: " .. added .. (noRoom > 0 and ", no room for " .. noRoom or ""))
    refresh()
end

-- -------- the offer from the chat

function share.heard(speaker, message)
    if not state.offers or type(message) ~= "string" or not message:find("MT1:", 1, true) then return end
    local list, broken = share.decode(message)
    speaker = type(speaker) == "string" and speaker ~= "" and share.name(speaker) or "Somebody"
    if broken then log("A timer code from " .. speaker .. " did not arrive whole.") end
    local new = share.fresh(list)              -- your own message has nothing new
    if #new == 0 then return end
    local offer = share.offer
    if offer and offer.from == speaker then    -- the next message of the same share
        for _, e in ipairs(new) do if #offer.list < 200 then offer.list[#offer.list + 1] = e end end
        offer.list = share.fresh(offer.list)
    else
        offer = {from = speaker, list = new}
        share.offer = offer
    end
    if not ui.offer then
        local win = makeWindow("ht_offer", 330, 150, screenMiddle(330), 260)
        ui.offer = win
        makeHandle(win, "ht_offer_drag", 330, 104)
        ui.offerTitle = makeLabel(win, "ht_offer_title", "", 10, 10, 310, 24, 16, ALIGN.CENTER)
        ui.offerLines = {}
        for i = 1, 3 do ui.offerLines[i] = makeLabel(win, "ht_offer_l" .. i, "", 16, 20 + i * 20, 298, 18, 13) end
        makeButton(win, "ht_offer_add", "Add", 14, 110, 146, 30, function()
            local o = share.offer
            share.offer = nil
            ui.offer:Show(false)
            if o then share.add(o.list, o.from) end
        end)
        makeButton(win, "ht_offer_no", "No", 170, 110, 146, 30, function()
            share.offer = nil
            ui.offer:Show(false)
        end)
    end
    local n = #offer.list
    ui.offerTitle:SetText(cut(offer.from, 16) .. " shares " .. (n == 1 and "a timer" or n .. " timers"))
    for i, label in ipairs(ui.offerLines) do
        local e = offer.list[i]
        local text = e and cut(e.name, 24) .. (e.hi and "  " .. timeText(e) or "  (place)") or ""
        if i == 3 and n > 3 then text = "and " .. (n - 2) .. " more" end
        label:SetText(text)
    end
    ui.offer:Show(true)
end

-- -------- the window: what to share, its code, a code of somebody else

function share.items()
    local list = {}
    for _, e in ipairs(sorted()) do if not e.t.pack then list[#list + 1] = e.t end end
    for _, place in ipairs(state.places) do if place.lon then list[#list + 1] = place end end
    return list
end

-- Shows the page and the code; again = the choice changed, so the code too.
function share.refresh(again)
    if not share.shown then return end
    local list = share.items()
    local pages = math.max(1, math.ceil(#list / C.SHARE_ROWS))
    share.page = math.max(1, math.min(pages, share.page))
    for i, row in ipairs(ui.shareRows) do
        local t = list[(share.page - 1) * C.SHARE_ROWS + i]
        row.id = t and t.id or nil
        for _, part in ipairs({row.mark, row.picture, row.name, row.time, row.button}) do setShown(part, t ~= nil) end
        if t then
            local text, isReady = "place", false
            if t.hi then text, isReady = timeText(t) end
            local on = share.chosen[t.id]
            setText(row.mark, on and "[x]" or "[  ]")
            setPicture(row.picture, t.kind, isReady)
            setText(row.name, cut(t.name, 26))
            setText(row.time, text)
            for _, label in ipairs({row.mark, row.name, row.time}) do
                if on then setColor(label, "plain", INK[1], INK[2], INK[3]) else setColor(label, "dim", 0.5, 0.43, 0.32) end
            end
        end
    end
    setText(ui.sharePage, share.page .. " / " .. pages)
    if again then
        local picked = {}
        for _, t in ipairs(list) do if share.chosen[t.id] then picked[#picked + 1] = t end end
        share.count, share.codes = #picked, share.encode(picked)
    end
    share.part = math.max(1, math.min(#share.codes, share.part))
    local parts = #share.codes
    setText(ui.shareTitle, parts == 0 and "Choose what to share"
        or "Code for " .. share.count .. (parts > 1 and ", message " .. share.part .. " of " .. parts or ""))
    setShown(ui.sharePrev, parts > 1)
    setShown(ui.shareNext, parts > 1)
    -- typed into by mistake: put back
    local code = share.codes[share.part] or ""
    if ui.edits.ht_share_code:GetText() ~= code then ui.edits.ht_share_code:SetText(code) end
end

function share.close()
    share.shown = false
    clearFocus()
    if ui.share then ui.share:Show(false) end
end

function share.create()
    local W = share.W
    local win = makeWindow("ht_share", W, share.H, screenMiddle(W), 180)
    ui.share = win
    makeLabel(win, "ht_share_head", "Share timers", 14, 8, 200, 24, 18)
    makeHandle(win, "ht_share_drag", W - 40, 36)
    makeButton(win, "ht_share_x", "X", W - 34, 6, 27, 27, share.close)
    local function choose(all)
        share.chosen, share.part = {}, 1
        if all then for _, t in ipairs(share.items()) do if t.hi then share.chosen[t.id] = true end end end
        share.refresh(true)
    end
    makeButton(win, "ht_share_all", "All", 14, 40, 60, 26, function() choose(true) end)
    makeButton(win, "ht_share_none", "None", 78, 40, 60, 26, function() choose(false) end)
    makeButton(win, "ht_share_up", "<", W - 130, 40, 30, 26, function() share.page = share.page - 1 share.refresh(false) end)
    ui.sharePage = makeLabel(win, "ht_share_page", "", W - 98, 44, 50, 20, 14, ALIGN.CENTER)
    makeButton(win, "ht_share_down", ">", W - 46, 40, 30, 26, function() share.page = share.page + 1 share.refresh(false) end)
    ui.shareRows = {}
    for i = 1, C.SHARE_ROWS do
        local y = 50 + i * 22
        local row = {
            mark = makeLabel(win, "ht_share_m" .. i, "", 16, y + 2, 26, 18, 13),
            picture = makePicture(win, "ht_share_p" .. i, 44, y + 1, 20),
            name = makeLabel(win, "ht_share_n" .. i, "", 70, y + 2, 220, 18, 13),
            time = makeLabel(win, "ht_share_t" .. i, "", W - 90, y + 2, 76, 18, 13),
        }
        row.button = win:CreateChildWidget("button", "ht_share_b" .. i .. idSuffix, 0, true)
        row.button:SetExtent(W - 28, 22)
        row.button:AddAnchor("TOPLEFT", win, 14, y)
        row.button:SetHandler("OnClick", guarded(function()
            if not row.id then return end
            share.chosen[row.id] = not share.chosen[row.id] or nil
            share.refresh(true)
        end))
        ui.shareRows[i] = row
    end
    ui.shareTitle = makeLabel(win, "ht_share_title", "", 14, 302, 250, 20, 14)
    ui.sharePrev = makeButton(win, "ht_share_prev", "<", W - 80, 298, 30, 26, function() share.part = share.part - 1 share.refresh(false) end)
    ui.shareNext = makeButton(win, "ht_share_next", ">", W - 46, 298, 30, 26, function() share.part = share.part + 1 share.refresh(false) end)
    makeEdit(win, "ht_share_code", 14, 326, W - 28, 400)
    makeLabel(win, "ht_share_hint", "Click it, Ctrl+A, Ctrl+C, then Ctrl+V in the chat.", 14, 354, W - 28, 18, 13)
    makeEdit(win, "ht_share_paste", 14, 398, W - 214, 4000)
    makeLabel(win, "ht_share_l_paste", "Got a code? Paste it here:", 14, 378, 220, 18, 13)
    makeButton(win, "ht_share_add", "Add", W - 194, 396, 58, 30, function()
        local list, broken = share.decode(tostring(ui.edits.ht_share_paste:GetText() or ""))
        if #list == 0 then return showToast(broken and "The code is not whole, copy it again" or "There is no timer code in it") end
        ui.edits.ht_share_paste:SetText("")
        share.add(list, nil)
        if broken then log("One of the codes was not whole.") end
    end)
    ui.offersButton = makeButton(win, "ht_share_offers", "", W - 132, 396, 118, 30, function()
        state.offers = not state.offers
        save()
        ui.offersButton:SetText(state.offers and "From chat: On" or "From chat: Off")
    end)
    ui.offersButton:SetText(state.offers and "From chat: On" or "From chat: Off")
end

-- With a timer: only that one is chosen; with a set of ids: those; else all timers.
share.open = function(id, chosen)
    if not ui.share then share.create() end
    share.chosen, share.page, share.part = {}, 1, 1
    local t = id and findAny(id)
    for i, o in ipairs(share.items()) do
        if t and o.id == id or not t and (chosen and chosen[o.id] or not chosen and o.hi) then
            share.chosen[o.id] = true
            if t then share.page = math.ceil(i / C.SHARE_ROWS) end
        end
    end
    share.shown = true
    ui.share:Show(true)
    share.refresh(true)
end

-- ============================================================ the full list

-- Every timer, pack and place on pages, to look after many of them: how far
-- each is, on the map, open, remove; several chosen ones are removed or shared
-- together.
board.W, board.H, board.ROWS = 480, 440, 14
board.chosen, board.page = {}, 1

function board.items()
    local list = {}
    for _, e in ipairs(sorted()) do list[#list + 1] = e.t end
    for _, place in ipairs(state.places) do list[#list + 1] = place end
    return list
end

function board.where(t, here)
    if t.where == "back" then return "on you" elseif t.where == "stored" then return "stored" end
    local far = apart(t, here)
    if not far then return "-" end
    return far < 1000 and math.floor(far) .. " m" or string.format("%.1f km", far / 1000)
end

-- A second click within 4 s on the same thing does it.
function board.sure(key)
    local asked = board.asked
    if asked and asked.key == key and nowMs() - asked.ms <= 4000 then
        board.asked = nil
        return true
    end
    board.asked = {key = key, ms = nowMs()}
    board.refresh()
    return false
end

function board.asking(key)
    return board.asked and board.asked.key == key and nowMs() - board.asked.ms <= 4000
end

function board.refresh()
    if not board.shown then return end
    local list = board.items()
    local pages = math.max(1, math.ceil(#list / board.ROWS))
    board.page = math.max(1, math.min(pages, board.page))
    local here = {}
    here.lon, here.lat = sextant()
    here.x, here.y = worldPos()
    for i, row in ipairs(ui.boardRows) do
        local t = list[(board.page - 1) * board.ROWS + i]
        row.id = t and t.id or nil
        for _, part in ipairs({row.mark, row.picture, row.name, row.time, row.far, row.button, row.open, row.remove}) do setShown(part, t ~= nil) end
        setShown(row.map, t ~= nil and t.lon ~= nil)
        if t then
            local text, isReady = "place", false
            if t.hi then text, isReady = bothTimes(t) end
            setText(row.mark, board.chosen[t.id] and "[x]" or "[  ]")
            setPicture(row.picture, t.kind, isReady)
            setText(row.name, cut(t.name, 20))
            setText(row.time, text)
            setText(row.far, board.where(t, here))
            setText(row.remove, board.asking(t.id) and "?" or "x")
            for _, label in ipairs({row.mark, row.name, row.time, row.far}) do
                if isReady then setColor(label, "ready", 0, 0.38, 0.05)
                elseif board.chosen[t.id] then setColor(label, "focus", 0.6, 0.05, 0.02)
                else setColor(label, "plain", INK[1], INK[2], INK[3]) end
            end
        end
    end
    local chosen = 0
    for _, t in ipairs(list) do if board.chosen[t.id] then chosen = chosen + 1 end end
    setText(ui.boardTitle, "All timers (" .. #list .. ")")
    setText(ui.boardPage, board.page .. " / " .. pages)
    setShown(ui.boardUp, pages > 1)
    setShown(ui.boardDown, pages > 1)
    setText(ui.boardRemove, board.asking("chosen") and "Sure? Remove " .. chosen or "Remove chosen: " .. chosen)
    setText(ui.boardShare, "Share chosen: " .. chosen)
end

function board.any()
    for _, t in ipairs(board.items()) do if board.chosen[t.id] then return true end end
    return false
end

function board.turn(by)
    board.page = board.page + by
    board.asked = nil
    board.refresh()
end

function board.close()
    board.shown = false
    if ui.board then ui.board:Show(false) end
end

function board.create()
    local W = board.W
    local win = makeWindow("ht_board", W, board.H, screenMiddle(W), 150)
    ui.board = win
    local function wheel(widget)
        widget:SetHandler("OnWheelUp", guarded(function() board.turn(-1) end))
        widget:SetHandler("OnWheelDown", guarded(function() board.turn(1) end))
    end
    wheel(win)
    ui.boardTitle = makeLabel(win, "ht_board_title", "", 14, 8, 200, 24, 18)
    makeHandle(win, "ht_board_drag", W - 40, 36)
    makeButton(win, "ht_board_x", "X", W - 34, 6, 27, 27, board.close)
    ui.boardUp = makeButton(win, "ht_board_up", "<", W - 160, 6, 30, 26, function() board.turn(-1) end)
    ui.boardPage = makeLabel(win, "ht_board_page", "", W - 126, 10, 46, 20, 14, ALIGN.CENTER)
    ui.boardDown = makeButton(win, "ht_board_down", ">", W - 76, 6, 30, 26, function() board.turn(1) end)
    ui.boardRows = {}
    for i = 1, board.ROWS do
        local y = 16 + i * 24
        local row = {
            mark = makeLabel(win, "ht_board_m" .. i, "", 14, y + 3, 26, 18, 13),
            picture = makePicture(win, "ht_board_p" .. i, 42, y + 2, 20),
            name = makeLabel(win, "ht_board_n" .. i, "", 68, y + 3, 140, 18, 13),
            time = makeLabel(win, "ht_board_t" .. i, "", 210, y + 3, 104, 18, 13),
            far = makeLabel(win, "ht_board_d" .. i, "", 316, y + 3, 50, 18, 13),
        }
        row.button = win:CreateChildWidget("button", "ht_board_b" .. i .. idSuffix, 0, true)
        row.button:SetExtent(354, 24)
        row.button:AddAnchor("TOPLEFT", win, 12, y)
        row.button:SetHandler("OnClick", guarded(function()
            if not row.id then return end
            board.chosen[row.id] = not board.chosen[row.id] or nil
            board.asked = nil
            board.refresh()
        end))
        wheel(row.button)
        row.map = makeButton(win, "ht_board_g" .. i, "Map", 368, y, 42, 23, function() if row.id then showMap(row.id) end end)
        row.open = makeButton(win, "ht_board_o" .. i, "...", 411, y, 29, 23, function() if row.id then openForm(row.id) end end)
        row.remove = makeButton(win, "ht_board_r" .. i, "x", 441, y, 27, 23, function()
            if row.id and board.sure(row.id) then removeTimer(row.id) end
        end)
        ui.boardRows[i] = row
    end
    local function choose(test)
        board.chosen, board.asked = {}, nil
        for _, t in ipairs(board.items()) do if test(t) then board.chosen[t.id] = true end end
        board.refresh()
    end
    local y = board.H - 66
    makeLabel(win, "ht_board_l", "Choose:", 14, y + 4, 56, 20, 14)
    makeButton(win, "ht_board_all", "All", 72, y, 60, 26, function() choose(function() return true end) end)
    makeButton(win, "ht_board_ready", "Ready", 136, y, 70, 26, function()
        choose(function(t) return t.hi and (secondsLeft(t) or 1) <= 0 end)
    end)
    makeButton(win, "ht_board_none", "None", 210, y, 60, 26, function() choose(function() return false end) end)
    ui.boardRemove = makeButton(win, "ht_board_remove", "", 14, y + 30, 222, 28, function()
        if not board.any() or not board.sure("chosen") then return end
        for _, from in ipairs({state.timers, state.places}) do
            for i = #from, 1, -1 do
                if board.chosen[from[i].id] then
                    if ui.mapFocus == from[i].id then ui.mapFocus = nil end
                    table.remove(from, i)
                end
            end
        end
        board.chosen = {}
        save()
        refresh()
    end)
    ui.boardShare = makeButton(win, "ht_board_share", "", 244, y + 30, 222, 28, function()
        if board.any() then share.open(nil, board.chosen) end
    end)
end

function board.toggle()
    if board.shown then return board.close() end
    if not ui.board then board.create() end
    board.chosen, board.page, board.asked, board.shown = {}, 1, nil, true
    ui.board:Show(true)
    board.refresh()
end

-- ============================================================ the map

-- Levels of the Open Sat Navigation map picture: size, the part shown and
-- where 0 deg E / 0 deg N lies (its own published constants, per level).
-- The window is sized by its right and lower edges and the corner.
local MAP_W, MAP_H, MAP_TOP = 780, 836, 34
local MIN_W, MIN_H = 540, 280
local GRIP = 18
local TAG_W, TAG_H = 160, 13          -- a timer's text on the map
local function level(texture, w, h, factor, divisor)
    return {texture = texture, w = w, h = h, divisor = divisor, area = (w / factor) * (h / factor),
        zeroX = (2514.2 - (divisor > 1 and 25 or 0)) / divisor, zeroY = 993.2 / divisor,
        perX = 116.44 / divisor / 3600, perY = 115.17 / divisor / 3600}
end
local LEVELS = {
    [0] = level("ns-zoom-1.png", 948, 1017, 1, 4),
    [1] = level("ns-zoom-2.png", 1897, 2023, 3, 2),
    [2] = level("ns-zoom-3.png", 3819, 4047, 5, 1),
    [3] = level("ns-zoom-3.png", 3819, 4047, 9, 1),
    -- the same picture enlarged: blurred, but timers close together part
    -- (20 points of the window are about 48, 24 and 12 m)
    [4] = level("ns-zoom-3.png", 3819, 4047, 18, 1),
    [5] = level("ns-zoom-3.png", 3819, 4047, 36, 1),
    [6] = level("ns-zoom-3.png", 3819, 4047, 72, 1),
}

function ui.findPictures()
    -- 1.8.1 made .dds files of the .png ones: since 1.8.0 that addon lists
    -- its pictures itself, and they are known by their width
    local ok, layout = pcall(require, "WorldSatNav/ui/maplayout")
    local names = {}
    pcall(function()
        for _, l in ipairs(layout.standard.levels) do
            if type(l.texture) == "string" then names[l.width] = l.texture end
        end
    end)
    -- no such list: an older one, unless nothing of it can be asked at all
    local old = not ok and pcall(require, "WorldSatNav/core/coordinates")
    for i = 0, #LEVELS do
        local l = LEVELS[i]
        l.texture = names[l.w] or l.texture:gsub("%.%a+$", old and ".png" or ".dds")
    end
end

-- The picture is drawn a little off in places (50-110 points in the east of
-- Haranya). Open Sat Navigation keeps measured spots, {sextant, point on the
-- largest picture}; what the plain formula misses there is spread around them
-- the way that addon does it. Read from its folder, nothing is copied.
local REACH = 3.5                -- degrees
local anchors = {}               -- {lon, lat (degrees), dx, dy (points of the largest picture)}

local function loadAnchors()
    anchors = {}
    local ok, list = pcall(api.File.Read, api.File, ANCHORS_FILE)
    if not ok or type(list) ~= "table" then return end
    for _, a in ipairs(list) do
        pcall(function()
            local x = a.sextant
            local lon = x.deg_long + x.min_long / 60 + x.sec_long / 3600
            local lat = x.deg_lat + x.min_lat / 60 + x.sec_lat / 3600
            if x.longitude == "W" then lon = -lon end
            if x.latitude == "S" then lat = -lat end
            anchors[#anchors + 1] = {lon = lon, lat = lat,
                dx = a.px - (2514.2 + lon * 116.44), dy = a.py - (993.2 - lat * 115.17)}
        end)
    end
end

local function correction(lon, lat)
    lon, lat = lon / 3600, lat / 3600
    local sum, x, y = 1 / (REACH * REACH), 0, 0
    for _, a in ipairs(anchors) do
        local far = math.max(0.0001, math.sqrt((lon - a.lon) ^ 2 + (lat - a.lat) ^ 2))
        if far < REACH then
            local w = ((REACH - far) / (REACH * far)) ^ 2
            sum, x, y = sum + w, x + w * a.dx, y + w * a.dy
        end
    end
    return x / sum, y / sum
end

local function mapPixel(lon, lat)
    local l = LEVELS[state.zoom]
    local dx, dy = correction(lon, lat)
    return l.zeroX + lon * l.perX + dx / l.divisor, l.zeroY - lat * l.perY + dy / l.divisor
end

-- The other way round, by a few steps.
local function placeAt(x, y)
    local l = LEVELS[state.zoom]
    local lon0, lat0 = (x - l.zeroX) / l.perX, (l.zeroY - y) / l.perY
    local lon, lat = lon0, lat0
    for _ = 1, 6 do
        local dx, dy = correction(lon, lat)
        lon, lat = lon0 - dx / l.divisor / l.perX, lat0 + dy / l.divisor / l.perY
    end
    return lon, lat
end

-- The part of the picture shown has the window's proportions and the level's
-- area; larger than the picture it cannot be.
local function fitView()
    local l = LEVELS[state.zoom]
    local ratio = MAP_W / MAP_H
    local w = math.min(math.sqrt(l.area * ratio), l.w, l.h * ratio)
    ui.viewW, ui.viewH = math.floor(w), math.floor(w / ratio)
end

local function closePick()
    ui.pickAt = nil
    if ui.pick then setShown(ui.pick, false) end
end

local function setView(x, y)
    local l = LEVELS[state.zoom]
    closePick()                  -- what it was opened at has moved
    ui.viewX = math.floor(math.min(math.max(x, 0), l.w - ui.viewW) + 0.5)
    ui.viewY = math.floor(math.min(math.max(y, 0), l.h - ui.viewH) + 0.5)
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

-- The pictures within reach of a point of the window, in the order of the list.
local function marksAt(x, y, reach)
    local found = {}
    for _, m in ipairs(ui.marks) do
        if m.id and (m.x - x) ^ 2 + (m.y - y) ^ 2 <= reach * reach then found[#found + 1] = m end
    end
    return found
end

-- The timer the mouse is on, or the one of the open window, or the one shown
-- with "On the map": a ring around its picture, over all the others, and its
-- name with the time above it.
local function placeSpot()
    local id = ui.mapHover or ui.formShown and ui.formId or ui.mapFocus
    local mark
    for _, m in ipairs(ui.marks) do if id and m.id == id then mark = m end end
    ui.spotMark = mark
    setShown(ui.spot, mark ~= nil)
    setShown(ui.tag, mark ~= nil)
    if not mark then return end
    setPicture(ui.spotPicture, mark.kind, mark.isReady)
    local others = #marksAt(mark.x, mark.y, C.NEAR) - 1
    local text = mark.text .. (others > 0 and "   +" .. others .. " here: click" or "")
    setText(ui.tagText, text)
    local w = textWidth(ui.tagText, text, 6.2) + 16
    local x = math.floor(math.max(2, math.min(mark.x - w / 2, MAP_W - w - 2)))
    local y = math.floor(mark.y - 42)
    if y < MAP_TOP then y = math.floor(mark.y + 20) end
    if ui.tag.atX ~= x or ui.tag.atY ~= y or ui.tag.wide ~= w then
        ui.tag.atX, ui.tag.atY, ui.tag.wide = x, y, w
        ui.tag:SetExtent(w, 20)
        ui.tagText:SetExtent(w, 18)
        ui.tag:RemoveAllAnchors()
        ui.tag:AddAnchor("TOPLEFT", ui.map, x, y)
    end
    x, y = math.floor(mark.x - 18), math.floor(mark.y - 18)
    if ui.spot.atX ~= x or ui.spot.atY ~= y then
        ui.spot.atX, ui.spot.atY = x, y
        ui.spot:RemoveAllAnchors()
        ui.spot:AddAnchor("TOPLEFT", ui.map, x, y)
    end
end

-- The list of the timers at one spot of the map.
local PICK_W, PICK_HEAD, PICK_ROW = 250, 24, 22

local function refreshPick()
    if not ui.pickAt then return end
    for i, row in ipairs(ui.pickRows) do
        if row.id then
            local t = findAny(row.id)
            if not t then return closePick() end
            local text, isReady = "", false
            if t.hi then text, isReady = timeText(t) end
            setPicture(row.picture, t.kind, isReady)
            setText(row.name, cut(t.name, 20))
            setText(row.time, text)
            for _, label in ipairs({row.name, row.time}) do
                if ui.mapHover == row.id then setColor(label, "focus", 0.6, 0.05, 0.02)
                elseif isReady then setColor(label, "ready", 0, 0.38, 0.05)
                else setColor(label, "plain", INK[1], INK[2], INK[3]) end
            end
        end
    end
end

local function openPick(mark, marks)
    local total = #marks
    if total > C.PICK_ROWS then             -- the nearest ones, in the order of the list
        for i, m in ipairs(marks) do m.order, m.far = i, (m.x - mark.x) ^ 2 + (m.y - mark.y) ^ 2 end
        table.sort(marks, function(a, b)
            if a.far ~= b.far then return a.far < b.far end
            return a.order < b.order
        end)
        while #marks > C.PICK_ROWS do table.remove(marks) end
        table.sort(marks, function(a, b) return a.order < b.order end)
    end
    for i, row in ipairs(ui.pickRows) do
        row.id = marks[i] and marks[i].id or nil
        for _, part in ipairs({row.picture, row.name, row.time, row.button}) do setShown(part, row.id ~= nil) end
    end
    setText(ui.pickTitle, total > #marks and #marks .. " of " .. total .. " here, zoom in for more" or total .. " here, choose one")
    local h = PICK_HEAD + #marks * PICK_ROW + 4
    local x = mark.x + 22
    if x + PICK_W > MAP_W - 2 then x = mark.x - 22 - PICK_W end
    x = math.floor(math.max(2, math.min(x, MAP_W - PICK_W - 2)))
    local y = math.floor(math.max(MAP_TOP + 2, math.min(mark.y - 18, MAP_H + MAP_TOP - h - 2)))
    ui.pick:SetExtent(PICK_W, h)
    ui.pick:RemoveAllAnchors()
    ui.pick:AddAnchor("TOPLEFT", ui.map, x, y)
    ui.pickAt = {x = x, y = y, h = h}
    setShown(ui.pick, true)
    pcall(function() ui.pick:Raise() end)
    refresh()
end

-- A click on a picture: its window, or the list when others are at that spot.
local function clickSpot()
    local mark = ui.spotMark
    if not mark or not mark.id then return end
    local marks = marksAt(mark.x, mark.y, C.NEAR)
    if #marks > 1 then openPick(mark, marks) else openForm(mark.id) end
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
    -- the places first: timers are drawn over them, their texts below them
    local shown = {}
    for _, place in ipairs(state.places) do shown[#shown + 1] = {t = place} end
    for _, e in ipairs(list) do shown[#shown + 1] = e end
    for i, mark in ipairs(ui.marks) do
        local e = shown[i]
        x, y = nil, nil
        if e and e.t.lon then x, y = spot(e.t.lon, e.t.lat) end
        setShown(mark.label, x ~= nil)
        setShown(mark.button, x ~= nil)
        mark.id = x and e.t.id or nil
        if x then
            local text, isReady = "", false
            if e.t.hi then text, isReady = bothTimes(e.t) end
            setPicture(mark.icon, e.t.kind, isReady)
            placeMark(mark, x, y, 20)
            mark.x, mark.y, mark.kind, mark.isReady = x, y, e.t.kind, isReady
            mark.text = cut(e.t.name, 24) .. (text ~= "" and "  " .. (bothTimes(e.t, true)) or "")
            -- several timers at one farm: their texts go under each other
            -- Whole numbers and a limited count: with the client's inexact
            -- fractions "13 lower" could stay "less than 13 away" for ever,
            -- which froze the game in 1.0.0.
            local lx, ly = math.floor(math.min(x + 12, MAP_W - TAG_W - 4)), math.floor(y - 8)
            for _ = 1, C.MAX_MARKS do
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
                mark.button:RemoveAllAnchors()
                mark.button:AddAnchor("TOPLEFT", ui.map, lx, ly)
            end
            setText(mark.label, cut(e.t.name, 20) .. " " .. text)
            local focus = ui.mapFocus == e.t.id
            if ui.mapHover == e.t.id then setColor(mark.label, "focus", 0.6, 0.05, 0.02)
            elseif ui.mapHover then setColor(mark.label, "dim", 0.34, 0.27, 0.17)      -- the others step back
            elseif isReady then setColor(mark.label, "ready", 0, 0.38, 0.05)
            elseif focus then setColor(mark.label, "focus", 0.6, 0.05, 0.02)
            else setColor(mark.label, "plain", INK[1], INK[2], INK[3]) end
        else
            setShown(mark.icon, false)
        end
    end
    placeSpot()
    refreshPick()
end

local function applyZoom(zoom, lon, lat, fx, fy)
    state.zoom = math.max(0, math.min(6, zoom))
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
    local fx, fy = 0.5, 0.5      -- part of the picture, 0..1
    if atMouse then
        local mx, my = mousePos()
        local wx, wy = placeOf(ui.map)
        if mx and wx then
            fx, fy = (mx - wx) / MAP_W, (my - wy - MAP_TOP) / MAP_H
            if fx < 0 or fx > 1 or fy < 0 or fy > 1 then fx, fy = 0.5, 0.5 end
        end
    end
    local lon, lat = placeAt(ui.viewX + fx * ui.viewW, ui.viewY + fy * ui.viewH)
    if not atMouse then
        local t = ui.mapFocus and findAny(ui.mapFocus)
        if t and t.lon then lon, lat = t.lon, t.lat
        elseif ui.me.icon.isShown then
            local a, b = sextant()
            if a then lon, lat = a, b end
        end
    end
    applyZoom(state.zoom + step, lon, lat, fx, fy)
end

-- Gives the window and what is in it the size width x height (of the picture).
local HEAD_END = 494             -- where the buttons of the title bar end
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

-- What stands out over the marks: the ring, the name above it, the list.
local function createSpot(win)
    local function wheel(widget)
        widget:SetHandler("OnWheelUp", guarded(function() zoomBy(1, true) end))
        widget:SetHandler("OnWheelDown", guarded(function() zoomBy(-1, true) end))
    end
    local spot = win:CreateChildWidget("button", "ht_spot" .. idSuffix, 0, true)
    spot:SetExtent(36, 36)
    spot:AddAnchor("TOPLEFT", win, 0, 0)
    spot:SetHandler("OnClick", guarded(clickSpot))
    wheel(spot)
    ui.spotPicture = makePicture(spot, "ht_spot_p", 5, 5, 26, "artwork")
    ui.spotPicture:Show(true)
    local ring = makePicture(spot, "ht_spot_ring", 0, 0, 36, "overlay")
    ring:SetTexture(IMAGES .. "ring.png")
    ring:Show(true)
    ui.spot = spot
    local function panel(id, w, h)
        local box = win:CreateChildWidget("emptywidget", id .. idSuffix, 0, true)
        box:SetExtent(w, h)
        box:AddAnchor("TOPLEFT", win, 0, 0)
        local edge = box:CreateColorDrawable(0.45, 0.3, 0.15, 1, "background")
        edge:AddAnchor("TOPLEFT", box, 0, 0)
        edge:AddAnchor("BOTTOMRIGHT", box, 0, 0)
        local bg = box:CreateColorDrawable(0.97, 0.92, 0.78, 1, "artwork")
        bg:AddAnchor("TOPLEFT", box, 1, 1)
        bg:AddAnchor("BOTTOMRIGHT", box, -1, -1)
        box:Show(false)
        return box
    end
    ui.tag = panel("ht_tag", 100, 20)
    pcall(function() ui.tag:Clickable(false) end)
    ui.tagText = makeLabel(ui.tag, "ht_tag_text", "", 0, 1, 100, 18, 13, ALIGN.CENTER)
    ui.pick = panel("ht_pick", PICK_W, 60)
    wheel(ui.pick)
    ui.pickTitle = makeLabel(ui.pick, "ht_pick_title", "", 8, 4, PICK_W - 16, 18, 13)
    ui.pickRows = {}
    for i = 1, C.PICK_ROWS do
        local y = PICK_HEAD + (i - 1) * PICK_ROW
        local row = {
            picture = makePicture(ui.pick, "ht_pick_p" .. i, 8, y + 1, 20, "overlay"),
            name = makeLabel(ui.pick, "ht_pick_n" .. i, "", 34, y + 2, 140, 18, 13),
            time = makeLabel(ui.pick, "ht_pick_t" .. i, "", 178, y + 2, 66, 18, 13),
        }
        row.button = ui.pick:CreateChildWidget("button", "ht_pick_b" .. i .. idSuffix, 0, true)
        row.button:SetExtent(PICK_W, PICK_ROW)
        row.button:AddAnchor("TOPLEFT", ui.pick, 0, y)
        row.button:SetHandler("OnClick", guarded(function()
            local id = row.id
            closePick()
            if id then openForm(id) end
        end))
        wheel(row.button)
        ui.pickRows[i] = row
    end
end

local function createMap()
    loadAnchors()
    ui.findPictures()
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
        pinOnGameMap(ui.mapFocus and findAny(ui.mapFocus) or first and first.t)
    end)
    ui.groundButton = makeButton(win, "ht_ground", "", 284, 4, 140, 26, function()
        state.ground = not state.ground
        ui.groundButton:SetText(state.ground and "Ground labels: On" or "Ground labels: Off")
        save()
    end)
    ui.groundButton:SetText(state.ground and "Ground labels: On" or "Ground labels: Off")
    makeButton(win, "ht_map_share", "Share", 428, 4, 62, 26, function() share.open(nil) end)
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
    for i = 1, C.MAX_MARKS do
        local mark = {icon = makePicture(win, "ht_mark" .. i, 0, 0, 20, "overlay")}
        mark.label = makeLabel(win, "ht_mark_l" .. i, "", 0, 0, TAG_W, 16, 12)
        mark.label:Show(false)
        -- a click on the text opens it; the wheel still zooms there
        local button = win:CreateChildWidget("button", "ht_mark_b" .. i .. idSuffix, 0, true)
        button:SetExtent(TAG_W - 30, TAG_H)
        button:SetHandler("OnClick", guarded(function() if mark.id then openForm(mark.id) end end))
        button:SetHandler("OnWheelUp", guarded(function() zoomBy(1, true) end))
        button:SetHandler("OnWheelDown", guarded(function() zoomBy(-1, true) end))
        button:Show(false)
        mark.button = button
        ui.marks[i] = mark
    end
    createSpot(win)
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
    local t = id and findAny(id)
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

-- Which timer the mouse is on: a line of the open list, a picture or a text of
-- the map, or a line of the list on screen. Asked every frame, because
-- pictures get no mouse events and the texts lie over each other.
local function pointedAt(mx, my)
    local wx, wy = placeOf(ui.map)
    if not wx then return nil end
    local x, y = mx - wx, my - wy
    -- a window that may lie over the map
    for _, o in ipairs({ui.formShown and {ui.form, FORM_W, FORM_H} or false, share.shown and {ui.share, share.W, share.H} or false,
        board.shown and {ui.board, board.W, board.H} or false}) do
        local fx, fy
        if o then fx, fy = placeOf(o[1]) end
        if fx and mx >= fx and mx <= fx + o[2] and my >= fy and my <= fy + o[3] then return nil end
    end
    local at = ui.pickAt
    if at then
        if x < at.x - 40 or x > at.x + PICK_W + 40 or y < at.y - 40 or y > at.y + at.h + 40 then
            closePick()
        else
            local row = x >= at.x and x <= at.x + PICK_W and ui.pickRows[math.floor((y - at.y - PICK_HEAD) / PICK_ROW) + 1]
            return row and row.id or nil
        end
    end
    if x < 0 or x > MAP_W or y < 0 or y > MAP_TOP + MAP_H then      -- beside the map: the list
        local hx, hy = placeOf(ui.hud)
        if not hx or mx < hx or mx > hx + HUD_W or my < hy + HEAD_H then return nil end
        local row = ui.rows[math.floor((my - hy - HEAD_H) / ROW_H) + 1]
        return row and row.name.isShown and row.id or nil
    end
    local best, far
    for _, m in ipairs(marksAt(x, y, C.HIT)) do
        local d = (m.x - x) ^ 2 + (m.y - y) ^ 2
        if not far or d < far then best, far = m, d end
    end
    if best then return best.id end
    for _, m in ipairs(ui.marks) do
        if m.id and x >= m.labelX and x <= m.labelX + TAG_W - 30 and y >= m.labelY and y < m.labelY + TAG_H then return m.id end
    end
    return nil
end

local function hoverMap()
    if not ui.map or ui.pan or ui.sizing then return end
    local id
    if state.mapOpen then
        local mx, my = mousePos()
        if mx then id = pointedAt(mx, my) end
    end
    if id == ui.mapHover then return end
    ui.mapHover = id
    refresh()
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
        -- what takes the clicks: a small window over the text, one with the x below it
        local win = api.Interface:CreateEmptyWindow("ht_ground_w" .. i .. idSuffix, "UIParent")
        win:SetExtent(20, 18)
        local open = win:CreateChildWidget("button", "ht_ground_b" .. i .. idSuffix, 0, true)
        open:AddAnchor("TOPLEFT", win, 0, 0)
        open:SetHandler("OnClick", guarded(function() if label.id then openForm(label.id) end end))
        open:Show(true)
        local below = api.Interface:CreateEmptyWindow("ht_ground_c" .. i .. idSuffix, "UIParent")
        below:SetExtent(56, 16)
        label.cross = makeLabel(below, "ht_ground_xl" .. i, "x", 0, 0, 56, 16, 15, ALIGN.CENTER, {1, 0.4, 0.3})
        pcall(function() label.cross.style:SetOutline(true) end)
        local close = below:CreateChildWidget("button", "ht_ground_x" .. i .. idSuffix, 0, true)
        close:SetExtent(56, 16)
        close:AddAnchor("TOPLEFT", below, 0, 0)
        close:SetHandler("OnClick", guarded(function()
            local t = label.id and findAny(label.id)
            if not t then return end
            local asked = ui.groundAsked
            if asked and asked.id == t.id and nowMs() - asked.ms <= 4000 then
                ui.groundAsked = nil
                removeTimer(t.id)
                showToast("Removed: " .. cut(t.name, 24))
            else
                ui.groundAsked = {id = t.id, ms = nowMs()}
            end
        end))
        close:Show(true)
        win:Show(false)
        below:Show(false)
        label.win, label.open, label.below = win, open, below
    end
end

-- The clickable windows of a label: over its text, and the x right below it.
function ui.placeGroundButtons(label, middle, y, n)
    label.id = n.id
    local asked = ui.groundAsked and ui.groundAsked.id == n.id and nowMs() - ui.groundAsked.ms <= 4000
    setText(label.cross, asked and "Sure?" or "x")
    if label.sizedFor ~= n.text then
        label.sizedFor = n.text
        label.wide = textWidth(label, n.text, 9.3)
        label.win:SetExtent(label.wide, 17)
        label.open:SetExtent(label.wide, 17)
        label.winX = nil
    end
    local x = math.floor(middle - label.wide / 2)
    if label.winX ~= x or label.winY ~= y then
        label.winX, label.winY = x, y
        label.win:RemoveAllAnchors()
        label.win:AddAnchor("TOPLEFT", "UIParent", x, y)
        label.below:RemoveAllAnchors()
        label.below:AddAnchor("TOPLEFT", "UIParent", math.floor(middle - 28), y + 17)
    end
    setShown(label.win, true)
    setShown(label.below, true)
end

-- Which timers are near, a few times a second; their screen place every frame.
local function findNear(list)
    ui.near = {}
    if not state.ground then return end
    local lon, lat = sextant()
    local px, py = worldPos()
    if not px then return end
    local stacked = {}
    for _, e in ipairs(list) do
        local t = e.t
        local dx, dy
        if t.lon and lon then dx, dy = (t.lon - lon) * C.SEC_M, (t.lat - lat) * C.SEC_M
        elseif not t.lon and not lon and t.x and t.y then dx, dy = jump(t.x - px), jump(t.y - py) end
        if dx and t.z and #ui.near < C.GROUND_LABELS then
            if dx * dx + dy * dy <= C.GROUND_RANGE * C.GROUND_RANGE then
                -- the stored world place is exact; if it does not agree with
                -- the sextant (another world origin), the sextant decides
                local x, y = t.x, t.y
                if not x or not y or math.abs(x - px - dx) > 4 or math.abs(y - py - dy) > 4 then x, y = px + dx, py + dy end
                local up = 0
                for _, o in ipairs(stacked) do
                    if math.abs(o[1] - x) < 4 and math.abs(o[2] - y) < 4 then up = up + 1 end
                end
                stacked[#stacked + 1] = {x, y}
                local text, isReady = "", false
                if t.hi then text, isReady = bothTimes(t) end
                ui.near[#ui.near + 1] = {id = t.id, x = x, y = y, z = t.z, up = up, text = t.name .. (text ~= "" and "  " .. text or ""), ready = isReady}
            end
        end
    end
end

function ui.drawGround()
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
            local x, y = math.floor(sx / scale - 100), math.floor(sy / scale - 9 - n.up * 35)
            if label.lastX ~= x or label.lastY ~= y then
                label.lastX, label.lastY = x, y
                label:RemoveAllAnchors()
                label:AddAnchor("TOPLEFT", "UIParent", x, y)
            end
            setText(label, n.text)
            setColor(label, n.ready and "ready" or "plain", n.ready and 0.4 or 1, 1, n.ready and 0.4 or 1)
            setShown(label, true)
            ui.placeGroundButtons(label, x + 100, y, n)
        else
            setShown(label, false)
            setShown(label.win, false)
            setShown(label.below, false)
            label.id = nil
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
    for _ = 1, C.CONTENT_STEP do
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
    if ui.contentNews and ui.contentId == C.LAST_CONTENT then
        ui.contentNews = nil
        ui.windows = {}
        for id = 1, C.LAST_CONTENT do ui.windows[#ui.windows + 1] = contentNotes[id] end
        pcall(api.File.Write, api.File, DEBUG_FILE, {tooltips = journal, windows = ui.windows, packs = ui.packNotes})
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
    list = lines(list)
    local count = math.min(#list, C.MAP_ROWS)
    setText(ui.listTitle, #list == 0 and "No timers" or #list > count and "Timers (" .. #list .. ")" or "Timers")
    for i, row in ipairs(ui.listRows) do
        local e = i <= count and list[i] or nil
        setShown(row.name, e ~= nil)
        setShown(row.time, e ~= nil)
        setShown(row.picture, e ~= nil and not e.sub)
        if e then
            local text, isReady = lineTime(e)
            setPicture(row.picture, e.t.kind, isReady)
            setText(row.name, lineName(e, cut))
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

-- ============================================================ packs that spoil

-- Ice, sushi and the like are gone 2 hours after they were made, wherever
-- they are, and 20 minutes after they were put on the ground. A pack that
-- comes on your back gets a timer by itself when the game tells its time, when
-- it is called so, or when you started one for it before ("On your back: ...",
-- Use). The spell cast just before tells where it came from or went.
local GLIDERS = {Glider = true, Magithopter = true}
local lastCast, lastInteractMs = nil, -100000
local backMs = -100000
local packNotes, packSeen = {}, {}
ui.packNotes = packNotes

local function notePack(text)
    if #packNotes >= 120 then table.remove(packNotes, 1) end
    packNotes[#packNotes + 1] = string.format("%.1f ", nowMs() / 1000) .. text
    pcall(api.File.Write, api.File, DEBUG_FILE, {tooltips = journal, windows = ui.windows, packs = packNotes})
end

ui.notePack = notePack

-- What the game knows of the item, once per name: which field is the time.
local function describe(info)
    if packSeen[info.name] then return end
    packSeen[info.name] = true
    local parts = {}
    for k, v in pairs(info) do
        if type(v) == "table" then
            local inner = {}
            for a, b in pairs(v) do if type(b) ~= "table" then inner[#inner + 1] = tostring(a) .. "=" .. tostring(b) end end
            v = "{" .. table.concat(inner, " ") .. "}"
        end
        parts[#parts + 1] = tostring(k) .. "=" .. tostring(v):sub(1, k == "description" and 500 or 120)
    end
    table.sort(parts)
    notePack("item: " .. table.concat(parts, " "))
end

-- Seconds a pack of this name lasts, or nil: not one that spoils.
local function packLife(name)
    for _, p in ipairs(state.packs) do if p.name == name then return p.secs end end
    local text = " " .. name:lower() .. " "
    if text:find("sushi", 1, true) or text:find("[^%a]ice[^%a]") then return C.PACK_SECS end
end

local function setLife(t, secs, exact)
    local hi, lo = dueIn(secs)
    if not hi then return end
    t.hi, t.lo, t.exact = hi, lo, exact
    skipWarnings(t, secondsLeft(t) or secs)
end

local function setWhere(t, where)
    t.where, t.ghi, t.glo, t.gsecs = where, nil, nil, nil
    t.lon, t.lat, t.x, t.y, t.z = nil, nil, nil, nil, nil
    if where == "ground" then
        t.gsecs = ui.groundSecs(t.pack)
        t.ghi, t.glo = dueIn(t.gsecs)
        placeHere(t)
    end
    skipWarnings(t, secondsLeft(t) or C.PACK_SECS)
end

-- Which of the packs already known came on the back.
local function knownPack(name, life)
    local best, bestBy
    local function offer(t, by) if not best or by < bestBy then best, bestBy = t, by end end
    local cast = lastCast and nowMs() - lastCast.ms <= C.CAST_MS and lastCast.name or nil
    -- taken from where they are given out: a new one, however alike the times
    local fresh = cast and (cast == "Craft" or cast:find("^Get ") or cast:find("^Carry ") or cast:find("^Pick Up "))
    if life and not fresh then      -- the game's own time tells them apart
        for _, t in ipairs(state.timers) do
            local off = t.pack == name and t.exact and math.abs((secondsLeft(t, true) or 0) - life)
            if off and off <= 10 then offer(t, off) end
        end
        if best then return best end
    end
    local here = {}
    placeHere(here)
    for _, t in ipairs(state.timers) do
        if t.pack == name and not (life and t.exact) then
            if t.where == "back" then
                offer(t, -1)     -- it was there when you logged out
            elseif cast == "Retrieve Trade Pack" then
                if t.where == "stored" then offer(t, secondsLeft(t, true) or 0) end
            elseif (cast == nil or cast == "Collect") and t.where == "ground" then
                local far = apart(t, here)
                if far and far <= 10 then offer(t, far) end
            end
        end
    end
    return best
end

local function startPack(name, life, secs, fragile)
    local t = knownPack(name, life)
    if not t then
        if countTimers(true) >= C.MAX_PACKS then return nil end
        t = {id = state.nextId, name = cleanName(name), kind = "pack", pack = name, told = false, secs = secs}
        state.nextId = state.nextId + 1
        setLife(t, secs)
        if not t.hi then return nil end      -- the clock does not answer
        state.timers[#state.timers + 1] = t
        log(t.name .. ": " .. short(life or secs) .. " from now.")
    end
    setWhere(t, "back")
    if life then setLife(t, life, true) end
    t.fragile = fragile or nil
    save()
    return t.id
end

-- "Use" and Start in the form: this pack, and from now on all of its name.
ui.trackPack = function(t, name)
    t.pack, t.kind = name, "pack"
    setWhere(t, "back")
    onBack.id = t.id
    for i = #state.packs, 1, -1 do if state.packs[i].name == name then table.remove(state.packs, i) end end
    state.packs[#state.packs + 1] = {name = name, secs = C.PACK_SECS}
end

local function leftBack(t)
    local ms = nowMs()
    local cast = lastCast and ms - lastCast.ms <= C.CAST_MS and lastCast.name or nil
    local where
    -- "Drop Specialty", "Drop Pure Ice Pack": every kind may have its own
    if cast then where = cast:find("^Drop ") and "ground" or "stored"
    else where = ms - lastInteractMs < 2500 and "sold" or "ground" end   -- without a cast: handed in, or you fell
    lastCast = nil
    notePack(string.format("'%s' left the back: %s (cast %s)", t.pack, where, tostring(cast)))
    -- a caught fish is gone the moment it is put down
    if where == "sold" or where == "ground" and t.fragile then return removeTimer(t.id) end
    ui.fell = not cast and {id = t.id, ms = ms} or nil
    setWhere(t, where)
    save()
end

local function trackBack()
    local ms = nowMs()
    if ms - backMs < C.BACK_MS then return end
    backMs = ms
    local ok, info = pcall(function() return api.Equipment:GetEquippedItemTooltipInfo(EQUIP_SLOT.BACKPACK) end)
    if not ok then return end                -- no answer is not an empty back
    local name, isPack = "", false
    if type(info) == "table" and type(info.name) == "string" then
        name = info.name
        isPack = type(info.category) == "string" and info.category ~= "" and not GLIDERS[info.category]
    end
    local life = isPack and tonumber(info.lifeSpan) or nil
    if life and (life <= 0 or life > C.PACK_DAY) then life = nil end
    -- an empty back is believed when it is seen twice
    if onBack and onBack.id and name == "" and not onBack.empty then onBack.empty = true return end
    if onBack and name ~= "" then onBack.empty = nil end
    if onBack == nil or onBack.name ~= name then
        local before = onBack and onBack.id and findTimer(onBack.id)
        if before then leftBack(before) end
        onBack = {name = name, pack = isPack, life = life, ms = ms}
        if isPack then
            describe(info)
            local known = packLife(name)
            local sure = state.lifeSeconds and life or nil
            local count, unit = tostring(info.description):lower():match("dropped.-disappear after (%d+) (%a+)")
            local unitSecs = unit and (unit:find("^hour") and 3600 or unit:find("^minute") and 60)
            if unitSecs and tonumber(count) > 0 then ui.learnGround(name, tonumber(count) * unitSecs) end
            onBack.fragile = type(info.description) == "string" and info.description:lower():find("immediately if unloaded", 1, true) ~= nil
            if known or sure then onBack.id = startPack(name, sure, sure or known, onBack.fragile) end
            notePack(string.format("'%s' on the back: lifeSpan %s %s, cast %s, timer %s", name, tostring(info.lifeSpan),
                tostring(info.lifeSpanType), tostring(lastCast and ms - lastCast.ms <= C.CAST_MS and lastCast.name), tostring(onBack.id)))
            lastCast = nil       -- one cast explains one thing
        end
    elseif life and onBack.life and not state.lifeSeconds and ms - onBack.ms >= 5000 then
        -- the unit of lifeSpan is not written anywhere: it is believed once
        -- it was seen to fall by a second in a second
        local fell = onBack.life - life
        local passed = (ms - onBack.ms) / 1000
        if math.abs(fell - passed) <= 2 then
            state.lifeSeconds = true
            notePack("lifeSpan runs in seconds")
            local t = onBack.id and findTimer(onBack.id)
            if t then setLife(t, life, true) else onBack.id = startPack(name, life, life, onBack.fragile) end
            save()
        elseif passed > 60 then
            notePack(string.format("lifeSpan fell by %s in %.0f s: not used", tostring(fell), passed))
            onBack.life = nil
        end
    end
end

-- ============================================================ loop

refresh = function()
    local list = sorted()
    refreshHud(list)
    refreshMap(list)
    refreshMapList(list)
    -- places without a time stand on the ground too, after the timers
    local ground = {}
    for _, e in ipairs(list) do ground[#ground + 1] = e end
    for _, place in ipairs(state.places) do ground[#ground + 1] = {t = place} end
    findNear(ground)
    share.refresh(false)
    board.refresh()
    if ui.form and ui.form:IsVisible() then
        local left = hoverLeft()
        local pack = not left and freePack() or nil
        ui.hoverLabel:SetText(left and ("Pointed at: " .. cut(hover.name, 18) .. ", " .. short(left))
            or pack and "On your back: " .. cut(pack, 20) or "Point at an object to take its time")
        ui.hoverButton:Show(left ~= nil or pack ~= nil)
        ui.targetButton:Show(not ui.formId and targetSpot() ~= nil)
        -- targeted only after the window was opened, and nothing typed yet
        if not ui.formId and not ui.iceFilled and not tostring(ui.edits.ht_name:GetText() or ""):match("%S") and ui.targetIce() then
            ui.iceFilled = true
            ui.fillTarget()
        end
        refreshKinds()
    end
end

-- The game's tooltip of an object in the world: {name, owner, displayTime
-- (seconds it still needs), isFree}. The first ones go to the journal.
local function onGameEvent(event, info, _, unit, speaker, message)
    -- in the chat: channel, speaker's id, hostile, speaker's name, text
    if event == "CHAT_MESSAGE" then return share.heard(speaker, message) end
    if event == "SPELLCAST_START" then
        if unit == nil or unit == "player" then lastCast = {name = tostring(info), ms = nowMs()} end
        return
    elseif event == "INTERACTION_END" or event == "NPC_INTERACTION_END" or event == "SELL_SPECIALTY" then
        lastInteractMs = nowMs()
        -- the event may also come just after the pack left your back
        if ui.fell and lastInteractMs - ui.fell.ms < 1500 then removeTimer(ui.fell.id) end
        ui.fell = nil
        return
    end
    if event ~= "DRAW_DOODAD_TOOLTIP" or type(info) ~= "table" then return end
    local name, secs = info.name, tonumber(info.displayTime)
    if #journal < 40 and ui.lastLogged ~= name then
        ui.lastLogged = name
        local parts = {}
        for k, v in pairs(info) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
        table.sort(parts)
        journal[#journal + 1] = table.concat(parts, " ")
        pcall(api.File.Write, api.File, DEBUG_FILE, {tooltips = journal, windows = ui.windows, packs = ui.packNotes})
    end
    if type(name) ~= "string" or name == "" then return end
    if not secs or secs <= 0 or secs > C.MAX_SECONDS then secs = nil end
    local okMouse, mx, my = pcall(function() return api.Input:GetMousePos() end)
    pointed = {name = cleanName(name), secs = secs, ms = nowMs(), mx = tonumber(okMouse and mx), my = tonumber(okMouse and my)}
    if not secs then return end
    local spot = cursorSpot()
    local lon, lat = sextant()
    if spot then
        if lon then spot.lon, spot.lat = lon + spot.dx / C.SEC_M, lat + spot.dy / C.SEC_M end
        pointed.spot = spot
    end
    hover = pointed
end

-- A pack put down here already has its own time, taken from your back: the
-- tooltip's time is then how long it still lies there. Of several alike the one
-- whose time on the ground fits best. True: it was such a pack.
function ui.recordPack(p, left)
    local at = {}
    -- lying there it is called "Dropped Fish Food Supply Pack"
    local called = share.name(p.name):gsub("^Dropped ", "")
    placeAtSpot(at, p.spot)
    local best, bestBy
    for _, t in ipairs(state.timers) do
        local far = t.pack and share.name(t.pack) == called and t.where == "ground" and apart(t, at)
        if far and far <= C.PACK_NEAR then
            local by = math.abs((groundLeft(t) or 0) - left) + far
            -- fits none as believed: perhaps this kind lies for another whole 5 min
            local whole = left + (t.gsecs or C.GROUND_SECS) - (groundLeft(t) or 0)
            local off = math.abs(whole - math.floor(whole / 300 + 0.5) * 300)
            local own = math.abs((secondsLeft(t, true) or 0) - left)     -- or it is the pack's own time
            if by > 30 and own <= 120 then by = math.min(by, 30 + own / 100)
            elseif by > 30 and off <= 15 and whole <= 3700 then by = 31.5 + off end
            if not best or by < bestBy then best, bestBy = t, by end
        end
    end
    if not best then return false end
    local life = secondsLeft(best, true) or 0
    if math.abs(life - left) <= 120 and math.abs((groundLeft(best) or 0) - left) > 120 then
        setLife(best, left, true)            -- the tooltip tells its own time, not that on the ground
    else
        -- the whole time on the ground, when it was not the one believed
        local was = best.gsecs or C.GROUND_SECS
        local whole = left + was - (groundLeft(best) or left)
        local round = math.floor(whole / 300 + 0.5) * 300
        if round > 0 and round <= 3600 and round ~= was and math.abs(whole - round) <= 15 and ui.learnGround(best.pack, round) then
            notePack(string.format("'%s' lies %d s on the ground", best.pack, round))
            for _, t in ipairs(state.timers) do
                if t ~= best and t.pack == best.pack and t.ghi and (t.gsecs or C.GROUND_SECS) == was then
                    t.ghi, t.glo = dueIn(groundLeft(t) + round - was)
                    t.gsecs = round
                end
            end
            best.gsecs = round
        end
        best.ghi, best.glo = dueIn(left)
    end
    best.lon, best.lat, best.x, best.y, best.z = at.lon, at.lat, at.x, at.y, at.z
    skipWarnings(best, secondsLeft(best) or left)
    save()
    showToast(cut(best.name, 14) .. ": " .. (bothTimes(best, true)))
    refresh()
    return true
end

-- The key pressed twice with the mouse still on an object: its timer starts
-- at once, without a way to the + over other objects.
local function record()
    local p = pointed
    local ice = ui.targetIce()
    if p and nowMs() - p.ms > C.HOVER_MS then p = nil end
    local ok, mx, my = pcall(function() return api.Input:GetMousePos() end)
    mx, my = tonumber(ok and mx), tonumber(ok and my)
    if p and mx and my and p.mx and p.my and (math.abs(mx - p.mx) > C.STILL or math.abs(my - p.my) > C.STILL) then p = nil end
    -- nothing with a time under the mouse: the targeted ice
    if not p or not p.secs then p = ice or p end
    if not p then return end
    if not p.secs then return showToast(cut(p.name, 24) .. ": the game tells no time for it") end
    local left = p.secs - (nowMs() - p.ms) / 1000
    local hi, lo = dueIn(left)
    if left <= 0 or not hi then return end
    if ui.recordPack(p, left) then return end
    local t = {id = state.nextId, name = p.name, kind = p.ice and "ice" or guessKind(p.name), hi = hi, lo = lo, told = false,
        secs = math.floor(left + 0.5)}
    placeAtSpot(t, p.spot)
    for _, o in ipairs(state.timers) do
        -- same name, same end, same place: that very object
        local far = apart(o, t) or 1000
        local off = math.abs((secondsLeft(o) or 0) - left)
        if o.name == t.name and not o.pack and t.spot and not o.spot and off <= 2 and far < C.SAME_OBJECT then
            o.lon, o.lat, o.x, o.y, o.z, o.spot = t.lon, t.lat, t.x, t.y, t.z, true
            save()
            refresh()
            return showToast("Already in the list, place corrected")
        end
        if o.name == t.name and not o.pack and off <= 5 and far < (p.ice and not p.spot and 100 or 15) then
            return showToast("Already in the list: " .. cut(t.name, 24))
        end
    end
    if countTimers(false) >= C.MAX_TIMERS then return showToast("Too many timers: remove one first") end
    state.nextId = state.nextId + 1
    state.timers[#state.timers + 1] = t
    skipWarnings(t, left)
    save()
    showToast("Timer: " .. cut(t.name, 24) .. ", " .. short(left))
    log(t.name .. ": ready in " .. short(left))
    refresh()
end

local KEY_CALLS = {ctrl = "IsControlKeyDown", shift = "IsShiftKeyDown", alt = "IsAltKeyDown"}
local keyDown, tapMs = false, -100000

local function watchKey()
    local call = KEY_CALLS[state.recordKey]
    if not call then return end
    local ok, down = pcall(function() return api.Input[call](api.Input) end)
    down = ok and down == true
    if down == keyDown then return end
    keyDown = down
    if not down then return end
    local ms = nowMs()
    if ms - tapMs <= C.TAP_MS then
        tapMs = -100000
        record()
    else
        tapMs = ms
    end
end

local function createListener()
    local listener = api.Interface:CreateEmptyWindow("ht_events" .. idSuffix, "UIParent")
    listener:SetHandler("OnEvent", guarded(function(_, event, ...) onGameEvent(event, ...) end, true))
    listener:RegisterEvent("DRAW_DOODAD_TOOLTIP")
    for _, event in ipairs({"SPELLCAST_START", "INTERACTION_END", "NPC_INTERACTION_END", "SELL_SPECIALTY", "CHAT_MESSAGE"}) do
        pcall(function() listener:RegisterEvent(event) end)
    end
    ui.listener = listener
end

local function onUpdate()
    local ms = nowMs()
    if ms - (ui.refreshMs or -100000) >= 250 then
        ui.refreshMs = ms
        trackBack()
        checkReady()
        checkSoon()
        refresh()
    end
    watchKey()
    panMap()
    sizeMap()
    hoverMap()
    ui.drawGround()
end

local function OnLoad()
    idSuffix = "_" .. tostring(nowMs())
    instanceId = addon.version .. idSuffix
    pcall(api.File.Write, api.File, OWNER_FILE, {owner = instanceId})
    load()
    ui.mergeOld()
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
    log(addon.version .. " loaded. Point at an object and press Ctrl twice, or + for a timer by hand.")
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
