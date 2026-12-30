-- Lays the dependency graph out as plain shapes: rectangles, lines and text.
-- Producers and storage are on the left, the network in the middle, users on the right.
-- Icarus networks are shared pools, so every device links to the network and not to
-- another device. Thicker lines carry more.
-- Plain Lua with no game calls. Units are pixels on a 1080-high screen; panel.lua scales them.

local Layout = {}

local W, PAD = 800, 14
local LEFT_X, HUB_X, RIGHT_X = PAD, 320, 536
local COL_W, HUB_W, HUB_H = 250, 160, 100
local TITLE_H, HEAD_H, ROW_H, NOTE_H, GAP, BLOCK_GAP = 28, 28, 24, 15, 5, 16
local ROW_LIMITS = { 12, 9, 6 }  -- most device kinds per side; the first limit that fits every network is used
local MAX_H = 900           -- networks that don't fit are counted at the bottom
local CHAR_W = 7            -- generous width of one character of a device row

local function rgb(r, g, b, a) return { r, g, b, a or 1 } end
local C = {
    back = rgb(20, 20, 20, 0.92), amber = rgb(252, 184, 38), ink = rgb(20, 18, 14),
    cream = rgb(222, 224, 190), muted = rgb(150, 150, 130), box = rgb(48, 48, 46),
    red = rgb(238, 84, 58), green = rgb(120, 200, 90), track = rgb(80, 80, 76),
}
local RESOURCE = {
    Energy = rgb(252, 184, 38), Water = rgb(84, 170, 235), Fuel = rgb(150, 200, 80),
    Oxygen = rgb(170, 225, 235), CrudeOil = rgb(150, 120, 200), RefinedOil = rgb(215, 130, 190),
}
local LEVEL = { ok = C.green, warn = C.amber, bad = C.red, idle = C.muted, wait = C.muted }
local STATE = { on = C.green, idle = C.amber, off = C.muted }

local function shorten(s, max)
    local n = utf8.len(s)
    if not n or n <= max then return s end
    return s:sub(1, utf8.offset(s, max) - 1) .. "…"
end

-- Everything past the row limit becomes one "+N more" row, so no flow goes missing.
local function limitRows(rows, limit)
    if #rows <= limit then return rows end
    local out, rest = {}, { name = "", flow = 0, max = 0, count = 1, on = 0, idle = 0, off = 0, state = "off", notes = {} }
    for i, r in ipairs(rows) do
        if i < limit then out[i] = r
        else
            rest.flow, rest.max = rest.flow + r.flow, rest.max + (r.max or 0)
            rest.on, rest.idle, rest.off = rest.on + (r.on or 0), rest.idle + (r.idle or 0), rest.off + (r.off or 0)
            if r.state == "on" or (r.state == "idle" and rest.state == "off") then rest.state = r.state end
        end
    end
    rest.name = "+" .. (#rows - limit + 1) .. " more kinds"
    local parts = {}
    for _, s in ipairs({ "on", "idle", "off" }) do
        if rest[s] > 0 then parts[#parts + 1] = rest[s] .. " " .. s end
    end
    if #parts > 0 then rest.notes[1] = { text = table.concat(parts, ", ") } end
    out[limit] = rest
    return out
end

local function rowHeight(r) return ROW_H + #r.notes * NOTE_H end
local function columnHeight(rows)
    local h = 0
    for i, r in ipairs(rows) do h = h + rowHeight(r) + (i > 1 and GAP or 0) end
    return h
end

local function leftRows(n, limit)
    local rows = {}
    local room = math.max(1, limit - math.min(2, #n.storage))
    for _, r in ipairs(limitRows(n.supply, room)) do rows[#rows + 1] = r end
    for _, r in ipairs(limitRows(n.storage, math.max(1, limit - #rows))) do rows[#rows + 1] = r end
    return rows
end

-- Some devices of a kind can be idle or off while others run; say so under the name.
local function mixedNote(r)
    if (r.on or 0) == 0 then return nil end
    local parts = {}
    if r.idle > 0 then parts[#parts + 1] = r.idle .. " idle" end
    if r.off > 0 then parts[#parts + 1] = r.off .. " off" end
    return #parts > 0 and { text = table.concat(parts, ", ") } or nil
end

-- The number at the end of a row, or the state when nothing flows.
local function valueText(r)
    if r.capacity then return math.floor(r.stored / math.max(1, r.capacity) * 100 + 0.5) .. "% full" end
    if r.flow == 0 and r.state ~= "on" then return r.state end
    return r.flow == r.max and tostring(r.flow) or (r.flow .. " / " .. r.max)
end

local function draw(nodes, hint, limit)
    local shapes = {}
    local function rect(x, y, w, h, color) shapes[#shapes + 1] = { t = "rect", x = x, y = y, w = w, h = h, color = color } end
    local function line(x1, y1, x2, y2, w, color)
        shapes[#shapes + 1] = { t = "line", x1 = x1, y1 = y1, x2 = x2, y2 = y2, w = w, color = color }
    end
    -- y is the middle of the text. align: 0 left, 0.5 centre, 1 right.
    local function text(x, y, size, s, color, align, title)
        shapes[#shapes + 1] = { t = "text", x = x, y = y, size = size, text = s, color = color, align = align or 0, title = title or false }
    end

    rect(0, 0, W, TITLE_H, C.amber)
    text(PAD, TITLE_H / 2, 15, "POWER AND WATER NEARBY", C.ink, 0, true)
    text(W - PAD, TITLE_H / 2, 12, hint, C.ink, 1, true)
    local y = TITLE_H + 10

    if #nodes == 0 then
        text(W / 2, y + 16, 14, "No connected power or water devices nearby.", C.muted, 0.5)
        y = y + 42
    end

    local function device(r, x, top, side, net, share)
        local h = rowHeight(r)
        rect(x, top, COL_W, h, C.box)
        rect(x, top, 4, h, STATE[r.state])
        local value = valueText(r)
        local suffix = r.count > 1 and ("  x" .. r.count) or ""
        local room = math.floor((COL_W - 30) / CHAR_W) - #value - #suffix
        local name = shorten(r.name, math.max(8, room)) .. suffix
        text(x + 12, top + ROW_H / 2, 13, name, r.state == "off" and C.muted or C.cream)
        text(x + COL_W - 8, top + ROW_H / 2, 13, value, C.cream, 1)
        for i, note in ipairs(r.notes) do
            text(x + 12, top + ROW_H + (i - 0.5) * NOTE_H - 2, 11, note.text, note.bad and C.red or C.muted)
        end
        local mid = top + h / 2
        local color = r.flow > 0 and (RESOURCE[net.resource] or C.cream) or C.track
        if side == "right" and r.flow < r.max and net.level == "bad" and r.state ~= "off" then color = C.red end
        local thick = r.flow > 0 and 1.5 + 5 * share or 1
        if side == "left" then line(x + COL_W, mid, HUB_X, net.hubMid, thick, color)
        else line(HUB_X + HUB_W, net.hubMid, x, mid, thick, color) end
    end

    local left = 0
    for i, n in ipairs(nodes) do
        local ls, rs = leftRows(n, limit), limitRows(n.demand, limit)
        local lh, rh = columnHeight(ls), columnHeight(rs)
        local body = n.ready and math.max(lh, rh, HUB_H) or 0
        local blockH = HEAD_H + body + BLOCK_GAP
        if i > 1 and y + blockH > MAX_H then left = #nodes - i + 1; break end

        text(PAD, y + HEAD_H / 2 - 2, 15, n.label:upper(), RESOURCE[n.resource] or C.cream, 0, true)
        text(W - PAD, y + HEAD_H / 2 - 2, 14, n.statusText, LEVEL[n.level], 1)
        y = y + HEAD_H
        if n.ready then
            local top = y
            local hubTop = top + (body - HUB_H) / 2
            n.hubMid = hubTop + HUB_H / 2
            local biggest = 1
            for _, list in ipairs({ ls, rs }) do for _, r in ipairs(list) do biggest = math.max(biggest, r.flow) end end
            for _, side in ipairs({ { ls, LEFT_X, "left", lh }, { rs, RIGHT_X, "right", rh } }) do
                local ry = top + (body - side[4]) / 2
                for _, r in ipairs(side[1]) do
                    device(r, side[2], ry, side[3], n, r.flow / biggest)
                    ry = ry + rowHeight(r) + GAP
                end
            end

            local t = n.totals
            rect(HUB_X, hubTop, HUB_W, HUB_H, C.box)
            rect(HUB_X, hubTop, HUB_W, 3, LEVEL[n.level])
            text(HUB_X + 10, hubTop + 19, 12, "Making", C.muted)
            text(HUB_X + HUB_W - 10, hubTop + 19, 13, t.supply .. " / " .. t.maxSupply, C.cream, 1)
            text(HUB_X + 10, hubTop + 38, 12, "Needed", C.muted)
            text(HUB_X + HUB_W - 10, hubTop + 38, 13, tostring(t.demand), C.cream, 1)
            -- Bar: need as a share of the most the producers can make.
            local bw = HUB_W - 20
            rect(HUB_X + 10, hubTop + 54, bw, 8, C.track)
            local used = t.maxSupply > 0 and math.min(1, t.demand / t.maxSupply) or (t.demand > 0 and 1 or 0)
            if used > 0 then rect(HUB_X + 10, hubTop + 54, bw * used, 8, LEVEL[n.level]) end
            if n.capacity then
                text(HUB_X + 10, hubTop + 80, 12, "Stored", C.muted)
                local s = math.floor(n.stored / n.capacity * 100 + 0.5) .. "%"
                if n.trend then s = s .. ", " .. n.trend end
                text(HUB_X + HUB_W - 10, hubTop + 80, 12, s, n.trend == "draining" and C.amber or C.cream, 1)
            else
                text(HUB_X + HUB_W / 2, hubTop + 80, 12, "No storage", C.muted, 0.5)
            end
            y = y + body
        end
        y = y + BLOCK_GAP
    end
    if left > 0 then
        text(W / 2, y + 4, 12, left == 1 and "1 more network nearby" or (left .. " more networks nearby"), C.muted, 0.5)
        y = y + 20
    end
    return { w = W, h = y, back = C.back, shapes = shapes }, left
end

-- hint: the text at the right end of the title, for example "F2 MENU".
function Layout.build(nodes, hint)
    for _, n in ipairs(nodes) do
        for _, list in ipairs({ n.supply, n.demand }) do
            for _, r in ipairs(list) do
                local note = mixedNote(r)
                if note then table.insert(r.notes, 1, note) end
            end
        end
    end
    local picture, hidden
    for _, limit in ipairs(ROW_LIMITS) do
        picture, hidden = draw(nodes, hint, limit)
        if hidden == 0 then break end
    end
    return picture
end

return Layout
