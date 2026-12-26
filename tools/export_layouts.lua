-- Writes host/layouts.json for the button editor: the landscape geometry of every layout with
-- sample values. In place of real buttons it holds slot numbers. Run it after a layout change:
-- luajit tools/export_layouts.lua > host/layouts.json
local root = arg[0]:match("^(.*)/tools/") or "."
package.path = root .. "/kindledeck.koplugin/?.lua;" .. package.path
local Layouts = require("kindledeck_layouts")

local TEXT = {
    time = "09:41", date = "Chủ Nhật, 27/12", date_short = "CN, 27/12",
    weather = "11 °C · Trời quang", temp = "11°", weather_text = "Trời quang",
    date_weather = "CN, 27/12 · 11 °C · Trời quang", status = "Đã kết nối",
    cpu = "18%", ram = "49%", disk = "90%",
    cpu_line = "CPU 18%", ram_line = "RAM 49%", disk_line = "Đĩa 90%",
    media_label = "ĐANG PHÁT", media_title = "Morning Loop", media_artist = "Demo Artist",
    media_line = "Morning Loop · Demo Artist",
    day1 = "T2", day2 = "T3", day3 = "T4", day1_max = "19°", day2_max = "23°", day3_max = "26°",
    day1_min = "8°", day2_min = "10°", day3_min = "16°",
    agents_note = "CN, 27/12", waiting_count = "1", working_count = "2", done_count = "5",
    waiting_empty = "", working_empty = "", done_empty = "",
}
local AGENTS = dofile(root .. "/tools/sample_agents.lua")
local ICON = { weather = "moon", day1 = "sun", day2 = "cloud", day3 = "rain" }

local function json(value)
    if type(value) ~= "table" then
        return type(value) == "string" and '"' .. value:gsub('[\\"]', "\\%0") .. '"' or tostring(value)
    end
    local parts = {}
    if value[1] ~= nil or next(value) == nil then
        for i, item in ipairs(value) do parts[i] = json(item) end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    for key in pairs(value) do parts[#parts + 1] = key end
    table.sort(parts)
    for i, key in ipairs(parts) do parts[i] = '"' .. key .. '":' .. json(value[key]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local lines = {}
for i, key in ipairs(Layouts.order) do
    local slots, defaults, items = {}, {}, {}
    for n, button in ipairs(Layouts.default_set(key)) do
        slots[n] = { id = n, icon = "slot", label = "slot" }
        defaults[n] = button.id
    end
    for _, item in ipairs((Layouts.build(key, 800, 600, slots))) do
        if item.type == "text" then item.text = item.text or assert(TEXT[item.key], item.key) end
        if item.type == "icon" then item.name = item.name or assert(ICON[item.key], item.key) end
        if item.type == "bar" then item.percent = tonumber((TEXT[item.key]:gsub("%%", ""))) end
        if item.type == "card" then item.agent = AGENTS[item.group].items[item.index] end
        if type(item.id) == "number" then item.slot, item.id = item.id, nil end
        if item.type ~= "tap" and (item.type ~= "card" or item.agent) then items[#items + 1] = item end
    end
    lines[i] = json{ key = key, name = Layouts.names[key], slots = #defaults, defaults = defaults, items = items }
end
print("[\n" .. table.concat(lines, ",\n") .. "\n]")
