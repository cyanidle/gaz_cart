# AGENTS.md

Guidance for working in the `gaz_cart` repository.

## What this is

Firmware + control stack for a differential-drive robot cart. Four BLDC wheel
modules (STM32G474, `firmware/`) talk to a Raspberry Pi over Cyphal/CAN. The Pi
runs [radapter](radapter/) Lua scripts (`cart.lua`) to drive the cart and
compute odometry. A separate host runs `gui.lua` — the tuning GUI — over a
websocket.

## Commit intermediate work

Commit as you go. A long bring-up or debugging session must never end with the
tree dirty — every coherent step lands in a commit before you move on:

- One logical step per commit, in the repo that owns it: the submodule first
  (`firmware/`, `firmware/Drivers/libvoltbro`, `libcxxcanard`, `radapter/`), then
  the parent pointer bump here as a separate commit.
- Bench-driven fixes commit **with their evidence**: the measured register dump,
  `S` telemetry samples or `v` values that prove the change belong in the
  message, because the hardware is not repeatable for a future reader.
- Intermediate is fine, broken is not: the tree must configure and build
  (`ninja -C build`, or the matching build dir) and the host tests
  (`ctest --test-dir tests/build`) must pass in every commit you leave behind.
- Leave no debugging leftovers: probe scripts, one-off logs and flash images go
  to the scratchpad, not into the repository.

## Layout

- `firmware/` — STM32 wheel-module firmware (git submodule). Uses `libvoltbro`
  (`firmware/Drivers/libvoltbro`, also a submodule) and `libcxxcanard`.
- `radapter/` — the radapter engine (git submodule). See `radapter/CLAUDE.md`.
- `plugins/` — the native radapter plugins built by this repo: `frames/`
  (`gaz_frames`), `nav/` (`gaz_nav`), `slam/` (`gaz_slam`) and `joystick/`
  (`gaz_joystick`); each carries its own `CMakeLists.txt`, `definitions.lua`
  and smoke scripts.
- `cart.lua` — cart runtime: drives the 4 modules and integrates odometry. It
  owns the wheel geometry alone (`WHEEL_RADIUS` 0.34 m, top speed `MAX_LIN_SPD`
  0.5 m/s): the twist sources are normalized, the cart turns them into per-wheel
  rad/s right before commanding a module and scales the angle topic back into
  metres for odometry. It also **serves the browser GUI itself** (see
  `mods/webui.lua`): `radapter cart.lua can0` is the whole stack, page included.
  `webui-host=127.0.0.1` keeps the page and its json hub on the cart (they bind
  every interface by default), and `no-webui=1` leaves the page out — a bring-up
  that wants no extra listeners. That is the **only** web GUI entry point: the
  page is useless without the cart it binds to.
  **`sim=1` replaces the hardware with a simulation** (`GAZ_SIM=1` says the same
  for a launcher that cannot pass arguments): the motors are mocked from the
  commanded twist and the lidar raycasts a seeded obstacle set, and the CAN bus
  with the whole Cyphal worker is not opened at all — `radapter cart.lua sim=1`
  runs the complete stack, GUI page included, on a machine with no interface and
  no modules. Everything the modules would answer (config replies, command
  verdicts, telemetry) is simply absent there, so the tuner's read-back has
  nothing to read.
- `mods/webui.lua` — the browser GUI host: serves `ui/Shell/CartTabs.qml` — a tab
  bar over the shared `ui/Panel/` files the desktop windows host — as a page
  through radapter's `QmlPage`, runs the json hub the pages connect to, and
  bridges both to the cart's own two websockets over loopback. The page's look is
  `ui/webui.css`, served as `/theme.css` (`theme=` overrides it): the QML carries
  the structure, the theme the styling.
- `mods/odometry.lua` — diff-drive odometry from per-wheel linear velocity.
- **Frame convention: ROS REP-103, everywhere.** +x is forward, +y is left,
  +theta is counter-clockwise (a left turn is a positive `omega`), and the map is
  drawn +y up. `mods/diff_drive.lua` is where the body twist becomes wheel
  rates — each side runs at the body speed *there* (`v ∓ omega·track/2`) — and
  where the one wiring fact lives: **the left modules are mounted mirrored**, so
  their positive wheel rate turns the wheel backwards and their command carries
  a side sign (`SIDE_SIGN`). The travel read back from the modules carries the
  same sign (`Drive.bodyTravel`), which is what keeps odometry agreeing with the
  command: without it a forward command integrates as a spin. `tests/diff_drive.lua`
  pins the kinematics (forward is +x, a left turn is +theta and no translation,
  a wider cart needs slower wheels for the same yaw). The stick is the same
  conversion at the input end: the URCJ reports HID signs (+y is the stick
  pulled *back*, +x is to the right), so `mods/joystick_axes.lua`'s
  `CART_INVERT` runs both teleop axes inverted — that is the HID → REP-103
  conversion, not a per-unit trim — and `tests/joystick_axes.lua` pins the chain
  from a stick deflection to the wheel commands it produces.
- `mods/config_defs.lua` — single source of truth for runtime-tunable config values,
  shared by `cart.lua` and the tuner. **Keep the `id`s in sync with the
  `ConfigId` enum in `firmware/App/config_ids.h`** (`tests/config_defs.lua`
  checks the table against it). Ids never shift: 0 (wheel diameter) and 16
  (max speed) are retired holes the table skips — the wheel geometry and the top
  speed live in the cart now. `READ_REQUEST_NUM`/`READ_REQUEST_VALUE` beside the
  table are the config read-back magic, not parameters.
- `mods/drive_mux.lua` — arbiter every drive source goes through: the last source
  that commanded a non-zero twist owns the wheels, and the joystick stop organ
  gates all of them. `mods/joystick_axes.lua` — axis shaping (deadzone, inversion)
  and the stop organ itself, shared by `nodes/joystick.lua` and `debug/motor.lua`.
- `mods/tuner.lua` — **the** tuner, transport-agnostic: `Tuner.new{transport="can"}`
  drives one wheel through `cart.lua`'s service channel, `transport="serial"` uses
  a module's USART2 bench channel directly (per-phase diagnostics). Both
  transports read the live values back — serial through `G<id>`, CAN through a
  config write carrying the READ magic, which the module answers on the
  config-reply topic (4150) instead of applying — so the sliders start from what
  the module runs, and switching the wheel re-reads the one it joins. Both also
  carry the module commands (calibrate — serial letter `A`,
  over CAN the command topic 4200), with the module's verdict as a status line.
  **The stop is the reset**: the tuner's Сброс / Reset zeroes both set-points
  *and* sends the module's reset command, which zeroes the module's own
  set-points and pulses the bridge — that is what clears a latched driver fault,
  so there is no second button for it. `mods/tuner_help.lua` — per-parameter hover text plus the sketch kind
  (`ui/Widget/ParamHelp.qml` draws it; hovering a parameter's **name** opens it,
  not the slider or the value field), checked against `config_defs` by
  `tests/tuner_help.lua`. The tuner view itself lives in `ui/Panel/TunerPanel.qml`
  (see `ui/` below): `qml/Tuner.qml` is the desktop shell around it (wheel
  selector, source line, language tumbler, the serial bench's aux chart) and
  `qml/TunerWindow.qml` the window. `gui.lua` opens it (CAN by default,
  `serial=<port>` for a bench module)
  and `debug/tune.lua` is a thin serial launcher over the same files (`lang=ru|en`
  as well). **A second window comes with it**: `qml/DiagWindow.qml` →
  `qml/Diag.qml`, opened by the tuner's own **Диагностика / Diagnostics button**
  (`mods/tuner.lua` creates it on the first press and raises it afterwards), so
  both entry points get it. Its view is `ui/Panel/DiagPanel.qml` — the very file
  the browser page shows as its second tab — so `qml/Diag.qml` keeps only the
  window's language seed and model keys. The module's own output — the `K`
  counters, the `W` loop-trace dump, EEPROM and boot lines (`# …`) — lands in its
  scrollback, which is why the counters/trace buttons live there and not in the
  tuner's status bar;
  the same window starts and stops **recording** (what the transport delivers: the
  module's lines on serial, one JSON object per `{state}` snapshot over CAN, which
  carries nothing else), defaulting to
  `$XDG_DATA_HOME/gaz-gui/tune-<date>.log` — never the checkout. Numeric entry
  goes through the `qml/Num` singleton, which takes
  either decimal separator: `parseFloat` stops at a comma, and a `DoubleValidator`
  follows the platform locale (`LC_NUMERIC`) — where it calls the typed text
  Invalid, Qt Quick never emits `editingFinished` and the edit is lost in silence
  (`tests/gui_tuner.lua`/`tests/gui_config.lua` type both separators).
- Localization — one tumbler (`qml/LangSwitch.qml`) switches the whole GUI
  between **Russian (default, not persisted)** and English, in every open window
  at once. Chrome text lives in the QML singleton `qml/Tr/Tr.qml`
  (`Tr.t/tf/sourceName`); a singleton rather than a per-window property because
  radapter gives one `QQmlEngine` per Instance, shared by all its QML workers
  (`radapter/src/workers/gui/gui.cpp`), so every window resolves the same
  instance. Model text (parameter names and units, hover help, status lines,
  fault names) travels through the GuiModel, so it is picked in Lua:
  `mods/i18n.lua` for the status lines, `label_ru`/`unit_ru` beside every
  `mods/config_defs.lua` id, `what = {en=…, ru=…}` in `mods/tuner_help.lua`, and
  `Tuner:set_lang` rebuilds and re-pushes the parameter list. The tumbler sends
  `{lang=…}` to its view's model; `gui.lua` routes it and **never forwards it to
  the cart**, and the tuner accepts it even while `inert`. A new
  user-visible string must be added in both languages or `tests/i18n.lua` (QML
  keys + call sites) / `tests/tuner_help.lua` fail.
- `gui.lua` — the GUI on the controller PC: **one window** (`qml/Main.qml`, an
  `ApplicationWindow` hosting `ui/Shell/CartTabs.qml` — the very shell the
  browser page mounts), with a tab each for the tuner, teleop, the map and the
  diagnostics; a tab sent «Отдельно» is the same shell mounted for that one panel
  in its own `Window` (its panel built behind a `Loader`), and «Вернуть» in that
  window or in the tab's placeholder brings it home. `mods/gui_host.lua` is the host behind it: it flattens
  each cart namespace into the flat `<tab>_<key>` keys the shell binds
  (`tuner_params`, `nav_position`, …), fans the shell's messages back out by
  namespace, routes `{lang=…}` and keeps the detach state. It connects to
  `cart.lua`'s websockets from another host.
- **A detached panel, both ways.** The shell (`ui/Shell/CartTabs.qml`) has
  `panel = "<tab>"` for a view of one panel alone, an `openPage`/`closePage` pair
  the host fills in (the browser opens and closes browser tabs with them; a
  native window is declarative and needs neither), and reads the state as
  `<tab>_detached` in the model — `mods/gui_host.lua`'s and `mods/webui.lua`'s,
  never the cart's, because where a panel sits is a property of the operator's
  screen. The page the browser host serves at `?panel=<tab>` mounts the same
  shell with `panel` set; only a namespace that page bridges is accepted as a
  name. `mods/gui_panels.lua` holds the tab list the two hosts share.
  **The control lives in the tab itself** (`ui/Widget/TabButton.qml`): the label
  selects the tab, the `⧉` at its right edge detaches it, and the same corner
  shows `↩` while the tab is away. A single-panel shell shows its panel even
  though `<tab>_detached` is what put it there — `tabShown()` in the shell (the
  flag says *where* the panel lives, not that it is hidden); reading it as
  "hidden" is what made a detached window come up empty.
  **Two rules keep the page responsive** (measured, see `docs/qml-web.md`): a
  panel's `send` is passed **by reference** (`send: shell.sendNav`), never a
  closure in a binding — a fresh function object per re-evaluation re-runs the
  whole panel tree on every push (43 000 property writes a second, ~80 % of the
  main thread) — and the hub bridge applies only the keys a message carries,
  not the whole namespace per push.
- `ui/` — the QML sources **both** front ends share: `Widget/` (Slider,
  NumField, TextField, Button, TabButton, Chart, ParamRow, ParamHelp), `Panel/TunerPanel.qml`,
  `Panel/DiagPanel.qml` and `Panel/TeleopPanel.qml` (keyboard teleop: arrows/WASD,
  Space as the dead-man switch, the cart-command mirror, the bench single-wheel
  mode — `Timer` streams the twist and `Keys` takes the keyboard on the page
  too), and `Shell/CartTabs.qml` — the browser page's tab bar
  over those panels. They are plain Qt Quick files: the desktop
  `qml/Tuner.qml`/`qml/Diag.qml` are thin shells hosting one shared panel each
  (wheel selector, source line, language tumbler and the serial bench's aux chart
  live in `Tuner.qml`), and `cart.lua` (through `mods/webui.lua`) serves the very
  same panels behind one tab bar through radapter's `QmlPage` + hub bridge — one
  hub namespace per tab (`view="tuner"` flat, `views={diagwin="diagwin"}`
  prefixed). See `docs/qml-web.md` for the dialect both accept (anchors to `parent`
  or a sibling id, Row/Column, Repeater/ListModel, Canvas paint, lazy bindings;
  no object literals inside a binding, no Qt Quick Controls in a shared file,
  and **every value ends with `;`** — the engine rejects an unterminated one).
  `Timer`, `Keys.onPressed`/`onReleased` (with `event.key` in Qt's codes, so
  `Qt.Key_Left` reads the same both ways), `focus` and `enabled` all work on the
  page, so a shared file drives a stream and the keyboard like a native window
  (`tests/gui_teleop.lua` proves it offscreen, the page check runs in Chrome).
  Styling is **not** in the QML: `ui/webui.css` is the browser theme (every base
  type keeps `qc-<Type>`, every component instance also gets `qc-c-<Name>`,
  `objectName` → `data-qc-name`, `pressed`/`selected`/`enabled` →
  `qc-pressed`/`qc-selected`/`qc-disabled`, so the theme can target any of them
  and override with `!important`). `tests/qml_ui.lua` compiles the
  shared tree, `tests/gui_tuner.lua`/`tests/gui_diag.lua` drive the desktop
  windows, `tests/webgui_bridge.lua` the bridge and the served theme.
- `plugins/joystick/` — native `gaz_joystick` plugin: a HID **source** worker for the
  Universal RC Joystick (`/dev/hidraw*`) that emits `{axes, buttons, raw}`.
  `nodes/joystick.lua` turns it into a drive source (throttle on one axis, turn
  on the other, the slider as a stop organ) once `cart.lua`'s `JOYSTICK` tunable
  names its hidraw node, and the axis signs it is wired with are
  `JoystickAxes.CART_INVERT` (see the frame convention above).
  `plugins/joystick/install-udev.sh` installs the plugdev access rule, and it is
  not part of the `gaz-cart` DEB yet.

## Submodules are vendored forks

`firmware/`, `radapter/`, and the nested `libvoltbro` / `libcxxcanard` are our own
forks, not pristine upstream. **Fix bugs directly in the submodule source** —
don't work around library bugs from the app side. Commit the fix in the
submodule, then bump the pointer in the parent repo.

## Building the firmware

When working with the driver code, build with **`ninja -C build`** run from the
`firmware/` subdirectory. The toolchain (`arm-none-eabi-gcc`) and the configured
`build/` directory are already present. Flash through the repository scripts:
start `firmware/scripts/openocd.sh`, then run
`python3 firmware/scripts/upload.py firmware/build/vbcore.elf` (an ELF carries
its own load address; a BIN is written at `0x08000000`). The upload script waits
for each OpenOCD command and verifies the image before resetting the target.

`VB_MOTOR_IMPL` picks the wheel
controller: `simplefoc` (default, hall FOC with d/q current control over the
board shunts on the vendored Arduino-FOC tree), `sixstep` (libvoltbro six-step
commutation + external velocity PID) or `voltbro-foc` (libvoltbro FOC); all
three sit behind `App/motor_backend.h` and expose the same Cyphal ports and
config ids.

## Packaging

`GAZ_PACKAGE_TARGET` selects the unified package:

- `cart` — the merged native plugin DEB (frames + nav + slam). Native parts
  only: the engine ships as the separate `radapter-jit-headless` DEB and the Lua
  runtime is deployed from a repository checkout (the RPi)
- `gui` — GUI radapter + `gui.lua` + QML UI (the controller PC)
- `none` — no unified package; plugins are packaged separately (development)
- `auto` (default) — `cart` for a clean headless all-plugin configure, `gui`
  when `RADAPTER_GUI=ON`, `none` otherwise

`scripts/packages.sh [x64|arm64]` (default `arm64`) builds the whole stack
from the vendored submodule pins and drops three artifacts into `${OUT:-out}`:

- `radapter-jit-headless_<ver>_<arch>.deb` — the engine (`/usr/bin/radapter`,
  `/usr/lib/libradapter-sdk.so`) on the LuaJIT runtime, built by
  `radapter/scripts/Dockerfile.cross` (or `.native` for x64)
- `radapter-ros_<ver>_<arch>.deb` — the ROS2 bridge plugin
  (`/usr/lib/radapter/plugins/libradapter_ros.so`), built from a ROS Jazzy
  sysroot via `radapter/scripts/Dockerfile.ros`; its dependencies pull in (and
  thus verify) a matching ROS 2 Jazzy installation on the target
- `gaz-cart_<ver>_<arch>.deb` — the merged native plugins, built by
  `scripts/Dockerfile.cross` (or `.native` for x64)

All three are built against LuaJIT (`RADAPTER_JIT=ON`), so the engine DEB the
plugins depend on is the one the script ships and `dpkg -i out/*.deb` accepts
them together. The plugin DEBs carry no Lua ABI of their own.

The Lua cart runtime is not packaged: deploy a repository checkout and run
`radapter /path/to/gaz_cart/cart.lua <can-device> [ros-plugin-dir]`.
Individual DEBs can also be built directly with
`docker buildx build -f <dockerfile> --target <target> --output=out .`
(`headless-pkg`, `cross-deb-pkg`/`native-deb-pkg`, `pkg`). The arm64 sysroot
stages execute arm64 apt, so the builder needs arm64 binfmt/QEMU or native
arm64 execution. Do not change host binfmt registration without approval.
`docker buildx build --check -f <dockerfile> .` checks a recipe without
executing its build stages. Dependency names inside the containers are pinned
to the container distribution with `GAZ_DEB_DISTRIBUTION=bookworm`; do not
reuse them for another distro.

Native packaging requires Debian/Ubuntu, `dpkg-dev`, and the Qt6/Ceres/Eigen/
TBB development packages (boost serialization is built from source by CPM as
a static PIC library embedded into the slam plugin, so no system boost and no
versioned `libboost-serialization*` runtime dependency). It uses
`dpkg-shlibdeps` (>= 1.17) to derive dependencies from the native binaries,
not Bookworm package names; `libradapter-sdk.so` is resolved from the build
tree, so the engine DEB does not need to be installed first. Non-Debian
development builds remain supported, but native DEB creation is not supported
there.

```sh
cmake -S . -B build-headless -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr -DGAZ_PACKAGE_TARGET=cart \
    -DRADAPTER_GUI=OFF -DRADAPTER_SDK_ONLY=OFF -DRADAPTER_STATIC=OFF \
    -DRADAPTER_JIT=OFF -DRADAPTER_JIT_STATIC=OFF \
    -DGAZ_BUILD_FRAMES=ON -DGAZ_BUILD_NAV=ON -DGAZ_BUILD_SLAM=ON
cmake --build build-headless -j 4
ctest --test-dir build-headless -R '^packaging_smoke' --output-on-failure
cpack --config build-headless/CPackConfig.cmake -B build-headless -G DEB
```

For the controller PC, configure the same way with `-DRADAPTER_GUI=ON`
(target defaults to `gui`) to produce `gaz-cart-gui`. Use separate build
directories for development GUI and deployment builds.

**Wipe the build directory after a radapter update that touches its CPM
bootstrap.** radapter bootstraps CPM through `radapter/cmake/get_cpm.cmake`,
which downloads CPM into the build tree; a cached `CPM_FILE` pointing at the
retired vendored `radapter/cmake/CPM.cmake` makes CPM abort early and every
`CPMAddPackage` call fails with `Unknown CMake command "CPMAddPackage"`.

**Drop a stale cached Boost with `BOOST_CACHE_BUST=1 scripts/packages.sh
arm64`.** The DEB images keep `CPM_SOURCE_CACHE` in one build-cache mount
(`/cpm`) shared by both architectures, so a Boost tree fetched once is reused
by every later build; `BOOST_CACHE_BUST` (any non-empty value) deletes
`/cpm/boost` before configure and lets CPM re-download it, leaving the other
cached packages in place. CPM stores a package under its lowercased name, so
Boost lives in `/cpm/boost` regardless of the case of `CPMAddPackage(NAME
Boost ...)`.

**That re-download only extracts under a UTF-8 locale.** `boost-1.92.0-cmake.7z`
stores its pathnames as UTF-16LE and libarchive converts them through the
locale, so under the base image's default POSIX locale extraction aborts with
`Pathname cannot be converted from UTF-16LE to current locale` — which is why
the bookworm builder stages do `ENV LANG=C.UTF-8`. Before that, `/cpm/boost`
had only ever been populated by the ROS Jazzy image (which sets `LANG=C.UTF-8`
itself) through the shared mount, and the pure-bookworm builds silently reused
it.

radapter fetches Boost through CPM for its fiber support, and CPM ignores a
second `CPMAddPackage` under the same name. A project embedding radapter as a
subdirectory must therefore extend `BOOST_INCLUDE_LIBRARIES` before
`add_subdirectory(radapter)` rather than fetching Boost again — that is how
slam gets `serialization` from the same static PIC Boost, so the plugin still
embeds it and needs no `libboost-serialization*` runtime package.

Cart deployment on the RPi composes three pieces:

- `radapter-jit-headless` DEB: `/usr/bin/radapter`, `/usr/lib/libradapter-sdk.so`.
- `gaz-cart` DEB: `/usr/lib/radapter/plugins/libgaz_{frames,nav,slam}.so`;
  depends on `radapter-jit-headless | radapter-jit-gui` and
  `libqt6serialbus6-plugins`; conflicts with the separate gaz plugin packages
  and `gaz-cart-gui`.
- the Lua runtime from a repository checkout (`cart.lua`, `mods/`, `nodes/`);
  `require` finds `mods`/`nodes` next to `cart.lua`, no `LUA_PATH` needed.
- optional `radapter-ros` DEB: `/usr/lib/radapter/plugins/libradapter_ros.so`;
  pass `/usr/lib/radapter/plugins` as `cart.lua`'s ros-plugin-dir argument.

Installed layout (`gaz-cart-gui`): `/usr/bin/radapter` (GUI build),
`/usr/bin/gaz-gui` launcher, the shared SDK, `/usr/share/gaz-gui/gui.lua`,
`qml/*.qml` (plus the `qml/Tr/` singleton), and the Lua modules `gui.lua` loads
at runtime (`mods/config_defs.lua`, `mods/i18n.lua`, `mods/tuner.lua`,
`mods/tuner_help.lua`).

Only named runtime/plugin components are packaged, never `Unspecified` headers,
static archives, GUI/QML, firmware, or the radapter test plugin. LuaSocket and
LuaFileSystem are embedded in the engine, which links the system LuaJIT
(`libluajit-5.1-2` or `libluajit2-5.1-2`) in the packaged builds; no Lua modules
need to be installed. QtGui is required for nav image processing, not a
desktop/display. Qt's SocketCAN backend (`libqt6serialbus6-plugins`) is an
explicit dependency of `gaz-cart`.

Install with `sudo apt install ./radapter-jit-headless_*.deb ./gaz-cart_*.deb`
(plus `./radapter-ros_*.deb` on ROS machines). Installation does **not** start
the cart, install a service, or configure CAN/serial hardware. After
configuring the correct CAN interface/bitrate and serial permissions, launch
manually from the repository checkout. Bare plugin names use radapter's system
plugin directory. Do not store writable state under `/usr/share`.

Safe installed-package verification (from a repository checkout):

```sh
timeout 15s radapter /path/to/gaz_cart/tests/packaging/smoke.lua
```

The `packaging_smoke_cart` / `packaging_smoke_gui` CTests stage only package
components under `build-headless/packaging-smoke/usr`, check required/forbidden
files (the cart package must contain neither the engine nor Lua; the gui
package must contain no cart plugins), and — for `cart` — run the build's
`radapter` on the source-tree smoke script from an unrelated cwd. It sets
`QT_PLUGIN_PATH` only to relocate the staged plugin directory, without
`LD_LIBRARY_PATH` or Lua paths. The smoke loads all plugins and imports Lua
modules but never evaluates `cart.lua` or creates hardware workers. The gui
target is layout-verified only (QML needs a display). **Never use cart startup
as an install test:** the hardware runtime can send wheel configuration and
motor commands. Restrict access to the control websocket (default port 6080);
package installation does not add authentication, command arbitration, or an
emergency stop.

## Cyphal ports

Each module derives its ports from its (DIP-switch) node id:

| Port base | + node id | direction | type                              | meaning              |
|-----------|-----------|-----------|-----------------------------------|----------------------|
| 7100      | angle     | module →  | `uavcan.si.unit.angle.Scalar`       | accumulated wheel angle since boot, rad (signed) |
| 7200      | velocity  | module →  | `uavcan.primitive.scalar.Real32`    | wheel angular vel, rad/s |
| 4000      | speed cmd | → module  | `uavcan.primitive.scalar.Real32`    | wheel speed command, rad/s |
| 4050      | direct cmd| → module  | `uavcan.primitive.scalar.Real32`    | open-loop voltage, V — bench/tuner debug only, never the cart's drive path |
| 4100      | config    | → module  | `uavcan.primitive.array.Integer32`  | `{id, numerator, denominator}`; numerator `-999999` marks a read request |
| 4150      | config reply | module → | `uavcan.primitive.array.Integer32` | `{id, numerator, denominator}` of the live value |
| 4200      | command   | → module  | `uavcan.primitive.scalar.Integer32` | module command code: 1 = calibrate, 2 = reset (`MODULE_CMD_*` in `mods/config_defs.lua`) |
| 4250      | command reply | module → | `uavcan.primitive.scalar.Integer32` | the echoed command code, negated when the module refused |

The angle topic is the odometry input: the module reports its accumulated wheel
angle in rad, `cart.lua` scales it with its own wheel radius into the metres
`nodes/odo.lua` differences per wheel and feeds to `mods/odometry.lua`. It is a
running total from module boot (not a wrapped count), so a module restart resets
it to zero and the node discards the resulting step.

The command topic carries what is more than a set-point: calibration (`A` on
the serial bench channel) and the driver reset (`Z` there) — the same codes the
service channel's `command` action forwards, which `mods/tuner.lua` sends
(calibration from its own button, the reset from the stop button) on either
transport and surfaces the echoed verdict as a status line.

The config topic doubles as the read-back channel: a write whose numerator is
`config_defs.READ_REQUEST_NUM` (`-999999`) is not applied — the module answers
the live value of that id on 4150+n with the same `{id, numerator, denominator}`
shape, which is how the CAN tuner reads values back through the very command it
writes with.

`debug/cyphal_vcan.lua` proves the whole path without hardware or root: four
simulated modules (node ids 1..4) publish wheel angle and wheel rate on Qt's
`virtualcan` bus, the cart's own port map and `nodes/odo.lua` consume them, the
speed/direct/config commands and a config read-back travel back, GetInfo answers
in both directions, and a raw CAN worker checks what is really on the wire —
every Cyphal frame must carry the FD flag and BRS, and multi-frame transfers
must happen.

## Serial bench channel (USART2)

`App/serial_line.cpp` runs a SimpleFOC-style text line protocol on USART2
(`PA2` TX / `PA3` RX, 115200 8N1, IRQ priority 5), independently of Cyphal.
Cyphal remains the cart's control path; commands received here drive the same
`MotorBackend`, so the channel is for bring-up, tuning and a terminal on a bench.

- One ASCII request per line, `\n`-terminated (`\r` ignored, blank lines
  skipped); every reply ends with `\r\n`:
  `T<float>` target wheel speed, rad/s (clamped to what the rail can regulate),
  `Q<float>` open-loop voltage (V, bench debug only),
  `X` zero both set-points, `M<rate>` telemetry rate in Hz (0 = off, max 100),
  `S` one status line, `I` the firmware Git commit, backend and basic config,
  `V<0|1>` the loop-diagnostics `D` line with every status line,
  `L<float>` velocity feedback low-pass, s (config id 12),
  `R<float>` speed set-point ramp, rad/s² (config id 13),
  `C<id>:<value>` set a runtime config value (the magic value `-999999` reads
  it back instead of writing), `G<id>` read a runtime config value back,
  `K` the stop/limit counters, `W`/`W<0|1>` dump / arm the loop trace,
  `Z` zero both set-points and pulse the bridge (the reset: clears a latched
  gate-driver fault; answers `Z=1`/`Z=0`),
  `A` calibrate motor R/L and re-tune the current loop (answers `A=1`/`A=0`),
  `?` command list.
  Anything else answers `ERR <line>`.
- **The bridge starts enabled at boot — there is no enable command.** The reset
  owns it: `Z` (serial) and the CAN module command 2 both zero the set-points
  and pulse the bridge, which re-arms one latched on a gate-driver fault.
- Status and telemetry share one format: `S t=<rad/s> v=<rad/s> f=<FAULT>`,
  where `t` is the set-point the façade is applying right now (the ramp's
  output, after the rail-ceiling clamp), whatever source issued the command,
  and `v` is the measured wheel rate. Backends with a current measurement
  (SimpleFOC's d/q loop) append ` i=<A>`, the measured q-axis current. With
  `V1` the telemetry tick sends ` D t=... v=... sp=... iq=... id=... im=...
  uq=... ud=... b=... n=... f=...` instead (`App/serial_line.h` lists
  the fields): the same `t`, plus the regulator internals (`sp` is the
  q-current set-point in A).
- **Speed is wheel rad/s end to end**: every command source (serial `T`,
  Cyphal 4000, `cart.lua`) sends wheel angular velocity in rad/s, and the module
  regulates exactly that — the PID and its rail ceiling are all the module owns.
  The wheel geometry lives outside it: `cart.lua` knows the wheel radius and the
  cart's top speed, turns its twist sources into per-wheel rad/s right before
  commanding, and scales the angle topic back into metres for odometry. The
  retired config ids 0 (wheel diameter) and 16 (max speed) are holes that never
  get reused — two limiters fought over the same ceiling, and "the max speed
  setting does not apply" was exactly that fight. The module's own rail-derived
  ceiling (`App/motor_limits.h`) still bounds every command, so no source can
  ask for a speed the drive has no voltage to regulate; the EEPROM config
  record is version 6 and older records fall back to the compiled defaults.
- **Speed commands are clamped to what the rail can regulate.** `App/motor_limits.h`
  derives the reachable wheel rate from the live modulation ceiling and the
  drive's own EMF constant (`DriveInfo::torque_const * gear_ratio`, volts per
  wheel rad/s) with the current loop's voltage floor as headroom, and the
  `MotorBackend` façade holds the set-point it ramps towards there. Past the
  ceiling the current loops have no voltage authority, the phase current is set
  by the back-EMF instead, and on the bench that ended at the gate driver's own
  latched fault. The same EMF constant now sizes the d/q current loops' voltage
  limit (a fixed V per rad/s cap trailed the EMF and turned into a
  speed-dependent brake, which is what made the speed loop hunt). A clamped
  target reports `# simplefoc: target clamped, ceiling (rad/s) <value>`.
- **The speed ramp's useful band ends where the drive's own ends.** Bench
  measurement 2026-11-14 (wheel free, 18.5 V rail, 0.625 m bench wheel, taken on
  the pre-rad/s firmware whose ramp setting was m/s²): the applied set-point
  follows the ramp setting exactly — 0.1, 1.0, 2.6, 20 (a step) — but the wheel
  reaches the 0.686 m/s (≈2.2 rad/s) rail ceiling in 0.74 s at 1.0, 0.36 s at
  2.6, 0.25 s at 5.0 and no faster at 20, because `uq` pins at 8.30 of the
  8.3235 V modulation limit (≈2.8 m/s², ≈9 rad/s² of wheel acceleration, is all
  the voltage budget buys). A step overshoots +25 %, and the braking that
  follows lifts the rail to 19.2 V and then collapses it to 9.2 V (the supply
  hiccup). `C14` matters as much as `C13`: at 12 A/s the same 2.6 start overshot
  +27 %, at the compiled 50 it did not overshoot at all. In today's units
  `speed_ramp` (config id 13) is rad/s² with a compiled default of 5 and a GUI
  max of 20; past ~9 rad/s² the wheel spins up no faster, only the rail hiccups
  harder, so there is no point commanding more.
- **`App/loop_trace.h` is the bench black box.** The 100 Hz `D` line cannot show
  why a drive stutters — a stutter is a few control periods long. The trace
  keeps the last ~51 ms of loop state (angle error, tracked angle, wheel rate,
  d/q and phase currents, d/q and bus voltages, raw Hall state, event bits) at
  2.5 kHz in a 128-sample pre-trigger ring, plus counters for the events a
  single six-step step cannot explain: Hall transitions (`hall_bad`), Hall
  edges, rate samples outside the drive's EMF range (`rate_bad`), guard trips,
  supply-derate entries, gate-driver faults and speed-target clamps. `K` prints
  the counters,
  `W` dumps the ring, `W1` arms an automatic dump on the next such event. A dump
  is ~12 kB and takes the link over for about a second: it is emitted a few
  lines per poll pass into the 1 kB transmit ring, and the telemetry waits until
  it is through.
- Floats are formatted by hand: the link line uses `--specs=nano.specs` without
  `_printf_float`, so `%f` prints nothing on this target.
- A line that overruns the buffer, or a burst that overruns the 128-byte RX
  ring, is discarded up to the next newline rather than executed half-parsed.
- Setup is spread over `Src/usart.c` (init + MSP), `Src/main.c`,
  `Src/stm32g4xx_it.c`, `Inc/stm32g4xx_hal_conf.h` and both `.ioc` files.
  Enabling `HAL_UART_MODULE_ENABLED` also made libvoltbro's UART configurator
  compile, so `CMakeLists.txt` excludes `voltbro/config/serial/` (it needs
  `nanoprintf`, which is not vendored, and its REPL is unused here).
- The HAL UART driver files are vendored at the same HAL version (V1.2.5) as the
  rest of `Drivers/STM32G4xx_HAL_Driver`; keep them in step when updating the HAL.
- `tests/serial_line.cpp` covers the protocol on the host (mock HAL UART in
  `tests/hal`); run `ctest --test-dir tests/build`.
- From radapter use `Serial{framing = "line", protocol = "text", ...}`: each
  received line arrives in Lua as a string and a sent string is terminated with
  `\n`. See `radapter/examples/serial/serial_line.lua`.
- Interactive terminal:
  `radapter radapter/examples/serial/serial_repl.lua /dev/ttyACM0` forwards
  every stdin line to the port and prints the replies to stdout (empty line =
  `S`, `:q` quits). Shutdown zeroes the set-points.
- Bench scripts live in `debug/`: `bench.py` is the line client
  (`python3 debug/bench.py script debug/bench_speed_sweep.txt`, port from
  `$BENCH_PORT`), `bench_speed_sweep.txt` holds steady wheel rates (rad/s) to
  fit the EMF constant against the applied q-voltage, `bench_maxspeed_hold.txt`
  holds a rate at/above the rail ceiling both directions with the trace armed,
  and `bench_voltage_hold.txt` does the same in open loop (`Q`). All three park
  the drive at the end.
- `K` answers one counter per mechanism that can stop the drive or take
  authority from a regulator (`K1` hall: illegal transitions, counted edges,
  angle calls, implausible rates, sector pulls, 0/2pi wraps; `K2` stop: guard
  overcurrent/stall, derate rail-high/rail-low, driver faults, coasts; `K3`
  limit: target clamps, current-limit and voltage-limit episodes, brake clamp,
  regulator resets; `K4` loop: periods over budget, the worst one, rate
  timeouts and free-store allocations made while the loop ran; `K5` phase: the
  worst duration of each phase of the app loop). Read it before and after an
  event and the counter that moved names the mechanism. Sector pulls track the
  edge count (~1 per edge) by construction; 0/2pi wraps run at one per rotor
  revolution. The loop makes no heap allocations — `heap=` reports the count
  and the worst call, measured through the allocator wrappers.
