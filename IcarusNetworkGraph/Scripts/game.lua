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
