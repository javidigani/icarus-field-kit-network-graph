-- Tests for the parts that don't touch the game. Run from the repository root:
--   lua IcarusVanillaPlus_NetworkGraph/tests/logic_test.lua
package.path = "IcarusVanillaPlus_NetworkGraph/Scripts/?.lua;" .. package.path
local Model, Poller, Layout = require("model"), require("poller"), require("layout")
local Wires, Schematic = require("wires"), require("schematic")

local passed = 0
local function check(cond, what) if not cond then error("FAILED: " .. what, 2) end; passed = passed + 1 end

local function group(name, on, flow, max, idle, off)
    return { row = name, name = name, on = on, idle = idle or 0, off = off or 0, flow = flow, max = max }
end
local function answer(resource, supply, max, demand, met, makers, users, storage)
    return { resource = resource, supply = supply, maxSupply = max, demand = demand, satisfied = met,
        priorityDemand = 0, satisfiedPriority = 0,
        supplyDevices = makers, demandDevices = users, storageDevices = storage or {} }
end
local function tank(actor, stored) return { actor = actor, name = "Water Tank", state = "on", flow = 1, stored = stored, capacity = 100 } end

-- Dependency: a pump uses power and supplies water, so water comes after power.
do
    local power = answer("Energy", 100, 100, 150, 100, { group("Generator", 1, 100, 100) },
        { group("Water Pump", 1, 50, 50), group("Furnace", 1, 50, 100) })
    local water = answer("Water", 10, 10, 5, 5, { group("Water Pump", 1, 10, 10) }, { group("Crop Plot", 5, 5, 5) })
    local function net(id, label, r, d) return { id = id, label = label, resource = r, data = d } end
    local nodes = Model.build({ net("w", "Water 1", "Water", water), net("p", "Power 1", "Energy", power) },
        { { name = "Water Pump", nets = { "p", "w" } }, { name = "Water Pump", nets = { "p", "w" } } })
    check(nodes[1].id == "p" and nodes[2].id == "w", "upstream network comes first")
    check(nodes[1].level == "bad" and nodes[1].statusText == "Short by 50", "shortage is reported")
    check(nodes[2].statusText == "5 spare", "spare is reported")
    local note = nodes[2].supply[1].notes
    check(#note == 1 and note[1].text == "needs Power 1 (short)" and note[1].bad, "upstream shortage shows once downstream")
end

-- Two networks that need each other must not loop forever.
do
    local a = answer("Energy", 1, 1, 1, 1, { group("Gen", 1, 1, 1) }, { group("Pump", 1, 1, 1) })
    local b = answer("Water", 1, 1, 1, 1, { group("Pump", 1, 1, 1) }, { group("Gen", 1, 1, 1) })
    local nodes = Model.build({ { id = "a", label = "A", resource = "Energy", data = a }, { id = "b", label = "B", resource = "Water", data = b } },
        { { name = "Pump", nets = { "a", "b" } }, { name = "Gen", nets = { "a", "b" } } })
    check(#nodes == 2, "a dependency loop still lists both networks")
end

-- Poller: one question at a time, never files an old answer under the wrong network.
do
    local sent, current = {}, nil
    local p = Poller.new({
        send = function(id) sent[#sent + 1] = id end,
        read = function() return current end,
        fits = function(id, d) return (id:sub(1, 1) == "p") == (d.resource == "Energy") end,
    }, 2)
    local one = answer("Energy", 1, 1, 1, 1, {}, {})
    local two = answer("Energy", 2, 2, 2, 2, {}, {})
    local ids = { "p1", "p2", "w1" }
    p:step(ids, 0); current = one
    check(#sent == 1, "asks right away")
    p:step(ids, 1); check(p.answers.p1 == nil, "waits for the server")
    p:step(ids, 2); check(p.answers.p1.data == one and sent[2] == "p2", "keeps the answer and moves on")
    p:step(ids, 4); check(p.answers.p2 == nil, "an unchanged answer is not trusted at once")
    current = two
    p:step(ids, 6); check(p.answers.p2.data == two and sent[3] == "w1", "takes the new answer")
    for t = 8, 14, 2 do p:step(ids, t) end
    check(p.answers.w1 == nil and sent[4] == "p1", "gives up on a mismatch and moves on")
    p:interrupt(); p:step(ids, 15); check(#sent == 5, "asks again after an interruption")
    p:step({}, 16); check(next(p.answers) == nil, "forgets networks that are gone")
end

-- Poller: a single network is asked for once and then only read; storage trend follows.
do
    local sent, current = 0, answer("Water", 1, 1, 1, 1, {}, {}, { tank("t", 50) })
    local p = Poller.new({ send = function() sent = sent + 1 end, read = function() return current end,
        fits = function() return true end }, 1)
    for t = 0, 3 do p:step({ "w" }, t) end
    current = answer("Water", 1, 1, 1, 1, {}, {}, { tank("t", 40) })
    p:step({ "w" }, 4)
    check(sent == 1, "a single network is asked for once")
    check(p.answers.w.trend == "draining", "falling storage is draining")
end

-- Layout: shapes stay inside the panel, and hidden rows are added up.
do
    local users = {}
    for i = 1, 10 do users[i] = group("Device number " .. i .. " with a long name", 1, i, i) end
    local nets = {}
    for i = 1, 8 do nets[i] = { id = tostring(i), label = "Power " .. i, resource = "Energy",
        data = answer("Energy", 55, 60, 55, 55, { group("Gen", 1, 55, 60) }, users) } end
    local pic = Layout.build(Model.build(nets, {}), "F4")
    local more, rest = false, false
    for _, s in ipairs(pic.shapes) do
        if s.t == "rect" then check(s.x >= 0 and s.x + s.w <= pic.w and s.y + s.h <= pic.h, "rectangle inside panel") end
        if s.t == "text" and s.text:find("more networks nearby") then more = true end
        if s.t == "text" and s.text == "5 on" then rest = true end
    end
    check(more and rest and pic.h < 1000, "overflow is counted, not cut")
    check(#Layout.build({}, "F4").shapes > 0, "empty panel says so")
end

-- The first real base this ran on: ten kinds of users, one of them switched off.
do
    local users = { group("Organic Residue Cleanser", 1, 2500, 2500), group("Powered Creature Deterrent", 1, 1500, 1500),
        group("Heavy Air Conditioner", 2, 500, 500), group("Basic Wall Light", 2, 300, 300, 0, 1) }
    for _, n in ipairs({ "Charging Station", "Electric Furnace", "Electronic Food Trough", "Filtered Water Trough", "Flow Meter" }) do
        users[#users + 1] = group(n, 0, 0, 0, 1)
    end
    users[#users + 1] = group("Electric Stove", 0, 0, 0, 0, 1)
    local nodes = Model.build({ { id = "p", label = "Power 1", resource = "Energy", data = answer("Energy", 10250, 10250, 4950, 4950,
        { group("Biofuel Generator", 1, 5000, 5000), group("Wind Turbine", 3, 5250, 5250) }, users) } }, {})
    check(nodes[1].supply[1].name == "Wind Turbine", "biggest supplier first")
    check(nodes[1].demand[10].name == "Electric Stove", "switched off devices last")
    local seen = {}
    for _, s in ipairs(Layout.build(nodes, "F4").shapes) do if s.t == "text" then seen[s.text] = true end end
    for _, t in ipairs({ "Organic Residue Cleanser", "Powered Creature Deterrent", "Electric Stove", "off", "idle", "1 off", "Basic Wall Light  x3" }) do
        check(seen[t], "shows " .. t)
    end
end

-- Wiring. A small base in metres: a generator, a trunk with a branch to a furnace, a light at
-- the end, two devices close together, a pipe that crosses the trunk and a wire to nowhere.
local function base(o)
    local function p(x, y) return { x = x * 100, y = y * 100, z = 0 } end
    local function run(id, net, ...)
        local pts = {}
        for i, q in ipairs({ ... }) do pts[i] = p(q[1], q[2]) end
        return { id = id, net = net, points = pts }
    end
    local function dev(name, x, y, net, pointer)
        local d = p(x, y)
        d.id, d.name, d.nets, d.plugs, d.runs = name, name, { [net] = true }, { [net] = p(x, y) }, {}
        if o.told and pointer then d.runs[pointer] = true end
        return d
    end
    local s = { player = { x = 0, y = 0, z = 0, yaw = 90 }, radius = 10000, complete = true,
        runs = { run("trunk1", "p", { -10, 0 }, { 0, 0 }), run("trunk2", "p", { 0, 0 }, { 10, 0 }),
            run("branch", "p", { 0, 0 }, { 0, 5 }), run("between", "p", { 0, 5 }, { 3, 8 }),
            run("stray", "p", { -5, -5 }, { -8, -5 }), run("pipe", "w", { 5, -6 }, { 5, 6 }) },
        devices = { dev("Generator", -10, 0, "p", "trunk1"), dev("Light", 10, 0, "p", "trunk2"),
            dev("Left", 2.5, 8, "p", "between"), dev("Right", 3.5, 8, "p"), dev("Sink", 5, 6, "w", "pipe"), dev("Barrel", 5, -6, "w") } }
    if o.host then
        for _, r in ipairs(s.runs) do r.known = { joins = {}, devices = {} } end
        local known = {}
        for _, r in ipairs(s.runs) do known[r.id] = r.known end
        known.trunk1.joins = { { run = "trunk2", index = 1, otherIndex = 0 }, { run = "branch", index = 1, otherIndex = 0 } }
        known.trunk2.joins = { { run = "trunk1", index = 0, otherIndex = 1 } }
        known.branch.joins = { { run = "between", index = 1, otherIndex = 0 } }
        known.trunk1.devices = { { device = "Generator", side = "first" } }
        known.trunk2.devices = { { device = "Light", side = "last" } }
        known.between.devices = { { device = "Right", side = "last" } }
        known.pipe.devices = { { device = "Barrel", side = "first" }, { device = "Sink", side = "last" } }
    end
    return s
end
local function ends(s, id) for _, r in ipairs(s.runs) do if r.id == id then return r.ends end end end
local function texts(s, l)
    local out = {}
    local nets = { { id = "p", label = "Power 1", resource = "Energy" }, { id = "w", label = "Water 1", resource = "Water" } }
    local pic = Schematic.build(s, l, nets, "F4")
    for _, q in ipairs(pic.shapes) do
        if q.t == "text" then out[q.text] = true end
        if q.t == "rect" then check(q.x >= 0 and q.x + q.w <= pic.w and q.y >= 0 and q.y + q.h <= pic.h, "diagram stays inside the panel") end
        if q.t == "line" then check(math.min(q.x1, q.x2) >= 0 and math.max(q.x1, q.x2) <= pic.w and math.max(q.y1, q.y2) <= pic.h, "wires stay inside the panel") end
    end
    return out
end

-- Hosting: the world's records decide, also where two devices are equally close.
do
    local s = base({ host = true, told = true })
    local l = Wires.link(s)
    check(l.guessed == 0 and #l.joins == 2, "hosting guesses nothing")
    local e = ends(s, "between").last
    check(#e.devices >= 1 and e.devices[1].device.name == "Right" and e.devices[1].sure and not e.either, "hosting uses the recorded device")
    check(ends(s, "stray").first.loose and ends(s, "stray").last.loose, "hosting shows a loose wire")
    check(not ends(s, "trunk1").last.loose, "a joined end isn't loose")
    local t = texts(s, l)
    check(t["Joined"] and not t["Joined, worked out"] and not t["Link, worked out"] and t["Loose end"], "hosting key")
    check(l.joins[1].net == "p" and l.joins[2].net == "p", "a pipe crossing a wire is not a join")
end

-- Dedicated server or someone else's world: devices tell which run they use, the rest is worked out.
do
    local s = base({ told = true })
    local l = Wires.link(s)
    check(l.exact == 0 and l.told == 4, "uses what devices tell")
    check(ends(s, "trunk1").first.devices[1].sure, "a told link is certain")
    check(ends(s, "between").last.devices[1].device.name == "Left" and not ends(s, "between").last.either, "a told link settles a tie")
    local barrel = ends(s, "pipe").first.devices[1]
    check(barrel.device.name == "Barrel" and not barrel.sure, "a device that tells nothing is worked out")
    check(#l.joins == 2 and not l.joins[1].sure, "joins are worked out")
    check(texts(s, l)["Joined, worked out"], "worked out joins are marked")
end

-- The same without any help from the devices.
do
    local s = base({})
    local l = Wires.link(s)
    local e = ends(s, "between").last
    check(l.told == 0 and #e.devices == 2 and e.either and not e.devices[1].sure, "doesn't pick between two close devices")
    local t = texts(s, l)
    check(t["Left or Right"] and t["?"] and t["Link, worked out"], "guesses are marked")
    s = base({}); s.devices[4].runs.trunk2 = true
    Wires.link(s)
    e = ends(s, "between").last
    check(#e.devices == 1 and e.devices[1].device.name == "Left", "a device on another run is the less likely one")
end

-- Records that couldn't be read must not turn every wire into a loose end.
do
    local s = base({ told = true })
    for _, r in ipairs(s.runs) do r.known = { joins = {}, devices = {} } end
    local l = Wires.link(s)
    check(#l.joins == 2 and not ends(s, "trunk1").last.loose, "empty records fall back to working it out")
    s = base({}); s.complete = false
    Wires.link(s)
    check(not ends(s, "stray").last.loose, "nothing is loose while wires are still being read")
    s = base({}); s.radius = 600
    Wires.link(s)
    check(not ends(s, "stray").last.loose, "ends out of range are not called loose")
end

-- An exact end whose device is out of range is not loose.
do
    local s = base({ host = true })
    table.remove(s.devices, 1)
    Wires.link(s)
    check(not ends(s, "trunk1").first.loose, "a device out of range still counts")
end

-- Two wires that meet at a device: the line runs through the device, without an extra join.
do
    local function pt(x) return { x = x, y = 0, z = 0 } end
    local function dev(name, x) local d = pt(x); d.id, d.name, d.nets, d.plugs, d.runs = name, name, { p = true }, { p = pt(x) }, {}; return d end
    local s = { player = pt(0), radius = 10000, complete = true, devices = { dev("Generator", 0), dev("Meter", 500), dev("Lamp", 900) },
        runs = { { id = "a", net = "p", points = { pt(0), pt(500) } }, { id = "b", net = "p", points = { pt(500), pt(900) } } } }
    local seen = {}
    for _, q in ipairs(Schematic.build(s, Wires.link(s), { { id = "p", label = "Power 1", resource = "Energy" } }, "F4").shapes) do
        if q.t == "text" then seen[q.text] = (seen[q.text] or 0) + 1 end
    end
    check(seen.Generator == 1 and seen.Meter == 1 and seen.Lamp == 1, "every device shows once")
    check(not seen["Joined, worked out"] and not seen["Loops back to this network"], "a device in the line is not a join or a loop")
end

-- Random wiring, loops included: every device shows once and no box covers another.
do
    local seed = 7
    local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed // 65536 % n end
    for size = 2, 40 do
        local s = { player = { x = 0, y = 0, z = 0 }, radius = 100000, complete = true, runs = {}, devices = {} }
        for i = 1, size do
            local p = { x = i * 1000, y = rnd(20) * 1000, z = 0 }
            s.devices[i] = { id = "d" .. i, name = "Device " .. i, nets = { p = true }, plugs = {}, runs = {}, x = p.x, y = p.y, z = 0 }
            if i > 1 then
                local o = s.devices[1 + rnd(i - 1)]
                s.runs[#s.runs + 1] = { id = "r" .. i, net = "p", points = { p, { x = o.x, y = o.y + rnd(2) * 500, z = 0 }, { x = o.x, y = o.y, z = 0 } } }
            end
            if i % 5 == 0 then
                local o = s.devices[1 + rnd(i - 1)]
                s.runs[#s.runs + 1] = { id = "x" .. i, net = "p", points = { p, { x = o.x, y = o.y, z = 0 } } }
            end
        end
        local names, boxes = {}, {}
        for _, q in ipairs(Schematic.build(s, Wires.link(s), { { id = "p", label = "Power 1", resource = "Energy" } }, "F4").shapes) do
            if q.t == "text" and q.text:find("^Device") then names[q.text] = (names[q.text] or 0) + 1 end
            if q.t == "rect" and q.h == 22 and q.w > 50 then
                for _, b in ipairs(boxes) do check(q.y + 22 <= b.y or b.y + 22 <= q.y or q.x + q.w <= b.x or b.x + b.w <= q.x, "boxes don't overlap") end
                boxes[#boxes + 1] = q
            end
        end
        for i = 1, size do
            check(size > 25 or names["Device " .. i] == 1, "device " .. i .. " of " .. size .. " shows once")
            check((names["Device " .. i] or 0) <= 1, "no device shows twice")
        end
    end
end

-- Every step of a chain is a level deeper, things on one join share a level, and that holds for
-- wires that go from device to device as well as for joins along a wire.
do
    local function pt(x, y) return { x = x * 1000, y = (y or 0) * 1000, z = 0 } end
    local function dev(name, x, y, id) local d = pt(x, y); d.id, d.name, d.nets, d.plugs, d.runs = id or name, name, { p = true }, { p = pt(x, y) }, {}; return d end
    local function run(id, ...) return { id = id, net = "p", points = { ... } } end
    local data = answer("Energy", 1, 1, 1, 1, { group("Generator", 1, 1, 1) }, {})
    local function lay(devices, runs)
        local s = { player = pt(0), radius = 1e7, complete = true, devices = devices, runs = runs }
        local x, all = {}, {}
        local pic = Schematic.build(s, Wires.link(s), { { id = "p", label = "Power 1", resource = "Energy", data = data } }, "F4")
        for _, q in ipairs(pic.shapes) do if q.t == "text" then x[q.text] = q.x; all[#all + 1] = q.text end end
        return x, all, pic
    end
    local x = lay({ dev("Generator", 0), dev("A", 1), dev("B", 2), dev("C", 3) },
        { run("1", pt(0), pt(1)), run("2", pt(1), pt(2)), run("3", pt(2), pt(3)) })
    check(x.Generator < x.A and x.A < x.B and x.B < x.C, "device to device: each step is deeper")

    x = lay({ dev("Generator", 0), dev("A", 1, 1), dev("B", 2, 1), dev("B2", 2, -1), dev("C", 3, 1), dev("D", 4) },
        { run("t", pt(0), pt(1), pt(2), pt(3), pt(4)), run("a", pt(1), pt(1, 1)), run("b", pt(2), pt(2, 1)), run("b2", pt(2), pt(2, -1)), run("c", pt(3), pt(3, 1)) })
    check(x.Generator < x.A and x.A < x.B and x.B < x.C, "joins along a wire: each step is deeper")
    check(x.B == x.B2 and x.C == x.D, "things on one join share a level")

    x = lay({ dev("Generator", 0), dev("Hub", 1), dev("Left", 1, 1), dev("Left end", 1, 2), dev("Right", 1, -1), dev("Right end", 1, -2) },
        { run("g", pt(0), pt(1)), run("l", pt(1), pt(1, 1)), run("m", pt(1, 1), pt(1, 2)), run("r", pt(1), pt(1, -1)), run("s", pt(1, -1), pt(1, -2)) })
    check(x.Generator < x.Hub and x.Hub < x.Left and x.Left == x.Right, "two branches start on the same level")
    check(x["Left end"] == x["Right end"] and x.Left < x["Left end"], "and both go one deeper")

    local devices, runs, trunk = { dev("Generator", 0) }, {}, { pt(0) }
    for i = 1, 60 do
        devices[#devices + 1] = dev("Light", i, 1, "l" .. i)
        trunk[#trunk + 1] = pt(i)
        runs[#runs + 1] = run("b" .. i, pt(i), pt(i, 1))
    end
    devices[#devices + 1] = dev("Stove", 61)
    trunk[#trunk + 1] = pt(61)
    runs[#runs + 1] = { id = "trunk", net = "p", points = trunk }
    local _, all, pic = lay(devices, runs)
    local folded, stove = false, false
    for _, s in ipairs(all) do folded = folded or s:find("in a row") ~= nil; stove = stove or s == "Stove" end
    check(folded and stove and pic.h < 1000, "a long chain of the same device folds, and what follows it still shows")
end

print("ok, " .. passed .. " checks passed")
