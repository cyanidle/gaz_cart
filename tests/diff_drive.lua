-- The drive kinematics and the frame convention the whole stack shares: ROS
-- REP-103, +x forward, +y left, +theta counter-clockwise. The left modules are
-- mounted mirrored, so their wheel rate carries a sign of its own — and the
-- travel odometry is fed has to be read back with that same sign, or a forward
-- command comes out as a spin.

package.path = SCRIPT_DIR .. "/../?.lua;" .. package.path

local Drive = require "mods.diff_drive"

local limits = { track_width = 0.44, max_linear = 0.5, max_angular = 2.0 }

local function body(wheels, track)
    local left = Drive.bodyTravel("fl", wheels.fl)
    local right = Drive.bodyTravel("fr", wheels.fr)
    return { left = left, right = right,
             forward = (left + right) / 2,
             yaw = (right - left) / (track or limits.track_width) }
end

-- `wheels` returns three values (the table, the linear and the angular speed):
-- the extra parentheses keep `body` from taking the other two as its track.
local function drive(v, omega, lim)
    return (Drive.wheels(v, omega, lim or limits))
end

-- ---- forward ---------------------------------------------------------------
local wheels = Drive.wheels(1.0, 0.0, limits)
assert(wheels.fl == -0.5 and wheels.rl == -0.5,
    "the mirrored left side must take the negative of the body speed: " .. tostring(wheels.fl))
assert(wheels.fr == 0.5 and wheels.rr == 0.5, "the right side runs forward: " .. tostring(wheels.fr))
local b = body(wheels)
assert(math.abs(b.forward - 0.5) < 1e-12,
    "a forward command is forward travel, not a spin: " .. tostring(b.forward))
assert(math.abs(b.yaw) < 1e-12, "a straight command yaws: " .. tostring(b.yaw))

-- ---- reverse ---------------------------------------------------------------
b = body(drive(-1.0, 0.0, limits))
assert(math.abs(b.forward + 0.5) < 1e-12, "reverse is -x: " .. tostring(b.forward))
assert(math.abs(b.yaw) < 1e-12, "reverse yaws: " .. tostring(b.yaw))

-- ---- a full left turn: the wheels counter-rotate, the cart does not move ----
b = body(drive(0.0, 1.0, limits))
assert(b.left < 0 and b.right > 0,
    ("a left turn needs the left side backwards: left %s right %s"):format(b.left, b.right))
assert(math.abs(b.forward) < 1e-12, "an in-place turn translates: " .. tostring(b.forward))
assert(math.abs(b.yaw - 2.0) < 1e-9,
    "the yaw rate is the command, not a multiple of it: " .. tostring(b.yaw))

-- ---- a right turn is the same, mirrored ------------------------------------
b = body(drive(0.0, -1.0, limits))
assert(b.left > 0 and b.right < 0, "a right turn is mirrored: " .. tostring(b.left))
assert(math.abs(b.yaw + 2.0) < 1e-9, "the right turn yaws right: " .. tostring(b.yaw))

-- ---- an arc: both a forward speed and a yaw --------------------------------
b = body(drive(0.5, 0.5, limits))
assert(math.abs(b.forward - 0.25) < 1e-12, "the arc's forward speed: " .. tostring(b.forward))
assert(math.abs(b.yaw - 1.0) < 1e-9, "the arc's yaw: " .. tostring(b.yaw))

-- ---- the geometry is the track width, not a gain --------------------------
local wide = body(drive(0.0, 1.0, { track_width = 1.0, max_linear = 0.5, max_angular = 2.0 }), 1.0)
assert(math.abs(wide.yaw - 2.0) < 1e-9,
    "the yaw must not depend on the track width: " .. tostring(wide.yaw))
assert(math.abs(wide.left + 1.0) < 1e-12,
    "a wider cart needs slower wheels for the same yaw: " .. tostring(wide.left))

-- ---- out-of-range commands clamp to full scale -----------------------------
wheels = Drive.wheels(3.0, -7.0, limits)
assert(math.abs(wheels.fr - 0.06) < 1e-12,
    "clamping drifted on the right: " .. tostring(wheels.fr))
assert(math.abs(wheels.fl + 0.94) < 1e-12,
    "clamping drifted on the left: " .. tostring(wheels.fl))

print("diff_drive: OK")
shutdown()
