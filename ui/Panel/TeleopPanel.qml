import QtQuick;
import "../Widget";

/// Keyboard teleoperation: arrows or WASD drive the cart, Space stops. While a
/// key is held the twist streams to the teleop node at 20 Hz; releasing the keys
/// stops the cart (dead-man switch). The panel also mirrors the command the cart
/// actually executes — cart.lua arbitrates the drive sources, so that twist may
/// come from the joystick, the planner or another GUI.
///
/// Shared between the desktop window and the browser page, so it talks to the
/// model only through properties and `send()`, and it uses `Timer`/`Keys` the
/// way a native window does (qmlcore implements both).
Item {
    id: panel;

    property var tr;
    property var send;
    /// The cart's accepted twist and who issued it (the drive arbiter mirror).
    property string source: "";
    property real cartV: 0.0;
    property real cartOmega: 0.0;
    property bool stopped: false;
    /// Which manual input owns the cart right now (mods/teleop_switch.lua).
    property string operatorName: "";
    property int pageMargin: 12;

    /// Fraction of the cart's top speed / top turn rate this panel asks for.
    property real linFrac: 1.0;
    property real rotFrac: 1.0;

    /// Bench mode: drive exactly one wheel, the other three parked.
    property bool singleWheel: false;
    property string singleWheelName: "fl";

    property bool keyForward: false;
    property bool keyBackward: false;
    property bool keyLeft: false;
    property bool keyRight: false;
    property bool keyStop: false;

    property real cmdV: 0.0;
    property real cmdOmega: 0.0;

    readonly property int labelWidth: 118;
    readonly property int percentWidth: 40;

    /// Focus must be on this item for `Keys` to receive anything; a click
    /// anywhere in the panel grabs it, so the operator never has to aim.
    focus: true;

    Keys.onPressed: function (event) {
        switch (event.key) {
        case Qt.Key_W: case Qt.Key_Up: panel.keyForward = true; break;
        case Qt.Key_S: case Qt.Key_Down: panel.keyBackward = true; break;
        case Qt.Key_A: case Qt.Key_Left: panel.keyLeft = true; break;
        case Qt.Key_D: case Qt.Key_Right: panel.keyRight = true; break;
        case Qt.Key_Space: panel.keyStop = true; break;
        }
        panel.updateTwist();
        event.accepted = true;
    }

    Keys.onReleased: function (event) {
        switch (event.key) {
        case Qt.Key_W: case Qt.Key_Up: panel.keyForward = false; break;
        case Qt.Key_S: case Qt.Key_Down: panel.keyBackward = false; break;
        case Qt.Key_A: case Qt.Key_Left: panel.keyLeft = false; break;
        case Qt.Key_D: case Qt.Key_Right: panel.keyRight = false; break;
        case Qt.Key_Space: panel.keyStop = false; break;
        }
        panel.updateTwist();
        event.accepted = true;
    }

    /// A key is down: the twist streams at the timer's rate while that is true
    /// and stops when it is not, so an idle panel (and a tab that is not up)
    /// puts nothing on the model.
    property bool keyHeld: panel.keyForward || panel.keyBackward
        || panel.keyLeft || panel.keyRight || panel.keyStop;

    function updateTwist() {
        var v = 0;
        var omega = 0;
        if (!panel.keyStop) {
            if (panel.keyForward) v += panel.linFrac;
            if (panel.keyBackward) v -= panel.linFrac;
            if (panel.keyLeft) omega += panel.rotFrac;
            if (panel.keyRight) omega -= panel.rotFrac;
            v = Math.max(-1, Math.min(1, v));
            omega = Math.max(-1, Math.min(1, omega));
        }
        panel.cmdV = v;
        panel.cmdOmega = panel.singleWheel ? 0 : omega;
        if (!panel.send) return;
        if (panel.singleWheel) {
            panel.send({ action: "wheel", wheel: panel.singleWheelName, v: v });
        } else {
            panel.send({ action: "twist", v: v, omega: omega });
        }
    }

    /// Stream the twist while a key is down: the key handlers send the first
    /// command and the stop, the timer keeps the stream going in between.
    Timer {
        interval: 50;
        running: panel.keyHeld;
        repeat: true;
        onTriggered: { panel.updateTwist() }
    }

    function setSingleWheel(on) {
        panel.singleWheel = on;
        if (!panel.send) return;
        panel.send({ action: "wheel", wheel: on ? panel.singleWheelName : "", v: 0 });
    }

    function pickWheel(name) {
        panel.singleWheelName = name;
        if (panel.singleWheel && panel.send)
            panel.send({ action: "wheel", wheel: name, v: 0 });
    }

    Column {
        id: content;
        anchors.top: panel.top;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        spacing: 10;

        Text {
            objectName: "teleTitleLabel";
            width: content.width;
            height: 24;
            text: panel.tr.t("tele_title");
            color: "#333333";
            font.pixelSize: 18;
            font.bold: true;
        }

        Text {
            objectName: "teleHintLabel";
            width: content.width;
            height: 58;
            text: panel.tr.t("tele_hint");
            color: "#666666";
            font.pixelSize: 12;
            wrapMode: Text.WordWrap;
        }

        Text {
            width: content.width;
            height: 18;
            text: panel.tr.t("tele_speed_fraction");
            color: "#555555";
            font.pixelSize: 12;
            font.bold: true;
        }

        Row {
            id: linRow;
            width: content.width;
            height: 22;
            spacing: 6;

            Text {
                width: panel.labelWidth;
                height: 22;
                text: panel.tr.t("tele_linear");
                color: "#333333";
                font.pixelSize: 12;
            }

            Slider {
                id: linSlider;
                objectName: "linSpdSlider";
                y: 1;
                width: linRow.width - panel.labelWidth - panel.percentWidth - 12;
                min: 0.0;
                max: 1.0;
                step: 0.05;
                value: panel.linFrac;
                onMoved: { panel.linFrac = linSlider.value }
            }

            Text {
                objectName: "linPercentLabel";
                width: panel.percentWidth;
                height: 22;
                text: (panel.linFrac * 100).toFixed(0) + "%";
                color: "#333333";
                font.pixelSize: 12;
            }
        }

        Row {
            id: rotRow;
            width: content.width;
            height: 22;
            spacing: 6;

            Text {
                width: panel.labelWidth;
                height: 22;
                text: panel.tr.t("tele_angular");
                color: "#333333";
                font.pixelSize: 12;
            }

            Slider {
                id: rotSlider;
                objectName: "rotSpdSlider";
                y: 1;
                width: rotRow.width - panel.labelWidth - panel.percentWidth - 12;
                min: 0.0;
                max: 1.0;
                step: 0.05;
                value: panel.rotFrac;
                onMoved: { panel.rotFrac = rotSlider.value }
            }

            Text {
                objectName: "rotPercentLabel";
                width: panel.percentWidth;
                height: 22;
                text: (panel.rotFrac * 100).toFixed(0) + "%";
                color: "#333333";
                font.pixelSize: 12;
            }
        }

        Text {
            width: content.width;
            height: 18;
            text: panel.tr.t("tele_cart_group");
            color: "#555555";
            font.pixelSize: 12;
            font.bold: true;
        }

        Rectangle {
            objectName: "stopBanner";
            width: content.width;
            height: panel.stopped ? 30 : 0;
            visible: panel.stopped;
            radius: 4;
            color: "#fdecea";
            border.width: 1;
            border.color: "#c62828";

            Text {
                anchors.centerIn: parent;
                text: panel.tr.t("tele_stop_banner");
                color: "#c62828";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Row {
            id: operatorRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_operator");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "operatorLabel";
                width: operatorRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.tr.sourceName(panel.operatorName);
                color: panel.operatorName === "keyboard" ? "#1565c0" : "#6a1b9a";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Row {
            id: sourceRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_issued_by");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "cartSourceLabel";
                width: sourceRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.tr.sourceName(panel.source);
                color: "#1565c0";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Row {
            id: cartVRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_linear_v");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "cartVLabel";
                width: cartVRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.cartV.toFixed(3);
                color: "#1565c0";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Row {
            id: cartOmegaRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_angular_w");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "cartOmegaLabel";
                width: cartOmegaRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.cartOmega.toFixed(3);
                color: "#1565c0";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Text {
            width: content.width;
            height: 18;
            text: panel.tr.t("tele_window_group");
            color: "#555555";
            font.pixelSize: 12;
            font.bold: true;
        }

        Row {
            id: cmdRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_linear_v");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "cmdVLabel";
                width: cmdRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.cmdV.toFixed(3);
                color: "#777777";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Row {
            id: cmdOmegaRow;
            width: content.width;
            height: 20;
            spacing: 8;

            Text {
                width: panel.labelWidth;
                height: 20;
                text: panel.tr.t("tele_angular_w");
                color: "#333333";
                font.pixelSize: 12;
            }

            Text {
                objectName: "cmdOmegaLabel";
                width: cmdOmegaRow.width - panel.labelWidth - 8;
                height: 20;
                text: panel.cmdOmega.toFixed(3);
                color: "#777777";
                font.pixelSize: 12;
                font.bold: true;
            }
        }

        Text {
            width: content.width;
            height: 18;
            text: panel.tr.t("tele_bench_group");
            color: "#555555";
            font.pixelSize: 12;
            font.bold: true;
        }

        Text {
            width: content.width;
            height: 30;
            text: panel.tr.t("tele_bench_hint");
            color: "#666666";
            font.pixelSize: 12;
            wrapMode: Text.WordWrap;
        }

        Row {
            id: benchRow;
            width: content.width;
            height: 26;
            spacing: 6;

            Button {
                objectName: "singleWheelBtn";
                text: panel.tr.t("tele_single_wheel");
                selected: panel.singleWheel;
                width: 150;
                onClicked: { panel.setSingleWheel(!panel.singleWheel) }
            }

            Button {
                objectName: "wheelFlBtn";
                text: "fl";
                selected: panel.singleWheelName === "fl";
                width: 40;
                enabled: panel.singleWheel;
                onClicked: { panel.pickWheel("fl") }
            }

            Button {
                objectName: "wheelFrBtn";
                text: "fr";
                selected: panel.singleWheelName === "fr";
                width: 40;
                enabled: panel.singleWheel;
                onClicked: { panel.pickWheel("fr") }
            }

            Button {
                objectName: "wheelRlBtn";
                text: "rl";
                selected: panel.singleWheelName === "rl";
                width: 40;
                enabled: panel.singleWheel;
                onClicked: { panel.pickWheel("rl") }
            }

            Button {
                objectName: "wheelRrBtn";
                text: "rr";
                selected: panel.singleWheelName === "rr";
                width: 40;
                enabled: panel.singleWheel;
                onClicked: { panel.pickWheel("rr") }
            }
        }

        Text {
            width: content.width;
            height: 18;
            text: panel.tr.t("tele_controls");
            color: "#555555";
            font.pixelSize: 12;
            font.bold: true;
        }

        Row {
            id: keyRow1;
            width: content.width;
            height: 34;
            spacing: 4;

            Item {
                width: 60;
                height: 34;
            }

            Rectangle {
                objectName: "keyForwardIndicator";
                width: 60;
                height: 34;
                radius: 4;
                color: panel.keyForward ? "#4caf50" : "#e0e0e0";
                border.width: 1;
                border.color: panel.keyForward ? "#388e3c" : "#bdbdbd";

                Text {
                    anchors.centerIn: parent;
                    text: "▲ W";
                    color: panel.keyForward ? "#ffffff" : "#888888";
                    font.pixelSize: 12;
                    font.bold: true;
                }
            }

            Item {
                width: 60;
                height: 34;
            }
        }

        Row {
            id: keyRow2;
            width: content.width;
            height: 34;
            spacing: 4;

            Rectangle {
                objectName: "keyLeftIndicator";
                width: 60;
                height: 34;
                radius: 4;
                color: panel.keyLeft ? "#4caf50" : "#e0e0e0";
                border.width: 1;
                border.color: panel.keyLeft ? "#388e3c" : "#bdbdbd";

                Text {
                    anchors.centerIn: parent;
                    text: "◀ A";
                    color: panel.keyLeft ? "#ffffff" : "#888888";
                    font.pixelSize: 12;
                    font.bold: true;
                }
            }

            Rectangle {
                objectName: "keyBackwardIndicator";
                width: 60;
                height: 34;
                radius: 4;
                color: panel.keyBackward ? "#f44336" : "#e0e0e0";
                border.width: 1;
                border.color: panel.keyBackward ? "#c62828" : "#bdbdbd";

                Text {
                    anchors.centerIn: parent;
                    text: "▼ S";
                    color: panel.keyBackward ? "#ffffff" : "#888888";
                    font.pixelSize: 12;
                    font.bold: true;
                }
            }

            Rectangle {
                objectName: "keyRightIndicator";
                width: 60;
                height: 34;
                radius: 4;
                color: panel.keyRight ? "#4caf50" : "#e0e0e0";
                border.width: 1;
                border.color: panel.keyRight ? "#388e3c" : "#bdbdbd";

                Text {
                    anchors.centerIn: parent;
                    text: "▶ D";
                    color: panel.keyRight ? "#ffffff" : "#888888";
                    font.pixelSize: 12;
                    font.bold: true;
                }
            }
        }

        Row {
            id: keyRow3;
            width: content.width;
            height: 34;
            spacing: 4;

            Item {
                width: 60;
                height: 34;
            }

            Rectangle {
                objectName: "keyStopIndicator";
                width: 60;
                height: 34;
                radius: 4;
                color: panel.keyStop ? "#f44336" : "#eeeeee";
                border.width: 1;
                border.color: panel.keyStop ? "#c62828" : "#bdbdbd";

                Text {
                    anchors.centerIn: parent;
                    text: "⏹ Space";
                    color: panel.keyStop ? "#ffffff" : "#888888";
                    font.pixelSize: 12;
                    font.bold: true;
                }
            }

            Rectangle {
                width: 60;
                height: 34;
                radius: 4;
                color: "#e0e0e0";
                border.width: 1;
                border.color: "#bdbdbd";
            }
        }
    }
}
