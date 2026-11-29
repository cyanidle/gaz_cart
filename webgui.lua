-- =============================================================================
--  Browser GUI host — runs on the cart itself, next to cart.lua, so a client
--  machine needs nothing but a browser: no radapter, no Qt, no install.
--
--      radapter webgui.lua [ws://HOST:PORT] [http=PORT] [gui=PORT]
--                          [wheel=fl] [web=DIR]
--
--  Serves the static web tuner (web/, built with qmlcore — see web/README.md)
--  over plain HTTP and bridges it to cart.lua's service websocket:
--
--    http=PORT   FileServer worker with the built UI (default 8080)
--    gui=PORT    json websocket the pages connect to (default 6082; 6080/6081
--                belong to cart.lua)
--    ws://…      cart service websocket the tuner drives (default
--                ws://127.0.0.1:6081 — webgui.lua sits on the same Pi)
--
--  The tuner logic stays in mods/tuner.lua: this script injects the tuner with
--  hub views instead of local windows (Tuner.new{view=…, diag_view=…}), so the
--  model pushes qml/Tuner.qml would consume travel to every connected page as
--  JSON ({tuner=…}, {diagwin=…}), and what a page sends goes straight into the
--  tuner's own dispatcher — the same message shapes the QML window sends
--  ({set={id,value}}, {wheel=…}, {calibrate=…}, {lang=…}, …). Nothing here
--  knows a parameter: params, hover help, status lines and both languages ride
--  the model from Lua, exactly as they do into the desktop window.
-- =============================================================================

local tuner_mod = require "mods.tuner"

-- ---- Command line ------------------------------------------------------------

local USAGE = [[
usage: radapter webgui.lua [ws://HOST:PORT] [http=PORT] [gui=PORT]
                           [wheel=fl] [web=DIR]

  ws://HOST:PORT  cart service websocket (default ws://127.0.0.1:6081)
  http            port the web UI is served on (default 8080)
  gui             websocket port the browsers connect to (default 6082)
  wheel           wheel the tuner drives (fl/fr/rl/rr, default fl)
  web             built UI directory to serve (default web/build.web;
                  build it first — see web/README.md)
]]

local opts = {
    service = "ws://127.0.0.1:6081",
    http = 8080,
    gui = 6082,
    wheel = "fl",
    web = "web/build.web",
}

local OPTION_KINDS = {
    service = "url", http = "port", gui = "port",
    wheel = "word", web = "path",
}

local function set_option(key, value)
    local kind = OPTION_KINDS[key]
    if not kind then
        error(("unknown option '%s'; run with the argument 'help' to list them"):format(key))
    end
    assert(value and value ~= "", ("%s expects a value"):format(key))
    if kind == "port" then
        local port = math.floor(tonumber(value) or -1)
        assert(port >= 1 and port <= 65535, ("%s expects a port number"):format(key))
        opts[key] = port
    else
        opts[key] = value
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
    elseif arg:match("^wss?://") then
        opts.service = arg
    else
        error(("unexpected argument '%s'; run with the argument 'help' to list them"):format(arg))
    end
end

-- ---- Static UI ---------------------------------------------------------------

local web_root = opts.web
if web_root:sub(1, 1) ~= "/" then
    web_root = SCRIPT_DIR .. "/" .. web_root
end
local probe = io.open(web_root .. "/index.html", "r")
if probe then
    probe:close()
else
    error(("no built UI at %s; build it first — see web/README.md"):format(web_root))
end
FileServer { port = opts.http, root = web_root }

-- ---- Browser hub -------------------------------------------------------------

local hub = WebsocketServer { name = "webgui", port = opts.gui, protocol = "json" }

---One model namespace as an injectable view (mods/tuner.lua): whatever the
---tuner pushes through it is broadcast to every connected page as
---`{ <ns> = … }` JSON — the shape one QML window would have got, fanned out.
---@param ns string
local function ns_view(ns)
    return setmetatable({}, {
        __call = function(_, push)
            local msg = {}
            msg[ns] = push
            hub(msg)
        end,
    })
end

local tuner = tuner_mod.new {
    transport = "can",
    url = opts.service,
    wheel = opts.wheel,
    vmax = 10.0,
    view = ns_view("tuner"),
    diag_view = ns_view("diagwin"),
}

-- What a page sends is what the local window sends — hand it to the tuner's
-- own dispatcher. The hub delivers a lazy JSON view, so snapshot it first.
pipe(hub, function(msg)
    return tuner:_dispatch(json_decode(tostring(msg)))
end)

-- A page that (re)connects must land on the current state, not the defaults:
-- re-send the model the way a fresh window would have got it, and the
-- diagnostics window too when a browser already opened it.
pipe(hub.events, function(ev)
    local event = json_decode(tostring(ev))
    if event.connected then
        tuner:_push_initial()
        if tuner.diag_view then tuner:_push_diagnostics() end
    end
end)

on_shutdown(function() tuner:park() end)
