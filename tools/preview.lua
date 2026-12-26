-- Paints the real plugin code to a PNG on the PC, with real fonts and icons.
-- Usage: luajit tools/preview.lua <layout key> <landscape|portrait> <out.png> [stress]
local layout_key, orientation, out, stress = arg[1], arg[2], arg[3], arg[4] == "stress"
local root = arg[0]:match("^(.*)/tools/") or "."
local plugin_dir = root .. "/kindledeck.koplugin"
local render = "python3 '" .. root .. "/tools/render.py' "
package.path = plugin_dir .. "/?.lua;" .. package.path

local rotation, commands, shown = 0, {}, nil
local function emit(...) commands[#commands + 1] = table.concat({ ... }, "\t") end
local function int(n) return math.floor(n + 0.5) end
local function noop() end

local function class()
    local c = {}
    c.__index = c
    function c:extend(o)
        o = setmetatable(o or {}, self)
        self.__index = self
        return o
    end
    function c:new(o)
        o = self.extend(self, o)
        if o.init then o:init() end
        return o
    end
    return c
end
local function stub(name, value) package.preload[name] = function() return value end end
local anything = setmetatable({}, { __index = function() return noop end })

stub("device", {
    screen = {
        DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
        getWidth = function() return rotation % 2 == 1 and 800 or 600 end,
        getHeight = function() return rotation % 2 == 1 and 600 or 800 end,
        getRotationMode = function() return rotation end,
        setRotationMode = function(_, mode) rotation = mode end,
    },
    isKindle = function() return false end,
})
stub("ui/uimanager", setmetatable({ show = function(_, view) shown = shown or view end },
    { __index = function() return noop end }))
for _, name in ipairs{ "ui/widget/container/widgetcontainer", "ui/widget/container/inputcontainer",
    "ui/geometry", "ui/gesturerange", "ui/widget/buttondialog" } do stub(name, class()) end
stub("ui/font", { getFace = function(_, _, size) return size end })
stub("ffi/blitbuffer", { COLOR_BLACK = 0, COLOR_WHITE = 255 })
for _, name in ipairs{ "socket.http", "ltn12", "socket", "socketutil", "rapidjson" } do stub(name, anything) end
local function log(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
    io.stderr:write("LOG ", table.concat(t, " "), "\n")
end
stub("logger", { err = log, warn = log, dbg = noop, info = noop })

local Text = class()
function Text:measure()
    if self.measured ~= self.text then
        local quoted = "'" .. self.text:gsub("'", "'\\''") .. "'"
        local pipe = io.popen(render .. ("measure %d %d "):format(self.face, self.max_width or 0) .. quoted)
        self.width, self.drawn = tonumber(pipe:read("*l")), pipe:read("*l")
        pipe:close()
        self.measured = self.text
    end
end
function Text:setText(text) self.text = text end
function Text:getWidth() self:measure() return self.width end
function Text:getBaseline() return 0 end
function Text:free() end
function Text:paintTo(_, x, y)
    self:measure()
    emit("T", int(x), int(y), self.face, self.drawn, self.fgcolor or 0)
end
stub("ui/widget/textwidget", Text)

local Image = class()
function Image:free() end
function Image:paintTo(_, x, y) emit("I", self.file, int(x), int(y), int(self.width), int(self.height)) end
stub("ui/widget/imagewidget", Image)

G_reader_settings = {
    readSetting = function(_, key)
        if key == "kindledeck_layout" then return layout_key end
        if key == "kindledeck_landscape" then return orientation == "landscape" end
        if key == "kindledeck_button_sets" and stress then
            local list = {}
            for i, icon in ipairs{ "video", "code", "mail", "folder", "chat", "headphones", "star", "bolt" } do
                list[i] = { id = "c_" .. i, icon = icon, label = i % 2 == 0 and "Tên nút rất dài để thử cắt chữ" or "YouTube" }
            end
            return { [layout_key] = list }
        end
    end,
    saveSetting = noop,
}

local canvas = {}
function canvas:paintRect(x, y, w, h, c) emit("R", int(x), int(y), int(w), int(h), c, 0) end
function canvas:paintRoundedRect(x, y, w, h, c, r) emit("R", int(x), int(y), int(w), int(h), c, r or 0) end
function canvas:paintBorder(x, y, w, h, bw, c, r) emit("B", int(x), int(y), int(w), int(h), bw, r or 0, c or 0) end
function canvas:invertRect(x, y, w, h) emit("N", int(x), int(y), int(w), int(h)) end

local Deck = dofile(plugin_dir .. "/main.lua")
Deck:new{ path = plugin_dir }:showDeck()
shown:applyState(Deck.pure.normalize_state{
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    cpu = stress and 100 or 18, ram = stress and 100 or 49, disk = stress and 100 or 90,
    weather = stress and "-10 °C · Mưa rào to" or "11 °C · Trời quang",
    weather_detail = {
        temp = stress and -10 or 11, text = stress and "Mưa rào to" or "Trời quang", icon = "moon",
        days = {
            { day = "T2", icon = "sun", max = stress and -10 or 19, min = stress and -12 or 8 },
            { day = "T3", icon = "cloud", max = 23, min = 10 },
            { day = "T4", icon = "rain", max = 26, min = 16 },
        },
    },
    media = stress and { title = "Một tên bài hát rất dài để thử việc cắt chữ", artist = "Nghệ sĩ có tên dài", playing = false }
        or { title = "Morning Loop", artist = "Demo Artist", playing = true },
    agents = dofile(root .. "/tools/sample_agents.lua"),
})
shown.conn_text = "Đã kết nối"
shown:applyFooter()
shown:paintTo(canvas, 0, 0)
local list = os.tmpname()
local file = io.open(list, "w")
file:write(table.concat(commands, "\n"), "\n")
file:close()
local status = os.execute(render .. ("draw '%s' %d %d '%s'"):format(list, shown.width, shown.height, out))
os.remove(list)
os.exit((status == 0 or status == true) and 0 or 1)
