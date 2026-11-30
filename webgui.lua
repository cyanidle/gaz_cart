-- =============================================================================
--  Browser GUI launcher — runs on the cart itself, next to cart.lua, so a client
--  machine needs nothing but a browser: no radapter, no Qt, no install.
--
--      radapter webgui.lua [ws://HOST:PORT] [http=PORT] [gui=PORT]
--                          [control=ws://HOST:PORT] [wheel=fl]
--
--    http=PORT    HttpServer worker serving the page (default 8080)
--    gui=PORT     json websocket the pages connect to (default 6082; 6080/6081
--                 belong to cart.lua)
--    ws://…       cart service websocket the tuner drives (default
--                 ws://127.0.0.1:6081 — webgui.lua sits on the same Pi)
--    control=…    cart control websocket carrying teleop and nav (default
--                 ws://127.0.0.1:6080)
--    wheel=NAME   wheel the tuner starts on (default fl)
--
--  The page is the shared ui/Panel/TunerPanel.qml — see mods/webui.lua, which
--  holds the host itself. This script is only the standalone entry point: cart.lua
--  starts the same module in-process unless it is given `no-webui=1`, so on the
--  Pi the cart's own command is enough.
-- =============================================================================

local webui = require "mods.webui"

-- ---- Command line ------------------------------------------------------------
-- The engine already split `args`: `key=value` tokens became args.key, bare
-- tokens stayed positional. The interface is documented at the top of the file.

local function port(name, fallback)
    local value = get_arg(name, fallback)
    local number = math.floor(tonumber(value) or -1)
    assert(number >= 1 and number <= 65535,
        ("%s expects a port number, got '%s'"):format(name, tostring(value)))
    return number
end

local opts = {
    service = get_arg("service", get_arg(1, "ws://127.0.0.1:6081")),
    control = get_arg("control", "ws://127.0.0.1:6080"),
    http = port("http", 8080),
    gui = port("gui", 6082),
    wheel = get_arg("wheel", "fl"),
}
assert(opts.control ~= "" and opts.wheel ~= "",
    "control and wheel expect a value")
if not opts.service:match("^wss?://") then
    error(("'%s' is not a websocket URL — see the usage comment at the top of webgui.lua"):format(opts.service))
end
assert(#args <= 1, ("unexpected argument '%s' — see the usage comment at the top of webgui.lua")
    :format(args[2] or "?"))
check_args { service = true, control = true, http = true, gui = true, wheel = true }

webui.start(opts)
