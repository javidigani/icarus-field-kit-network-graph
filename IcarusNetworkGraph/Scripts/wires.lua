-- Works out what every wire and pipe is connected to, using the best source for each end:
--   1. The world's own records. Only the PC that runs the world has them, so this covers
--      single player and hosting.
--   2. The run that a device says it is attached to. Every player gets this, also on a
--      dedicated server or in someone else's world, but only one run per device.
--   3. What touches what, within the same network. These links are marked as guesses.
-- Plain Lua with no game calls, so it can be tested outside the game. Units are centimetres.

local Wires = {}

local TOUCH = 35          -- two runs this close to each other are joined
local PLUG_REACH = 150    -- a run may end this far from a device's plug
local BODY_REACH = 300    -- the same, when only the middle of the device is known
local TIE = 60            -- two devices about equally close: don't pick one
local NOT_LOOSE = 600     -- a large device can be this wide, so don't call the end loose
local POINTER_REACH = 1500 -- a device can't be attached to a run further away than this

local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

-- The point of a run that is closest to p: how far away it is, where it is, and its distance
-- from the start of the run.
local function closest(run, p)
    local best, at, along, before = math.huge, nil, 0, 0
    for i = 2, #run.points do
        local a, b = run.points[i - 1], run.points[i]
        local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
        local len = dx * dx + dy * dy + dz * dz
        local t = len > 0 and ((p.x - a.x) * dx + (p.y - a.y) * dy + (p.z - a.z) * dz) / len or 0
        t = math.max(0, math.min(1, t))
        local q = { x = a.x + dx * t, y = a.y + dy * t, z = a.z + dz * t }
        local d = dist(p, q)
        if d < best then best, at, along = d, q, before + math.sqrt(len) * t end
        before = before + math.sqrt(len)
    end
    return best, at, along
end

Wires.closest = closest

local function plugOf(d, net) return d.plugs[net] or d end

-- Fills in, for every run: ends.first and ends.last = { point=, joined=, devices={ {device=, sure=} },
-- either=, loose= }. Returns { joins = { {x=, y=, z=, net=, sure=, runs= {run id = true}} }, exact=, told=, guessed= }.
function Wires.link(scene)
    local result = { joins = {}, exact = 0, told = 0, guessed = 0 }
    local byRun, byDevice = {}, {}
    for _, d in ipairs(scene.devices) do byDevice[d.id] = d end
    local recorded = 0
    for _, r in ipairs(scene.runs) do
        byRun[r.id] = r
        r.ends = { first = { point = r.points[1], devices = {} }, last = { point = r.points[#r.points], devices = {} } }
        if r.known then recorded = recorded + #r.known.joins + #r.known.devices end
    end
    -- Records without a single link mean that they couldn't be read, not that nothing is connected.
    local trusted = recorded > 0

    local function addJoin(p, net, sure, a, b)
        for _, j in ipairs(result.joins) do
            if j.net == net and dist(j, p) <= TOUCH then
                j.sure = j.sure or sure
                j.runs[a], j.runs[b] = true, true
                return
            end
        end
        result.joins[#result.joins + 1] = { x = p.x, y = p.y, z = p.z, net = net, sure = sure, runs = { [a] = true, [b] = true } }
        if not sure then result.guessed = result.guessed + 1 else result.exact = result.exact + 1 end
    end
    -- Marks the ends of a run that lie at a join.
    local function markEnds(r, p)
        for _, e in pairs(r.ends) do if dist(e.point, p) <= TOUCH * 2 then e.joined = true end end
    end
    local function attach(e, d, sure)
        for _, l in ipairs(e.devices) do if l.device == d then l.sure = l.sure or sure; return false end end
        e.devices[#e.devices + 1] = { device = d, sure = sure }
        return true
    end

    if trusted then
        for _, r in ipairs(scene.runs) do
            for _, j in ipairs(r.known and r.known.joins or {}) do
                local p, other = r.points[j.index + 1], byRun[j.run]
                if not p and other then p = other.points[j.otherIndex + 1] end
                if p then
                    addJoin(p, r.net, true, r.id, j.run)
                    markEnds(r, p)
                    if other then markEnds(other, p) end
                end
            end
            for _, l in ipairs(r.known and r.known.devices or {}) do
                local d = byDevice[l.device]
                if d then
                    if attach(r.ends[l.side], d, true) then result.exact = result.exact + 1 end
                else r.ends[l.side].far = true end   -- attached to a device out of range
            end
        end
    end

    local attached = {}   -- "device|network" -> it already has a wire
    local function hasWire(d, net) attached[d.id .. "|" .. net] = true end
    for _, d in ipairs(scene.devices) do
        for id in pairs(d.runs) do
            local r = byRun[id]
            if r then
                local plug, a, b = plugOf(d, r.net), r.ends.first, r.ends.last
                local e = dist(a.point, plug) <= dist(b.point, plug) and a or b
                local already = false
                for _, x in pairs(r.ends) do for _, l in ipairs(x.devices) do already = already or l.device == d end end
                if not already and dist(e.point, plug) <= POINTER_REACH then
                    attach(e, d, true)
                    result.told = result.told + 1
                end
                hasWire(d, r.net)
            end
        end
    end

    for _, r in ipairs(scene.runs) do
        if not (trusted and r.known) then
            for _, e in pairs(r.ends) do
                for _, o in ipairs(scene.runs) do
                    if o ~= r and o.net == r.net then
                        local d, at = closest(o, e.point)
                        if d <= TOUCH then
                            addJoin(at, r.net, false, r.id, o.id)
                            e.joined = true
                            markEnds(o, at)
                        end
                    end
                end
            end
        end
    end

    local function nearby(r, e)
        local near, nearest = {}, math.huge
        for _, d in ipairs(scene.devices) do
            if d.nets[r.net] then
                local gap = dist(e.point, plugOf(d, r.net))
                nearest = math.min(nearest, gap)
                local reach = e.joined and TOUCH or d.plugs[r.net] and PLUG_REACH or BODY_REACH
                if gap <= reach then near[#near + 1] = { d = d, gap = gap } end
            end
        end
        table.sort(near, function(a, b)
            if a.gap ~= b.gap then return a.gap < b.gap end
            return a.d.id < b.d.id
        end)
        return near, nearest
    end

    -- Clear cases first, so that a device which already has a wire counts as the less likely
    -- one when two are equally close.
    for _, clear in ipairs({ true, false }) do
        for _, r in ipairs(scene.runs) do
            for _, side in ipairs({ "first", "last" }) do
                local e = r.ends[side]
                if #e.devices == 0 and not e.far and not (trusted and r.known) then
                    local tied, free = {}, {}
                    local near = nearby(r, e)
                    for _, n in ipairs(near) do
                        if n.gap - near[1].gap <= TIE then
                            tied[#tied + 1] = n.d
                            if not attached[n.d.id .. "|" .. r.net] then free[#free + 1] = n.d end
                        end
                    end
                    if #tied == 1 or (#tied > 1 and not clear) then
                        local pick = #tied > 1 and #free > 0 and free or tied
                        for i = 1, math.min(2, #pick) do attach(e, pick[i], false) end
                        e.either = #pick > 1
                        if #pick == 1 then hasWire(pick[1], r.net) end
                        result.guessed = result.guessed + 1
                    end
                end
            end
        end
    end
    for _, r in ipairs(scene.runs) do
        for _, e in pairs(r.ends) do
            local _, nearest = nearby(r, e)
            local inRange = dist(e.point, scene.player) <= scene.radius
            e.loose = scene.complete and not r.partial and inRange and not e.joined and not e.far and #e.devices == 0
                and ((trusted and r.known ~= nil) or nearest > NOT_LOOSE)
        end
    end
    return result
end

return Wires
