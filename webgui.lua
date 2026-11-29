-- =============================================================================
--  Browser GUI host — runs on the cart itself, next to cart.lua, so a client
--  machine needs nothing but a browser: no radapter, no Qt, no install.
--
--      radapter webgui.lua [ws://HOST:PORT] [http=PORT] [gui=PORT]
--                          [control=ws://HOST:PORT] [wheel=fl]
--
--  Serves the **shared** GUI (ui/Panel/TunerPanel.qml, the very file the desktop
--  tuner window hosts) through radapter's QmlPage worker and bridges it to both
--  of cart.lua's websockets, so a browser gets what gui.lua gives the desktop
--  operator without a second QML tree:
--
--    http=PORT    HttpServer worker serving the page (default 8080)
--    gui=PORT     json websocket the pages connect to (default 6082; 6080/6081
--                 belong to cart.lua)
--    ws://…       cart service websocket the tuner drives (default
--                 ws://127.0.0.1:6081 — webgui.lua sits on the same Pi)
--    control=…    cart control websocket carrying teleop and nav (default
--                 ws://127.0.0.1:6080)
--
--  The panel speaks the tuner model's own property names (params, status,
--  target_max_rad_s, max_voltage, min_voltage, readback, lang, diag), so the
--  page is bound to the hub key for key by radapter's `__qc.bridge` — no shell
--  QML at all. The chrome strings travel as `{tuner={strings={ru=…,en=…}}}`,
--  read from qml/Tr/Tr.qml (mods/ui_strings.lua), so the desktop table is the
--  browser table too.
--
--  The tuner logic stays in mods/tuner.lua: this script injects the tuner with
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
--  Their panels are not migrated into ui/ yet: the browser page shows the tuner.
--  Nothing here knows a parameter or a planner: params, hover help, status
--  lines and both languages ride the model from Lua, exactly as they do into
--  the desktop windows.
-- =============================================================================

local i18n      = require "mods.i18n"
local tuner_mod = require "mods.tuner"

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

-- ---- The page: the shared tuner panel -----------------------------------------
-- ui/Panel/TunerPanel.qml is the file the desktop window hosts; radapter's
-- QmlPage compiles it (and the widgets it imports) and serves it as a browser
-- page. The panel's properties are the tuner model's keys, so the hub bridge in
-- radapter's bootstrap binds the model to it without a shell.

local ui_strings = require "mods.ui_strings"
local strings = ui_strings.load(SCRIPT_DIR .. "/qml/Tr/Tr.qml")

local http = HttpServer { port = opts.http }
local page = QmlPage {
    url = SCRIPT_DIR .. "/ui/Panel/TunerPanel.qml",
    title = "gaz cart",
    hub = opts.gui,
    view = "tuner",
}
http:Route("/", page:CreateHttpHandler())

-- ---- Browser hub -------------------------------------------------------------

local hub = WebsocketServer { name = "webgui", port = opts.gui, protocol = "json" }

---The chrome strings the panel's `tr` lookup answers from: one table for both
---platforms (read from qml/Tr/Tr.qml), pushed with the language.
local function push_strings()
    hub { tuner = { strings = strings, lang = i18n.lang } }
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

-- ---- Binary payloads over the json hub ---------------------------------------
-- The control channel speaks msgpack, where the costmap and the map image are
-- binary; the hub speaks JSON, where they cannot be. Base64 keeps the page on
-- plain JSON.parse — the page decodes back into a Uint8Array itself.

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

-- ---- Map I/O + language, the gui.lua way --------------------------------------
-- Map files live on the operator's machine, so the page picks and saves them
-- itself; this side only keeps the status line (localized, re-rendered on a
-- language throw) and hands the payload across. A language tumbler is a local
-- choice — it never travels to the cart.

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

-- ---- Control channel (teleop + nav) -------------------------------------------

local control = WebsocketClient { url = opts.control, protocol = "msgpack" }

pipe(control.events, function(ev)
    log.info("control ws {}: {}", opts.control, ev)
end)

-- Cart telemetry flows to every page as JSON. The binary fields of the nav
-- namespace — the costmap buffer and the dumped map image — are re-encoded as
-- base64 strings (`costmap_b64`, `map_image_b64`); everything else (twist
-- mirrors, paths, scans, statuses) is JSON-shaped already.
pipe(control, function(msg)
    if msg.nav then
        local nav = msg.nav
        if nav.map_image ~= nil then
            local image = nav.map_image
            nav.map_image = nil
            if pending_map_dump then
                hub { nav = { map_image_b64 = b64_encode(image:str()) } }
                nav_status("map_saved", pending_map_dump)
                pending_map_dump = nil
            end
        end
        if nav.costmap ~= nil then
            nav.costmap_b64 = b64_encode(nav.costmap:str())
            nav.costmap = nil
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
    wheel = opts.wheel,
    vmax = 10.0,
    view = ns_view("tuner"),
    diag_view = ns_view("diagwin"),
}

-- What a page sends is what the local window sends. The tuner messages go to
-- the tuner's own dispatcher; the teleop/nav branches ride the control channel.
-- The hub delivers a lazy JSON view, so snapshot it first.
pipe(hub, function(msg)
    local m = json_decode(tostring(msg))
    local lang = m.teleop and m.teleop.lang or m.nav and m.nav.lang
    if lang then
        take_lang(lang)
        return
    end
    if m.teleop then
        control { teleop = m.teleop }
        return
    end
    if m.nav then
        local nav = m.nav
        if nav.load_map_b64 then
            local payload, err = b64_decode(tostring(nav.load_map_b64))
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
    return tuner:_dispatch(m)
end)

-- A page that (re)connects must land on the current state, not the defaults:
-- re-send the model the way a fresh window would have got it, and the
-- diagnostics window too when a browser already opened it.
pipe(hub.events, function(ev)
    local event = json_decode(tostring(ev))
    if event.connected then
        push_strings()
        tuner:_push_initial()
        if tuner.diag_view then tuner:_push_diagnostics() end
    end
end)

on_shutdown(function() tuner:park() end)
