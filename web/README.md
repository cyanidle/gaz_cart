# Browser tuner UI

The web counterpart of the desktop tuning GUI, built with
[pureqml/qmlcore](https://github.com/pureqml/qmlcore): a plain-browser client
that needs nothing but HTTP — no radapter, no Qt, no install on the operator
machine. The cart itself hosts everything:

```
browser ──HTTP──► webgui.lua FileServer (web/build.web, default :8080)
browser ──json ws──► webgui.lua hub (default :6082)
webgui.lua ──msgpack ws──► cart.lua service channel (default :6081)
```

`webgui.lua` (repo root) injects `mods/tuner.lua` with hub views instead of
local QML windows, so the whole tuner — parameters, hover help, read-back,
module commands, the diagnostics window, both languages — keeps running in Lua
on the cart. The browser page is a dumb view: it applies the model pushes the
desktop window would have got (`{tuner=…}`, `{diagwin=…}`, as JSON) and sends
back the very same message shapes (`{set={id,value}}`, `{wheel=…}`,
`{calibrate=…}`, `{lang=…}`, …). Model text arrives already localized; only the
page chrome lives in `src/TrTable.qml` (checked by `tests/i18n.lua`).

## Layout

- `src/` — the page source in the qmlcore QML dialect (`app.qml` is the root;
  `TunerPanel`/`DiagPanel` mirror `qml/Tuner.qml`/`qml/Diag.qml`).
- `src/TrTable.qml` — ru/en chrome strings, pushed into the page context's
  l10n store; `qsTr(key)` bindings resolve through it.
- `qmlcore/`, `controls/` — local clones of pureqml/qmlcore and
  pureqml/controls (gitignored; the builder needs them as sibling packages).
- `build.web/` — the build output served by `webgui.lua` (gitignored).
- `.manifest` — `{"sources": "src"}`, the app package declaration.

## Building

```sh
cd web
git clone https://github.com/pureqml/qmlcore qmlcore
git clone https://github.com/pureqml/controls controls
python3 -m venv .venv && .venv/bin/pip install future   # py2-style sources
.venv/bin/python qmlcore/build
```

`build.web/` appears with `index.html` + `qml.app.js`. Re-running the build is
all it takes: `webgui.lua` serves the files from disk on every request.

## Running

On the cart, next to `cart.lua`:

```sh
radapter webgui.lua                 # defaults: ws://127.0.0.1:6081 http=8080 gui=6082
radapter webgui.lua wheel=fr        # tune another wheel
```

Then open `http://<cart>:8080/` in any browser. The page derives its websocket
URL from its own host and connects to the `gui` port; a `?ws=` query parameter
overrides it (a page served from elsewhere can point back at the cart):
`http://cart:8080/?ws=ws%3A%2F%2Fcart%3A6082`.

Ports: `http` (default 8080) serves the static UI; `gui` (default 6082) is the
json websocket for the pages; the positional `ws://…` URL is the cart service
channel (6080/6081 belong to `cart.lua` itself).

## Notes

- The serial-bench parts of the desktop diagnostics window (counters, loop
  trace) stay desktop-only: the web entry always rides the CAN service channel,
  which carries the wheel-state snapshot but not the module's serial lines —
  the web diag panel says so and keeps the recording controls.
- Scope today is the tuner (parameters, read-back, target/direct voltage,
  module commands, diagnostics window, language switch, live chart). Teleop and
  nav are the extension path: they need the map image stream and browser
  upload/download semantics that this bridge does not carry yet.
