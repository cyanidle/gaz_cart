-- Quick manual check of the speed-command path on real modules: publishes a
-- wheel-rate command (rad/s) on port 4000+node id at 10 Hz and alternates
-- one-second +rate, zero, -rate, zero phases. The zero phase is what rearms
-- the six-step stall recovery (see firmware/README.md), which is why the
-- cadence is one second per phase. The module clamps the target to what its
-- own rail can regulate.

local PORT = {
    speed_cmd    = 4000,  -- Pi -> module, wheel speed (rad/s)
    direct_cmd   = 4050,  -- Pi -> module, open-loop voltage (V), bench debug only
    config       = 4100,  -- Pi -> module, { id, num, den }
}

local BASE = PORT.speed_cmd

local motor = Cyphal {
    can = CAN {
        plugin = "socketcan",
        device = "can0"
    },
    node_id = 103,
    publish = {
        cmd_1 = { type = "uavcan.primitive.scalar.Real32.1.0", port = BASE  + 1 },
        cmd_2 = { type = "uavcan.primitive.scalar.Real32.1.0", port = BASE  + 2 },
        cmd_3 = { type = "uavcan.primitive.scalar.Real32.1.0", port = BASE  + 3 },
        cmd_4 = { type = "uavcan.primitive.scalar.Real32.1.0", port = BASE  + 4 },
    },
}


local function send(val)
    motor {
        cmd_1 = {value = val},
        cmd_2 = {value = val},
        cmd_3 = {value = val},
        cmd_4 = {value = val},
    }
end

send(0)

on_shutdown(function ()
    send(0)
end)

local dir = 0
local rate = 1.2
local target = 0
each(1000, function ()
    if dir == 0 then
        target = rate
    elseif dir == 2 then
        target = -rate
    else
        target = 0
    end
    dir = (dir + 1) % 4
end)

each(100, function ()
    send(target)
end)


pipe(motor, function (msg)
    log(msg)
end)
