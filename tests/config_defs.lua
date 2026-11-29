-- Self-checking test that mods/config_defs.lua still matches the firmware's
-- ConfigId enum (firmware/App/config_ids.h), including CFG_ID_COUNT and the
-- read-request magic:
--   build/bin/radapter tests/config_defs.lua
-- Exit status 0 on success; a failed assertion aborts with the reason.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path
local defs = require "mods.config_defs"

local firmware_name = {
    pid_kp         = "PID_KP",
    pid_ki         = "PID_KI",
    pid_kd         = "PID_KD",
    pid_i_limit    = "PID_I_LIMIT",
    oc_peak_a      = "OC_PEAK_A",
    oc_peak_ms     = "OC_PEAK_MS",
    oc_sustain_a   = "OC_SUSTAIN_A",
    oc_sustain_ms  = "OC_SUSTAIN_MS",
    stall_current  = "STALL_CURRENT",
    stall_speed    = "STALL_SPEED",
    stall_ms       = "STALL_MS",
    vel_lpf        = "VEL_LPF",
    speed_ramp     = "SPEED_RAMP",
    torque_ramp    = "TORQUE_RAMP",
    brake_current  = "BRAKE_CURRENT",
}

-- Ids inside the enum's 0..ID_COUNT-1 range that belong to no parameter:
-- retired when the wheel geometry moved out of the module (0 was the wheel
-- diameter). config_ids.h documents them; retiring another id adds a hole
-- here and leaves the wire ids untouched.
local retired_holes = { [0] = true }

local enum, id_count, read_num = {}, nil, nil
local header = assert(
    io.open(SCRIPT_DIR .. "/../firmware/App/config_ids.h", "r"),
    "cannot read firmware/App/config_ids.h"
)
for line in header:lines() do
    local name, value = line:match("^%s*CFG_([%u%d_]+)%s*=%s*(%-?%d+)")
    if not name then
        -- the read-request magic is a constexpr, not an enum entry
        name, value = line:match("^%s*constexpr%s+int32_t%s+CFG_([%u%d_]+)%s*=%s*(%-?%d+)")
    end
    if name == "ID_COUNT" then
        id_count = tonumber(value)
    elseif name == "READ_REQUEST_NUM" then
        read_num = tonumber(value)
    elseif name then
        enum[name] = tonumber(value)
    end
end
header:close()

assert(id_count, "config_ids.h has no CFG_ID_COUNT")
assert(read_num, "config_ids.h has no CFG_READ_REQUEST_NUM")
assert(next(enum), "config_ids.h has no CFG_ ids")
assert(defs.READ_REQUEST_NUM == read_num,
    ("read-request magic drifted: config_defs %s, CFG_READ_REQUEST_NUM %s")
        :format(tostring(defs.READ_REQUEST_NUM), tostring(read_num)))
assert(defs.READ_REQUEST_VALUE == read_num,
    "READ_REQUEST_VALUE must round-trip to READ_REQUEST_NUM on the wire")

-- The module command codes mirror MODULE_CMD_* in firmware/App/app.cpp: the
-- Cyphal command topic carries them as one Integer32 (4200 + node id) and the
-- serial bench channel maps them onto its own letters (A, Z).
local lua_cmds = {}
for key, value in pairs(defs) do
    if type(value) ~= "table" and key:match("^MODULE_CMD_") then
        lua_cmds[key] = value
    end
end
local app = assert(
    io.open(SCRIPT_DIR .. "/../firmware/App/app.cpp", "r"),
    "cannot read firmware/App/app.cpp"
)
local fw_cmds = {}
for line in app:lines() do
    local name, value = line:match("^static constexpr int32_t MODULE_CMD_([%u%d_]+)%s*=%s*(%-?%d+)")
    if name then fw_cmds[name] = tonumber(value) end
end
app:close()
assert(next(fw_cmds), "app.cpp has no MODULE_CMD_ constants")
assert(next(lua_cmds), "config_defs has no MODULE_CMD_ constants")
for name, value in pairs(fw_cmds) do
    assert(lua_cmds["MODULE_CMD_" .. name] == value,
        ("command code mismatch for MODULE_CMD_%s: config_defs %s, app.cpp %s")
            :format(name, tostring(lua_cmds["MODULE_CMD_" .. name]), tostring(value)))
    lua_cmds["MODULE_CMD_" .. name] = nil
end
local extra_cmds = {}
for key in pairs(lua_cmds) do extra_cmds[#extra_cmds + 1] = key end
table.sort(extra_cmds)
assert(#extra_cmds == 0,
    "config_defs has MODULE_CMD_* constants app.cpp does not: " .. table.concat(extra_cmds, " "))

local count = 0
local ids = {}
for key, param in pairs(defs) do
    if type(param) == "table" then
        local name = assert(firmware_name[key],
            "config_defs entry '" .. key .. "' has no firmware name in this test")
        local firmware_id = assert(enum[name], "config_ids.h has no CFG_" .. name)
        assert(param.id == firmware_id,
            ("id mismatch for %s: config_defs %d, CFG_%s %d")
                :format(key, param.id, name, firmware_id))
        assert(not retired_holes[param.id],
            ("config_defs reuses retired id %d (%s)"):format(param.id, key))
        assert(param.id > 0 and param.id < id_count,
            ("id %d for %s is outside the enum range 1..%d"):format(param.id, key, id_count - 1))
        assert(not ids[param.id], ("two config_defs entries share id %d"):format(param.id))
        ids[param.id] = true
        enum[name] = nil
        count = count + 1
    end
end

local leftovers = {}
for name in pairs(enum) do
    leftovers[#leftovers + 1] = "CFG_" .. name
end
table.sort(leftovers)
assert(#leftovers == 0,
    "config_ids.h ids missing from config_defs: " .. table.concat(leftovers, " "))

local holes = 0
for id in pairs(retired_holes) do
    assert(not ids[id], ("retired hole id %d is still a parameter"):format(id))
    holes = holes + 1
end
assert(count + holes == id_count,
    ("config_defs has %d ids plus %d retired holes, CFG_ID_COUNT is %d")
        :format(count, holes, id_count))

-- The compiled-default backend is SimpleFOC, so the gain defaults and the
-- derived integral clamp have to be the numbers a module reports on G4, not
-- just plausible ones: id 4 is ki * integral_error_lim in the firmware.
local pid = {}
local in_simplefoc = false
local tuning = assert(
    io.open(SCRIPT_DIR .. "/../firmware/App/motor_tuning.h", "r"),
    "cannot read firmware/App/motor_tuning.h"
)
local ramp_default
for line in tuning:lines() do
    if line:match("^#elif%s+defined%(VB_MOTOR_IMPL_SIMPLEFOC%)") then
        in_simplefoc = true
    elseif in_simplefoc and line:match("^#else") then
        break
    elseif in_simplefoc then
        local field, value = line:match("^%s*%.([%w_]+)%s*=%s*([%d%.]+)f")
        if field then
            pid[field] = tonumber(value)
        end
    end
    ramp_default = ramp_default or line:match("default_speed_ramp_rad_s2%s*=%s*([%d%.]+)f")
end
tuning:close()

assert(pid.kp and pid.ki and pid.integral_error_lim,
    "cannot parse the SimpleFOC velocity-PID defaults from motor_tuning.h")
for _, case in ipairs {
    { "pid_kp", pid.kp }, { "pid_ki", pid.ki }, { "pid_kd", pid.kd or 0.0 },
} do
    local key, firmware = case[1], case[2]
    assert(math.abs(defs[key].default - firmware) < 1e-9,
        ("default mismatch for %s: config_defs %s, firmware %s")
            :format(key, defs[key].default, firmware))
end
local i_limit = pid.ki * pid.integral_error_lim
assert(math.abs(defs.pid_i_limit.default - i_limit) < 1e-9,
    ("default mismatch for pid_i_limit: config_defs %s, firmware ki * integral_error_lim = %s")
        :format(defs.pid_i_limit.default, i_limit))
assert(ramp_default,
    "cannot parse default_speed_ramp_rad_s2 from motor_tuning.h")
assert(math.abs(defs.speed_ramp.default - tonumber(ramp_default)) < 1e-9,
    ("default mismatch for speed_ramp: config_defs %s, firmware default_speed_ramp_rad_s2 = %s")
        :format(defs.speed_ramp.default, ramp_default))

print(("config_defs: ok (%d ids + %d retired holes, gains and ramp match the firmware defaults)")
    :format(count, holes))
os.exit(0)
