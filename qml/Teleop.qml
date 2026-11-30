import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Tr"
import "../ui/Panel"

// The desktop teleop window's shell: the shared panel (ui/Panel/TeleopPanel.qml,
// the file the browser page shows as its own tab) plus what only the desktop
// has — the language tumbler. The GuiModel is the model: its keys are the
// panel's property names, so the wiring below is one line per key.
Item {
    id: root

    property var model

    readonly property string modelLang: (model && model.lang !== undefined) ? model.lang : "ru"
    onModelLangChanged: Tr.lang = modelLang

    Component.onCompleted: {
        model.ensure("v")
        model.ensure("omega")
        model.ensure("source")
        model.ensure("stopped")
        model.ensure("operator")
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ---- the desktop chrome ---------------------------------------------
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 12
            Layout.bottomMargin: 0
            spacing: 6

            Item { Layout.fillWidth: true }
            LangSwitch { model: root.model }
        }

        // ---- the shared panel ------------------------------------------------
        TeleopPanel {
            objectName: "teleopPanel"
            Layout.fillWidth: true
            Layout.fillHeight: true
            tr: Tr
            send: function(msg) { root.model.send(msg) }
            source: root.model && root.model.source ? root.model.source : ""
            cartV: root.model && typeof root.model.v === "number" ? root.model.v : 0.0
            cartOmega: root.model && typeof root.model.omega === "number" ? root.model.omega : 0.0
            stopped: !!(root.model && root.model.stopped === true)
            operatorName: root.model && typeof root.model.operator === "string" ? root.model.operator : "keyboard"
        }
    }
}
