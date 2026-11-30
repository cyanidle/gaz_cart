import QtQuick;
import "../Widget";

/// The diagnostics view: the module's own output in a scrollback (the `#` lines
/// — `K` counters, the loop-trace dump, EEPROM and boot messages), the buttons
/// that produce it, and the record controls. Shared between the desktop
/// diagnostics window and the browser page, so it talks to the model only
/// through its properties and `send()`, exactly like the tuner panel.
///
/// Recording is what the *transport* delivers: the module's lines on a serial
/// bench channel, one JSON object per `{state}` snapshot over the cart's
/// service channel. Only the serial channel has the counters and the trace, so
/// `counters` decides whether those buttons exist.
Item {
    id: panel;

    property var tr;
    property var send;
    property string status: "";
    property string output: "";
    property string logPath: "";
    property bool logActive: false;
    property bool counters: false;
    property int pageMargin: 12;
    property int rowLabelWidth: 150;

    Row {
        id: cmdRow;
        anchors.top: panel.top;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        height: 26;
        spacing: 8;

        Button {
            objectName: "countersBtn";
            visible: panel.counters;
            text: panel.tr.t("tune_counters");
            onClicked: { panel.send({ line: "K" }) }
        }

        Button {
            objectName: "traceArmBtn";
            visible: panel.counters;
            text: panel.tr.t("tune_trace_arm");
            onClicked: { panel.send({ line: "W1" }) }
        }

        Button {
            objectName: "traceDumpBtn";
            visible: panel.counters;
            text: panel.tr.t("tune_trace_dump");
            onClicked: { panel.send({ line: "W" }) }
        }

        Text {
            objectName: "serialOnlyLabel";
            visible: !panel.counters;
            width: cmdRow.width - 20;
            height: 26;
            text: panel.tr.t("diag_serial_only");
            wrapMode: Text.WordWrap;
            color: "#888888";
            font.pixelSize: 12;
        }
    }

    Row {
        id: logRow;
        anchors.top: cmdRow.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 8;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        height: 26;
        spacing: 8;

        Text {
            width: panel.rowLabelWidth;
            height: 26;
            text: panel.tr.t("diag_log_path");
            color: "#333333";
            font.pixelSize: 12;
        }

        TextField {
            id: logPathField;
            objectName: "logPathField";
            width: logRow.width - panel.rowLabelWidth - 220;
            text: panel.logPath;
            onAccepted: { panel.logPath = logPathField.text }
        }

        Button {
            objectName: "logStartBtn";
            visible: !panel.logActive;
            enabled: panel.logPath.length > 0;
            text: panel.tr.t("diag_log_start");
            onClicked: { panel.send({ record: "start", path: logPathField.text }) }
        }

        Button {
            objectName: "logStopBtn";
            visible: panel.logActive;
            text: panel.tr.t("diag_log_stop");
            onClicked: { panel.send({ record: "stop" }) }
        }
    }

    Text {
        id: outputTitle;
        anchors.top: logRow.bottom;
        anchors.left: panel.left;
        anchors.topMargin: 10;
        anchors.leftMargin: panel.pageMargin;
        text: panel.tr.t("diag_output");
        color: "#555555";
        font.pixelSize: 12;
    }

    Rectangle {
        id: outputFrame;
        anchors.top: outputTitle.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.bottom: statusLabel.top;
        anchors.topMargin: 4;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        anchors.bottomMargin: 6;
        radius: 4;
        color: "#fbfcfd";
        border.width: 1;
        border.color: "#c8ccd0";

        Flickable {
            id: outputScroll;
            anchors.fill: parent;
            anchors.margins: 6;
            contentY: Math.max(0, outputScroll.contentHeight - outputScroll.height);

            Text {
                id: outputText;
                objectName: "outputArea";
                width: outputScroll.width;
                text: panel.output;
                wrapMode: Text.NoWrap;
                font.family: "monospace";
                font.pixelSize: 12;
                color: "#222222";
            }
        }
    }

    Text {
        id: statusLabel;
        objectName: "diagStatusLabel";
        anchors.bottom: panel.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.bottomMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        wrapMode: Text.WordWrap;
        color: "#444444";
        font.pixelSize: 12;
        text: panel.status;
    }
}
