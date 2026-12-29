-- Everything that touches the game: finds nearby connected devices and asks the server
-- about their networks, with the same request the game's own Resource Network Inspector
-- uses. It never changes a device, a connection or a priority.
-- Only plain values leave this file. Game objects are looked up again on every use,
-- because touching an object the game has freed crashes it.

local Tracker = require("tracker")

local Game = { log = function(_) end }

local LIBRARY = "/Script/Icarus.Default__ResourceNetworkFunctionLibrary"
local RESOURCE_BY_CLASS = {
    EnergyComponent = "Energy", WaterComponent = "Water", FuelComponent = "Fuel",
    OxygenComponent = "Oxygen", CrudeOilComponent = "CrudeOil", RefinedOilComponent = "RefinedOil",
}
local STATES = { [0] = "on", [1] = "idle", [2] = "off" }

-- Every connection a device has to a power, water or other network.
Tracker.add("connections", "/Script/Icarus.ResourceNetworkComponent", "ResourceNetworkComponent")

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end
local function pathOf(o) return o:GetFullName():match("^%S+%s+(.+)$") end

-- The game engine object lives as long as the game, so it is safe to keep.
local engine = nil
function Game.controller()
    if not valid(engine) then engine = FindFirstOf("GameEngine") end
    if not valid(engine) then return nil end
    local ok, pc = pcall(function() return engine.GameViewport.GameInstance.LocalPlayers[1].PlayerController end)
    return ok and valid(pc) and pc or nil
end

local seededWorld = nil
-- Looks through all loaded objects once per world, the first time the panel opens.
-- After that the game tells the tracker about new devices.
function Game.enterWorld(world)
    if world == seededWorld then return false end
    seededWorld = world
    Tracker.clear("connections")
    Tracker.seed("connections")
    Game.log(Tracker.count("connections") .. " device connections found")
    return true
end

local rowNames, actorNames = {}, {}

local function prettify(row) return (row:gsub("_", " ")) end

local function rowName(row)
    if not rowNames[row] then
        local ok, s = pcall(function()
            return StaticFindObject(LIBRARY):GetDeviceDisplayNameFromRow(FName(row)):ToString()
        end)
        rowNames[row] = ok and s ~= "" and s or prettify(row)
    end
    return rowNames[row]
end

local function actorName(actor, path)
    if not actorNames[path] then
        local ok, s = pcall(function() return StaticFindObject(LIBRARY):GetDeviceDisplayName(actor):ToString() end)
        if not ok or s == "" then
            s = prettify(actor:GetClass():GetFName():ToString():gsub("^BP_", ""):gsub("_C$", ""))
        end
        actorNames[path] = s
    end
    return actorNames[path]
end

-- Returns nets = { {id=, resource=, distance=} } nearest first, links = { {name=, nets={}} } for
-- devices on several networks, and netsOf[device path] = { [network id] = true }.
function Game.nearby(pc, radius)
    local pawn = pc.Pawn
    if not valid(pawn) then return nil end
    local here = pawn:K2_GetActorLocation()
    local px, py, pz = here.X, here.Y, here.Z
    local byNet, nets, netsOf, names = {}, {}, {}, {}
    Tracker.each("connections", function(comp)
        local net = comp.Network
        if not valid(net) then return end
        local resource = RESOURCE_BY_CLASS[comp:GetClass():GetFName():ToString()]
        local actor = comp:GetOwner()
        if not resource or not valid(actor) then return end
        local l = actor:K2_GetActorLocation()
        local distance = math.sqrt((l.X - px) ^ 2 + (l.Y - py) ^ 2 + (l.Z - pz) ^ 2) / 100
        local id, device = pathOf(net), pathOf(actor)
        netsOf[device] = netsOf[device] or {}
        netsOf[device][id] = true
        if next(netsOf[device], next(netsOf[device])) then names[device] = actorName(actor, device) end
        if distance <= radius then
            local n = byNet[id]
            if not n then
                n = { id = id, resource = resource, distance = distance }
                byNet[id] = n
                nets[#nets + 1] = n
            end
            n.distance = math.min(n.distance, distance)
        end
    end)
    table.sort(nets, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.id < b.id
    end)
    local links = {}
    for device, name in pairs(names) do
        local l = { name = name, nets = {} }
        for id in pairs(netsOf[device]) do l.nets[#l.nets + 1] = id end
        table.sort(l.nets)
        links[#links + 1] = l
    end
    table.sort(links, function(a, b) return a.name < b.name end)
    return nets, links, netsOf
end

-- Wires and pipes. A network lists its runs (one wire or pipe each) and a run is drawn as
-- a row of short mesh pieces. Those pieces reach every player. What each run is joined to
-- is only known on the PC that runs the world, so elsewhere wires.lua works it out.
local SPLINE_MESH = "/Script/Engine.SplineMeshComponent"
-- Blueprint structs keep the full generated names of their fields.
local JOIN_LIST = "SplineIdexStructs_4_3F9A1FF245031817B0965A82DE820222"
local JOIN_RUN = "Spline_2_988E055F4683677F323BF8842D0B8F22"
local JOIN_INDEX = "Index_5_632003B344803A620E3D7497A4BC9F54"
local PLUGS = { Energy = "Electric", Water = "Water", Fuel = "Fuel", CrudeOil = "Crude_Oil", RefinedOil = "Refined_Oil" }
local PIECES_PER_SCAN = 150   -- a large base is read over several scans, to avoid a hitch
local SHAPE_SECONDS = 15      -- a run's shape is read again this often, or when it grows
local RETRIES = 5             -- how often to ask again at once for pieces that are missing

local shapes = {}   -- run path -> { count=, at=, points=, missing=, tries= }
function Game.forgetShapes() shapes = {} end

local function unwrap(e)
    if type(e) == "userdata" or type(e) == "table" then
        local ok, v = pcall(function() return e:get() end)
        if ok then return v end
    end
    return e
end

-- A point of a component in world coordinates.
local function toWorld(t, p)
    local q, s, m = t.Rotation, t.Scale3D, t.Translation
    local x, y, z = p.X * s.X, p.Y * s.Y, p.Z * s.Z
    local tx, ty, tz = 2 * (q.Y * z - q.Z * y), 2 * (q.Z * x - q.X * z), 2 * (q.X * y - q.Y * x)
    return { x = m.X + x + q.W * tx + q.Y * tz - q.Z * ty,
             y = m.Y + y + q.W * ty + q.Z * tx - q.X * tz,
             z = m.Z + z + q.W * tz + q.X * ty - q.Y * tx }
end

-- The points of a run in order. missing is true while some pieces haven't arrived.
local function readShape(run, count)
    local points, missing = {}, false
    local function add(mesh)
        if not valid(mesh) then missing = true; return end
        if not mesh:IsA(SPLINE_MESH) then return end
        local t = mesh:K2_GetComponentToWorld()
        local a, b = toWorld(t, mesh:GetStartPosition()), toWorld(t, mesh:GetEndPosition())
        if #points == 0 then points[1] = a end
        points[#points + 1] = b
    end
    run.SplineSegmentRepresentations:ForEach(function(_, e) add(e:get()) end)
    if #points == 0 then   -- the list hasn't arrived: use the pieces attached to the run
        for _, e in ipairs(run:K2_GetComponentsByClass(StaticFindObject(SPLINE_MESH))) do add(unwrap(e)) end
        missing = #points == 0
    end
    return { count = count, points = points, missing = missing }
end

-- What the world's own PC knows: the runs joined to this one and the devices at its ends.
local function readLinks(run)
    local links = { joins = {}, devices = {} }
    run.ConnectionMap:ForEach(function(k, v)
        local index = unwrap(k)
        unwrap(v)[JOIN_LIST]:ForEach(function(_, e)
            local other = e:get()
            local run2 = other[JOIN_RUN]
            if valid(run2) then
                links.joins[#links.joins + 1] = { run = pathOf(run2), index = index, otherIndex = other[JOIN_INDEX] }
            end
        end)
    end)
    for side, list in pairs({ first = run.StartAtComponents, last = run.EndAtComponents }) do
        list:ForEach(function(_, e)
            local comp = e:get()
            local actor = valid(comp) and comp:GetOwner()
            if valid(actor) then links.devices[#links.devices + 1] = { device = pathOf(actor), side = side } end
        end)
    end
    return links
end

local lastWireError = nil
local function attempt(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    if tostring(r) ~= lastWireError then
        lastWireError = tostring(r)
        Game.log("wires: " .. lastWireError)
    end
    return nil
end

-- Returns the player, the runs of these networks and the connected devices within radius
-- metres, all as plain values. now: seconds, only used to space out the reading.
function Game.wires(pc, nets, radius, now)
    local pawn = pc.Pawn
    if not valid(pawn) then return nil end
    local here = pawn:K2_GetActorLocation()
    local okYaw, yaw = pcall(function() return pawn:K2_GetActorRotation().Yaw end)
    local scene = { player = { x = here.X, y = here.Y, z = here.Z, yaw = okYaw and yaw or 0 },
        radius = radius * 100, runs = {}, devices = {}, complete = true }

    local budget, seen, wanted = PIECES_PER_SCAN, {}, {}
    for _, n in ipairs(nets) do
        wanted[n.id] = true
        local net = StaticFindObject(n.id)
        if valid(net) then attempt(function()
            net.LinkedSplines:ForEach(function(_, e)
                local run = e:get()
                if not valid(run) then scene.complete = false; return end
                local id = pathOf(run)
                if seen[id] then return end
                seen[id] = true
                local count = #run.SplineSegmentRepresentations
                local shape = shapes[id]
                local due = not shape or shape.count ~= count or (shape.missing and shape.tries < RETRIES) or now - shape.at > SHAPE_SECONDS
                if due and budget > 0 then
                    budget = budget - count
                    local fresh = attempt(readShape, run, count)
                    if fresh then
                        fresh.at, fresh.tries = now, shape and shape.count == count and shape.tries + 1 or 0
                        shape, shapes[id] = fresh, fresh
                    end
                end
                if not shape or shape.count ~= count or (shape.missing and shape.tries < RETRIES) then scene.complete = false end
                if shape and #shape.points >= 2 then
                    local r = { id = id, net = n.id, points = shape.points, partial = shape.missing }
                    if attempt(function() return run:HasAuthority() end) then r.known = attempt(readLinks, run) end
                    scene.runs[#scene.runs + 1] = r
                end
            end)
        end) end
    end
    for id in pairs(shapes) do if not seen[id] then shapes[id] = nil end end

    local byActor = {}
    Tracker.each("connections", function(comp)
        local net, actor = comp.Network, comp:GetOwner()
        if not valid(net) or not valid(actor) then return end
        local id = pathOf(net)
        if not wanted[id] then return end
        local l = actor:K2_GetActorLocation()
        if (l.X - here.X) ^ 2 + (l.Y - here.Y) ^ 2 + (l.Z - here.Z) ^ 2 > scene.radius ^ 2 then return end
        local path = pathOf(actor)
        local d = byActor[path]
        if not d then
            d = { id = path, name = actorName(actor, path), x = l.X, y = l.Y, z = l.Z, nets = {}, plugs = {}, runs = {} }
            byActor[path] = d
            scene.devices[#scene.devices + 1] = d
        end
        d.nets[id] = true
        -- Every device tells all players one run that it is attached to.
        pcall(function() if valid(comp.Spline) then d.runs[pathOf(comp.Spline)] = true end end)
        pcall(function()
            local plug = actor["BP_IcarusSplineConnectionComponent_" .. PLUGS[RESOURCE_BY_CLASS[comp:GetClass():GetFName():ToString()]]]
            if valid(plug) then
                local p = plug:K2_GetComponentLocation()
                d.plugs[id] = { x = p.X, y = p.Y, z = p.Z }
            end
        end)
        pcall(function()
            local r = comp:GetResourceComponent()
            if valid(r) then d.switchedOff = not r.bDeviceTurnedOn end
        end)
    end)
    table.sort(scene.devices, function(a, b) return a.id < b.id end)
    table.sort(scene.runs, function(a, b) return a.id < b.id end)
    return scene
end

local function requester()
    local pc = Game.controller()
    if not pc then return nil end
    local ok, r = pcall(function() return pc.ResourceNetworkDataRequesterComponent end)
    return ok and valid(r) and r or nil
end

-- Seconds the server waits between updates.
function Game.updateSeconds()
    local r = requester()
    local ok, v = pcall(function() return r.UpdateFrequency end)
    return ok and type(v) == "number" and v or 1
end

function Game.ask(id)
    local r, net = requester(), StaticFindObject(id)
    if r and valid(net) then r:RequestNetworkInfoForNetwork(net) end
end

function Game.stopAsking()
    local r = requester()
    if r then r:StopNetworkInfoRequest() end
end

-- The game counts supply as negative flow; the panel only needs the amount.
local function devices(array)
    local out = {}
    array:ForEach(function(_, e)
        local d = e:get()
        local row = d.DeviceNameRowName:ToString()
        out[#out + 1] = { row = row, name = rowName(row), on = d.NumOn, idle = d.NumIdle, off = d.NumOff,
            flow = math.abs(d.TotalCurrentFlow), max = math.abs(d.TotalMaxFlow) }
    end)
    return out
end

-- The latest answer from the server as plain values, or nil when there is none.
function Game.readAnswer()
    local r = requester()
    if not r then return nil end
    local d = r.Data
    local resource = d.SelectedResourceType.Value:ToString()
    if resource == "" or resource == "None" then return nil end
    local storage = {}
    d.StorageDevices:ForEach(function(_, e)
        local s = e:get()
        local actor = s.IcarusActor
        local path = valid(actor) and pathOf(actor) or ""
        storage[#storage + 1] = { actor = path, name = path ~= "" and actorName(actor, path) or "Storage",
            state = STATES[s.DeviceState] or "off", flow = s.FlowRateCurrent,
            stored = s.StorageValueCurrent, capacity = s.StorageValueMax }
    end)
    return {
        resource = resource,
        supply = d.TotalSupply, maxSupply = d.TotalMaxSupply,
        demand = d.TotalDemand, satisfied = d.SatisfiedDemand,
        priorityDemand = d.TotalPriorityDemand, satisfiedPriority = d.SatisfiedPriorityDemand,
        supplyDevices = devices(d.SupplyDevices), demandDevices = devices(d.DemandDevices),
        storageDevices = storage,
    }
end

-- Menus, the inventory and the game's own network inspector show the mouse cursor.
function Game.menuOpen(pc)
    local ok, cursor = pcall(function() return pc.bShowMouseCursor end)
    return ok and cursor == true
end

return Game
