local PORT = {
    linear_speed = 7300,  -- module -> Pi, m/s
    speed_cmd    = 4000,  -- Pi -> module, normalized wheel speed, -1..1
    direct_cmd   = 4050,  -- Pi -> module, open-loop voltage (V)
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
local scale = 0.6
local target = 0
each(1000, function ()
    if dir == 0 then
        target = scale
    elseif dir == 2 then
        target = -scale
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
