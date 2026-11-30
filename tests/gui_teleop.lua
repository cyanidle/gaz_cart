-- Offscreen proof of the shared teleop panel (ui/Panel/TeleopPanel.qml) inside
-- the one window's tab bar: keys drive the twist, the panel mirrors the cart's
-- accepted command, the stop organ overrides everything, and the bench mode
-- drives one wheel by name. No hardware, no display.
--
--     QT_QPA_PLATFORM=offscreen radapter --gui tests/gui_teleop.lua

local REPO = SCRIPT_DIR .. "/.."
local SHOTS = os.getenv("TELEOP_SHOT_DIR")

-- a held key streams the twist at the panel's own rate; the panel mirrors the
-- cart through the flat `teleop_<key>` model keys the shell binds

local qt = QML_Tester()
local view = QML { url = REPO .. "/qml/Main.qml" }

local sent = {}
pipe(view, function(msg)
    sent[#sent + 1] = json_decode(tostring(msg))
end)

local function last(msg_action)
    for i = #sent, 1, -1 do
        local msg = sent[i]
        local tele = type(msg) == "table" and msg.teleop or nil
        if tele and (msg_action == nil or tele.action == msg_action) then return tele end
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
assert(qt:find("teleopPanel"), "the window does not host the shared teleop panel")

-- teleop is its own tab
qt:click_item("tabTeleop")
qt:wait(200)
assert(qt:prop("teleopTab", "visible") == true, "the teleop tab did not come up")

-- the model the cart publishes: the panel mirrors it, in the GUI language
view { teleop_source = "teleop", teleop_v = 0.42, teleop_omega = -0.125,
    teleop_stopped = false, teleop_operator = "keyboard" }
qt:wait(200)
assert(tostring(qt:prop("cartVLabel", "text")) == "0.420",
    "the panel does not mirror the cart's linear command: " .. tostring(qt:prop("cartVLabel", "text")))
assert(tostring(qt:prop("cartOmegaLabel", "text")) == "-0.125",
    "the panel does not mirror the cart's angular command")
assert(tostring(qt:prop("operatorLabel", "text")) == "клавиатура",
    "the operator is not named: " .. tostring(qt:prop("operatorLabel", "text")))
assert(tostring(qt:prop("cartSourceLabel", "text")) == "телеуправление",
    "the issuing source is not named")

-- a held key streams the twist at the panel's own rate
local mark = #sent
qt:click_item("teleHintLabel")
qt:key_press("up")
wait_for("the forward twist", function()
    for i = mark + 1, #sent do
        local tele = sent[i].teleop
        if tele and tele.action == "twist" and tele.v == 1 then return true end
    end
end)
assert(tostring(qt:prop("cmdVLabel", "text")) == "1.000", "the panel does not show the twist it asks for")
qt:key_release("up")
wait_for("the stop after release", function()
    local tele = last("twist")
    return tele and tele.v == 0 and tele.omega == 0
end)

-- Space overrides a held direction (the dead-man switch)
mark = #sent
qt:key_press("left")
wait_for("the left turn", function()
    local tele = last("twist")
    return tele and tele.omega == 1
end)
qt:key_press("space")
wait_for("the stop organ", function()
    local tele = last("twist")
    return tele and tele.v == 0 and tele.omega == 0
end)
qt:key_release("space")
qt:key_release("left")

-- the stop banner follows the drive arbiter
view { teleop_stopped = true }
qt:wait(200)
assert(qt:prop("stopBanner", "visible") == true, "the stop banner does not follow the arbiter")
view { teleop_stopped = false }
qt:wait(200)
assert(qt:prop("stopBanner", "visible") == false, "the stop banner stayed up")

-- bench mode: one wheel by name, the others parked
mark = #sent
qt:click_item("singleWheelBtn")
local wheel = wait_for("the bench mode", function()
    local tele = last("wheel")
    return tele and tele.wheel == "fl" and tele.v == 0
end)
assert(wheel, "bench mode does not select the first wheel")
mark = #sent
qt:click_item("wheelRrBtn")
wait_for("the wheel switch", function()
    local tele = last("wheel")
    return tele and tele.wheel == "rr"
end)
assert(qt:prop("wheelRrBtn", "selected") == true, "the wheel buttons do not show the choice")
qt:click_item("singleWheelBtn")
wait_for("leaving bench mode", function()
    local tele = last("wheel")
    return tele and tele.wheel == ""
end)

log.info("gui_teleop: ok ({} message(s) sent by the panel)", #sent)
if SHOTS then qt:screenshot(SHOTS .. "/gui_teleop.png") end
shutdown()
