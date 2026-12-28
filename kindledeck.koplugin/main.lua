-- Kindle Deck: fullscreen dashboard/action deck for KOReader (Kindle).
-- Keep the logic here small and defensive: plugin errors must never break KOReader.

local Device = require("device")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local ImageWidget = require("ui/widget/imagewidget")
local ButtonDialog = require("ui/widget/buttondialog")
local Font = require("ui/font")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local rapidjson = require("rapidjson")
local logger = require("logger")
local Layouts = require("kindledeck_layouts")

local Screen = Device.screen

local ROTATION_UPRIGHT = Screen.DEVICE_ROTATED_UPRIGHT or 0
local ROTATION_LANDSCAPE_CCW = Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE or 3
local LANDSCAPE_SETTING_KEY = "kindledeck_landscape"
local LAYOUT_SETTING_KEY = "kindledeck_layout"
local BUTTON_SETS_SETTING_KEY = "kindledeck_button_sets"
local DEFAULT_LAYOUT = "combined"
local CONNECTED_TEXT = "Đã kết nối"
local STATUS_STRIP_HEIGHT = 24

local function current_reader_settings()
    return rawget(_G, "G_reader_settings")
end

local function current_screen_rotation()
    local ok, mode = pcall(function() return Screen:getRotationMode() end)
    if ok and type(mode) == "number" then return mode end
    return ROTATION_UPRIGHT
end

local CONFIG_ERROR_MESSAGE = "Thiếu file config.lua"

local POLL_INTERVAL = 30
local TOTAL_TIMEOUT = 5
local FULL_AFTER_PARTIALS = 20
local MAX_BODY_BYTES = 256
local IGNORE_TAPS_AFTER_REQUEST = 0.2
local EARLY_POLL_DELAY = 1

local RESERVED_BUTTON_IDS = { rotate = true, close = true, menu = true }

-- An icon is known when its file is in icons/. A name from the network is never a path.
local ICON_DIR = (debug.getinfo(1, "S").source:match("^@(.+/)") or "./") .. "icons/"
local known_icons = {}
local function valid_icon_name(name)
    if type(name) ~= "string" or not name:match("^[a-z0-9_]+$") then return false end
    if known_icons[name] == nil then
        local file = io.open(ICON_DIR .. name .. ".svg", "r")
        if file then file:close() end
        known_icons[name] = file ~= nil
    end
    return known_icons[name]
end

local ERROR_BY_STATUS = {
    [400] = "Dữ liệu không hợp lệ",
    [401] = "Sai mã truy cập",
    [404] = "Không rõ nút",
    [405] = "Sai phương thức",
    [413] = "Yêu cầu quá lớn",
    [415] = "Cần application/json",
    [500] = "Lỗi máy chủ",
    [502] = "Lệnh thất bại",
    [504] = "Lệnh quá thời gian",
}

-- Pure helpers (also exercised by test_logic.lua).
local PURE = {}
PURE.valid_icon_name = valid_icon_name

function PURE.parse_config(raw)
    if type(raw) ~= "table" then return nil end
    local base_url = raw.base_url
    if type(base_url) ~= "string" then return nil end
    base_url = base_url:match("^%s*(.-)%s*$")
    if base_url == "" or base_url:find("%s") then return nil end
    base_url = base_url:gsub("/+$", "")
    if not base_url:match("^https?://[^/]+") then return nil end
    local token = raw.token
    if type(token) ~= "string" then return nil end
    if #token < 32 or #token > 128 then return nil end
    if not token:match("^[A-Za-z0-9_%-]+$") then return nil end
    return { base_url = base_url, token = token }
end

local function is_null(value, null_sentinel)
    return value == nil or (null_sentinel ~= nil and value == null_sentinel)
end

local function clean_string(value, null_sentinel)
    if is_null(value, null_sentinel) or type(value) ~= "string" or value == "" then
        return nil
    end
    return value
end

function PURE.clean_percent(value, null_sentinel)
    if is_null(value, null_sentinel) or type(value) ~= "number" then return nil end
    if value ~= value or value < 0 or value > 100 then return nil end
    return math.floor(value + 0.5)
end

local function clean_number(value, null_sentinel)
    if is_null(value, null_sentinel) or type(value) ~= "number" then return nil end
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

local function clean_icon(value, null_sentinel)
    local name = clean_string(value, null_sentinel)
    if valid_icon_name(name) then return name end
    return nil
end

local function valid_button_id(id)
    return type(id) == "string" and #id >= 1 and #id <= 32
        and id:match("^[a-z0-9_]+$") ~= nil
end

-- Returns a cleaned button list, or nil when the value is absent/null/not a table.
-- An empty array stays a valid empty list (no buttons).
function PURE.clean_buttons(raw, null_sentinel, layout_key)
    if is_null(raw, null_sentinel) or type(raw) ~= "table" then return nil end
    local cleaned = {}
    local seen = {}
    local limit = layout_key and Layouts.slots[layout_key]
    if limit == nil then limit = Layouts.max_buttons or 10 end
    if limit <= 0 then return cleaned end
    for i, item in ipairs(raw) do
        if i > limit then break end
        if type(item) == "table" then
            local id, label, icon = item.id, item.label, item.icon
            if valid_button_id(id) and not RESERVED_BUTTON_IDS[id] and not seen[id]
                and type(label) == "string" and #label >= 1 and #label <= 160 then -- 40 characters of up to 4 bytes
                seen[id] = true
                if not valid_icon_name(icon) then icon = "app" end
                cleaned[#cleaned + 1] = { id = id, label = label, icon = icon }
            end
        end
    end
    return cleaned
end

-- Returns a map of known layout key to cleaned button list, or nil when absent/null/not a table.
function PURE.clean_button_sets(raw, null_sentinel)
    if is_null(raw, null_sentinel) or type(raw) ~= "table" then return nil end
    local sets = {}
    for _, key in ipairs(Layouts.order) do
        local list = raw[key]
        if not is_null(list, null_sentinel) and type(list) == "table" then
            sets[key] = PURE.clean_buttons(list, null_sentinel, key)
        end
    end
    return sets
end

function PURE.buttons_equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    if #a ~= #b then return false end
    for i = 1, #a do
        local left, right = a[i], b[i]
        if type(left) ~= "table" or type(right) ~= "table"
            or left.id ~= right.id or left.icon ~= right.icon or left.label ~= right.label then
            return false
        end
    end
    return true
end

function PURE.button_sets_from_settings(settings)
    if not settings then return nil end
    local ok, raw = pcall(function()
        if settings.readSetting then
            return settings:readSetting(BUTTON_SETS_SETTING_KEY)
        end
        return nil
    end)
    if not ok or type(raw) ~= "table" then return nil end
    local cleaned = PURE.clean_button_sets(raw)
    if cleaned == nil then return nil end
    -- A non-empty cache list that keeps nothing is corrupt: use the defaults for it.
    for key, list in pairs(cleaned) do
        local original = raw[key]
        if Layouts.slots[key] ~= 0 and #list == 0 and type(original) == "table" and next(original) ~= nil then
            cleaned[key] = nil
        end
    end
    return cleaned
end

function PURE.save_button_sets_setting(settings, sets)
    if not settings then return false end
    local cleaned = PURE.clean_button_sets(sets)
    if cleaned == nil then return false end
    local called, saved = pcall(function()
        if settings.saveSetting then
            settings:saveSetting(BUTTON_SETS_SETTING_KEY, cleaned)
            return true
        end
        return false
    end)
    return called and saved == true
end

-- Every layout resolves to its own list; a missing entry means the default set.
function PURE.resolve_button_sets(sets)
    local resolved = {}
    for _, key in ipairs(Layouts.order) do
        if Layouts.slots[key] == 0 then
            resolved[key] = {}
        else
            resolved[key] = (type(sets) == "table" and sets[key]) or Layouts.default_set(key)
        end
    end
    return resolved
end

local AGENT_GROUPS = { "waiting", "working", "done" }

local function clean_agent_item(item)
    if type(item) ~= "table" then return nil end
    local id, title = item.id, item.title
    if type(id) ~= "string" or #id > 32 or not id:match("^a_%d+$") then return nil end
    if type(title) ~= "string" or #title == 0 then return nil end
    local icon = item.icon
    if type(icon) ~= "string" or not valid_icon_name(icon) then icon = "robot" end
    return {
        id = id,
        title = title,
        where = type(item.where) == "string" and item.where or "",
        icon = icon,
        age = type(item.age) == "string" and item.age or "",
    }
end

local function clean_agent_group(raw_group, null_sentinel)
    local items = {}
    local count = nil
    if not is_null(raw_group, null_sentinel) and type(raw_group) == "table" then
        local raw_items = raw_group.items
        if not is_null(raw_items, null_sentinel) and type(raw_items) == "table" then
            for _, raw_item in ipairs(raw_items) do
                local item = clean_agent_item(raw_item)
                if item then items[#items + 1] = item end
            end
        end
        local raw_count = raw_group.count
        if not is_null(raw_count, null_sentinel) and type(raw_count) == "number"
            and raw_count == raw_count and raw_count ~= math.huge and raw_count ~= -math.huge
            and raw_count == math.floor(raw_count) and raw_count >= 0 and raw_count <= 999 then
            count = math.floor(raw_count)
        end
    end
    local total = #items
    if count == nil then count = total end
    local kept = {}
    for i = 1, math.min(3, total) do kept[i] = items[i] end
    return { count = count, items = kept }
end

local function clean_agents(raw_agents, null_sentinel)
    if is_null(raw_agents, null_sentinel) or type(raw_agents) ~= "table" then return nil end
    local agents = {}
    for _, key in ipairs(AGENT_GROUPS) do
        agents[key] = clean_agent_group(raw_agents[key], null_sentinel)
    end
    return agents
end

function PURE.normalize_state(raw, null_sentinel)
    local state = {}
    if type(raw) ~= "table" then return state end
    local function str(value) return clean_string(value, null_sentinel) end
    state.time = str(raw.time)
    state.date = str(raw.date)
    state.date_short = str(raw.date_short)
    state.cpu = PURE.clean_percent(raw.cpu, null_sentinel)
    state.ram = PURE.clean_percent(raw.ram, null_sentinel)
    state.disk = PURE.clean_percent(raw.disk, null_sentinel)
    state.weather = str(raw.weather)
    local media = raw.media
    if not is_null(media, null_sentinel) and type(media) == "table" then
        local title = str(media.title)
        local artist = str(media.artist)
        if title or artist then
            state.media = {
                title = title or "",
                artist = artist or "",
                playing = media.playing == true,
            }
        end
    end
    local detail = raw.weather_detail
    if not is_null(detail, null_sentinel) and type(detail) == "table" then
        local weather_detail = {}
        weather_detail.temp = clean_number(detail.temp, null_sentinel)
        weather_detail.text = str(detail.text)
        weather_detail.icon = clean_icon(detail.icon, null_sentinel)
        weather_detail.days = {}
        local days = detail.days
        if not is_null(days, null_sentinel) and type(days) == "table" then
            for i = 1, 3 do
                local day = days[i]
                if not is_null(day, null_sentinel) and type(day) == "table" then
                    weather_detail.days[i] = {
                        day = str(day.day),
                        icon = clean_icon(day.icon, null_sentinel),
                        max = clean_number(day.max, null_sentinel),
                        min = clean_number(day.min, null_sentinel),
                    }
                end
            end
        end
        state.weather_detail = weather_detail
    end
    state.layouts = PURE.clean_button_sets(raw.layouts, null_sentinel)
    local show_layout = str(raw.show_layout)
    if show_layout and Layouts.names[show_layout] ~= nil then
        state.show_layout = show_layout
    end
    state.agents = clean_agents(raw.agents, null_sentinel)
    if next(raw) ~= nil then state.answered = true end
    return state
end

function PURE.format_percent(value)
    if type(value) ~= "number" or value ~= value then return "—" end
    if value == math.huge or value == -math.huge then return "—" end
    return string.format("%d%%", math.floor(value + 0.5))
end

function PURE.format_clock(value)
    if type(value) == "string" and value ~= "" then return value end
    return "--:--"
end

function PURE.format_date(value)
    if type(value) == "string" and value ~= "" then return value end
    return "—"
end

function PURE.format_weather(value)
    if type(value) == "string" and value ~= "" then return value end
    return "Chưa có dữ liệu"
end

local function format_temperature(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
        return "—"
    end
    return string.format("%d°", math.floor(value + 0.5))
end

local function format_temperature_c(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
        return nil
    end
    return string.format("%d °C", math.floor(value + 0.5))
end

function PURE.weather_detail(state)
    if type(state) ~= "table" then return nil end
    local detail = state.weather_detail
    if type(detail) ~= "table" then return nil end
    return detail
end

function PURE.forecast_day(state, index)
    local detail = PURE.weather_detail(state)
    if not detail or type(detail.days) ~= "table" then return nil end
    local day = detail.days[index]
    if type(day) ~= "table" then return nil end
    return day
end

function PURE.media_label(media)
    if type(media) == "table" and media.playing == false then return "TẠM DỪNG" end
    return "ĐANG PHÁT"
end

function PURE.media_title(media)
    if type(media) == "table" and type(media.title) == "string" and media.title ~= "" then
        return media.title
    end
    return "Chưa có dữ liệu"
end

function PURE.media_artist(media)
    if type(media) == "table" and type(media.artist) == "string" then
        return media.artist
    end
    return ""
end

function PURE.media_line(media)
    if type(media) ~= "table" then return "Chưa có dữ liệu" end
    local title = type(media.title) == "string" and media.title or ""
    local artist = type(media.artist) == "string" and media.artist or ""
    if title ~= "" and artist ~= "" then return title .. " · " .. artist end
    if title ~= "" then return title end
    if artist ~= "" then return artist end
    return "Chưa có dữ liệu"
end

function PURE.text_value(state, key, footer_text)
    state = type(state) == "table" and state or {}
    if key == "status" then
        if type(footer_text) == "string" then return footer_text end
        if type(state.status) == "string" then return state.status end
        return ""
    elseif key == "time" then
        return PURE.format_clock(state.time)
    elseif key == "date" then
        return PURE.format_date(state.date)
    elseif key == "date_short" then
        return PURE.format_date(state.date_short)
    elseif key == "weather" then
        return PURE.format_weather(state.weather)
    elseif key == "weather_text" then
        local detail = PURE.weather_detail(state)
        if detail and type(detail.text) == "string" and detail.text ~= "" then
            return detail.text
        end
        return "Chưa có dữ liệu"
    elseif key == "temp" then
        local detail = PURE.weather_detail(state)
        if detail then return format_temperature(detail.temp) end
        return "—"
    elseif key == "date_weather" then
        local parts = {}
        if type(state.date_short) == "string" and state.date_short ~= "" then
            parts[#parts + 1] = state.date_short
        end
        local detail = PURE.weather_detail(state)
        if detail then
            local temperature = format_temperature_c(detail.temp)
            if temperature then parts[#parts + 1] = temperature end
            if type(detail.text) == "string" and detail.text ~= "" then
                parts[#parts + 1] = detail.text
            end
        end
        if #parts == 0 then return "—" end
        return table.concat(parts, " · ")
    elseif key == "cpu" then
        return PURE.format_percent(state.cpu)
    elseif key == "ram" then
        return PURE.format_percent(state.ram)
    elseif key == "disk" then
        return PURE.format_percent(state.disk)
    elseif key == "cpu_line" then
        return "CPU " .. PURE.format_percent(state.cpu)
    elseif key == "ram_line" then
        return "RAM " .. PURE.format_percent(state.ram)
    elseif key == "disk_line" then
        return "Đĩa " .. PURE.format_percent(state.disk)
    elseif key == "media_label" then
        return PURE.media_label(state.media)
    elseif key == "media_title" then
        return PURE.media_title(state.media)
    elseif key == "media_artist" then
        return PURE.media_artist(state.media)
    elseif key == "media_line" then
        return PURE.media_line(state.media)
    elseif key == "agents_note" then
        if type(state.agents) == "table" then
            return PURE.format_date(state.date_short)
        end
        if state.answered == true or next(state) ~= nil then
            return "Chưa đọc được Tern"
        end
        return ""
    end
    if type(key) == "string" then
        for _, group in ipairs(AGENT_GROUPS) do
            if key == group .. "_count" then
                if type(state.agents) ~= "table" then return "" end
                local entry = state.agents[group]
                if type(entry) == "table" and type(entry.count) == "number" then
                    return tostring(entry.count)
                end
                return "0"
            elseif key == group .. "_empty" then
                if type(state.agents) ~= "table" then return "" end
                local entry = state.agents[group]
                if type(entry) ~= "table" or type(entry.items) ~= "table" or #entry.items == 0 then
                    return "Không có"
                end
                return ""
            end
        end
        local n = key:match("^day([1-3])$")
        if n then
            local day = PURE.forecast_day(state, tonumber(n))
            if day and type(day.day) == "string" and day.day ~= "" then return day.day end
            return "—"
        end
        n = key:match("^day([1-3])_max$")
        if n then
            local day = PURE.forecast_day(state, tonumber(n))
            if day then return format_temperature(day.max) end
            return "—"
        end
        n = key:match("^day([1-3])_min$")
        if n then
            local day = PURE.forecast_day(state, tonumber(n))
            if day then return format_temperature(day.min) end
            return "—"
        end
    end
    return ""
end


function PURE.icon_name_for(state, key)
    local detail = PURE.weather_detail(state)
    if not detail then return nil end
    if key == "weather" then
        if valid_icon_name(detail.icon) then return detail.icon end
        return nil
    end
    if type(key) == "string" then
        local n = key:match("^day([1-3])$")
        if n then
            local day = PURE.forecast_day(state, tonumber(n))
            if day and valid_icon_name(day.icon) then return day.icon end
        end
    end
    return nil
end

function PURE.item_rect(item)
    if type(item) ~= "table" then return nil end
    local kind = item.type
    if kind == "text" then
        return {
            x = item.x, y = item.y - item.size,
            w = item.w, h = math.ceil(item.size * 1.35),
        }
    elseif kind == "icon" then
        local size = item.size or 0
        return { x = item.x, y = item.y, w = size, h = size }
    elseif kind == "rect" or kind == "border" or kind == "bar" or kind == "button" or kind == "card" then
        return { x = item.x, y = item.y, w = item.w, h = item.h }
    end
    return nil
end

function PURE.error_message(status, server_error)
    if type(server_error) == "string" and server_error ~= "" then
        return server_error
    end
    return ERROR_BY_STATUS[status] or "Lỗi máy chủ"
end

function PURE.network_message(err)
    if type(err) == "string" and err:lower():find("timeout", 1, true) then
        return "Quá thời gian"
    end
    return "Không kết nối được"
end

function PURE.next_refresh(partial_count)
    local count = tonumber(partial_count) or 0
    if count >= FULL_AFTER_PARTIALS then
        return "full", 0
    end
    return "partial", count + 1
end

function PURE.union_rect(a, b)
    if not a then return b end
    if not b then return a end
    local x1 = math.min(a.x, b.x)
    local y1 = math.min(a.y, b.y)
    local x2 = math.max(a.x + a.w, b.x + b.w)
    local y2 = math.max(a.y + a.h, b.y + b.h)
    return { x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
end

function PURE.landscape_from_settings(settings)
    if not settings then return false end
    local ok, value = pcall(function()
        if settings.readSetting then
            return settings:readSetting(LANDSCAPE_SETTING_KEY)
        end
        return nil
    end)
    return ok and value == true
end

function PURE.save_landscape_setting(settings, landscape)
    if not settings then return false end
    local called, saved = pcall(function()
        if settings.saveSetting then
            settings:saveSetting(LANDSCAPE_SETTING_KEY, landscape == true)
            return true
        end
        return false
    end)
    return called and saved == true
end

function PURE.valid_layout_key(key)
    return type(key) == "string" and key ~= "" and Layouts.names[key] ~= nil
end

function PURE.layout_from_settings(settings)
    if not settings then return DEFAULT_LAYOUT end
    local ok, value = pcall(function()
        if settings.readSetting then
            return settings:readSetting(LAYOUT_SETTING_KEY)
        end
        return nil
    end)
    if ok and PURE.valid_layout_key(value) then return value end
    return DEFAULT_LAYOUT
end

function PURE.save_layout_setting(settings, key)
    if not settings or not PURE.valid_layout_key(key) then return false end
    local called, saved = pcall(function()
        if settings.saveSetting then
            settings:saveSetting(LAYOUT_SETTING_KEY, key)
            return true
        end
        return false
    end)
    return called and saved == true
end

local function colour_of(name)
    if name == "white" then return Blitbuffer.COLOR_WHITE end
    return Blitbuffer.COLOR_BLACK
end

local function new_text(text, size, max_width, colour)
    return TextWidget:new{
        text = text,
        face = Font:getFace("cfont", size),
        bold = true,
        padding = 0,
        fgcolor = colour or Blitbuffer.COLOR_BLACK,
        max_width = max_width,
    }
end

local function centred_baseline(y, h, size)
    return y + math.floor(h / 2 + 0.388 * size + 0.5)
end

-- Drop taps that were buffered while a blocking HTTP request was running.
local function ignore_pending_taps()
    local input = Device.input
    if input and input.inhibitInputUntil then
        pcall(function()
            input:inhibitInputUntil(IGNORE_TAPS_AFTER_REQUEST)
        end)
    end
end

-- Invisible child widget that turns a tap inside its rectangle into a deck tap.
local TapZone = InputContainer:extend{
    x = 0, y = 0, w = 0, h = 0,
    id = nil,
}

function TapZone:init()
    self.dimen = Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h }
    self.ges_events = {
        Tap = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        },
    }
end

function TapZone:onTap()
    if self.on_tap then return self.on_tap(self) end
    return true
end

local function button_label_max_width(item, has_icon)
    local w = item.w or 0
    local mode = item.mode or "stack"
    local icon_size = item.icon_size or 0
    if mode == "stack" then
        return math.max(1, w - 12)
    elseif mode == "row" then
        if has_icon then return math.max(1, w - 12 - icon_size - 12) end
        return math.max(1, w - 12)
    elseif mode == "list" then
        local left = has_icon and 20 or 14
        local extra = has_icon and (icon_size + 20) or 0
        return math.max(1, w - left - extra - 6)
    end
    return math.max(1, w - 12)
end

local CARD_WIDGET_FIELDS = { "icon_widget", "age_widget", "title1_widget", "title2_widget", "where_widget" }
local RELEASE_WIDGET_FIELDS = {
    "text_widget", "label_widget", "icon_widget",
    "age_widget", "title1_widget", "title2_widget", "where_widget",
}

local function normalize_card_agent(agent)
    if type(agent) ~= "table" then return nil end
    local icon = agent.icon
    if type(icon) ~= "string" or not valid_icon_name(icon) then icon = "robot" end
    return {
        id = type(agent.id) == "string" and agent.id or "",
        title = type(agent.title) == "string" and agent.title or "",
        where = type(agent.where) == "string" and agent.where or "",
        icon = icon,
        age = type(agent.age) == "string" and agent.age or "",
    }
end

local function same_card_agent(a, b)
    if a == nil or b == nil then return a == b end
    return a.id == b.id and a.title == b.title and a.where == b.where
        and a.icon == b.icon and a.age == b.age
end

local KindleDeckView = InputContainer:extend{
    name = "kindledeck_view",
    covers_fullscreen = true,
    closed = false,
    suspended = false,
    busy = false,
    partial_count = 0,
    landscape = false,
    rotation_restored = false,
    layout_key = DEFAULT_LAYOUT,
}

function KindleDeckView:init()
    if type(self.on_home) ~= "function" then self.on_home = nil end
    self.original_rotation_mode = self.plugin and self.plugin.original_rotation_mode
    if self.original_rotation_mode == nil then
        self.original_rotation_mode = current_screen_rotation()
    end
    self.rotation_restored = false
    self.landscape = PURE.landscape_from_settings(current_reader_settings())
    self:applyOrientation(self.landscape, false)
    self.state = PURE.normalize_state({})
    self.conn_text = (self.plugin and self.plugin.config_error) or "Đang kết nối…"
    self.action_error = nil
    self.menu_dialog = nil
    self.poll_task = function() self:poll() end
    self.layout_key = PURE.layout_from_settings(current_reader_settings())
    self.button_sets = PURE.button_sets_from_settings(current_reader_settings()) or {}
    self:buildItems()
    self:applyState(self.state)
    self:applyFooter()
end

function KindleDeckView:applyOrientation(landscape, persist)
    local wanted = landscape == true
    local mode = wanted and ROTATION_LANDSCAPE_CCW or ROTATION_UPRIGHT
    local ok, err = pcall(function()
        if Screen:getRotationMode() ~= mode then
            Screen:setRotationMode(mode)
        end
    end)
    if not ok then logger.err("KindleDeck rotation:", err) end
    if persist then
        PURE.save_landscape_setting(current_reader_settings(), wanted)
    end
    self.width = Screen:getWidth()
    self.height = Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.landscape = self.width > self.height
end

function KindleDeckView:restoreRotation()
    if self.rotation_restored then return end
    self.rotation_restored = true
    local ok, err = pcall(function()
        if self.plugin and self.plugin.restoreRotation then
            self.plugin:restoreRotation()
        else
            local mode = self.original_rotation_mode
            if mode ~= nil and Screen:getRotationMode() ~= mode then
                Screen:setRotationMode(mode)
            end
        end
    end)
    if not ok then logger.err("KindleDeck rotation restore:", err) end
end

function KindleDeckView:makeIconWidget(name, size)
    if not valid_icon_name(name) then return nil end
    if type(size) ~= "number" or size <= 0 then return nil end
    local path = self.plugin and self.plugin.path
    if type(path) ~= "string" or path == "" then return nil end
    path = path:gsub("/+$", "")
    return ImageWidget:new{
        file = path .. "/icons/" .. name .. ".svg",
        width = size,
        height = size,
        alpha = true,
    }
end

function KindleDeckView:closeMenuDialog()
    local dialog = self.menu_dialog
    if not dialog then return end
    self.menu_dialog = nil
    pcall(function() UIManager:close(dialog) end)
end

function KindleDeckView:footerText()
    if self.action_error then
        return "Lỗi: " .. self.action_error
    end
    return self.conn_text
end

function KindleDeckView:itemText(item)
    if item.text ~= nil then return tostring(item.text) end
    return PURE.text_value(self.state, item.key, self:footerText())
end

function KindleDeckView:itemIconName(item)
    if item.key ~= nil then
        return PURE.icon_name_for(self.state, item.key)
    end
    if valid_icon_name(item.name) then return item.name end
    return nil
end

function KindleDeckView:itemPercent(item)
    local value = type(self.state) == "table" and self.state[item.key] or nil
    if type(value) == "number" and value == value
        and value >= 0 and value <= 100 then
        return value
    end
    return nil
end

function KindleDeckView:setEntryIcon(entry, name)
    if entry.icon_widget then
        pcall(entry.icon_widget.free, entry.icon_widget)
        entry.icon_widget = nil
    end
    if name then
        entry.icon_widget = self:makeIconWidget(name, entry.item.size)
    end
end

function KindleDeckView:cardAgent(group, index)
    local state = self.state
    local agents = type(state) == "table" and state.agents or nil
    if type(agents) ~= "table" then return nil end
    local entry = agents[group]
    if type(entry) ~= "table" or type(entry.items) ~= "table" then return nil end
    return entry.items[index]
end

function KindleDeckView:freeCardWidgets(entry)
    for _, field in ipairs(CARD_WIDGET_FIELDS) do
        local widget = entry[field]
        if widget then
            pcall(widget.free, widget)
            entry[field] = nil
        end
    end
end

function KindleDeckView:measureCardText(text, size)
    local widget = new_text(text, size, nil, Blitbuffer.COLOR_BLACK)
    local ok, width = pcall(function() return widget:getWidth() end)
    pcall(widget.free, widget)
    if ok and type(width) == "number" then return width end
    return 0
end

function KindleDeckView:wrapCardTitle(title, max_width)
    local words = {}
    for word in title:gmatch("%S+") do words[#words + 1] = word end
    if #words == 0 then return "", nil end
    local first = words[1]
    local rest_index = 2
    if self:measureCardText(first, 19) <= max_width then
        for i = 2, #words do
            local candidate = first .. " " .. words[i]
            if self:measureCardText(candidate, 19) <= max_width then
                first = candidate
                rest_index = i + 1
            else
                break
            end
        end
    end
    local second = nil
    if rest_index <= #words then
        local parts = {}
        for i = rest_index, #words do parts[#parts + 1] = words[i] end
        second = table.concat(parts, " ")
    end
    return first, second
end

function KindleDeckView:buildCardWidgets(entry, agent)
    local item = entry.item
    local max_width = math.max(1, item.w - 24)
    entry.icon_widget = self:makeIconWidget(agent.icon, 28)
    if agent.age ~= "" then
        entry.age_widget = new_text(agent.age, 16, nil, Blitbuffer.COLOR_BLACK)
    end
    if agent.where ~= "" then
        entry.where_widget = new_text(agent.where, 15, max_width, Blitbuffer.COLOR_BLACK)
    end
    local line1, line2 = self:wrapCardTitle(agent.title, max_width)
    if line1 ~= "" then
        entry.title1_widget = new_text(line1, 19, max_width, Blitbuffer.COLOR_BLACK)
    end
    if line2 and line2 ~= "" then
        entry.title2_widget = new_text(line2, 19, max_width, Blitbuffer.COLOR_BLACK)
    end
end

function KindleDeckView:updateCard(entry)
    local item = entry.item
    local agent = normalize_card_agent(self:cardAgent(item.group, item.index))
    if same_card_agent(agent, entry.current_agent) then return false end
    self:freeCardWidgets(entry)
    entry.current_agent = agent
    if agent then self:buildCardWidgets(entry, agent) end
    return true
end

function KindleDeckView:buildItems()
    local buttons = self.button_sets[self.layout_key] or Layouts.default_set(self.layout_key)
    local items, resolved_key = Layouts.build(self.layout_key, self.width, self.height,
        buttons, self.on_home and { on_home = self.on_home } or nil)
    self.layout_key = resolved_key
    self.items = items
    self.paint_items = {}
    self.has_status_item = false
    self.strip_shown = false
    self.strip_text_value = nil
    self.strip_text_widget = nil
    for _, item in ipairs(items) do
        local entry = { kind = item.type, item = item, pressed = false }
        if item.type == "text" then
            if item.key == "status" then self.has_status_item = true end
            local value = self:itemText(item)
            entry.text_widget = new_text(value, item.size, item.w, colour_of(item.color))
            entry.current_text = value
        elseif item.type == "icon" then
            local name = self:itemIconName(item)
            entry.current_icon = name
            entry.icon_widget = name and self:makeIconWidget(name, item.size) or nil
        elseif item.type == "bar" then
            entry.current_percent = self:itemPercent(item)
        elseif item.type == "button" then
            local icon_name = nil
            if item.icon_size and item.icon_size > 0 and valid_icon_name(item.icon) then
                icon_name = item.icon
            end
            entry.icon_name = icon_name
            if icon_name then
                entry.icon_widget = self:makeIconWidget(icon_name, item.icon_size)
            end
            if type(item.label) == "string" and item.label ~= ""
                and type(item.size) == "number" and item.size > 0 then
                local max_width = button_label_max_width(item, icon_name ~= nil)
                entry.label_widget = new_text(item.label, item.size, max_width, Blitbuffer.COLOR_BLACK)
                entry.label_text = item.label
            end
        end
        if item.type == "button" or item.type == "tap" or item.type == "card" then
            local tap
            if item.type == "card" then
                tap = TapZone:new{
                    x = item.x, y = item.y, w = item.w, h = item.h,
                    id = "card_" .. tostring(item.group) .. "_" .. tostring(item.index),
                    on_tap = function() return self:handleCardTap(item, entry) end,
                }
            else
                tap = TapZone:new{
                    x = item.x, y = item.y, w = item.w, h = item.h, id = item.id,
                    on_tap = function() return self:handleTap(item.id, entry) end,
                }
            end
            entry.tap_widget = tap
            self[#self + 1] = tap
        end
        self.paint_items[#self.paint_items + 1] = entry
    end
end

function KindleDeckView:releaseItems()
    for _, entry in ipairs(self.paint_items or {}) do
        for _, field in ipairs(RELEASE_WIDGET_FIELDS) do
            local widget = entry[field]
            if widget then
                pcall(widget.free, widget)
                entry[field] = nil
            end
        end
        entry.pressed = false
        entry.current_agent = nil
    end
    if self.strip_text_widget then
        pcall(self.strip_text_widget.free, self.strip_text_widget)
        self.strip_text_widget = nil
    end
    self.strip_shown = false
    self.strip_text_value = nil
    self.paint_items = {}
    self.items = {}
end

function KindleDeckView:clearChildren()
    if self.clear then
        local ok = pcall(self.clear, self, true)
        if ok then return end
    end
    for i = #self, 1, -1 do
        self[i] = nil
    end
end

function KindleDeckView:rebuild()
    -- A rebuild replaces the painted children; close any open menu cleanly.
    self:closeMenuDialog()
    self:releaseItems()
    self:clearChildren()
    self:buildItems()
    self:applyState(self.state)
    self:applyFooter()
    self.partial_count = 0
    UIManager:setDirty(self, "full")
    UIManager:forceRePaint()
end

function KindleDeckView:updateText(widget, text)
    if widget and widget.text ~= text then
        widget:setText(text)
    end
end

function KindleDeckView:applyState(state)
    self.state = state or {}
    local region = nil
    for _, entry in ipairs(self.paint_items or {}) do
        local item = entry.item
        if entry.kind == "text" then
            local value = self:itemText(item)
            if value ~= entry.current_text then
                self:updateText(entry.text_widget, value)
                entry.current_text = value
                region = PURE.union_rect(region, PURE.item_rect(item))
            end
        elseif entry.kind == "icon" then
            local name = self:itemIconName(item)
            if name ~= entry.current_icon then
                self:setEntryIcon(entry, name)
                entry.current_icon = name
                region = PURE.union_rect(region, PURE.item_rect(item))
            end
        elseif entry.kind == "bar" then
            local percent = self:itemPercent(item)
            if percent ~= entry.current_percent then
                entry.current_percent = percent
                region = PURE.union_rect(region, PURE.item_rect(item))
            end
        elseif entry.kind == "card" then
            if self:updateCard(entry) then
                region = PURE.union_rect(region, PURE.item_rect(item))
            end
        end
    end
    return region
end

function KindleDeckView:stripRect()
    return { x = 0, y = self.height - STATUS_STRIP_HEIGHT, w = self.width, h = STATUS_STRIP_HEIGHT }
end

function KindleDeckView:applyFooter()
    local text = self:footerText()
    local region = nil
    for _, entry in ipairs(self.paint_items or {}) do
        local item = entry.item
        if entry.kind == "text" and item.key == "status" then
            if entry.current_text ~= text then
                self:updateText(entry.text_widget, text)
                entry.current_text = text
                region = PURE.union_rect(region, PURE.item_rect(item))
            end
        end
    end
    if not self.has_status_item then
        local show = text ~= CONNECTED_TEXT
        local old_shown = self.strip_shown == true
        local old_text = self.strip_text_value
        if show then
            if not self.strip_text_widget then
                self.strip_text_widget = new_text(text, 14, self.width, Blitbuffer.COLOR_WHITE)
            else
                self:updateText(self.strip_text_widget, text)
            end
            self.strip_text_value = text
            self.strip_shown = true
            if (not old_shown) or old_text ~= text then
                region = PURE.union_rect(region, self:stripRect())
            end
        else
            if old_shown then
                region = PURE.union_rect(region, self:stripRect())
            end
            self.strip_shown = false
            self.strip_text_value = nil
            if self.strip_text_widget then
                pcall(self.strip_text_widget.free, self.strip_text_widget)
                self.strip_text_widget = nil
            end
        end
    end
    self.footer_key = text
    return region
end

function KindleDeckView:drawTextWidget(bb, widget, item, x, baseline)
    local width = widget:getWidth()
    local align = item.align or "left"
    local draw_x
    if align == "center" then
        draw_x = x + math.floor((item.w - width) / 2)
    elseif align == "right" then
        draw_x = x + item.w - width
    else
        draw_x = x
    end
    widget:paintTo(bb, draw_x, baseline - widget:getBaseline())
end

function KindleDeckView:paintBar(bb, entry, ox, oy)
    local item = entry.item
    local colour = colour_of(item.color)
    local x, y = ox + item.x, oy + item.y
    bb:paintBorder(x, y, item.w, item.h, 2, colour, 0, false)
    local percent = entry.current_percent
    if type(percent) == "number" and percent > 0 then
        local inner_width = item.w - 4
        local fill_width = math.floor(inner_width * percent / 100 + 0.5)
        if fill_width > 0 then
            bb:paintRect(x + 2, y + 2, fill_width, item.h - 4, colour)
        end
    end
end

function KindleDeckView:paintButton(bb, entry, ox, oy)
    local item = entry.item
    local x, y, w, h = ox + item.x, oy + item.y, item.w, item.h
    local radius = item.radius or 0
    if radius > 0 then
        bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_WHITE, radius)
        bb:paintBorder(x, y, w, h, 2, Blitbuffer.COLOR_BLACK, radius, false)
    else
        bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(x, y, w, h, 2, Blitbuffer.COLOR_BLACK, 0, false)
    end
    local icon_widget = entry.icon_widget
    local label_widget = entry.label_widget
    local icon_size = item.icon_size or 0
    local has_icon = icon_widget ~= nil and icon_size > 0
    local has_label = label_widget ~= nil
    local size = item.size or 0
    local mode = item.mode or "stack"
    if mode == "stack" then
        local label_h = has_label and math.ceil(size * 1.35) or 0
        local total_h = (has_icon and icon_size or 0)
            + ((has_icon and has_label) and 10 or 0) + label_h
        local top = y + math.floor((h - total_h) / 2)
        if has_icon then
            icon_widget:paintTo(bb, x + math.floor((w - icon_size) / 2), top)
        end
        if has_label then
            local label_top = top + (has_icon and (icon_size + 10) or 0)
            local baseline = label_top + math.floor(label_h / 2 + 0.388 * size + 0.5)
            local label_width = label_widget:getWidth()
            label_widget:paintTo(bb, x + math.floor((w - label_width) / 2),
                baseline - label_widget:getBaseline())
        end
    elseif mode == "row" then
        local baseline = centred_baseline(y, h, size)
        if has_icon and has_label then
            local label_width = label_widget:getWidth()
            local total = icon_size + 12 + label_width
            local start_x = x + math.floor((w - total) / 2)
            icon_widget:paintTo(bb, start_x, y + math.floor((h - icon_size) / 2))
            label_widget:paintTo(bb, start_x + icon_size + 12,
                baseline - label_widget:getBaseline())
        elseif has_icon then
            icon_widget:paintTo(bb, x + math.floor((w - icon_size) / 2),
                y + math.floor((h - icon_size) / 2))
        elseif has_label then
            local label_width = label_widget:getWidth()
            label_widget:paintTo(bb, x + math.floor((w - label_width) / 2),
                baseline - label_widget:getBaseline())
        end
    elseif mode == "list" then
        local baseline = centred_baseline(y, h, size)
        local left = x + (has_icon and 20 or 14)
        if has_icon then
            icon_widget:paintTo(bb, left, y + math.floor((h - icon_size) / 2))
            if has_label then
                label_widget:paintTo(bb, left + icon_size + 20,
                    baseline - label_widget:getBaseline())
            end
        elseif has_label then
            label_widget:paintTo(bb, left, baseline - label_widget:getBaseline())
        end
    else
        local baseline = centred_baseline(y, h, size)
        if has_icon then
            icon_widget:paintTo(bb, x + math.floor((w - icon_size) / 2),
                y + math.floor((h - icon_size) / 2))
        end
        if has_label then
            local label_width = label_widget:getWidth()
            label_widget:paintTo(bb, x + math.floor((w - label_width) / 2),
                baseline - label_widget:getBaseline())
        end
    end
    local inverted = item.inverted == true
    local pressed = entry.pressed == true
    if pressed ~= inverted then
        bb:invertRect(x, y, w, h)
    end
end

function KindleDeckView:paintCard(bb, entry, ox, oy)
    if not entry.current_agent then return end
    local item = entry.item
    local x, y, w, h = ox + item.x, oy + item.y, item.w, item.h
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(x, y, w, h, 2, Blitbuffer.COLOR_BLACK, 0, false)
    if entry.icon_widget then
        entry.icon_widget:paintTo(bb, x + 12, y + 12)
    end
    if entry.age_widget then
        local widget = entry.age_widget
        widget:paintTo(bb, x + w - 12 - widget:getWidth(), (y + 34) - widget:getBaseline())
    end
    if entry.title1_widget then
        local widget = entry.title1_widget
        widget:paintTo(bb, x + 12, (y + 68) - widget:getBaseline())
    end
    if entry.title2_widget then
        local widget = entry.title2_widget
        widget:paintTo(bb, x + 12, (y + 93) - widget:getBaseline())
    end
    if entry.where_widget then
        local widget = entry.where_widget
        widget:paintTo(bb, x + 12, (y + h - 13) - widget:getBaseline())
    end
    if entry.pressed then
        bb:invertRect(x, y, w, h)
    end
end

function KindleDeckView:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    self.dimen.w = self.width
    self.dimen.h = self.height
    bb:paintRect(x, y, self.width, self.height, Blitbuffer.COLOR_WHITE)
    for _, entry in ipairs(self.paint_items or {}) do
        local item = entry.item
        local kind = entry.kind
        if kind == "text" then
            self:drawTextWidget(bb, entry.text_widget, item, x + item.x, y + item.y)
        elseif kind == "rect" then
            local colour = colour_of(item.color)
            local radius = item.radius or 0
            if radius > 0 then
                bb:paintRoundedRect(x + item.x, y + item.y, item.w, item.h, colour, radius)
            else
                bb:paintRect(x + item.x, y + item.y, item.w, item.h, colour)
            end
        elseif kind == "border" then
            bb:paintBorder(x + item.x, y + item.y, item.w, item.h, 2,
                Blitbuffer.COLOR_BLACK, 0, false)
        elseif kind == "bar" then
            self:paintBar(bb, entry, x, y)
        elseif kind == "icon" then
            if entry.icon_widget then
                entry.icon_widget:paintTo(bb, x + item.x, y + item.y)
            end
        elseif kind == "button" then
            self:paintButton(bb, entry, x, y)
        elseif kind == "card" then
            self:paintCard(bb, entry, x, y)
        end
    end
    if self.strip_shown and self.strip_text_widget then
        local strip_y = y + self.height - STATUS_STRIP_HEIGHT
        bb:paintRect(x, strip_y, self.width, STATUS_STRIP_HEIGHT, Blitbuffer.COLOR_BLACK)
        local widget = self.strip_text_widget
        local width = widget:getWidth()
        local draw_x = x + math.floor((self.width - width) / 2)
        local baseline = centred_baseline(strip_y, STATUS_STRIP_HEIGHT, 14)
        widget:paintTo(bb, draw_x, baseline - widget:getBaseline())
    end
end

function KindleDeckView:onGesture(ev)
    local ok, err = pcall(InputContainer.onGesture, self, ev)
    if not ok then logger.err("KindleDeck gesture:", err) end
    return true -- fullscreen view swallows gestures it does not use
end

function KindleDeckView:onCloseWidget()
    if self.closed then return end
    self.closed = true
    self.on_home = nil -- only requestClose may call it; KOReader closing the view must not
    local ok, err = pcall(function()
        self:closeMenuDialog()
        self:restoreRotation()
        self:stopTimers()
        if self.plugin then
            self.plugin:onViewClosed(self)
        end
        self:releaseItems()
        self:clearChildren()
    end)
    if not ok then logger.err("KindleDeck close:", err) end
end

function KindleDeckView:onShow()
    local ok, err = pcall(function()
        self.closed = false
        self.partial_count = 0
        self:applyState(self.state)
        self:applyFooter()
        if self.plugin then self.plugin:syncKeepAwake() end
        if self.plugin and self.plugin:hasConfig() then
            self:startPolling(0.1)
        end
    end)
    if not ok then logger.err("KindleDeck onShow:", err) end
    return true
end

function KindleDeckView:stopTimers()
    if self.poll_task then
        UIManager:unschedule(self.poll_task)
    end
end

function KindleDeckView:startPolling(delay)
    if self.closed or self.suspended then return end
    self:stopTimers()
    UIManager:scheduleIn(delay or POLL_INTERVAL, self.poll_task)
end

function KindleDeckView:repaintRegions(region)
    if self.closed then return end
    local mode, new_count = PURE.next_refresh(self.partial_count)
    self.partial_count = new_count
    if mode == "full" then
        UIManager:setDirty(self, "full")
    else
        local r = region
        if r then
            r = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
        end
        UIManager:avoidFlashOnNextRepaint() -- we enforce the 20-partials full refresh ourselves
        UIManager:setDirty(self, "partial", r)
    end
    UIManager:forceRePaint()
end

function KindleDeckView:poll()
    if self.closed or self.suspended then return end
    if not (self.plugin and self.plugin:hasConfig()) then
        self.conn_text = (self.plugin and self.plugin.config_error) or CONFIG_ERROR_MESSAGE
        self.action_error = nil
        self:applyFooter()
        return
    end
    if self.busy then
        self:startPolling(POLL_INTERVAL)
        return
    end
    self.busy = true
    local switched = false
    local ok, err = pcall(function()
        local state, err_msg, is_net = self.plugin:fetchState(self.layout_key)
        ignore_pending_taps()
        local region = nil
        local rebuilt = false
        if state then
            local desired = PURE.resolve_button_sets(state.layouts)
            local any_changed = false
            for _, key in ipairs(Layouts.order) do
                local current = self.button_sets[key] or Layouts.default_set(key)
                if not PURE.buttons_equal(current, desired[key]) then
                    any_changed = true
                    break
                end
            end
            local screen_changed = false
            if any_changed then
                local screen_list = self.button_sets[self.layout_key]
                    or Layouts.default_set(self.layout_key)
                screen_changed = not PURE.buttons_equal(screen_list, desired[self.layout_key])
                self.button_sets = desired
                PURE.save_button_sets_setting(current_reader_settings(), desired)
            end
            self.conn_text = CONNECTED_TEXT
            self.action_error = nil
            if state.show_layout and state.show_layout ~= self.layout_key then
                self.state = state
                self:switchLayout(state.show_layout)
                rebuilt = true
                switched = true
            elseif screen_changed then
                self.state = state
                self:rebuild()
                rebuilt = true
            else
                region = PURE.union_rect(region, self:applyState(state))
            end
        else
            self.conn_text = is_net and "Mất kết nối" or (err_msg or "Lỗi máy chủ")
        end
        if not rebuilt then
            region = PURE.union_rect(region, self:applyFooter())
            if region then self:repaintRegions(region) end
        end
    end)
    self.busy = false
    if not ok then
        logger.err("KindleDeck poll:", err)
        ignore_pending_taps()
    end
    if not self.closed and not self.suspended then
        self:startPolling(switched and EARLY_POLL_DELAY or POLL_INTERVAL)
    end
end

function KindleDeckView:findButtonEntry(id)
    for _, entry in ipairs(self.paint_items or {}) do
        if entry.kind == "button" and entry.item.id == id then return entry end
    end
    return nil
end

function KindleDeckView:handleActionTap(id, entry)
    if self.closed or self.busy then return true end
    if not (self.plugin and self.plugin:hasConfig()) then
        self.conn_text = (self.plugin and self.plugin.config_error) or CONFIG_ERROR_MESSAGE
        self.action_error = nil
        local region = self:applyFooter()
        if region then self:repaintRegions(region) end
        return true
    end
    if not entry then entry = self:findButtonEntry(id) end
    self.busy = true
    local poll_soon = false
    local guard_ok, guard_err = pcall(function()
        -- Invert and force the repaint before sending the request.
        if entry then
            entry.pressed = true
            self:repaintRegions(PURE.item_rect(entry.item))
        end

        -- Send POST exactly once; never retry.
        local call_ok, success, err_msg, is_net, status = pcall(
            self.plugin.postAction, self.plugin, id
        )
        ignore_pending_taps()
        if entry then entry.pressed = false end

        if not call_ok then
            logger.err("KindleDeck action error:", success)
            self.action_error = "Lỗi không rõ"
        elseif success then
            self.action_error = nil
        else
            self.action_error = err_msg or "Lỗi máy chủ"
            if is_net then self.conn_text = "Mất kết nối" end
            -- 404: the PC button list changed; fetch the new one soon.
            if status == 404 then poll_soon = true end
        end
        local region = self:applyFooter()
        if entry then
            region = PURE.union_rect(PURE.item_rect(entry.item), region)
        end
        if region then self:repaintRegions(region) end
    end)
    if not guard_ok then
        logger.err("KindleDeck action guard:", guard_err)
        pcall(function()
            if entry then entry.pressed = false end
            self.action_error = self.action_error or "Lỗi không rõ"
            local region = self:applyFooter()
            if entry then
                region = PURE.union_rect(PURE.item_rect(entry.item), region)
            end
            if region then self:repaintRegions(region) end
        end)
    end
    self.busy = false
    if poll_soon and not self.closed and not self.suspended then
        self:startPolling(EARLY_POLL_DELAY)
    end
    return true
end

function KindleDeckView:handleRotateTap()
    if self.closed or self.busy then return true end
    self:closeMenuDialog()
    local ok, err = pcall(function()
        local wanted = not (self.width > self.height)
        self:applyOrientation(wanted, true)
        self:rebuild()
    end)
    if not ok then logger.err("KindleDeck rotate:", err) end
    return true
end

function KindleDeckView:switchLayout(key)
    if not PURE.valid_layout_key(key) then key = DEFAULT_LAYOUT end
    self.layout_key = key
    PURE.save_layout_setting(current_reader_settings(), key)
    local ok, err = pcall(function()
        self:rebuild()
    end)
    if not ok then logger.err("KindleDeck layout:", err) end
end

function KindleDeckView:setLayout(key)
    if self.closed or self.busy then return false end
    self:switchLayout(key)
    self:startPolling(EARLY_POLL_DELAY)
    return true
end

function KindleDeckView:handleMenuTap()
    if self.closed or self.busy then return true end
    self:closeMenuDialog()
    local buttons = {}
    for _, key in ipairs(Layouts.order) do
        local name = Layouts.names[key] or key
        local text = (key == self.layout_key) and ("● " .. name) or name
        buttons[#buttons + 1] = {
            {
                text = text,
                callback = function()
                    self:closeMenuDialog()
                    if self.closed or self.busy then return end
                    self:setLayout(key)
                end,
            },
        }
    end
    buttons[#buttons + 1] = {
        {
            text = "Xoay",
            callback = function()
                self:closeMenuDialog()
                if self.closed or self.busy then return end
                self:handleRotateTap()
            end,
        },
        {
            text = self.on_home and "Về Kindle Tablet" or "Thoát",
            callback = function()
                self:closeMenuDialog()
                if self.closed then return end
                self:requestClose()
            end,
        },
    }
    local ok, dialog = pcall(function()
        return ButtonDialog:new{
            title = "Chọn mẫu màn hình",
            title_align = "center",
            buttons = buttons,
        }
    end)
    if not ok then
        logger.err("KindleDeck menu:", dialog)
        return true
    end
    self.menu_dialog = dialog
    local shown, err = pcall(UIManager.show, UIManager, dialog)
    if not shown then
        self.menu_dialog = nil
        logger.err("KindleDeck menu show:", err)
    end
    return true
end

function KindleDeckView:handleCardTap(item, entry)
    if self.closed then return true end
    local agent = self:cardAgent(item.group, item.index)
    if type(agent) ~= "table" or type(agent.id) ~= "string" or agent.id == "" then return true end
    return self:handleActionTap(agent.id, entry)
end

function KindleDeckView:handleTap(id, entry)
    if self.closed then return true end
    if id == "menu" then
        return self:handleMenuTap()
    elseif id == "rotate" then
        return self:handleRotateTap()
    elseif id == "close" then
        self:requestClose()
        return true
    end
    if not entry then entry = self:findButtonEntry(id) end
    if entry and (entry.kind == "button" or entry.kind == "card") then
        return self:handleActionTap(id, entry)
    end
    return true
end

function KindleDeckView:handleSuspend()
    if self.closed then return end
    self.suspended = true
    self:stopTimers()
end

function KindleDeckView:handleResume()
    if self.closed then return end
    self.suspended = false
    if self.plugin then self.plugin:syncKeepAwake() end
    self:startPolling(0.1)
end

function KindleDeckView:requestClose()
    if self.closed then return end
    self:closeMenuDialog()
    local ok, err = pcall(function() self:restoreRotation() end)
    if not ok then logger.err("KindleDeck close rotation:", err) end
    local home = self.on_home
    self.on_home = nil
    if type(home) == "function" then
        UIManager:close(self)
        UIManager:nextTick(function()
            local called, call_err = pcall(home)
            if not called then logger.err("KindleDeck home callback:", call_err) end
        end)
    else
        UIManager:close(self, "full")
    end
end

-- HTTP helpers -----------------------------------------------------------------

local function decode_json(body)
    if type(body) ~= "string" or body == "" then return nil end
    local ok, data = pcall(rapidjson.decode, body)
    if not ok or data == nil or data == rapidjson.null then return nil end
    return data
end

local function do_request(plugin, method, path, body)
    local config = plugin.config
    if not config then
        return nil, nil, CONFIG_ERROR_MESSAGE
    end
    local sink_table = {}
    local req = {
        url = config.base_url .. path,
        method = method,
        redirect = false,
        headers = {
            ["Accept"] = "application/json",
            ["Authorization"] = "Bearer " .. config.token,
        },
    }
    if body then
        req.source = ltn12.source.string(body)
        req.headers["Content-Type"] = "application/json"
        req.headers["Content-Length"] = tostring(#body)
    end

    local prev_block = socketutil.block_timeout
    local prev_total = socketutil.total_timeout
    local saved_proxy = http.PROXY
    local ok, code, _, status = pcall(function()
        -- Force a direct request even if KOReader configured a global proxy.
        http.PROXY = nil
        socketutil:set_timeout(TOTAL_TIMEOUT, TOTAL_TIMEOUT)
        req.sink = socketutil.table_sink(sink_table)
        return socket.skip(1, http.request(req))
    end)
    http.PROXY = saved_proxy
    -- Restore the previous timeout even when the request failed.
    pcall(function()
        socketutil:set_timeout(prev_block, prev_total)
    end)

    if not ok then
        return nil, nil, "request error"
    end
    if type(code) ~= "number" then
        return nil, nil, type(code) == "string" and code or status or "network error"
    end
    return code, table.concat(sink_table), nil
end

-- Kindle keep-awake helpers (same powerd property as plugins/keepalive.koplugin).
local function kindle_lipc()
    if not (Device.isKindle and Device:isKindle()) then return nil end
    local ok, powerd = pcall(function() return Device:getPowerDevice() end)
    if ok and powerd and powerd.lipc_handle then return powerd.lipc_handle end
    return nil
end

local function read_prevent_screensaver()
    local handle = kindle_lipc()
    if handle then
        local ok, value = pcall(function()
            return handle:get_int_property("com.lab126.powerd", "preventScreenSaver")
        end)
        if ok and type(value) == "number" then return value end
    end
    local pipe = io.popen("lipc-get-prop com.lab126.powerd preventScreenSaver 2>/dev/null", "r")
    if not pipe then return nil end
    local line = pipe:read("*l")
    pipe:close()
    if type(line) == "string" then
        local digits = line:match("%d+")
        if digits then return tonumber(digits) end
    end
    return nil
end

local function write_prevent_screensaver(value)
    local handle = kindle_lipc()
    if handle then
        local ok = pcall(function()
            handle:set_int_property("com.lab126.powerd", "preventScreenSaver", value)
        end)
        if ok then return true end
    end
    os.execute(string.format("lipc-set-prop com.lab126.powerd preventScreenSaver %d", value))
    return true
end

local KindleDeck = WidgetContainer:extend{
    name = "kindledeck",
    is_doc_only = false,
    keep_awake_active = false,
    keep_awake_previous = nil,
    original_rotation_mode = nil,
}

KindleDeck.pure = PURE
KindleDeck.CONFIG_ERROR_MESSAGE = CONFIG_ERROR_MESSAGE

function KindleDeck:loadConfig()
    self.config = nil
    self.base_url = nil
    self.token = nil
    self.config_error = CONFIG_ERROR_MESSAGE
    local path = self.path
    if type(path) ~= "string" or path == "" then
        return false
    end
    local config_path = path:gsub("/+$", "") .. "/config.lua"
    local ok, raw = pcall(dofile, config_path)
    if not ok then
        return false
    end
    local cfg = PURE.parse_config(raw)
    if not cfg then
        return false
    end
    self.config = cfg
    self.base_url = cfg.base_url
    self.token = cfg.token
    self.config_error = nil
    return true
end

function KindleDeck:hasConfig()
    return self.config ~= nil
end

function KindleDeck:init()
    self.view = nil -- ReaderUI passes its ReaderView as attr.view; our deck view is created later
    local ok, err = pcall(function()
        self:loadConfig()
        if self.ui and self.ui.menu then
            self.ui.menu:registerToMainMenu(self)
        end
    end)
    if not ok then logger.err("KindleDeck init:", err) end
end

function KindleDeck:addToMainMenu(menu_items)
    menu_items.kindledeck = {
        text = "Kindle Deck",
        sorting_hint = "more_tools",
        callback = function()
            local ok, err = pcall(self.showDeck, self)
            if not ok then logger.err("KindleDeck open:", err) end
        end,
    }
end

function KindleDeck:applyRotationMode(mode)
    if mode == nil then return end
    local ok, err = pcall(function()
        if Screen:getRotationMode() ~= mode then
            Screen:setRotationMode(mode)
        end
    end)
    if not ok then logger.err("KindleDeck rotation restore:", err) end
end

function KindleDeck:restoreRotation()
    local mode = self.original_rotation_mode
    self.original_rotation_mode = nil
    if mode ~= nil then
        self:applyRotationMode(mode)
    end
end

function KindleDeck:showDeck(opts)
    if self.view and not self.view.closed then return end
    self:loadConfig()
    local original = current_screen_rotation()
    self.original_rotation_mode = original
    local on_home = type(opts) == "table" and opts.on_home or nil
    if type(on_home) ~= "function" then on_home = nil end
    local created, view = pcall(function()
        return KindleDeckView:new{
            plugin = self, original_rotation_mode = original, on_home = on_home,
        }
    end)
    if not created then
        self:restoreRotation()
        self:syncKeepAwake()
        error(view)
    end
    self.view = view
    local shown, err = pcall(UIManager.show, UIManager, view, "full") -- full refresh on open
    if not shown then
        pcall(function() view:onCloseWidget() end)
        self:restoreRotation()
        self.view = nil
        self:syncKeepAwake()
        error(err)
    end
end

function KindleDeck:onViewClosed(view)
    if self.view == view then self.view = nil end
    self:syncKeepAwake()
end

function KindleDeck:syncKeepAwake()
    local ok, err = pcall(function()
        if not (Device.isKindle and Device:isKindle()) then return end
        local view_open = self.view ~= nil and not self.view.closed
        local charging = false
        local okp, powerd = pcall(function() return Device:getPowerDevice() end)
        if okp and powerd then
            local okc, value = pcall(function() return powerd:isCharging() end)
            charging = okc and value == true
        end
        if view_open and charging then
            if not self.keep_awake_active then
                self.keep_awake_previous = read_prevent_screensaver()
                write_prevent_screensaver(1)
                self.keep_awake_active = true
            end
        elseif self.keep_awake_active then
            write_prevent_screensaver(self.keep_awake_previous or 0)
            self.keep_awake_active = false
            self.keep_awake_previous = nil
        end
    end)
    if not ok then logger.warn("KindleDeck keepawake:", err) end
end

function KindleDeck:fetchState(layout_key)
    if not self:hasConfig() then
        return nil, self.config_error or CONFIG_ERROR_MESSAGE, false
    end
    if not PURE.valid_layout_key(layout_key) then layout_key = DEFAULT_LAYOUT end
    local code, body, net_err = do_request(self, "GET", "/state?layout=" .. layout_key)
    if not code then
        return nil, PURE.network_message(net_err), true
    end
    local data = decode_json(body)
    if code ~= 200 then
        local server_error = type(data) == "table" and data.error or nil
        return nil, PURE.error_message(code, server_error), false
    end
    if type(data) ~= "table" then
        return nil, "Dữ liệu không hợp lệ", false
    end
    return PURE.normalize_state(data, rapidjson.null), nil, false
end

function KindleDeck:postAction(id)
    if not self:hasConfig() then
        return false, self.config_error or CONFIG_ERROR_MESSAGE, false, nil
    end
    local body = string.format('{"id":"%s"}', tostring(id))
    if #body > MAX_BODY_BYTES then return false, "Yêu cầu quá lớn", false, nil end
    local code, response, net_err = do_request(self, "POST", "/action", body)
    if not code then
        return false, PURE.network_message(net_err), true, nil
    end
    local data = decode_json(response)
    if code == 200 then
        if type(data) == "table" and data.ok == true then
            return true, nil, false, code
        end
        return false, "Lỗi máy chủ", false, code
    end
    local server_error = type(data) == "table" and data.error or nil
    return false, PURE.error_message(code, server_error), false, code
end

function KindleDeck:onSuspend()
    local ok, err = pcall(function()
        if self.view and not self.view.closed then self.view:handleSuspend() end
    end)
    if not ok then logger.err("KindleDeck onSuspend:", err) end
end

function KindleDeck:onResume()
    local ok, err = pcall(function()
        if self.view and not self.view.closed then self.view:handleResume() end
    end)
    if not ok then logger.err("KindleDeck onResume:", err) end
end

function KindleDeck:onCharging()
    self:syncKeepAwake()
end

function KindleDeck:onNotCharging()
    self:syncKeepAwake()
end

function KindleDeck:onCloseWidget()
    local view = self.view
    if view and not view.closed then
        local ok, err = pcall(UIManager.close, UIManager, view, "full")
        if not ok then logger.err("KindleDeck onCloseWidget:", err) end
    end
    local ok, err = pcall(function()
        self:restoreRotation()
        self.view = nil
        self:syncKeepAwake()
    end)
    if not ok then logger.err("KindleDeck onCloseWidget:", err) end
end

return KindleDeck
