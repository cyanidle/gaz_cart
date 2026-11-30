import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Tr"
import "../ui/Panel"

// The desktop navigation window's shell: the shared panel
// (ui/Panel/NavPanel.qml, the file the browser page shows as its own tab) plus
// the language tumbler. The GuiModel branch "nav" carries the planner's state,
// one key per panel property.
Item {
    id: root

    property var model

    readonly property string modelLang: (model && model.lang !== undefined) ? model.lang : "ru"
    onModelLangChanged: Tr.lang = modelLang

    Component.onCompleted: {
        model.ensure("costmap")
        model.ensure("path")
        model.ensure("scan")
        model.ensure("position")
        model.ensure("status")
        model.ensure("cmd_vel")
        model.ensure("local_target")
        model.ensure("discovery_enabled")
        model.ensure("map_io_status")
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 10
            Layout.bottomMargin: 0
            spacing: 6

            Item { Layout.fillWidth: true }
            LangSwitch { model: root.model }
        }

        NavPanel {
            objectName: "navPanel"
            Layout.fillWidth: true
            Layout.fillHeight: true
            tr: Tr
            send: function(msg) { root.model.send(msg) }
            costmap: root.model ? root.model.costmap : undefined
            path: root.model && root.model.path ? root.model.path : []
            scan: root.model && root.model.scan && root.model.scan.points
                ? root.model.scan.points : []
            localTarget: root.model ? root.model.local_target : undefined
            position: root.model ? root.model.position : undefined
            status: root.model ? root.model.status : undefined
            cmdVel: root.model ? root.model.cmd_vel : undefined
            discoveryEnabled: !!(root.model && root.model.discovery_enabled === true)
            mapIoStatus: root.model && root.model.map_io_status ? root.model.map_io_status : ""
        }
    }
}
