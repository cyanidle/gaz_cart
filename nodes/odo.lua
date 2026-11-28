-- =============================================================================
--  Odometry node.
--
--  Integrates diff-drive odometry from the per-wheel travel (metres, derived
--  from the module's wheel-angle topic through the cart's wheel radius) and
--  feeds the native tf-style frames worker (odom -> base_link). The modules
--  report travel as a running total since their own boot, so a module restart
--  reads as a jump; the guard below discards that step instead of teleporting
--  the cart.
-- =============================================================================

local Odometry = require "mods.odometry"
local socket   = require "socket"

-- No wheel of this cart can cover more than this in one odometry period, so a
-- larger step is a discontinuity (a module rebooted and restarted its angle).
local MAX_WHEEL_SPEED = 5.0  -- m/s

---@class OdoConfig
---@field track_width number distance between left and right wheels, m
---@field travel fun(): table<string, number> per-wheel absolute travel since the module booted, m
---@field odo_period_ms integer? odometry integration period (default 20)
---@field wheel_travel_stddev number? per-wheel travel 1-sigma uncertainty, m per period
---@field frames Frames? native tf-style worker receiving odom -> base_link
---@field odom_frame string? pose frame id (default "odom")
---@field base_frame string? body frame id (default "base_link")

---Wire the odometry node.
---@param cfg OdoConfig
---@return table odo the live Odometry integrator (:pose(), :velocity(), :odometry())
return function(cfg)
    local odo = Odometry.new {
        trackWidth = cfg.track_width,
        wheelTravelStdDev = cfg.wheel_travel_stddev,
        frameId = cfg.odom_frame,
        childFrameId = cfg.base_frame,
        frames = cfg.frames,
    }

    local last_t = socket.gettime()
    local last_travel = {}
    each(cfg.odo_period_ms or 20, function()
        local now = socket.gettime()
        local dt  = now - last_t
        if dt <= 0 then return end
        last_t = now

        local d = {}
        for wheel, travel in pairs(cfg.travel()) do
            local previous = last_travel[wheel]
            last_travel[wheel] = travel
            local step = previous and (travel - previous) or 0.0
            if math.abs(step) > MAX_WHEEL_SPEED * dt then
                log.warn("wheel {} travel jumped {} m in {} s: ignoring it", wheel, step, dt)
                step = 0.0
            end
            d[wheel] = step
        end
        odo:update(d.fl or 0.0, d.fr or 0.0, d.rl or 0.0, d.rr or 0.0, dt, now)
    end)

    return odo
end
