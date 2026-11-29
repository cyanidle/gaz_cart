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

local USAGE = [[
usage: radapter --gui debug/tune.lua [port=/dev/ttyACM0] [vmax=10] [target-max=5]
                                         [log=<file>] [lang=ru|en]

  port        module's serial bench channel (USART2)
  vmax        direct-voltage slider range, V
  target-max  target-speed slider range, wheel rad/s
  log         start recording the module's lines to this file at once; the
              diagnostics window can start and stop a recording as well
  lang        UI language; Russian is the default, and every window carries a
              tumbler that switches all of them

The target-speed slider commands wheel rad/s directly (±target-max). The module
clamps the target to what its own rail can regulate and reports the ceiling, so
the slider cannot ask for a speed the drive has no voltage for. This is the
same window gui.lua opens; gui.lua defaults to the cart's CAN service channel
and takes serial=<port> to come here instead.
]]

local opts = {
    port = "/dev/ttyACM0",
    vmax = 10.0,
    target_max = nil,   -- nil keeps mods/tuner.lua's default (5 rad/s)
    log = nil,
    lang = nil,         -- nil keeps mods/i18n.lua's default (Russian)
}

local function set_option(key, value)
    if key == "vmax" then
        local number = tonumber(value)
        if number == nil then
            error(("%s expects a number, got '%s'"):format(key, tostring(value)))
        end
        opts.vmax = number
    elseif key == "target_max" then
        local number = tonumber(value)
        if number == nil then
            error(("%s expects a number, got '%s'"):format(key, tostring(value)))
        end
        opts.target_max = number
    elseif key == "port" then
        opts.port = assert(value, "port expects a device node")
    elseif key == "log" then
        opts.log = assert(value, "log expects a file name")
    elseif key == "lang" then
        opts.lang = assert(value, "lang expects ru or en")
    else
        error(("unknown option '%s'; run with the word 'help' to list them"):format(key))
    end
end

for _, arg in ipairs(args) do
    if arg == "help" then
        print(USAGE)
        shutdown()
        return
    end
    local key, value = arg:match("^([%w%-]+)=(.*)$")
    if key then
        set_option((key:gsub("%-", "_")), value)
    else
        error(("unexpected argument '%s'; run with the word 'help' to list the options"):format(arg))
    end
end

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
