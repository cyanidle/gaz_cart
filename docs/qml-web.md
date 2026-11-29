# One QML codebase for the desktop GUI and the browser

Status: the shared tree exists and renders in both worlds. `ui/Widget/` (Slider,
NumField, Button, Chart, ParamRow, ParamHelp) and `ui/Panel/TunerPanel.qml` are
plain Qt Quick sources; the desktop loads them with `import "../Widget"` and the
browser gets the very same files compiled and served by the engine's qmlcore.
Verified by loading `ui/Panel/TunerPanel.qml` in Qt Quick (`qmlscene`,
offscreen) and by serving it through `QmlPage` + `HttpServer` to headless Chrome
— same texts, same geometry. The desktop shells still host the old `qml/Tuner.qml`
and the browser entry (`webgui.lua`) still serves the old `web/` tree; wiring
both to `ui/` is the remaining step (see Migration order).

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

Browser: `webgui.lua` + `web/src` (the old pureqml/qmlcore tree, still what the
script serves; `web/` is not in the repository state any more — the entry point
is being replaced by `QmlPage` over `ui/`).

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
web/                        browser shell (thin)
  webgui.lua                QmlPage over ui/ + the json hub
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

1. **`HttpServer` worker** (Qt `QHttpServer` underneath): static files from an
   optional `root` (index, content types, traversal refused) and **Lua routes**
   (`server:Route(path, handler)`; a trailing `/` makes it a prefix).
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

1. ~~widgets → `ui/`~~ done; ~~`TunerPanel`~~ done (compiles and renders on both
   sides; both entry points still serve the old trees)
2. desktop: `qml/Tuner.qml` becomes a thin adapter over `ui/Panel/TunerPanel.qml`
   (GuiModel → the flat property set, `Tr` for text) + the serial-only extras
3. browser: `webgui.lua` serves `ui/Panel/TunerPanel.qml` through `QmlPage`
   (json hub view → the same flat properties), `web/src` deleted
4. `DiagPanel`, then `TeleopPanel` (DOM keyboard events vs Qt `keyDown` stay in
   the shells), then `NavPanel` (canvas + file dialogs, the shells keep the I/O)
5. packaging: ship `ui/` next to `qml/` in the gui DEB

## Follow-up work (not in this iteration)

* `qmlcore` polish: text metrics/implicit sizes for centered labels, images,
  `Timer`, the full control catalog, better diagnostics for a binding loop.
* Bridge the GuiModel to a served page runtime (a page over the GuiModel without
  a JSON hub) — not needed while `webgui.lua` owns the hub.

