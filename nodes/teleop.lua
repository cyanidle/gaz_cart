-- =============================================================================
--  Teleoperation node: receives twist commands from the teleop panel (the
--  shared ui/Panel/TeleopPanel.qml) and
--  forwards them to the cart's drive function (body twist: v and omega,
--  normalized -1..1 of the cart's full-scale twist).
--
--  Talks to the GUI through cfg.model — a branch() worker namespaced under
--  "teleop" (the panel's model branch key).
-- =============================================================================

---@class TeleopConfig
---@field model Pipable<any, TeleopGuiCommand> GUI node: receives normalized twist commands
---@field drive fun(v: number, omega: number) body twist sink, normalized -1..1 (v forward, omega yaw)
---@field wheel fun(wheel: string?, fraction: number)? single-wheel bench sink, fraction of the cart's top wheel rate

---Wire the teleop node.
---@param cfg TeleopConfig
return function(cfg)
    pipe(cfg.model, function(msg)
        if msg.action == "twist" then
            cfg.drive(msg.v or 0, msg.omega or 0)
        elseif msg.action == "wheel" then
            assert(cfg.wheel, "this cart has no single-wheel bench mode")
            cfg.wheel(msg.wheel, msg.v or 0)
        end
    end)
end
