-- Self-checking test of the GUI localization:
--   1. qml/Tr/Tr.qml carries the same keys in Russian and English, all non-empty,
--      and no Russian entry is a leftover copy of the English one;
--   2. every Tr.t("key") / Tr.tf("key", …) the QML asks for exists;
--   3. every key in the table is actually used by a window (no dead text);
--   4. every key mods/i18n.lua carries for the Lua side has both languages.
--   build/bin/radapter tests/i18n.lua
-- Exit status 0 on success; a failed assertion aborts with the reason.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local REPO = SCRIPT_DIR .. "/.."
local i18n = require "mods.i18n"

-- texts that are identical in both languages on purpose (placeholders and the
-- language codes themselves)
local SAME_IN_BOTH = { help_title = true, lang_en = true }

local function read(path)
    local file, err = io.open(path, "r")
    assert(file, ("cannot read %s: %s"):format(path, tostring(err)))
    local text = file:read("a")
    file:close()
    return text
end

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

local tr_text = read(REPO .. "/qml/Tr/Tr.qml")
local ru = table_of(tr_text, "ru")
local en = table_of(tr_text, "en")

local ru_count, en_count = 0, 0
for _ in pairs(ru) do ru_count = ru_count + 1 end
for _ in pairs(en) do en_count = en_count + 1 end
assert(ru_count > 80, ("qml/Tr/Tr.qml parsed only %d Russian entries"):format(ru_count))
assert(ru_count == en_count,
    ("qml/Tr/Tr.qml has %d Russian and %d English entries"):format(ru_count, en_count))

for key, value in pairs(ru) do
    assert(value ~= "", ("qml/Tr/Tr.qml: '%s' has an empty Russian text"):format(key))
    local english = en[key]
    assert(english, ("qml/Tr/Tr.qml: '%s' exists in Russian but not in English"):format(key))
    assert(english ~= "", ("qml/Tr/Tr.qml: '%s' has an empty English text"):format(key))
    if value == english and not SAME_IN_BOTH[key] then
        error(("qml/Tr/Tr.qml: '%s' is identical in both languages (%s)"):format(key, value))
    end
    if key:match("^source_") == nil and not SAME_IN_BOTH[key] then
        assert(value:find("[%a\128-\255]"), ("'%s' has no text"):format(key))
    end
end
for key in pairs(en) do
    assert(ru[key], ("qml/Tr/Tr.qml: '%s' exists in English but not in Russian"):format(key))
end

-- every window's texts are in the table, and every used key exists
local qml_files = {
    "qml/LangSwitch.qml", "qml/ParamHelp.qml", "qml/Tuner.qml", "qml/TunerWindow.qml",
    "qml/Diag.qml", "qml/DiagWindow.qml",
    "qml/NavView.qml", "qml/NavWindow.qml", "qml/TeleopView.qml", "qml/TeleopWindow.qml",
}

local usage = {}
local requested = 0
for _, name in ipairs(qml_files) do
    local text = read(REPO .. "/" .. name)
    for key in text:gmatch('Tr%.t%("([%w_]+)"') do
        requested = requested + 1
        assert(ru[key], ("%s asks for Tr.t(\"%s\") but qml/Tr/Tr.qml has no such key")
            :format(name, key))
        usage[key] = true
    end
    for key in text:gmatch('Tr%.tf%("([%w_]+)"') do
        requested = requested + 1
        assert(ru[key], ("%s asks for Tr.tf(\"%s\") but qml/Tr/Tr.qml has no such key")
            :format(name, key))
        usage[key] = true
    end
    -- keys that reach t()/tf() through an expression still appear as literals
    for key in text:gmatch('"([%w_]+)"') do
        if ru[key] then usage[key] = true end
    end
end
assert(requested > 60, ("only %d Tr.t()/Tr.tf() call sites found"):format(requested))

for key in pairs(ru) do
    -- source_* names are looked up dynamically (Tr.sourceName("nav")), so they
    -- have no literal call site to find
    if not usage[key] and not SAME_IN_BOTH[key] and not key:match("^source_") then
        error(("qml/Tr/Tr.qml: '%s' is used by no window"):format(key))
    end
end

-- the web UI: the browser tuner's chrome strings live in web/src/TrTable.qml
-- as plain JS objects (one per language) pushed into the page's l10n store,
-- and reach the page either through qsTr(key) bindings or the table's own
-- t()/tf() calls from handlers and canvas redraws
local web_text = read(REPO .. "/web/src/TrTable.qml")
local function web_table_of(text, lang)
    local entries = {}
    local collecting = false
    for line in text:gmatch("[^\n]+") do
        if not collecting and line:match("^%s*this%." .. lang .. " = {%s*$") then
            collecting = true
        elseif collecting then
            local key, value = line:match('^%s*([%w_]+):%s*"(.-)",%s*$')
            if key then
                entries[key] = value
            elseif line:match("^%s*}%s*$") then
                break
            end
        end
    end
    return entries
end
local web_ru = web_table_of(web_text, "ru")
local web_en = web_table_of(web_text, "en")
local web_count = 0
for _ in pairs(web_ru) do web_count = web_count + 1 end
assert(web_count > 40,
    ("web/src/TrTable.qml parsed only %d Russian entries"):format(web_count))
local web_en_count = 0
for _ in pairs(web_en) do web_en_count = web_en_count + 1 end
assert(web_count == web_en_count,
    ("web/src/TrTable.qml has %d Russian and %d English entries")
        :format(web_count, web_en_count))
for key, value in pairs(web_ru) do
    assert(value ~= "", ("web/src/TrTable.qml: '%s' has an empty Russian text"):format(key))
    local english = web_en[key]
    assert(english, ("web/src/TrTable.qml: '%s' exists in Russian but not in English"):format(key))
    assert(english ~= "", ("web/src/TrTable.qml: '%s' has an empty English text"):format(key))
    if value == english and not SAME_IN_BOTH[key] then
        error(("web/src/TrTable.qml: '%s' is identical in both languages (%s)")
            :format(key, value))
    end
    if not SAME_IN_BOTH[key] then
        assert(value:find("[%a\128-\255]"), ("web '%s' has no text"):format(key))
    end
end
for key in pairs(web_en) do
    assert(web_ru[key], ("web/src/TrTable.qml: '%s' exists in English but not in Russian"):format(key))
end

local web_files = {
    "web/src/app.qml", "web/src/TunerPanel.qml", "web/src/ParamRow.qml",
    "web/src/ParamHelp.qml", "web/src/DiagPanel.qml", "web/src/Slider.qml",
    "web/src/NumField.qml", "web/src/Chart.qml",
    "web/src/TeleopPanel.qml", "web/src/NavPanel.qml",
}
local web_usage = {}
local web_requested = 0
for _, name in ipairs(web_files) do
    local text = read(REPO .. "/" .. name)
    -- the key must end its argument: 'qsTr("source_" + name)' builds the key
    -- at runtime, so its literal prefix is not a request for that key
    local patterns = { 'qsTr%("([%w_]+)"[,%)]', 'tr%.tf%("([%w_]+)"[,%)]', 'tr%.t%("([%w_]+)"[,%)]' }
    for _, pattern in ipairs(patterns) do
        for key in text:gmatch(pattern) do
            web_requested = web_requested + 1
            assert(web_ru[key],
                ("%s asks for '%s' but web/src/TrTable.qml has no such key")
                    :format(name, key))
            web_usage[key] = true
        end
    end
    -- sketch kinds and other literals that ride expressions
    for key in text:gmatch('"([%w_]+)"') do
        if web_ru[key] then web_usage[key] = true end
    end
end
assert(web_requested > 40, ("only %d web translation call sites found"):format(web_requested))
for key in pairs(web_ru) do
    -- source_* names ride qsTr("source_" + name), a lookup with no literal
    -- call site to find — the same exemption the desktop table gets
    if not web_usage[key] and not SAME_IN_BOTH[key] and not key:match("^source_") then
        error(("web/src/TrTable.qml: '%s' is used by no web component"):format(key))
    end
end

-- the Lua side: every text the module carries has both languages (the list comes
-- from the module itself, so a new key without a Russian entry cannot slip past)
local lua_texts = 0
local lua_keys = i18n.keys()
assert(#lua_keys > 30, ("mods/i18n.lua carries only %d texts"):format(#lua_keys))
for _, lang in ipairs(i18n.langs) do
    i18n.set(lang)
    for _, key in ipairs(lua_keys) do
        assert(#i18n.text(key) > 1, ("mods/i18n.lua: '%s' has no %s text"):format(key, lang))
        lua_texts = lua_texts + 1
    end
end
i18n.set("ru")

-- a language throw is a UI choice, not a command: it must get through even when
-- the tuner's link never came up, or the window would stay half translated
local Tuner = require "mods.tuner"
local pushed = {}
local inert = setmetatable({
    inert = true, port = "/dev/ttyNOPE", transport = "serial",
    params = {}, by_id = {},
    view = setmetatable({}, { __call = function(_, msg) pushed[#pushed + 1] = msg end }),
}, Tuner)
assert(inert:_on_view({ lang = "en" }) == nil,
    "the tuner let the language throw fall through the inert guard")
assert(i18n.lang == "en", "the tuner ignored a language throw while inert")
for _, msg in ipairs(pushed) do
    assert(msg.status == nil, "an inert tuner answered a language throw with a status line")
    assert(msg.lang == "en", "the tuner did not hand the view the chosen language")
end
i18n.set("ru")

print(("i18n: ok (%d QML keys in 2 languages, %d call sites checked, %d Lua texts, %d web keys, %d web call sites)")
    :format(ru_count, requested, lua_texts, web_count, web_requested))
os.exit(0)
