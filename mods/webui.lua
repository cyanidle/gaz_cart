-- =============================================================================
--  Browser GUI host: serves the **shared** GUI through radapter's QmlPage
--  worker and bridges it to cart.lua's websockets, so a client machine needs
--  nothing but a browser: no radapter, no Qt, no install.
--
--  The page is ui/Shell/CartTabs.qml — a tab bar over the shared panels in ui/
--  (the very files the desktop windows host), so one QML codebase serves both.
--  Its look is ui/webui.css, served as /theme.css: the QML carries the
--  structure and the model bindings, the stylesheet the styling.
--
--  cart.lua starts it in-process once its own websockets are up, so
--  `radapter cart.lua can0` is the whole stack, page included, and `no-webui=1`
--  leaves the page out. There is no standalone launcher: the page is useless
--  without the cart it binds to, so the host lives with the cart and reaches it
--  over loopback websockets — the same path a remote page takes, so nothing is
--  special-cased.
--
--  Each panel speaks its own model's property names (the tuner's params, status,
--  target_max_rad_s, max_voltage, min_voltage, readback, lang, diag; the
--  diagnostics window's text, log_path, log_active, counters, status), so
--  radapter's `__qc.bridge` binds the hub key for key: the tuner namespace lands
--  flat, the diagnostics one under the `diagwin_` prefix its tab reads. The
--  chrome strings travel as `{tuner={strings={ru=…,en=…}}}`, read from
--  qml/Tr/Tr.qml (mods/ui_strings.lua), so the desktop table is the browser
--  table too.
--
--  The tuner logic stays in mods/tuner.lua: this module injects the tuner with
--  hub views instead of local windows (Tuner.new{view=…, diag_view=…}), so the
--  model pushes qml/Tuner.qml would consume travel to every connected page as
--  JSON ({tuner=…}, {diagwin=…}), and what a page sends goes straight into the
--  tuner's own dispatcher — the same message shapes the QML window sends
--  ({set={id,value}}, {wheel=…}, {calibrate=…}, {lang=…}, …). The teleop and
--  nav views ride the control channel the same way: their message shapes are
--  exactly what nodes/teleop.lua / nodes/nav.lua exchange with the desktop
--  windows, with the binary payloads (costmap, map image) carried as base64 so
--  they survive the json hub — the file the desktop FileDialog picked is read
--  by the page itself instead, and saved back through a browser download.
--  Their panels are not migrated into ui/ yet, so the page shows the tuner and
--  diagnostics tabs only.
--  Nothing here knows a parameter or a planner: params, hover help, status
--  lines and both languages ride the model from Lua, exactly as they do into
--  the desktop windows.
-- =============================================================================

local i18n      = require "mods.i18n"
local tuner_mod = require "mods.tuner"

local M = {}

---@class WebuiOptions
---@field service string cart service websocket the tuner drives
---@field control string cart control websocket carrying teleop and nav
---@field http integer port the page is served on
---@field gui integer port of the json hub the pages connect to
---@field host string? address both listeners bind to (default "0.0.0.0", every
---                    interface; "127.0.0.1" keeps the page and the hub local)
---@field wheel string? wheel the tuner starts on (default "fl")
---@field dir string? repository dir holding ui/ and qml/ (default SCRIPT_DIR)
---@field title string? the page title (default "gaz cart")
---@field theme string? the page stylesheet served as /theme.css (default
---                    `<dir>/ui/webui.css`; the QML carries no look of its own)

---@class Webui
---@field http table the HttpServer worker serving the page
---@field hub table the json websocket the pages connect to
---@field tuner table the tuner driving the page
---@field host string
---@field http_port integer
---@field gui_port integer

---Serve the shared GUI page and bridge it to the cart's websockets.
---@param opts WebuiOptions
---@return Webui
function M.start(opts)
    assert(type(opts.service) == "string" and opts.service:match("^wss?://"),
        "webui: service must be a websocket URL")
    assert(type(opts.control) == "string" and opts.control:match("^wss?://"),
        "webui: control must be a websocket URL")
    local dir = opts.dir or SCRIPT_DIR
    local wheel = opts.wheel or "fl"
    -- The page and the hub are one listener pair for the operator's browser, so
    -- they bind the same address: 0.0.0.0 reaches the LAN, 127.0.0.1 keeps the
    -- GUI on the cart itself (the cart's own websockets are unaffected).
    local host = opts.host or "0.0.0.0"

    -- ---- The page: the shell over the shared panels -------------------------
    -- ui/Shell/CartTabs.qml is a tab bar over ui/Panel/TunerPanel.qml and
    -- ui/Panel/DiagPanel.qml — the files the desktop windows host. radapter's
    -- QmlPage compiles the shell (and the panels and widgets it imports) and
    -- serves it as a browser page; each panel's properties are its own model's
    -- keys, so the hub bridge in radapter's bootstrap feeds them key for key.

    local ui_strings = require "mods.ui_strings"
    local strings = ui_strings.load(dir .. "/qml/Tr/Tr.qml")

    local http = HttpServer { port = opts.http, host = host }
    local page = QmlPage {
        -- the shell: a tab bar over the shared panels (the desktop hosts the
        -- same panel files in qml/Main.qml), each fed its own hub model under
        -- its own flat prefix (`tuner_params`, `nav_position`, …); the flat
        -- `chrome` namespace carries the strings and the language the page
        -- builds its `tr` lookup from
        url = dir .. "/ui/Shell/CartTabs.qml",
        title = opts.title or "gaz cart",
        hub = opts.gui,
        view = "chrome",
        views = { tuner = "tuner", teleop = "teleop", nav = "nav", diagwin = "diagwin" },
        -- the page's look, kept out of the QML: a stylesheet served as
        -- /theme.css (its rules override the runtime's base ones)
        theme = opts.theme or (dir .. "/ui/webui.css"),
    }
    http:Route("/", page:CreateHttpHandler())

    -- ---- Browser hub -------------------------------------------------------

    local hub = WebsocketServer { name = "webgui", port = opts.gui, host = host, protocol = "json" }

    ---The chrome strings the panel's `tr` lookup answers from: one table for
    ---both platforms (read from qml/Tr/Tr.qml), pushed with the language.
    local function push_strings()
        hub { chrome = { strings = strings, lang = i18n.lang } }
    end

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

    local tuner -- created below; the language switch reaches it through here
    local nav_io -- the last map-I/O line as key + args, re-rendered on a language throw
    local pending_map_dump -- file name the page wants the dumped map saved under

    -- ---- Binary payloads over the json hub ---------------------------------
    -- The control channel speaks msgpack, where the costmap and the map image
    -- are binary; the hub speaks JSON, where they cannot be. Base64 keeps the
    -- page on plain JSON.parse — the page decodes back into a Uint8Array itself.

    local B64ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    ---@param data string raw bytes
    ---@return string base64
    local function b64_encode(data)
        local out = {}
        local len = #data
        local i = 1
        while i <= len do
            local b1, b2, b3 = data:byte(i), data:byte(i + 1) or 0, data:byte(i + 2) or 0
            local acc = b1 * 65536 + b2 * 256 + b3
            for _, shift in ipairs { 18, 12, 6, 0 } do
                local idx = math.floor(acc / 2 ^ shift) % 64 + 1
                out[#out + 1] = B64ALPHA:sub(idx, idx)
            end
            i = i + 3
        end
        local tail = len % 3
        if tail == 1 then
            out[#out], out[#out - 1] = "=", "="
        elseif tail == 2 then
            out[#out] = "="
        end
        return table.concat(out)
    end

    local B64REV = {}
    for i = 1, #B64ALPHA do
        B64REV[B64ALPHA:sub(i, i)] = i - 1
    end

    ---@param text string base64
    ---@return string|nil raw bytes
    ---@return string|nil error message
    local function b64_decode(text)
        local clean = tostring(text):gsub("[^%a%d%+/]", "")
        local out = {}
        local block, count = 0, 0
        for ch in clean:gmatch(".") do
            local v = B64REV[ch]
            if not v then
                return nil, ("invalid base64 character %q"):format(ch)
            end
            block = block * 64 + v
            count = count + 1
            if count == 4 then
                out[#out + 1] = string.char(math.floor(block / 65536) % 256)
                out[#out + 1] = string.char(math.floor(block / 256) % 256)
                out[#out + 1] = string.char(block % 256)
                block, count = 0, 0
            end
        end
        if count == 2 then
            out[#out + 1] = string.char(math.floor(block / 16) % 256)
        elseif count == 3 then
            out[#out + 1] = string.char(math.floor(block / 256) % 256)
            out[#out + 1] = string.char(block % 256)
        elseif count ~= 0 then
            return nil, "truncated base64 input"
        end
        return table.concat(out)
    end

    -- ---- Map I/O + language, the gui.lua way --------------------------------
    -- Map files live on the operator's machine, so the page picks and saves them
    -- itself; this side only keeps the status line (localized, re-rendered on a
    -- language throw) and hands the payload across. A language tumbler is a
    -- local choice — it never travels to the cart.

    local function nav_status(key, ...)
        local packed = table.pack(...)
        nav_io = { key = key, args = packed }
        local text = i18n.fmt(key, table.unpack(packed, 1, packed.n))
        hub { nav = { map_io_status = text } }
    end

    ---@param lang string "ru"|"en"
    local function take_lang(lang)
        -- the tuner re-labels its own rows and switches i18n for everything
        tuner:set_lang(lang)
        push_strings()
        if nav_io then
            local args = nav_io.args
            nav_status(nav_io.key, table.unpack(args, 1, args.n))
        end
        log.info("webgui: language {}", i18n.lang)
    end

    -- ---- Detached panels ----------------------------------------------------
    -- A panel the operator sent to its own page: the page opens `?panel=<tab>`,
    -- and every connected page (the one that opened it included) learns from
    -- this state which tab keeps a placeholder. The choice belongs to the GUI, so
    -- it lives here rather than on the cart.
    local PANELS = {}
    for _, panel in ipairs(require "mods.gui_panels") do PANELS[panel] = true end
    local detached = {}

    local function push_detached()
        for panel in pairs(PANELS) do
            local out = {}
            out[panel .. "_detached"] = detached[panel] == true
            hub(out)
        end
    end

    ---@param panel string
    ---@param value boolean
    local function set_detached(panel, value)
        if not PANELS[panel] then
            log.warn("webgui: unknown panel '{}' to detach", panel)
            return
        end
        detached[panel] = value
        push_detached()
        log.info("webgui: {} {}", panel, value and "detached" or "attached")
    end

    -- ---- Control channel (teleop + nav) -------------------------------------

    local control = WebsocketClient { url = opts.control, protocol = "msgpack" }

    pipe(control.events, function(ev)
        log.info("control ws {}: {}", opts.control, ev)
    end)

    -- Cart telemetry flows to every page as JSON. The binary field of the nav
    -- namespace — the costmap buffer — travels as `{__bytes: base64}`, which
    -- the page's runtime turns back into an ArrayBuffer (the very object a
    -- desktop panel gets); everything else (twist mirrors, paths, scans,
    -- statuses) is JSON-shaped already.
    pipe(control, function(msg)
        if msg.nav then
            local nav = msg.nav
            if nav.map_image ~= nil then
                local image = nav.map_image
                nav.map_image = nil
                if pending_map_dump then
                    -- a page cannot open a file, it saves one: the runtime turns
                    -- this into a browser download
                    hub { nav = { download = {
                        name = pending_map_dump,
                        data = { __bytes = b64_encode(image:str()) },
                    } } }
                    nav_status("map_saved", pending_map_dump)
                    pending_map_dump = nil
                end
            end
            if nav.costmap ~= nil then
                nav.costmap = { __bytes = b64_encode(nav.costmap:str()) }
            end
            hub { nav = nav }
            return
        end
        if msg.teleop then
            hub { teleop = msg.teleop }
            return
        end
        log.debug("control ws: un-routed message")
    end)

    tuner = tuner_mod.new {
        transport = "can",
        url = opts.service,
        wheel = wheel,
        vmax = 10.0,
        view = ns_view("tuner"),
        diag_view = ns_view("diagwin"),
    }

    -- What a page sends is what the local window sends: the shell wraps every
    -- panel message in its tab namespace, so this routes by namespace exactly
    -- like gui.lua does, and the language stays a client-side choice.
    pipe(hub, function(msg)
        local m = json_decode(tostring(msg))
        if m.lang then
            take_lang(tostring(m.lang))
            return
        end
        if m.detach then
            set_detached(tostring(m.detach), true)
            return
        end
        if m.attach then
            set_detached(tostring(m.attach), false)
            return
        end
        if m.teleop then
            control { teleop = m.teleop }
            return
        end
        if m.nav then
            local nav = m.nav
            -- the page's file dialog hands over the picked file's bytes under
            -- the URL it would have named on a desktop
            local picked = type(nav.load_map_file) == "table" and nav.load_map_file.__bytes
            if picked then
                local payload, err = b64_decode(tostring(picked))
                if not payload then
                    nav_status("map_load_failed", tostring(err))
                    return
                end
                nav_status("map_uploading", tostring(nav.map_file or ""))
                control { nav = { load_map = bytes(payload) } }
                return
            end
            if nav.dump_map_file then
                pending_map_dump = tostring(nav.dump_map_file)
                nav_status("map_requesting")
                control { nav = { dump_map = true } }
                return
            end
            control { nav = nav }
            return
        end
        if m.tuner then
            tuner:_dispatch(m.tuner)
            return
        end
        if m.diagwin then
            tuner:_dispatch(m.diagwin)
            return
        end
        log.debug("webgui: un-routed page message")
    end)

    -- A page that (re)connects must land on the current state, not the defaults:
    -- re-send the model the way a fresh window would have got it, and the
    -- diagnostics window too when a browser already opened it. The diagnostics
    -- counter goes out even before a view exists, so the page learns the value
    -- it joined at and does not mistake an earlier press for one of its own.
    pipe(hub.events, function(ev)
        local event = json_decode(tostring(ev))
        if event.connected then
            push_strings()
            push_detached()
            tuner:_push_initial()
            hub { diagwin = { raise = tuner.diag_raise } }
            if tuner.diag_view then tuner:_push_diagnostics() end
        end
    end)

    on_shutdown(function() tuner:park() end)

    log.info("web GUI: http://{}:{} (hub {}:{})", host, opts.http, host, opts.gui)
    return {
        http = http,
        hub = hub,
        tuner = tuner,
        host = host,
        http_port = opts.http,
        gui_port = opts.gui,
    }
end

return M
