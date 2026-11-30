-- =============================================================================
--  Cart runtime — drives the four wheel modules over Cyphal and integrates
--  differential-drive odometry. Run on the Raspberry Pi:
--
--      radapter cart.lua
--
--  It also opens the control websocket (WS_PORT, teleop) and the service
--  websocket (SERVICE_PORT) that gui.lua's tuner — running on another host —
--  uses to tune each module's runtime config live, and serves the browser GUI
--  (WEBUI_HTTP_PORT — the shared ui/Shell/CartTabs.qml over the panels in
--  ui/Panel/) from this process, so
--  `radapter cart.lua can0` is the whole stack, page included. The page and its
--  json hub bind every interface by default; `webui-host=127.0.0.1` keeps them
--  on the cart itself, and `no-webui=1` leaves the page out (a bring-up that
--  wants no listeners beyond the cart's own).
--
--      radapter cart.lua can0 webui-host=127.0.0.1
--      radapter cart.lua can0 no-webui=1
--      radapter cart.lua can0 sim=1        (simulated robot + lidar, no hardware)
--
--  Four sources may drive the cart: the nav planner, the GUI keyboard teleop,
--  the Universal RC Joystick (JOYSTICK) and the optional ROS bridge. mods/
--  drive_mux.lua lets exactly one of them own the wheels, and the joystick's
--  stop organ (the slider at its low extreme) gates all of them.
-- =============================================================================

local config_defs = require "mods.config_defs"
local Odometry   = require "mods.odometry"
local DiffDrive  = require "mods.diff_drive"
local DriveMux   = require "mods.drive_mux"
local TeleopSwitch = require "mods.teleop_switch"
local JoystickAxes = require "mods.joystick_axes"
local Rational   = require "mods.rational"
local socket     = require "socket"

-- ---- Tunables --------------------------------------------------------------

local CAN_DEVICE    = args[1] or "can0"   -- socketcan interface the modules sit on
local ROS_PLUGIN_DIR = args[2]  -- optional: dir with radapter_ros; enables ROS cmd_vel
local no_webui      = get_arg("no-webui", "0") -- ("1": do not serve the browser page)
assert(no_webui == "0" or no_webui == "1",
    ("no-webui expects 1 or 0, got '%s'"):format(tostring(no_webui)))
local NO_WEBUI      = no_webui == "1"
local WEBUI_HOST    = get_arg("webui-host", "0.0.0.0") -- address the page and the hub bind to
-- Simulated robot and lidar instead of hardware: `sim=1` (the GAZ_SIM=1
-- environment variable says the same, for a launcher that cannot pass args).
local sim           = get_arg("sim", os.getenv("GAZ_SIM") == "1" and "1" or "0")
check_args { ["no-webui"] = true, ["webui-host"] = true, ["sim"] = true }
assert(sim == "0" or sim == "1", ("sim expects 1 or 0, got '%s'"):format(tostring(sim)))
local SIM           = sim == "1"
local NODE_ID       = 100       -- this Pi's Cyphal node id
local WS_PORT       = 6080     -- control websocket: teleop and the cart state (gui.lua)
local SERVICE_PORT  = 6081     -- diagnostic/control websocket (nodes/service.lua)
local WEBUI_HTTP_PORT = 8080   -- browser GUI page (mods/webui.lua), same process
local WEBUI_GUI_PORT  = 6082   -- json hub the browser pages connect to
local WEBUI_WHEEL   = "fl"     -- wheel the page's tuner starts on
local SEND_DEFAULTS = false    -- push config_defs defaults to every module at boot
local TELEOP_MODE   = "auto"   -- "auto": joystick when it reports, else the GUI keyboard
local TRACK_WIDTH   = 0.44     -- distance between left and right wheels, m
local WHEEL_RADIUS  = 0.34     -- wheel radius, m: the one place the cart knows it
local ODO_PERIOD_MS = 20       -- odometry integration period
-- Full-scale speeds. Wheel modules take a wheel-rate command in rad/s and clamp
-- it to what their own rail can regulate, so the cart's top speed lives here
-- alone: it maps the normalized -1..1 twist sources onto linear m/s, and the
-- per-wheel command follows as (m/s / WHEEL_RADIUS). The turn limit follows
-- from the track width at that speed.
local MAX_LIN_SPD  = 0.5    -- m/s at full forward command (v = 1.0)
local MAX_ROT_SPD  = 2 * MAX_LIN_SPD / TRACK_WIDTH  -- rad/s at full turn command (omega = 1.0)
local MAX_WHEEL_RAD_S = MAX_LIN_SPD / WHEEL_RADIUS  -- rad/s a normalized 1.0 wheel command means
local JOYSTICK     = nil --"/dev/hidraw0"     -- hidraw node of the URCJ, e.g. "/dev/hidraw5"; nil = no joystick
local SIM_START_X  = 0.5     -- initial sim robot x, m
local SIM_START_Y  = 0.5     -- initial sim robot y, m
local REAL_WHEEL_TRAVEL_STDDEV = 0.001 -- per-wheel travel 1-sigma per odometry period, m
local SIM_WHEEL_TRAVEL_STDDEV  = 0.0   -- deterministic mocked encoders
-- Plugin names, not paths: radapter resolves a short name next to its own
-- binary, in <bindir>/plugins, then /usr/lib/radapter/plugins, so the same
-- cart.lua runs both from a build tree (build/bin) and from an install.
local FRAMES_PLUGIN = "gaz_frames"

-- Plugin workers remain opaque implementation details of nodes/nav.lua. Their
-- names and full plugin-native config are declarative here, next to the rest
-- of deployment setup. Nested fields override the node defaults.
---@type NavPluginPaths
local NAV_PLUGINS = {
    frames = FRAMES_PLUGIN,
    nav = "gaz_nav",
    slam = "gaz_slam",
}
---@type NavPluginWorkers
local NAV_WORKERS = {
    -- lidar = { serial = { port = "/dev/ttyUSB0" } }, -- real robot example
    -- slam = { mapper = { do_loop_closing = true } },
}

-- Wheel module node ids (set by each module's DIP switches).  Keys are the
-- wheel names used throughout the script; values are Cyphal node ids.
local WHEELS = { fl = 4, fr = 1, rl = 3, rr = 2 }

-- Cyphal port bases (see AGENTS.md / app.cpp). Per-module port = base + node id.
local PORT = {
    angle         = 7100,  -- module -> Pi, accumulated wheel angle since boot, rad
    velocity      = 7200,  -- module -> Pi, wheel angular velocity, rad/s
    speed_cmd     = 4000,  -- Pi -> module, wheel speed command, rad/s
    direct_cmd    = 4050,  -- Pi -> module, open-loop voltage (V), bench debug only
    config        = 4100,  -- Pi -> module, { id, num, den }
    config_reply  = 4150,  -- module -> Pi, { id, num, den } answering a read request
    command       = 4200,  -- Pi -> module, module command code (see config_defs MODULE_CMD_*)
    command_reply = 4250,  -- module -> Pi, the echoed command code, negated on refusal
}

-- The values a wheel boots with are mods/config_defs.lua's defaults: the same
-- numbers the GUI shows and the firmware compiles in, so there is one place to
-- change a wheel parameter instead of three.

-- ---- CAN + Cyphal ----------------------------------------------------------

-- The wheel modules transmit Cyphal over CAN FD (see firmware/Src/fdcan.c:
-- FDCAN_FRAME_FD_BRS, 1 Mbit nominal / 8 Mbit data). A classic socket silently
-- drops FD frames — the modules' telemetry then looks dead while their heartbeats
-- (classic, from this Pi) still arrive — so can_fd is what makes 7100/7200 real.

-- The bus and the Cyphal worker, unless the cart is simulated: `sim=1` mocks the
-- motors and the lidar, so there is no module to open and nothing to hear from.
-- The stub keeps every command site unchanged (`cyphal{…}` still drops the
-- message) and lets the whole stack run on a machine with no CAN interface at
-- all.
---@type Worker<CartCyphalInput, CartCyphalOutput>|fun(msg: table)
local cyphal
if SIM then
    cyphal = function() end
else
    local can = CAN { plugin = "socketcan", device = CAN_DEVICE, can_fd = true }

    local subscribe, publish = {}, {}
    for w, nid in pairs(WHEELS) do
        subscribe["trv_" .. w] = { type = "uavcan.si.unit.angle.Scalar.1.0",        port = PORT.angle        + nid }
        subscribe["spd_" .. w] = { type = "uavcan.primitive.scalar.Real32.1.0",     port = PORT.velocity     + nid }
        subscribe["cfgr_" .. w] = { type = "uavcan.primitive.array.Integer32.1.0",  port = PORT.config_reply + nid }
        subscribe["mcmdr_" .. w] = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command_reply + nid }
        publish  ["cmd_" .. w] = { type = "uavcan.primitive.scalar.Real32.1.0",     port = PORT.speed_cmd    + nid }
        publish  ["dir_" .. w] = { type = "uavcan.primitive.scalar.Real32.1.0",     port = PORT.direct_cmd   + nid }
        publish  ["cfg_" .. w] = { type = "uavcan.primitive.array.Integer32.1.0",   port = PORT.config       + nid }
        publish  ["mcmd_" .. w] = { type = "uavcan.primitive.scalar.Integer32.1.0", port = PORT.command      + nid }
    end

    cyphal = Cyphal {
        can       = can,
        node_id   = NODE_ID,
        subscribe = subscribe,
        publish   = publish,
    }
end

-- latest wheel angular velocity (rad/s), refreshed from Cyphal
local wheel_v = { fl = 0.0, fr = 0.0, rl = 0.0, rr = 0.0 }
-- latest absolute wheel angle (rad since the module booted), refreshed from Cyphal
local wheel_angle = { fl = 0.0, fr = 0.0, rl = 0.0, rr = 0.0 }
if not SIM then
    for w in pairs(WHEELS) do
        on(cyphal, "spd_" .. w, function(msg)
            wheel_v[w] = msg.value or 0.0
        end)
        on(cyphal, "trv_" .. w, function(msg)
            wheel_angle[w] = msg.radian or 0.0
        end)
    end
end

-- ---- Driving ---------------------------------------------------------------

-- Per-wheel speed targets (wheel rad/s), set by the GUI or programmatically.
-- The module clamps whatever arrives to the rate its own rail can regulate, so
-- no limiter is duplicated here.
local wheel_tgt = { fl = 0.0, fr = 0.0, rl = 0.0, rr = 0.0 }

-- Set by the drive arbiter below: while the joystick's stop organ is engaged
-- the per-wheel debug paths refuse to spin the motors too.
local stop_engaged = false

--- Set target speed for one wheel or all four, and publish to Cyphal.
---@param wheel string? wheel name ("fl".."rr") or "all"
---@param value number target wheel speed, rad/s
local function set_speed(wheel, value)
    if stop_engaged and value ~= 0 then
        log.warn("set_speed {} ignored: the joystick stop organ gates the wheels", value)
        return
    end
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do
            wheel_tgt[w] = value
            msg["cmd_" .. w] = { value = value }
        end
    else
        wheel_tgt[wheel] = value
        msg["cmd_" .. wheel] = { value = value }
    end
    log.info("set_speed {} rad/s -> {}", value, wheel or "all")
    cyphal(msg)
end

--- Publish a body twist to the wheels.  v (-1..1) and omega (-1..1) are
--  normalised and clamped, then scaled by MAX_LIN_SPD / MAX_ROT_SPD to physical
--  units.  In sim mode the twist is integrated into a local Odometry instance
--  (mocked motors); in real mode it is published to Cyphal.
local sim_last_t = socket.gettime()
load_plugin(FRAMES_PLUGIN)
local frames = Frames { name = "frames" }
local sim_odo = Odometry.new {
    trackWidth = TRACK_WIDTH,
    wheelTravelStdDev = SIM_WHEEL_TRAVEL_STDDEV,
    frames = frames,
}
sim_odo:reset { x = SIM_START_X, y = SIM_START_Y, theta = 0, timestamp = sim_last_t }

-- Mock encoders: commanded wheel speeds integrate into the same absolute
-- per-wheel angle the modules report, so both paths feed odometry identically
-- (the simulated drive below accumulates `wheel_angle`).

-- The wheels themselves, reachable only through the source arbiter below.
local hw_drive
if SIM then
    hw_drive = function(v, omega)
        local wheel = DiffDrive.wheels(v, omega, {
            track_width = TRACK_WIDTH, max_linear = MAX_LIN_SPD, max_angular = MAX_ROT_SPD,
        })
        local now = socket.gettime()
        local dt = now - sim_last_t
        if dt <= 0 then return end
        sim_last_t = now
        if dt > 0.5 then dt = 0.05 end
        local d = {}
        for w in pairs(WHEELS) do
            -- DiffDrive works in body m/s; a wheel command carries its side's
            -- sign and the travel odometry wants is the body's, hence the same
            -- sign again
            local rate = wheel[w] / WHEEL_RADIUS
            d[w] = DiffDrive.bodyTravel(w, wheel[w]) * dt
            -- Mocked modules: ideal motors, so the tuning chart and the wheel
            -- telemetry show what the cart was asked for instead of nothing.
            wheel_tgt[w] = rate
            wheel_v[w] = rate
            wheel_angle[w] = wheel_angle[w] + rate * dt
        end
        sim_odo:update(d.fl, d.fr, d.rl, d.rr, dt, now)
    end
else
    hw_drive = function(v, omega)
        local wheel = DiffDrive.wheels(v, omega, {
            track_width = TRACK_WIDTH, max_linear = MAX_LIN_SPD, max_angular = MAX_ROT_SPD,
        })
        -- The twist sources are normalized; DiffDrive turns them into physical
        -- body m/s, and the command crosses the wire as wheel rad/s.
        wheel_tgt.fl, wheel_tgt.rl = wheel.fl / WHEEL_RADIUS, wheel.rl / WHEEL_RADIUS
        wheel_tgt.fr, wheel_tgt.rr = wheel.fr / WHEEL_RADIUS, wheel.rr / WHEEL_RADIUS
        cyphal {
            cmd_fl = { value = wheel_tgt.fl },
            cmd_rl = { value = wheel_tgt.rl },
            cmd_fr = { value = wheel_tgt.fr },
            cmd_rr = { value = wheel_tgt.rr },
        }
    end
end

--- Open-loop voltage to one wheel ("fl".."rr") or "all". Bench/tuner command
--- only, carried by the service channel — the cart's own drive path never uses
--- it; a nonzero speed command releases the voltage inside the module.
local function direct_voltage(wheel, volts)
    if stop_engaged and volts ~= 0 then
        log.warn("direct_voltage {} V ignored: the joystick stop organ gates the wheels", volts)
        return
    end
    log.info("direct_voltage {}V -> {}", volts, wheel or "all")
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do
            cyphal { ["dir_" .. w] = { value = volts } }
        end
    else
        cyphal { ["dir_" .. wheel] = { value = volts } }
    end
end

-- ---- Config over Cyphal ----------------------------------------------------

-- config_defs is keyed by parameter key; index it by id for lookups and stash
-- the key on each entry so we can log/report it.
local config_by_id = {}
for key, c in pairs(config_defs) do
    if type(c) == "table" then
        c.key = key
        config_by_id[c.id] = c
    end
end

--- Push one config value (selected by id) to a wheel ("fl".."rr") or "all".
local function set_config(wheel, id, value)
    local def = config_by_id[id]
    if not def then
        log.warn("set_config: unknown config id {}", id)
        return
    end
    local num, den = Rational.from_number(value)
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do
            cyphal { ["cfg_" .. w] = { value = { id, num, den } } }
        end
    else
        cyphal { ["cfg_" .. wheel] = { value = { id, num, den } } }
    end
    log.info("config '{}' = {} -> {}", def.key, value, wheel or "all")
end

--- Send a module command (a code from config_defs MODULE_CMD_*: calibration,
--- driver reset) to one wheel or all four. The module echoes the code on its
--- command-reply topic, negated when it refused; the forward below hands that
--- verdict to the service channel.
---@param wheel string? wheel name ("fl".."rr") or "all"
---@param code integer MODULE_CMD_* code
local function module_command(wheel, code)
    local msg = {}
    if not wheel or wheel == "all" then
        for w in pairs(WHEELS) do
            msg["mcmd_" .. w] = { value = code }
        end
    else
        msg["mcmd_" .. wheel] = { value = code }
    end
    log.info("module command {} -> {}", code, wheel or "all")
    cyphal(msg)
end

-- ---- Config-GUI websocket --------------------------------------------------

local ws = WebsocketServer {
    name = "main_ws",
    port = WS_PORT,
    protocol = "msgpack"
}

-- Push every runtime parameter over Cyphal using the shared defaults, lowest id
-- first.
local function send_initial_config()
    local entries = {}
    for _, def in pairs(config_defs) do
        if type(def) == "table" then entries[#entries + 1] = def end
    end
    table.sort(entries, function(a, b) return a.id < b.id end)
    for _, def in ipairs(entries) do
        set_config("all", def.id, def.default)
    end
end

-- Modules keep their own tuning in EEPROM, so a module that was already
-- configured boots with what it was last tuned to; pushing the defaults here
-- would silently undo that. SEND_DEFAULTS forces a known state for bring-up.
if SEND_DEFAULTS then
    send_initial_config()
else
    log.info("modules keep their stored tuning; SEND_DEFAULTS = false")
end
-- Every source tags its commands with its own name so the arbiter can keep one
-- of them in control; the accepted command is mirrored to the GUI's teleop tab,
-- which therefore shows the joystick's twist just as it shows its own keys'.

local teleop_model = branch(ws, "teleop")

local blocked = {} -- sources whose command the stop organ dropped, per stop episode
local last_source

local function publish_drive(state)
    local was_stopped = stop_engaged
    stop_engaged = state.stopped
    if not state.stopped and next(blocked) then blocked = {} end
    -- Engaging the stop organ must take every wheel down, including one a bench
    -- command left under open-loop voltage: that path refuses new nonzero
    -- commands while stopped, but the module would keep driving on the old one.
    if state.stopped and not was_stopped then
        direct_voltage("all", 0.0)
    end
    if state.source ~= last_source then
        if state.source then
            log.info("drive: '{}' has the wheels", state.source)
        else
            log.debug("drive: wheels released")
        end
        last_source = state.source
    end
    teleop_model {
        v = state.v,
        omega = state.omega,
        source = state.source or "none",
        stopped = state.stopped,
    }
end

local mux = DriveMux.new { apply = hw_drive, on_state = publish_drive }

local bench_wheel -- wheel driving alone in bench mode, nil when the cart drives
local single_wheel -- defined with the bench mode below, needed by drive()

---@param v number normalized forward command, -1..1
---@param omega number normalized yaw command, -1..1
---@param source string drive source: "nav", "teleop", "joystick" or "ros"
local function drive(v, omega, source)
    -- A real body twist leaves the single-wheel bench mode; a neutral stream
    -- (the joystick at rest, the keyboard tab's 20 Hz idle tick) does not.
    if bench_wheel and (v ~= 0.0 or omega ~= 0.0) then single_wheel(nil) end
    local applied, reason = mux:command(source, v, omega)
    if applied or reason ~= "stopped" then return end
    if v == 0.0 and omega == 0.0 then return end
    if blocked[source] then return end
    blocked[source] = true
    log.warn("drive: '{}' command ignored, the joystick stop switch gates the wheels", source)
end

-- ---- Operator input ---------------------------------------------------------
-- The joystick and the GUI's WASD window would otherwise alternate ownership of
-- the wheels command by command (the arbiter hands the wheels to whichever of
-- them last asked for a non-zero twist). mods/teleop_switch.lua picks one of
-- them up front: the stick while it reports, the keyboard otherwise, and
-- TELEOP_MODE can force either. The choice is mirrored to the teleop tab.

local joystick_status = {
    receiving = false, axes = {}, stopped = false, calibrated = true, age_ms = 0,
}

local select_source = TeleopSwitch.new {
    mode = TELEOP_MODE,
    has_joystick = JOYSTICK ~= nil and TELEOP_MODE ~= "keyboard",
    on_change = function(source, previous)
        log.info("operator input: {} -> {}", previous, source)
        teleop_model { operator = source }
    end,
}

local keyboard_blocked, joystick_blocked

---Ask the switch whether the operator input a source carries is live, warning
---once per takeover instead of silently dropping every command.
---@param wanted string "keyboard" or "joystick"
---@return boolean
local function operator_active(wanted)
    if select_source:allows(wanted) then
        if wanted == "keyboard" then keyboard_blocked = false else joystick_blocked = false end
        return true
    end
    if wanted == "keyboard" and not keyboard_blocked then
        keyboard_blocked = true
        log.warn("keyboard teleop ignored: the operator input belongs to '{}' (TELEOP_MODE={})",
            select_source:active(), TELEOP_MODE)
    elseif wanted == "joystick" and not joystick_blocked then
        joystick_blocked = true
        log.warn("joystick ignored: the operator input belongs to '{}' (TELEOP_MODE={})",
            select_source:active(), TELEOP_MODE)
    end
    return false
end

-- ---- Single-wheel bench mode ------------------------------------------------
-- One wheel driven on its own, with the other three parked. The GUI's teleop
-- tab asks for it, and so does the service channel; it is how a module is
-- brought up on the bench without the cart having to drive. drive() above
-- leaves the mode as soon as a real body twist arrives.

---Drive exactly one wheel, parking the others the first time that wheel is used.
---@param wheel string? wheel name, nil/"" leaves the mode
---@param rad_s number target wheel speed, rad/s
function single_wheel(wheel, rad_s)
    if not wheel or wheel == "" or wheel == "none" then
        if bench_wheel then
            set_speed("all", 0.0)
            log.info("single-wheel bench mode: off")
            bench_wheel = nil
        end
        return
    end
    assert(WHEELS[wheel], ("unknown wheel '%s' (expected fl/fr/rl/rr)"):format(tostring(wheel)))
    if wheel ~= bench_wheel then
        for name in pairs(WHEELS) do
            if name ~= wheel then set_speed(name, 0.0) end
        end
        bench_wheel = wheel
        log.info("single-wheel bench mode: {}", wheel)
    end
    set_speed(wheel, rad_s or 0.0)
end

-- ---- Nodes -------------------------------------------------------------------
-- Each node is a module returning a single setup function. It gets everything
-- hardware-tied or externally configurable through its config table, including
-- `model` — a node() worker exchanging unwrapped messages with the GUI
-- websocket under the node's namespace (mirrors the views' model.branch() keys).

local odo = require "nodes.odo" {
    track_width = TRACK_WIDTH,
    -- odometry integrates metres of travel: the module's wheel angle (rad)
    -- since boot crosses into metres here, through the radius the cart owns, and
    -- the side's own sign turns it into travel along +x
    travel = function()
        local t = {}
        for name in pairs(WHEELS) do
            t[name] = DiffDrive.bodyTravel(name, wheel_angle[name] * WHEEL_RADIUS)
        end
        return t
    end,
    odo_period_ms = ODO_PERIOD_MS,
    wheel_travel_stddev = REAL_WHEEL_TRAVEL_STDDEV,
    frames = frames,
}

-- SIM-aware pose: returns simulated (mocked-motor) pose or real odometry.
local function pose()
    if SIM then
        return sim_odo:pose()
    else
        return odo:pose()
    end
end

-- Full timestamped odometry is the localization/navigation state source.
-- pose() remains available for callers that only need the legacy tuple.
local function odometry()
    if SIM then
        return sim_odo:odometry()
    else
        return odo:odometry()
    end
end

require "nodes.nav" {
    model = branch(ws, "nav"),
    sim   = SIM,
    drive = function(v, omega) drive(v, omega, "nav") end,
    pose  = pose,
    odometry = odometry,
    frames = frames,
    plugins = NAV_PLUGINS,
    workers = NAV_WORKERS,
}

-- Keyboard teleop from the GUI: only while the switch says the operator input
-- is the keyboard (the joystick takes it over while it reports).
require "nodes.teleop" {
    model = teleop_model,
    drive = function(v, omega)
        if not operator_active("keyboard") then return end
        drive(v, omega, "teleop")
    end,
    -- the bench tab commands a fraction of the cart's top wheel rate; the
    -- service channel and the tuner below speak module units (rad/s) directly
    wheel = function(wheel, fraction)
        single_wheel(wheel, (fraction or 0.0) * MAX_WHEEL_RAD_S)
    end,
}

-- Joystick teleop: the Universal RC Joystick drives the cart, the same stop
-- organ as the bench script debug/motor.lua latches and releases it. Axis and
-- threshold defaults live in the node; the hidraw node is the JOYSTICK tunable.
-- The signs are the HID → REP-103 conversion (mods/joystick_axes.lua says why,
-- tests/joystick_axes.lua pins it against the drive kinematics). The node also
-- reports its axes and stop state, which feeds the switch and the service channel.
if JOYSTICK and TELEOP_MODE ~= "keyboard" then
    require "nodes.joystick" {
        path = JOYSTICK,
        invert_throttle = JoystickAxes.CART_INVERT.throttle,
        invert_steer = JoystickAxes.CART_INVERT.steer,
        drive = function(v, omega)
            if operator_active("joystick") then
                drive(v, omega, "joystick")
            end
        end,
        stop = function(stopped) mux:set_stopped(stopped) end,
        on_status = function(status)
            joystick_status = status
            select_source:joystick_reporting(status.receiving)
        end,
    }
end

-- Optional external drive source: a ROS 2 stack publishing cmd_vel (Twist).
-- Only one of this and the internal nav planner should run at a time.
if ROS_PLUGIN_DIR then
    require "nodes.ros" {
        drive = function(v, omega) drive(v, omega, "ros") end,
        plugin_dir = ROS_PLUGIN_DIR,
    }
end

-- ---- Service channel ---------------------------------------------------------
-- A second websocket with the complete runtime state and every command, for
-- bench bring-up and remote diagnosis. The operator GUI drives the cart over
-- the control channel above; its tune window is the one client here, because
-- this is the only channel that takes a single-wheel speed and a direct voltage.

local service_ws = WebsocketServer {
    name = "service_ws",
    port = SERVICE_PORT,
    protocol = "msgpack",
}

---@return table complete runtime snapshot published on the service channel
local function service_state()
    local wheels = {}
    for name in pairs(WHEELS) do
        wheels[name] = {
            tgt = wheel_tgt[name],   -- rad/s
            act = wheel_v[name],     -- rad/s
            angle = wheel_angle[name], -- rad since module boot
        }
    end
    local odom = odometry()
    return {
        sim = SIM,
        wheels = wheels,
        mux = mux:state(),
        operator = select_source:active(),
        teleop_mode = TELEOP_MODE,
        bench_wheel = bench_wheel or "none",
        joystick = joystick_status,
        odom = {
            x = odom.pose.x, y = odom.pose.y, theta = odom.pose.theta,
            v = odom.twist.linear, omega = odom.twist.angular,
        },
    }
end

require "nodes.service" {
    model = service_ws,
    state = service_state,
    drive = function(v, omega)
        drive(v, omega, "service")
    end,
    single_wheel = single_wheel,
    set_speed = set_speed,
    set_config = set_config,
    module_command = module_command,
    direct_voltage = direct_voltage,
    stop = function(stopped) mux:set_stopped(stopped) end,
}

-- A config read request (a config write whose numerator is the READ magic)
-- makes the module answer with the live value of that id on its config-reply
-- topic. Forward the answer to the service channel as { config = … } so the
-- CAN tuner sees the same read-back the serial one gets from `G`.
-- (Nothing answers in sim mode: there are no modules on the bus.)
if not SIM then
    for w in pairs(WHEELS) do
        on(cyphal, "cfgr_" .. w, function(msg)
            local triple = msg.value
            if type(triple) ~= "table" and type(triple) ~= "userdata" then return end
            local id, num, den = triple[1], triple[2], triple[3]
            if not (id and num and den and den ~= 0) then
                log.warn("config reply on {} has a malformed triple", w)
                return
            end
            local value = num / den
            log.info("config reply: {} id {} = {}", w, id, value)
            service_ws { config = { wheel = w, id = math.floor(id), value = value } }
        end)
    end
end

--- A module command reply echoes the command code, negated when the module
--- refused (calibration on a fault-parked bridge, a reset the backend could
--- not complete). Forward the verdict to the service channel as
--- { command = … } so the CAN tuner can surface it like the serial one does
--- from its A=/Z= lines.
if not SIM then
    for w in pairs(WHEELS) do
        on(cyphal, "mcmdr_" .. w, function(msg)
            local code = tonumber(msg.value) or 0
            log.info("command reply: {} code {}", w, code)
            service_ws { command = { wheel = w, code = math.floor(code), ok = code > 0 } }
        end)
    end
end

-- ---- Browser GUI -------------------------------------------------------------
-- The page is the shared ui/Shell/CartTabs.qml — a tab bar over
-- ui/Panel/TunerPanel.qml and ui/Panel/DiagPanel.qml, the very files the desktop
-- windows host. mods/webui.lua serves it and bridges it to the two
-- websockets above over loopback, so one command on the Pi is the whole stack
-- and the page takes exactly the path a remote one does. It is the only web GUI
-- entry point (the page is useless without the cart); no-webui=1 leaves it out.

if NO_WEBUI then
    log.info("web GUI: off (no-webui=1)")
else
    local webui = require "mods.webui"
    webui.start {
        service = "ws://127.0.0.1:" .. SERVICE_PORT,
        control = "ws://127.0.0.1:" .. WS_PORT,
        http = WEBUI_HTTP_PORT,
        gui = WEBUI_GUI_PORT,
        host = WEBUI_HOST,
        wheel = WEBUI_WHEEL,
    }
end

log.info("cart up: node {} on {}, ws on :{} (service :{})", NODE_ID, CAN_DEVICE, WS_PORT, SERVICE_PORT)
