-- Self-checking test of the tuner's serial-line parsing: the `S` status line
-- (applied set-point, measured rate, the *textual* fault name, the phase
-- current), the `D` diagnostics line (whose `f=` is the numeric enum instead),
-- the `A=`/`Z=` module-command verdicts — including their hold against the
-- telemetry that follows — and the `C<id>=` read-back values.
--
--     build/bin/radapter tests/serial_parse.lua
--
-- No transport and no real window (a table stands in for the view): the
-- parsing is plain Lua on a tuner object, so this runs on the host with
-- nothing attached. The status lines are localized — Russian is the default.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local Tuner = require "mods.tuner"

local pushes = {}
local sink = setmetatable({}, {
    __call = function(_, value) pushes[#pushes + 1] = value end,
})

---A tuner with no transport: only what the line parser touches.
local function bare_tuner()
    return setmetatable({ view = sink, closing = false, output = {} }, Tuner)
end

local function last_status()
    for i = #pushes, 1, -1 do
        if type(pushes[i]) == "table" and pushes[i].status then
            return pushes[i].status
        end
    end
    return nil
end

local function last_diag()
    for i = #pushes, 1, -1 do
        if type(pushes[i]) == "table" and pushes[i].diag then
            return pushes[i].diag
        end
    end
    return nil
end

-- ---- the S line: chart sample + the textual fault ----------------------------
local tuner = bare_tuner()
tuner:_on_serial_line("S t=1.000 v=2.000 f=DRIVER_FAULT i=0.50")
local diag = last_diag()
assert(diag and math.abs(diag.tgt_rad_s - 1.0) < 1e-9
    and math.abs(diag.act_rad_s - 2.0) < 1e-9
    and math.abs(diag.iq - 0.5) < 1e-9,
    "the S line did not reach the chart sample")
assert(last_status() and last_status():find("отказ драйвера", 1, true),
    "the S line's textual fault never reached the status: " .. tostring(last_status()))

tuner:_on_serial_line("S t=0.000 v=0.000 f=NONE")
assert(last_status() and last_status():find("норма", 1, true),
    "a fault-free S line must say so: " .. tostring(last_status()))
tuner:_on_serial_line("S t=0.000 v=0.000 f=INVALID_HALL")
assert(last_status() and last_status():find("сбой Холла", 1, true),
    "an INVALID_HALL S line must name the fault: " .. tostring(last_status()))
tuner:_on_serial_line("S t=0.000 v=0.000 f=WEIRD_FAULT")
assert(last_status() and last_status():find("неизвестный код", 1, true),
    "an unknown textual fault must be reported as unknown: " .. tostring(last_status()))

-- ---- the D line: per-sample internals + the numeric fault enum ---------------
tuner:_on_serial_line("D t=0.500 v=1.000 sp=2.00 iq=1.50 id=0.10 im=1.60"
    .. " uq=3.00 ud=0.10 b=12.0 n=42 f=6")
diag = last_diag()
assert(diag and diag.t_ms == 42 and math.abs(diag.bus - 12.0) < 1e-9,
    "the D line did not reach the chart sample")
assert(last_status() and last_status():find("отказ драйвера", 1, true),
    "the D line's numeric fault never reached the status: " .. tostring(last_status()))

-- ---- the module-command verdicts ----------------------------------------------
tuner:_on_serial_line("A=1")
assert(last_status() and last_status():find("калибровка выполнена"),
    "an accepted calibration must say so: " .. tostring(last_status()))
tuner:_on_serial_line("A=0")
assert(last_status() and last_status():find("калибровка отклонена"),
    "a refused calibration must say so: " .. tostring(last_status()))
tuner:_on_serial_line("Z=1")
assert(last_status() and last_status():find("мост перезапущен"),
    "an accepted driver reset must say so: " .. tostring(last_status()))
tuner:_on_serial_line("Z=0")
assert(last_status() and last_status():find("сброс драйвера не удался"),
    "a failed driver reset must say so: " .. tostring(last_status()))

-- ---- a verdict survives the telemetry that follows it -------------------------
tuner:_on_serial_line("Z=1")
assert(last_status() and last_status():find("мост перезапущен"),
    "an accepted driver reset must say so: " .. tostring(last_status()))
tuner:_on_serial_line("S t=0.000 v=0.000 f=NONE")
assert(last_status() and last_status():find("мост перезапущен"),
    "a live S sample must not erase a fresh verdict: " .. tostring(last_status()))
diag = last_diag()
assert(diag and math.abs(diag.act_rad_s) < 1e-9,
    "the held status must not hold the chart back: " .. tostring(diag and diag.act_rad_s))
tuner:_on_serial_line("D t=0.000 v=0.000 sp=0.00 iq=0.00 id=0.00 im=0.00"
    .. " uq=0.00 ud=0.00 b=12.0 n=7 f=0")
assert(last_status() and last_status():find("мост перезапущен"),
    "a live D sample must not erase a fresh verdict: " .. tostring(last_status()))
diag = last_diag()
assert(diag and diag.t_ms == 7,
    "the held status must not hold the chart back: " .. tostring(diag and diag.t_ms))

-- ---- a read-back value line ----------------------------------------------------
tuner:_on_serial_line("C4=11.1")
assert(tuner.values and tuner.values[4] == 11.1,
    "the C read-back line did not land in the values: " .. tostring(tuner.values and tuner.values[4]))

print("serial_parse: ok")
os.exit(0)
