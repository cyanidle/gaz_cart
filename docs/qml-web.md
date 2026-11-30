# One QML codebase for the desktop GUI and the browser

Status: **landed for the tuner**. `ui/Panel/TunerPanel.qml` and its `ui/Widget/`
sources are the file the desktop tuner window hosts *and* the page `cart.lua`
serves itself (`mods/webui.lua`; `webgui.lua` is the standalone launcher over the
same module) — one QML codebase, two thin shells. The remaining panels
(diagnostics, teleop, nav) still have a desktop file each and no browser page;
the mechanism they need is in place.

Verified both ways on this tree: `QT_QPA_PLATFORM=offscreen radapter --gui
tests/gui_tuner.lua` drives the real window (service channel, wheel switch,
hover help, typed values, module commands) and prints `gui_tuner: ok`; a fake
cart stack + `webgui.lua` + headless Chrome screenshots the same panel with live
parameters, values and the Russian status line, no console errors. `ctest` 35/35
in the GUI build, 23/23 in a fresh `RADAPTER_GUI=OFF` configure.

## What the shared dialect is

The subset Qt Quick and qmlcore both accept, verified file by file:

- `import QtQuick;` first (qmlcore skips imports), then `import "<dir>"` for the
  sibling component directories.
- Types: `Item`, `Rectangle`, `Text`, `TextInput`, `Image`, `MouseArea`,
  `Canvas`, `Row`, `Column`, `Flickable`, `Repeater`, `ListModel` — plus the
  shared components themselves.
- Layout by anchors (`fill`, `centerIn`, four sides, both centers, margins) to
  `parent` **or to a sibling by id**, `x`/`y`/`width`/`height`, `spacing`.
- `property <type> name`, `property alias name: id.prop`, `readonly property`,
  `signal`, `function`, `Component.onCompleted`, dotted properties
  (`font.pixelSize`, `anchors.fill`).
- Bindings are lazy and an imperative write breaks one, as in QML. Avoid object
  literals inside a *binding* (assign them in a function/`onCompleted`), avoid
  Qt-only enums on shared types (use `TextInput.AlignHCenter`-style names — the
  runtime provides them), and never name a function parameter like a property
  (parameters are not qualified, properties are).

Platform-specific parts stay thin and live in the shells: the file dialogs of
the nav view, the web's browser download, the desktop's serial-only diagnostics.
`Chart` is shared (a `Canvas` with the paint code in `ui/Widget/Chart.qml`), so
no chart per platform is needed.

## What exists today

Desktop (`qml/`): `TunerWindow.qml`, `DiagWindow.qml`, `TeleopWindow.qml`,
`NavWindow.qml` shells, `Tuner.qml` (602), `Diag.qml`, `TeleopView.qml`,
`NavView.qml`, `ParamHelp.qml`, `LangSwitch.qml`, `Num/`, `Tr/`.

Shared (`ui/`): `Widget/{Slider,NumField,Button,Chart,ParamRow,ParamHelp}.qml`,
`Panel/TunerPanel.qml`.

Browser: `mods/webui.lua` serves `ui/Panel/TunerPanel.qml` through `QmlPage` over
the json hub — the same file the desktop window hosts. Both cart entry points
start it: `cart.lua` in-process (so `radapter cart.lua can0` is the whole stack;
`no-webui=1` leaves the page out) and `webgui.lua` standalone from another
process or host. The old `web/src` pureqml tree is retired and nothing serves it
any more.

## Target layout

```
ui/                         shared QML sources, compiled by BOTH platforms
  Panel/TunerPanel.qml      one panel = one shared file (view only)
  Panel/DiagPanel.qml       (next)
  Panel/TeleopPanel.qml     (next)
  Panel/NavPanel.qml        (next)
  Widget/ParamRow.qml  Slider.qml  NumField.qml  ParamHelp.qml  Chart.qml  Button.qml
qml/                        desktop shells (thin)
  TunerWindow.qml           ApplicationWindow + shared TunerPanel{view: …}
mods/webui.lua              browser host: QmlPage over ui/ + the json hub,
                            started by cart.lua (or by webgui.lua, standalone)
```

The view contract — what a shared panel may touch — is a flat property set:

```
panel.tr / panel.tr.t(key) / panel.tr.tf(key, args)    chrome text
panel.send(msg)                                        the panel's commands
panel.params, panel.status, panel.wheel, panel.history
panel.targetMax, panel.maxVoltage, panel.minVoltage, panel.canReadBack
panel.lang                                             chrome language
```

`send()` and the model text stay Lua-side, exactly as today: the desktop shell
binds them to the GuiModel (`model.send(msg)`), the browser shell to the json
hub view (`view.send(msg)`).

## Sharing mechanism

* **qmlcore compiles a page tree**: `QmlPage` calls `qmlcore::CompilePage(path)`,
  which compiles the entry file *and* every `.qml` in each directory it
  `import`s, each into its own component factory. No manifest, no build step.
* **The desktop finds the same files through a relative directory import**:
  `import "../Widget"` inside `ui/Panel/TunerPanel.qml`; verified with Qt 6
  `qmlscene` offscreen.
* **Dialect rules** as above; both toolchains accept `;` terminators.
* **Platform-provided names**: `tr` (a text lookup object) is a property, so
  no singleton is required; the shells pass `Tr` (desktop) or their own lookup.

Verification: `tests/qml_ui.lua` (ctest, gaz_cart) compiles the shared tree
through `QmlPage` and checks the components, the delegate factory and the anchor
markers; the browser render is verified by hand with headless Chrome
(`--dump-dom`) against a served page, and the desktop side with
`QT_QPA_PLATFORM=offscreen qml native.qml`.

## Radapter: HttpServer, Lua routes, QML over HTTP

The engine side has three pieces:

1. **`HttpServer` worker** (Qt TCP sockets + the `llhttp` HTTP/1.1 parser, no Qt
   HTTP module): static files from an optional `root` (index, content types,
   traversal refused, GET/HEAD) and **Lua routes** (`server:Route(path, handler)`;
   a trailing `/` makes it a prefix). llhttp brings keep-alive, request
   pipelining and chunked bodies from the grammar.
2. **`QmlPage` worker** (headless, no GUI build): compiles a QML page tree with
   the engine's qmlcore and exposes `CreateHttpHandler()` — a native
   `radapter::http::Handler` `HttpServer:Route` mounts in place of a Lua
   function. It serves the bootstrap page, the compiled components and the
   qmlcore runtime.
3. **C++ qmlcore** (`radapter/src/qmlcore/`): the Python toolchain replaced by a
   compiler in the engine (lexer → parser → AST → JS factory + a small JS
   runtime in a Qt resource). Inspired by pureqml/qmlcore's design, but the
   Python toolchain is not needed at all any more.

## Migration order (each step shippable)

1. ~~widgets → `ui/`~~ done
2. ~~desktop: `qml/Tuner.qml` is a thin shell over `ui/Panel/TunerPanel.qml`~~
   done — the GuiModel feeds the panel key for key (`model.send` for commands);
   the shell keeps the wheel selector, the source line, the language tumbler and
   the serial bench's auxiliary chart
3. ~~browser: the shared panel is served through `QmlPage`~~ done — radapter's
   `__qc.bridge` binds the json hub view to the component, the chrome strings are
   pushed from `qml/Tr/Tr.qml` (`mods/ui_strings.lua`); `web/src` is gone. The
   host lives in `mods/webui.lua` so `cart.lua` starts it in-process
   (`no-webui=1` opts out) and `webgui.lua` remains the standalone launcher.
4. `DiagPanel`, then `TeleopPanel` (DOM keyboard events vs Qt `keyDown` stay in
   the shells), then `NavPanel` (canvas + file dialogs, the shells keep the I/O)
5. ~~packaging: ship `ui/` next to `qml/` in the gui DEB~~ done
   (`cmake/Packaging.cmake`, `tests/packaging/stage.cmake`)

## Follow-up work (not in this iteration)

* `qmlcore` polish: text metrics/implicit sizes for centered labels, images,
  `Timer`, the full control catalog, better diagnostics for a binding loop.
* Bridge the GuiModel to a served page runtime (a page over the GuiModel without
  a JSON hub) — not needed while `webgui.lua` owns the hub.

