cmake_minimum_required(VERSION 3.16)
project(gaz_cart VERSION 0.1.0 LANGUAGES CXX C)

option(GAZ_BUILD_FRAMES "Build the gaz_frames plugin" ON)
option(GAZ_BUILD_NAV "Build the gaz_nav plugin" ON)
option(GAZ_BUILD_SLAM "Build the gaz_slam plugin" ON)
option(GAZ_BUILD_JOYSTICK "Build the gaz_joystick HID plugin" ON)
option(RADAPTER_GUI "Enable GUI capabilities" OFF)

set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)

# Unified packaging target:
#   cart — merged native plugins (frames, nav, slam); the engine ships as the
#          separate radapter-headless DEB, the Lua runtime as a repo checkout
#   gui  — GUI radapter + gui.lua + QML UI (the controller PC)
#   none — no unified package; plugins are packaged separately (development)
#   auto — pick cart for a clean headless all-plugin configure, gui when
#          RADAPTER_GUI=ON, none otherwise
set(GAZ_PACKAGE_TARGET "auto" CACHE STRING "Unified package target: cart, gui, none, or auto")
set_property(CACHE GAZ_PACKAGE_TARGET PROPERTY STRINGS auto cart gui none)

if(GAZ_PACKAGE_TARGET STREQUAL "auto")
    set(GAZ_PACKAGE_TARGET "")
    if(RADAPTER_GUI)
        set(GAZ_PACKAGE_TARGET gui)
    elseif(NOT RADAPTER_SDK_ONLY AND NOT RADAPTER_STATIC AND
           GAZ_BUILD_FRAMES AND GAZ_BUILD_NAV AND GAZ_BUILD_SLAM)
        set(GAZ_PACKAGE_TARGET cart)
    endif()
elseif(GAZ_PACKAGE_TARGET STREQUAL "none")
    set(GAZ_PACKAGE_TARGET "")
endif()

if(GAZ_PACKAGE_TARGET STREQUAL "cart" AND (RADAPTER_GUI OR RADAPTER_SDK_ONLY OR RADAPTER_STATIC OR
   NOT GAZ_BUILD_FRAMES OR NOT GAZ_BUILD_NAV OR NOT GAZ_BUILD_SLAM))
    message(FATAL_ERROR "GAZ_PACKAGE_TARGET=cart requires headless shared radapter and all three plugins. Set RADAPTER_GUI/RADAPTER_SDK_ONLY/RADAPTER_STATIC=OFF and GAZ_BUILD_FRAMES/GAZ_BUILD_NAV/GAZ_BUILD_SLAM=ON, or GAZ_PACKAGE_TARGET=none for development.")
endif()
if(GAZ_PACKAGE_TARGET STREQUAL "gui" AND (NOT RADAPTER_GUI OR RADAPTER_SDK_ONLY OR RADAPTER_STATIC))
    message(FATAL_ERROR "GAZ_PACKAGE_TARGET=gui requires a GUI shared build. Set RADAPTER_GUI=ON and RADAPTER_SDK_ONLY/RADAPTER_STATIC=OFF, or GAZ_PACKAGE_TARGET=none for development.")
endif()

# radapter fetches Boost via CPM on the first add; CPM ignores any later add
# under the same name, so request the components the plugins need (slam's
# serialization) before the fetch happens.
if(GAZ_BUILD_SLAM)
    list(APPEND BOOST_INCLUDE_LIBRARIES serialization)
endif()

add_subdirectory(radapter)
if(GAZ_BUILD_FRAMES)
    add_subdirectory(plugins/frames)
endif()
if(GAZ_BUILD_NAV)
    add_subdirectory(plugins/nav)
endif()
if(GAZ_BUILD_SLAM)
    add_subdirectory(plugins/slam)
endif()
if(GAZ_BUILD_JOYSTICK)
    add_subdirectory(plugins/joystick)
endif()

include(cmake/Packaging.cmake)

if(NOT CMAKE_CROSSCOMPILING AND GAZ_PACKAGE_TARGET)
    enable_testing()
    add_test(NAME packaging_smoke_${GAZ_PACKAGE_TARGET}
        COMMAND ${CMAKE_COMMAND}
            -DBUILD_DIR=${CMAKE_BINARY_DIR}
            -DSTAGE_DIR=${CMAKE_BINARY_DIR}/packaging-smoke
            -DSOURCE_DIR=${CMAKE_SOURCE_DIR}
            -DRADAPTER_BIN=$<TARGET_FILE:radapter>
            -DPKG_TARGET=${GAZ_PACKAGE_TARGET}
            -DCONFIG=$<CONFIG>
            -P ${CMAKE_CURRENT_SOURCE_DIR}/tests/packaging/stage.cmake)
    set_tests_properties(packaging_smoke_${GAZ_PACKAGE_TARGET} PROPERTIES TIMEOUT 60)
endif()

if(NOT CMAKE_CROSSCOMPILING AND TARGET radapter)
    enable_testing()
    foreach(script config_defs diff_drive drive_mux joystick_axes teleop_switch tuner_help i18n
                    tuner_output serial_parse webgui_bridge qml_ui)
        add_test(NAME ${script}
            COMMAND $<TARGET_FILE:radapter> ${CMAKE_CURRENT_SOURCE_DIR}/tests/${script}.lua)
        set_tests_properties(${script} PROPERTIES TIMEOUT 30)
    endforeach()
    # `cart.lua sim=1` runs the whole stack with no CAN interface at all.
    add_test(NAME cart_sim
        COMMAND ${CMAKE_COMMAND}
            -DRADAPTER_BIN=$<TARGET_FILE:radapter>
            -DSOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/tests/cart_sim.cmake)
    set_tests_properties(cart_sim PROPERTIES TIMEOUT 60)
    # The tuner window over its CAN transport, against a fake service channel in
    # the same process: runs offscreen, so it needs no hardware and no display.
    if(RADAPTER_GUI)
        add_test(NAME gui_tuner
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_tuner.lua)
        set_tests_properties(gui_tuner PROPERTIES TIMEOUT 120)
        # The diagnostics window the tuner's button opens: the counters live
        # there and a recording can be started and stopped from the window.
        add_test(NAME gui_diag
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_diag.lua)
        set_tests_properties(gui_diag PROPERTIES TIMEOUT 120)
        # The shared teleop panel in its desktop window: keys drive the twist,
        # the stop organ overrides, the bench mode picks one wheel.
        add_test(NAME gui_teleop
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_teleop.lua)
        set_tests_properties(gui_teleop PROPERTIES TIMEOUT 120)
        # The shared nav panel in its desktop window: the costmap buffer reaches
        # the map and the clicks become the nav node's commands.
        add_test(NAME gui_nav
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_nav.lua)
        set_tests_properties(gui_nav PROPERTIES TIMEOUT 120)
        # The one window: four tabs over the shared shell, the tuner's wheel
        # selector, the diagnostics tab its own button raises, the tumbler.
        add_test(NAME gui_main
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_main.lua)
        set_tests_properties(gui_main PROPERTIES TIMEOUT 120)
        # The desktop host: the cart's namespaces flattened into the shell, the
        # panels' messages routed back out, the language kept on this side.
        add_test(NAME gui_host
            COMMAND ${CMAKE_COMMAND} -E env QT_QPA_PLATFORM=offscreen
                $<TARGET_FILE:radapter> --gui ${CMAKE_CURRENT_SOURCE_DIR}/tests/gui_host.lua)
        set_tests_properties(gui_host PROPERTIES TIMEOUT 120)
    endif()
endif()
