-- Browser-bridge proof of webgui.lua: the real script (loaded with dofile so
-- its argument parsing and worker wiring run for real) hosts the tuner for
-- browsers, against a fake cart service channel served in this process — no
-- hardware, no display, no actual browser. The "browser" is a json
-- WebsocketClient speaking the same messages the web UI sends.
--
--     build/bin/radapter tests/webgui_bridge.lua
--
-- Covers what the bridge must do: serve the static UI over HTTP, hand a
-- freshly connected page the whole model state (a page reload lands on the
-- current parameters), carry the view's message shapes to the service channel
-- ({set={id,value}}, {target=…}, {calibrate=…}, {readback=…}, {open="diag"},
-- {lang=…}), and flow the answers back as model pushes — the read-back
-- re-labeling the parameter rows, the command verdict as a status line, the
-- state snapshot as a chart sample. A second client that connects late must
-- get the same state, because any page can be reloaded at any time.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local socket      = require "socket"
local config_defs = require "mods.config_defs"

local REPO        = SCRIPT_DIR .. "/.."
local SERVICE_PORT, GUI_PORT, HTTP_PORT = 16181, 16182, 16183

-- ---- fake cart service channel (what cart.lua's nodes/service.lua does) ----

local received = {}
local service = WebsocketServer { name = "fake_cart", port = SERVICE_PORT, protocol = "msgpack" }
pipe(service, function(msg)
    local cmd = json_decode(tostring(msg))
    received[#received + 1] = cmd
    log.info("cart service <- {}", msg)
    -- a magic config value is a read request: answer it like a module does
    if cmd.action == "config" and tonumber(cmd.value) == config_defs.READ_REQUEST_VALUE then
        service { config = { wheel = cmd.wheel or "fl", id = cmd.id, value = 3.0 } }
        return
    end
    if cmd.action == "command" then
        service { command = { wheel = cmd.wheel or "fl", code = cmd.code, ok = true } }
        return
    end
    service {
        state = {
            wheels = {
                fl = { tgt = 0.2, act = 0.18, angle = 1.0 },
                fr = { tgt = 0.0, act = 0.0, angle = 0.0 },
                rl = { tgt = 0.0, act = 0.0, angle = 0.0 },
                rr = { tgt = 0.0, act = 0.0, angle = 0.0 },
            },
        },
    }
end)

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

-- ---- the script under test ---------------------------------------------------

-- a throwaway web root: webgui.lua refuses to start without a built UI
local webroot = os.tmpname()
os.remove(webroot)
local lfs = require "lfs"
assert(lfs.mkdir(webroot), "cannot mkdir " .. webroot)
local page = assert(io.open(webroot .. "/index.html", "w"))
page:write("<html>webgui bridge test</html>")
page:close()

-- webgui.lua parses the global `args` and resolves a relative web root against
-- SCRIPT_DIR, so point both at this run before loading it
local saved_args, saved_dir = args, SCRIPT_DIR
args = {
    ("service=ws://127.0.0.1:%d"):format(SERVICE_PORT),
    ("gui=%d"):format(GUI_PORT),
    ("http=%d"):format(HTTP_PORT),
    "wheel=fl",
    "web=" .. webroot,
}
SCRIPT_DIR = REPO
dofile(REPO .. "/webgui.lua")
args, SCRIPT_DIR = saved_args, saved_dir

-- ---- the browser -------------------------------------------------------------

local pushes = {}
local function find_push(ns, field)
    for i = #pushes, 1, -1 do
        local msg = pushes[i]
        local inner = msg[ns]
        if inner and (field == nil or inner[field] ~= nil) then return inner end
    end
    return nil
end

local function find_param(list, id)
    for _, param in ipairs(list) do
        if param.id == id then return param end
    end
    return nil
end

local function wait_for(what, fn)
    local deadline = socket.gettime() + 5
    while socket.gettime() < deadline do
        local ok, res = pcall(fn)
        if ok and res ~= nil then return res end
        sleep(100)
    end
    error("webgui_bridge: timed out waiting for " .. what, 2)
end

local checks = {
    served = true, initial = true, params_ru = true, set = true,
    readback = true, wheel_target = true, calibrate = true,
    diag_window = true, lang = true, second_browser = true,
}

local function pass(name)
    assert(checks[name], "unexpected/duplicate pass: " .. name)
    checks[name] = nil
    log.info("PASS: {}", name)
    if next(checks) == nil then
        log.info("webgui_bridge: ok")
        shutdown()
    end
end

after(15000, function()
    local missing = {}
    for k in pairs(checks) do missing[#missing + 1] = k end
    log.error("webgui_bridge: FAILED, missing: {}", missing)
    os.exit(1)
end)

local browser = WebsocketClient { url = "ws://127.0.0.1:" .. GUI_PORT, protocol = "json" }
pipe(browser, function(msg)
    pushes[#pushes + 1] = json_decode(tostring(msg))
end)

after(200, function()
    -- the static UI is served over plain HTTP, exactly what a browser fetches
    local http = Http { base_url = ("http://127.0.0.1:%d"):format(HTTP_PORT), response_format = "text" }
    local page_response = http:Get("/"):await()
    assert(page_response.status == 200, "index status: " .. tostring(page_response.status))
    assert(page_response.body and page_response.body:find("webgui bridge test", 1, true),
        "index body: " .. tostring(page_response.body))
    pass("served")

    -- a fresh page gets the whole model: params with hover help, the slider
    -- scales, the wheel list, a status line, the language
    local model = wait_for("the initial model push", function()
        return find_push("tuner", "params")
    end)
    assert(model.transport == "can", "model transport")
    assert(model.wheel == "fl" and #model.wheels == 4, "model wheel")
    assert(model.target_max_rad_s == 5.0, "model target scale")
    assert(model.max_voltage == 10.0 and model.min_voltage == -10.0, "model voltage scale")
    assert(model.status and #model.status > 0, "model status line")
    assert(model.lang == "ru", "model language")
    pass("initial")

    -- the parameter list is what the local window shows: config_defs order,
    -- Russian labels and units, hover help riding every row
    local kp = find_param(model.params, config_defs.pid_kp.id)
    assert(kp and kp.label == "Kp скорости", "parameter label: " .. tostring(kp and kp.label))
    assert(kp.unit and #kp.unit > 0, "parameter unit")
    assert(kp.help and kp.help.what and kp.help.what:find("скорост", 1, true),
        "parameter hover help: " .. tostring(kp and kp.help and kp.help.what))
    assert(find_param(model.params, config_defs.speed_ramp.id), "speed_ramp row")
    pass("params_ru")

    -- a value typed on the page rides the service channel as a config write
    browser { set = { id = config_defs.pid_kp.id, value = 2.5 } }
    local sent = wait_for("the config write", function()
        return find_action("config", "value", 2.5)
    end)
    assert(sent.wheel == "fl" and sent.id == config_defs.pid_kp.id, "config write shape")
    pass("set")

    -- the read-back button sends the magic reads and the module's answers
    -- re-label the rows the page shows
    browser { readback = true }
    local magic = 0
    wait_for("the magic reads", function()
        magic = 0
        for _, msg in ipairs(received) do
            if type(msg) == "table" and msg.action == "config"
                and msg.value == config_defs.READ_REQUEST_VALUE then
                magic = magic + 1
            end
        end
        return magic >= 10 or nil
    end)
    local reloaded = wait_for("the read-back answer", function()
        local found = find_push("tuner", "params")
        local row = found and find_param(found.params, config_defs.pid_kp.id)
        if row and math.abs(row.value - 3.0) < 1e-6 then return row end
        return nil
    end)
    assert(reloaded, "the read-back value never reached the page")
    pass("readback")

    -- the target slider drives the wheel through the service channel, and the
    -- state snapshot comes back as a chart sample
    browser { target = 1.5 }
    local target = wait_for("the wheel command", function()
        return find_action("wheel", "v", 1.5)
    end)
    assert(target.wheel == "fl", "wheel command shape")
    local sample = wait_for("the state snapshot", function()
        return find_push("tuner", "diag")
    end)
    assert(math.abs(sample.diag.tgt_rad_s - 0.2) < 1e-6
        and math.abs(sample.diag.act_rad_s - 0.18) < 1e-6,
        "chart sample: " .. json_encode(sample.diag))
    pass("wheel_target")

    -- the module commands ride the service channel and the verdict lands on
    -- the status line the page shows
    browser { calibrate = true }
    local command = wait_for("the calibrate command", function()
        return find_action("command", "code", config_defs.MODULE_CMD_CALIBRATE)
    end)
    assert(command.wheel == "fl", "command shape")
    wait_for("the calibration verdict", function()
        local status = find_push("tuner", "status")
        return status and status.status:find("калибровка выполнена", 1, true) or nil
    end)
    pass("calibrate")

    -- the diagnostics window is a second namespace on the same hub: the page
    -- asks for it and gets the scrollback model, without the serial counters
    browser { open = "diag" }
    local diag = wait_for("the diagnostics window", function()
        return find_push("diagwin", "status")
    end)
    assert(diag.counters == false, "the CAN transport has no K/W counters")
    assert(diag.log_path and #diag.log_path > 0, "the diagnostics model carries the log path")
    assert(diag.raise == 1, "the first open raises the window")
    pass("diag_window")

    -- the language tumbler re-labels the parameter rows the page shows
    browser { lang = "en" }
    wait_for("the English rows", function()
        local found = find_push("tuner", "params")
        local row = found and find_param(found.params, config_defs.pid_kp.id)
        if row and row.label == "Velocity Kp" then return row end
        return nil
    end)
    pass("lang")

    -- a page opened late lands on the current state, not on defaults: what a
    -- reload or a second operator must see
    local pushes2 = {}
    local browser2 = WebsocketClient { url = "ws://127.0.0.1:" .. GUI_PORT, protocol = "json" }
    pipe(browser2, function(msg)
        pushes2[#pushes2 + 1] = json_decode(tostring(msg))
    end)
    local function find_push2(ns, field)
        for i = #pushes2, 1, -1 do
            local inner = pushes2[i][ns]
            if inner and (field == nil or inner[field] ~= nil) then return inner end
        end
        return nil
    end
    wait_for("the second page's model", function()
        return find_push2("tuner", "params") or nil
    end)
    local late = wait_for("the second page's diagnostics", function()
        return find_push2("diagwin", "text") or nil
    end)
    local late_kp = find_param(find_push2("tuner", "params").params, config_defs.pid_kp.id)
    assert(late_kp.label == "Velocity Kp", "a late page must see the switched language")
    assert(late.log_active ~= nil, "a late page must see the diagnostics window state")
    pass("second_browser")
end)
