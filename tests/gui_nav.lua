-- Offscreen proof of the shared nav panel (ui/Panel/NavPanel.qml) inside the
-- one window's tab bar: the costmap buffer reaches the map, the sidebar reports
-- what the planner published, and the clicks turn into the nav node's commands.
--
--     QT_QPA_PLATFORM=offscreen radapter --gui tests/gui_nav.lua

local REPO = SCRIPT_DIR .. "/.."
local SHOTS = os.getenv("NAV_SHOT_DIR")

local qt = QML_Tester()
local view = QML { url = REPO .. "/qml/Main.qml" }

local sent = {}
pipe(view, function(msg)
    sent[#sent + 1] = json_decode(tostring(msg))
end)

local function last(key)
    for i = #sent, 1, -1 do
        local msg = sent[i]
        local nav = type(msg) == "table" and msg.nav or nil
        if nav and nav[key] ~= nil then return nav[key] end
    end
    return nil
end

-- the planner's costmap buffer: "PMAG", w, h, resolution, origin x/y, one cost
-- byte per cell (see nav_common.hpp)
local W, H = 20, 15
local function costmap()
    local cells = {}
    for y = 0, H - 1 do
        for x = 0, W - 1 do
            local cost = 0
            if x == 0 or y == 0 or x == W - 1 or y == H - 1 then cost = 255
            elseif x == 6 and y > 3 and y < 11 then cost = 120
            elseif x == 12 and y == 8 then cost = 60
            end
            cells[#cells + 1] = string.char(cost)
        end
    end
    return table.concat {
        "PMAG",
        string.pack("<i4", W),
        string.pack("<i4", H),
        string.pack("<f", 0.05),
        string.pack("<f", -0.5),
        string.pack("<f", -0.4),
        table.concat(cells),
    }
end

local costmap_sent = 0
pipe(view, function()
    costmap_sent = costmap_sent + 1
end)

qt:wait(1200)
qt:set_window(0)
assert(qt:find("navPanel"), "the window does not host the shared nav panel")

-- the map is its own tab: the shell hands every panel property the flat
-- `nav_<key>` model key (what gui.lua flattens each cart namespace into)
qt:click_item("tabNav")
qt:wait(200)
assert(qt:prop("navTab", "visible") == true, "the map tab did not come up")

view { nav_costmap = bytes(costmap()) }
view { nav_position = { x = 0.2, y = -0.1, theta = 0.5 } }
view { nav_path = { { x = 0.0, y = 0.0, theta = 0.0 }, { x = 0.4, y = 0.2, theta = 0.3 } } }
view { nav_scan = { points = { { x = 0.3, y = 0.1 }, { x = 0.5, y = -0.2 } } } }
view { nav_status = { reached = false, is_stuck = false } }
view { nav_cmd_vel = { x = 0.1, y = 0.0, theta = 0.05 } }
view { nav_discovery_enabled = true }
qt:wait(400)

local costmap_label = tostring(qt:prop("costmapLabel", "text"))
assert(costmap_label:find("20", 1, true) and costmap_label:find("15", 1, true)
    and costmap_label:find("0.050", 1, true),
    "the sidebar does not report the costmap: " .. costmap_label)
assert(tostring(qt:prop("originLabel", "text")):find("-0.50", 1, true),
    "the sidebar does not report the origin")
assert(tostring(qt:prop("robotLabel", "text")):find("0.20", 1, true),
    "the sidebar does not report the robot pose: " .. tostring(qt:prop("robotLabel", "text")))
assert(tostring(qt:prop("pathLabel", "text")):find("2", 1, true), "the path count is wrong")
assert(tostring(qt:prop("scanLabel", "text")):find("2", 1, true), "the scan count is wrong")
assert(tostring(qt:prop("statusLabel", "text")):find("едет", 1, true)
    or tostring(qt:prop("statusLabel", "text")):find("driv", 1, true),
    "the planner status is not shown: " .. tostring(qt:prop("statusLabel", "text")))

-- a plain left click is a planner target at the clicked map point
local center = qt:center("map")
qt:click(center[1], center[2])
local target
for _ = 1, 40 do
    target = last("target")
    if target then break end
    qt:wait(50)
end
assert(target, "a click on the map sent no target")
assert(type(target.x) == "number" and math.abs(target.x) > 1e-9 or math.abs(target.y) > 1e-9,
    "the target is at the map origin, the click-to-meters mapping is off")
assert(target.theta ~= nil, "the target carries no heading")

-- the right button drops an obstacle
qt:click(center[1], center[2], "right")
local obstacle
for _ = 1, 40 do
    obstacle = last("obstacle")
    if obstacle then break end
    qt:wait(50)
end
assert(obstacle, "a right click sent no obstacle")

-- the sidebar buttons
qt:click_item("cancelBtn")
assert(last("cancel") == true, "cancel did not reach the nav node")
qt:click_item("discoveryBtn")
local discovery
for _ = 1, 40 do
    discovery = last("discovery_enabled")
    if discovery ~= nil then break end
    qt:wait(50)
end
assert(discovery == false, "the discovery toggle did not flip")

if SHOTS then qt:screenshot(SHOTS .. "/gui_nav.png") end
log.info("gui_nav: ok ({} message(s) sent by the panel)", #sent)
shutdown()
