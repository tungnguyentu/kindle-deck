-- Pure-logic and stub-widget tests for kindledeck.koplugin (LuaJIT/Lua 5.1+, no KOReader).

local function new_class()
    local class = {}
    class.__index = class
    function class:extend(o)
        o = o or {}
        setmetatable(o, self)
        self.__index = self
        return o
    end
    function class:new(o)
        o = o or {}
        setmetatable(o, self)
        self.__index = self
        if o.init then o:init() end
        return o
    end
    return class
end

local WidgetClass = new_class()
local InputClass = new_class()
function InputClass:clear(skip_free)
    while table.remove(self) do end
end

local event_log = {}
local screen_state = { rotation_mode = 0, rotation_calls = {} }
local function reset_screen(mode)
    screen_state.rotation_mode = mode or 0
    screen_state.rotation_calls = {}
    for i = #event_log, 1, -1 do event_log[i] = nil end
end

package.preload["device"] = function()
    local function is_landscape(mode) return (mode % 2) == 1 end
    return {
        screen = {
            DEVICE_ROTATED_UPRIGHT = 0,
            DEVICE_ROTATED_CLOCKWISE = 1,
            DEVICE_ROTATED_UPSIDE_DOWN = 2,
            DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
            getWidth = function()
                return is_landscape(screen_state.rotation_mode) and 800 or 600
            end,
            getHeight = function()
                return is_landscape(screen_state.rotation_mode) and 600 or 800
            end,
            getRotationMode = function() return screen_state.rotation_mode end,
            setRotationMode = function(_, mode)
                screen_state.rotation_calls[#screen_state.rotation_calls + 1] = mode
                event_log[#event_log + 1] = "rotate:" .. tostring(mode)
                screen_state.rotation_mode = mode
            end,
        },
        isKindle = function() return false end,
        getPowerDevice = function() return nil end,
    }
end

local ui_state = {
    shown_view = nil,
    shown_widgets = {},
    shown_dialog = nil,
    dialog_show_calls = 0,
    closed_dialogs = 0,
    scheduled = 0,
    schedule_calls = 0,
    schedule_log = {},
    unscheduled_calls = 0,
    active_tasks = {},
    set_dirty_calls = {},
    repaint_calls = 0,
    close_calls = 0,
    closed_widgets = {},
    close_refreshes = {},
    next_tick_tasks = {},
    fail_show = false,
}
local function reset_ui()
    ui_state.shown_view = nil
    ui_state.shown_widgets = {}
    ui_state.shown_dialog = nil
    ui_state.dialog_show_calls = 0
    ui_state.closed_dialogs = 0
    ui_state.scheduled = 0
    ui_state.schedule_calls = 0
    ui_state.schedule_log = {}
    ui_state.unscheduled_calls = 0
    ui_state.active_tasks = {}
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    ui_state.close_calls = 0
    ui_state.closed_widgets = {}
    ui_state.close_refreshes = {}
    ui_state.next_tick_tasks = {}
    ui_state.fail_show = false
    for i = #event_log, 1, -1 do event_log[i] = nil end
end
local function active_task_count()
    local n = 0
    for _ in pairs(ui_state.active_tasks) do n = n + 1 end
    return n
end
local settings_state = { values = {}, writes = {} }
local function reset_settings()
    settings_state.values = {}
    settings_state.writes = {}
end
G_reader_settings = {
    readSetting = function(_, key, default)
        local value = settings_state.values[key]
        if value == nil then return default end
        return value
    end,
    saveSetting = function(_, key, value)
        settings_state.writes[#settings_state.writes + 1] = { key = key, value = value }
        settings_state.values[key] = value
    end,
    has = function(_, key) return settings_state.values[key] ~= nil end,
    isTrue = function(_, key) return settings_state.values[key] == true end,
    delSetting = function(_, key) settings_state.values[key] = nil end,
}
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, widget)
            if ui_state.fail_show then error("show failed") end
            ui_state.shown_widgets[#ui_state.shown_widgets + 1] = widget
            if widget and widget.is_dialog then
                ui_state.shown_dialog = widget
                ui_state.dialog_show_calls = ui_state.dialog_show_calls + 1
            else
                ui_state.shown_view = widget
            end
        end,
        close = function(_, widget, refreshtype)
            ui_state.close_calls = ui_state.close_calls + 1
            ui_state.closed_widgets[#ui_state.closed_widgets + 1] = widget
            ui_state.close_refreshes[#ui_state.close_refreshes + 1] = refreshtype or false
            if widget and widget.is_dialog then
                ui_state.closed_dialogs = ui_state.closed_dialogs + 1
                if ui_state.shown_dialog == widget then ui_state.shown_dialog = nil end
            end
            if widget and widget.onCloseWidget then widget:onCloseWidget() end
            event_log[#event_log + 1] = "close_repaint"
        end,
        setDirty = function(_, widget, mode, region)
            ui_state.set_dirty_calls[#ui_state.set_dirty_calls + 1] = {
                widget = widget, mode = mode, region = region,
            }
            event_log[#event_log + 1] = "dirty:" .. tostring(mode)
        end,
        forceRePaint = function()
            ui_state.repaint_calls = ui_state.repaint_calls + 1
            event_log[#event_log + 1] = "repaint"
        end,
        avoidFlashOnNextRepaint = function() end,
        scheduleIn = function(_, delay, fn)
            ui_state.scheduled = ui_state.scheduled + 1
            ui_state.schedule_calls = ui_state.schedule_calls + 1
            ui_state.schedule_log[#ui_state.schedule_log + 1] = { delay = delay, fn = fn }
            ui_state.active_tasks[fn] = true
        end,
        unschedule = function(_, fn)
            ui_state.unscheduled_calls = ui_state.unscheduled_calls + 1
            ui_state.active_tasks[fn] = nil
        end,
        nextTick = function(_, action, ...)
            ui_state.next_tick_tasks[#ui_state.next_tick_tasks + 1] = {
                action = action, args = { ... },
            }
        end,
    }
end
package.preload["ui/widget/container/widgetcontainer"] = function() return WidgetClass end
package.preload["ui/widget/container/inputcontainer"] = function() return InputClass end
package.preload["ui/widget/textwidget"] = function()
    local Widget = {}
    Widget.__index = Widget
    function Widget:new(o)
        o = o or {}
        setmetatable(o, Widget)
        o.text = o.text or ""
        o.freed = false
        return o
    end
    function Widget:setText(text) self.text = text end
    function Widget:getWidth()
        if self.width then return self.width end
        local face = tonumber(self.face) or 0
        local width = #tostring(self.text or "") * face
        if self.max_width and self.max_width > 0 and width > self.max_width then
            return self.max_width
        end
        return width
    end
    function Widget:getBaseline() return 0 end
    function Widget:free() self.freed = true end
    function Widget:paintTo(bb, x, y)
        if bb and bb.text then bb:text(self, x, y) end
    end
    return Widget
end
package.preload["ui/widget/imagewidget"] = function()
    local Image = {}
    Image.__index = Image
    function Image:new(o)
        o = o or {}
        setmetatable(o, Image)
        o.freed = false
        return o
    end
    function Image:free() self.freed = true end
    function Image:paintTo(bb, x, y)
        if bb and bb.image then bb:image(self, x, y) end
    end
    return Image
end
package.preload["ui/widget/buttondialog"] = function()
    local Dialog = {}
    Dialog.__index = Dialog
    function Dialog:new(o)
        o = o or {}
        setmetatable(o, Dialog)
        o.is_dialog = true
        o.closed = false
        return o
    end
    function Dialog:onCloseWidget() self.closed = true end
    return Dialog
end
package.preload["ui/font"] = function()
    return { getFace = function(_, name, size) return size end }
end
package.preload["ffi/blitbuffer"] = function()
    return { COLOR_BLACK = 0, COLOR_WHITE = 255 }
end
package.preload["ui/geometry"] = function()
    return { new = function(self, o) return o or {} end }
end
package.preload["ui/gesturerange"] = function()
    return { new = function(self, o) return o or {} end }
end
local http_stub = {
    PROXY = "http://127.0.0.1:1056",
    requests = {},
    mode = "error",
    response_code = 200,
    response_body = "",
    on_request = nil,
}
function http_stub.request(req)
    http_stub.requests[#http_stub.requests + 1] = {
        url = req.url,
        method = req.method,
        proxy_field = req.proxy,
        headers = req.headers,
        body = req.source,
        observed_proxy = http_stub.PROXY,
    }
    if http_stub.on_request then http_stub.on_request() end
    if http_stub.mode == "error" then
        error("network failure")
    end
    if req.sink then
        req.sink(http_stub.response_body)
    end
    return 1, http_stub.response_code, {}, "HTTP/1.0"
end
package.preload["socket.http"] = function()
    return http_stub
end
package.preload["ltn12"] = function()
    return {
        source = { string = function(s) return s end },
        sink = { table = function(t) return t end },
    }
end
package.preload["socket"] = function()
    return { skip = function(n, ...) return select(n + 1, ...) end }
end
package.preload["socketutil"] = function()
    return {
        block_timeout = 60,
        total_timeout = -1,
        set_timeout = function() end,
        table_sink = function(t)
            return function(chunk)
                if chunk then t[#t + 1] = chunk end
                return 1
            end
        end,
    }
end
local rapidjson_stub = { null = {}, decoded = nil }
rapidjson_stub.decode = function() return rapidjson_stub.decoded end
package.preload["rapidjson"] = function()
    return rapidjson_stub
end
local log_messages = {}
package.preload["logger"] = function()
    local function record(level)
        return function(...)
            local parts = {}
            for i = 1, select("#", ...) do
                parts[#parts + 1] = tostring(select(i, ...))
            end
            log_messages[#log_messages + 1] = level .. ": " .. table.concat(parts, " ")
        end
    end
    return {
        err = record("err"),
        warn = record("warn"),
        info = record("info"),
        dbg = record("dbg"),
    }
end

local source = debug.getinfo(1, "S").source
local dir = source:match("^@(.*/)") or "./"
local plugin = dofile(dir .. "main.lua")
local pure = plugin.pure
local Layouts = require("kindledeck_layouts")

local function check(cond, message)
    if not cond then error(message or "check failed", 2) end
end

local function rects_overlap(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
local function rect_inside(r, width, height)
    return r.x >= 0 and r.y >= 0 and r.w > 0 and r.h > 0
        and r.x + r.w <= width and r.y + r.h <= height
end
local function rects_equal(a, b)
    return a and b and a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h
end
local function collect_children(v)
    local list = {}
    for i = 1, #v do list[#list + 1] = v[i] end
    return list
end
local function contains_ref(list, ref)
    for _, item in ipairs(list) do
        if item == ref then return true end
    end
    return false
end
local function clear_log()
    for i = #event_log, 1, -1 do event_log[i] = nil end
end
local function event_index(prefix)
    for i, e in ipairs(event_log) do
        if e == prefix or e:sub(1, #prefix) == prefix then return i end
    end
    return nil
end
local function find_entry(view, predicate)
    for _, entry in ipairs(view.paint_items or {}) do
        if predicate(entry.item, entry) then return entry end
    end
    return nil
end
local function find_tap(view, id)
    for _, child in ipairs(collect_children(view)) do
        if child.id == id then return child end
    end
    return nil
end
local function all_widgets(view)
    local list = {}
    for _, entry in ipairs(view.paint_items or {}) do
        for _, field in ipairs({
            "text_widget", "label_widget", "icon_widget",
            "age_widget", "title1_widget", "title2_widget", "where_widget",
        }) do
            if entry[field] then list[#list + 1] = entry[field] end
        end
    end
    if view.strip_text_widget then list[#list + 1] = view.strip_text_widget end
    return list
end

local function new_canvas()
    local canvas = { ops = {} }
    function canvas:paintRect(x, y, w, h, color)
        self.ops[#self.ops + 1] = { kind = "rect", x = x, y = y, w = w, h = h, color = color }
    end
    function canvas:paintRoundedRect(x, y, w, h, color, radius)
        self.ops[#self.ops + 1] = {
            kind = "round", x = x, y = y, w = w, h = h, color = color, radius = radius,
        }
    end
    function canvas:paintBorder(x, y, w, h, bw, color, radius)
        self.ops[#self.ops + 1] = {
            kind = "border", x = x, y = y, w = w, h = h, bw = bw, color = color, radius = radius,
        }
    end
    function canvas:invertRect(x, y, w, h)
        self.ops[#self.ops + 1] = { kind = "invert", x = x, y = y, w = w, h = h }
    end
    function canvas:text(widget, x, y)
        self.ops[#self.ops + 1] = { kind = "text", widget = widget, x = x, y = y }
    end
    function canvas:image(widget, x, y)
        self.ops[#self.ops + 1] = { kind = "image", widget = widget, x = x, y = y }
    end
    return canvas
end
local function find_op(canvas, predicate)
    for _, op in ipairs(canvas.ops) do
        if predicate(op) then return op end
    end
    return nil
end

local TEST_TOKEN = string.rep("x", 32)
local NULL = {}
local SAVED_PROXY = "http://127.0.0.1:1056"
local ACTION_LIST = {
    "play_pause", "volume_down", "volume_up", "mic_mute", "workspace_1", "workspace_2",
    "terminal", "browser", "screenshot", "lock",
}

local function attach_config(owner, view_obj)
    owner.config = { base_url = "http://192.168.1.10:8770", token = TEST_TOKEN }
    owner.base_url = "http://192.168.1.10:8770"
    owner.token = TEST_TOKEN
    owner.config_error = nil
    view_obj.conn_text = "Đã kết nối"
    view_obj.action_error = nil
    view_obj:applyFooter()
end

-- ---------------------------------------------------------------------------
-- Pure helpers: config, formatting, state normalization, text keys, icons.
-- ---------------------------------------------------------------------------
do
local cfg = pure.parse_config({ base_url = "http://192.168.1.10:8770", token = TEST_TOKEN })
check(cfg and cfg.base_url == "http://192.168.1.10:8770" and cfg.token == TEST_TOKEN, "valid config")
local cfg2 = pure.parse_config({ base_url = "  http://x:1/// ", token = TEST_TOKEN })
check(cfg2 and cfg2.base_url == "http://x:1", "trim base url")
check(pure.parse_config(nil) == nil, "nil config rejected")
local bad_configs = {
    {},
    { base_url = "http://x:1" },
    { token = TEST_TOKEN },
    { base_url = "", token = TEST_TOKEN },
    { base_url = "ftp://x:1", token = TEST_TOKEN },
    { base_url = "http://x:1", token = string.rep("x", 31) },
    { base_url = "http://x:1", token = string.rep("x", 129) },
    { base_url = "http://x:1", token = string.rep("x", 31) .. "!" },
    { base_url = "http://x:1", token = TEST_TOKEN .. ",x" },
    { base_url = 42, token = TEST_TOKEN },
    { base_url = "http://x:1", token = 42 },
}
for i, bad_config in ipairs(bad_configs) do
    check(pure.parse_config(bad_config) == nil, "invalid config rejected " .. i)
end
check(plugin.DEFAULT_BASE_URL == nil and plugin.DEFAULT_PROXY_URL == nil, "no default urls")
check(plugin.SETTING_BASE_URL == nil and plugin.SETTING_PROXY_URL == nil, "no saved setting keys")

check(pure.format_percent(nil) == "—", "null percent")
check(pure.format_percent(18) == "18%", "percent")
check(pure.format_percent(0) == "0%", "zero percent")
check(pure.format_percent(0 / 0) == "—", "nan percent")
check(pure.format_clock(nil) == "--:--" and pure.format_clock("09:41") == "09:41", "clock")
check(pure.format_date(nil) == "—" and pure.format_date("Thứ Bảy, 26/12") == "Thứ Bảy, 26/12", "date")
check(pure.format_weather(nil) == "Chưa có dữ liệu", "null weather")
check(pure.format_weather("28 °C · Có mây") == "28 °C · Có mây", "weather")
check(pure.media_title(nil) == "Chưa có dữ liệu", "null media title")
check(pure.media_title({ title = "Morning Loop", artist = "Demo Artist" }) == "Morning Loop", "media title only")
check(pure.media_artist({ title = "Morning Loop", artist = "Demo Artist" }) == "Demo Artist", "media artist")
check(pure.media_artist(nil) == "", "missing media artist is empty")
check(pure.media_line({ title = "Morning Loop", artist = "Demo Artist" }) == "Morning Loop · Demo Artist", "media line full")
check(pure.media_line({ title = "Only Title", artist = "" }) == "Only Title", "media line title only")
check(pure.media_line({ title = "", artist = "Only Artist" }) == "Only Artist", "media line artist only")
check(pure.media_line(nil) == "Chưa có dữ liệu", "media line missing")
check(pure.media_label({ playing = false }) == "TẠM DỪNG", "paused label")
check(pure.media_label({ playing = true }) == "ĐANG PHÁT", "playing label")
check(pure.media_label(nil) == "ĐANG PHÁT", "null media label")

local state = pure.normalize_state({
    time = "09:41",
    date = "Thứ Bảy, 26/12",
    date_short = "T7, 26/12",
    cpu = 18.4,
    ram = NULL,
    disk = "61",
    weather = NULL,
    media = NULL,
    weather_detail = NULL,
}, NULL)
check(state.time == "09:41" and state.date == "Thứ Bảy, 26/12", "state time/date")
check(state.date_short == "T7, 26/12", "state date_short")
check(state.cpu == 18, "state cpu rounded")
check(state.ram == nil and state.disk == nil and state.weather == nil and state.media == nil, "state null fields")
check(state.weather_detail == nil, "null weather_detail")

local state2 = pure.normalize_state({
    time = "10:00", date = "Chủ Nhật, 27/12",
    cpu = 0, ram = 100, disk = 42.5,
    weather = "28 °C · Có mây",
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
}, NULL)
check(state2.cpu == 0 and state2.ram == 100 and state2.disk == 43, "state percents")
check(state2.media and state2.media.title == "Morning Loop" and state2.media.artist == "Demo Artist" and state2.media.playing == true, "state media")
local bad = pure.normalize_state({ cpu = 101, ram = -1, disk = 0 / 0 }, NULL)
check(bad.cpu == nil and bad.ram == nil and bad.disk == nil, "invalid percents rejected")

-- Strict weather_detail parsing.
local raw_weather = {
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    weather = "11 °C · Trời quang",
    weather_detail = {
        temp = 11,
        text = "Trời quang",
        icon = "moon",
        days = {
            { day = "T2", icon = "sun", max = 19, min = 8 },
            { day = "T3", icon = "cloud", max = 23.4, min = 10 },
            { day = "T4", icon = "rain", max = 26, min = 16 },
        },
    },
}
local ws = pure.normalize_state(raw_weather, NULL)
check(ws.weather_detail and ws.weather_detail.temp == 11, "weather_detail temp")
check(ws.weather_detail.text == "Trời quang" and ws.weather_detail.icon == "moon", "weather_detail text/icon")
check(#ws.weather_detail.days == 3, "weather_detail days count")
check(ws.weather_detail.days[1].day == "T2" and ws.weather_detail.days[1].max == 19 and ws.weather_detail.days[1].min == 8, "weather day 1")
check(ws.weather_detail.days[2].max == 23.4, "weather day number kept")

local ws_bad = pure.normalize_state({
    weather_detail = {
        temp = "11", text = 7, icon = "../sun",
        days = {
            { day = 2, icon = "/etc/passwd", max = "hot", min = 0 / 0 },
            "not a day",
            NULL,
        },
    },
}, NULL)
check(type(ws_bad.weather_detail) == "table", "weather_detail table kept")
check(ws_bad.weather_detail.temp == nil and ws_bad.weather_detail.text == nil, "weather_detail wrong types rejected")
check(ws_bad.weather_detail.icon == nil, "weather_detail unknown icon rejected")
check(ws_bad.weather_detail.days[1].day == nil and ws_bad.weather_detail.days[1].icon == nil, "bad day strings rejected")
check(ws_bad.weather_detail.days[1].max == nil and ws_bad.weather_detail.days[1].min == nil, "bad day numbers rejected")
check(ws_bad.weather_detail.days[2] == nil and ws_bad.weather_detail.days[3] == nil, "bad day entries skipped")
local ws_null = pure.normalize_state({
    weather_detail = NULL,
    date_short = NULL,
}, NULL)
check(ws_null.weather_detail == nil and ws_null.date_short == nil, "weather_detail null sentinel")
local ws_invalid = pure.normalize_state({ weather_detail = "bad", date_short = 12 }, NULL)
check(ws_invalid.weather_detail == nil and ws_invalid.date_short == nil, "weather_detail wrong shape rejected")

-- Old servers without the new keys still normalize and render fallbacks.
local old_state = pure.normalize_state({
    time = "08:00", date = "Thứ Hai, 21/12", cpu = 10, ram = 20, disk = 30,
    weather = "20 °C · Có mây",
    media = { title = "Song", artist = "Singer", playing = false },
}, NULL)
check(old_state.date_short == nil and old_state.weather_detail == nil, "old server fields missing")
check(pure.text_value(old_state, "date_short") == "—", "date_short fallback")
check(pure.text_value(old_state, "weather") == "20 °C · Có mây", "old weather string")
check(pure.text_value(old_state, "weather_text") == "Chưa có dữ liệu", "weather_text fallback")
check(pure.text_value(old_state, "temp") == "—", "temp fallback")
check(pure.text_value(old_state, "date_weather") == "—", "date_weather fallback without parts")
check(pure.icon_name_for(old_state, "weather") == nil, "old icon missing")

-- Text keys.
check(pure.text_value(ws, "time") == "09:41", "text time")
check(pure.text_value(ws, "date") == "Chủ Nhật, 27/12", "text date")
check(pure.text_value(ws, "date_short") == "CN, 27/12", "text date_short")
check(pure.text_value(ws, "weather") == "11 °C · Trời quang", "text weather")
check(pure.text_value(ws, "weather_text") == "Trời quang", "text weather_text")
check(pure.text_value(ws, "temp") == "11°", "text temp")
check(pure.text_value(ws, "date_weather") == "CN, 27/12 · 11 °C · Trời quang", "text date_weather")
local partial_weather = pure.normalize_state({
    date_short = "CN, 27/12",
    weather_detail = { text = "Trời quang", days = {} },
}, NULL)
check(pure.text_value(partial_weather, "date_weather") == "CN, 27/12 · Trời quang", "date_weather omits missing temp")
local only_temp = pure.normalize_state({ weather_detail = { temp = -10, days = {} } }, NULL)
check(pure.text_value(only_temp, "date_weather") == "-10 °C", "date_weather omits missing date/text")
check(pure.text_value(only_temp, "temp") == "-10°", "negative temp")
check(pure.text_value(ws, "cpu") == "—" and pure.text_value(ws, "ram") == "—" and pure.text_value(ws, "disk") == "—", "percent missing")
local metrics = pure.normalize_state({ cpu = 18, ram = 49, disk = 90 }, NULL)
check(pure.text_value(metrics, "cpu") == "18%" and pure.text_value(metrics, "ram") == "49%" and pure.text_value(metrics, "disk") == "90%", "percent keys")
check(pure.text_value(metrics, "cpu_line") == "CPU 18%", "cpu_line")
check(pure.text_value(metrics, "ram_line") == "RAM 49%", "ram_line")
check(pure.text_value(metrics, "disk_line") == "Đĩa 90%", "disk_line")
check(pure.text_value(metrics, "cpu_line") == "CPU 18%", "cpu_line stable")
check(pure.text_value(metrics, "ram_line") == "RAM 49%", "ram_line stable")
check(pure.text_value(metrics, "disk_line") == "Đĩa 90%", "disk_line stable")
check(pure.text_value(ws, "media_label") == "ĐANG PHÁT", "media label key missing")
check(pure.text_value(ws, "media_title") == "Chưa có dữ liệu", "media_title fallback")
check(pure.text_value(ws, "media_artist") == "", "media_artist fallback")
check(pure.text_value(ws, "media_line") == "Chưa có dữ liệu", "media_line fallback")
check(pure.text_value(ws, "day1") == "T2", "day1")
check(pure.text_value(ws, "day1_max") == "19°", "day1_max")
check(pure.text_value(ws, "day1_min") == "8°", "day1_min")
check(pure.text_value(ws, "day3") == "T4" and pure.text_value(ws, "day3_max") == "26°", "day3")
check(pure.text_value(ws, "day2_max") == "23°", "day2_max rounds")
local no_days = pure.normalize_state({ weather_detail = { days = {} } }, NULL)
check(pure.text_value(no_days, "day1") == "—" and pure.text_value(no_days, "day1_max") == "—" and pure.text_value(no_days, "day1_min") == "—", "missing days")
check(pure.text_value(ws, "status", "Đã kết nối") == "Đã kết nối", "status key uses footer")
check(pure.text_value({}, "unknown") == "", "unknown key empty")
check(pure.icon_name_for(ws, "weather") == "moon", "weather icon")
check(pure.icon_name_for(ws, "day1") == "sun" and pure.icon_name_for(ws, "day3") == "rain", "day icons")
check(pure.icon_name_for({ weather_detail = { icon = "../evil" } }, "weather") == nil, "unknown icon rejected")

-- Coding agents: cleaning, text keys and the 0-slot button list.
do
    local before = pure.normalize_state({}, NULL)
    check(before.agents == nil, "absent agents is nil")
    check(pure.text_value(before, "agents_note") == "", "agents_note is empty before the first answer")
    check(pure.text_value(before, "waiting_count") == ""
        and pure.text_value(before, "working_empty") == "", "agents keys empty before first answer")

    for _, bad_agents in ipairs({ NULL, "bad", 5, true }) do
        local cleaned_bad = pure.normalize_state({ time = "09:41", agents = bad_agents }, NULL)
        check(cleaned_bad.agents == nil, "invalid agents dropped")
        check(pure.text_value(cleaned_bad, "agents_note") == "Chưa đọc được Tern",
            "agents_note unreadable when agents is nil")
        check(pure.text_value(cleaned_bad, "waiting_count") == ""
            and pure.text_value(cleaned_bad, "waiting_empty") == "", "agents group keys empty when nil")
    end
    check(pure.text_value({ time = "09:41" }, "agents_note") == "Chưa đọc được Tern",
        "old answer without agents is unreadable")

    local too_long_id = "a_" .. string.rep("9", 31)
    local full = pure.normalize_state({
        date_short = "CN, 27/12",
        agents = {
            waiting = {
                count = 2,
                items = {
                    { id = "a_123", title = "Làm báo cáo", where = "webmail · Mac",
                        icon = "claude", age = "4 phút" },
                    { id = "a_7", title = "Kiểm tra", where = NULL, icon = "no_such_icon", age = 3 },
                    "not an item",
                    { id = "b_1", title = "bad id" },
                    { id = "a_1", title = "" },
                    { id = "a_x", title = "bad digits" },
                    { id = too_long_id, title = "too long id" },
                    { id = "a_3", title = "Ba", where = "deck", icon = "robot", age = "1 phút" },
                    { id = "a_4", title = "Bốn", where = "deck", icon = "app", age = "2 phút" },
                },
            },
            working = { count = 999, items = {} },
            done = {
                count = 1000,
                items = {
                    { id = "a_1", title = "Một" },
                    { id = "a_2", title = "Hai" },
                    { id = "a_3", title = "Ba" },
                    { id = "a_4", title = "Bốn" },
                },
            },
        },
    }, NULL)
    for _, key in ipairs({ "waiting", "working", "done" }) do
        check(type(full.agents[key]) == "table" and type(full.agents[key].items) == "table",
            "agents group present " .. key)
    end
    check(full.agents.waiting.count == 2 and #full.agents.waiting.items == 3,
        "agents count and cap at three")
    check(full.agents.waiting.items[1].id == "a_123"
        and full.agents.waiting.items[1].where == "webmail · Mac"
        and full.agents.waiting.items[1].icon == "claude"
        and full.agents.waiting.items[1].age == "4 phút", "valid agent item kept")
    check(full.agents.waiting.items[2].id == "a_7"
        and full.agents.waiting.items[2].where == ""
        and full.agents.waiting.items[2].age == ""
        and full.agents.waiting.items[2].icon == "robot", "bad item fields cleaned")
    check(full.agents.waiting.items[3].id == "a_3", "fourth valid item kept in order")
    check(full.agents.working.count == 999 and #full.agents.working.items == 0,
        "count 999 kept")
    check(full.agents.done.count == 4 and #full.agents.done.items == 3
        and full.agents.done.items[3].id == "a_3", "out-of-range count falls back to valid items")
    check(pure.text_value(full, "agents_note") == "CN, 27/12", "agents_note shows date_short")
    check(pure.text_value(full, "waiting_count") == "2"
        and pure.text_value(full, "working_count") == "999"
        and pure.text_value(full, "done_count") == "4", "agent counts as text")
    check(pure.text_value(full, "waiting_empty") == ""
        and pure.text_value(full, "working_empty") == "Không có"
        and pure.text_value(full, "done_empty") == "", "agent empty labels")

    local fallback = pure.normalize_state({
        agents = {
            waiting = { count = 2.5, items = {
                { id = "a_1", title = "Một" },
                { id = "a_2", title = "Hai" },
            } },
            working = { count = -1, items = {
                { id = "a_1", title = "Một" },
                "bad",
                { id = "a_2", title = "Hai" },
            } },
            done = { count = "5", items = {} },
        },
    }, NULL)
    check(fallback.agents.waiting.count == 2, "fractional count falls back")
    check(fallback.agents.working.count == 2, "negative count falls back to valid items")
    check(fallback.agents.done.count == 0, "non-number count falls back to zero")
    check(pure.text_value(fallback, "agents_note") == "—", "agents_note without date_short uses dash")

    local minimal = pure.normalize_state({ agents = { waiting = { count = 0, items = {} } } }, NULL)
    check(minimal.agents.working.count == 0 and #minimal.agents.working.items == 0
        and minimal.agents.done.count == 0 and #minimal.agents.done.items == 0,
        "missing groups become empty groups")
    check(pure.text_value(minimal, "waiting_empty") == "Không có", "empty group text")
    local empty_agents = pure.normalize_state({ agents = {} }, NULL)
    check(empty_agents.agents ~= nil and empty_agents.agents.waiting.count == 0
        and #empty_agents.agents.waiting.items == 0, "empty agents table is valid")
    check(pure.text_value(empty_agents, "waiting_count") == "0", "empty agents count zero text")
    local no_group = pure.normalize_state({ agents = { waiting = NULL, working = "bad", done = 5 } }, NULL)
    check(no_group.agents.waiting.count == 0 and #no_group.agents.waiting.items == 0
        and no_group.agents.working.count == 0 and no_group.agents.done.count == 0,
        "null/non-table groups cleaned defensively")

    local long_id_item = pure.normalize_state({ agents = { waiting = { items = {
        { id = too_long_id, title = "too long" },
        { id = "a_" .. string.rep("9", 30), title = "exactly 32" },
    } } } }, NULL).agents.waiting
    check(#long_id_item.items == 1 and #long_id_item.items[1].id == 32
        and long_id_item.count == 1, "agent id length boundary")

    local card_rect = pure.item_rect({ type = "card", group = "waiting", index = 1,
        x = 10, y = 20, w = 100, h = 50 })
    check(rects_equal(card_rect, { x = 10, y = 20, w = 100, h = 50 }), "card item rect")

    check(Layouts.slots.agents == 0, "agents layout has zero button slots")
    check(#Layouts.default_set("agents") == 0, "agents default set is empty")
    local many = {}
    for i = 1, 4 do many[i] = { id = "many_" .. i, label = "M" .. i, icon = "app" } end
    local cleaned_agents = pure.clean_buttons(many, NULL, "agents")
    check(type(cleaned_agents) == "table" and #cleaned_agents == 0,
        "clean_buttons caps agents at zero slots")
    check(pure.clean_buttons(nil, NULL, "agents") == nil, "clean_buttons nil stays nil for agents")
    local sets_agents = pure.clean_button_sets({ agents = many }, NULL)
    check(type(sets_agents.agents) == "table" and #sets_agents.agents == 0,
        "clean_button_sets cleans agents list to empty")
    local normalized_agents_list = pure.normalize_state({ layouts = { agents = many } }, NULL)
    check(type(normalized_agents_list.layouts.agents) == "table"
        and #normalized_agents_list.layouts.agents == 0, "normalize_state cleans agents layout list")
    local saved = { values = {}, readSetting = function(self, k) return self.values[k] end,
        saveSetting = function(self, k, v) self.values[k] = v end }
    check(pure.save_button_sets_setting(saved, { agents = many }) == true, "saving agents set succeeds")
    check(type(saved.values.kindledeck_button_sets.agents) == "table"
        and #saved.values.kindledeck_button_sets.agents == 0, "saved agents set is empty")
    local from_cache = pure.button_sets_from_settings({ readSetting = function(_, k)
        if k == "kindledeck_button_sets" then return { agents = many } end
    end })
    check(type(from_cache.agents) == "table" and #from_cache.agents == 0,
        "cache agents list cleaned to empty (not corrupt)")
    local resolved_agents = pure.resolve_button_sets({ agents = many })
    check(type(resolved_agents.agents) == "table" and #resolved_agents.agents == 0,
        "resolve_button_sets forces zero-slot agents list empty")
    resolved_agents = pure.resolve_button_sets(nil)
    for _, key in ipairs(Layouts.order) do
        if key == "agents" then
            check(#resolved_agents.agents == 0, "resolved agents defaults empty")
        else
            check(#resolved_agents[key] == Layouts.slots[key], "resolved other defaults unchanged " .. key)
        end
    end
end

-- Settings helpers: landscape and layout.
check(pure.layout_from_settings(nil) == "combined", "nil settings default layout")
local fake_settings = { values = {}, readSetting = function(self, k) return self.values[k] end,
    saveSetting = function(self, k, v) self.values[k] = v end }
check(pure.layout_from_settings(fake_settings) == "combined", "missing layout setting defaults combined")
fake_settings.values.kindledeck_layout = "unknown"
check(pure.layout_from_settings(fake_settings) == "combined", "unknown layout setting defaults combined")
check(pure.save_layout_setting(fake_settings, "dark") == true and fake_settings.values.kindledeck_layout == "dark", "save layout setting")
check(pure.save_layout_setting(fake_settings, "bogus") == false and fake_settings.values.kindledeck_layout == "dark", "invalid layout not saved")
check(pure.landscape_from_settings(nil) == false, "no settings object defaults portrait")

-- Error text mapping.
check(pure.error_message(400, nil) == "Dữ liệu không hợp lệ", "400")
check(pure.error_message(401, nil) == "Sai mã truy cập", "401")
check(pure.error_message(403, nil) == "Lỗi máy chủ", "403 has no stale mapping")
check(pure.error_message(404, nil) == "Không rõ nút", "404")
check(pure.error_message(413, nil) == "Yêu cầu quá lớn", "413")
check(pure.error_message(415, nil) == "Cần application/json", "415")
check(pure.error_message(502, nil) == "Lệnh thất bại", "502")
check(pure.error_message(504, nil) == "Lệnh quá thời gian", "504")
check(pure.error_message(418, nil) == "Lỗi máy chủ", "unknown status")
check(pure.error_message(502, "Lệnh hỏng") == "Lệnh hỏng", "server error text wins")
check(pure.network_message("socket timeout") == "Quá thời gian", "timeout message")
check(pure.network_message("connection refused") == "Không kết nối được", "network message")

-- Refresh cadence: 20 partial refreshes, then a full one.
local mode, count = "partial", 0
for i = 1, 20 do
    mode, count = pure.next_refresh(count)
    check(mode == "partial" and count == i, "partial refresh " .. i)
end
mode, count = pure.next_refresh(count)
check(mode == "full" and count == 0, "full after 20 partials")
mode, count = pure.next_refresh(count)
check(mode == "partial" and count == 1, "restart after full")

-- Region union and item rects.
local u = pure.union_rect(
    { x = 10, y = 20, w = 30, h = 40 },
    { x = 50, y = 5, w = 10, h = 70 }
)
check(u.x == 10 and u.y == 5 and u.w == 50 and u.h == 70, "union_rect")
local text_rect = pure.item_rect({ type = "text", x = 42, y = 176, w = 256, size = 64 })
check(rects_equal(text_rect, { x = 42, y = 112, w = 256, h = math.ceil(64 * 1.35) }), "text item rect baseline and height")
local button_rect = pure.item_rect({ type = "button", x = 10, y = 20, w = 100, h = 50 })
check(rects_equal(button_rect, { x = 10, y = 20, w = 100, h = 50 }), "button item rect")
local icon_rect = pure.item_rect({ type = "icon", x = 5, y = 6, size = 30 })
check(rects_equal(icon_rect, { x = 5, y = 6, w = 30, h = 30 }), "icon item rect")
check(pure.item_rect({ type = "tap", x = 0, y = 0, w = 10, h = 10 }) == nil, "tap has no repaint rect")

end

-- ---------------------------------------------------------------------------
-- Layout data: every layout in both orientations builds cleanly.
-- ---------------------------------------------------------------------------
do
local KNOWN_BUTTON_IDS = { rotate = true, close = true }
for _, id in ipairs(ACTION_LIST) do KNOWN_BUTTON_IDS[id] = true end

local function file_exists(path)
    local f = io.open(path, "r")
    if not f then return false end
    f:close()
    return true
end

for _, key in ipairs(Layouts.order) do
    for _, dims in ipairs({ { 800, 600 }, { 600, 800 } }) do
        local width, height = dims[1], dims[2]
        local items, resolved = Layouts.build(key, width, height)
        check(resolved == key, "resolved layout " .. key)
        check(type(items) == "table" and #items > 0, "items built " .. key)
        local buttons = {}
        for _, item in ipairs(items) do
            if item.type == "button" then buttons[#buttons + 1] = item end
        end
        check(#buttons > 0, "buttons present " .. key)
        for i, b in ipairs(buttons) do
            check(KNOWN_BUTTON_IDS[b.id] == true, "known button id " .. tostring(b.id))
            check(b.w >= 64 and b.h >= 64, "button minimum size " .. key .. " " .. tostring(b.id))
            check(rect_inside(b, width, height), "button in bounds " .. key .. " " .. tostring(b.id))
            if b.icon and b.icon_size and b.icon_size > 0 then
                local path = dir .. "icons/" .. b.icon .. ".svg"
                check(file_exists(path), "icon file exists for button " .. b.icon)
            end
        end
        for i = 1, #buttons do
            for j = i + 1, #buttons do
                check(not rects_overlap(buttons[i], buttons[j]),
                    "button overlap " .. key .. " " .. tostring(buttons[i].id) .. "/" .. tostring(buttons[j].id))
            end
        end
        local has_status = false
        for _, item in ipairs(items) do
            if item.type == "text" and item.key == "status" then has_status = true end
        end
        check(has_status == (key == "combined"), "status item only in combined")
    end
end
local fallback_items, fallback_key = Layouts.build("nope", 600, 800)
check(fallback_key == "combined" and #fallback_items > 0, "unknown layout falls back to combined")

end

-- ---------------------------------------------------------------------------
-- Missing/invalid config.lua: no request is sent and the footer message is set.
-- ---------------------------------------------------------------------------
do
local missing = plugin:extend({ path = dir .. "no-such-plugin-dir" })
check(missing:loadConfig() == false, "missing config refused")
check(missing.config_error == "Thiếu file config.lua", "missing config message")
check(missing:hasConfig() == false, "missing config has no config")
http_stub.requests = {}
local state_missing, msg_missing, net_missing = missing:fetchState()
check(state_missing == nil and msg_missing == "Thiếu file config.lua" and net_missing == false,
    "missing config blocks GET")
local ok_missing, msg_post_missing, net_post_missing = missing:postAction("volume_down")
check(ok_missing == false and msg_post_missing == "Thiếu file config.lua" and net_post_missing == false,
    "missing config blocks POST")
check(#http_stub.requests == 0, "no request without config")

reset_settings()
reset_ui()
reset_screen(0)
http_stub.requests = {}
local view_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
view_plugin:showDeck()
local view = view_plugin.view
check(view ~= nil, "view created with missing config")
check(view.conn_text == "Thiếu file config.lua", "view footer message on open")
check(view:footerText() == "Thiếu file config.lua", "view footerText missing config")
check(view.layout_key == "combined", "default layout opens combined")
check(view.width == 600 and view.height == 800, "default view portrait size")
check(view.has_status_item == true, "combined has status item")
check(view.strip_shown == false, "combined has no status strip")
local status_entry = find_entry(view, function(item) return item.type == "text" and item.key == "status" end)
check(status_entry and status_entry.current_text == "Thiếu file config.lua", "status item shows footer")
view:onShow()
check(ui_state.scheduled == 0, "no polling scheduled without config")
check(#http_stub.requests == 0, "no request when opening view without config")
local canvas0 = new_canvas()
view:paintTo(canvas0, 0, 0)
check(#canvas0.ops > 0, "default view paints")

-- Request helpers: Authorization on GET/POST, 401 handling, direct HTTP (http.PROXY).
local live = plugin:extend({
    config = { base_url = "http://192.168.1.10:8770", token = TEST_TOKEN },
    base_url = "http://192.168.1.10:8770",
    token = TEST_TOKEN,
})
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"time":"09:41"}'
rapidjson_stub.decoded = { time = "09:41" }
http_stub.requests = {}
local got_state, got_err = live:fetchState("clock")
check(got_state ~= nil and got_err == nil, "GET success with config")
local get_req = http_stub.requests[1]
check(get_req and get_req.method == "GET", "GET method")
check(get_req.url == "http://192.168.1.10:8770/state?layout=clock", "GET url with layout")
check(get_req.headers["Authorization"] == "Bearer " .. TEST_TOKEN, "GET Authorization header")
check(get_req.proxy_field == nil, "no per-request proxy field")
check(get_req.observed_proxy == nil, "http.PROXY nil during request")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after success")

http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
rapidjson_stub.decoded = { ok = true }
http_stub.requests = {}
local post_ok, post_err = live:postAction("volume_down")
check(post_ok == true and post_err == nil, "POST success with config")
local post_req = http_stub.requests[1]
check(post_req and post_req.method == "POST", "POST method")
check(post_req.url == "http://192.168.1.10:8770/action", "POST url")
check(post_req.headers["Authorization"] == "Bearer " .. TEST_TOKEN, "POST Authorization header")
check(post_req.headers["Content-Type"] == "application/json", "POST content type")
check(post_req.body == '{"id":"volume_down"}', "POST body id")
check(post_req.observed_proxy == nil, "http.PROXY nil during POST")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after POST")

http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 401
http_stub.response_body = '{"ok":false,"error":"Sai mã truy cập"}'
rapidjson_stub.decoded = { ok = false, error = "Sai mã truy cập" }
http_stub.requests = {}
local unauth_state, unauth_msg, unauth_net = live:fetchState()
check(unauth_state == nil and unauth_msg == "Sai mã truy cập" and unauth_net == false, "401 handled")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after 401")

http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 401
http_stub.response_body = '{"ok":false,"error":"Sai mã truy cập"}'
rapidjson_stub.decoded = { ok = false, error = "Sai mã truy cập" }
http_stub.requests = {}
local post_unauth_ok, post_unauth_msg = live:postAction("play_pause")
check(post_unauth_ok == false and post_unauth_msg == "Sai mã truy cập", "401 POST handled")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after 401 POST")

http_stub.PROXY = SAVED_PROXY
http_stub.mode = "error"
http_stub.requests = {}
local err_state, err_msg, err_net = live:fetchState()
check(err_state == nil and err_net == true, "GET network error")
check(err_msg == "Không kết nối được", "GET network message")
check(http_stub.requests[1] and http_stub.requests[1].observed_proxy == nil,
    "http.PROXY nil during failing request")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after GET error")

http_stub.PROXY = SAVED_PROXY
http_stub.mode = "error"
http_stub.requests = {}
local post_err_ok, post_err_msg, post_err_net = live:postAction("volume_down")
check(post_err_ok == false and post_err_net == true and post_err_msg == "Không kết nối được",
    "POST network error")
check(http_stub.PROXY == SAVED_PROXY, "http.PROXY restored after POST error")

local joined_logs = table.concat(log_messages, "\n")
check(not joined_logs:find(TEST_TOKEN, 1, true), "token is never logged")

end

-- ---------------------------------------------------------------------------
-- Status strip on layouts without a status item.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "clock"
local strip_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
strip_plugin:showDeck()
local sv = strip_plugin.view
check(sv.layout_key == "clock" and sv.has_status_item == false, "clock layout has no status item")
check(sv.strip_shown == true and sv.strip_text_widget ~= nil, "trouble strip shown when not connected")
check(sv.strip_text_widget.text == "Thiếu file config.lua", "strip text is footer")
check(sv.strip_text_widget.fgcolor == 255 and sv.strip_text_widget.max_width == 600, "strip white full width")
check(sv.strip_text_widget.face == 14 and sv.strip_text_widget.bold == true, "strip text size 14 bold")
local strip_canvas = new_canvas()
sv:paintTo(strip_canvas, 0, 0)
local strip_rect_op = find_op(strip_canvas, function(op)
    return op.kind == "rect" and op.x == 0 and op.y == 776 and op.w == 600 and op.h == 24 and op.color == 0
end)
check(strip_rect_op ~= nil, "black strip painted at bottom")
local strip_text_op = find_op(strip_canvas, function(op)
    return op.kind == "text" and op.widget == sv.strip_text_widget and op.widget.fgcolor == 255
end)
check(strip_text_op ~= nil and strip_text_op.y == 776 + math.floor(12 + 0.388 * 14 + 0.5), "strip text baseline")
check(strip_text_op.x == math.floor((600 - sv.strip_text_widget:getWidth()) / 2), "strip text centred")

sv.conn_text = "Đã kết nối"
sv.action_error = nil
local strip_region = sv:applyFooter()
check(rects_equal(strip_region, { x = 0, y = 776, w = 600, h = 24 }), "disappearing strip region")
check(sv.strip_shown == false and sv.strip_text_widget == nil, "strip hidden when connected")
local strip_canvas2 = new_canvas()
sv:paintTo(strip_canvas2, 0, 0)
check(find_op(strip_canvas2, function(op)
    return op.kind == "rect" and op.x == 0 and op.y == 776 and op.w == 600 and op.h == 24 and op.color == 0
end) == nil, "no strip painted when connected")
check(sv:applyFooter() == nil, "connected footer unchanged gives nil region")

sv.conn_text = "Mất kết nối"
local appear_region = sv:applyFooter()
check(rects_equal(appear_region, { x = 0, y = 776, w = 600, h = 24 }), "appearing strip region")
check(sv.strip_shown == true and sv.strip_text_widget.text == "Mất kết nối", "strip appears with new text")
sv.conn_text = "Lỗi máy chủ"
local change_region = sv:applyFooter()
check(rects_equal(change_region, { x = 0, y = 776, w = 600, h = 24 }), "changed strip region")
check(sv.strip_text_widget.text == "Lỗi máy chủ", "strip text changed")
sv.action_error = "Lỗi thử"
local error_region = sv:applyFooter()
check(rects_equal(error_region, { x = 0, y = 776, w = 600, h = 24 }), "action error strip region")
check(sv.strip_text_widget.text == "Lỗi: Lỗi thử", "strip shows action error")
strip_plugin:onCloseWidget()
check(sv.strip_text_widget == nil and sv.closed == true, "strip widget freed on close")

-- Layout with a status item shows the footer there instead of a strip.
reset_settings()
reset_ui()
reset_screen(0)
local status_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
status_plugin:showDeck()
local stv = status_plugin.view
check(stv.layout_key == "combined" and stv.has_status_item == true and stv.strip_shown == false,
    "combined status item, no strip")
stv.conn_text = "Đã kết nối"
stv.action_error = nil
local status_footer_region = stv:applyFooter()
local status_item = find_entry(stv, function(item) return item.type == "text" and item.key == "status" end).item
check(rects_equal(status_footer_region, pure.item_rect(status_item)), "status item change region")
status_plugin:onCloseWidget()

end

-- ---------------------------------------------------------------------------
-- Changed-region computation and per-item change detection.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "clock"
local region_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
region_plugin:showDeck()
local rv = region_plugin.view
local s1 = pure.normalize_state({
    time = "09:41", date = "Chủ Nhật, 27/12", weather = "11 °C · Trời quang",
    cpu = 18, ram = 49, disk = 90,
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
}, NULL)
rv:applyState(s1)
rv.conn_text = "Đã kết nối"
rv.action_error = nil
rv:applyFooter()
check(rv:applyState(s1) == nil, "identical state gives no region")
local clock_cpu = find_entry(rv, function(item) return item.type == "text" and item.key == "cpu_line" end).item
local clock_time = find_entry(rv, function(item) return item.type == "text" and item.key == "time" end).item
local clock_weather_icon = find_entry(rv, function(item) return item.type == "icon" and item.key == "weather" end).item
local clock_media = find_entry(rv, function(item) return item.type == "text" and item.key == "media_line" end).item
local s2 = pure.normalize_state({
    time = "09:41", date = "Chủ Nhật, 27/12", weather = "11 °C · Trời quang",
    cpu = 49, ram = 49, disk = 90,
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
}, NULL)
local cpu_region = rv:applyState(s2)
check(rects_equal(cpu_region, pure.item_rect(clock_cpu)), "cpu change region")
local s3 = pure.normalize_state({
    time = "10:00", date = "Chủ Nhật, 27/12", weather = "11 °C · Trời quang",
    cpu = 49, ram = 49, disk = 90,
    weather_detail = { temp = 11, text = "Trời quang", icon = "sun", days = {} },
    media = { title = "Other Song", artist = "Demo Artist", playing = true },
}, NULL)
local multi_region = rv:applyState(s3)
local expect_multi = pure.union_rect(pure.item_rect(clock_time), pure.item_rect(clock_weather_icon))
expect_multi = pure.union_rect(expect_multi, pure.item_rect(clock_media))
check(rects_equal(multi_region, expect_multi), "union of changed text/icon regions")
local s4 = pure.normalize_state({
    time = "10:00", date = "Chủ Nhật, 27/12", weather = "12 °C · Mưa rào to",
    cpu = 49, ram = 49, disk = 90,
    weather_detail = { temp = 12, text = "Mưa rào to", icon = "sun", days = {} },
    media = { title = "Other Song", artist = "Demo Artist", playing = true },
}, NULL)
local weather_text_item = find_entry(rv, function(item)
    return item.type == "text" and item.key == "weather"
end).item
local weather_region = rv:applyState(s4)
check(rects_equal(weather_region, pure.item_rect(weather_text_item)), "weather text change region")
region_plugin:onCloseWidget()

-- Bar percentage change includes the bar rect.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "dark"
local bar_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
bar_plugin:showDeck()
local bv = bar_plugin.view
local b1 = pure.normalize_state({ cpu = 18, ram = 49, disk = 90, weather_detail = { days = {} } }, NULL)
bv:applyState(b1)
local bar_text = find_entry(bv, function(item) return item.type == "text" and item.key == "cpu" end).item
local bar_item = find_entry(bv, function(item) return item.type == "bar" and item.key == "cpu" end).item
local b2 = pure.normalize_state({ cpu = 55, ram = 49, disk = 90, weather_detail = { days = {} } }, NULL)
local bar_region = bv:applyState(b2)
check(rects_equal(bar_region, pure.union_rect(pure.item_rect(bar_text), pure.item_rect(bar_item))), "bar change region union")
-- Paint the dark layout with bar percent fill and white colour.
local dark_canvas = new_canvas()
bv:paintTo(dark_canvas, 0, 0)
local bar_border = find_op(dark_canvas, function(op)
    return op.kind == "border" and op.x == bar_item.x and op.y == bar_item.y
        and op.w == bar_item.w and op.h == bar_item.h and op.bw == 2 and op.color == 255
end)
check(bar_border ~= nil, "bar 2px white border painted")
local expected_fill = math.floor((bar_item.w - 4) * 55 / 100 + 0.5)
local bar_fill = find_op(dark_canvas, function(op)
    return op.kind == "rect" and op.x == bar_item.x + 2 and op.y == bar_item.y + 2
        and op.w == expected_fill and op.h == bar_item.h - 4 and op.color == 255
end)
check(bar_fill ~= nil, "bar inner fill width follows percent")
bar_plugin:onCloseWidget()

-- Poll: no repaint when nothing changed; changed item repaints a partial region.
reset_settings()
reset_ui()
reset_screen(0)
local poll_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
poll_plugin:showDeck()
local pv = poll_plugin.view
poll_plugin.config = { base_url = "http://192.168.1.10:8770", token = TEST_TOKEN }
poll_plugin.base_url = "http://192.168.1.10:8770"
poll_plugin.token = TEST_TOKEN
poll_plugin.config_error = nil
pv:onShow()
check(active_task_count() == 1 and ui_state.schedule_calls == 1, "poll timer started once")
local poll_state = pure.normalize_state({
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 18, ram = 49, disk = 90, weather = "11 °C · Trời quang",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
}, NULL)
pv:applyState(poll_state)
pv.conn_text = "Đã kết nối"
pv.action_error = nil
pv:applyFooter()
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"time":"09:41"}'
rapidjson_stub.decoded = {
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 18, ram = 49, disk = 90, weather = "11 °C · Trời quang",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local partial_before = pv.partial_count
pv:poll()
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0, "poll with no change paints nothing")
check(pv.partial_count == partial_before, "no-change poll keeps partial counter")
rapidjson_stub.decoded = {
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 71, ram = 49, disk = 90, weather = "11 °C · Trời quang",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
}
http_stub.requests = {}
pv:poll()
check(#http_stub.requests == 1, "poll GET once")
check(#ui_state.set_dirty_calls == 1 and ui_state.repaint_calls == 1, "changed poll repaints once")
check(ui_state.set_dirty_calls[1].mode == "partial", "changed poll uses partial refresh")
check(pv.partial_count == partial_before + 1, "partial counter increments")
local changed_cpu_item = find_entry(pv, function(item) return item.type == "text" and item.key == "cpu" end).item
local dirty_region = ui_state.set_dirty_calls[1].region
check(dirty_region and rects_equal(dirty_region, pure.item_rect(changed_cpu_item)), "poll dirty region is changed item rect")
http_stub.mode = "error"
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
pv:poll()
check(#http_stub.requests == 1, "failing poll GET once")
check(pv.action_error == nil and pv.conn_text == "Mất kết nối", "failing poll footer state")
check(#ui_state.set_dirty_calls == 1, "footer change repaints")
poll_plugin:onCloseWidget()
check(active_task_count() == 0, "closing stops poll timer")

-- Busy poll reschedules without a request.
reset_settings()
reset_ui()
reset_screen(0)
local busy_poll_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
busy_poll_plugin:showDeck()
local bpv = busy_poll_plugin.view
busy_poll_plugin.config = { base_url = "http://192.168.1.10:8770", token = TEST_TOKEN }
busy_poll_plugin.config_error = nil
bpv:onShow()
http_stub.requests = {}
bpv.busy = true
bpv:poll()
check(#http_stub.requests == 0, "busy poll sends no request")
check(active_task_count() == 1, "busy poll reschedules timer")
bpv.busy = false
busy_poll_plugin:onCloseWidget()

end

-- ---------------------------------------------------------------------------
-- Taps: ten whitelisted actions POST once; invert; busy guard; rotate; close.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
local action_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
action_plugin:showDeck()
local av = action_plugin.view
attach_config(action_plugin, av)
check(av.layout_key == "deck", "deck layout opened")
-- Every whitelisted action is a button in the deck layout.
for _, id in ipairs(ACTION_LIST) do
    local button = find_entry(av, function(item) return item.type == "button" and item.id == id end)
    check(button ~= nil, "deck exposes action " .. id)
end
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
rapidjson_stub.decoded = { ok = true }
for _, id in ipairs(ACTION_LIST) do
    http_stub.requests = {}
    http_stub.PROXY = SAVED_PROXY
    local zone = find_tap(av, id)
    check(zone ~= nil, "tap zone for " .. id)
    check(zone:onTap() == true, "action tap returns true " .. id)
    check(#http_stub.requests == 1, "action sends one POST " .. id)
    local req = http_stub.requests[1]
    check(req.method == "POST" and req.url == "http://192.168.1.10:8770/action", "action POST url " .. id)
    check(req.body == '{"id":"' .. id .. '"}', "action POST body " .. id)
    check(req.headers["Authorization"] == "Bearer " .. TEST_TOKEN, "action auth " .. id)
    check(http_stub.PROXY == SAVED_PROXY, "action proxy restored " .. id)
    check(av.action_error == nil, "action success clears error " .. id)
end

-- Single POST even when the network fails (never retries).
http_stub.mode = "error"
http_stub.requests = {}
http_stub.PROXY = SAVED_PROXY
check(av:handleTap("volume_down") == true, "failing action tap returns true")
check(#http_stub.requests == 1, "failing action still sends exactly one POST")
check(av.action_error == "Không kết nối được", "network action error text")
check(av.conn_text == "Mất kết nối", "network action marks connection lost")
check(http_stub.PROXY == SAVED_PROXY, "proxy restored after failing action")

-- Busy guard: no POST, no repaint, nothing changes.
http_stub.mode = "success"
rapidjson_stub.decoded = { ok = true }
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
av.busy = true
check(av:handleTap("volume_down") == true, "busy action tap swallowed")
check(#http_stub.requests == 0, "busy action sends no POST")
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0, "busy action does not repaint")
av.busy = false

-- Pressed XOR inverted painting.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "music"
settings_state.values["kindledeck_landscape"] = true
local paint_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
paint_plugin:showDeck()
local mpv = paint_plugin.view
local play_entry = find_entry(mpv, function(item) return item.type == "button" and item.id == "play_pause" end)
local vol_entry = find_entry(mpv, function(item) return item.type == "button" and item.id == "volume_down" end)
check(play_entry.item.inverted == true, "play_pause inverted in music layout")
local inverted_canvas = new_canvas()
mpv:paintTo(inverted_canvas, 0, 0)
check(find_op(inverted_canvas, function(op)
    return op.kind == "invert" and op.x == play_entry.item.x and op.y == play_entry.item.y
        and op.w == play_entry.item.w and op.h == play_entry.item.h
end) ~= nil, "inverted item inverted on paint")
check(find_op(inverted_canvas, function(op)
    return op.kind == "invert" and op.x == vol_entry.item.x and op.y == vol_entry.item.y
        and op.w == vol_entry.item.w and op.h == vol_entry.item.h
end) == nil, "normal item not inverted")
play_entry.pressed = true
vol_entry.pressed = true
local pressed_canvas = new_canvas()
mpv:paintTo(pressed_canvas, 0, 0)
check(find_op(pressed_canvas, function(op)
    return op.kind == "invert" and op.x == play_entry.item.x and op.y == play_entry.item.y
end) == nil, "pressed inverted item shows normal")
check(find_op(pressed_canvas, function(op)
    return op.kind == "invert" and op.x == vol_entry.item.x and op.y == vol_entry.item.y
end) ~= nil, "pressed normal item inverts")
play_entry.pressed = false
vol_entry.pressed = false

-- Button geometry, icons and rounded corners.
local button_icon_canvas = new_canvas()
mpv:paintTo(button_icon_canvas, 0, 0)
local play_icon_op = find_op(button_icon_canvas, function(op)
    return op.kind == "image" and op.widget.file:find("icons/play_pause.svg", 1, true) ~= nil
end)
check(play_icon_op ~= nil, "button icon painted")
local play_icon_widget = play_icon_op.widget
local play_icon_size = play_entry.item.icon_size
check(play_icon_widget.width == play_icon_size and play_icon_widget.height == play_icon_size
    and play_icon_widget.alpha == true, "icon widget size/alpha")
check(play_icon_op.x == play_entry.item.x + math.floor((play_entry.item.w - play_icon_size) / 2), "stack icon centred x")
check(play_icon_op.y == play_entry.item.y + math.floor((play_entry.item.h - play_icon_size) / 2), "stack icon alone centred y")
local label_entry = find_entry(mpv, function(item)
    return item.type == "button" and item.label ~= nil and item.mode == "row"
end)
check(label_entry ~= nil, "row button with label exists")
check(label_entry.label_widget.max_width == label_entry.item.w - 12 - label_entry.item.icon_size - 12, "row label max width bounded")
check(label_entry.label_widget.max_width <= label_entry.item.w - label_entry.item.icon_size - 24, "row label fits inside button")
paint_plugin:onCloseWidget()

-- Rounded icon buttons in deck layout + unknown state icon paints nothing.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
local deck_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
deck_plugin:showDeck()
local dkv = deck_plugin.view
local deck_canvas = new_canvas()
dkv:paintTo(deck_canvas, 0, 0)
local deck_button = find_entry(dkv, function(item) return item.type == "button" and item.id == "play_pause" end).item
check(find_op(deck_canvas, function(op)
    return op.kind == "round" and op.x == deck_button.x and op.y == deck_button.y
        and op.w == deck_button.w and op.h == deck_button.h and op.radius == 14
        and op.color == 255
end) ~= nil, "deck button white rounded fill radius 14")
check(find_op(deck_canvas, function(op)
    return op.kind == "border" and op.x == deck_button.x and op.y == deck_button.y
        and op.w == deck_button.w and op.h == deck_button.h and op.bw == 2 and op.radius == 14
end) ~= nil, "deck button 2px black rounded border")
local deck_label = find_entry(dkv, function(item) return item.type == "button" and item.id == "play_pause" end).label_widget
check(deck_label.max_width == deck_button.w - 12, "stack label 6px side padding")
local live_tile_entry = find_entry(dkv, function(item)
    return item.type == "text" and item.key == "time"
end)
dkv:applyState(pure.normalize_state({
    time = "09:41", date_short = "CN, 27/12",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
}, NULL))
check(live_tile_entry.current_text == "09:41", "deck tile time painted")
local bad_icon_state = {
    time = "09:41", date_short = "CN, 27/12",
    weather_detail = { temp = 11, text = "Trời quang", icon = "../../etc/passwd", days = {} },
}
dkv:applyState(bad_icon_state)
check(find_entry(dkv, function(item) return item.type == "text" and item.key == "time" end).current_text == "09:41", "time text applied")
local weather_tile_temp = find_entry(dkv, function(item) return item.type == "text" and item.key == "temp" end).current_text
check(weather_tile_temp == "11°", "deck tile temp")
deck_plugin:onCloseWidget()

-- Missing-config action tap sends nothing and shows footer.
reset_settings()
reset_ui()
reset_screen(0)
local nocfg_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
nocfg_plugin:showDeck()
local ncv = nocfg_plugin.view
local ncz = find_tap(ncv, "volume_down")
check(ncz ~= nil, "action tap exists on missing config view")
http_stub.requests = {}
ncz:onTap()
check(#http_stub.requests == 0, "missing config action sends no POST")
check(ncv.conn_text == "Thiếu file config.lua" and ncv.action_error == nil, "missing config action keeps footer error")
nocfg_plugin:onCloseWidget()

end

-- ---------------------------------------------------------------------------
-- Rotate: geometry rebuild, persistence, widget freeing, busy guard, suspend.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
local rot_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
rot_plugin:showDeck()
local tv = rot_plugin.view
attach_config(rot_plugin, tv)
tv:onShow()
check(active_task_count() == 1, "one poll timer before rotate")
local old_widgets = all_widgets(tv)
local old_children = collect_children(tv)
local preserved_state = pure.normalize_state({
    time = "09:41", date_short = "CN, 27/12", cpu = 100, ram = 100, disk = 100,
    weather = "11 °C · Trời quang",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
}, NULL)
tv:applyState(preserved_state)
tv.conn_text = "Đã kết nối"
tv.action_error = "Lỗi thử"
tv:applyFooter()
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
clear_log()
local rotate_zone = find_tap(tv, "rotate")
check(rotate_zone ~= nil, "rotate tap zone present")
check(rotate_zone:onTap() == true, "rotate tap returns true")
check(screen_state.rotation_mode == 3 and tv.layout_key == "combined", "rotate keeps layout, goes landscape")
check(tv.width == 800 and tv.height == 600 and tv.dimen.w == 800 and tv.dimen.h == 600, "rotate updates dimensions")
check(settings_state.values["kindledeck_landscape"] == true, "rotate persists landscape")
for i, w in ipairs(old_widgets) do check(w.freed == true, "old widget freed after rotate " .. i) end
local new_children = collect_children(tv)
for i, child in ipairs(old_children) do
    check(not contains_ref(new_children, child), "old tap zone removed after rotate " .. i)
end
check(#new_children > 0 and find_tap(tv, "rotate") ~= nil and find_tap(tv, "menu") ~= nil, "new tap zones built")
check(tv.state.time == "09:41" and tv.conn_text == "Đã kết nối" and tv.action_error == "Lỗi thử", "rotate keeps state and footer")
check(tv:footerText() == "Lỗi: Lỗi thử", "rotate keeps footer error text")
check(#settings_state.writes == 1 and settings_state.writes[1].key == "kindledeck_landscape"
    and settings_state.writes[1].value == true, "rotate writes only landscape setting")
check(active_task_count() == 1 and ui_state.active_tasks[tv.poll_task] == true, "rotate keeps one poll timer")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "rotate does one full refresh")

-- Busy rotate ignored.
local before_children = collect_children(tv)
local before_widgets = all_widgets(tv)
local before_writes = #settings_state.writes
local before_dirty = #ui_state.set_dirty_calls
tv.busy = true
check(tv:handleTap("rotate") == true, "busy rotate swallowed")
tv.busy = false
check(screen_state.rotation_mode == 3 and tv.width == 800, "busy rotate changes nothing")
check(#collect_children(tv) == #before_children, "busy rotate keeps children")
for i, w in ipairs(before_widgets) do check(not w.freed, "busy rotate keeps widget alive " .. i) end
check(#settings_state.writes == before_writes and #ui_state.set_dirty_calls == before_dirty, "busy rotate no persistence/refresh")

-- Suspend and resume keep layout, children and timer.
local suspend_children = collect_children(tv)
tv:handleSuspend()
check(active_task_count() == 0, "suspend stops poll timer")
tv:handleResume()
check(screen_state.rotation_mode == 3 and tv.width == 800, "resume keeps landscape")
local resume_children = collect_children(tv)
check(#resume_children == #suspend_children, "resume does not rebuild")
for i, c in ipairs(suspend_children) do check(resume_children[i] == c, "resume keeps child " .. i) end
check(active_task_count() == 1, "resume restarts timer")
rot_plugin:onCloseWidget()
check(tv.closed == true and screen_state.rotation_mode == 0, "rotate view closes and restores original")
check(active_task_count() == 0, "rotate view close stops timer")

-- Saved layout and orientation reapply on next open; unknown layout falls back.
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "weather"
local reopen_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
reopen_plugin:showDeck()
local rev = reopen_plugin.view
check(rev.layout_key == "weather" and screen_state.rotation_mode == 3, "saved layout/orientation reapplied")
check(rev.width == 800 and rev.height == 600, "reapplied dimensions")
reopen_plugin:onCloseWidget()
check(screen_state.rotation_mode == 0, "reopen close restores original 0")
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "totally-unknown"
local unknown_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
unknown_plugin:showDeck()
local uv = unknown_plugin.view
check(uv.layout_key == "combined", "unknown saved layout falls back to combined")
unknown_plugin:onCloseWidget()

-- Thoat close path restores rotation before the view below repaints.
reset_settings()
reset_ui()
reset_screen(0)
local close_ok_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
close_ok_plugin:showDeck()
local cv = close_ok_plugin.view
attach_config(close_ok_plugin, cv)
cv:onShow()
check(find_tap(cv, "rotate"):onTap() == true, "rotate before close")
check(screen_state.rotation_mode == 3, "landscape before close")
clear_log()
check(find_tap(cv, "close"):onTap() == true, "close tap returns true")
check(cv.closed == true and close_ok_plugin.view == nil, "close tap closes view")
check(screen_state.rotation_mode == 0, "close tap restores original rotation")
check(active_task_count() == 0, "close tap stops timer")
check(event_index("rotate:0") and event_index("close_repaint")
    and event_index("rotate:0") < event_index("close_repaint"), "close restores rotation before repaint")

-- Close with non-zero original rotation (1), saved landscape.
reset_settings()
reset_ui()
reset_screen(1)
settings_state.values["kindledeck_landscape"] = true
local exit_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
exit_plugin:showDeck()
local ev = exit_plugin.view
check(ev ~= nil and screen_state.rotation_mode == 3, "saved landscape sets CCW 3 from original 1")
check(ev.width == 800 and ev.height == 600, "landscape layout applied")
clear_log()
check(find_tap(ev, "close"):onTap() == true, "close tap with original 1")
check(screen_state.rotation_mode == 1, "close restores original 1")
check(ev.closed == true and exit_plugin.view == nil, "close view with original 1")
check(event_index("rotate:1") and event_index("close_repaint")
    and event_index("rotate:1") < event_index("close_repaint"), "close restores original 1 before repaint")

-- Saved portrait choice with original non-zero (3): open upright, plugin close restores 3.
reset_settings()
reset_ui()
reset_screen(3)
settings_state.values["kindledeck_landscape"] = false
local port_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
port_plugin:showDeck()
local pv2 = port_plugin.view
check(pv2 ~= nil and screen_state.rotation_mode == 0, "saved portrait switches 3 to upright 0")
check(pv2.width == 600 and pv2.height == 800, "portrait dimensions")
clear_log()
port_plugin:onCloseWidget()
check(screen_state.rotation_mode == 3, "plugin close restores original 3")
check(port_plugin.view == nil, "plugin close clears view")
check(event_index("rotate:3") and event_index("close_repaint")
    and event_index("rotate:3") < event_index("close_repaint"), "plugin close restores original 3 before repaint")

-- No saved choice defaults to portrait even with original 3; close restores 3.
reset_settings()
reset_ui()
reset_screen(3)
local default_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
default_plugin:showDeck()
local dv = default_plugin.view
check(dv ~= nil and screen_state.rotation_mode == 0 and dv.width == 600, "default portrait from original 3")
default_plugin:onCloseWidget()
check(screen_state.rotation_mode == 3, "default portrait restores original 3")

-- showDeck failure restores original rotation (2).
reset_settings()
reset_ui()
reset_screen(2)
settings_state.values["kindledeck_landscape"] = true
ui_state.fail_show = true
local fail_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
local fail_ok, fail_err = pcall(fail_plugin.showDeck, fail_plugin)
check(not fail_ok, "showDeck reports failure")
check(screen_state.rotation_mode == 2, "showDeck failure restores original mode 2")
check(fail_plugin.view == nil and fail_plugin.original_rotation_mode == nil, "showDeck failure clears state")
check(ui_state.shown_view == nil, "failed show not registered")
ui_state.fail_show = false
check(event_index("rotate:2") ~= nil, "failure rotation restore logged")

end

-- ---------------------------------------------------------------------------
-- Menu: layout rows, persistence, switch in place, close with deck.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "music"
local menu_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
menu_plugin:showDeck()
local mv = menu_plugin.view
attach_config(menu_plugin, mv)
mv:onShow()
local menu_state = pure.normalize_state({
    time = "09:41", date_short = "CN, 27/12", cpu = 18, ram = 49, disk = 90,
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
}, NULL)
mv:applyState(menu_state)
check(mv.layout_key == "music", "music layout from setting")
check(find_tap(mv, "menu") ~= nil, "menu tap zone present")
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local old_menu_widgets = all_widgets(mv)
local old_menu_children = collect_children(mv)
check(find_tap(mv, "menu"):onTap() == true, "menu tap returns true")
local dialog = ui_state.shown_dialog
check(dialog ~= nil and dialog.is_dialog == true, "menu opens ButtonDialog")
check(dialog.title == "Chọn mẫu màn hình", "menu dialog title")
check(ui_state.dialog_show_calls == 1, "one dialog shown")
check(#dialog.buttons == #Layouts.order + 1, "one row per layout plus actions")
for i, key in ipairs(Layouts.order) do
    check(#dialog.buttons[i] == 1, "layout row has one button " .. i)
    local text = dialog.buttons[i][1].text
    local expected = (key == "music") and ("● " .. Layouts.names[key]) or Layouts.names[key]
    check(text == expected, "layout row label " .. key)
end
check(#dialog.buttons[#dialog.buttons] == 2, "last row has rotate and close")
check(dialog.buttons[#dialog.buttons][1].text == "Xoay", "last row Xoay")
check(dialog.buttons[#dialog.buttons][2].text == "Thoát", "last row Thoát")

-- Busy menu tap is ignored.
mv.busy = true
check(find_tap(mv, "menu"):onTap() == true, "busy menu tap swallowed")
check(ui_state.dialog_show_calls == 1, "busy menu opens no dialog")
mv.busy = false

-- Choose weather: close dialog, switch in place, persist, one full refresh, keep timer.
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local before_layout_writes = #settings_state.writes
local weather_callback
for i, key in ipairs(Layouts.order) do
    if key == "weather" then weather_callback = dialog.buttons[i][1].callback end
end
check(weather_callback ~= nil, "weather choice callback")
weather_callback()
check(ui_state.shown_dialog == nil and dialog.closed == true, "choosing closes dialog")
check(ui_state.closed_dialogs >= 1, "dialog closed via UIManager")
check(mv.layout_key == "weather", "layout switched to weather")
check(screen_state.rotation_mode == 0 and mv.width == 600 and mv.height == 800, "layout switch keeps orientation")
check(settings_state.values["kindledeck_layout"] == "weather", "layout choice persisted")
check(#settings_state.writes == before_layout_writes + 1
    and settings_state.writes[#settings_state.writes].key == "kindledeck_layout"
    and settings_state.writes[#settings_state.writes].value == "weather", "only layout key written")
for i, w in ipairs(old_menu_widgets) do check(w.freed == true, "old layout widget freed " .. i) end
local after_menu_children = collect_children(mv)
for i, child in ipairs(old_menu_children) do
    check(not contains_ref(after_menu_children, child), "old layout tap zone removed " .. i)
end
check(mv.state.time == "09:41" and mv.conn_text == "Đã kết nối", "layout switch keeps state/footer")
check(active_task_count() == 1 and ui_state.active_tasks[mv.poll_task] == true, "layout switch keeps one poll timer")
check(ui_state.schedule_log[#ui_state.schedule_log].fn == mv.poll_task
    and ui_state.schedule_log[#ui_state.schedule_log].delay == 1,
    "layout switch schedules early poll for the PC")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "layout switch does one full refresh")
-- Verify new layout paint works and appears has no status item + strip hidden when connected.
local weather_canvas = new_canvas()
mv:paintTo(weather_canvas, 0, 0)
check(find_op(weather_canvas, function(op)
    return op.kind == "text" and op.widget.text == "09:41"
end) ~= nil, "switched layout paints state")

-- Choosing Xoay from menu closes dialog then rotates.
check(find_tap(mv, "menu"):onTap() == true, "menu reopens for Xoay")
local dialog2 = ui_state.shown_dialog
check(dialog2 ~= nil and dialog2 ~= dialog, "new dialog instance")
local xoay_callback = dialog2.buttons[#dialog2.buttons][1].callback
ui_state.set_dirty_calls = {}
xoay_callback()
check(dialog2.closed == true and ui_state.shown_dialog == nil, "Xoay closes dialog")
check(screen_state.rotation_mode == 3 and mv.layout_key == "weather", "menu Xoay rotates and keeps layout")
check(settings_state.values["kindledeck_landscape"] == true, "menu Xoay persists landscape")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full", "menu Xoay one full refresh")

-- Dialog layout callback ignored while busy (closes dialog only).
check(find_tap(mv, "menu"):onTap() == true, "menu reopens for busy choice")
local dialog3 = ui_state.shown_dialog
local writes_before_busy = #settings_state.writes
local dirty_before_busy = #ui_state.set_dirty_calls
mv.busy = true
dialog3.buttons[1][1].callback()
mv.busy = false
check(dialog3.closed == true, "busy layout choice closes dialog")
check(mv.layout_key == "weather" and #settings_state.writes == writes_before_busy
    and #ui_state.set_dirty_calls == dirty_before_busy, "busy layout choice ignored")

-- Choosing Thoát from menu closes dialog and closes deck restoring rotation.
check(find_tap(mv, "menu"):onTap() == true, "menu reopens for Thoat")
local dialog4 = ui_state.shown_dialog
local exit_callback = dialog4.buttons[#dialog4.buttons][2].callback
exit_callback()
check(dialog4.closed == true and ui_state.shown_dialog == nil, "Thoát closes dialog")
check(mv.closed == true and menu_plugin.view == nil, "menu Thoát closes deck")
check(screen_state.rotation_mode == 0, "menu Thoát restores original rotation 0")

-- Layout switch reapplies on next open.
reset_ui()
reset_screen(0)
check(settings_state.values["kindledeck_layout"] == "weather", "weather layout saved from menu")
local reapplied_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
reapplied_plugin:showDeck()
local rv2 = reapplied_plugin.view
check(rv2.layout_key == "weather", "saved weather layout reapplied")
check(settings_state.values["kindledeck_landscape"] == true, "landscape saved too")
check(screen_state.rotation_mode == 3 and rv2.width == 800, "saved landscape reapplied with layout")
reapplied_plugin:onCloseWidget()
check(screen_state.rotation_mode == 0, "reapplied close restores original 0")

-- Closing the deck while the menu dialog is open closes the dialog too and restores rotation.
reset_settings()
reset_ui()
reset_screen(1)
local close_dialog_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
close_dialog_plugin:showDeck()
local cdv = close_dialog_plugin.view
check(screen_state.rotation_mode == 0, "portrait open from original 1")
check(find_tap(cdv, "menu"):onTap() == true, "open menu before deck close")
local open_dialog = ui_state.shown_dialog
check(open_dialog ~= nil and open_dialog.closed == false, "dialog open")
close_dialog_plugin:onCloseWidget()
check(open_dialog.closed == true and ui_state.shown_dialog == nil, "deck close closes dialog")
check(cdv.closed == true and close_dialog_plugin.view == nil, "deck closed")
check(screen_state.rotation_mode == 1, "deck close restores original rotation 1 after closing dialog")
check(active_task_count() == 0, "no timer left after close")

-- Same via requestClose directly.
reset_settings()
reset_ui()
reset_screen(2)
local rc_plugin = plugin:extend({ path = dir .. "no-such-plugin-dir" })
rc_plugin:showDeck()
local rcv = rc_plugin.view
check(find_tap(rcv, "menu"):onTap() == true, "open menu before requestClose")
local rc_dialog = ui_state.shown_dialog
rcv:requestClose()
check(rc_dialog.closed == true and ui_state.shown_dialog == nil, "requestClose closes dialog")
check(rcv.closed == true, "requestClose closes view")
check(screen_state.rotation_mode == 2, "requestClose restores original rotation 2")

end

-- ---------------------------------------------------------------------------
-- Icons are known by their file, and a name can never leave icons/.
-- ---------------------------------------------------------------------------
do
for _, name in ipairs{ "app", "robot", "workspace_1", "wifi" } do
    check(pure.valid_icon_name(name) == true, "shipped icon is known: " .. name)
end
for _, name in ipairs{ "no_such_icon", "", "../icons/app", "icons/app", "app.svg", "APP" } do
    check(pure.valid_icon_name(name) == false, "icon name refused: " .. name)
end
check(pure.valid_icon_name(nil) == false and pure.valid_icon_name(5) == false, "icon name type checked")
end

-- ---------------------------------------------------------------------------
-- Button list cleaning: validation, reserved/repeated ids, limits, fallbacks.
-- ---------------------------------------------------------------------------
do
local function ids(list)
    local out = {}
    for i, b in ipairs(list) do out[i] = b.id end
    return table.concat(out, ",")
end
local function button_list(cleaned)
    return pure.clean_buttons(cleaned, NULL)
end

-- Absent, null, or non-table means "old server": nil so the defaults apply.
check(pure.normalize_state({ time = "09:41" }, NULL).layouts == nil, "absent layouts is nil")
check(pure.normalize_state({ layouts = NULL }, NULL).layouts == nil, "null layouts is nil")
check(pure.normalize_state({ layouts = "bad" }, NULL).layouts == nil, "string layouts is nil")
check(pure.normalize_state({ layouts = 7 }, NULL).layouts == nil, "number layouts is nil")
check(pure.normalize_state({ layouts = true }, NULL).layouts == nil, "boolean layouts is nil")
check(button_list(nil) == nil, "clean_buttons nil")
check(button_list(NULL) == nil, "clean_buttons null sentinel")
check(pure.clean_button_sets(nil, NULL) == nil, "clean_button_sets nil")
check(pure.clean_button_sets(NULL, NULL) == nil, "clean_button_sets null sentinel")
check(pure.clean_button_sets("bad", NULL) == nil, "clean_button_sets non-table")

-- Old single list is dropped and no longer normalized.
local old_shape = pure.normalize_state({
    buttons = { { id = "old_btn", label = "Cũ", icon = "bell" } },
}, NULL)
check(old_shape.buttons == nil, "old buttons field dropped")
check(old_shape.layouts == nil, "old buttons do not become layouts")

-- An empty entry list is valid and means no buttons for that layout.
local empty_state = pure.normalize_state({ layouts = { deck = {} } }, NULL)
check(type(empty_state.layouts) == "table" and type(empty_state.layouts.deck) == "table"
    and #empty_state.layouts.deck == 0, "empty layout list kept")

-- Valid entries keep order; icon falls back to app when unknown/missing.
local cleaned = pure.normalize_state({
    layouts = {
        deck = {
            { id = "custom_1", label = "Một", icon = "bell" },
            { id = "custom_2", label = "Hai" },
            { id = "custom_3", label = "Ba", icon = "not_an_icon" },
            { id = "custom_4", label = "Bốn", icon = "rotate" },
            { id = "custom_5", label = "Năm", icon = NULL },
        },
    },
}, NULL).layouts.deck
check(#cleaned == 5, "valid buttons kept")
check(ids(cleaned) == "custom_1,custom_2,custom_3,custom_4,custom_5", "button order preserved")
check(cleaned[1].label == "Một" and cleaned[1].icon == "bell", "button fields kept")
check(cleaned[2].icon == "app" and cleaned[3].icon == "app"
    and cleaned[4].icon == "rotate" and cleaned[5].icon == "app", "unknown icon falls back to app")

-- Malformed entries, reserved ids, repeated ids and bad labels are dropped.
local filtered = pure.normalize_state({
    layouts = {
        deck = {
            "not a table",
            { id = "Bad", label = "upper", icon = "bell" },
            { id = "ok_id", label = "One", icon = "bell" },
            { id = "ok_id", label = "Duplicate", icon = "sun" },
            { id = "rotate", label = "reserved rotate", icon = "rotate" },
            { id = "close", label = "reserved close", icon = "close" },
            { id = "menu", label = "reserved menu", icon = "app" },
            { id = "bad_label", label = string.rep("a", 161), icon = "bell" },
            { id = "ok_id2", label = "", icon = "bell" },
            { id = "ok_id3", label = "Three", icon = "unknown_icon" },
        },
    },
}, NULL).layouts.deck
check(ids(filtered) == "ok_id,ok_id3", "malformed/reserved/duplicate dropped")
check(filtered[1].label == "One" and filtered[2].icon == "app", "surviving entries cleaned")

-- Id and label boundary rules.
local bounds = pure.normalize_state({
    layouts = {
        deck = {
            { id = string.rep("a", 32), label = string.rep("b", 160), icon = "bell" },
            { id = string.rep("a", 33), label = "too long id", icon = "bell" },
            { id = "has-hyphen", label = "bad id", icon = "bell" },
            { id = "has space", label = "bad id", icon = "bell" },
            { id = "", label = "empty id", icon = "bell" },
            { id = 5, label = "numeric id", icon = "bell" },
            { id = NULL, label = "null id", icon = "bell" },
            { id = "bad_label_type", label = 12, icon = "bell" },
            { id = "bad_label_null", label = NULL, icon = "bell" },
            { id = "a_b_9", label = "ok", icon = "bell" },
        },
    },
}, NULL).layouts.deck
check(ids(bounds) == string.rep("a", 32) .. ",a_b_9", "id/label boundaries enforced")
check(bounds[1].label == string.rep("b", 160), "160-byte label kept")

-- Each layout is capped at its own slot count.
local many = {}
for i = 1, 12 do
    many[i] = { id = "many_" .. i, label = "M" .. i, icon = "app" }
end
local cap_sets = pure.clean_button_sets({ deck = many, clock = many, music = many }, NULL)
check(#cap_sets.deck == Layouts.slots.deck and Layouts.slots.deck == 10, "deck capped at its slots")
check(#cap_sets.clock == Layouts.slots.clock and Layouts.slots.clock == 6, "clock capped at its slots")
check(#cap_sets.music == Layouts.slots.music and Layouts.slots.music == 6, "music capped at its slots")
check(cap_sets.deck[1].id == "many_1" and cap_sets.deck[10].id == "many_10", "deck first ten kept in order")
check(cap_sets.clock[6].id == "many_6", "clock first six kept in order")
check(ids(pure.clean_buttons(many)) ~= nil and #pure.clean_buttons(many) == Layouts.max_buttons,
    "clean cap matches Layouts.max_buttons without a layout key")
check(#pure.clean_buttons(many, NULL, "clock") == Layouts.slots.clock, "clean list capped by layout key")

-- Only known layout keys survive; bad lists are ignored.
local mixed = pure.clean_button_sets({
    deck = { { id = "deck_ok", label = "OK", icon = "bell" } },
    clock = "not a list",
    music = NULL,
    bogus = { { id = "bogus_btn", label = "No", icon = "bell" } },
    weather = {},
}, NULL)
local mixed_keys = {}
for key in pairs(mixed) do mixed_keys[#mixed_keys + 1] = key end
table.sort(mixed_keys)
check(table.concat(mixed_keys, ",") == "deck,weather", "only known layout keys with valid lists kept")
check(ids(mixed.deck) == "deck_ok" and #mixed.weather == 0, "valid layout entries cleaned")
end

-- ---------------------------------------------------------------------------
-- Layouts: every layout and orientation with 0, 1, 6 and 10 buttons.
-- ---------------------------------------------------------------------------
do
local function make_buttons(count)
    local icons = { "app", "bell", "bolt", "browser", "calendar", "chat" }
    local list = {}
    for i = 1, count do
        list[i] = { id = "cbtn_" .. i, label = "Nút " .. i, icon = icons[(i - 1) % #icons + 1] }
    end
    return list
end
local function custom_items(items)
    local list = {}
    for _, item in ipairs(items) do
        if item.type == "button" and type(item.id) == "string" and item.id:match("^cbtn_%d+$") then
            list[#list + 1] = item
        end
    end
    return list
end
for _, key in ipairs(Layouts.order) do
    for _, dims in ipairs({ { 800, 600 }, { 600, 800 } }) do
        local width, height = dims[1], dims[2]
        for _, count in ipairs({ 0, 1, 6, 10 }) do
            local buttons = make_buttons(count)
            local items, resolved = Layouts.build(key, width, height, buttons)
            check(resolved == key, "buttons build layout " .. key)
            local expected = {}
            local cap = Layouts.slots[key] or 6
            for i = 1, math.min(count, cap) do expected[#expected + 1] = buttons[i] end
            local painted = custom_items(items)
            check(#painted == #expected, "custom button count " .. key .. " " .. width .. " " .. count)
            for i, item in ipairs(painted) do
                local expected_icon = (item.icon_size and item.icon_size > 0) and expected[i].icon or nil
                local expected_label = expected[i].label
                if key == "music" and i <= 3 then expected_label = nil end
                check(item.id == expected[i].id and item.label == expected_label
                    and item.icon == expected_icon, "custom button content " .. key .. " " .. count .. " #" .. i)
                if item.icon then
                    local path = dir .. "icons/" .. item.icon .. ".svg"
                    local f = io.open(path, "r")
                    check(f ~= nil, "button icon file exists " .. item.icon)
                    if f then f:close() end
                end
            end
            local all_buttons = {}
            for _, item in ipairs(items) do
                if item.type == "button" then all_buttons[#all_buttons + 1] = item end
            end
            local fixed_allowed = { rotate = true, close = true }
            local fixed_count = 0
            for _, item in ipairs(all_buttons) do
                if not (type(item.id) == "string" and item.id:match("^cbtn_%d+$")) then
                    fixed_count = fixed_count + 1
                    check(fixed_allowed[item.id] == true, "only controls are fixed buttons " .. key)
                end
            end
            local expected_fixed = (key == "deck") and 0 or 2
            check(fixed_count == expected_fixed, "fixed buttons " .. key .. " " .. width .. " " .. count)
            for i, b in ipairs(all_buttons) do
                check(rect_inside(b, width, height), "button inside screen " .. key .. " " .. width .. " " .. count)
                check(b.w >= 64 and b.h >= 64, "button minimum size " .. key .. " " .. width .. " " .. count)
                for j = i + 1, #all_buttons do
                    check(not rects_overlap(b, all_buttons[j]),
                        "no button overlap " .. key .. " " .. width .. " " .. count .. " " .. b.id .. "/" .. all_buttons[j].id)
                end
            end
        end
    end
end
end

-- ---------------------------------------------------------------------------
-- Button sets cache on open: cleaned per-layout caches used; bad data defaults.
-- ---------------------------------------------------------------------------
do
local function open_with_cache(cache)
    reset_settings()
    reset_ui()
    reset_screen(0)
    settings_state.values["kindledeck_layout"] = "deck"
    if cache ~= nil then settings_state.values["kindledeck_button_sets"] = cache end
    local p = plugin:extend({ path = dir .. "no-such-plugin-dir" })
    p:showDeck()
    return p, p.view
end
local function count_painted_buttons(view)
    local n = 0
    for _, entry in ipairs(view.paint_items or {}) do
        if entry.kind == "button" then n = n + 1 end
    end
    return n
end
local function current_buttons(view)
    return view.button_sets[view.layout_key] or Layouts.default_set(view.layout_key)
end
local function button_ids(list)
    local out = {}
    for i, b in ipairs(list or {}) do out[i] = b.id end
    return table.concat(out, ",")
end

-- Valid cache entries are cleaned with the same rules and painted on open.
local cp, cv = open_with_cache({
    deck = {
        { id = "my_btn", label = "Nút của tôi", icon = "bell" },
        { id = "rotate", label = "Bad", icon = "bell" },
        { id = "my_btn", label = "Dup", icon = "sun" },
    },
})
check(#cv.button_sets.deck == 1 and cv.button_sets.deck[1].id == "my_btn"
    and cv.button_sets.deck[1].label == "Nút của tôi" and cv.button_sets.deck[1].icon == "bell",
    "open uses cleaned cached set")
local cached_entry = find_entry(cv, function(item) return item.type == "button" and item.id == "my_btn" end)
check(cached_entry ~= nil, "cached button painted")
check(cached_entry.label_widget and cached_entry.label_widget.text == "Nút của tôi", "cached label painted")
check(cached_entry.icon_name == "bell", "cached icon painted")
check(find_tap(cv, "my_btn") ~= nil, "cached button has tap zone")
check(count_painted_buttons(cv) == 1, "only the cached button painted")
cp:onCloseWidget()

-- An empty cache list is a valid empty deck.
local ep, ev = open_with_cache({ deck = {} })
check(type(ev.button_sets.deck) == "table" and #ev.button_sets.deck == 0, "empty cached list opens empty")
check(count_painted_buttons(ev) == 0, "empty cached list paints no buttons")
ep:onCloseWidget()

-- A missing entry in the cache uses that layout's default list.
local mp, mv = open_with_cache({
    clock = { { id = "clock_only", label = "Đồng hồ", icon = "sun" } },
})
check(pure.buttons_equal(current_buttons(mv), Layouts.default_set("deck")),
    "missing cached layout uses its default set")
check(find_entry(mv, function(item) return item.type == "button" and item.id == "play_pause" end) ~= nil,
    "missing cached layout paints default buttons")
mp:onCloseWidget()

-- Corrupt or non-table cache values fall back to the default buttons.
local bad_caches = {
    "garbage", 42, true,
    { 1, 2, 3 },
    { deck = { { id = "Bad", label = "x", icon = "bell" } } },
    { deck = { { id = "rotate", label = "reserved", icon = "bell" } } },
    { deck = "not a list" },
    { deck = { 1, 2, 3 } },
    { bogus = { { id = "bogus_btn", label = "x", icon = "bell" } } },
}
for i, bad_cache in ipairs(bad_caches) do
    local bp, bv = open_with_cache(bad_cache)
    check(pure.buttons_equal(current_buttons(bv), Layouts.default_set("deck")), "bad cache defaults " .. i)
    local default_button = find_entry(bv, function(item)
        return item.type == "button" and item.id == "play_pause"
    end)
    check(default_button ~= nil, "bad cache paints defaults " .. i)
    bp:onCloseWidget()
end

-- Old cache key is ignored.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
settings_state.values["kindledeck_buttons"] = {
    { id = "legacy_btn", label = "Cũ", icon = "bell" },
}
local op = plugin:extend({ path = dir .. "no-such-plugin-dir" })
op:showDeck()
check(pure.buttons_equal(current_buttons(op.view), Layouts.default_set("deck")),
    "old cache key ignored")
op:onCloseWidget()
end

-- ---------------------------------------------------------------------------
-- Poll button sets: old server defaults, empty list, changes on screen/hidden,
-- no rebuild when equal, failed poll keeps sets, dialog handled on rebuild.
-- ---------------------------------------------------------------------------
do
local function raw_state(layouts, time)
    local t = {
        time = time or "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
        cpu = 18, ram = 49, disk = 90, weather = "11 °C · Trời quang",
        weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
        media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
    }
    if layouts ~= nil then t.layouts = layouts end
    return t
end
local function current_buttons(view)
    return view.button_sets[view.layout_key] or Layouts.default_set(view.layout_key)
end
local function button_ids(list)
    local out = {}
    for i, b in ipairs(list or {}) do out[i] = b.id end
    return table.concat(out, ",")
end

reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
local pollp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
pollp:showDeck()
local pv = pollp.view
check(pure.buttons_equal(current_buttons(pv), Layouts.default_set("deck")),
    "open without cache uses defaults")
attach_config(pollp, pv)
pv:onShow()
check(active_task_count() == 1, "poll timer started once")
local base = pure.normalize_state(raw_state(nil), NULL)
pv:applyState(base)
pv.conn_text = "Đã kết nối"
pv.action_error = nil
pv:applyFooter()

-- Old server without "layouts": defaults are kept and nothing repaints.
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{}'
rapidjson_stub.decoded = raw_state(nil)
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local partial_before = pv.partial_count
local writes_before = #settings_state.writes
pv:poll()
check(#http_stub.requests == 1, "old server poll GET once")
check(http_stub.requests[1].url == "http://192.168.1.10:8770/state?layout=deck",
    "poll request carries current layout")
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0, "old server defaults do not repaint")
check(pv.partial_count == partial_before, "old server defaults keep partial counter")
check(pure.buttons_equal(current_buttons(pv), Layouts.default_set("deck")), "old server uses defaults")
check(#settings_state.writes == writes_before, "old server defaults do not write cache")

-- Empty list for the shown layout rebuilds once with a full refresh.
rapidjson_stub.decoded = raw_state({ deck = {} })
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
pv:poll()
check(#http_stub.requests == 1, "empty layout list poll GET once")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "empty layout list rebuilds once full")
check(pv.partial_count == 0, "rebuild resets partial counter")
check(type(pv.button_sets.deck) == "table" and #pv.button_sets.deck == 0,
    "empty layout list stored on view")
local painted_buttons = 0
for _, entry in ipairs(pv.paint_items or {}) do
    if entry.kind == "button" then painted_buttons = painted_buttons + 1 end
end
check(painted_buttons == 0, "empty layout list paints no buttons")
check(#settings_state.writes == writes_before + 1, "empty layout list saved once")
local saved_empty = settings_state.values["kindledeck_button_sets"]
check(type(saved_empty) == "table" and type(saved_empty.deck) == "table" and #saved_empty.deck == 0,
    "empty layout cache saved")
check(settings_state.writes[#settings_state.writes].key == "kindledeck_button_sets", "sets key saved")
check(type(saved_empty.clock) == "table" and #saved_empty.clock == Layouts.slots.clock,
    "all sets saved with defaults for missing layouts")
-- Polling the same empty list again changes nothing.
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
http_stub.requests = {}
local writes_empty = #settings_state.writes
pv:poll()
check(#http_stub.requests == 1, "equal empty list GET once")
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0, "equal empty list no repaint")
check(#settings_state.writes == writes_empty, "equal empty list no cache write")

-- A different list for the shown layout updates the cache and rebuilds once.
local two_buttons = {
    { id = "poll_a", label = "A", icon = "bell" },
    { id = "poll_b", label = "B", icon = "bolt" },
}
rapidjson_stub.decoded = raw_state({ deck = two_buttons }, "10:00")
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
pv:poll()
check(#http_stub.requests == 1, "changed list poll GET once")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "changed list rebuilds once full")
check(button_ids(current_buttons(pv)) == "poll_a,poll_b", "changed list kept on view")
check(#settings_state.writes == writes_empty + 1, "changed list cache saved once")
local saved_two = settings_state.values["kindledeck_button_sets"]
check(button_ids(saved_two.deck) == "poll_a,poll_b", "changed list cache content")
check(find_entry(pv, function(item) return item.type == "button" and item.id == "poll_a" end) ~= nil,
    "new button painted")
check(find_entry(pv, function(item) return item.type == "button" and item.id == "poll_b" end) ~= nil,
    "second new button painted")
check(find_entry(pv, function(item) return item.type == "button" and item.id == "play_pause" end) == nil,
    "old default buttons gone")
-- Same list and state again: no rebuild, no repaint, no cache write.
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
http_stub.requests = {}
local writes_two = #settings_state.writes
pv:poll()
check(#http_stub.requests == 1, "equal list GET once")
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0, "equal list no rebuild/repaint")
check(#settings_state.writes == writes_two, "equal list no cache write")
check(button_ids(current_buttons(pv)) == "poll_a,poll_b", "equal list keeps buttons")

-- A change only in a hidden layout saves all sets without rebuilding.
local hidden_clock = { { id = "clock_new", label = "Đồng hồ", icon = "sun" } }
rapidjson_stub.decoded = raw_state({
    deck = two_buttons,
    clock = hidden_clock,
}, "10:00")
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local children_before_hidden = collect_children(pv)
pv:poll()
check(#http_stub.requests == 1, "hidden layout change GET once")
check(#settings_state.writes == writes_two + 1, "hidden layout change saves sets")
check(button_ids(pv.button_sets.clock) == "clock_new", "hidden layout set stored on view")
check(button_ids(settings_state.values["kindledeck_button_sets"].clock) == "clock_new",
    "hidden layout set saved")
check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0,
    "hidden layout change does not rebuild or repaint")
local children_after_hidden = collect_children(pv)
check(#children_before_hidden == #children_after_hidden, "hidden layout change keeps children")
for i, child in ipairs(children_before_hidden) do
    check(children_after_hidden[i] == child, "hidden layout change keeps child ref " .. i)
end
check(button_ids(current_buttons(pv)) == "poll_a,poll_b", "shown layout keeps its buttons")

-- A failed poll keeps the current sets and does not rebuild.
http_stub.mode = "error"
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local writes_after_hidden = #settings_state.writes
local children_before_fail = collect_children(pv)
pv:poll()
check(#http_stub.requests == 1, "failed poll GET once")
check(button_ids(current_buttons(pv)) == "poll_a,poll_b", "failed poll keeps buttons")
local children_after_fail = collect_children(pv)
check(#children_before_fail == #children_after_fail, "failed poll keeps children")
for i, child in ipairs(children_before_fail) do
    check(children_after_fail[i] == child, "failed poll keeps child ref " .. i)
end
check(#ui_state.set_dirty_calls <= 1 and (not ui_state.set_dirty_calls[1]
    or ui_state.set_dirty_calls[1].mode ~= "full"), "failed poll never full rebuilds")
check(#settings_state.writes == writes_after_hidden, "failed poll does not write cache")

-- A poll rebuild while the menu dialog is open closes the dialog cleanly.
http_stub.mode = "success"
http_stub.response_code = 200
rapidjson_stub.decoded = raw_state({
    deck = { { id = "menu_a", label = "A", icon = "star" } },
}, "10:00")
check(find_tap(pv, "menu"):onTap() == true, "menu opens before poll rebuild")
local open_dialog = ui_state.shown_dialog
check(open_dialog ~= nil and open_dialog.closed == false and pv.menu_dialog == open_dialog,
    "menu dialog open before poll rebuild")
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
pv:poll()
check(open_dialog.closed == true and ui_state.shown_dialog == nil and pv.menu_dialog == nil,
    "poll rebuild closes menu dialog cleanly")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "poll rebuild with dialog does one full refresh")
check(find_entry(pv, function(item) return item.type == "button" and item.id == "menu_a" end) ~= nil,
    "poll rebuild with dialog paints new button")
check(find_tap(pv, "menu"):onTap() == true, "menu still usable after poll rebuild")
local reopened = ui_state.shown_dialog
check(reopened ~= nil and reopened.closed == false and #reopened.buttons == #Layouts.order + 1,
    "menu reopens usable after poll rebuild")
pv:closeMenuDialog()
check(reopened.closed == true, "reopened menu closes")

-- A later answer without "layouts" returns every layout to its defaults.
rapidjson_stub.decoded = raw_state(nil, "10:00")
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
pv:poll()
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "missing layouts rebuilds to defaults once")
check(pure.buttons_equal(current_buttons(pv), Layouts.default_set("deck")),
    "missing layouts restores default deck")
local saved_defaults = settings_state.values["kindledeck_button_sets"]
check(pure.buttons_equal(saved_defaults.deck, Layouts.default_set("deck"))
    and pure.buttons_equal(saved_defaults.clock, Layouts.default_set("clock")),
    "missing layouts saves all default sets")
pollp:onCloseWidget()
check(active_task_count() == 0, "poll view close stops timer")
end

-- ---------------------------------------------------------------------------
-- Layout switch paints that layout's own set and schedules an early poll.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
settings_state.values["kindledeck_button_sets"] = {
    deck = {
        { id = "deck_btn", label = "Deck", icon = "bell" },
        { id = "shared_btn", label = "Chung", icon = "star" },
    },
    clock = {
        { id = "clock_btn", label = "Clock", icon = "sun" },
    },
}
local swp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
swp:showDeck()
local swv = swp.view
attach_config(swp, swv)
check(find_entry(swv, function(item) return item.type == "button" and item.id == "deck_btn" end) ~= nil,
    "deck uses its own set")
swv:onShow()
local schedules_before_switch = #ui_state.schedule_log
check(swv:setLayout("clock") == true, "setLayout clock succeeds")
check(swv.layout_key == "clock", "layout switched to clock")
check(find_entry(swv, function(item) return item.type == "button" and item.id == "clock_btn" end) ~= nil,
    "clock paints its own set")
check(find_entry(swv, function(item) return item.type == "button" and item.id == "deck_btn" end) == nil,
    "deck buttons gone after switch")
check(find_entry(swv, function(item) return item.type == "button" and item.id == "shared_btn" end) == nil,
    "shared deck button gone after switch")
check(#ui_state.schedule_log == schedules_before_switch + 1, "layout switch schedules one early poll")
local early_switch = ui_state.schedule_log[#ui_state.schedule_log]
check(early_switch.fn == swv.poll_task and early_switch.delay == 1,
    "layout switch early poll uses EARLY_POLL_DELAY")
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.requests = {}
rapidjson_stub.decoded = {
    time = "09:41",
    layouts = {
        clock = { { id = "clock_remote", label = "Mới", icon = "star" } },
        deck = { { id = "deck_remote", label = "Deck", icon = "bell" } },
    },
}
early_switch.fn()
check(http_stub.requests[1] and http_stub.requests[1].url
    == "http://192.168.1.10:8770/state?layout=clock", "early poll requests current layout")
check(find_entry(swv, function(item) return item.type == "button" and item.id == "clock_remote" end) ~= nil,
    "switched layout receives its updated set")
swp:onCloseWidget()
end

-- ---------------------------------------------------------------------------
-- Taps: painted custom ids POST once; unpainted ids POST nothing.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
settings_state.values["kindledeck_button_sets"] = {
    deck = {
        { id = "custom_action", label = "Chạy", icon = "bell" },
        { id = "second_one", label = "Hai", icon = "bolt" },
    },
}
local cmdp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
cmdp:showDeck()
local cview = cmdp.view
attach_config(cmdp, cview)
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
rapidjson_stub.decoded = { ok = true }
http_stub.requests = {}
local custom_zone = find_tap(cview, "custom_action")
check(custom_zone ~= nil, "custom action tap zone present")
check(custom_zone:onTap() == true, "custom action tap returns true")
check(#http_stub.requests == 1, "custom tap sends exactly one POST")
local custom_req = http_stub.requests[1]
check(custom_req.method == "POST" and custom_req.url == "http://192.168.1.10:8770/action",
    "custom action POST url")
check(custom_req.body == '{"id":"custom_action"}', "custom action POST body")
check(custom_req.headers["Authorization"] == "Bearer " .. TEST_TOKEN, "custom action auth")
check(http_stub.PROXY == SAVED_PROXY, "proxy restored after custom tap")
check(cview.action_error == nil, "custom action clears error")
-- Ids that are not painted buttons are ignored (fixed whitelist removed).
http_stub.requests = {}
check(cview:handleTap("never_painted") == true, "unknown id tap returns true")
check(cview:handleTap("volume_down") == true, "unpainted default id tap returns true")
check(#http_stub.requests == 0, "unpainted ids send no POST")
-- Direct handleTap for a painted id still finds its button entry.
check(cview:handleTap("custom_action") == true, "direct painted id returns true")
check(#http_stub.requests == 1 and http_stub.requests[1].body == '{"id":"custom_action"}',
    "direct painted id sends one POST")
cmdp:onCloseWidget()
end

-- ---------------------------------------------------------------------------
-- Duplicate button id on screen: the touched entry inverts, one POST.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "music"
settings_state.values["kindledeck_button_sets"] = {
    music = {
        { id = "first_btn", label = "Đầu", icon = "star" },
        { id = "volume_down", label = "Giảm âm", icon = "volume_down" },
        { id = "volume_up", label = "Tăng âm", icon = "volume_up" },
        { id = "play_pause", label = "Phát lại", icon = "play_pause" },
        { id = "extra_5", label = "Năm", icon = "sun" },
        { id = "extra_6", label = "Sáu", icon = "moon" },
    },
}
local dupm = plugin:extend({ path = dir .. "no-such-plugin-dir" })
dupm:showDeck()
local dview = dupm.view
attach_config(dupm, dview)
-- Set the list directly to bypass duplicate-id cleaning and exercise painting.
dview.button_sets.music = {
    { id = "first_btn", label = "Đầu", icon = "star" },
    { id = "play_pause", label = "Phát lại", icon = "play_pause" },
    { id = "volume_up", label = "Tăng âm", icon = "volume_up" },
    { id = "play_pause", label = "Phát lại", icon = "play_pause" },
    { id = "extra_5", label = "Năm", icon = "sun" },
    { id = "extra_6", label = "Sáu", icon = "moon" },
}
dview:rebuild()
local play_entries = {}
for _, entry in ipairs(dview.paint_items or {}) do
    if entry.kind == "button" and entry.item.id == "play_pause" then
        play_entries[#play_entries + 1] = entry
    end
end
check(#play_entries == 2, "duplicate play_pause painted twice")
local big_entry, small_entry
for _, entry in ipairs(play_entries) do
    if entry.item.inverted == true then big_entry = entry else small_entry = entry end
end
check(big_entry ~= nil and small_entry ~= nil, "large and extra play buttons exist")
check(big_entry.item.x ~= small_entry.item.x or big_entry.item.y ~= small_entry.item.y,
    "duplicate buttons have different rects")
local dup_zone = nil
for _, child in ipairs(collect_children(dview)) do
    if child.id == "play_pause" and child.x == small_entry.item.x and child.y == small_entry.item.y then
        dup_zone = child
    end
end
check(dup_zone ~= nil, "tap zone for the small duplicate present")
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
rapidjson_stub.decoded = { ok = true }
http_stub.requests = {}
local original_post = dupm.postAction
local observed = {}
dupm.postAction = function(self_plugin, id)
    observed[#observed + 1] = {
        id = id, big = big_entry.pressed, small = small_entry.pressed,
    }
    return original_post(self_plugin, id)
end
check(dup_zone:onTap() == true, "duplicate duplicate tap returns true")
check(#http_stub.requests == 1 and http_stub.requests[1].body == '{"id":"play_pause"}',
    "duplicate tap sends exactly one POST")
check(#observed == 1 and observed[1].id == "play_pause", "post observed once")
check(observed[1].big == false and observed[1].small == true,
    "only the touched duplicate is pressed")
check(big_entry.pressed == false and small_entry.pressed == false, "pressed flags cleared after tap")
dupm.postAction = original_post
local dup_canvas = new_canvas()
dview:paintTo(dup_canvas, 0, 0)
check(find_op(dup_canvas, function(op)
    return op.kind == "invert" and op.x == big_entry.item.x and op.y == big_entry.item.y
        and op.w == big_entry.item.w and op.h == big_entry.item.h
end) ~= nil, "fixed inverted duplicate paints inverted")
check(find_op(dup_canvas, function(op)
    return op.kind == "invert" and op.x == small_entry.item.x and op.y == small_entry.item.y
        and op.w == small_entry.item.w and op.h == small_entry.item.h
end) == nil, "untouched normal duplicate is not inverted")
dupm:onCloseWidget()
end

-- ---------------------------------------------------------------------------
-- POST 404: error shown and one early poll (~1s) scheduled; new list arrives.
-- ---------------------------------------------------------------------------
do
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
settings_state.values["kindledeck_button_sets"] = {
    deck = {
        { id = "gone_btn", label = "Cũ", icon = "bell" },
    },
}
local p404 = plugin:extend({ path = dir .. "no-such-plugin-dir" })
p404:showDeck()
local v404 = p404.view
attach_config(p404, v404)
v404:onShow()
check(active_task_count() == 1, "404 view starts with one poll timer")
local schedules_before = #ui_state.schedule_log
local unscheduled_before = ui_state.unscheduled_calls
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 404
http_stub.response_body = '{"ok":false,"error":"Không rõ nút"}'
rapidjson_stub.decoded = { ok = false, error = "Không rõ nút" }
http_stub.requests = {}
local gone_zone = find_tap(v404, "gone_btn")
check(gone_zone ~= nil, "old button tap zone present")
check(gone_zone:onTap() == true, "404 tap returns true")
check(#http_stub.requests == 1, "404 sends exactly one POST (no retry)")
check(http_stub.requests[1].body == '{"id":"gone_btn"}', "404 POST body")
check(v404.action_error == "Không rõ nút", "404 error shown as before")
check(v404:footerText() == "Lỗi: Không rõ nút", "404 error in footer text")
check(active_task_count() == 1 and ui_state.active_tasks[v404.poll_task] == true,
    "404 keeps exactly one poll timer")
check(#ui_state.schedule_log == schedules_before + 1, "404 schedules one early poll")
local early = ui_state.schedule_log[#ui_state.schedule_log]
check(early.fn == v404.poll_task and early.delay == 1, "404 early poll delay is about one second")
check(ui_state.unscheduled_calls > unscheduled_before, "old timer unscheduled before early poll")
check(v404.busy == false, "view not busy after 404")
-- The early poll delivers the PC's new button list.
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
rapidjson_stub.decoded = {
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 18, ram = 49, disk = 90, weather = "11 °C · Trời quang",
    weather_detail = { temp = 11, text = "Trời quang", icon = "moon", days = {} },
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
    layouts = { deck = { { id = "fresh_btn", label = "Mới", icon = "star" } } },
}
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
early.fn()
check(#http_stub.requests == 1, "early poll GET once")
check(http_stub.requests[1].url == "http://192.168.1.10:8770/state?layout=deck",
    "early poll requests current layout")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "early poll rebuilds once full")
local fresh_list = v404.button_sets[v404.layout_key] or Layouts.default_set(v404.layout_key)
check(fresh_list[1] and fresh_list[1].id == "fresh_btn", "new list applied after early poll")
check(find_entry(v404, function(item) return item.type == "button" and item.id == "fresh_btn" end) ~= nil,
    "new button painted after early poll")
check(find_tap(v404, "gone_btn") == nil, "old button tap zone removed after early poll")
check(v404.action_error == nil, "action error cleared after successful poll")
check(active_task_count() == 1, "exactly one poll timer after early poll")
check(ui_state.schedule_log[#ui_state.schedule_log].delay == 30, "normal poll interval restored")
p404:onCloseWidget()
check(active_task_count() == 0, "404 view close stops timer")
end

-- ---------------------------------------------------------------------------
-- show_layout: PC picks a layout; unknown/null/equal ignored.
-- ---------------------------------------------------------------------------
do
local function button_ids(list)
    local out = {}
    for i, b in ipairs(list or {}) do out[i] = b.id end
    return table.concat(out, ",")
end
local known = pure.normalize_state({ show_layout = "weather" }, NULL)
check(known.show_layout == "weather", "show_layout known key kept")
for _, bad in ipairs({ "", "Weather", "no_such", 42, "combined " }) do
    check(pure.normalize_state({ show_layout = bad }, NULL).show_layout == nil,
        "show_layout bad value dropped: " .. tostring(bad))
end
check(pure.normalize_state({ show_layout = NULL }, NULL).show_layout == nil,
    "show_layout null dropped")
check(pure.normalize_state({}, NULL).show_layout == nil, "show_layout absent dropped")

reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
local slp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
slp:showDeck()
local slv = slp.view
attach_config(slp, slv)
slv:onShow()
check(active_task_count() == 1, "show_layout view has one timer")
http_stub.PROXY = SAVED_PROXY
http_stub.mode = "success"
http_stub.response_code = 200
http_stub.response_body = '{"ok":true}'
local deck_new = { { id = "deck_new", label = "Deck mới", icon = "bell" } }
local clock_new = { { id = "clock_new", label = "Đồng hồ mới", icon = "sun" } }
rapidjson_stub.decoded = {
    time = "10:00", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 18, ram = 49, disk = 90,
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
    show_layout = "clock",
    layouts = { deck = deck_new, clock = clock_new },
}
-- Open the menu so the poll switch must close it.
check(find_tap(slv, "menu"):onTap() == true, "menu open before show_layout poll")
local sl_dialog = ui_state.shown_dialog
check(sl_dialog ~= nil and sl_dialog.closed == false, "menu dialog open before show_layout")
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local sl_schedules = #ui_state.schedule_log
local sl_writes = #settings_state.writes
slv:poll()
check(#http_stub.requests == 1, "show_layout poll GET once")
check(http_stub.requests[1].url == "http://192.168.1.10:8770/state?layout=deck",
    "show_layout poll asks for old layout")
check(slv.layout_key == "clock", "show_layout switches to requested layout")
check(settings_state.values["kindledeck_layout"] == "clock", "show_layout saves layout setting")
check(#settings_state.writes == sl_writes + 2, "show_layout writes sets and layout once each")
check(settings_state.writes[#settings_state.writes].key == "kindledeck_layout"
    and settings_state.writes[#settings_state.writes].value == "clock",
    "show_layout layout setting written last")
check(button_ids(slv.button_sets.deck) == "deck_new"
    and button_ids(slv.button_sets.clock) == "clock_new",
    "show_layout stores button sets from same answer")
check(button_ids(settings_state.values["kindledeck_button_sets"].deck) == "deck_new"
    and button_ids(settings_state.values["kindledeck_button_sets"].clock) == "clock_new",
    "show_layout saves button sets from same answer")
check(sl_dialog.closed == true and ui_state.shown_dialog == nil and slv.menu_dialog == nil,
    "show_layout switch closes open menu")
check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
    and ui_state.repaint_calls == 1, "show_layout does one rebuild even when old buttons changed")
check(find_entry(slv, function(item) return item.type == "button" and item.id == "clock_new" end) ~= nil,
    "show_layout paints new layout button set")
check(find_entry(slv, function(item) return item.type == "button" and item.id == "deck_new" end) == nil,
    "show_layout removes old layout buttons")
check(slv.state.time == "10:00", "show_layout applies new state")
check(#ui_state.schedule_log == sl_schedules + 1, "show_layout schedules one timer")
local sl_early = ui_state.schedule_log[#ui_state.schedule_log]
check(sl_early.fn == slv.poll_task and sl_early.delay == 1,
    "show_layout next poll is early")
check(active_task_count() == 1, "show_layout keeps one timer")
-- PC repeats the same show_layout: equal key does nothing and returns to 30 s.
rapidjson_stub.decoded = {
    time = "10:01", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = 18, ram = 49, disk = 90,
    media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
    show_layout = "clock",
    layouts = { deck = deck_new, clock = clock_new },
}
http_stub.requests = {}
ui_state.set_dirty_calls = {}
ui_state.repaint_calls = 0
local eq_writes = #settings_state.writes
local eq_schedules = #ui_state.schedule_log
slv:poll()
check(http_stub.requests[1].url == "http://192.168.1.10:8770/state?layout=clock",
    "equal show_layout poll asks for current layout")
check(slv.layout_key == "clock", "equal show_layout keeps layout")
check(#settings_state.writes == eq_writes, "equal show_layout writes nothing")
check(not (ui_state.set_dirty_calls[1] and ui_state.set_dirty_calls[1].mode == "full"),
    "equal show_layout does not rebuild")
check(ui_state.schedule_log[eq_schedules + 1].delay == 30,
    "equal show_layout returns to normal poll")
check(active_task_count() == 1, "equal show_layout keeps one timer")
-- Unknown and null show_layout are ignored.
for _, bad in ipairs({ "no_such_layout", rapidjson_stub.null }) do
    rapidjson_stub.decoded = {
        time = "10:02", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
        cpu = 18, ram = 49, disk = 90,
        media = { title = "Morning Loop", artist = "Demo Artist", playing = true },
        show_layout = bad,
        layouts = { deck = deck_new, clock = clock_new },
    }
    http_stub.requests = {}
    ui_state.set_dirty_calls = {}
    local bad_writes = #settings_state.writes
    local bad_schedules = #ui_state.schedule_log
    slv:poll()
    check(slv.layout_key == "clock", "bad show_layout keeps layout")
    check(#settings_state.writes == bad_writes, "bad show_layout writes nothing")
    check(not (ui_state.set_dirty_calls[1] and ui_state.set_dirty_calls[1].mode == "full"),
        "bad show_layout does not rebuild")
    check(ui_state.schedule_log[bad_schedules + 1].delay == 30,
        "bad show_layout keeps normal poll")
end
slp:onCloseWidget()
check(active_task_count() == 0, "show_layout view close stops timer")
end

-- ---------------------------------------------------------------------------
-- Agents layout: cards in both orientations, partial updates, no rebuild, taps.
-- ---------------------------------------------------------------------------
do
local function open_agents(landscape)
    reset_settings()
    reset_ui()
    reset_screen(0)
    settings_state.values["kindledeck_layout"] = "agents"
    settings_state.values["kindledeck_landscape"] = landscape == true
    local p = plugin:extend({ path = dir .. "no-such-plugin-dir" })
    p:showDeck()
    local v = p.view
    v.conn_text = "Đã kết nối"
    v.action_error = nil
    v:applyFooter()
    return p, v
end
local function card_entry(view, group, index)
    return find_entry(view, function(item)
        return item.type == "card" and item.group == group and item.index == index
    end)
end
local function agent_state(raw)
    return pure.normalize_state(raw, NULL)
end
local function sample_raw(date_short, title)
    return {
        time = "09:41", date = "Chủ Nhật, 27/12", date_short = date_short or "CN, 27/12",
        agents = {
            waiting = {
                count = 2,
                items = {
                    { id = "a_123", title = title or "Alpha beta gamma delta",
                        where = "webmail · Mac", icon = "claude", age = "4 phút" },
                    { id = "a_7", title = "One", icon = "no_such_icon" },
                },
            },
            working = {
                count = 1,
                items = {
                    { id = "a_9", title = "Build", where = "code · PC", icon = "terminal", age = "2 phút" },
                },
            },
            done = { count = 0, items = {} },
        },
    }
end

-- Drawing both orientations, empty cards, pressed inversion and widget freeing.
for _, landscape in ipairs({ true, false }) do
    local p, v = open_agents(landscape)
    v:applyState(agent_state(sample_raw()))
    local cards = 0
    for _, entry in ipairs(v.paint_items) do
        if entry.kind == "card" then cards = cards + 1 end
    end
    check(cards == (landscape and 9 or 6), "agents card count " .. tostring(landscape))
    local e1 = card_entry(v, "waiting", 1)
    check(e1 and e1.current_agent and e1.current_agent.id == "a_123", "first agent on first card")
    check(e1.item.w == (landscape and 244 or 270) and e1.item.h == (landscape and 132 or 160),
        "agent card geometry " .. tostring(landscape))
    check(e1.icon_widget and e1.icon_widget.width == 28 and e1.icon_widget.height == 28
        and e1.icon_widget.file:find("icons/claude.svg", 1, true) ~= nil, "agent card icon 28")
    check(e1.age_widget and e1.age_widget.text == "4 phút" and e1.age_widget.face == 16,
        "agent card age widget size 16")
    check(e1.title1_widget and e1.title1_widget.text == "Alpha beta"
        and e1.title1_widget.face == 19 and e1.title1_widget.max_width == e1.item.w - 24,
        "title first line wraps between words")
    check(e1.title2_widget and e1.title2_widget.text == "gamma delta"
        and e1.title2_widget.face == 19 and e1.title2_widget.max_width == e1.item.w - 24,
        "title second line bounded")
    check(e1.where_widget and e1.where_widget.text == "webmail · Mac"
        and e1.where_widget.face == 15 and e1.where_widget.max_width == e1.item.w - 24,
        "agent card where widget")

    local canvas = new_canvas()
    v:paintTo(canvas, 0, 0)
    local ix, iy = e1.item.x, e1.item.y
    check(find_op(canvas, function(op)
        return op.kind == "rect" and op.x == ix and op.y == iy
            and op.w == e1.item.w and op.h == e1.item.h and op.color == 255
    end) ~= nil, "card white fill")
    check(find_op(canvas, function(op)
        return op.kind == "border" and op.x == ix and op.y == iy
            and op.w == e1.item.w and op.h == e1.item.h and op.bw == 2 and op.color == 0
    end) ~= nil, "card 2px black border")
    check(find_op(canvas, function(op)
        return op.kind == "image" and op.widget == e1.icon_widget
            and op.x == ix + 12 and op.y == iy + 12
    end) ~= nil, "card icon at x+12 y+12")
    check(find_op(canvas, function(op)
        return op.kind == "text" and op.widget == e1.age_widget
            and op.x == ix + e1.item.w - 12 - e1.age_widget:getWidth()
            and op.y == iy + 34
    end) ~= nil, "card age right aligned baseline y+34")
    check(find_op(canvas, function(op)
        return op.kind == "text" and op.widget == e1.title1_widget
            and op.x == ix + 12 and op.y == iy + 68
    end) ~= nil, "title line 1 baseline y+68")
    check(find_op(canvas, function(op)
        return op.kind == "text" and op.widget == e1.title2_widget
            and op.x == ix + 12 and op.y == iy + 93
    end) ~= nil, "title line 2 baseline y+93")
    check(find_op(canvas, function(op)
        return op.kind == "text" and op.widget == e1.where_widget
            and op.x == ix + 12 and op.y == iy + e1.item.h - 13
    end) ~= nil, "where baseline y+h-13")

    local e2 = card_entry(v, "waiting", 2)
    check(e2.current_agent.id == "a_7" and e2.current_agent.icon == "robot"
        and e2.icon_widget.file:find("icons/robot.svg", 1, true) ~= nil,
        "unknown agent icon falls back to robot")
    check(e2.age_widget == nil and e2.where_widget == nil and e2.title2_widget == nil,
        "empty where/age draw no widgets")
    local empty_card
    if landscape then
        empty_card = card_entry(v, "waiting", 3)
    else
        empty_card = card_entry(v, "done", 1)
    end
    check(empty_card.current_agent == nil and empty_card.icon_widget == nil
        and empty_card.title1_widget == nil and empty_card.title2_widget == nil
        and empty_card.age_widget == nil and empty_card.where_widget == nil,
        "empty card has no widgets")
    local empty_canvas = new_canvas()
    v:paintTo(empty_canvas, 0, 0)
    check(find_op(empty_canvas, function(op)
        return op.kind == "border" and op.x == empty_card.item.x and op.y == empty_card.item.y
    end) == nil, "empty card draws nothing")

    e1.pressed = true
    local pressed_canvas = new_canvas()
    v:paintTo(pressed_canvas, 0, 0)
    check(find_op(pressed_canvas, function(op)
        return op.kind == "invert" and op.x == e1.item.x and op.y == e1.item.y
            and op.w == e1.item.w and op.h == e1.item.h
    end) ~= nil, "pressed card inverts")
    e1.pressed = false

    local widgets_before_close = all_widgets(v)
    check(#widgets_before_close > 0, "agents view has widgets")
    p:onCloseWidget()
    for i, widget in ipairs(widgets_before_close) do
        check(widget.freed == true, "agents card widget freed on close " .. i)
    end
end

-- Card partial region, two-line and single-word ellipsis, no rebuild.
do
    local p, v = open_agents(true)
    local s1 = agent_state(sample_raw())
    v:applyState(s1)
    v.conn_text = "Đã kết nối"
    v.action_error = nil
    v:applyFooter()
    check(v:applyState(s1) == nil, "identical agents state returns nil region")
    local e1 = card_entry(v, "waiting", 1)
    local e2 = card_entry(v, "waiting", 2)
    local e2_title = e2.title1_widget
    local e2_icon = e2.icon_widget
    local old_title1, old_title2, old_age, old_icon = e1.title1_widget, e1.title2_widget,
        e1.age_widget, e1.icon_widget
    local children_before = collect_children(v)
    local entries_before = {}
    for i, entry in ipairs(v.paint_items) do entries_before[i] = entry end
    local changed_raw = sample_raw("CN, 27/12", "Changed")
    local s2 = agent_state(changed_raw)
    local region = v:applyState(s2)
    check(rects_equal(region, pure.item_rect(e1.item)),
        "only changed card rectangle returned")
    check(old_title1.freed == true and old_title2.freed == true
        and old_age.freed == true and old_icon.freed == true,
        "changed card old widgets freed")
    check(e1.icon_widget ~= old_icon and e1.age_widget ~= old_age
        and e1.title1_widget ~= old_title1 and e1.title1_widget.text == "Changed"
        and e1.title2_widget == nil, "changed card rebuilt")
    check(e2.title1_widget == e2_title and e2.icon_widget == e2_icon
        and e2_title.freed == false, "unchanged card widgets kept")
    local children_after = collect_children(v)
    check(#children_after == #children_before, "card update does not rebuild children")
    for i, child in ipairs(children_before) do
        check(children_after[i] == child, "card update keeps tap zone " .. i)
    end
    for i, entry in ipairs(entries_before) do
        check(v.paint_items[i] == entry, "card update keeps paint entry " .. i)
    end

    local long_title = "Supercalifragilisticexpialidocious"
    local single = v:applyState(agent_state(sample_raw("CN, 27/12", long_title)))
    check(rects_equal(single, pure.item_rect(e1.item)), "single-word change region")
    check(e1.title1_widget.text == long_title
        and e1.title1_widget.max_width == e1.item.w - 24
        and e1.title2_widget == nil, "single word wider than line keeps normal ellipsis bound")

    local many_words = "Alpha beta gamma delta epsilon zeta"
    local wrapped = v:applyState(agent_state(sample_raw("CN, 27/12", many_words)))
    check(rects_equal(wrapped, pure.item_rect(e1.item)), "long title change region")
    check(e1.title1_widget.text == "Alpha beta"
        and e1.title2_widget and e1.title2_widget.text == "gamma delta epsilon zeta"
        and e1.title2_widget.max_width == e1.item.w - 24,
        "title limited to two lines and second line bounded")
    p:onCloseWidget()
end

-- Poll: unchanged agents repaint nothing; changed agents partial, no rebuild.
do
    local p, v = open_agents(true)
    attach_config(p, v)
    v:onShow()
    local base_raw = sample_raw("CN, 27/12")
    local base = agent_state(base_raw)
    v:applyState(base)
    v:applyFooter()
    local e1 = card_entry(v, "waiting", 1)
    local e2 = card_entry(v, "waiting", 2)
    local e2_title = e2.title1_widget
    http_stub.PROXY = SAVED_PROXY
    http_stub.mode = "success"
    http_stub.response_code = 200
    http_stub.response_body = '{"ok":true}'
    rapidjson_stub.decoded = sample_raw("CN, 27/12")
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    local partial_before = v.partial_count
    http_stub.requests = {}
    v:poll()
    check(#http_stub.requests == 1, "unchanged agents poll GET once")
    check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0,
        "unchanged agents answer repaints nothing")
    check(v.partial_count == partial_before, "unchanged agents keeps partial counter")

    rapidjson_stub.decoded = sample_raw("CN, 27/12", "Polled")
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    http_stub.requests = {}
    local children_before = collect_children(v)
    local entries_before = {}
    for i, entry in ipairs(v.paint_items) do entries_before[i] = entry end
    v:poll()
    check(#http_stub.requests == 1, "changed agents poll GET once")
    check(http_stub.requests[1].url == "http://192.168.1.10:8770/state?layout=agents",
        "agents poll asks current layout")
    check(#ui_state.set_dirty_calls == 1 and ui_state.repaint_calls == 1,
        "changed agents repaints once")
    check(ui_state.set_dirty_calls[1].mode == "partial", "changed agents uses partial refresh")
    check(rects_equal(ui_state.set_dirty_calls[1].region, pure.item_rect(e1.item)),
        "changed agents dirty region is changed card")
    check(v.partial_count == partial_before + 1, "agents partial counter increments")
    local children_after = collect_children(v)
    check(#children_after == #children_before, "agents change does not rebuild children")
    for i, child in ipairs(children_before) do
        check(children_after[i] == child, "agents change keeps tap zone " .. i)
    end
    for i, entry in ipairs(entries_before) do
        check(v.paint_items[i] == entry, "agents change keeps paint entry " .. i)
    end
    check(e1.title1_widget.text == "Polled" and e2.title1_widget == e2_title
        and e2_title.freed == false, "only the changed agent card updates")
    p:onCloseWidget()
end

-- Card taps: id read at tap time, empty card no-op, errors, busy, freeing.
do
    local p, v = open_agents(true)
    attach_config(p, v)
    local raw1 = {
        time = "09:41", date_short = "CN, 27/12",
        agents = {
            waiting = { count = 1, items = {
                { id = "a_1", title = "First", where = "webmail · Mac", icon = "claude", age = "1 phút" },
            } },
            working = { count = 1, items = {
                { id = "a_99", title = "Build", icon = "terminal", age = "3 phút" },
            } },
            done = { count = 0, items = {} },
        },
    }
    v:applyState(agent_state(raw1))
    local e1 = card_entry(v, "waiting", 1)
    local zone = e1.tap_widget
    check(zone ~= nil, "agent card has tap zone")
    http_stub.PROXY = SAVED_PROXY
    http_stub.mode = "success"
    http_stub.response_code = 200
    http_stub.response_body = '{"ok":true}'
    rapidjson_stub.decoded = { ok = true }
    http_stub.requests = {}
    local original_post = p.postAction
    local observed = {}
    p.postAction = function(self_plugin, id)
        observed[#observed + 1] = { id = id, pressed = e1.pressed }
        local pressed_canvas = new_canvas()
        v:paintTo(pressed_canvas, 0, 0)
        observed[#observed].inverted = find_op(pressed_canvas, function(op)
            return op.kind == "invert" and op.x == e1.item.x and op.y == e1.item.y
                and op.w == e1.item.w and op.h == e1.item.h
        end) ~= nil
        return original_post(self_plugin, id)
    end
    check(zone:onTap() == true, "card tap returns true")
    check(#http_stub.requests == 1, "card tap sends one POST")
    check(http_stub.requests[1].method == "POST"
        and http_stub.requests[1].url == "http://192.168.1.10:8770/action"
        and http_stub.requests[1].body == '{"id":"a_1"}', "card tap POST body")
    check(#observed == 1 and observed[1].id == "a_1" and observed[1].pressed == true
        and observed[1].inverted == true, "card inverts while pressed")
    check(e1.pressed == false and v.action_error == nil, "card pressed cleared after POST")

    local raw2 = {
        time = "09:41", date_short = "CN, 27/12",
        agents = {
            waiting = { count = 1, items = {
                { id = "a_2", title = "Second", where = "webmail · Mac", icon = "claude", age = "2 phút" },
            } },
            working = { count = 1, items = {
                { id = "a_99", title = "Build", icon = "terminal", age = "3 phút" },
            } },
            done = { count = 0, items = {} },
        },
    }
    v:applyState(agent_state(raw2))
    check(card_entry(v, "waiting", 1).tap_widget == zone, "card tap zone survives update")
    http_stub.requests = {}
    observed = {}
    check(zone:onTap() == true, "card tap after update returns true")
    check(#http_stub.requests == 1 and http_stub.requests[1].body == '{"id":"a_2"}',
        "card tap reads id at tap time")
    check(#observed == 1 and observed[1].id == "a_2", "observed updated agent id")

    -- Empty card does nothing.
    local empty_entry = card_entry(v, "waiting", 2)
    check(empty_entry.current_agent == nil, "second waiting card is empty")
    http_stub.requests = {}
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    local empty_partial = v.partial_count
    check(empty_entry.tap_widget:onTap() == true, "empty card tap returns true")
    check(#http_stub.requests == 0, "empty card sends no POST")
    check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0
        and v.partial_count == empty_partial, "empty card tap does nothing")
    check(empty_entry.pressed == false, "empty card stays unpressed")

    -- Removing the agent makes the same card empty and its widgets freed.
    local old_card_widgets = { e1.icon_widget, e1.age_widget, e1.title1_widget, e1.where_widget }
    local raw3 = {
        time = "09:41", date_short = "CN, 27/12",
        agents = {
            waiting = { count = 0, items = {} },
            working = { count = 1, items = {
                { id = "a_99", title = "Build", icon = "terminal", age = "3 phút" },
            } },
            done = { count = 0, items = {} },
        },
    }
    v:applyState(agent_state(raw3))
    check(e1.current_agent == nil and e1.title1_widget == nil and e1.icon_widget == nil,
        "removed agent clears card widgets")
    for i, widget in ipairs(old_card_widgets) do
        check(widget.freed == true, "removed card widget freed " .. i)
    end
    http_stub.requests = {}
    check(zone:onTap() == true, "tap on card emptied by update returns true")
    check(#http_stub.requests == 0, "card emptied by update sends no POST")

    -- Error path matches buttons; busy guard sends nothing.
    v:applyState(agent_state(raw2))
    http_stub.mode = "error"
    http_stub.requests = {}
    check(card_entry(v, "waiting", 1).tap_widget:onTap() == true, "failing card tap returns true")
    check(#http_stub.requests == 1, "failing card tap sends one POST")
    check(v.action_error == "Không kết nối được" and v.conn_text == "Mất kết nối",
        "card tap error handled as button")
    http_stub.mode = "success"
    rapidjson_stub.decoded = { ok = true }
    http_stub.requests = {}
    v.busy = true
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    check(card_entry(v, "waiting", 1).tap_widget:onTap() == true, "busy card tap swallowed")
    check(#http_stub.requests == 0, "busy card sends no POST")
    check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0,
        "busy card does not repaint")
    v.busy = false
    p.postAction = original_post
    p:onCloseWidget()
end

-- 0-slot agents button sets: server/cache lists stay empty and never rebuild.
do
    reset_settings()
    reset_ui()
    reset_screen(0)
    settings_state.values["kindledeck_layout"] = "agents"
    settings_state.values["kindledeck_button_sets"] = {
        agents = { { id = "ignored_btn", label = "Không dùng", icon = "bell" } },
        deck = { { id = "deck_btn", label = "Deck", icon = "bell" } },
    }
    local p = plugin:extend({ path = dir .. "no-such-plugin-dir" })
    p:showDeck()
    local v = p.view
    check(type(v.button_sets.agents) == "table" and #v.button_sets.agents == 0,
        "agents cache list cleaned to empty on open")
    local deck_buttons = 0
    for _, entry in ipairs(v.paint_items or {}) do
        if entry.kind == "button" and entry.item.id == "ignored_btn" then
            deck_buttons = deck_buttons + 1
        end
    end
    check(deck_buttons == 0, "agents paints no configured buttons")
    local rotate_zone = find_tap(v, "rotate")
    local close_zone = find_tap(v, "close")
    check(rotate_zone ~= nil and close_zone ~= nil, "agents keeps corner controls")
    attach_config(p, v)
    v:onShow()
    local base = agent_state(sample_raw())
    v:applyState(base)
    v:applyFooter()
    http_stub.PROXY = SAVED_PROXY
    http_stub.mode = "success"
    http_stub.response_code = 200
    http_stub.response_body = '{"ok":true}'
    rapidjson_stub.decoded = {
        time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
        agents = sample_raw().agents,
        layouts = {
            agents = { { id = "server_btn", label = "Không dùng", icon = "bell" } },
            deck = { { id = "deck_btn", label = "Deck", icon = "bell" } },
        },
    }
    http_stub.requests = {}
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    local children_before = collect_children(v)
    v:poll()
    check(#http_stub.requests == 1, "agents list poll GET once")
    check(#ui_state.set_dirty_calls == 0 and ui_state.repaint_calls == 0,
        "agents button list change cleans to empty and repaints nothing")
    check(type(v.button_sets.agents) == "table" and #v.button_sets.agents == 0,
        "agents server list stored empty")
    local children_after = collect_children(v)
    check(#children_after == #children_before, "agents 0-slot list does not rebuild")
    for i, child in ipairs(children_before) do
        check(children_after[i] == child, "agents 0-slot keeps child " .. i)
    end
    p:onCloseWidget()
end

-- Menu with seven layouts including Bảng agent.
do
    reset_settings()
    reset_ui()
    reset_screen(0)
    settings_state.values["kindledeck_layout"] = "music"
    local mp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
    mp:showDeck()
    local mv = mp.view
    attach_config(mp, mv)
    mv:onShow()
    check(#Layouts.order == 7, "seven layouts in order")
    check(Layouts.order[7] == "agents" and Layouts.names.agents == "Bảng agent",
        "agents is the seventh layout")
    check(find_tap(mv, "menu"):onTap() == true, "menu opens on agents test")
    local dialog = ui_state.shown_dialog
    check(dialog ~= nil and #dialog.buttons == #Layouts.order + 1,
        "menu has seven layout rows plus action row")
    local agents_callback = nil
    for i, key in ipairs(Layouts.order) do
        if key == "agents" then
            check(dialog.buttons[i][1].text == "Bảng agent", "agents row label")
            agents_callback = dialog.buttons[i][1].callback
        end
    end
    check(agents_callback ~= nil, "agents menu callback exists")
    ui_state.set_dirty_calls = {}
    ui_state.repaint_calls = 0
    agents_callback()
    check(mv.layout_key == "agents" and settings_state.values["kindledeck_layout"] == "agents",
        "menu switches to agents and saves")
    check(#ui_state.set_dirty_calls == 1 and ui_state.set_dirty_calls[1].mode == "full"
        and ui_state.repaint_calls == 1, "menu switch to agents full refresh once")
    check(card_entry(mv, "waiting", 1) ~= nil, "agents layout cards painted after menu switch")
    check(#(mv.button_sets.agents or Layouts.default_set("agents")) == 0,
        "agents layout has an empty button set")
    mp:onCloseWidget()
end

end


-- ---------------------------------------------------------------------------
-- Home return in the deck: layouts, close control, menu and on_home callback.
-- ---------------------------------------------------------------------------
do
local function home_rect(item)
    return { x = item.x, y = item.y, w = item.w, h = item.h }
end

-- Every layout in both orientations: exactly one close control with home/Tablet,
-- inside the screen and not covering the menu tap area.
for _, key in ipairs(Layouts.order) do
    for _, dims in ipairs({ { 800, 600 }, { 600, 800 } }) do
        local width, height = dims[1], dims[2]
        local items = Layouts.build(key, width, height, nil, { on_home = function() end })
        local closes, menu_tap, time_text, date_text = {}, nil, nil, nil
        for _, item in ipairs(items) do
            if item.type == "button" and item.id == "close" then
                closes[#closes + 1] = item
            end
            if item.type == "tap" and item.id == "menu" then menu_tap = item end
            if item.type == "text" and item.key == "time" then time_text = item end
            if item.type == "text" and item.key == "date_short" then date_text = item end
            if item.type == "button" then
                check(item.id ~= "close" or (item.icon == "home" and item.label == "Tablet"),
                    "home close looks like home " .. key)
                check(not (item.icon == "close"), "no close icon with home " .. key)
                check(not (item.label == "Thoát"), "no Thoát label with home " .. key)
            end
        end
        check(#closes == 1, "exactly one close control with home " .. key .. " " .. width)
        local close = closes[1]
        check(close.icon == "home" and close.label == "Tablet" and close.id == "close",
            "close control home and Tablet " .. key .. " " .. width)
        check(rect_inside(close, width, height), "close inside screen with home " .. key .. " " .. width)
        check(menu_tap ~= nil, "menu tap exists with home " .. key)
        check(not rects_overlap(close, menu_tap),
            "close does not overlap menu tap with home " .. key .. " " .. width)
        for _, item in ipairs(items) do
            if item.type == "button" then
                check(rect_inside(item, width, height), "button inside screen with home " .. key)
            end
        end
        if key == "deck" then
            check(close.h >= 48, "deck home button at least 48 high " .. width)
            check(close.radius ~= nil and close.radius > 0, "deck home button rounded " .. width)
            check(menu_tap.y + menu_tap.h <= close.y,
                "deck menu tap ends above home button " .. width)
            check(time_text and time_text.y == 24 + 66, "deck time moved up " .. width)
            check(date_text and date_text.y == 24 + 96, "deck date moved up " .. width)
        end
    end
end
-- Without home the deck layout stays as before: no close control at all.
for _, dims in ipairs({ { 800, 600 }, { 600, 800 } }) do
    local count = 0
    for _, item in ipairs(Layouts.build("deck", dims[1], dims[2])) do
        if item.type == "button" and item.id == "close" then count = count + 1 end
    end
    check(count == 0, "deck without home keeps no close control " .. dims[1])
end

-- Closing with home: rotation restored, no full refresh, on_home once via nextTick.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "deck"
settings_state.values["kindledeck_landscape"] = true
local hp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
local home_calls = 0
hp:showDeck({ on_home = function() home_calls = home_calls + 1 end })
local hv = hp.view
check(hv ~= nil and screen_state.rotation_mode == 3, "home view opens landscape")
check(hv.layout_key == "deck", "home view uses deck layout")
local home_entry = find_entry(hv, function(item) return item.type == "button" and item.id == "close" end)
check(home_entry ~= nil and home_entry.item.icon == "home" and home_entry.item.label == "Tablet",
    "home view paints home close control")
clear_log()
ui_state.close_refreshes = {}
check(find_tap(hv, "close"):onTap() == true, "home close tap returns true")
check(hv.closed == true and hp.view == nil, "home close closes view")
check(screen_state.rotation_mode == 0, "home close restores rotation")
check(#ui_state.close_refreshes == 1 and ui_state.close_refreshes[1] == false,
    "home close closes without full refresh")
check(event_index("rotate:0") and event_index("close_repaint")
    and event_index("rotate:0") < event_index("close_repaint"),
    "home close restores rotation before close")
check(home_calls == 0, "home callback waits for nextTick")
check(#ui_state.next_tick_tasks == 1, "home close schedules one nextTick")
local task = ui_state.next_tick_tasks[1]
task.action(unpack(task.args))
check(home_calls == 1, "home callback called once")
hv:requestClose()
check(home_calls == 1 and #ui_state.next_tick_tasks == 1, "home callback not called twice")

-- Menu dialog with home: exit reads Về Kindle Tablet and closes with on_home.
reset_settings()
reset_ui()
reset_screen(0)
settings_state.values["kindledeck_layout"] = "music"
local mp = plugin:extend({ path = dir .. "no-such-plugin-dir" })
local menu_home_calls = 0
mp:showDeck({ on_home = function() menu_home_calls = menu_home_calls + 1 end })
local mv = mp.view
attach_config(mp, mv)
mv:onShow()
check(find_tap(mv, "menu"):onTap() == true, "home view menu opens")
local dlg = ui_state.shown_dialog
check(dlg ~= nil, "home menu dialog shown")
local last = dlg.buttons[#dlg.buttons]
check(#last == 2 and last[1].text == "Xoay", "home menu keeps Xoay")
check(last[2].text == "Về Kindle Tablet", "home menu exit label")
ui_state.close_refreshes = {}
last[2].callback()
check(dlg.closed == true and mv.closed == true and mp.view == nil, "home menu exit closes deck")
check(screen_state.rotation_mode == 0, "home menu exit restores rotation")
check(#ui_state.close_refreshes >= 1
    and ui_state.close_refreshes[#ui_state.close_refreshes] == false,
    "home menu exit closes without full refresh")
check(menu_home_calls == 0, "home menu callback waits for nextTick")
check(#ui_state.next_tick_tasks == 1, "home menu schedules one nextTick")
task = ui_state.next_tick_tasks[1]
task.action(unpack(task.args))
check(menu_home_calls == 1, "home menu callback called once")

-- KOReader closing the view (exit, plugin close) never calls on_home.
reset_settings()
reset_ui()
reset_screen(2)
local ep = plugin:extend({ path = dir .. "no-such-plugin-dir" })
local exit_calls = 0
ep:showDeck({ on_home = function() exit_calls = exit_calls + 1 end })
local ev = ep.view
ui_state.close_refreshes = {}
ep:onCloseWidget()
check(ev.closed == true and ep.view == nil, "plugin close closes home view")
check(screen_state.rotation_mode == 2, "plugin close restores rotation with home")
check(#ui_state.next_tick_tasks == 0, "plugin close schedules no home callback")
check(exit_calls == 0, "plugin close never calls on_home")
check(#ui_state.close_refreshes == 1 and ui_state.close_refreshes[1] == "full",
    "plugin close keeps its full refresh")

-- No on_home: old menu label and full close refresh, no nextTick.
reset_settings()
reset_ui()
reset_screen(0)
local op = plugin:extend({ path = dir .. "no-such-plugin-dir" })
op:showDeck()
local ov = op.view
check(find_tap(ov, "menu"):onTap() == true, "plain menu opens")
local plain_dlg = ui_state.shown_dialog
check(plain_dlg.buttons[#plain_dlg.buttons][2].text == "Thoát", "plain menu keeps Thoát")
plain_dlg.buttons[#plain_dlg.buttons][2].callback()
check(ov.closed == true, "plain close closes view")
check(#ui_state.close_refreshes >= 1
    and ui_state.close_refreshes[#ui_state.close_refreshes] == "full",
    "plain close keeps full refresh")
check(#ui_state.next_tick_tasks == 0, "plain close schedules no nextTick")
end

print("kindledeck logic: all tests passed")
