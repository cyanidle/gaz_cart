import QtQuick
import QtQuick.Controls
import "Tr"
import "../ui/Shell"

// The cart GUI: one window, four tabs — the tuner, teleop, the map and the
// diagnostics — over the very shell the browser page mounts
// (ui/Shell/CartTabs.qml). gui.lua opens this and nothing else; a panel that
// the operator wants apart comes back as a second window (see CartTabs).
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
}
