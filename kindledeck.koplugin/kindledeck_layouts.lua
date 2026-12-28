-- Geometry of every deck layout, as plain data. main.lua paints the items in order.
--
-- text   { key | text, x, y (baseline), w (max width), size, align, color }
-- rect   { x, y, w, h, color, radius }        filled
-- border { x, y, w, h }                       2 px outline
-- bar    { key, x, y, w, h, color }           outline plus a fill of key percent
-- icon   { key | name, x, y, size }
-- button { id, x, y, w, h, icon, icon_size, label, size, mode, radius, inverted }
--        mode: "stack" icon above label, "row" centred, "list" left aligned
-- tap    { id, x, y, w, h }                   invisible tap zone
-- card   { group, index, x, y, w, h }         one agent, empty when the group has fewer agents
local M = {}

M.order = { "combined", "clock", "deck", "music", "weather", "dark", "agents" }
M.names = {
    combined = "Kết hợp", clock = "Đồng hồ lớn", deck = "Stream Deck",
    music = "Trình phát nhạc", weather = "Thời tiết", dark = "Tương phản đen", agents = "Bảng agent",
}

local CONTROLS = {
    rotate = { id = "rotate", icon = "rotate", label = "Xoay" },
    close = { id = "close", icon = "close", label = "Thoát" },
}
local CLOSE_HOME = { id = "close", icon = "home", label = "Tablet" }
-- Every layout has its own button list. This is how many buttons each one can show.
M.slots = { combined = 6, clock = 6, deck = 10, music = 6, weather = 6, dark = 6, agents = 0 }
M.max_buttons = 10
-- Used until the server sends its own lists, see M.default_set.
M.default_buttons = {
    { id = "play_pause", icon = "play_pause", label = "Phát/Dừng" },
    { id = "volume_down", icon = "volume_down", label = "Giảm âm" },
    { id = "volume_up", icon = "volume_up", label = "Tăng âm" },
    { id = "mic_mute", icon = "mic_mute", label = "Tắt mic" },
    { id = "workspace_1", icon = "workspace_1", label = "Workspace 1" },
    { id = "workspace_2", icon = "workspace_2", label = "Workspace 2" },
    { id = "terminal", icon = "terminal", label = "Terminal" },
    { id = "browser", icon = "browser", label = "Trình duyệt" },
    { id = "screenshot", icon = "screenshot", label = "Chụp màn hình" },
    { id = "lock", icon = "lock", label = "Khóa máy" },
}
-- The first three music buttons are the large controls.
local MUSIC_ORDER = { 2, 1, 3, 4, 5, 6 }
function M.default_set(key)
    local set = {}
    for i = 1, M.slots[key] or M.slots[M.order[1]] do
        set[i] = M.default_buttons[key == "music" and MUSIC_ORDER[i] or i]
    end
    return set
end

local MARGIN, GAP = 24, 12
local floor = math.floor

local function builder(home)
    local items = {}
    local b = { items = items }
    local function add(kind, item)
        item.type = kind
        items[#items + 1] = item
    end
    function b.text(key, x, y, w, size, align, color)
        add("text", { key = key, x = x, y = y, w = w, size = size, align = align or "left", color = color or "black" })
    end
    function b.label(text, x, y, w, size, align, color)
        add("text", { text = text, x = x, y = y, w = w, size = size, align = align or "left", color = color or "black" })
    end
    function b.rect(x, y, w, h, color, radius)
        add("rect", { x = x, y = y, w = w, h = h, color = color or "black", radius = radius or 0 })
    end
    function b.border(x, y, w, h) add("border", { x = x, y = y, w = w, h = h }) end
    function b.bar(key, x, y, w, h, color)
        add("bar", { key = key, x = x, y = y, w = w, h = h, color = color or "black" })
    end
    function b.icon(key, x, y, size) add("icon", { key = key, x = x, y = y, size = size }) end
    function b.card(group, index, x, y, w, h)
        add("card", { group = group, index = index, x = x, y = y, w = w, h = h })
    end
    function b.tap(id, x, y, w, h) add("tap", { id = id, x = x, y = y, w = w, h = h }) end
    -- button is a control name or { id, icon, label }.
    -- icon_size 0 means no icon, size 0 means no label.
    function b.button(button, x, y, w, h, icon_size, size, mode, extra)
        local is_close = button == "close" or (type(button) == "table" and button.id == "close")
        if home and is_close then
            button = CLOSE_HOME
            if icon_size == 0 then
                icon_size = 20
                if size > 20 then size = 20 end
            end
            if size == 0 then size = 14 end
            mode = mode or "stack"
        end
        button = CONTROLS[button] or button
        local item = {
            id = button.id, x = x, y = y, w = w, h = h, mode = mode or "stack", radius = 0,
            icon = icon_size > 0 and button.icon or nil, icon_size = icon_size,
            label = size > 0 and button.label or nil, size = size,
        }
        for k, v in pairs(extra or {}) do item[k] = v end
        add("button", item)
    end
    -- Divides a box into equal slots and fills them row by row. Slots without a button stay empty.
    function b.grid(buttons, slots, x, y, w, h, cols, gap, icon_size, size, mode, extra)
        local rows = math.ceil(slots / cols)
        local bw = floor((w - gap * (cols - 1)) / cols)
        local bh = floor((h - gap * (rows - 1)) / rows)
        for i = 1, math.min(slots, #buttons) do
            local col, row = (i - 1) % cols, floor((i - 1) / cols)
            b.button(buttons[i], x + col * (bw + gap), y + row * (bh + gap), bw, bh, icon_size, size, mode, extra)
        end
    end
    -- Rotate and close icons in the top right corner.
    function b.corner(width)
        b.button("rotate", width - MARGIN - 64 * 2 - GAP, MARGIN, 64, 64, 26, 0)
        b.button("close", width - MARGIN - 64, MARGIN, 64, 64, 26, 0)
    end
    function b.days(x, w, y, icon_size)
        local col = floor(w / 3)
        for i = 1, 3 do
            local cx, key = x + (i - 1) * col, "day" .. i
            b.text(key, cx, y, col, 20, "center")
            b.icon(key, cx + floor((col - icon_size) / 2), y + 12, icon_size)
            b.text(key .. "_max", cx, y + icon_size + 52, col, 34, "center")
            b.text(key .. "_min", cx, y + icon_size + 86, col, 24, "center")
        end
    end
    return b
end

local build = {}

function build.combined(b, W, H, landscape, buttons)
    b.label(M.names.combined, 24, 71, 300, 28)
    if landscape then
        b.button("rotate", 540, 24, 112, 64, 0, 22, "row")
        b.button("close", 664, 24, 112, 64, 0, 22, "row")
        b.border(24, 96, 292, 420)
        b.text("time", 42, 176, 256, 64)
        b.tap("menu", 24, 96, 292, 100)
        b.text("date", 42, 210, 256, 20)
        b.label("THỜI TIẾT", 42, 246, 256, 16)
        b.text("weather", 42, 274, 256, 20)
        b.rect(42, 312, 256, 2)
        for i, m in ipairs{ { "CPU", "cpu" }, { "RAM", "ram" }, { "Đĩa", "disk" } } do
            local x = 42 + (i - 1) * 85
            if i > 1 then b.rect(x, 322, 2, 58) end
            b.label(m[1], x + (i > 1 and 8 or 0), 340, 76, 16)
            b.text(m[2], x + (i > 1 and 8 or 0), 374, 76, 28)
        end
        b.rect(42, 430, 256, 2)
        b.text("media_label", 42, 458, 256, 16)
        b.text("media_line", 42, 486, 256, 18)
        b.grid(buttons, 6, 328, 96, 448, 420, 2, GAP, 0, 22, "list")
        b.rect(24, 528, 752, 2)
        b.text("status", 24, 558, 752, 15)
    else
        b.border(24, 96, 552, 232)
        b.text("time", 42, 175, 260, 64)
        b.tap("menu", 24, 96, 276, 116)
        b.text("date", 42, 210, 260, 20)
        b.label("THỜI TIẾT", 310, 156, 248, 16, "right")
        b.text("weather", 310, 183, 248, 20, "right")
        b.rect(42, 229, 516, 2)
        for i, m in ipairs{ { "CPU", "cpu" }, { "RAM", "ram" }, { "Đĩa", "disk" } } do
            local x = 42 + (i - 1) * 176
            if i > 1 then b.rect(x, 239, 2, 32) end
            b.label(m[1], x + (i > 1 and 14 or 0), 266, 42, 16)
            b.text(m[2], x + (i > 1 and 60 or 46), 266, 100, 28)
        end
        b.text("media_label", 42, 306, 100, 16)
        b.text("media_line", 150, 306, 408, 20)
        b.grid(buttons, 6, 24, 340, 552, 360, 2, GAP, 0, 22, "list")
        b.text("status", 24, 750, 304, 15)
        b.button("rotate", 340, 712, 112, 64, 0, 22, "row")
        b.button("close", 464, 712, 112, 64, 0, 22, "row")
    end
end

function build.clock(b, W, H, landscape, buttons)
    b.corner(W)
    b.text("date", 24, 65, 220, 24)
    if landscape then
        b.icon("weather", 252, 41, 30)
        b.text("weather", 292, 65, 330, 24)
        b.text("time", 24, 343, 752, 272, "center")
        b.tap("menu", 24, 110, 752, 260)
        b.rect(24, 388, 752, 2)
        b.text("cpu_line", 24, 426, 110, 20)
        b.text("ram_line", 146, 426, 110, 20)
        b.text("disk_line", 268, 426, 110, 20)
        b.text("media_line", 400, 426, 376, 20, "right")
        b.grid(buttons, 6, 24, 448, 752, 128, 6, GAP, 44, 16)
    else
        b.icon("weather", 24, 105, 30)
        b.text("weather", 64, 129, 512, 24)
        b.text("time", 24, 336, 552, 212, "center")
        b.tap("menu", 24, 150, 552, 220)
        b.rect(24, 384, 552, 2)
        b.text("cpu_line", 24, 420, 176, 22)
        b.text("ram_line", 212, 420, 176, 22, "center")
        b.text("disk_line", 400, 420, 176, 22, "right")
        b.text("media_line", 24, 456, 552, 20)
        b.grid(buttons, 6, 24, 476, 552, 300, 3, GAP, 56, 20)
    end
end

function build.deck(b, W, H, landscape, buttons, home)
    local cols, rows = landscape and 4 or 3, landscape and 3 or 4
    local w = floor((W - MARGIN * 2 - GAP * (cols - 1)) / cols)
    local h = floor((H - MARGIN * 2 - GAP * (rows - 1)) / rows)
    local weather_slot = landscape and cols + 1 or 2
    local next_button = 1
    for i = 1, cols * rows do
        local x = MARGIN + (i - 1) % cols * (w + GAP)
        local y = MARGIN + floor((i - 1) / cols) * (h + GAP)
        if i == 1 or i == weather_slot then
            b.rect(x, y, w, h, "black", 14)
            if i == 1 and home then
                b.text("time", x + 8, y + 66, w - 16, 54, "center", "white")
                b.text("date_short", x + 8, y + 96, w - 16, 18, "center", "white")
                local bh = 48
                local by = y + h - 10 - bh
                b.tap("menu", x, y, w, math.max(1, by - y - 4))
                b.button("close", x + 10, by, w - 20, bh, 20, 18, "row", { radius = 10 })
            else
                b.text(i == 1 and "time" or "temp", x + 8, y + 92, w - 16, 54, "center", "white")
                b.text(i == 1 and "date_short" or "weather_text", x + 8, y + 126, w - 16, 18, "center", "white")
                if i == 1 then b.tap("menu", x, y, w, h) end
            end
        else
            if buttons[next_button] then
                b.button(buttons[next_button], x, y, w, h, 64, 18, "stack", { radius = 14 })
            end
            next_button = next_button + 1
        end
    end
end

-- Buttons 1 to 3 are the large controls (icon only), 4 to 6 the small row.
function build.music(b, W, H, landscape, buttons)
    local extra = { buttons[4], buttons[5], buttons[6] }
    local function large(i, ...)
        if buttons[i] then b.button(buttons[i], ...) end
    end
    b.corner(W)
    if landscape then
        b.text("time", 24, 75, 170, 52)
        b.tap("menu", 24, 24, 580, 64)
        b.text("date_weather", 208, 63, 400, 20)
        b.text("media_label", 24, 150, 752, 18, "center")
        b.text("media_title", 24, 222, 752, 60, "center")
        b.text("media_artist", 24, 270, 752, 26, "center")
        large(1, 24, 306, 220, 176, 72, 0)
        large(2, 256, 306, 288, 176, 96, 0, "stack", { inverted = true })
        large(3, 556, 306, 220, 176, 72, 0)
        b.grid(extra, 3, 24, 496, 752, 80, 3, GAP, 32, 20, "row")
    else
        b.text("time", 24, 82, 360, 76)
        b.tap("menu", 24, 24, 380, 110)
        b.text("date_weather", 24, 126, 552, 20)
        b.text("media_label", 24, 226, 552, 18, "center")
        b.text("media_title", 24, 294, 552, 52, "center")
        b.text("media_artist", 24, 342, 552, 26, "center")
        large(1, 24, 400, 160, 200, 72, 0)
        large(2, 196, 400, 208, 200, 104, 0, "stack", { inverted = true })
        large(3, 416, 400, 160, 200, 72, 0)
        b.grid(extra, 3, 24, 614, 552, 162, 3, GAP, 48, 20)
    end
end

function build.weather(b, W, H, landscape, buttons)
    if landscape then
        b.icon("weather", 24, 78, 104)
        b.text("temp", 140, 186, 270, 140)
        b.text("weather_text", 24, 256, 373, 32)
        b.rect(24, 392, 373, 2)
        b.days(24, 373, 430, 44)
        b.rect(421, 24, 2, 552)
        b.text("time", 446, 88, 330, 84)
        b.tap("menu", 446, 24, 330, 120)
        b.text("date", 446, 134, 330, 20)
        b.grid(buttons, 6, 446, 154, 330, 346, 2, GAP, 40, 20)
        b.grid({ "rotate", "close" }, 2, 446, 512, 330, 64, 2, GAP, 24, 20, "row")
    else
        b.corner(W)
        b.text("time", 24, 88, 360, 84)
        b.tap("menu", 24, 24, 380, 110)
        b.text("date", 24, 126, 380, 20)
        b.icon("weather", 24, 158, 112)
        b.text("temp", 160, 264, 416, 140)
        b.text("weather_text", 24, 314, 552, 30)
        b.rect(24, 334, 552, 2)
        b.days(24, 552, 364, 40)
        b.grid(buttons, 6, 24, 506, 552, 270, 3, GAP, 44, 20)
    end
end

function build.dark(b, W, H, landscape, buttons)
    local metrics = { { "CPU", "cpu" }, { "RAM", "ram" }, { "Đĩa", "disk" } }
    if landscape then
        b.rect(0, 0, 380, H)
        b.text("time", 28, 134, 336, 116, "left", "white")
        b.tap("menu", 0, 0, 380, 240)
        b.text("date", 28, 192, 324, 24, "left", "white")
        b.text("weather", 28, 228, 324, 24, "left", "white")
        for i, m in ipairs(metrics) do
            local y = 274 + (i - 1) * 45
            b.label(m[1], 28, y + 17, 60, 20, "left", "white")
            b.bar(m[2], 96, y, 184, 20, "white")
            b.text(m[2], 288, y + 17, 64, 20, "right", "white")
        end
        b.text("media_label", 28, 526, 324, 16, "left", "white")
        b.text("media_title", 28, 560, 324, 26, "left", "white")
        b.grid(buttons, 6, 404, 24, 372, 478, 1, 10, 36, 24, "list")
        b.grid({ "rotate", "close" }, 2, 404, 512, 372, 64, 2, 10, 24, 20, "row")
    else
        b.rect(0, 0, W, 324)
        b.text("time", 28, 130, 350, 128, "left", "white")
        b.tap("menu", 0, 0, 380, 230)
        b.text("date", 28, 178, 340, 24, "left", "white")
        b.text("weather", 28, 214, 340, 24, "left", "white")
        for i, m in ipairs(metrics) do
            local y = 48 + (i - 1) * 62
            b.label(m[1], 392, y, 80, 20, "left", "white")
            b.text(m[2], 472, y, 100, 20, "right", "white")
            b.bar(m[2], 392, y + 10, 180, 18, "white")
        end
        b.text("media_label", 28, 260, 544, 16, "left", "white")
        b.text("media_title", 28, 296, 544, 26, "left", "white")
        b.grid(buttons, 6, 24, 348, 552, 352, 2, GAP, 36, 20, "list")
        b.grid({ "rotate", "close" }, 2, 24, 712, 552, 64, 2, GAP, 24, 20, "row")
    end
end

-- No buttons here. The agents come with the state, and a tap on a card opens that agent on the PC.
function build.agents(b, W, H, landscape)
    b.corner(W)
    b.text("time", 24, 75, 170, 52)
    b.tap("menu", 24, 24, landscape and 580 or 380, 64)
    b.text("agents_note", 196, 63, landscape and 420 or 220, 20)
    for i, group in ipairs{ { "waiting", "Chờ bạn" }, { "working", "Đang làm" }, { "done", "Xong" } } do
        local key, name = group[1], group[2]
        local x = landscape and 24 + (i - 1) * 254 or 24
        local y = landscape and 104 or 104 + (i - 1) * 224
        local w = landscape and 244 or 552
        b.rect(x, y, w, 44)
        b.label(name, x + 12, y + 30, w - 80, 22, "left", "white")
        b.text(key .. "_count", x + w - 72, y + 30, 60, 22, "right", "white")
        b.text(key .. "_empty", x, y + (landscape and 108 or 138), w, 18, "center")
        for n = 1, landscape and 3 or 2 do
            if landscape then
                b.card(key, n, x, y + 52 + (n - 1) * 140, w, 132)
            else
                b.card(key, n, x + (n - 1) * 282, y + 52, 270, 160)
            end
        end
    end
end

-- An unknown key falls back to the first layout. opts.on_home, when given, turns
-- the close control into the way back to Kindle Tablet and adds it to the deck layout.
function M.build(key, width, height, buttons, opts)
    if not build[key] then key = M.order[1] end
    local home = false
    if type(opts) == "function" or opts == true then
        home = true
    elseif type(opts) == "table" and opts.on_home then
        home = true
    end
    local b = builder(home)
    build[key](b, width, height, width > height, buttons or M.default_set(key), home)
    return b.items, key
end

return M
