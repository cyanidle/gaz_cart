-- =============================================================================
--  Cyphal proof on Qt's virtualcan backend — no CAN hardware, no root.
--
--      radapter debug/cyphal_vcan.lua
--
--  Four simulated wheel modules (node ids 1..4, the cart's DIP ids) publish the
--  wheel-angle (7100+n) and wheel-rate (7200+n) topics, answer a config read
--  on the config-reply topic (4150+n) and echo a module command on the
--  command-reply topic (4250+n); the cart node (id 100) subscribes and
--  publishes the speed (4000+n, wheel rad/s), direct-voltage (4050+n),
--  config (4100+n) and command (4200+n) messages exactly as cart.lua does. The
--  real nodes/odo.lua is wired on top of it, so the odometry integration runs
--  for real. A raw CAN worker on the same virtual bus records what is actually
--  on the wire, so the CAN FD requirement is measured, not assumed.
-- =============================================================================

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local socket      = require "socket"
local config_defs = require "mods.config_defs"
local Rational    = require "mods.rational"
local odo_node    = require "nodes.odo"

local DEVICE = "gaz_cyphal_proof"
local WHEELS = { fl = 1, fr = 2, rl = 3, rr = 4 }
local PORT = {
    angle = 7100, velocity = 7200, speed_cmd = 4000,
    direct_cmd = 4050, config = 4100, config_reply = 4150,
    command = 4200, command_reply = 4250,
}
local CART_NODE = 100
local TRACK_WIDTH = 0.30
local WHEEL_RADIUS = 0.34 -- the cart's wheel radius, m; cart.lua owns the real one
local WHEEL_RAD_S = 1.0   -- wheel rate the simulated modules report, rad/s forward

local failures = {}
local function check(ok, what)
    if ok then
        print(("  ok   %s"):format(what))
    else
        print(("  FAIL %s"):format(what))
        failures[#failures + 1] = what
    end
end

-- The bus rate the firmware really runs: 1 Mbit nominal, 8 Mbit data (see
-- firmware/Src/fdcan.c). virtualcan ignores the numbers, but the FD flag has to
-- be on everywhere or the frames are classic and nothing multi-frame works.
local function new_can()
    return CAN {
        plugin = "virtualcan", device = DEVICE,
        bitrate = 1000000, data_bitrate = 8000000, can_fd = true,
    }
end

-- ---- the wire ----------------------------------------------------------------
local wire = new_can()
local frames = {}
pipe(wire, function(frame) frames[#frames + 1] = frame end)

-- ---- the cart side: cart.lua's port wiring, unchanged ------------------------
local subscribe, publish = {}, {}
for w, nid in pairs(WHEELS) do
    subscribe["trv_" .. w]  = { type = "uavcan.si.unit.angle.Scalar.1.0",      port = PORT.angle        + nid }
    subscribe["spd_" .. w]  = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.velocity     + nid }
    subscribe["cfgr_" .. w] = { type = "uavcan.primitive.array.Integer32.1.0", port = PORT.config_reply + nid }
    subscribe["mcmdr_" .. w] = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command_reply + nid }
    publish  ["cmd_" .. w]  = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.speed_cmd    + nid }
    publish  ["dir_" .. w]  = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.direct_cmd   + nid }
    publish  ["cfg_" .. w]  = { type = "uavcan.primitive.array.Integer32.1.0", port = PORT.config       + nid }
    publish  ["mcmd_" .. w]  = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command    + nid }
end

local cart = Cyphal {
    can = new_can(), node_id = CART_NODE,
    node_info = { name = "gaz-cart-vcan-proof", software_version = { major = 7, minor = 3 } },
    subscribe = subscribe, publish = publish,
}

local wheel_v = { fl = 0.0, fr = 0.0, rl = 0.0, rr = 0.0 }
local wheel_angle = { fl = 0.0, fr = 0.0, rl = 0.0, rr = 0.0 }
local config_reply = {} -- cfgr triples by wheel, for the read-back check
local command_reply = {} -- echoed module-command codes by wheel
local seen = { trv = 0, spd = 0 }
for w in pairs(WHEELS) do
    on(cart, "spd_" .. w, function(msg)
        wheel_v[w] = msg.value or 0.0
        seen.spd = seen.spd + 1
    end)
    on(cart, "trv_" .. w, function(msg)
        wheel_angle[w] = msg.radian or 0.0
        seen.trv = seen.trv + 1
    end)
    on(cart, "cfgr_" .. w, function(msg)
        local triple = msg.value
        if type(triple) ~= "table" and type(triple) ~= "userdata" then return end
        config_reply[w] = { triple[1], triple[2], triple[3] }
    end)
    on(cart, "mcmdr_" .. w, function(msg)
        command_reply[w] = msg.value
    end)
end

-- ---- the modules: what a wheel firmware publishes and accepts ----------------
local modules = {}
for w, nid in pairs(WHEELS) do
    local m = { wheel = w, node_id = nid, angle = 0.0, cmd = {}, dir = {}, cfg = {}, mcmd = {}, values = {} }
    m.node = Cyphal {
        can = new_can(),
        node_id = nid,
        publish = {
            angle    = { type = "uavcan.si.unit.angle.Scalar.1.0",      port = PORT.angle        + nid },
            velocity = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.velocity     + nid },
            reply    = { type = "uavcan.primitive.array.Integer32.1.0", port = PORT.config_reply + nid },
            mreply   = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command_reply + nid },
        },
        subscribe = {
            cmd  = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.speed_cmd  + nid },
            dir  = { type = "uavcan.primitive.scalar.Real32.1.0",   port = PORT.direct_cmd + nid },
            cfg  = { type = "uavcan.primitive.array.Integer32.1.0", port = PORT.config     + nid },
            mcmd = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command   + nid },
        },
    }
    on(m.node, "cmd", function(msg) m.cmd[#m.cmd + 1] = msg.value end)
    on(m.node, "dir", function(msg) m.dir[#m.dir + 1] = msg.value end)
    on(m.node, "mcmd", function(msg)
        -- a command echoes its code on the command-reply topic, negated when
        -- refused (firmware/App/app.cpp CommandSub); these modules never refuse
        m.mcmd[#m.mcmd + 1] = msg.value
        m.node { mreply = { value = msg.value } }
    end)
    on(m.node, "cfg", function(msg)
        local triple = msg.value
        m.cfg[#m.cfg + 1] = triple
        local id, num = triple[1], triple[2]
        if math.floor(num) == config_defs.READ_REQUEST_NUM then
            -- the read-request magic: answer with the live value on 4150+n,
            -- the same shape a write has (firmware/App/app.cpp ConfigSub)
            local rnum, rden = Rational.from_number(m.values[id] or 0.0)
            m.node { reply = { value = { id, rnum, rden } } }
        else
            m.values[id] = triple[2] / triple[3]
        end
    end)
    modules[nid] = m
end

-- every module reports the same forward wheel rate, so the cart should drive
-- straight (20 ms, the period nodes/odo.lua integrates over: a slower stream
-- would leave integration periods with no new angle, and the instantaneous
-- twist would alternate between the real speed and zero)
each(20, function()
    for _, m in pairs(modules) do
        m.angle = m.angle + WHEEL_RAD_S * 0.02
        m.node { angle = { radian = m.angle }, velocity = { value = WHEEL_RAD_S } }
    end
end)

-- ---- cart.lua's publish helpers, simplified copies (no stop organ, no log) ---
-- The speed command crosses the wire as wheel rad/s: the module owns the PID
-- and clamps the target to what its own rail can regulate, so nothing here
-- scales or normalizes it.
local function set_speed(wheel, value)
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do msg["cmd_" .. w] = { value = value } end
    else
        msg["cmd_" .. wheel] = { value = value }
    end
    cart(msg)
end

local function direct_voltage(wheel, volts)
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do msg["dir_" .. w] = { value = volts } end
    else
        msg["dir_" .. wheel] = { value = volts }
    end
    cart(msg)
end

local function set_config(wheel, id, value)
    local num, den = Rational.from_number(value)
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do msg["cfg_" .. w] = { value = { id, num, den } } end
    else
        msg["cfg_" .. wheel] = { value = { id, num, den } }
    end
    cart(msg)
end

-- One module command code (config_defs MODULE_CMD_*) to a wheel or all four,
-- exactly the way cart.lua's service channel sends it.
local function send_command(wheel, code)
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do msg["mcmd_" .. w] = { value = code } end
    else
        msg["mcmd_" .. wheel] = { value = code }
    end
    cart(msg)
end

-- ---- the real odometry node on top of it ------------------------------------
local odo = odo_node {
    track_width = TRACK_WIDTH,
    -- the module reports its wheel angle in rad; odometry integrates metres, so
    -- the cart's radius crosses it here exactly as cart.lua does
    travel = function()
        local t = {}
        for name in pairs(WHEELS) do
            t[name] = wheel_angle[name] * WHEEL_RADIUS
        end
        return t
    end,
    odo_period_ms = 20,
}

-- ---- telemetry up ------------------------------------------------------------
local t_start = socket.gettime()
sleep(2000)
print(("wheels reporting: %d angle / %d rate messages"):format(seen.trv, seen.spd))
check(seen.trv > 100 and seen.spd > 100, "all four modules' angle + wheel rate reach the cart")
check(math.abs(wheel_v.fl - WHEEL_RAD_S) < 1e-3, "wheel rate value decodes (fl = what the module sent)")
check(wheel_angle.fl > 1.0, "wheel angle accumulates (fl)")

local x, y, theta = odo:pose()
local v, omega = odo:velocity()
local elapsed = socket.gettime() - t_start
print(("odometry: x=%.3f y=%.3f theta=%.3f v=%.3f omega=%.3f over %.2f s")
    :format(x, y, theta, v, omega, elapsed))
check(x > 0.4 and math.abs(y) < 0.02 and math.abs(theta) < 0.05, "four equal wheels integrate to a straight line")
-- the per-period twist aliases against the 50 Hz stream (a period sees 0 or 2
-- steps), so the integrated pose is what has to match the wheel rate
check(math.abs(x / elapsed - WHEEL_RAD_S * WHEEL_RADIUS) < 0.03,
    ("the integrated pose advances at the wheel rate (%.3f m/s)"):format(x / elapsed))

-- ---- telemetry down: the cart's command topics ------------------------------
local target = 0.5
set_speed("fl", target)
direct_voltage("rl", 1.5)
set_config("fr", config_defs.pid_kp.id, 27.57)
sleep(500)

check(#modules[1].cmd > 0 and math.abs(modules[1].cmd[#modules[1].cmd] - target) < 1e-3,
    "speed command 4000+1 arrives in wheel rad/s")
check(#modules[1].cmd == 1 and #modules[2].cmd == 0,
    "a per-wheel command reaches that wheel only")
check(#modules[3].dir > 0 and math.abs(modules[3].dir[#modules[3].dir] - 1.5) < 1e-3,
    "direct voltage 4050+3 arrives in volts")
local cfg = modules[2].cfg[#modules[2].cfg]
check(cfg and math.floor(cfg[1]) == config_defs.pid_kp.id
    and math.abs(cfg[2] / cfg[3] - 27.57) < 1e-3,
    ("config 4100+2 arrives as {id, num, den} = %s"):format(cfg and table.concat(cfg, ", ") or "nil"))

-- ---- the config read-back: the write's magic numerator, answered on 4150+n --
-- The CAN tuner reads values back through the very command it writes with: a
-- config-set whose numerator is READ_REQUEST_NUM makes the module answer the
-- live value on its config-reply topic instead of applying anything.
set_config("fr", config_defs.pid_kp.id, config_defs.READ_REQUEST_VALUE)
sleep(500)
local reply = config_reply.fr
check(reply and math.floor(reply[1]) == config_defs.pid_kp.id
    and math.abs(reply[2] / reply[3] - 27.57) < 1e-3,
    ("config read 4150+2 answers the live value as {id, num, den} = %s")
        :format(reply and table.concat(reply, ", ") or "nil"))
check(#modules[2].cfg[#modules[2].cfg] > 0
    and modules[2].values[config_defs.pid_kp.id] == 27.57,
    "a read request is not a write: the live value is untouched")

-- ---- the module commands: one Integer32 code, echoed on 4250+n ---------------
-- Calibration and the driver reset ride the command topic as one Integer32 and
-- the module echoes the code back, so the cart's tuner gets its verdict.
send_command("all", config_defs.MODULE_CMD_RESET)
sleep(300)
local all_cmd = true
for _, m in pairs(modules) do
    if m.mcmd[#m.mcmd] ~= config_defs.MODULE_CMD_RESET then all_cmd = false end
end
check(all_cmd, "an all-wheel module command reaches every module")
send_command("fl", config_defs.MODULE_CMD_CALIBRATE)
send_command("rr", config_defs.MODULE_CMD_RESET)
sleep(500)
check(#modules[1].mcmd > 0 and modules[1].mcmd[#modules[1].mcmd] == config_defs.MODULE_CMD_CALIBRATE,
    "module command 4200+1 arrives as the calibrate code")
check(#modules[4].mcmd > 0 and modules[4].mcmd[#modules[4].mcmd] == config_defs.MODULE_CMD_RESET,
    "module command 4200+4 arrives as the reset code")
check(command_reply.fl == config_defs.MODULE_CMD_CALIBRATE,
    "the calibrate code is echoed on 4250+1")
check(command_reply.rr == config_defs.MODULE_CMD_RESET,
    "the reset code is echoed on 4250+4")

set_speed("all", 0.0)
sleep(300)
local all_reached = true
for _, m in pairs(modules) do
    if m.cmd[#m.cmd] ~= 0.0 then all_reached = false end
end
check(all_reached, "an all-wheel command reaches every module")

-- ---- Cyphal itself: multi-frame transfers in both directions ---------------
-- the answer has to carry the server's node info, not just arrive: GetInfo's
-- request extent is zero, and a response subscription sized from it truncates
-- the payload to defaults
local res, err = modules[1].node:Request(
    { type = "uavcan.node.GetInfo.1.0", server = CART_NODE, port = 430 }, {}):await()
check(res ~= nil and err == nil, ("module->cart GetInfo answered (%s)"):format(tostring(err)))
check(res and res.name == "gaz-cart-vcan-proof",
    ("GetInfo carries the node name (%s)"):format(res and tostring(res.name) or "no answer"))
check(res and res.software_version and res.software_version.major == 7
    and res.software_version.minor == 3, "GetInfo carries the software version")
local res2, err2 = cart:Request(
    { type = "uavcan.node.GetInfo.1.0", server = 2, port = 430 }, {}):await()
check(res2 ~= nil and err2 == nil, ("cart->module GetInfo answered (%s)"):format(tostring(err2)))

-- ---- what is really on the wire --------------------------------------------
local fd, fd_brs, big, classic = 0, 0, 0, 0
for _, f in ipairs(frames) do
    if f.can_fd then
        fd = fd + 1
        if f.bitrate_switch then fd_brs = fd_brs + 1 end
        if #f.payload > 8 then big = big + 1 end
    else
        classic = classic + 1
    end
end
print(("%d frames on the wire: %d FD (%d with BRS, %d longer than 8 bytes), %d classic")
    :format(#frames, fd, fd_brs, big, classic))
check(#frames > 200, "the bus carries traffic")
check(fd > 0, "Cyphal frames carry the FD flag")
check(fd_brs > 0, "Cyphal frames use the FD data phase (BRS)")
check(big > 0, "multi-frame transfers happen (GetInfo responses exceed one classic frame)")
check(classic == 0, "no classic frame is emitted by the Cyphal workers")

print()
if #failures == 0 then
    print("cyphal_vcan: ok")
    os.exit(0)
end
print(("cyphal_vcan: %d FAILED"):format(#failures))
for _, what in ipairs(failures) do print("  - " .. what) end
os.exit(1)
