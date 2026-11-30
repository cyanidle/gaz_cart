-- The desktop host (mods/gui_host.lua) driven end to end: one window, the
-- cart's namespaces flattened into the shell's flat keys, the panels' messages
-- routed back out under their tab namespace, the language kept on this side, and
-- the tuner's own views injected as tabs instead of windows.
--
--     QT_QPA_PLATFORM=offscreen radapter --gui tests/gui_host.lua

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local socket = require "socket"
local i18n   = require "mods.i18n"
local host_mod = require "mods.gui_host"

local REPO = SCRIPT_DIR .. "/.."
local PORT = 16195

-- ---- the cart's control channel ---------------------------------------------

local received = {}
local cart = WebsocketServer { name = "fake_cart", port = PORT, protocol = "msgpack" }
pipe(cart, function(msg)
    received[#received + 1] = json_decode(tostring(msg))
end)

local function find(ns, key)
    for i = #received, 1, -1 do
        local msg = received[i]
        local inner = type(msg) == "table" and msg[ns] or nil
        if inner and (key == nil or inner[key] ~= nil) then return inner end
    end
    return nil
end

local client = WebsocketClient { url = ("ws://127.0.0.1:%d"):format(PORT), protocol = "msgpack" }

-- ---- the window and the host -------------------------------------------------

local qt = QML_Tester()
local host = host_mod.new {
    client = client,
    i18n = i18n,
    view = QML { url = REPO .. "/qml/Main.qml" },
}

local function wait_for(what, test, ms)
    local waited = 0
    while waited < (ms or 3000) do
        local value = test()
        if value then return value end
        qt:wait(50)
        waited = waited + 50
    end
    error(("timed out waiting for %s"):format(what))
end

qt:wait(1200)
qt:set_window(0)

-- a costmap (the planner's raw buffer: magic, w, h, resolution, origin, one cost
-- byte per cell) — the panel maps clicks to metres only inside a map it has
local function costmap()
    local w, h = 20, 15
    local cells = {}
    for _ = 1, w * h do cells[#cells + 1] = "\0" end
    return table.concat {
        "PMAG",
        string.pack("<i4", w),
        string.pack("<i4", h),
        string.pack("<f", 0.05),
        string.pack("<f", -0.5),
        string.pack("<f", -0.4),
        table.concat(cells),
    }
end

-- ---- the cart's telemetry, flattened into the tab keys -----------------------

host:send_root { lang = i18n.lang }
host:send_root { diagwin_raise = 0 }
cart { nav = {
    costmap = bytes(costmap()),
    position = { x = 1.5, y = 2.5, theta = 0.25 },
    path = { { x = 1.0, y = 2.0, theta = 0.0 }, { x = 1.5, y = 2.5, theta = 0.25 } },
    cmd_vel = { x = 0.1, y = 0.0, theta = 0.05 },
    status = { reached = true, rotated = true },
    discovery_enabled = true,
} }
cart { teleop = { v = 0.42, omega = -0.125, source = "teleop", stopped = false,
    operator = "keyboard" } }
qt:wait(300)

qt:click_item("tabNav")
qt:wait(200)
local pose = tostring(qt:prop("robotLabel", "text"))
assert(pose:find("1.50", 1, true) and pose:find("2.50", 1, true),
    "the nav panel did not get the cart's pose: " .. pose)
assert(tostring(qt:prop("statusLabel", "text")):find("готово", 1, true),
    "the planner status did not arrive: " .. tostring(qt:prop("statusLabel", "text")))
assert(qt:prop("discoveryBtn", "selected") == true, "the discovery state did not arrive")

qt:click_item("tabTeleop")
qt:wait(200)
assert(tostring(qt:prop("cartVLabel", "text")) == "0.420",
    "the teleop panel did not mirror the cart: " .. tostring(qt:prop("cartVLabel", "text")))

-- ---- what the panels send goes back out under its tab namespace --------------

local center = qt:center("map")
assert(center and #center == 2, "the map is not on the window")
qt:click_item("tabNav")
qt:wait(150)
qt:click(center[1], center[2])
local target = wait_for("the planner target on the cart channel", function()
    return find("nav", "target")
end)
assert(math.abs(target.target.x) > 1e-9 or math.abs(target.target.y) > 1e-9,
    "the target sits at the map origin, the click mapping is off")
assert(target.target.theta ~= nil, "the target carries no heading")

qt:click_item("tabTeleop")
qt:wait(150)
qt:click_item("teleHintLabel")
qt:key_press("up")
local twist = wait_for("the twist on the cart channel", function()
    local tele = find("teleop", "action")
    return tele and tele.action == "twist" and tele.v == 1 and tele or nil
end)
assert(twist.v == 1, "the twist did not reach the cart")
qt:key_release("up")

-- ---- the tuner's own views are tabs ------------------------------------------
-- mods/tuner.lua is not part of this test: its placeholder records what the
-- shell sends the tuner namespace, so the routing is what is checked.
local tuner_msgs = {}
host.tuner = {
    _dispatch = function(_, msg) tuner_msgs[#tuner_msgs + 1] = msg end,
}

local function tuner_got(key)
    for i = #tuner_msgs, 1, -1 do
        if tuner_msgs[i][key] ~= nil then return tuner_msgs[i] end
    end
    return nil
end

host:ns_view("tuner") {
    transport = "can", wheel = "fl", wheels = { "fl", "fr", "rl", "rr" },
    params = {}, status = "…", readback = true,
    target_max_rad_s = 5.0, max_voltage = 10.0, min_voltage = -10.0,
}
qt:click_item("tabTuner")
qt:wait(300)
assert(tostring(qt:prop("sourceLabel", "text")):find("fl", 1, true),
    "the tuner tab did not get its namespace: " .. tostring(qt:prop("sourceLabel", "text")))
assert(qt:prop("tuneWheelFl", "selected") == true, "the tuner's wheel is not marked")
qt:click_item("tuneWheelFr")
wait_for("the wheel command", function()
    local msg = tuner_got("wheel")
    return msg and msg.wheel == "fr" or nil
end)

-- the diagnostics namespace raises the tab, the way the tuner's button does
host:ns_view("diagwin") { raise = 1, counters = false, text = "…", status = "стенд" }
wait_for("the diagnostics tab", function()
    return qt:prop("diagPanel", "visible") == true or nil
end)

-- ---- a detached panel is the host's state -----------------------------------
-- The tab asks, the host answers with `<panel>_detached` in the shell's flat key
-- space; nothing about it goes to the cart. «Вернуть» is the same in reverse.
qt:click_item("tabNav")
qt:wait(150)
qt:click_item("detachBtn")
wait_for("the detached panel", function()
    return host.detached.nav == true and qt:prop("detachPlaceholder", "visible") == true or nil
end)
assert(qt:prop("detachBtn", "text") == "Вернуть",
    "the detach button does not offer the way back: " .. tostring(qt:prop("detachBtn", "text")))
qt:click_item("attachBtn")
wait_for("the panel back in its tab", function()
    return host.detached.nav == false and qt:prop("detachPlaceholder", "visible") == false or nil
end)
for _, msg in ipairs(received) do
    assert(msg.nav == nil or msg.nav.detach == nil,
        "a detach is a screen decision and must not reach the cart")
end
-- an unknown name is a warning, not a crash and not a state
host:set_detached("bogus", true)
assert(host.detached.bogus == nil, "an unknown panel became a panel")

-- ---- the language stays on this side ----------------------------------------

qt:click_item("langEn")
qt:wait(400)
assert(i18n.lang == "en", "the language throw did not reach mods/i18n.lua")
assert(tostring(qt:prop("tabNav", "text")) == "Map",
    "the chrome did not follow the language: " .. tostring(qt:prop("tabNav", "text")))
for _, msg in ipairs(received) do
    assert(msg.lang == nil, "the language choice must not reach the cart")
end

log.info("gui_host: ok ({} message(s) reached the cart)", #received)
shutdown()
