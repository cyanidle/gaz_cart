import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "Tr"
import "../ui/Shell"

// The cart GUI: one window, four tabs — the tuner, teleop, the map and the
// diagnostics — over the very shell the browser page mounts
// (ui/Shell/CartTabs.qml). gui.lua opens this and nothing else.
//
// A tab sent «Отдельно» gets its own window here: the same shell mounted for
// that one panel (`panel = "<tab>"`), which is exactly what the browser page does
// with `?panel=<tab>`. Both follow `<tab>_detached` in the model, so the tab bar
// and the window agree about where a panel is.
//
// The GuiModel is the model: gui.lua flattens each cart namespace into the flat
// `<tab>_<key>` keys the shell binds (`nav_position`, `tuner_params`, …), which
// is exactly what the page's bridge does with each hub namespace.
ApplicationWindow {
    id: root
    visible: true
    width: 1100
    height: 820
    title: Tr.t("window_main")
    color: "#f0f0f0"

    // The chrome must start in the language Lua built the model text in, not
    // always in the QML default; every later throw rides the model back here.
    readonly property string modelLang: radapter.model.lang !== undefined
        ? radapter.model.lang : "ru"
    onModelLangChanged: Tr.lang = modelLang

    CartTabs {
        objectName: "cartTabs"
        anchors.fill: parent
        model: radapter.model
        tr: Tr
    }

    Window {
        objectName: "tunerWindow"
        title: Tr.t("tab_tuner")
        visible: radapter.model.tuner_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"

        CartTabs {
            objectName: "tunerWindowTabs"
            anchors.fill: parent
            model: radapter.model
            tr: Tr
            panel: "tuner"
        }
    }

    Window {
        objectName: "teleopWindow"
        title: Tr.t("tab_teleop")
        visible: radapter.model.teleop_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"

        CartTabs {
            objectName: "teleopWindowTabs"
            anchors.fill: parent
            model: radapter.model
            tr: Tr
            panel: "teleop"
        }
    }

    Window {
        objectName: "navWindow"
        title: Tr.t("tab_nav")
        visible: radapter.model.nav_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"

        CartTabs {
            objectName: "navWindowTabs"
            anchors.fill: parent
            model: radapter.model
            tr: Tr
            panel: "nav"
        }
    }

    Window {
        objectName: "diagWindow"
        title: Tr.t("tab_diag")
        visible: radapter.model.diagwin_detached === true
        width: 1000
        height: 640
        color: "#f0f0f0"

        CartTabs {
            objectName: "diagWindowTabs"
            anchors.fill: parent
            model: radapter.model
            tr: Tr
            panel: "diagwin"
        }
    }
}
