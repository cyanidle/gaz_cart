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

    // A detached window's panel is only built while the window is up: five live
    // copies of the panels would each answer every push (a costmap decoded five
    // times, five parameter syncs per echo), and a hidden window's panel is of
    // no use to anyone.
    Window {
        id: tunerWindow
        objectName: "tunerWindow"
        title: Tr.t("tab_tuner")
        visible: radapter.model.tuner_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"
        onClosing: { root.panelClosed(tunerWindow, tunerRestore, "tuner") }

        Timer {
            id: tunerRestore
            interval: 100
            onTriggered: root.restoreVisible(tunerWindow, "tuner_detached")
        }

        Loader {
            anchors.fill: parent
            active: tunerWindow.visible
            sourceComponent: tunerPanel
        }
    }

    Window {
        id: teleopWindow
        objectName: "teleopWindow"
        title: Tr.t("tab_teleop")
        visible: radapter.model.teleop_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"
        onClosing: { root.panelClosed(teleopWindow, teleopRestore, "teleop") }

        Timer {
            id: teleopRestore
            interval: 100
            onTriggered: root.restoreVisible(teleopWindow, "teleop_detached")
        }

        Loader {
            anchors.fill: parent
            active: teleopWindow.visible
            sourceComponent: teleopPanel
        }
    }

    Window {
        id: navWindow
        objectName: "navWindow"
        title: Tr.t("tab_nav")
        visible: radapter.model.nav_detached === true
        width: 1000
        height: 800
        color: "#f0f0f0"
        onClosing: { root.panelClosed(navWindow, navRestore, "nav") }

        Timer {
            id: navRestore
            interval: 100
            onTriggered: root.restoreVisible(navWindow, "nav_detached")
        }

        Loader {
            anchors.fill: parent
            active: navWindow.visible
            sourceComponent: navPanel
        }
    }

    Window {
        id: diagWindow
        objectName: "diagWindow"
        title: Tr.t("tab_diag")
        visible: radapter.model.diagwin_detached === true
        width: 1000
        height: 640
        color: "#f0f0f0"
        onClosing: { root.panelClosed(diagWindow, diagRestore, "diagwin") }

        Timer {
            id: diagRestore
            interval: 100
            onTriggered: root.restoreVisible(diagWindow, "diagwin_detached")
        }

        Loader {
            anchors.fill: parent
            active: diagWindow.visible
            sourceComponent: diagPanel
        }
    }

    /// The operator closed a detached window with its own cross instead of
    /// pressing «Вернуть»: the panel goes back into the tab bar, so the tab keeps
    /// no placeholder for a view that is gone.
    function panelClosed(win, restore, tab) {
        if (win.visible !== true) return;
        root.send({ attach: tab });
        restore.start();
    }

    /// Closing a window writes its `visible`, which breaks the binding that put
    /// it there; without it the next detach would ask for a window that can no
    /// longer appear. The model has said "attached" by the time this runs.
    function restoreVisible(win, key) {
        win.visible = Qt.binding(function() { return radapter.model[key] === true });
    }

    // What the shell sends is wrapped in its tab namespace; the host routes by
    // namespace, and the root's send is the unwrapped one.
    function send(msg) { radapter.model.send(msg) }

    Component {
        id: tunerPanel
        CartTabs {
            objectName: "tunerWindowTabs"
            model: radapter.model
            tr: Tr
            panel: "tuner"
        }
    }

    Component {
        id: teleopPanel
        CartTabs {
            objectName: "teleopWindowTabs"
            model: radapter.model
            tr: Tr
            panel: "teleop"
        }
    }

    Component {
        id: navPanel
        CartTabs {
            objectName: "navWindowTabs"
            model: radapter.model
            tr: Tr
            panel: "nav"
        }
    }

    Component {
        id: diagPanel
        CartTabs {
            objectName: "diagWindowTabs"
            model: radapter.model
            tr: Tr
            panel: "diagwin"
        }
    }
}
