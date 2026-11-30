-- =============================================================================
--  Desktop GUI host: ONE window (qml/Main.qml over ui/Shell/CartTabs.qml — the
--  very shell a browser mounts), the cart's namespaces flattened into it, the
--  panels' messages routed back out, and map files on this machine.
--
--  The shell binds flat `<tab>_<key>` model keys (`nav_position`,
--  `tuner_params`, `diagwin_text`, …) plus the chrome `lang`. That is exactly
--  what radapter's bridge produces for a browser page from each hub namespace,
--  so this module does the same on the desktop: `{nav = {position = …}}` becomes
--  `{nav_position = …}` on the way in, and a panel message comes back wrapped in
--  its tab namespace (`{nav = {target = …}}`), which is how it is routed.
--
--  The tuner (mods/tuner.lua) is injected two views — `ns_view("tuner")` and
--  `ns_view("diagwin")` — so its window becomes the shell's tuner tab and its
--  Diagnostics button raises the diagnostics tab instead of opening a window.
-- =============================================================================

local M = {}

---@class GuiHostOptions
---@field client table the cart's control websocket (msgpack)
---@field i18n table mods/i18n.lua — the model text is built in its language
---@field view table? the window (default `QML { url = "./qml/Main.qml" }`)
---@field url string? the window's QML file, when `view` is not given
---@field on_lang fun(lang: string)? applied to a language throw before the
---       language is pushed back (mods/tuner.lua re-labels its own rows there)
---@field debug_tag string? prefix for the diagnostic log lines (default "gui")

---@class GuiHost
---@field view table the window
---@field client table the cart's control channel
---@field tuner table? mods/tuner.lua — receives the `{tuner=…}`/`{diagwin=…}` messages
---@field nav_io table? the last map-I/O line as its key and arguments
local GuiHost = {}
GuiHost.__index = GuiHost

---@param opts GuiHostOptions
---@return GuiHost
function M.new(opts)
    assert(opts and opts.client, "gui_host: a control channel is required")
    assert(opts.i18n, "gui_host: mods/i18n.lua is required")
    local self = setmetatable({
        client = opts.client,
        i18n = opts.i18n,
        view = opts.view or QML { url = opts.url or "./qml/Main.qml" },
        on_lang = opts.on_lang,
        tag = opts.debug_tag or "gui",
        nav_io = nil,
        pending_map_dump = nil,
        detached = {},
    }, GuiHost)
    pipe(self.view, function(msg) self:_take(msg) end)
    pipe(self.client, function(msg) self:_telemetry(msg) end)
    self:push_detached()
    return self
end

---The panels the shell has, as a set for the flat `<panel>_detached` keys it
---reads. `mods/gui_panels.lua` holds the list in tab order, shared with the
---browser host.
local PANELS = {}
for _, panel in ipairs(require "mods.gui_panels") do PANELS[panel] = true end

---Tell the shell where each panel lives: in its tab, or in a window of its own
---(a tab that is away keeps a placeholder). The state is this host's — a detach
---is a choice about *this* operator's screen, not about the cart.
function GuiHost:push_detached()
    for panel in pairs(PANELS) do
        local key = panel .. "_detached"
        local out = {}
        out[key] = self.detached[panel] == true
        self.view(out)
    end
end

---@param panel string
---@param detached boolean
function GuiHost:set_detached(panel, detached)
    if not PANELS[panel] then
        log.warn("{}: unknown panel '{}' to detach", self.tag, tostring(panel))
        return
    end
    self.detached[panel] = detached
    local out = {}
    out[panel .. "_detached"] = detached
    self.view(out)
    log.info("{}: {} {}", self.tag, panel, detached and "detached" or "attached")
end

---One namespace as the shell's flat keys.
---@param ns string tab namespace
---@param payload table? the namespace payload
---@return table
function GuiHost.flat(ns, payload)
    local out = {}
    for key, value in pairs(payload or {}) do out[ns .. "_" .. key] = value end
    return out
end

---@param ns string
---@param payload table?
function GuiHost:push(ns, payload)
    self.view(GuiHost.flat(ns, payload))
end

---A message at the root of the model (the language, the diagnostics counter):
---`send_root { lang = "en" }`.
---@param msg table
function GuiHost:send_root(msg)
    self.view(msg)
end

---An injectable view for mods/tuner.lua: a callable that flattens one namespace
---into the window (mods/webui.lua's is a callable that broadcasts it instead).
---@param ns string
---@return table
function GuiHost:ns_view(ns)
    local self_ = self
    return setmetatable({}, {
        __call = function(_, payload) self_:push(ns, payload) end,
    })
end

-- The last map-I/O line is kept as its key and arguments, not as text: a
-- language throw re-renders it instead of leaving the old language on screen.
---@param key string mods/i18n.lua text key
function GuiHost:nav_status(key, ...)
    local args = table.pack(...)
    self.nav_io = { key = key, args = args }
    self:push("nav", { map_io_status = self.i18n.fmt(key, table.unpack(args, 1, args.n)) })
end

---A language tumbler is a local choice: take it, keep it away from the cart.
---@param lang string "ru"|"en"
function GuiHost:take_lang(lang)
    if self.on_lang then self.on_lang(lang) else self.i18n.set(lang) end
    self:send_root { lang = self.i18n.lang }
    if self.nav_io then
        local args = self.nav_io.args
        self:nav_status(self.nav_io.key, table.unpack(args, 1, args.n))
    end
    log.info("{}: language {}", self.tag, self.i18n.lang)
end

---@param url string a `file:///…` URL from the window's file dialog
---@return string path
local function local_file_path(url)
    local path = tostring(url):gsub("^file://", "")
    return (path:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

-- What the window sends: the language stays local, a panel message goes to the
-- cart under its own namespace, the tuner's and the diagnostics' to the tuner.
---@param msg table
function GuiHost:_take(msg)
    if msg.lang then
        self:take_lang(tostring(msg.lang))
        return
    end
    if msg.detach then
        self:set_detached(tostring(msg.detach), true)
        return
    end
    if msg.attach then
        self:set_detached(tostring(msg.attach), false)
        return
    end
    if msg.nav then
        local nav = msg.nav
        -- a map file lives on this machine, while mapping runs on the cart: keep
        -- the I/O here and hand the payload over as MsgPack binary
        if nav.load_map_file then
            local path = local_file_path(nav.load_map_file)
            local file, err = io.open(path, "rb")
            if not file then
                self:nav_status("map_load_failed", tostring(err))
                return
            end
            local payload = bytes(file:read("a"))
            file:close()
            self:nav_status("map_uploading", path)
            self.client { nav = { load_map = payload } }
            return
        end
        if nav.dump_map_file then
            self.pending_map_dump = local_file_path(nav.dump_map_file)
            self:nav_status("map_requesting")
            self.client { nav = { dump_map = true } }
            return
        end
        self.client { nav = nav }
        return
    end
    if msg.teleop then
        self.client { teleop = msg.teleop }
        return
    end
    if msg.tuner then
        if self.tuner then self.tuner:_dispatch(msg.tuner) end
        return
    end
    if msg.diagwin then
        if self.tuner then self.tuner:_dispatch(msg.diagwin) end
        return
    end
    log.debug("{}: un-routed message", self.tag)
end

-- Telemetry from the cart, one cart namespace at a time, flattened into the
-- shell's keys. A dumped map lands on this machine's disk.
---@param msg table
function GuiHost:_telemetry(msg)
    if msg.nav then
        if msg.nav.map_image then
            if self.pending_map_dump then
                local path = self.pending_map_dump
                local file, err = io.open(path, "wb")
                if file then
                    file:write(msg.nav.map_image:str())
                    file:close()
                    self:nav_status("map_saved", path)
                else
                    self:nav_status("map_save_failed", tostring(err))
                end
                self.pending_map_dump = nil
            end
            msg.nav.map_image = nil
        end
        self:push("nav", msg.nav)
        return
    end
    if msg.teleop then
        self:push("teleop", msg.teleop)
        return
    end
    log.debug("{}: un-routed telemetry", self.tag)
end

return M
