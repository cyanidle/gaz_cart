-- =============================================================================
--  debug/tune.lua — bench tuning GUI for one wheel module over its serial
--  channel (USART2 / the ST-LINK VCP).
--
--      radapter --gui debug/tune.lua [port=/dev/ttyACM0] [vmax=10] [target-max=5]
--                                     [log=<file>] [lang=ru|en]
--
--  A thin launcher: the tuner itself is mods/tuner.lua and its window is
--  qml/TunerWindow.qml, the same pair gui.lua hosts (there it defaults to the
--  cart's CAN service channel; `serial=<port>` there opens this very window on
--  a bench port). Nothing that talks to a module lives here.
--
--  Sliders for every runtime-config parameter (mods/config_defs.lua ids, the
--  same ids the CAN config topic uses), hover help that sketches what each one
--  does (mods/tuner_help.lua), live charts of the `V1` diagnostics line (speed
--  target vs actual, the q and d voltages, the q and phase currents and the
--  bus), a target-speed slider in wheel rad/s (±target-max) and an
--  open-loop-voltage slider, with a Reset that zeroes both
--  without touching the parameters, and the module commands: calibration (A)
--  and the driver reset (Z). The module's EEPROM keeps every accepted value,
--  so the sliders start from what the module runs now (read back over this
--  very link).
--
--  A **Диагностика / Diagnostics button** in the tuner opens a second window
--  (qml/DiagWindow.qml → qml/Diag.qml) with the module's own output — the `K`
--  counters, the loop-trace dump, EEPROM and boot lines — in a scrollback, the
--  counters/trace buttons, and the record controls. Recording can be started and
--  stopped there, and `log=` below starts it with the session.
--
--  Options are `key=value` words, because radapter's own CLI owns the dashed
--  flags. Never point this at a powered cart: it commands the drive directly.
-- =============================================================================

-- The engine already split `args`: `key=value` tokens became args.key (keys are
-- literal, so `target-max` reads as args["target-max"]); bare tokens stayed
-- positional, and this script takes none.

local function number(name, fallback)
    local value = get_arg(name, fallback)
    local parsed = tonumber(value)
    assert(parsed, ("%s expects a number, got '%s'"):format(name, tostring(value)))
    return parsed
end

local opts = {
    port = get_arg("port", "/dev/ttyACM0"),
    vmax = number("vmax", "10"),
    target_max = args["target-max"] and number("target-max") or nil,
    log = get_arg("log", nil),
    lang = get_arg("lang", nil),              -- nil keeps mods/i18n.lua's default (Russian)
}
assert(#args == 0, ("unexpected argument '%s' — see the usage comment at the top of debug/tune.lua")
    :format(args[1] or "?"))
check_args { port = true, vmax = true, ["target-max"] = true, log = true, lang = true }

if opts.vmax <= 0 then error("vmax must be positive") end
if opts.target_max ~= nil and opts.target_max <= 0 then error("target-max must be positive") end

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

if opts.lang then require("mods.i18n").set(opts.lang) end

local tuner = require("mods.tuner").new {
    transport = "serial",
    port = opts.port,
    vmax = opts.vmax,
    target_max = opts.target_max,
    log_file = opts.log,
}

on_shutdown(function() tuner:park() end)
