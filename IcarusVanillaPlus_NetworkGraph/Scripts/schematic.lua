-- Draws how the wires and pipes connect the devices, as a wiring diagram: what is connected
-- to what and in which order, not where it stands. Each network is a tree that starts at its
-- sources. Every join or device further along a wire is one level deeper than the one before,
-- and things on the same join share a level.
-- Uses the same plain shapes as layout.lua. No game calls. Units are pixels on a 1080-high
-- screen; panel.lua scales them.

local Wires = require("wires")

local Schematic = {}

local TITLE_H, KEY_H, PAD, HEAD_H = 28, 30, 14, 28
local WIDE, NARROW, COL_GAP, BLOCK_GAP = 840, 620, 24, 14   -- two narrow columns when one is too long
local LEFT_W, STUB = 190, 26
local ROW, BOX_H = 28, 22
local INDENT, BOX_MIN = 30, 285       -- one level; long chains get smaller steps to leave room for names
local MAX_H = 880                     -- longer diagrams fold devices of a kind, then stop
local CHAR_W = 7

local function rgb(r, g, b, a) return { r, g, b, a or 1 } end
local C = {
    back = rgb(20, 20, 20, 0.92), solid = rgb(20, 20, 20), amber = rgb(252, 184, 38), ink = rgb(20, 18, 14),
    cream = rgb(222, 224, 190), muted = rgb(150, 150, 130), box = rgb(48, 48, 46),
    red = rgb(238, 84, 58), green = rgb(120, 200, 90), track = rgb(80, 80, 76),
}
-- One colour per network: the second and third of a kind get their own.
local NETWORK = {
    Energy = { rgb(252, 184, 38), rgb(255, 130, 60), rgb(245, 235, 130) },
    Water = { rgb(84, 170, 235), rgb(80, 215, 200), rgb(140, 150, 245) },
    Fuel = { rgb(150, 200, 80), rgb(200, 210, 110) },
    Oxygen = { rgb(170, 225, 235), rgb(200, 200, 235) },
    CrudeOil = { rgb(150, 120, 200), rgb(190, 150, 225) },
    RefinedOil = { rgb(215, 130, 190), rgb(235, 170, 170) },
}
local STATE = { on = C.green, idle = C.amber, off = C.red }

local function networkColor(n)
    local list = NETWORK[n.resource]
    if not list then return C.cream end
    local i = tonumber(tostring(n.label):match("(%d+)$")) or 1
    return list[(i - 1) % #list + 1]
end

local function shorten(s, max)
    local n = utf8.len(s)
    if not n or n <= max then return s end
    return s:sub(1, utf8.offset(s, max) - 1) .. "…"
end

local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

-- The server counts devices per kind, so a kind that is only partly idle has no single state.
local function describe(device, net)
    local state, source = nil, false
    local d = net.data
    if d then
        for _, list in ipairs({ d.supplyDevices, d.demandDevices }) do
            for _, g in ipairs(list) do
                if g.name == device.name then
                    source = source or list == d.supplyDevices
                    if g.on > 0 and g.idle == 0 then state = state or "on"
                    elseif g.idle > 0 and g.on == 0 then state = state or "idle"
                    elseif g.on == 0 and g.idle == 0 and g.off > 0 then state = state or "off" end
                end
            end
        end
        for _, s in ipairs(d.storageDevices) do
            if s.actor == device.id then state = state or s.state end
        end
    end
    if device.switchedOff then state = "off" end
    return state, source
end

-- Turns the runs of one network into nodes and edges. A node is a device, a join, or the end
-- of a run that has neither (kind "loose", "far", "ask" or "unclear").
local function graphOf(scene, links, net)
    local nodes, edges, byKey, used = {}, {}, {}, {}
    local function node(key, kind)
        local n = byKey[key]
        if not n then
            n = { key = key, kind = kind, edges = {} }
            byKey[key] = n
            nodes[#nodes + 1] = n
        end
        return n
    end
    local function connect(a, b, sure, plugged)
        if a == b then return end
        local e = { a = a, b = b, sure = sure, plugged = plugged }
        edges[#edges + 1] = e
        a.edges[#a.edges + 1], b.edges[#b.edges + 1] = e, e
    end
    local function deviceNode(d)
        local n = node("d|" .. d.id, "device")
        n.device, used[d.id] = d, true
        return n
    end

    local shown = {}
    for _, r in ipairs(scene.runs) do
        if r.net == net.id then
            for _, p in ipairs(r.points) do
                if distance(p, scene.player) <= scene.radius then shown[r.id] = true; break end
            end
        end
    end
    for _, r in ipairs(scene.runs) do
        if shown[r.id] then
            local stops = {}
            for i, j in ipairs(links.joins) do
                if j.runs[r.id] then
                    local _, _, along = Wires.closest(r, j)
                    local n = node(string.format("j|%05d", i), "join")
                    n.sure = j.sure
                    stops[#stops + 1] = { along = along, node = n, sure = true }
                end
            end
            table.sort(stops, function(a, b)
                if a.along ~= b.along then return a.along < b.along end
                return a.node.key < b.node.key
            end)
            for _, side in ipairs({ "first", "last" }) do
                local e = r.ends[side]
                local function put(n, sure)
                    table.insert(stops, side == "first" and 1 or #stops + 1, { node = n, sure = sure })
                end
                local key = r.id .. "|" .. side
                if e.either then
                    local n = node("e|" .. key, "ask")
                    n.names = { e.devices[1].device.name, e.devices[2].device.name }
                    used[e.devices[1].device.id], used[e.devices[2].device.id] = true, true
                    put(n, false)
                elseif #e.devices == 1 and not e.joined then
                    put(deviceNode(e.devices[1].device), e.devices[1].sure)
                elseif #e.devices > 0 then
                    -- More than one thing at this end: they share a connection point.
                    local hub = e.joined and stops[side == "first" and 1 or #stops]
                    if not hub then
                        hub = { node = node("h|" .. key, "join"), sure = true }
                        hub.node.sure = e.devices[1].sure
                        put(hub.node, true)
                    end
                    for _, l in ipairs(e.devices) do connect(hub.node, deviceNode(l.device), l.sure, true) end
                elseif not e.joined then
                    local out = e.far or distance(e.point, scene.player) > scene.radius
                    put(node("e|" .. key, out and "far" or e.loose and "loose" or "unclear"), true)
                end
            end
            for i = 2, #stops do
                connect(stops[i - 1].node, stops[i].node, stops[i - 1].sure and stops[i].sure)
            end
        end
    end

    -- Wires that meet at a device's plug also touch each other. The device is what joins them.
    for _, j in ipairs(nodes) do
        local links, wires = {}, 0
        for _, e in ipairs(j.kind == "join" and j.edges or {}) do
            local o = e.a == j and e.b or e.a
            if e.plugged then
                links[o] = links[o] or {}
                table.insert(links[o], e)
            else wires = wires + 1 end
        end
        for _, d in ipairs(nodes) do
            local l = links[d]
            if l and #l >= 2 and #l >= wires then
                local keep = {}
                for _, e in ipairs(d.edges) do if not (e.a == j or e.b == j) then keep[#keep + 1] = e end end
                for _, e in ipairs(j.edges) do
                    if not (e.a == d or e.b == d) then
                        if e.a == j then e.a = d else e.b = d end
                        e.sure = e.sure and l[1].sure
                        keep[#keep + 1] = e
                    end
                end
                d.edges, j.edges, j.gone = keep, {}, true
                break
            end
        end
    end
    -- Several wires between the same two points are one connection.
    for _, n in ipairs(nodes) do
        local seen, keep = {}, {}
        for _, e in ipairs(n.edges) do
            local o = e.a == n and e.b or e.a
            local twin = seen[o]
            if twin and (n.device or o.device) and not (n.device and o.device) then
                twin.sure = twin.sure or e.sure
                e.twin = true
            else seen[o] = e end
        end
        for _, e in ipairs(n.edges) do if not e.twin then keep[#keep + 1] = e end end
        n.edges = keep
    end
    -- Two runs laid end to end are one line to the reader.
    for _, n in ipairs(nodes) do
        if n.kind == "join" and #n.edges == 2 then
            local e, f = n.edges[1], n.edges[2]
            local a, b = e.a == n and e.b or e.a, f.a == n and f.b or f.a
            if a ~= b then
                e.a, e.b, e.sure = a, b, e.sure and f.sure
                for i, x in ipairs(b.edges) do if x == f then b.edges[i] = e end end
                f.gone, n.gone = true, true
            end
        end
    end
    local kept = {}
    for _, n in ipairs(nodes) do if not n.gone then kept[#kept + 1] = n end end
    for _, n in ipairs(kept) do
        if n.device then n.state, n.source = describe(n.device, net) end
        if n.kind == "join" and #n.edges == 1 then n.kind = "far" end   -- the other runs are out of range
    end

    local alone = {}
    for _, d in ipairs(scene.devices) do
        if d.nets[net.id] and not used[d.id] then
            local n = { key = "d|" .. d.id, kind = "device", device = d, edges = {}, alone = true }
            n.state, n.source = describe(d, net)
            alone[#alone + 1] = n
        end
    end
    table.sort(kept, function(a, b) return a.key < b.key end)
    return kept, alone
end

local function other(e, n) return e.a == n and e.b or e.a end

-- Walks everything connected to `from`. Returns the nodes in order and how far away each is.
local function walk(from)
    local order, steps, parent = { from }, { [from] = 0 }, {}
    local i = 1
    while order[i] do
        local n = order[i]
        for _, e in ipairs(n.edges) do
            local o = other(e, n)
            if not steps[o] then
                steps[o], parent[o] = steps[n] + 1, n
                order[#order + 1] = o
            end
        end
        i = i + 1
    end
    return order, steps, parent
end

local function farthest(from)
    local order, steps, parent = walk(from)
    local best = from
    for _, n in ipairs(order) do
        if steps[n] > steps[best] or (steps[n] == steps[best] and n.key < best.key) then best = n end
    end
    return best, steps, parent
end

-- Where the diagram starts: the source with the longest way to go from it, so that everything
-- runs downstream. Without a known source, one end of the longest path. When that is a single
-- device on a join, it starts at the join and the device goes beside it.
local function topOf(start)
    local order = walk(start)
    local top, reach = nil, -1
    for _, n in ipairs(order) do
        if n.source then
            local far, steps = farthest(n)
            if steps[far] > reach or (steps[far] == reach and n.key < top.key) then top, reach = n, steps[far] end
        end
    end
    top = top or farthest(start)
    local path = { top, #top.edges == 1 and other(top.edges[1], top) or nil }
    if path[2] and #path[2].edges > 1 then return path[2].kind == "join" and path[2] or top end
    if #path == 1 then return top end
    do   -- a single wire: put its two ends side by side
        local e = path[1].edges[1]
        local middle = { key = "wire", kind = "wire", edges = {} }
        for i, n in ipairs(path) do
            n.edges = { { a = middle, b = n, sure = e.sure or not n.device } }
            middle.edges[i] = n.edges[1]
        end
        return middle
    end
end

-- Turns the graph into a tree: kids[node] = { {node=, sure=} }, loops[node] = wires that lead
-- back to something already drawn, height[node] = how far the tree goes on from there.
local function treeOf(root)
    local order, kids, loops, height, parentEdge = { root }, { [root] = {} }, {}, {}, {}
    local counted = {}
    local i = 1
    while order[i] do
        local n = order[i]
        for _, e in ipairs(n.edges) do
            local o = other(e, n)
            if not kids[o] then
                kids[o], parentEdge[o] = {}, e
                table.insert(kids[n], { node = o, sure = e.sure })
                order[#order + 1] = o
            elseif e ~= parentEdge[n] and parentEdge[o] ~= e and not counted[e] then
                counted[e] = true
                loops[n] = (loops[n] or 0) + 1
            end
        end
        i = i + 1
    end
    for k = #order, 1, -1 do
        local h = 0
        for _, c in ipairs(kids[order[k]]) do h = math.max(h, height[c.node] + 1) end
        height[order[k]] = h
    end
    return kids, loops, height
end

-- Rows from top to bottom. A line is the vertical wire below a join or a device: it has a depth
-- and entries, the rows that it touches. A row can have: node with its stub, left (a source
-- beside the first join), dot (the join it starts at), inline (a device that other wires go on
-- from), and from (the line one level up that leads here).
local function rowsOf(root)
    local kids, loops, height = treeOf(root)
    local rows, pending = {}, nil

    local function push(line, row)
        row.line = line
        rows[#rows + 1] = row
        line.entries[#line.entries + 1] = row
        if pending then
            row.from = pending
            pending.line.entries[#pending.line.entries + 1] = row
            pending = nil
        end
        return row
    end
    local function byName(a, b)
        local x, y = a.node.device, b.node.device
        if (x ~= nil) ~= (y ~= nil) then return x ~= nil end
        if x and x.name ~= y.name then return x.name < y.name end
        return a.node.key < b.node.key
    end

    local function draw(n, depth)
        local line = { depth = depth, entries = {}, device = n.kind ~= "join" }
        local dot = n.kind == "join" and n or nil
        if n.kind ~= "join" and n.kind ~= "wire" then push(line, { node = n, inline = true, sure = true }) end
        local function add(row)
            row.dot = dot
            dot = nil
            push(line, row)
        end
        local left, right, onward = {}, {}, {}
        for _, k in ipairs(kids[n]) do
            local list = height[k.node] > 0 and onward or depth == 0 and k.node.source and not n.device and left or right
            list[#list + 1] = k
        end
        table.sort(left, byName); table.sort(right, byName)
        table.sort(onward, function(a, b)   -- the longest way on comes last
            if height[a.node] ~= height[b.node] then return height[a.node] < height[b.node] end
            return a.node.key < b.node.key
        end)
        for i = 1, math.max(#left, #right) do
            local r = right[i] or {}
            add({ node = r.node, sure = r.sure, left = left[i] })
        end
        for _ = 1, loops[n] or 0 do add({ node = { kind = "loop" }, sure = true }) end
        if dot then add({}) end
        for _, k in ipairs(onward) do
            pending = { line = line, sure = k.sure }
            draw(k.node, depth + 1)
        end
    end
    draw(root, 0)
    return rows
end

local function foldable(r)
    return r.node and r.node.device and not r.left and not r.inline and not r.from
end
-- Neighbouring devices of the same kind become one row.
local function fold(rows, onlyBare)
    local out = {}
    for _, r in ipairs(rows) do
        local p = out[#out]
        if p and (r.bare or not onlyBare) and foldable(p) and foldable(r) and p.line == r.line and p.node.device.name == r.node.device.name
            and p.node.state == r.node.state and p.bare == r.bare and p.sure == r.sure then
            p.count = (p.count or 1) + 1
            r.folded = true
        else out[#out + 1] = r end
    end
    return out
end

-- A long chain of the same device, each with its own join, becomes one row too.
local function foldChains(rows)
    local out = {}
    for i, r in ipairs(rows) do
        local p, after = out[#out], rows[i + 1]
        if p and r.from and r.dot and p.dot and r.from.line == p.line and foldable({ node = r.node, left = r.left, inline = r.inline })
            and p.node and p.node.device and not p.inline and not p.left and p.node.device.name == r.node.device.name
            and p.node.state == r.node.state and p.sure == r.sure and not (after and after.line == r.line) then
            p.count, p.chain = (p.count or 1) + 1, true
            r.folded = true
            for _, e in ipairs(r.line.entries) do if e ~= r then p.line.entries[#p.line.entries + 1] = e end end
            r.line.entries = p.line.entries
            for k = i + 1, #rows do
                if rows[k].from and rows[k].from.line == r.line then rows[k].from.line = p.line end
            end
        else out[#out + 1] = r end
    end
    return out
end

local WORDS = {
    loop = "Loops back to this network", far = "Continues out of range", loose = "Loose end",
    unclear = "Not clear what this connects to",
}

-- scene and links come from game.lua and wires.lua, nets are the networks with their labels
-- and the server's answers.
function Schematic.build(scene, links, nets, keyName)
    local shapes = {}
    local function rect(x, y, w, h, color) shapes[#shapes + 1] = { t = "rect", x = x, y = y, w = w, h = h, color = color } end
    local function line(x1, y1, x2, y2, w, color)
        shapes[#shapes + 1] = { t = "line", x1 = x1, y1 = y1, x2 = x2, y2 = y2, w = w, color = color }
    end
    -- y is the middle of the text. align: 0 left, 0.5 centre, 1 right.
    local function text(x, y, size, s, color, align, title)
        shapes[#shapes + 1] = { t = "text", x = x, y = y, size = size, text = s, color = color, align = align or 0, title = title or false }
    end
    local seen = {}   -- what the key has to explain
    -- Straight wire, dashed when the connection is worked out.
    local function wire(x1, y1, x2, y2, color, sure)
        if sure then return line(x1, y1, x2, y2, 3, color) end
        seen.guess = true
        local len = math.abs(x2 - x1) + math.abs(y2 - y1)
        local n = math.max(2, math.floor(len / 9 + 0.5))
        for i = 0, n - 1 do
            local t, u = i / n, (i + 0.55) / n
            line(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, x1 + (x2 - x1) * u, y1 + (y2 - y1) * u, 3, color)
        end
    end
    -- A square standing on its corner: a line as long as it is wide. Hollow when worked out.
    local function dot(x, y, color, sure)
        local h = 13 / 2 * 0.7071
        line(x - h, y - h, x + h, y + h, 13, color)
        if not sure then line(x - h * 0.55, y - h * 0.55, x + h * 0.55, y + h * 0.55, 7, C.solid) end
        seen[sure and "join" or "guessJoin"] = true
    end
    local function looseMark(x, y)
        line(x - 5, y - 5, x + 5, y + 5, 3, C.red); line(x - 5, y + 5, x + 5, y - 5, 3, C.red)
    end

    local blocks = {}
    for _, net in ipairs(scene and nets or {}) do
        local nodes, alone = graphOf(scene, links, net)
        local rows, visited, pieces = {}, {}, {}
        for _, n in ipairs(nodes) do
            if not visited[n] then
                local order = walk(n)
                local useful = false
                for _, o in ipairs(order) do
                    visited[o] = true
                    useful = useful or o.kind == "device" or o.kind == "loose" or o.kind == "ask"
                end
                if useful then pieces[#pieces + 1] = { start = n, size = #order } end
            end
        end
        table.sort(pieces, function(a, b)
            if a.size ~= b.size then return a.size > b.size end
            return a.start.key < b.start.key
        end)
        for _, p in ipairs(pieces) do
            for i, r in ipairs(rowsOf(topOf(p.start))) do
                r.gap = i == 1 and #rows > 0
                rows[#rows + 1] = r
            end
        end
        table.sort(alone, function(a, b)
            if a.device.name ~= b.device.name then return a.device.name < b.device.name end
            return a.key < b.key
        end)
        local nowhere = { depth = 0, entries = {} }
        for i, n in ipairs(alone) do
            rows[#rows + 1] = { node = n, sure = true, bare = true, gap = i == 1 and #rows > 0, line = nowhere }
        end
        rows = fold(rows, true)
        if #rows > 0 then blocks[#blocks + 1] = { net = net, rows = rows } end
    end

    local picture = { back = C.back, shapes = shapes }
    local function heightOf(rows)
        local h = HEAD_H
        for _, r in ipairs(rows) do h = h + ROW + (r.gap and 8 or 0) end
        return h
    end
    local total = TITLE_H + 8
    for _, b in ipairs(blocks) do total = total + heightOf(b.rows) + BLOCK_GAP end
    local cols = #blocks > 1 and total > MAX_H and 2 or 1
    local COL_W = cols == 2 and NARROW or WIDE
    local width = PAD * 2 + COL_W * cols + COL_GAP * (cols - 1)
    picture.w = width
    rect(0, 0, width, TITLE_H, C.amber)
    text(PAD, TITLE_H / 2, 15, "HOW IT IS CONNECTED", C.ink, 0, true)
    text(width - PAD, TITLE_H / 2, 12, keyName .. " CLOSES", C.ink, 1, true)
    if #blocks == 0 then
        picture.h = TITLE_H + 60
        text(width / 2, TITLE_H + 30, 14, scene and scene.complete == false and "Reading wires" or "No connected power or water devices nearby.", C.muted, 0.5)
        return picture
    end

    local netById = {}
    for _, n in ipairs(nets) do netById[n.id] = n end

    local function deviceBox(n, x1, x2, y, color, net, count, chain)
        rect(x1, y - BOX_H / 2, x2 - x1, BOX_H, C.box)
        if n.state then
            rect(x1, y - BOX_H / 2, 4, BOX_H, STATE[n.state])
            seen[n.state] = true
        else rect(x1, y - BOX_H / 2, 4, BOX_H, C.track) end
        local d = n.device
        local right = x2 - 8
        local metres = count and "" or math.floor(distance(d, scene.player) / 100 + 0.5) .. " m"
        text(right, y, 12, metres, C.muted, 1)
        right = right - #metres * CHAR_W - 8
        local also = {}
        for id in pairs(d.nets) do if id ~= net.id and netById[id] then also[#also + 1] = netById[id] end end
        table.sort(also, function(a, b) return a.id < b.id end)
        if also[1] and right - x1 > 190 then
            text(right, y, 12, also[1].label, networkColor(also[1]), 1)
            right = right - #also[1].label * CHAR_W - 8
        end
        local suffix = count and "  x" .. count .. (chain and " in a row" or "") or ""
        local room = math.floor((right - x1 - 12) / CHAR_W) - #suffix
        text(x1 + 12, y, 13, shorten(d.name, math.max(6, room)) .. suffix, n.source and color or n.state == "off" and C.muted or C.cream)
    end

    local tops = {}
    for c = 1, cols do tops[c] = TITLE_H + 8 end
    local hiddenNets = 0
    for _, b in ipairs(blocks) do
        local c = cols == 2 and tops[2] < tops[1] and 2 or 1
        local y0 = tops[c]
        local rows = b.rows
        if y0 + heightOf(rows) > MAX_H then rows = foldChains(fold(rows, false)) end
        local cut = 0
        while #rows > 1 and y0 + heightOf(rows) + 18 > MAX_H do
            local r = table.remove(rows)
            r.folded = true
            cut = cut + 1
        end
        if y0 + heightOf(rows) > MAX_H then hiddenNets = hiddenNets + 1
        else
            local color, x0 = networkColor(b.net), PAD + (c - 1) * (COL_W + COL_GAP)
            local x9 = x0 + COL_W
            local hasLeft, deepest = false, 1
            for _, r in ipairs(rows) do
                hasLeft = hasLeft or r.left ~= nil
                deepest = math.max(deepest, r.line.depth)
            end
            local trunk = x0 + (hasLeft and LEFT_W + STUB or 8)
            local step = math.min(INDENT, math.max(0, x9 - trunk - STUB - BOX_MIN) / deepest)
            local stub = math.max(16, step - 8)
            local function lineX(l)   -- the wire leaves a device just inside its box
                if l.device and l.depth > 0 then return trunk + (l.depth - 1) * step + stub + 8 end
                return trunk + l.depth * step
            end

            text(x0, y0 + HEAD_H / 2 - 2, 15, b.net.label:upper(), color, 0, true)
            local y = y0 + HEAD_H
            for _, r in ipairs(rows) do
                if r.gap then y = y + 8 end
                r.y = y + ROW / 2
                y = y + ROW
            end
            -- The lines first, then what sits on them.
            local drawn = {}
            local function drawLine(l)
                if drawn[l] then return end
                drawn[l] = true
                local last = nil
                for _, e in ipairs(l.entries) do
                    if not e.folded then
                        if last and e.y > last then line(lineX(l), last, lineX(l), e.y, 3, color) end
                        last = e.y
                    end
                end
            end
            for _, r in ipairs(rows) do
                drawLine(r.line)
                if r.from then drawLine(r.from.line) end
            end
            for _, r in ipairs(rows) do
                local x = lineX(r.line)
                if r.from then
                    local px = lineX(r.from.line)
                    wire(px, r.y, x, r.y, color, r.from.sure)
                end
                if r.left then
                    wire(x0 + LEFT_W, r.y, x, r.y, color, r.left.sure)
                    deviceBox(r.left.node, x0, x0 + LEFT_W, r.y, color, b.net)
                end
                local n = r.node
                local bx = r.inline and x - 8 or x + stub
                if n then
                    if not r.inline and not r.bare then wire(x, r.y, bx, r.y, color, r.sure) end
                    if n.device then
                        deviceBox(n, bx, x9, r.y, color, b.net, r.count, r.chain)
                        if r.bare then text(bx - 4, r.y, 12, "?", C.muted, 1); seen.alone = true end
                    elseif n.kind == "ask" then
                        rect(bx, r.y - 8, 16, 16, C.cream)
                        text(bx + 8, r.y, 13, "?", C.ink, 0.5, true)
                        local s = n.names[1] == n.names[2] and "One of two: " .. n.names[1] or n.names[1] .. " or " .. n.names[2]
                        text(bx + 24, r.y, 13, shorten(s, math.floor((x9 - bx - 24) / CHAR_W)), C.cream)
                    elseif n.kind == "loose" then
                        looseMark(bx, r.y)
                        text(bx + 14, r.y, 13, WORDS.loose, C.red)
                    elseif WORDS[n.kind] then
                        text(bx + 6, r.y, 12, WORDS[n.kind], C.muted)
                    end
                end
                if r.dot then dot(x, r.y, color, r.dot.sure) end
            end
            if cut > 0 then
                text(trunk + STUB, y + 8, 12, "+" .. cut .. " more rows", C.muted)
                y = y + 18
            end
            tops[c] = y + BLOCK_GAP
        end
    end

    local bottom = tops[1]
    for _, t in ipairs(tops) do bottom = math.max(bottom, t) end
    local note = scene.complete == false and "Reading wires" or hiddenNets > 0 and "+" .. hiddenNets .. " more networks nearby" or nil
    if note then
        text(PAD, bottom, 12, note, C.muted)
        bottom = bottom + 16
    end

    -- Key: only what is on the diagram right now.
    rect(0, bottom, width, 1, C.track)
    local x, y, first = PAD, bottom + KEY_H / 2, networkColor(blocks[1].net)
    local function key(w, mark, label)
        local total = w + 7 + #label * 6.6
        if x + total > width - PAD then x, y = PAD, y + 20 end
        mark(x)
        text(x + w + 7, y, 12, label, C.cream)
        x = x + total + 16
    end
    local was = {}
    for k, v in pairs(seen) do was[k] = v end
    if was.join then key(24, function(l) line(l, y, l + 24, y, 3, first); dot(l + 12, y, first, true) end, "Joined") end
    if was.guessJoin then key(24, function(l) line(l, y, l + 24, y, 3, first); dot(l + 12, y, first, false) end, "Joined, worked out") end
    if was.guess then key(26, function(l) wire(l, y, l + 26, y, first, false) end, "Link, worked out") end
    if was.alone then key(8, function(l) text(l, y, 12, "?", C.muted) end, "No wire found") end
    for _, s in ipairs({ { "on", "On" }, { "idle", "Idle" }, { "off", "Off" } }) do
        if was[s[1]] then key(4, function(l) rect(l, y - 7, 4, 14, STATE[s[1]]) end, s[2]) end
    end
    picture.h = y + KEY_H / 2
    return picture
end

return Schematic
