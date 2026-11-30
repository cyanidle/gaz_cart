# `cart.lua sim=1` must come up on a machine with no CAN interface: the bus and
# the whole Cyphal worker are not created, so the cart, the nav stack and the GUI
# run against mocked motors. Launched for a few seconds and killed — what matters
# is that it reached "cart up" and never went looking for a bus.
#
#   cmake -DRADAPTER_BIN=... -DSOURCE_DIR=... -P tests/cart_sim.cmake

if(NOT RADAPTER_BIN OR NOT SOURCE_DIR)
    message(FATAL_ERROR "Use the cart_sim CTest target")
endif()

execute_process(
    COMMAND "${RADAPTER_BIN}" "${SOURCE_DIR}/cart.lua" can0 sim=1 no-webui=1
    WORKING_DIRECTORY "${SOURCE_DIR}"
    TIMEOUT 8
    RESULT_VARIABLE sim_result
    OUTPUT_VARIABLE sim_out
    ERROR_VARIABLE sim_err)
set(sim_log "${sim_out}${sim_err}")

if(NOT sim_log MATCHES "cart up")
    # A cart already running on this machine holds the cart's ports; that says
    # nothing about the bus, which is what this test is about.
    if(sim_log MATCHES "could not listen")
        message(STATUS "cart_sim: the cart's ports are busy here, skipping (no bus was opened)")
        return()
    endif()
    message(FATAL_ERROR "cart.lua sim=1 never came up:\n${sim_log}")
endif()
if(sim_log MATCHES "Could not connect CAN device" OR sim_log MATCHES "Cannot load library socketcan")
    message(FATAL_ERROR "cart.lua sim=1 went looking for the bus:\n${sim_log}")
endif()

# The simulation is a checked argument, not a free-form one.
execute_process(
    COMMAND "${RADAPTER_BIN}" "${SOURCE_DIR}/cart.lua" can0 sim=2
    WORKING_DIRECTORY "${SOURCE_DIR}"
    TIMEOUT 8
    RESULT_VARIABLE bad_result
    OUTPUT_VARIABLE bad_out
    ERROR_VARIABLE bad_err)
if(NOT "${bad_out}${bad_err}" MATCHES "sim expects 1 or 0")
    message(FATAL_ERROR "cart.lua accepted sim=2:\n${bad_out}${bad_err}")
endif()
