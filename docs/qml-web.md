# One QML codebase for the desktop GUI and the browser

Status: **all four panels are shared.** `ui/Panel/`, `ui/Widget/` and
`ui/Shell/` are the files both front ends load: the desktop's one window
(`qml/Main.qml`) hosts `ui/Shell/CartTabs.qml` — a tab bar over the four panels
— and the page `cart.lua` serves itself (`mods/webui.lua`) mounts the same
shell over the same panels, one hub namespace per tab. One QML codebase, thin
shells, and the page's look in a stylesheet (`ui/webui.css`) rather than in the
QML.

Verified both ways on this tree: `QT_QPA_PLATFORM=offscreen radapter --gui
tests/gui_main.lua` drives the real window (all four tabs, the diagnostics tab
raised by the tuner's button, the language tumbler, a tab detached into its own
window and brought back), `tests/gui_tuner.lua` the tuner over its CAN
transport, `tests/gui_nav.lua`/`gui_teleop.lua` their panels; a fake cart plus
`mods/webui.lua` started the way `cart.lua` starts it, then headless Chrome
screenshots the served page with live parameters, all four tabs, the tumbler and
no console error, and the detached-panel flow is driven over the DevTools
protocol. `ctest` 39/39 in the GUI build. `radapter cart.lua sim=1` runs the
whole stack — page included — with no hardware at all.

## What the shared dialect is

The subset Qt Quick and qmlcore both accept, verified file by file:

- `import QtQuick;` first (qmlcore skips imports), then `import "<dir>"` for the
  sibling component directories.
- Types: `Item`, `Rectangle`, `Text`, `TextInput`, `Image`, `MouseArea`,
  `Canvas`, `Row`, `Column`, `Flickable`, `Repeater`, `ListModel`, `Timer` —
  plus the shared components themselves.
- `Timer` (`interval`/`running`/`repeat`/`triggered`) and
  `Keys.onPressed`/`Keys.onReleased` (`event.key` in Qt's codes — `Qt.Key_*` —
  with `text`, `isAutoRepeat`, `modifiers` and `accepted`), plus `focus`: the
  page listens for the keyboard at the document level (an `input`/`textarea`
  keeps what was typed into it), so a native-style handler works unchanged.
- Layout by anchors (`fill`, `centerIn`, four sides, both centers, margins) to
  `parent` **or to a sibling by id**, `x`/`y`/`width`/`height`, `spacing`.
- `property <type> name`, `property alias name: id.prop`, `readonly property`,
  `signal`, `function`, `Component.onCompleted`, dotted properties
  (`font.pixelSize`, `anchors.fill`).
- `visible`, `opacity`, `z`, `clip` and `enabled` behave as in Qt Quick — a
  disabled item takes no input on the page either (`pointer-events: none`).
- Bindings are lazy and an imperative write breaks one, as in QML. Avoid object
  literals inside a *binding* (assign them in a function/`onCompleted`), avoid
  Qt-only enums on shared types (use `TextInput.AlignHCenter`-style names — the
  runtime provides them), and never name a function parameter like a property
  (parameters are not qualified, properties are).
- A method may call another method of the same component **unqualified**
  (`applyValue` calling `clampToStep`, as `ui/Widget/Slider.qml` does): the
  compiler reaches it through the component's root, which is the object QML
  resolves it on. A helper a method declares in its own body is a local function
  and stays one.

Platform-specific parts stay thin and live in the shells: the file dialogs of
the nav view, the web's browser download, the desktop's serial-only diagnostics.
`Chart` is shared (a `Canvas` with the paint code in `ui/Widget/Chart.qml`), so
no chart per platform is needed.

## What exists today

Desktop (`qml/`): `Main.qml` — the one `ApplicationWindow`, the shell it hosts and
the four windows a detached tab gets — plus the per-window shells
`Tuner.qml`, `Diag.qml` (and `TunerWindow.qml`/`DiagWindow.qml` for the serial
bench launcher `debug/tune.lua`), the `Num/` singleton and `Tr/`.

Shared (`ui/`): `Widget/{Slider,NumField,TextField,Button,Chart,ParamRow,ParamHelp}.qml`,
`Panel/{TunerPanel,DiagPanel,TeleopPanel,NavPanel}.qml`, `Shell/CartTabs.qml`
(the tab bar over them, and the one-panel view of `panel = "<tab>"`), and
`webui.css` (the page's theme).

Browser: `mods/webui.lua` serves `ui/Shell/CartTabs.qml` through `QmlPage` over
the json hub — the tab bar over the panels the desktop window hosts, one hub
namespace per tab. `cart.lua` starts it in-process, so `radapter cart.lua can0`
is the whole stack and `no-webui=1` leaves the page out; there is no standalone
launcher, because a page without the cart binds to nothing. The old `web/src`
pureqml tree is retired and nothing serves it any more.

## Where a panel sits: the tab bar, or a view of its own

A tab can be detached, and both hosts do it the same way — the same shell file,
mounted for one panel:

- `ui/Shell/CartTabs.qml` reads `<tab>_detached` from its model; the tab keeps a
  placeholder («Панель открыта отдельно» + «Вернуть») while the panel is away.
  Every tab carries the control in its own right-hand corner
  (`ui/Widget/TabButton.qml`: the label selects the tab, the `⧉` sends
  `{detach="<tab>"}`, and the same corner shows `↩` — «вернуть» — while the tab
  is away; «Вернуть» in the placeholder sends `{attach=…}`).
- Desktop: `qml/Main.qml` has a `Window` per tab, `visible` on that key, hosting
  `CartTabs { panel = "<tab>" }` behind a `Loader` (a hidden window builds no
  panel). **The detached view's own shell shows its panel even though
  `<tab>_detached` is what put it there**: `tabShown()` is "this tab is up and
  (single-panel shell or not detached)" — reading the flag as "hidden" is what
  made a detached window come up empty. `panelUp` and the `*TabSingle` object
  names exist so a test can ask the window's shell directly. A panel leaves its
  window through «Вернуть» — the path the host sees; closing the window with its
  own cross is not observable there (`QML_Tester` cannot drive a `QWindow` close
  either), so the tab's placeholder stays until «Вернуть», which then re-arms the
  window's visibility binding.
- Browser: the page opens `?panel=<tab>`, which `QmlPage` mounts with `panel`
  set; only a namespace the page bridges is accepted as a name. The two calls
  the shell needs come from the page bootstrap — `openPage(tab)` opens and
  remembers a browser tab, `closePage(tab)` closes the one it opened. A page may
  only close a tab it opened itself, which is why a detached page's own
  «Вернуть» closes itself and the opener closes the tab it made.
- The state is the GUI host's, not the cart's: `mods/gui_host.lua` for the
  desktop, `mods/webui.lua` for pages, with the tab list in
  `mods/gui_panels.lua`.

## The page's look: a theme, not QML styling

A shared file must look right in a Qt Quick window, where a stylesheet does not
exist, so it carries the structure and the *model* only: no palette of its own
beyond the geometry it needs. What the browser page looks like comes from
`ui/webui.css`, served by `QmlPage` as `/theme.css` and linked after the runtime,
so a theme rule wins over the runtime's base rules. `!important` wins over the
inline styles a shared widget sets for its desktop look.

The hooks a theme has (applied by `radapter/src/qmlcore/runtime.js`):

| Hook | Means |
|------|-------|
| `.qc-<Type>` | the base type: `Rectangle`, `Text`, `TextInput`, `Chart`, `Flickable`, … |
| `.qc-c-<Name>` | a *component instance* (`qc-c-Button`, `qc-c-Slider`, `qc-c-ParamRow`) |
| `[data-qc-name="<objectName>"]` | one element by the `objectName` its QML gives it |
| `.qc-pressed` | a component whose `pressed` property is true right now |
| `.qc-selected` | a component whose `selected` property is true (`Button.selected` on a tab) |
| `.qc-disabled` | a component whose `enabled` property is false (the runtime also stops its input) |

`QmlPage{theme=…}` picks the file (`mods/webui.lua` defaults it to
`<dir>/ui/webui.css`), so a deployment can ship its own theme instead. Per
platform the panel tree is identical; only the shell differs — a window, or a
tab bar.

**One layout per subtree is a rule, not a detail.** A layout pass renders the
whole root (up to 16 times while anchors settle), so asking for one per node is
quadratic: attaching a page was 25 ms and 71 k style writes, while one
`params` push rebuilt 15 rows with 5.6 M writes — 5.4 s, and every click queued
behind it. `attach` now asks once for the subtree it built, a delegate rebuild
does the same inside `suspendLayout`, and any bulk mutation belongs in such a
block. Measured against the served page with CDP: page usable 197 ms,
`syncParams()` 106 ms.

**Never put a closure in a binding.** `send: function (msg) { … }` creates a new
function object on every re-evaluation, `bind` sees a changed value, notifies the
node's readers, and the next panel down assigns its own `send` — so one model
push re-runs the whole panel tree. Measured on the live page: **43 000 property
writes a second**, ~80 % of the main thread, clicks and the map queued behind it
(the page measured 12 fps). Method references (`send: shell.sendNav`) give the
same object every time and stop at `same()`.

**A hub message applies only the keys it carries.** The bridge keeps the last
value per key and skips the rest: a view holds every key it was ever sent, so
re-applying the namespace per message re-decodes the costmap (a 15 kB buffer,
repainting the map) at 10 Hz and pushes dozens of unnecessary property writes.
Measured with CDP on the nav tab: `page.set` 4 198 → 1 312 calls in 3 s, map
paints 139 → 48 a second, both at a steady 60 fps.

## Target layout

```
ui/                         shared QML sources, compiled by BOTH platforms
  Panel/TunerPanel.qml      one panel = one shared file (view only)
  Panel/DiagPanel.qml       the same for the diagnostics view
  Panel/TeleopPanel.qml     the same for keyboard teleop
  Panel/NavPanel.qml        the same for the map / navigation view
  Shell/CartTabs.qml        the shell both platforms mount: a tab bar over the
                            panels, and the one-panel view of `panel = "<tab>"`
  Widget/ParamRow.qml  Slider.qml  NumField.qml  TextField.qml
  Widget/ParamHelp.qml  Chart.qml  Button.qml
  webui.css                 the browser theme (no styling in the QML)
qml/                        desktop shells (thin)
  Main.qml                  the one ApplicationWindow (the shell + the windows
                            a detached tab gets)
  TunerWindow.qml           ApplicationWindow + shared TunerPanel (serial bench
  DiagWindow.qml            launcher: debug/tune.lua)
mods/webui.lua              browser host: QmlPage over ui/ + the json hub,
                            started by cart.lua (the only entry point)
mods/gui_host.lua           desktop host: the same flat model for qml/Main.qml
```

The view contract — what a shared panel may touch — is a flat property set:

```
panel.tr / panel.tr.t(key) / panel.tr.tf(key, args)    chrome text
panel.send(msg)                                        the panel's commands
panel.params, panel.status, panel.wheel, panel.history
panel.targetMax, panel.maxVoltage, panel.minVoltage, panel.canReadBack
panel.lang                                             chrome language
panel.pageMargin                                       the shell's edge inset
```

`send()` and the model text stay Lua-side, exactly as today: the desktop shell
binds them to the GuiModel (`model.send(msg)`), the browser shell to the json
hub view (`view.send(msg)`).

A page with **several** panels gets one hub namespace per panel: `QmlPage{view =
"tuner", views = {diagwin = "diagwin"}}` bridges the tuner's keys flat
(`page.params`, `page.tr`, `page.send`) and the diagnostics ones under their
prefix (`page.diagwin_text`, `page.diagwin_send`, …). The shell then hands each
panel the keys of its own namespace — `ui/Shell/CartTabs.qml` is exactly that,
plus the tab switch. The tuner's diagnostics **raise** counter, which a desktop
window turns into "show and raise", becomes "switch to the diagnostics tab" —
but only when it *grows* past the value the page joined with, because the cart
sends its current counter with the first state and a page that loads after an
earlier session must not start on the diagnostics tab.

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
   host lives in `mods/webui.lua` and `cart.lua` starts it in-process
   (`no-webui=1` opts out, `webui-host=` picks the bind address).
4. ~~`DiagPanel`~~ done — `ui/Panel/DiagPanel.qml` is the desktop diagnostics
   window's view and a browser tab; `qml/Diag.qml` keeps the language seed and
   the model keys. ~~`TeleopPanel`~~ done (`Timer` + `Keys` work on the page),
   ~~`NavPanel`~~ done (canvas, `FileDialog`, the binary payloads over the hub)
5. ~~packaging: ship `ui/` next to `qml/` in the gui DEB~~ done
   (`cmake/Packaging.cmake`, `tests/packaging/stage.cmake`)
6. ~~one window: the four panels behind `ui/Shell/CartTabs.qml`~~ done —
   `qml/Main.qml` on the desktop, `mods/webui.lua` on the page, one flat
   `<tab>_<key>` model shape for both. A detached panel gets a `Window` on the
   desktop and `?panel=<tab>` in the browser.

## Follow-up work (not in this iteration)

* `qmlcore` polish: text metrics/implicit sizes for centered labels, images,
  `Timer`, the full control catalog, better diagnostics for a binding loop.
* Bridge the GuiModel to a served page runtime (a page over the GuiModel without
  a JSON hub) — not needed while `mods/webui.lua` owns the hub.

