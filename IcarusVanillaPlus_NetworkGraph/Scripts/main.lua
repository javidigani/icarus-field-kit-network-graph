-- IcarusVanillaPlus_NetworkGraph
-- Shows the power, water and other resource networks near you as a dependency graph:
-- what makes the resource, what uses it, and which networks depend on each other.
-- A second view shows how the wires and pipes connect the devices.
-- It only reads game state. It does nothing at all while the panel is closed.

local Renamed = require("renamed")
if Renamed.oldCopyIsOn(debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][Ss]cripts[/\\]") or ".") then
    print("[IcarusVanillaPlus_NetworkGraph] " .. Renamed.MESSAGE .. "\n")
    return
end

-- What a player can change, in IcarusVanillaPlus_NetworkGraph_settings.txt in ue4ss\Mods (options.lua).
local Options = require("options")
Options.log = function(msg) print("[IcarusVanillaPlus_NetworkGraph] " .. msg .. "\n") end
local source = debug.getinfo(1, "S").source:gsub("^@", "")
local cfg = Options.load(source:match("^(.*)[/\\][Ss]cripts[/\\]") or ".", {
    { "KEY", "F4", "The key that opens and closes the graph: F1-F12 or a letter" },
    { "RADIUS_M", 100, "A network counts as nearby when one of its devices is within this many metres" },
    { "MAX_NETWORKS", 6, "How many of the nearest networks to follow" },
})
if not Key[cfg.KEY] then Options.log("unknown KEY in the settings: " .. cfg.KEY .. ", using F4"); cfg.KEY = "F4" end

local TOGGLE_KEY, TOGGLE_NAME = Key[cfg.KEY], cfg.KEY
local RADIUS_M, MAX_NETWORKS = cfg.RADIUS_M, cfg.MAX_NETWORKS
local TICK_MS = 250
local RESCAN_SECONDS = 1

local Game = require("game")
local Poller = require("poller")
local Model = require("model")
local Layout = require("layout")
local Panel = require("panel")
local Bar = require("bar")
local Wires = require("wires")
local Schematic = require("schematic")

local function log(msg) print("[IcarusVanillaPlus_NetworkGraph] " .. msg .. "\n") end
Game.log, Panel.log = log, log
require("tracker").log = log

local VIEWS = { "graph", "wiring" }   -- the key steps through these, then closes
local view, asking = 0, false      -- 0 is closed
local scene, links, picture, mapped
local lastError = nil
local world, clock = nil, 0
local poller, namer, logged
local nets, shared, netsOf, scannedAt = {}, {}, {}, nil

local function reset()
    namer, logged = Model.newNamer(), {}
    nets, shared, netsOf, scannedAt = {}, {}, {}, nil
    scene, links, picture, mapped = nil, nil, nil, nil
    Game.forgetShapes()
    -- Two server updates plus some time for the answer to travel.
    local wait = math.min(6, math.max(1.5, Game.updateSeconds() * 2 + 0.5))
    poller = Poller.new({
        send = function(id) asking = true; Game.ask(id) end,
        read = Game.readAnswer,
        fits = function(id, data)
            for _, n in ipairs(nets) do
                if n.id == id and n.resource ~= data.resource then return false end
            end
            for _, s in ipairs(data.storageDevices) do
                local on = netsOf[s.actor]
                if on and not on[id] then return false end
            end
            return true
        end,
    }, wait)
end

-- One line per network in UE4SS.log, to compare with the game's own inspector.
local function logOnce(label, id, d)
    if logged[id] then return end
    logged[id] = true
    log(string.format("%s: supply %d/%d, demand %d (met %d), priority %d (met %d), %d/%d/%d supply/demand/storage entries",
        label, d.supply, d.maxSupply, d.demand, d.satisfied, d.priorityDemand, d.satisfiedPriority,
        #d.supplyDevices, #d.demandDevices, #d.storageDevices))
end

local function logLinks(l, runs, devices)
    local s = string.format("wiring: %d runs, %d devices; links: %d from the world's records, %d told by devices, %d worked out",
        runs, devices, l.exact, l.told, l.guessed)
    if s ~= mapped then mapped = s; log(s) end
end

local function tick()
    clock = clock + TICK_MS / 1000
    if view == 0 and not asking then return end

    local pc = Game.controller()
    local w = pc and pc:GetWorld()
    if not w or not w:IsValid() then world, asking = nil, false; return end
    local address = w:GetAddress()
    if address ~= world then
        world, asking = address, false
        if view == 0 then return end
        Game.enterWorld(address)
        reset()
    end

    -- The game's own inspector uses the same connection, so stay off it while a menu is
    -- open, and ask again afterwards.
    if Game.menuOpen(pc) then
        if poller then poller:interrupt() end
        return Panel.hide(address)
    end
    if view == 0 then
        Game.stopAsking()
        asking = false
        return
    end

    if not scannedAt or clock - scannedAt >= RESCAN_SECONDS then
        scannedAt = clock
        local n, l, o = Game.nearby(pc, RADIUS_M)
        nets, shared, netsOf = n or {}, l or {}, o or {}
        for i = #nets, MAX_NETWORKS + 1, -1 do nets[i] = nil end
        if VIEWS[view] == "wiring" then
            scene = Game.wires(pc, nets, RADIUS_M, clock)
            links = scene and Wires.link(scene)
            picture = nil
            if scene and scene.complete then logLinks(links, #scene.runs, #scene.devices) end
        end
    end
    local ids = {}
    for i, n in ipairs(nets) do
        n.label = namer(n.id, n.resource)
        ids[i] = n.id
    end
    table.sort(ids)   -- a fixed order, so walking around doesn't restart the round
    if #ids == 0 and asking then Game.stopAsking(); asking = false end
    poller:step(ids, clock)
    for _, n in ipairs(nets) do
        local a = poller.answers[n.id]
        n.data, n.trend = a and a.data, a and a.trend
        if a then logOnce(n.label, n.id, a.data) end
    end
    if VIEWS[view] == "wiring" then
        picture = picture or Schematic.build(scene, links, nets, TOGGLE_NAME)   -- once per scan
        Panel.draw(pc, address, picture)
    else
        Panel.draw(pc, address, Layout.build(Model.build(nets, shared), TOGGLE_NAME .. " SHOWS WIRING"))
    end
end

LoopInGameThreadWithDelay(TICK_MS, function()
    local ok, err = pcall(tick)
    if not ok and tostring(err) ~= lastError then
        lastError = tostring(err)
        log("error: " .. lastError)
    end
    Bar.tell(TOGGLE_NAME, Panel.isShown())
end)

RegisterKeyBind(TOGGLE_KEY, function()
    ExecuteInGameThread(function()
        view = (view + 1) % (#VIEWS + 1)
        scannedAt = nil
        if poller then poller:interrupt() end
        if view == 0 and world then pcall(Panel.hide, world) end
        log(VIEWS[view] and VIEWS[view] .. " opened" or "closed")
    end)
end)

log("loaded, " .. TOGGLE_NAME .. " opens the power and water graph, then the wiring")
