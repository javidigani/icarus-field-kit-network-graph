-- Turns the raw network answers into a dependency graph: who supplies each network,
-- who uses it, and which networks depend on each other through a shared device
-- (a water pump uses Power and supplies Water).
-- Plain Lua with no game calls, so it can be tested outside the game.

local Model = {}

local TIGHT = 0.9   -- "almost at capacity" from 90% of the most the producers can make

local TYPE_LABEL = {
    Energy = "Power", Water = "Water", Fuel = "Biofuel", Oxygen = "Oxygen",
    CrudeOil = "Crude oil", RefinedOil = "Refined oil",
}
function Model.typeLabel(t) return TYPE_LABEL[t] or t end

-- Gives every network a name that stays the same while you walk around:
-- "Power 1", "Power 2", ... in the order they were first seen.
function Model.newNamer()
    local byId, count = {}, {}
    return function(id, resource)
        if not byId[id] then
            count[resource] = (count[resource] or 0) + 1
            byId[id] = Model.typeLabel(resource) .. " " .. count[resource]
        end
        return byId[id]
    end
end

local function status(d)
    local demand, max = d.demand, d.maxSupply
    local short = math.max(demand - d.satisfied, d.priorityDemand - d.satisfiedPriority)
    if demand <= 0 and d.priorityDemand <= 0 then
        if max <= 0 then return "idle", "Nothing running" end
        return "ok", max .. " spare"
    end
    if short > 0 then
        if d.supply <= 0 then return "bad", "No supply" end
        return "bad", "Short by " .. short
    end
    if demand > max then return "warn", "Using storage, " .. (demand - max) .. " over" end
    if demand >= max * TIGHT then return "warn", "Almost full, " .. (max - demand) .. " spare" end
    return "ok", (max - demand) .. " spare"
end

local function deviceState(g)
    if g.on > 0 then return "on" end
    if g.idle > 0 then return "idle" end
    return "off"
end

local STATE_ORDER = { on = 1, idle = 2, off = 3 }
local function groups(list)
    local out = {}
    for _, g in ipairs(list) do
        out[#out + 1] = {
            name = g.name, count = g.on + g.idle + g.off, on = g.on, idle = g.idle, off = g.off,
            state = deviceState(g),
            flow = g.flow, max = g.max, notes = {},
        }
    end
    table.sort(out, function(a, b)
        if a.flow ~= b.flow then return a.flow > b.flow end
        if a.state ~= b.state then return STATE_ORDER[a.state] < STATE_ORDER[b.state] end
        if a.max ~= b.max then return a.max > b.max end
        return a.name < b.name
    end)
    return out
end

-- Storage devices arrive one by one; show them as one entry per kind.
local function storageGroups(list)
    local byName, out = {}, {}
    for _, s in ipairs(list) do
        local g = byName[s.name]
        if not g then
            g = { name = s.name, count = 0, stored = 0, capacity = 0, flow = 0, state = "off", notes = {} }
            byName[s.name] = g
            out[#out + 1] = g
        end
        g.count = g.count + 1
        g.stored, g.capacity = g.stored + s.stored, g.capacity + s.capacity
        g.flow = g.flow + math.abs(s.flow)
        if s.state == "on" or (s.state == "idle" and g.state == "off") then g.state = s.state end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function byName(list, name)
    for _, g in ipairs(list) do if g.name == name then return g end end
end

-- nets: { {id=, label=, resource=, distance=, data=, trend=} }; data is nil until the
-- server has answered. links: { {name=, nets={id, id}} }, one per nearby device that sits
-- on more than one network. Returns the networks in order, upstream ones first.
function Model.build(nets, links)
    local nodes, byId = {}, {}
    for _, n in ipairs(nets) do
        local node = { id = n.id, label = n.label, resource = n.resource, distance = n.distance,
            supply = {}, demand = {}, storage = {}, needs = {} }
        if n.data then
            local d = n.data
            node.ready = true
            node.supply, node.demand, node.storage = groups(d.supplyDevices), groups(d.demandDevices), storageGroups(d.storageDevices)
            node.totals = { supply = d.supply, maxSupply = d.maxSupply, demand = d.demand, satisfied = d.satisfied }
            node.level, node.statusText = status(d)
            local stored, capacity = 0, 0
            for _, s in ipairs(node.storage) do stored, capacity = stored + s.stored, capacity + s.capacity end
            if capacity > 0 then node.stored, node.capacity, node.trend = stored, capacity, n.trend end
        else
            node.level, node.statusText = "wait", "Asking the server"
        end
        nodes[#nodes + 1] = node
        byId[n.id] = node
    end

    -- A device that uses network A and supplies network B makes B depend on A.
    local seen = {}
    for _, l in ipairs(links) do
        for _, a in ipairs(l.nets) do
            for _, b in ipairs(l.nets) do
                local from, to = byId[a], byId[b]
                local key = l.name .. "|" .. a .. "|" .. b
                if a ~= b and from and to and not seen[key] then
                    local user, maker = byName(from.demand, l.name), byName(to.supply, l.name)
                    if user and maker then
                        seen[key] = true
                        user.notes[#user.notes + 1] = { text = "feeds " .. to.label }
                        maker.notes[#maker.notes + 1] = { text = "needs " .. from.label, from = from }
                        to.needs[from.id] = true
                    end
                end
            end
        end
    end
    for _, n in ipairs(nodes) do
        for _, g in ipairs(n.supply) do
            for _, note in ipairs(g.notes) do
                if note.from then
                    note.bad = note.from.level == "bad"
                    if note.bad then note.text = note.text .. " (short)" end
                    note.from = nil
                end
            end
        end
    end

    -- Upstream first. A loop (a pump that cools its own generator) is broken at the
    -- network that was listed first.
    local ordered, done, visiting = {}, {}, {}
    local function visit(n)
        if done[n.id] or visiting[n.id] then return end
        visiting[n.id] = true
        for _, other in ipairs(nodes) do if n.needs[other.id] then visit(other) end end
        done[n.id] = true
        ordered[#ordered + 1] = n
    end
    for _, n in ipairs(nodes) do visit(n) end
    return ordered
end

return Model
