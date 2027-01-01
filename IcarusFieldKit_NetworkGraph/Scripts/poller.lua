-- The game answers questions about one network at a time, so this takes turns: ask about
-- a network, wait for the server's next update, keep the answer, move on.
-- Answers don't say which network they are about, so each one is checked before use.
-- Plain Lua with no game calls, so it can be tested outside the game.

local Poller = {}
Poller.__index = Poller

local MAX_TRIES = 4

-- io.send(id) asks the server about a network. io.read() returns the latest answer, or nil.
-- io.fits(id, data) is false when the answer can't be about that network.
function Poller.new(io, wait)
    return setmetatable({ io = io, wait = wait, answers = {}, index = 0 }, Poller)
end

local function fingerprint(d)
    if not d then return "" end
    local t = { d.resource, d.supply, d.maxSupply, d.demand, d.satisfied, d.priorityDemand, d.satisfiedPriority }
    for _, list in ipairs({ d.supplyDevices, d.demandDevices }) do
        for _, g in ipairs(list) do t[#t + 1] = table.concat({ g.row, g.on, g.idle, g.off, g.flow, g.max }, ":") end
        t[#t + 1] = "/"
    end
    for _, s in ipairs(d.storageDevices) do t[#t + 1] = s.actor .. ":" .. s.stored .. ":" .. s.flow end
    return table.concat(t, ",")
end

-- Forget what we were asking, for example because the game's own inspector window took
-- over the connection. The next step asks again. Answers already received are kept.
function Poller:interrupt() self.current = nil end

local function storedTotal(d)
    local n = 0
    for _, s in ipairs(d.storageDevices) do n = n + s.stored end
    return n
end

function Poller:accept(id, data, now)
    local last = self.answers[id]
    local trend = nil
    if last then
        local change = storedTotal(data) - storedTotal(last.data)
        trend = change > 0 and "filling" or change < 0 and "draining" or "steady"
    end
    self.answers[id] = { data = data, at = now, trend = trend }
end

function Poller:ask(ids, now)
    self.index = self.index % #ids + 1
    local id = ids[self.index]
    self.askedAt, self.tries = now, 0
    if id ~= self.current then
        self.before = fingerprint(self.io.read())
        self.current = id
        self.io.send(id)
    else
        self.before = nil   -- same network as last time: the server keeps updating it
    end
end

-- ids: the networks to follow, now: seconds.
function Poller:step(ids, now)
    local listed = {}
    for i, id in ipairs(ids) do listed[id] = i end
    for id in pairs(self.answers) do if not listed[id] then self.answers[id] = nil end end
    if #ids == 0 then self.current = nil; return end
    if not self.current or not listed[self.current] then return self:ask(ids, now) end
    if now - self.askedAt < self.wait then return end

    self.index = listed[self.current]
    local data = self.io.read()
    local fits = data ~= nil and self.io.fits(self.current, data)
    -- Unchanged since before we asked: probably still the previous network's answer.
    -- Two networks can really be identical, so believe it after one extra wait.
    local stale = fits and self.before ~= nil and self.tries < 1 and fingerprint(data) == self.before
    if fits and not stale then
        self:accept(self.current, data, now)
        return self:ask(ids, now)
    end
    self.tries, self.askedAt = self.tries + 1, now
    if self.tries >= MAX_TRIES then
        self.current = nil      -- no usable answer: move on and ask again next round
        return self:ask(ids, now)
    end
end

return Poller
