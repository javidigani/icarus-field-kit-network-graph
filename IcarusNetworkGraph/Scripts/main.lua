-- IcarusNetworkGraph
-- Shows the power, water and other resource networks near you as a dependency graph:
-- what makes the resource, what uses it, and which networks depend on each other.
-- It only reads game state. It does nothing at all while the panel is closed.

local TOGGLE_KEY, TOGGLE_NAME = Key.F4, "F4"
local RADIUS_M = 100          -- a network counts as nearby when one of its devices is this close
local MAX_NETWORKS = 6        -- nearest networks to follow
local TICK_MS = 250
local RESCAN_SECONDS = 1

local Game = require("game")
local Poller = require("poller")
local Model = require("model")
local Layout = require("layout")
local Panel = require("panel")

local function log(msg) print("[IcarusNetworkGraph] " .. msg .. "\n") end
Game.log, Panel.log = log, log
require("tracker").log = log

local open, asking = false, false
local lastError = nil
local world, clock = nil, 0
local poller, namer, logged
local nets, links, netsOf, scannedAt = {}, {}, {}, nil

local function reset()
    namer, logged = Model.newNamer(), {}
    nets, links, netsOf, scannedAt = {}, {}, {}, nil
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

local function tick()
    clock = clock + TICK_MS / 1000
    if not open and not asking then return end

    local pc = Game.controller()
    local w = pc and pc:GetWorld()
    if not w or not w:IsValid() then world, asking = nil, false; return end
    local address = w:GetAddress()
    if address ~= world then
        world, asking = address, false
        if not open then return end
        Game.enterWorld(address)
        reset()
    end

    -- The game's own inspector uses the same connection, so stay off it while a menu is
    -- open, and ask again afterwards.
    if Game.menuOpen(pc) then
        if poller then poller:interrupt() end
        return Panel.hide(address)
    end
    if not open then
        Game.stopAsking()
        asking = false
        return
    end

    if not scannedAt or clock - scannedAt >= RESCAN_SECONDS then
        scannedAt = clock
        local n, l, o = Game.nearby(pc, RADIUS_M)
        nets, links, netsOf = n or {}, l or {}, o or {}
        for i = #nets, MAX_NETWORKS + 1, -1 do nets[i] = nil end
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
    Panel.draw(pc, address, Layout.build(Model.build(nets, links), TOGGLE_NAME))
end

LoopInGameThreadWithDelay(TICK_MS, function()
    local ok, err = pcall(tick)
    if not ok and tostring(err) ~= lastError then
        lastError = tostring(err)
        log("error: " .. lastError)
    end
end)

RegisterKeyBind(TOGGLE_KEY, function()
    ExecuteInGameThread(function()
        open = not open
        scannedAt = nil
        if poller then poller:interrupt() end
        if not open and world then pcall(Panel.hide, world) end
        log(open and "opened" or "closed")
    end)
end)

log("loaded, " .. TOGGLE_NAME .. " opens the power and water graph")
