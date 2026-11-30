-- Offscreen proof of the one window (qml/Main.qml) over the shared shell
-- (ui/Shell/CartTabs.qml): four tabs, each panel fed by its flat `<tab>_<key>`
-- model keys, the tuner's wheel selector, the diagnostics tab raised by the
-- tuner's own button, and the language tumbler — which sends a root `{lang}`
-- and re-labels the chrome when the model carries the language back.
--
--     QT_QPA_PLATFORM=offscreen radapter --gui tests/gui_main.lua

local REPO = SCRIPT_DIR .. "/.."

local qt = QML_Tester()
local view = QML { url = REPO .. "/qml/Main.qml" }

local sent = {}
pipe(view, function(msg)
    sent[#sent + 1] = json_decode(tostring(msg))
end)

local function last(ns, key)
    for i = #sent, 1, -1 do
        local msg = sent[i]
        local inner = type(msg) == "table" and msg[ns] or nil
        if inner and (key == nil or inner[key] ~= nil) then return inner end
    end
    return nil
end

local function wait_for(what, test, ms)
    local waited = 0
    while waited < (ms or 2000) do
        local value = test()
        if value then return value end
        qt:wait(50)
        waited = waited + 50
    end
    error(("timed out waiting for %s"):format(what))
end

qt:wait(1200)
qt:set_window(0)

-- ---- the tab bar --------------------------------------------------------------
for _, name in ipairs { "tabTuner", "tabTeleop", "tabNav", "tabDiag" } do
    assert(qt:find(name), "the window has no " .. name)
end
assert(tostring(qt:prop("tabTuner", "text")) == "Настройка",
    "the tabs are not labelled: " .. tostring(qt:prop("tabTuner", "text")))
assert(qt:prop("tunerTab", "visible") == true, "the tuner tab is not the one up")
assert(qt:prop("navTab", "visible") == false, "a second tab is up too")

-- ---- the tuner tab: its own wheel selector and source line --------------------
view { tuner_wheels = { "fl", "fr", "rl", "rr" } }
view { tuner_wheel = "fl", tuner_transport = "can" }
view { tuner_params = {}, tuner_status = "…", tuner_readback = true,
    tuner_target_max_rad_s = 5.0, tuner_max_voltage = 10.0, tuner_min_voltage = -10.0 }
qt:wait(300)

assert(qt:prop("tuneWheelFl", "visible") == true, "the wheel selector is not there")
assert(qt:prop("tuneWheelFl", "selected") == true, "the current wheel is not marked")
assert(tostring(qt:prop("sourceLabel", "text")):find("fl", 1, true),
    "the source line does not name the wheel: " .. tostring(qt:prop("sourceLabel", "text")))

qt:click_item("tuneWheelFr")
local picked = wait_for("the wheel command", function()
    return last("tuner", "wheel")
end)
assert(picked.wheel == "fr", "the wheel selector sent: " .. tostring(picked.wheel))

-- ---- the other tabs ----------------------------------------------------------
qt:click_item("tabTeleop")
qt:wait(200)
assert(qt:prop("teleopTab", "visible") == true, "teleop did not come up")
assert(qt:prop("tunerTab", "visible") == false, "the tuner stayed up")

qt:click_item("tabNav")
qt:wait(200)
assert(qt:prop("navTab", "visible") == true, "the map did not come up")

qt:click_item("tabDiag")
qt:wait(200)
assert(qt:prop("diagPanel", "visible") == true, "the diagnostics did not come up")

-- ---- the tuner's own button raises the diagnostics tab ------------------------
qt:click_item("tabTuner")
qt:wait(200)
-- a window joins knowing the counter it arrives at, so the first value the
-- model carries is the starting point, not a press
view { diagwin_raise = 0 }
qt:wait(150)
assert(qt:prop("diagPanel", "visible") == false, "the join value switched the tab")
view { diagwin_raise = 1 }
qt:wait(200)
assert(qt:prop("diagPanel", "visible") == true,
    "a press of the tuner's Диагностика button did not switch to the tab")

-- ---- the language tumbler ----------------------------------------------------
assert(tostring(qt:prop("tabTuner", "text")) == "Настройка", "the chrome is not in Russian")
qt:click_item("langEn")
local throw = wait_for("the language throw", function()
    for i = #sent, 1, -1 do
        local msg = sent[i]
        if type(msg) == "table" and msg.lang == "en" then return msg end
    end
    return nil
end)
assert(throw.lang == "en", "the tumbler sent: " .. tostring(throw.lang))
-- the host echoes the language into the model, and the chrome follows it
view { lang = "en" }
qt:wait(300)
assert(tostring(qt:prop("tabTuner", "text")) == "Tuning",
    "the chrome did not switch: " .. tostring(qt:prop("tabTuner", "text")))
assert(tostring(qt:prop("tabNav", "text")) == "Map", "the map tab did not re-label")

-- ---- a tab in its own window -------------------------------------------------
-- The shell asks the host to detach the tab it is on and follows `<tab>_detached`
-- back: the window comes up on the answer, the tab keeps a placeholder, and
-- «Вернуть» does the reverse.
local before = #qt:visible_windows()
qt:click_item("tabNav")
qt:wait(150)
qt:click_item("tabNavDetach")
local detach = wait_for("the detach request", function()
    for i = #sent, 1, -1 do
        if type(sent[i]) == "table" and sent[i].detach ~= nil then return sent[i] end
    end
    return nil
end)
assert(detach.detach == "nav", "the detach button asked for: " .. tostring(detach.detach))
view { nav_detached = true }
qt:wait(500)
assert(qt:prop("detachPlaceholder", "visible") == true,
    "the tab still shows its panel while the window has it")
assert(qt:prop("navTab", "visible") == false, "the panel stayed in the tab bar too")
assert(#qt:visible_windows() == before + 1,
    ("no window came up (%d visible windows)"):format(#qt:visible_windows()))
-- the detached window's own shell must show the panel it was mounted for: the
-- tab that stayed behind is hidden, the window is not (an empty detached window
-- was exactly the bug: the panel was hidden by the very flag that announced it)
assert(qt:prop("navWindowTabs", "panelUp") == true,
    "the detached window came up empty (its shell shows no panel)")
assert(qt:prop("navTabSingle", "visible") == true,
    "the detached window's panel is hidden")
assert(tonumber(qt:prop("navTabSingle", "width")) > 100,
    "the detached window's panel has no width: " .. tostring(qt:prop("navTabSingle", "width")))
qt:click_item("attachBtn")
local attach = wait_for("the attach request", function()
    for i = #sent, 1, -1 do
        if type(sent[i]) == "table" and sent[i].attach ~= nil then return sent[i] end
    end
    return nil
end)
assert(attach.attach == "nav", "«Вернуть» asked for: " .. tostring(attach.attach))
view { nav_detached = false }
qt:wait(500)
assert(qt:prop("navTab", "visible") == true, "the panel did not come back to its tab")
assert(qt:prop("detachPlaceholder", "visible") == false, "the placeholder stayed up")
assert(#qt:visible_windows() == before,
    ("the window stayed open (%d visible windows)"):format(#qt:visible_windows()))

-- A closed window is the operator's business: `Window.onClosing` cannot be
-- driven from here (a QQuickWindow close recurses in this runtime — probed with
-- an empty handler), so the placeholder-and-«Вернуть» path is what a test can
-- prove, and it is above.

log.info("gui_main: ok ({} message(s) sent by the window)", #sent)
local shots = os.getenv("MAIN_SHOT_DIR")
if shots then qt:screenshot(shots .. "/gui_main.png") end
shutdown()
