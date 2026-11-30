import QtQuick
import "Tr"
import "../ui/Panel"

// Diagnostics, in the window the tuner's Diagnostics button opens: the shared
// ui/Panel/DiagPanel.qml — the very file the browser page shows as its second
// tab — over this window's model. This shell keeps only what a desktop window
// adds: the language seed, the model's lazily ensured keys and the raise.
Item {
    id: root

    property var model
    // `K` and the loop trace exist on the module's own serial channel only; the
    // service channel carries a per-wheel state snapshot and nothing else.
    property bool counters: model.counters === true
    property bool logActive: model.log_active === true
    property string logPath: model.log_path ? model.log_path : ""
    property string output: model.text ? model.text : ""
    property string status: model.status ? model.status : ""

    // The chrome must start in the language Lua built the model text in, not
    // always in the QML default (same seed as qml/Tuner.qml).
    property string modelLang: (model && model.lang !== undefined) ? model.lang : "ru"
    onModelLangChanged: Tr.lang = modelLang

    // The tuner's button brings an already-open window to the front: Lua bumps
    // this counter on every press.
    property int raiseLevel: model.raise !== undefined ? model.raise : 0
    signal bringToFront()
    onRaiseLevelChanged: if (raiseLevel > 0) bringToFront()

    // One method, passed by reference — a closure in a binding would be a fresh
    // function on every re-evaluation (see ui/Shell/CartTabs.qml).
    function sendModel(msg) { root.model.send(msg) }

    Component.onCompleted: {
        model.ensure("counters")
        model.ensure("log_active")
        model.ensure("log_path")
        model.ensure("text")
        model.ensure("status")
    }

    DiagPanel {
        anchors.fill: parent
        objectName: "diagPanel"
        tr: Tr
        send: root.sendModel
        output: root.output
        logPath: root.logPath
        logActive: root.logActive
        counters: root.counters
        status: root.status
    }
}
