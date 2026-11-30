-- Offscreen proof of the shared tuner over its CAN transport: the real
-- mods/tuner.lua drives the real qml/TunerWindow.qml against a fake cart service
-- channel served in this process, so nothing needs hardware or a display.
--
--     QT_QPA_PLATFORM=offscreen radapter --gui tests/gui_tuner.lua
--
-- Covers what the tuner must do over CAN: the service-channel handshake, the
-- per-wheel state snapshot reaching the view, the message shapes for a wheel
-- speed, an open-loop voltage and a config write, the wheel selector (switching
-- parks the wheel it leaves and re-reads the one it joins), a typed value
-- (parameter or voltage range) taking either decimal separator, the module
-- commands (calibrate, driver reset) and their verdicts, and the hover help on
-- every parameter name (mods/tuner_help.lua text + a sketch that follows the
-- value, while the slider and the value field stay popup-free). Screenshots go
-- to $TUNER_SHOT_DIR.

local REPO = SCRIPT_DIR .. "/.."
local PORT = 16081
local SHOTS = os.getenv("TUNER_SHOT_DIR")

package.path = REPO .. "/?.lua;" .. package.path
local config_defs = require "mods.config_defs"
local tuner_help = require "mods.tuner_help"

local received = {}
-- flipped mid-test to prove the tuner reports the stop organ
local stop_engaged = false
-- flipped mid-test to prove a refused calibration is not misreported as a
-- failed driver reset (the module echoes the refused code negated)
local refuse_calibration = false
local server = WebsocketServer { name = "fake_cart", port = PORT, protocol = "msgpack" }
pipe(server, function(msg)
    -- a listener message is a lazy view (userdata), not a table: snapshot it
    local cmd = json_decode(tostring(msg))
    received[#received + 1] = cmd
    log.info("cart service <- {}", msg)
    -- a magic config value is a read request: answer it like a module does,
    -- with the live value on the config-reply path
    if cmd.action == "config" and tonumber(cmd.value) == config_defs.READ_REQUEST_VALUE then
        server { config = { wheel = cmd.wheel or "fl", id = cmd.id, value = 3.0 } }
        return
    end
    -- a module command echoes its code, negated on refusal (cart.lua forwards
    -- the echo as { command = … })
    if cmd.action == "command" then
        local ok = not (refuse_calibration and tonumber(cmd.code) == config_defs.MODULE_CMD_CALIBRATE)
        server { command = { wheel = cmd.wheel or "fl", code = ok and cmd.code or -cmd.code, ok = ok } }
        return
    end
    server {
        state = {
            wheels = {
                fl = { tgt = 0.2, act = 0.18, angle = 1.0 },
                fr = { tgt = 0.0, act = 0.0, angle = 0.0 },
                rl = { tgt = 0.0, act = 0.0, angle = 0.0 },
                rr = { tgt = 0.0, act = 0.0, angle = 0.0 },
            },
            joystick = { stopped = stop_engaged },
        },
    }
end)

local qt = QML_Tester()
require("mods.tuner").new {
    transport = "can",
    url = "ws://127.0.0.1:" .. PORT,
    wheel = "fl",
    vmax = 10.0,
}

local function find_action(action, field, value)
    for _, msg in ipairs(received) do
        if type(msg) == "table" and msg.action == action then
            if field == nil then return msg end
            if value == nil and msg[field] ~= nil then return msg end
            if msg[field] == value then return msg end
        end
    end
    return nil
end

local function last_action_since(mark, action)
    local found
    for i = mark + 1, #received do
        if received[i].action == action then found = received[i] end
    end
    return found
end

local mark = 0

qt:wait(2500)

-- The diagnostics window is not open until the operator presses the tuner's
-- button; every interaction before that belongs to the tuner window.
assert(#qt:windows() == 1, "the tuner must open alone")
qt:set_window("gaz_cart")

assert(qt:find("paramrow_pid_kp"), "the tuner window has no parameter rows")
assert(qt:find("paramrow_speed_ramp"), "the tuner window has no parameter rows")

-- ---- service channel ---------------------------------------------------------
assert(find_action("state"), "the tuner never asked the service channel for state")
local telemetry = tostring(qt:prop("telemetryLabel", "text"))
assert(telemetry:find("0.200") or telemetry:find("0.18"),
    "the per-wheel state snapshot did not reach the view: " .. telemetry)

-- ---- language: Russian by default, one tumbler switches everything -----------
local function hover(name)
    local c = qt:center(name)
    assert(c and #c == 2, "no such row: " .. name)
    qt:move(c[1], c[2])
    qt:wait(120)
    qt:move(c[1] + 1, c[2] + 1)
    qt:wait(250)
    return tostring(qt:prop("helpText", "text"))
end

local function text_of(name)
    return tostring(qt:prop(name, "text"))
end

assert(text_of("paramlabel_pid_kp") == "Kp скорости",
    "the parameter names are not Russian by default: " .. text_of("paramlabel_pid_kp"))
assert(text_of("resetBtn") == "Сброс", "the window chrome is not Russian by default")
assert(text_of("langLabel") == "Язык", "the language tumbler has no label")
assert(qt:prop("langRu", "selected") == true, "the tumbler does not mark the active language")
assert(qt:prop("langEn", "selected") == false, "the tumbler marks both languages")
assert(hover("paramlabel_pid_kp") == tuner_help.params.pid_kp.what.ru,
    "the hover help is not Russian by default")
qt:move(5, 5)
qt:wait(150)

qt:click_item("langEn")
qt:wait(600)
assert(qt:prop("langEn", "selected") == true, "the tumbler does not mark English after the switch")
assert(text_of("langLabel") == "Language", "the tumbler label did not switch")
assert(text_of("resetBtn") == "Reset", "the window chrome did not switch to English")
assert(text_of("paramlabel_pid_kp") == "Velocity Kp",
    "the parameter names did not follow the tumbler: " .. text_of("paramlabel_pid_kp"))
assert(hover("paramlabel_pid_kp") == tuner_help.params.pid_kp.what.en,
    "the hover help did not switch to English")
qt:move(5, 5)
qt:wait(150)

qt:click_item("langRu")
qt:wait(600)
assert(text_of("resetBtn") == "Сброс", "the tumbler did not switch back to Russian")
assert(text_of("paramlabel_pid_kp") == "Kp скорости", "the parameter names did not switch back")

-- ---- the joystick stop organ is reported ------------------------------------
stop_engaged = true
local vc = qt:center("voltSlider")
qt:press(vc[1], vc[2])
qt:release(vc[1], vc[2]) -- any wheel command makes the fake cart publish a snapshot
qt:wait(400)
local stopped_text = tostring(qt:prop("telemetryLabel", "text"))
assert(stopped_text:find("орган останова"),
    "the tuner does not report an engaged stop organ: " .. stopped_text)
stop_engaged = false
qt:wait(200)

-- ---- wheel selector ----------------------------------------------------------
assert(qt:prop("tuneWheelBox", "count") == 4, "the wheel selector does not list four wheels")
assert(qt:prop("tuneWheelBox", "currentIndex") == 0, "the wheel selector does not start on fl")
assert(tostring(qt:prop("tuneWheelBox", "currentText")) == "fl", "the wheel selector does not read fl")

-- ---- hover help on the parameter names --------------------------------------
local seen = {}
for _, key in ipairs({ "pid_kp", "pid_ki", "speed_ramp", "oc_peak_a", "vel_lpf", "torque_ramp" }) do
    assert(qt:find("paramlabel_" .. key), "no row for parameter " .. key)
    local text = hover("paramlabel_" .. key)
    assert(text == tuner_help.params[key].what.ru, "hover help drifted for " .. key)
    assert(qt:find("helpSketch"), "the help sketch is missing for " .. key)
    seen[text] = true
    qt:move(5, 5)
    qt:wait(120)
end

-- the help belongs to the name only: the slider and the value field are for
-- using the knob and must not pop the explanation over them
for _, part in ipairs({ "param_pid_kp", "paramfield_pid_kp" }) do
    local c = qt:center(part)
    qt:move(c[1], c[2])
    qt:wait(150)
    qt:move(c[1] + 1, c[2])
    qt:wait(250)
    assert(not qt:find("helpText"), "hovering " .. part .. " opened the help popup")
    qt:move(5, 5)
    qt:wait(120)
end
-- the sketch must follow the value, not freeze at the row's snapshot
local function sketch_fraction(key, value)
    hover("paramlabel_" .. key)
    qt:set_prop("param_" .. key, "value", value)
    qt:wait(250)
    return tonumber(tostring(qt:prop("helpSketch", "normalized")))
end

local low = sketch_fraction("oc_peak_a", 4.0)
local high = sketch_fraction("oc_peak_a", 36.0)
print(("sketch fraction: %.2f at 4 A, %.2f at 36 A"):format(low, high))
assert(low and high and high > low + 0.3, "the hover sketch does not follow the parameter value")
qt:move(5, 5)
qt:wait(150)

local distinct = 0
for _ in pairs(seen) do distinct = distinct + 1 end
assert(distinct == 6, "the parameter rows share one help text")
if SHOTS then qt:screenshot(SHOTS .. "/gui_tuner_help.png") end

-- ---- drive controls ----------------------------------------------------------
-- One stop: zero both set-points and carry the module's reset command, which is
-- what clears a latched driver fault (there is no separate button for it).
local mark = #received
qt:click_item("resetBtn")
qt:wait(300)
assert(find_action("wheel", "wheel", "fl"), "Reset did not zero the wheel")
assert(find_action("direct"), "Reset did not zero the direct voltage")
local stop_cmd = last_action_since(mark, "command")
assert(stop_cmd, "Reset did not send the module's reset command")
assert(stop_cmd.code == config_defs.MODULE_CMD_RESET and stop_cmd.wheel == "fl",
    "the reset command carries the wheel and the code: " .. json_encode(stop_cmd))
assert(not qt:find("driverResetBtn"), "the driver reset is a second stop button")

mark = #received
local tc = qt:center("tgtSlider")
qt:press(tc[1], tc[2])
qt:move(tc[1] + 60, tc[2])
qt:release(tc[1] + 60, tc[2])
qt:wait(400)
local target = last_action_since(mark, "wheel")
assert(target, "the target slider sent nothing")
assert(target.wheel == "fl", "the target went to the wrong wheel")
assert(target.v > 0.5 and target.v <= 5.0,
    "target out of the rad/s slider range: " .. tostring(target.v))

-- ---- config write ------------------------------------------------------------
mark = #received
local pc = qt:center("param_pid_kp")
qt:press(pc[1], pc[2])
qt:move(pc[1] + 40, pc[2])
qt:release(pc[1] + 40, pc[2])
qt:wait(400)
local config = last_action_since(mark, "config")
assert(config, "the parameter slider sent no config write")
assert(config.id == config_defs.pid_kp.id, "the config write has the wrong id")
assert(config.wheel == "fl", "the config write went to the wrong wheel")

-- ---- switching the wheel parks the one it leaves -----------------------------
mark = #received
qt:click_item("tuneWheelBox")
qt:wait(300)
qt:key_click("Down")
qt:wait(150)
qt:key_click("Return")
qt:wait(400)
local switched = last_action_since(mark, "wheel")
assert(switched, "switching the wheel sent nothing")
assert(switched.v == 0, "the wheel being left was not zeroed: " .. json_encode(switched))
assert(tostring(qt:prop("tuneWheelBox", "currentText")) == "fr", "the wheel selector did not move to fr")
assert(tostring(qt:prop("sourceLabel", "text")):find("fr"), "the source line still names the old wheel")

-- the switch also re-reads the new wheel: the sliders must not keep showing
-- the values the wheel it left behind
local reread = 0
for i = mark + 1, #received do
    local msg = received[i]
    if type(msg) == "table" and msg.action == "config"
        and msg.value == config_defs.READ_REQUEST_VALUE and msg.wheel == "fr" then
        reread = reread + 1
    end
end
assert(reread >= 10,
    "switching the wheel did not re-read the new wheel's config: " .. reread)
local switched_kp = tonumber(tostring(qt:prop("param_pid_kp", "value")))
assert(switched_kp and math.abs(switched_kp - 3.0) < 1e-6,
    "the re-read wheel's values did not reach the rows: " .. tostring(switched_kp))

-- ---- a typed number takes either decimal separator ---------------------------
-- The platform locale decides what a DoubleValidator calls a number, and an
-- Invalid text never emits editingFinished: a period decimal was dropped in
-- silence and "8,3" lost its fraction to parseFloat. The fields must take
-- whatever separator the operator's keyboard emits.
local function type_into(field, what)
    qt:click_item(field)
    qt:wait(100)
    qt:key_click("A", "ctrl")
    qt:type(what)
    qt:key_click("Return")
    qt:wait(300)
end

local function volts(which)
    return tonumber(tostring(qt:prop("voltSlider", which)))
end

type_into("voltMaxField", "12.5")
assert(math.abs(volts("max") - 12.5) < 1e-6,
    "a period decimal was dropped by the voltage range field: " .. tostring(volts("max")))
type_into("voltMaxField", "8,3")
assert(math.abs(volts("max") - 8.3) < 1e-6,
    "a comma decimal lost its fraction in the voltage range field: " .. tostring(volts("max")))
type_into("voltMinField", "-8,3")
assert(math.abs(volts("min") + 8.3) < 1e-6,
    "a comma decimal lost its fraction in the voltage range field: " .. tostring(volts("min")))

mark = #received
type_into("paramfield_pid_kp", "2,5")
local typed = last_action_since(mark, "config")
assert(typed, "a typed parameter value sent no config write")
assert(math.abs(typed.value - 2.5) < 1e-6,
    "a comma decimal lost its fraction in a parameter field: " .. tostring(typed.value))

-- ---- the module commands ride the service channel -----------------------------
-- Calibration and the driver reset are command codes (config_defs MODULE_CMD_*)
-- on the command action, and the module's verdict comes back as a status line.
-- The enable buttons are gone with the firmware's E command.
assert(not qt:find("enableBtn") and not qt:find("disableBtn"),
    "the enable buttons must be gone with the firmware's E command")
mark = #received
refuse_calibration = true
qt:click_item("calibrateBtn")
qt:wait(300)
local refused = last_action_since(mark, "command")
assert(refused, "the calibrate button sent no module command")
assert(refused.code == config_defs.MODULE_CMD_CALIBRATE and refused.wheel == "fr",
    "the calibrate command carries the wheel and the code: " .. json_encode(refused))
assert(tostring(qt:prop("telemetryLabel", "text")):find("калибровка отклонена"),
    "a refused calibration must say so, not blame the driver reset: "
        .. tostring(qt:prop("telemetryLabel", "text")))
mark = #received
refuse_calibration = false
qt:click_item("calibrateBtn")
qt:wait(300)
local calib = last_action_since(mark, "command")
assert(calib, "the calibrate button sent no module command")
assert(calib.code == config_defs.MODULE_CMD_CALIBRATE and calib.wheel == "fr",
    "the calibrate command carries the wheel and the code: " .. json_encode(calib))
assert(tostring(qt:prop("telemetryLabel", "text")):find("калибровка выполнена"),
    "the calibration verdict did not reach the status bar: "
        .. tostring(qt:prop("telemetryLabel", "text")))
mark = #received
qt:click_item("resetBtn")
qt:wait(300)
local reset_cmd = last_action_since(mark, "command")
assert(reset_cmd, "the reset button sent no module command")
assert(reset_cmd.code == config_defs.MODULE_CMD_RESET and reset_cmd.wheel == "fr",
    "the reset command carries the wheel and the code: " .. json_encode(reset_cmd))
assert(tostring(qt:prop("telemetryLabel", "text")):find("мост перезапущен"),
    "the reset verdict did not reach the status bar: "
        .. tostring(qt:prop("telemetryLabel", "text")))

-- ---- value read-back over CAN ------------------------------------------------
-- A read rides the config-write path with the magic value; the module's answer
-- comes back as { config = … } on the service channel and re-labels the rows.
mark = #received
qt:click_item("readbackBtn")
qt:wait(600)
local magic = 0
for i = mark + 1, #received do
    local msg = received[i]
    if type(msg) == "table" and msg.action == "config"
        and msg.value == config_defs.READ_REQUEST_VALUE then
        magic = magic + 1
    end
end
assert(magic > 0, "the read-back button sent no magic config writes")
assert(magic >= 10, "expected one read request per parameter, got " .. magic)
local read_kp = tonumber(tostring(qt:prop("param_pid_kp", "value")))
assert(read_kp and math.abs(read_kp - 3.0) < 1e-6,
    "the module's answer did not reach the parameter slider: " .. tostring(read_kp))

if SHOTS then qt:screenshot(SHOTS .. "/gui_tuner_can.png") end
print("gui_tuner: ok")
shutdown()
