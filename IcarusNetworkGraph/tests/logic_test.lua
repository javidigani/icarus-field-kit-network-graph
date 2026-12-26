-- Tests for the parts that don't touch the game. Run from the repository root:
--   lua IcarusNetworkGraph/tests/logic_test.lua
package.path = "IcarusNetworkGraph/Scripts/?.lua;" .. package.path
local Model, Poller, Layout = require("model"), require("poller"), require("layout")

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

print("ok, " .. passed .. " checks passed")
