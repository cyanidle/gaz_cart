-- The shared UI tree (`ui/`) compiles in the engine: the tuner panel and every
-- widget it imports become qmlcore components in one page, the anchors and the
-- repeater delegate compile into markers/factories, and the page is served.
-- The same files are what the desktop windows import with plain Qt Quick, so
-- this test guards the half of the sharing contract the engine owns.

local os = require "os"

local PORT = 18202

-- the browser page's shell: it imports both panels and every widget, so
-- compiling it covers the whole shared tree
local page = QmlPage {
    url = SCRIPT_DIR .. "/../ui/Shell/CartTabs.qml",
    title = "shared shell",
    theme = SCRIPT_DIR .. "/../ui/webui.css",
}
local http = HttpServer { port = PORT }
http:Route("/", page:CreateHttpHandler())

local client = Http { base_url = "http://127.0.0.1:" .. PORT, response_format = "text" }

after(300, function()
    local index = client:Get("/"):await()
    assert(index.status == 200, "index status: " .. tostring(index.status))
    assert(index.body:find('__qc.create("CartTabs"', 1, true),
        "the page bootstraps the shared shell: " .. tostring(index.body))
    assert(index.body:find("<title>shared shell</title>", 1, true), "page title")
    assert(index.body:find('href="/theme.css"', 1, true), "the theme is linked")

    local js = client:Get("/app.js"):await()
    assert(js.status == 200, "app.js status: " .. tostring(js.status))
    local defs = { "CartTabs", "TunerPanel", "DiagPanel", "TeleopPanel", "NavPanel",
                   "LangSwitch", "TextField", "Slider", "NumField",
                   "Button", "ParamRow", "ParamHelp", "Chart" }
    for _, name in ipairs(defs) do
        assert(js.body:find('__qc.def("' .. name .. '"', 1, true),
            ("ui/ compiles '%s' into a component"):format(name))
    end
    assert(js.body:find('__qc.comp(function', 1, true),
        "the repeater delegate compiles into a component factory")
    assert(js.body:find('"anchors.fill", "parent"', 1, true)
        or js.body:find('"anchors.fill", "panel"', 1, true),
        "parent anchors compile into markers")
    assert(js.body:find('"anchors.top", "speedChart.bottom"', 1, true),
        "a sibling anchor names its id")
    assert(js.body:find('__qc.ids(', 1, true), "the component registers its id table")
    -- a component method calling another one of its own: QML resolves it in the
    -- component's scope, the compiled JS must reach it through the root node
    -- (a bare call is a ReferenceError, which is how the web slider froze)
    assert(js.body:find('root["clampToStep"]', 1, true),
        "ui/Widget/Slider.qml reaches its own methods through the root")
    -- a `{ … }` property initializer is a body with its own return; wrapping it
    -- as a value is a SyntaxError, and one bad binding empties the whole page
    assert(not js.body:find("return ({var", 1, true)
        and not js.body:find("return ({ var", 1, true),
        "no block binding is wrapped as a value (one SyntaxError blanks the page)")

    local runtime = client:Get("/qmlcore/runtime.js"):await()
    assert(runtime.status == 200 and runtime.body:find("anchorBox", 1, true),
        "the runtime knows anchors")

    local theme = client:Get("/theme.css"):await()
    assert(theme.status == 200 and theme.body:find(".qc-c-Button", 1, true),
        "the theme replaces the base look: " .. tostring(theme.status))

    local miss = client:Get("/nope"):await()
    assert(miss.status == 404, "an unknown path under the prefix is 404")

    log.info("qml_ui test OK")
    shutdown()
end)

after(15000, function()
    log.error("qml_ui test timed out")
    os.exit(1)
end)
