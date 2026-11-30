-- Browser-bridge proof of the web GUI host (mods/webui.lua, the module cart.lua
-- starts): it hosts the tuner AND the teleop/nav control bridge for browsers,
-- against a fake cart service channel and a fake cart control channel both
-- served in this process — no hardware, no display, no actual browser. The
-- "browser" is a json WebsocketClient speaking the same messages the web UI
-- sends.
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
--
-- The control side covers the teleop and nav views: the twist a page sends
-- rides the cart's control websocket, the drive arbiter's mirror and the nav
-- telemetry (costmap, pose, scan, path) flow back as json with the binary
-- payloads re-encoded as base64 — checked byte-exact against base64 strings
-- computed by an independent implementation (Python's base64 module), not by
-- the encoder under test. Map upload hands the page's base64 to the cart as
-- the same binary; map dump answers with the dumped image, also byte-exact. A
-- language throw wrapped in a teleop message switches the model and never
-- reaches the cart.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local socket      = require "socket"
local config_defs = require "mods.config_defs"

local REPO        = SCRIPT_DIR .. "/.."
local SERVICE_PORT, GUI_PORT, HTTP_PORT = 16181, 16182, 16183
local CONTROL_PORT = 16180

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

-- ---- fake cart control channel (what cart.lua's nodes/teleop.lua + nav.lua see)

-- The occupancy-grid buffer CostmapServer emits: "PMAG" magic, width, height,
-- resolution, origin x/y (int32, int32, int32, float32 x4, little-endian),
-- then one cost byte per cell.
local function fake_costmap()
    local w, h = 4, 3
    local cells = "\1\2\3\4\5\6\7\8\9\10\11\12"
    return table.concat {
        "PMAG",
        string.pack("<i4", w),
        string.pack("<i4", h),
        string.pack("<f", 0.5),
        string.pack("<f", -1.0),
        string.pack("<f", 2.0),
        cells,
    }
end

local control_received = {}
local control = WebsocketServer { name = "fake_control", port = CONTROL_PORT, protocol = "msgpack" }
pipe(control, function(msg)
    control_received[#control_received + 1] = msg
    log.info("cart control <- {}", msg)
    local teleop = msg.teleop
    if teleop and teleop.action == "twist" then
        -- the drive arbiter's mirror: what the wheels are actually told
        control { teleop = { v = teleop.v, omega = teleop.omega, source = "teleop", stopped = false } }
        control { teleop = { operator = "keyboard" } }
        return
    end
    local nav = msg.nav
    if nav then
        if nav.dump_map then
            -- a PNG-shaped blob standing in for CostmapServer:DumpMap()
            control { nav = { map_image = bytes("\137PNG\r\n\26\10 fake map image") } }
            return
        end
        if nav.target or nav.obstacle or nav.reposition or nav.cancel
            or nav.discovery_enabled ~= nil or nav.load_map ~= nil then
            -- planners would acknowledge; the bridge only needs the round-trip
            control { nav = { status = { reached = true, rotated = true } } }
            return
        end
    end
end)

-- a periodic costmap + robot pose, what the nav stack streams while idle
each(200, function()
    control { nav = { costmap = bytes(fake_costmap()) } }
    control { nav = { position = { x = 1.5, y = 2.5, theta = 0.25 } } }
    control { nav = { scan = { points = { { x = 0.5, y = 0.5 }, { x = 0.7, y = 1.1 } } } } }
    control { nav = { path = { { x = 1.5, y = 2.5, theta = 0.25 }, { x = 2.0, y = 3.0, theta = 0.5 } } } }
    control { nav = { local_target = { x = 2.0, y = 3.0 } } }
    control { nav = { cmd_vel = { x = 0.1, y = 0.0, theta = 0.05 } } }
    control { nav = { discovery_enabled = true } }
end)

local function find_control_nav(field, value)
    for _, msg in ipairs(control_received) do
        local nav = msg.nav
        if nav and (field == nil or nav[field] ~= nil) then
            if value == nil or nav[field] == value then return nav end
        end
    end
    return nil
end

local function find_control_teleop(field, value)
    for _, msg in ipairs(control_received) do
        local teleop = msg.teleop
        if teleop and (field == nil or teleop[field] ~= nil) then
            if value == nil or teleop[field] == value then return teleop end
        end
    end
    return nil
end

-- ---- the host under test -----------------------------------------------------

-- The module cart.lua starts, called exactly as cart.lua calls it (its option
-- table, its ports) against the fake cart above. `host` pins the page and the
-- hub to loopback, which also exercises that option.
local webui = require "mods.webui"
local host = webui.start {
    service = ("ws://127.0.0.1:%d"):format(SERVICE_PORT),
    control = ("ws://127.0.0.1:%d"):format(CONTROL_PORT),
    http = HTTP_PORT,
    gui = GUI_PORT,
    host = "127.0.0.1",
    wheel = "fl",
    dir = REPO,
}
assert(host.http_port == HTTP_PORT and host.gui_port == GUI_PORT, "webui: ports")
assert(host.host == "127.0.0.1", "webui: host")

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

---A push at the root of the model (the chrome language, a panel's detached
---state): the namespace finders look one level down.
local function find_root(key)
    for i = #pushes, 1, -1 do
        if pushes[i][key] ~= nil then return pushes[i] end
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
    teleop = true, costmap = true, nav_roundtrip = true,
    map_load = true, map_dump = true, tele_lang = true, detach = true,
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

after(20000, function()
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
    -- the shared shell is served as a browser page: radapter's QmlPage compiled
    -- ui/Shell/CartTabs.qml (and the panels and widgets it imports) and the
    -- bootstrap mounts it — the desktop windows host the very same panel files
    local http = Http { base_url = ("http://127.0.0.1:%d"):format(HTTP_PORT), response_format = "text" }
    local page_response = http:Get("/"):await()
    assert(page_response.status == 200, "index status: " .. tostring(page_response.status))
    assert(page_response.body and page_response.body:find('__qc.create("CartTabs"', 1, true),
        "the page mounts the shared tab shell: " .. tostring(page_response.body))
    assert(page_response.body:find('__qc.bridge(hub.view("chrome"), page)', 1, true),
        "the chrome namespace lands flat on the page (strings and language)")
    for _, ns in ipairs { "tuner", "teleop", "nav", "diagwin" } do
        assert(page_response.body:find(
            ('__qc.bridge(hub.view("%s"), page, "%s")'):format(ns, ns), 1, true),
            ("the '%s' namespace lands under its own flat prefix"):format(ns))
    end
    assert(page_response.body:find('href="/theme.css"', 1, true),
        "the page links its stylesheet")
    assert(page_response.body:find('page.set("openPage"', 1, true)
        and page_response.body:find('page.set("closePage"', 1, true),
        "the page can open and close a detached panel's own page")
    -- `?panel=nav` is a detached panel's page: the same shell, that one panel
    local detached_page = http:Get("/?panel=nav"):await()
    assert(detached_page.status == 200, "panel page status: " .. tostring(detached_page.status))
    assert(detached_page.body:find('page.set("panel", "nav");', 1, true),
        "the panel page mounts the shell for one panel: " .. tostring(detached_page.body))
    -- the panel name comes from the URL: only a panel this page hosts is one, and
    -- a literal is escaped so it cannot close the <script> it is emitted into
    local injected = http:Get("/?panel=</script><img src=x onerror=alert(1)>"):await()
    assert(injected.status == 200, "unknown panel status: " .. tostring(injected.status))
    assert(not injected.body:find("onerror", 1, true),
        "a panel name from the URL reaches the page verbatim: " .. tostring(injected.body))
    assert(not injected.body:find('page.set("panel"', 1, true),
        "a name that is not a panel mounted the shell as one")
    local theme = http:Get("/theme.css"):await()
    assert(theme.status == 200 and tostring(theme.body):find(".qc-c-Button", 1, true),
        "the theme is served: " .. tostring(theme.status))
    local script = http:Get("/app.js"):await()
    assert(script.status == 200, "app.js status: " .. tostring(script.status))
    for _, name in ipairs { "CartTabs", "TunerPanel", "DiagPanel", "TextField", "Slider",
                            "NumField", "ParamRow", "Chart" } do
        assert(script.body:find('__qc.def("' .. name .. '"', 1, true),
            ("the page carries the '%s' component"):format(name))
    end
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
    browser { tuner = { set = { id = config_defs.pid_kp.id, value = 2.5 } } }
    local sent = wait_for("the config write", function()
        return find_action("config", "value", 2.5)
    end)
    assert(sent.wheel == "fl" and sent.id == config_defs.pid_kp.id, "config write shape")
    pass("set")

    -- the read-back button sends the magic reads and the module's answers
    -- re-label the rows the page shows
    browser { tuner = { readback = true } }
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
    browser { tuner = { target = 1.5 } }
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
    browser { tuner = { calibrate = true } }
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
    -- asks for it and gets the scrollback model, without the serial counters.
    -- A page also joins knowing the counter it arrives at — before any view
    -- exists — so a later press is a value past it, not the first one seen.
    local joined = wait_for("the join value of the diagnostics counter", function()
        return find_push("diagwin", "raise")
    end)
    assert(joined.raise == 0, "a fresh cart hands the counter it joins at")
    browser { tuner = { open = "diag" } }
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

    -- the teleop view's messages ride the cart's control websocket, and the
    -- drive arbiter's mirror plus the operator line flow back to the page
    browser { teleop = { action = "twist", v = 0.5, omega = 0.1 } }
    local twist = wait_for("the twist on the control channel", function()
        return find_control_teleop("v", 0.5)
    end)
    assert(twist.action == "twist" and math.abs(twist.omega - 0.1) < 1e-6, "twist shape")
    local mirror = wait_for("the drive mirror", function()
        return find_push("teleop", "v")
    end)
    assert(mirror.source == "teleop" and mirror.stopped == false
        and math.abs(mirror.v - 0.5) < 1e-6, "mirror shape")
    wait_for("the operator line", function()
        local found = find_push("teleop", "operator")
        return found.operator == "keyboard" and found or nil
    end)
    pass("teleop")

    -- the periodic costmap arrives as `{__bytes: base64}` — the page's runtime
    -- turns it back into the ArrayBuffer a desktop panel gets — byte-exact with
    -- the buffer the nav stack emitted (the expected string is what Python's
    -- base64 module makes of fake_costmap(), so the Lua encoder is
    -- cross-checked, not fed its own output)
    local costmap = wait_for("the costmap push", function()
        return find_push("nav", "costmap")
    end)
    assert(costmap.costmap.__bytes == "UE1BRwQAAAADAAAAAAAAPwAAgL8AAABAAQIDBAUGBwgJCgsM",
        "costmap base64: " .. tostring(costmap.costmap.__bytes))
    pass("costmap")

    -- the nav view's commands are transparent on the control channel, and the
    -- planner ack flows back to the page as a nav push
    browser { nav = { target = { x = 1.0, y = 2.0, theta = 0.25 } } }
    browser { nav = { obstacle = { x = 3.0, y = 4.0 } } }
    browser { nav = { discovery_enabled = false } }
    local target = wait_for("the planner target", function()
        return find_control_nav("target")
    end)
    assert(math.abs(target.target.x - 1.0) < 1e-6
        and math.abs(target.target.theta - 0.25) < 1e-6, "target shape")
    local obstacle = wait_for("the obstacle drop", function()
        return find_control_nav("obstacle")
    end)
    assert(math.abs(obstacle.obstacle.x - 3.0) < 1e-6, "obstacle shape")
    wait_for("the discovery toggle", function()
        return find_control_nav("discovery_enabled", false)
    end)
    local ack = wait_for("the planner ack", function()
        return find_push("nav", "status")
    end)
    assert(ack.status.reached == true and ack.status.rotated == true, "ack shape")
    pass("nav_roundtrip")

    -- map upload: the page reads the picked file itself and hands its bytes
    -- over as `{__bytes}` under the URL a desktop would have named; they must
    -- reach the cart as the very same binary
    browser { nav = { load_map_file = { __bytes = "AP/+AQ==" }, map_file = "bench.pm" } }
    local uploaded = wait_for("the map upload", function()
        return find_control_nav("load_map")
    end)
    assert(uploaded.load_map:str() == "\0\255\254\1", "map bytes survive the round trip")
    wait_for("the uploading status", function()
        local line = find_push("nav", "map_io_status")
        return line.map_io_status:find("bench.pm", 1, true) and line or nil
    end)
    pass("map_load")

    -- map dump: the page asks for the file by name and the host hands it back
    -- as a `download` (a browser cannot write a path — the runtime saves it),
    -- byte-exact again, and the saved status line names the file
    browser { nav = { dump_map_file = "dump.pm" } }
    wait_for("the dump request", function()
        return find_control_nav("dump_map", true)
    end)
    local image = wait_for("the dumped image", function()
        return find_push("nav", "download")
    end)
    assert(image.download.name == "dump.pm", "the download names the file")
    assert(image.download.data.__bytes == "iVBORw0KGgogZmFrZSBtYXAgaW1hZ2U=",
        "image base64: " .. tostring(image.download.data.__bytes))
    wait_for("the saved status", function()
        local line = find_push("nav", "map_io_status")
        return line.map_io_status:find("dump.pm", 1, true) and line or nil
    end)
    pass("map_dump")

    -- a language throw switches the model the way the desktop tumbler does, and
    -- never rides to the cart: no message on the control channel may carry it
    browser { lang = "ru" }
    wait_for("the Russian rows again", function()
        local found = find_push("tuner", "params")
        local row = found and find_param(found.params, config_defs.pid_kp.id)
        if row and row.label == "Kp скорости" then return row end
        return nil
    end)
    for _, msg in ipairs(control_received) do
        assert(msg.teleop == nil or msg.teleop.lang == nil,
            "the language choice must not reach the cart")
    end
    pass("tele_lang")

    -- a panel sent to its own page: the shell asks, every page learns where the
    -- panel is (its tab keeps a placeholder), and «Вернуть» takes it back. The
    -- choice is the GUI's and never rides to the cart.
    browser { detach = "nav" }
    wait_for("the detached panel", function()
        local found = find_root("nav_detached")
        return found and found.nav_detached == true and found
    end)
    local control_before = #control_received
    browser { attach = "nav" }
    wait_for("the panel back in its tab", function()
        local found = find_root("nav_detached")
        return found and found.nav_detached == false and found
    end)
    assert(#control_received == control_before, "a detach must not reach the cart")
    pass("detach")
end)
