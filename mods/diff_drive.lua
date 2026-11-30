-- Differential-drive command math kept independent from cart wiring.

local Drive = {}

local function clamp(value, low, high)
    return math.max(low, math.min(high, value or 0.0))
end

---@class DiffDriveLimits
---@field track_width number left-to-right wheel spacing, m
---@field max_linear number linear speed at a normalized command of 1, m/s
---@field max_angular number yaw speed at a normalized command of 1, rad/s
---@field linear_scale number? simulation/drive gain, default 1
---@field angular_scale number? simulation/drive gain, default 1

-- The left modules are mounted mirrored: a positive wheel rate there turns the
-- wheel *backwards* relative to the cart's +x (bench knowledge — the wheels were
-- run on the cart, not deduced). This table is the one place that says so, and
-- both sides use it: the command goes out with a side's sign and the travel that
-- comes back is read with the very same sign, so a command of v > 0 moves +x and
-- the odometry sees +x.
local SIDE_SIGN = { fl = -1, fr = 1, rl = -1, rr = 1 }

---Wheel rate for one side, from the body speed it has to produce there.
---@param side string "fl"|"fr"|"rl"|"rr"
---@param speed number body speed of that side, m/s (+x)
---@return number wheel speed in the module's own sign, m/s
function Drive.wheelRate(side, speed)
    return SIDE_SIGN[side] * speed
end

---The body travel a wheel's own (module-sign) travel means, m along +x.
---@param side string "fl"|"fr"|"rl"|"rr"
---@param travel number travel in the module's own sign, m
---@return number travel along +x, m
function Drive.bodyTravel(side, travel)
    return SIDE_SIGN[side] * travel
end

---Convert normalized body commands into physical wheel targets.
---ROS REP-103: `v` is forward along +x, `omega` is a yaw rate that is positive
---counter-clockwise (to the *left*). Each side runs at the body speed there —
---`v - omega*track/2` on the left, `v + omega*track/2` on the right — and the
---module command carries that side's sign.
---@param v number normalized forward command, -1..1
---@param omega number normalized yaw command, -1..1 (positive = left)
---@param limits DiffDriveLimits
---@return table<string, number> wheels m/s in the module's own sign, fl/fr/rl/rr
---@return number linear m/s
---@return number angular rad/s
function Drive.wheels(v, omega, limits)
    local linear = clamp(v, -1, 1) * limits.max_linear * (limits.linear_scale or 1)
    local angular = clamp(omega, -1, 1) * limits.max_angular * (limits.angular_scale or 1)
    local half = limits.track_width * 0.5
    local left = Drive.wheelRate("fl", linear - angular * half)
    local right = Drive.wheelRate("fr", linear + angular * half)
    return { fl = left, fr = right, rl = left, rr = right }, linear, angular
end

return Drive
