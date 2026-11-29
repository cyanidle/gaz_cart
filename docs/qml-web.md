# One QML codebase for the desktop GUI and the browser

Status: design + first slice. The desktop `gui.lua` (Qt Quick windows) and the
browser `webgui.lua` (a pureqml/qmlcore page) currently keep **two** QML trees
that render the same panels. This document fixes the target architecture: the
panels are shared sources, each platform supplies a thin shell, and the engine
itself (radapter) learns to serve QML over HTTP, with its own C++ QML-to-JS
compiler — no Python toolchain, no second QML tree.

## What exists today

Desktop (`qml/`, Qt Quick, Qt 6.10):

| file | role |
|---|---|
| `TunerWindow.qml`, `DiagWindow.qml`, `TeleopWindow.qml`, `NavWindow.qml` | `ApplicationWindow` shells (~20 lines each) |
| `Tuner.qml` (602), `Diag.qml` (141), `TeleopView.qml` (383), `NavView.qml` (459) | the views |
| `ParamHelp.qml` (234), `LangSwitch.qml`, `Num/`, `Tr/` | widgets + singletons |

Browser (`web/src/`, pureqml/qmlcore dialect):

| file | desktop counterpart |
|---|---|
| `app.qml` (315) — one page, three tabs | the four window shells |
| `TunerPanel.qml` (353), `DiagPanel.qml`, `TeleopPanel.qml`, `NavPanel.qml` | `Tuner.qml`, `Diag.qml`, `TeleopView.qml`, `NavView.qml` |
| `ParamRow.qml`, `Slider.qml`, `NumField.qml`, `ParamHelp.qml`, `Chart.qml`, `TrTable.qml` | inline controls + `Num/`, `Tr/` |

The content is ~80 % identical; the differences are the model plumbing, the
chrome text lookup, the control primitives, charts, and the platform extras
(Qt file dialogs / browser file I/O, DOM keyboard events).

## Target layout

```
ui/                         shared QML sources, compiled by BOTH platforms
  Panel/TunerPanel.qml      one panel = one shared file (view only)
  Panel/DiagPanel.qml
  Panel/TeleopPanel.qml
  Panel/NavPanel.qml
  Widget/ParamRow.qml  Slider.qml  NumField.qml  ParamHelp.qml  Chart.qml
qml/                        desktop shells (thin)
  TunerWindow.qml           ApplicationWindow + shared TunerPanel{view: …}
  GuiView.qml               desktop view adapter over the GuiModel property map
web/                        browser shell (thin)
  src/app.qml               tab host + shared panels with the hub adapter
  src/HubView.qml           browser view adapter over the JSON pushes
```

The view contract — what a shared panel may touch — is a duck type, one for
every panel:

```
view.params      list of {id, label, unit, min, max, step, value, …}
view.status      localized status line
view.wheel, view.wheels, view.transport, view.diagnostics, view.readback
view.targetMax, view.maxVoltage, view.minVoltage, view.lang
view.send(msg)   the panel's commands, in the same shapes the windows send today
view.tr.t(key), view.tr.tf(key, args)      chrome text
```

`send()` and the model text stay Lua-side, exactly as today.

## Sharing mechanism (proven in a PoC)

* **qmlcore accepts a list of source dirs**: `.manifest` `{"sources": ["src",
  "../ui"]}` — `qmlcore/build` iterates the list, so the shared files are
  compiled into the same page.
* **The desktop finds the same files through a relative directory import**:
  `import "../ui"` in the shell. Verified with Qt 6 `qmlscene`: the shared
  panel instantiates and its bindings evaluate.
* **The shared files carry `import QtQuick;`** — qmlcore ignores the import
  line, Qt Quick needs it. Both toolchains accept `;` statement terminators
  (qmlcore requires them, Qt Quick tolerates them).
* **Dialect subset** (what a shared file may use): `Item`/`Text`/`Row`/
  `Column`/`Rectangle`/`Image`/`MouseArea`, typed properties, parameterless
  signals, `function`, bindings, `id`. NOT allowed in shared files (shell
  level): `Component.onCompleted` / `constructor`, imports other than
  `QtQuick`, object literals in bindings, Qt-only or qmlcore-only types.
* **Platform-provided names**: `Slider`, `NumField`, `Chart`, `Tr` resolve per
  platform — the desktop shell brings Qt Quick Controls wrappers with the same
  property surface the web controls already have (`min/max/step/value` +
  `moved`), the web keeps its own controls.

PoC: `shared/PoCPanel.qml` (one file) compiled by qmlcore into
`build.web/qml.app.js` and instantiated by `qmlscene` — both green. The PoC
lives in the session scratchpad; it is the acceptance test for the mechanism.

## Radapter: HttpServer, Lua routes, QML over HTTP

The engine side grows three pieces (all new in this iteration):

1. **`HttpServer` worker** (renamed from `FileServer`, Qt `QHttpServer`
   underneath): static files from `root` (index, content types, traversal
   refused) and **Lua routes**: `server:Route(path, handler)`; the handler
   gets `{method, path, url, query, headers, body}` and returns a string
   (200 text/plain) or `{status, headers, content_type, body}`. Handlers run
   synchronously on the loop thread (`radapter::CallLuaSync`); a handler that
   awaits is rejected. `root` is optional — a routes-only server is legal.
2. **QML → HTTP**: a separate **`QmlPage` worker** compiles a QML file with the
   engine's qmlcore and exposes `CreateHttpHandler()` — a native handler
   (`radapter::http::Handler`) `HttpServer:Route` mounts in place of a Lua
   function. It needs no GUI build and no `--gui`: it never instantiates QML,
   only compiles it (QtCore only), and serves the bootstrap page, the compiled
   component and the qmlcore runtime; with `hub=<port>` the page opens the json
   view hub on its own hostname.
3. **C++ qmlcore** (`radapter/src/qmlcore/`): the Python qmlcore toolchain is
   replaced by a C++ compiler in the engine — same job (QML → JS for the
   page), our subset only. It is inspired by pureqml/qmlcore's design (one JS
   factory per component over a small runtime), but the Python toolchain is not
   needed at all any more: lexer → parser → AST → JS emitter plus a small JS
   runtime (`qrc`, `src/qmlcore/runtime.js`), and `CreateHttpHandler()` calls it
   at runtime — serving QML needs no build step and no venv. The runtime speaks
   the radapter view contract (`model` + `send()` + `__qc.connect(url)`), so the
   shared panels run unchanged in both worlds.

Why in C++ and in the engine: the page must be produced by the same process
that owns the model — no separate build pipeline, no duplicated toolchain, and
the compiler is versioned together with the runtime it targets.

## Migration order (each step shippable)

1. widgets: `Slider`, `NumField`, `Chart`, `ParamHelp`, `ParamRow` → `ui/`
2. `TunerPanel` (biggest payoff; both entry points)
3. `DiagPanel`
4. `TeleopPanel` (DOM keyboard events vs Qt `keyDown` signals stay in shells)
5. `NavPanel` (canvas + file dialogs: the shells keep the platform I/O)
6. delete the duplicated files, keep the shells

## Follow-up work (not in this iteration)

* Finish the C++ compiler: anchors/layouts, `Repeater`/models, images, text
  metrics, the full control catalog, diagnostics.
* Bridge the GuiModel to the page runtime (push channel + property updates).
* Wire `webgui.lua` to `HttpServer` + `qml:CreateHttpHandler()`, drop
  `web/src` entirely, and re-run the headless-Chrome E2E.
