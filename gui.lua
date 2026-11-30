-- =============================================================================
--  Tuning + control GUI for the cart — runs on a laptop / desktop and connects
--  to cart.lua's websockets to tune each wheel module's runtime config live.
--
--      radapter --gui gui.lua [ws://HOST:PORT] [service=ws://HOST:PORT]
--                             [serial=/dev/ttyACM0] [wheel=fl] [tune=0]
--
--  Defaults to ws://127.0.0.1:6080.  ONE window (qml/Main.qml, over the shared
--  ui/Shell/CartTabs.qml — the very shell a browser mounts) with four tabs:
--
--    - the tuner (mods/tuner.lua): sliders for every runtime config value with
--      hover help, a target-speed slider, an open-loop voltage slider and a
--      chart. Over CAN it drives one wheel through the cart's service channel
--      (port 6081, the only channel that takes a single-wheel speed and a
--      direct voltage); `serial=/dev/ttyACM0` points the same tab at a module's
--      bench channel, with per-phase diagnostics and read-back. Its
--      Диагностика button switches to the diagnostics tab.
--    - teleop: the keyboard drives the cart (arrows/WASD, Space stops).
--    - the map: the planner's costmap, click-to-plan, map load/dump.
--    - diagnostics: the module's own output, the counters/trace and recording.
--
--  mods/gui_host.lua owns the window end: the cart's namespaces flattened into
--  the shell's flat `<tab>_<key>` keys, the panels' messages routed back out by
--  the tab namespace they arrive in, and map files on this machine.
-- =============================================================================

local i18n        = require "mods.i18n"
local tuner_mod   = require "mods.tuner"
local gui_host    = require "mods.gui_host"

-- ---- Command line ------------------------------------------------------------
-- The engine already split `args`: `key=value` tokens became args.key, bare
-- tokens stayed positional. The interface is documented at the top of the file.

local opts = {
    ws = get_arg(1, "ws://127.0.0.1:6080"),
    service = get_arg("service", nil),
    serial = get_arg("serial", nil),
    wheel = get_arg("wheel", "fl"),
    tune = args.tune ~= "0" and args.tune ~= "false",
}
assert(opts.service ~= "" and opts.serial ~= "" and opts.wheel ~= "",
    "service, serial and wheel expect a value")
if not opts.ws:match("^wss?://") then
    error(("'%s' is not a websocket URL — see the usage comment at the top of gui.lua"):format(opts.ws))
end
assert(#args <= 1, ("unexpected argument '%s' — see the usage comment at the top of gui.lua")
    :format(args[2] or "?"))
check_args { service = true, serial = true, wheel = true, tune = true }

--- The tuner's CAN transport speaks to cart.lua's service channel, which sits
--- one port above the control websocket on the same host.
local function service_url()
    if opts.service then return opts.service end
    local host = opts.ws:gsub("/+$", ""):match("^(wss?://[^:/]+)")
    if not host then
        error(("cannot derive the service channel from '%s'; pass service=ws://HOST:PORT"):format(opts.ws))
    end
    return fmt("{}:{}", host, 6081)
end

local url    = opts.ws
local client = WebsocketClient { url = url, protocol = "msgpack" }

pipe(client.events, function(ev)
    log.info("ws {}: {}", url, ev)
end)

-- ---- The window --------------------------------------------------------------
-- The one window, with the tuner's and the diagnostics' own views injected into
-- it: the shell shows them as tabs, so nothing here opens a window per panel.
local tuner -- created below; the language throw reaches it through here

local host = gui_host.new {
    client = client,
    i18n = i18n,
    on_lang = function(lang)
        -- the tuner re-labels its own rows and switches i18n for everything
        if tuner then tuner:set_lang(lang) else i18n.set(lang) end
    end,
}

-- ---- Tuner -------------------------------------------------------------------
-- The tuner tab, over the transport the operator picked: the cart's service
-- channel (CAN) by default, or a module's bench port with `serial=`. It is the
-- same module (and qml/TunerWindow.qml is the same tuner) that debug/tune.lua
-- opens; here it drives the window's tuner tab and its diagnostics tab instead
-- of two windows of its own.
if opts.tune then
    local common = {
        vmax = 10.0,
        wheel = opts.wheel,
        view = host:ns_view("tuner"),
        diag_view = host:ns_view("diagwin"),
    }
    if opts.serial then
        common.transport = "serial"
        common.port = opts.serial
    else
        common.transport = "can"
        common.url = service_url()
    end
    tuner = tuner_mod.new(common)
    host.tuner = tuner
    on_shutdown(function() tuner:park() end)
end

-- The shell joins at "nothing has arrived yet"; the diagnostics counter goes out
-- now so that a later press of the tuner's button is a value past the one the
-- window began at, not the first one it ever saw.
host:send_root { lang = i18n.lang }
host:send_root { diagwin_raise = tuner and tuner.diag_raise or 0 }
