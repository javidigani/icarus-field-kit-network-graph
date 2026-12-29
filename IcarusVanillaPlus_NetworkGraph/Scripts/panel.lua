-- Draws the shapes from layout.lua with plain UMG widgets built at runtime.
-- Never takes mouse clicks. The fonts are borrowed from the game's own text widgets,
-- so no font ships with the mod.

local Panel = { log = function(_) end }

local RIGHT_FRAC, TOP_FRAC = 0.012, 0.09   -- gaps from the screen edges
local MAX_W_FRAC = 0.6                     -- shrink on narrow screens

local TITLE_FONT_HINTS = { "carbonregular", "carbonbold", "carbon" }
local BODY_FONT_HINTS = { "industry_font/book", "font_industry/book", "industry/book",
                          "industry_font/medium", "font_industry/medium", "industry" }

local VIS_COLLAPSED, VIS_HIT_TEST_INVISIBLE = 1, 3
local TOP_LEFT = { Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } }

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local ui, classes, fonts = nil, nil, nil
local nameCounter = 0

local function newName(base)
    nameCounter = nameCounter + 1
    return FName(string.format("IcarusNetworkGraph_%s_%d", base, nameCounter))
end

local function getClasses()
    if classes then return classes end
    local c = {
        UserWidget = StaticFindObject("/Script/UMG.UserWidget"),
        WidgetTree = StaticFindObject("/Script/UMG.WidgetTree"),
        CanvasPanel = StaticFindObject("/Script/UMG.CanvasPanel"),
        Image = StaticFindObject("/Script/UMG.Image"),
        TextBlock = StaticFindObject("/Script/UMG.TextBlock"),
        Layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"),
    }
    for _, k in ipairs({ "UserWidget", "WidgetTree", "CanvasPanel", "Image", "TextBlock", "Layout" }) do
        if not valid(c[k]) then error("missing UMG class " .. k) end
    end
    classes = c
    return c
end

-- UMG wants linear colour; layout.lua uses screen (sRGB) values.
local function linear(c)
    local function lin(v)
        v = v / 255
        return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    return { R = lin(c[1]), G = lin(c[2]), B = lin(c[3]), A = c[4] }
end

-- Remembers the game's fonts by path, never by reference, because the game can free them.
local function findFonts()
    if fonts then return end
    local list, seen = {}, {}
    for _, tb in ipairs(FindAllOf("TextBlock") or {}) do
        pcall(function()
            local info = tb.Font
            local obj = info.FontObject
            if not valid(obj) then return end
            local path = obj:GetFullName():match("^%S+%s+(.+)$")
            local face = info.TypefaceFontName:ToString()
            local key = path .. "|" .. face
            if not seen[key] then
                seen[key] = { path = path, face = face, name = obj:GetFName():ToString(), count = 0 }
                list[#list + 1] = seen[key]
            end
            seen[key].count = seen[key].count + 1
        end)
    end
    if #list == 0 then return end   -- the game's own UI isn't loaded yet, try again next time
    table.sort(list, function(a, b) return a.count > b.count end)
    local function pick(hints)
        for _, h in ipairs(hints) do
            for _, f in ipairs(list) do
                if (f.name .. "/" .. f.face):lower():find(h, 1, true) then return f end
            end
        end
        return nil
    end
    fonts = { body = pick(BODY_FONT_HINTS) or list[1] }
    fonts.title = pick(TITLE_FONT_HINTS) or fonts.body
end

local function setFont(tb, title, size)
    pcall(function()
        local f = tb.Font
        local want = fonts and (title and fonts.title or fonts.body)
        local obj = want and StaticFindObject(want.path)
        if valid(obj) then
            f.FontObject = obj
            if want.face ~= "" and want.face ~= "None" then f.TypefaceFontName = FName(want.face) end
        end
        f.Size = size
        tb:SetFont(f)
    end)
end

local function add(c, class, z)
    local w = StaticConstructObject(class, ui.tree, newName("Shape"))
    local slot = ui.root:AddChildToCanvas(w)
    slot:SetAnchors(TOP_LEFT)
    slot:SetZOrder(z)
    return { w = w, slot = slot }
end

local Z = { back = 0, line = 1, rect = 2, text = 3 }

local function build(pc, world)
    local c = getClasses()
    findFonts()
    local outer = FindFirstOf("GameInstance")
    if not valid(outer) then outer = pc end
    local widget = StaticConstructObject(c.UserWidget, outer, newName("Widget"))
    local tree = StaticConstructObject(c.WidgetTree, widget, newName("Tree"))
    widget.WidgetTree = tree
    local root = StaticConstructObject(c.CanvasPanel, tree, newName("Root"))
    tree.RootWidget = root
    ui = { widget = widget, tree = tree, root = root, world = world, visible = true,
           pools = { rect = {}, line = {}, text = {} } }
    ui.back = add(c, c.Image, Z.back)
    widget:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    widget:AddToViewport(6)
end

local function show(item, on)
    if item.shown ~= on then
        item.shown = on
        item.w:SetVisibility(on and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
    end
end

local function place(item, x, y, w, h)
    item.slot:SetPosition({ X = x, Y = y })
    if w then item.slot:SetSize({ X = w, Y = h }) end
end

local draw = {}

function draw.rect(item, s, ox, oy, k)
    place(item, ox + s.x * k, oy + s.y * k, s.w * k, s.h * k)
    item.w:SetColorAndOpacity(linear(s.color))
end

-- A line is a thin box, centred between both ends and turned to point along it.
function draw.line(item, s, ox, oy, k)
    local dx, dy = (s.x2 - s.x1) * k, (s.y2 - s.y1) * k
    local len = math.sqrt(dx * dx + dy * dy)
    local thick = math.max(1, s.w * k)
    place(item, ox + (s.x1 + s.x2) / 2 * k - len / 2, oy + (s.y1 + s.y2) / 2 * k - thick / 2, len, thick)
    item.w:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
    item.w:SetRenderTransformAngle(math.deg(math.atan(dy, dx)))
    item.w:SetColorAndOpacity(linear(s.color))
end

function draw.text(item, s, ox, oy, k)
    -- UMG font sizes are points at 96 dpi: 0.75 of the pixel height.
    local size = math.max(6, math.floor(s.size * k * 0.75 + 0.5))
    if item.size ~= size or item.title ~= s.title then
        item.size, item.title = size, s.title
        setFont(item.w, s.title, size)
    end
    item.w:SetText(FText(s.text))
    item.w:SetColorAndOpacity({ SpecifiedColor = linear(s.color), ColorUseRule = 0 })
    item.slot:SetAutoSize(true)
    item.slot:SetAlignment({ X = s.align, Y = 0.5 })
    place(item, ox + s.x * k, oy + s.y * k)
end

local function key(s)
    return table.concat({ s.x or s.x1, s.y or s.y1, s.w or s.x2 or 0, s.h or s.y2 or 0, s.x2 or 0,
        s.text or "", s.size or 0, s.align or 0, table.concat(s.color, ",") }, "|")
end

-- The game destroys widgets on a map change. Forget them without touching them, because
-- touching a freed object crashes the game.
local function dropStale(world)
    if ui and ui.world ~= world then ui = nil end
    if ui and (not valid(ui.widget) or not ui.widget:IsInViewport()) then ui = nil end
end

function Panel.hide(world)
    dropStale(world)
    if ui and ui.visible then
        ui.visible = false
        ui.widget:SetVisibility(VIS_COLLAPSED)
    end
end

function Panel.isShown() return ui ~= nil and ui.visible == true end

function Panel.draw(pc, world, picture)
    dropStale(world)
    if not ui then build(pc, world) end
    local c = getClasses()
    local px, scale = c.Layout:GetViewportSize(pc), c.Layout:GetViewportScale(pc)
    if not px or not scale or scale <= 0 or px.X <= 0 then return end
    local vw, vh = px.X / scale, px.Y / scale
    local k = math.min(vh / 1080, vw * MAX_W_FRAC / picture.w)
    local ox, oy = vw * (1 - RIGHT_FRAC) - picture.w * k, vh * TOP_FRAC

    draw.rect(ui.back, { x = 0, y = 0, w = picture.w, h = picture.h, color = picture.back }, ox, oy, k)
    show(ui.back, true)
    local used = { rect = 0, line = 0, text = 0 }
    local frameKey = ox .. "|" .. oy .. "|" .. k .. "|"
    for _, s in ipairs(picture.shapes) do
        local pool = ui.pools[s.t]
        used[s.t] = used[s.t] + 1
        local item = pool[used[s.t]]
        if not item then
            item = add(c, s.t == "text" and c.TextBlock or c.Image, Z[s.t])
            pool[used[s.t]] = item
        end
        local want = frameKey .. key(s)
        if item.key ~= want then   -- redraw only what changed
            item.key = want
            draw[s.t](item, s, ox, oy, k)
        end
        show(item, true)
    end
    for t, pool in pairs(ui.pools) do
        for i = used[t] + 1, #pool do show(pool[i], false) end
    end
    if not ui.visible then
        ui.visible = true
        ui.widget:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    end
end

return Panel
