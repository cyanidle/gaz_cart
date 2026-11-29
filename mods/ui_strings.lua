-- The GUI chrome strings, read from qml/Tr/Tr.qml — the one table the desktop
-- windows and the shared browser page use. The QML file keeps its entries
-- line-oriented (`key: "text",`) precisely so they can be parsed outside QML
-- (tests/i18n.lua proves ru/en parity the same way); reading it here keeps the
-- browser page free of a second table.

local M = {}

---@param text string contents of Tr.qml
---@param lang string "ru" or "en"
---@return table<string, string>
local function table_of(text, lang)
    local entries = {}
    local collecting = false
    for line in text:gmatch("[^\n]+") do
        if not collecting and line:match("^%s*" .. lang .. ": {%s*$") then
            collecting = true
        elseif collecting then
            local key, value = line:match('^%s*([%w_]+):%s*"(.-)",%s*$')
            if key then
                entries[key] = value
            elseif line:match("^%s*},%s*$") then
                break
            end
        end
    end
    return entries
end

---Load both language tables.
---@param path string path to qml/Tr/Tr.qml
---@return table {ru = {...}, en = {...}}
function M.load(path)
    local file, err = io.open(path, "r")
    assert(file, ("cannot read %s: %s"):format(path, tostring(err)))
    local text = file:read("a")
    file:close()
    local tables = { ru = table_of(text, "ru"), en = table_of(text, "en") }
    local ru, en = 0, 0
    for _ in pairs(tables.ru) do ru = ru + 1 end
    for _ in pairs(tables.en) do en = en + 1 end
    assert(ru > 40 and ru == en,
        ("%s parsed %d Russian and %d English strings"):format(path, ru, en))
    return tables
end

return M
