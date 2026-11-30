import QtQuick;
import "../Widget";

/// The tuner view: the speed chart, the drive controls (target speed, direct
/// voltage, the voltage range), the module command buttons and the parameter
/// rows with hover help. It talks to the model only through its properties and
/// `send()`, so the desktop window and the browser page instantiate this very
/// file — the shells differ (a GuiModel-backed window vs a JSON-hub page), the
/// panel does not.
///
/// The per-phase aux chart is absent: the CAN transport (the one the browser
/// page always uses) carries the per-wheel state snapshot only.
Item {
    id: panel;

    property var tr;
    property var send;
    property var params: [];
    property string status: "";
    property string wheel: "";
    /// The chrome language, so the chart legend is rebuilt on a switch.
    property string lang: "";
    // The names are the tuner model's own keys (mods/tuner.lua pushes them), so
    // a shell that bridges a model needs no translation table: the desktop
    // GuiModel and the browser hub both feed this panel key for key.
    property real target_max_rad_s: 5.0;
    property real max_voltage: 10.0;
    property real min_voltage: -10.0;
    property bool readback: true;
    property var history: [];
    property bool diagnostics: false;
    /// One live {tgt_rad_s, act_rad_s} sample (the model's `diag`); the panel
    /// keeps the last 21 s of them for the chart, so no shell does it.
    property var diag;
    onDiagChanged: { panel.addSample(panel.diag) }
    /// Chart series carry translated legend labels, so they are rebuilt when the
    /// language changes (the dialect's object syntax does not survive a binding).
    property var speedSeries: [];

    property int rowLabelWidth: 200;
    property int rowFieldWidth: 90;
    property int rowUnitWidth: 80;
    /// Breathing room at the panel's edges: the panel fills whatever the shell
    /// gives it (a window, the browser viewport), so the margin belongs here.
    property int pageMargin: 12;

    onParamsChanged: { panel.syncParams() }
    onLangChanged: { panel.buildSeries() }
    onTrChanged: { panel.buildSeries() }

    ListModel {
        id: paramModel;
    }

    /// The parameter list arrives whole on every push, several times a second
    /// while a slider is dragged. A row whose keys did not move is therefore
    /// updated *in place*: rebuilding the delegates would destroy the slider
    /// under the operator's finger (the drag dies with its mouse area), and the
    /// recreated one would show the value the module echoed a round trip ago.
    /// Only a different shape (count or ids) rebuilds the model.
    function syncParams() {
        var rows = panel.params || [];
        var shape = paramModel.count === rows.length;
        for (var i = 0; shape && i < rows.length; i++)
            shape = paramModel.get(i).key === rows[i].key;
        if (!shape) {
            paramModel.clear();
            for (var j = 0; j < rows.length; j++)
                paramModel.append(rows[j]);
            return;
        }
        for (var r = 0; r < rows.length; r++) {
            var next = rows[r];
            for (var key in next) {
                if (paramModel.get(r)[key] !== next[key])
                    paramModel.setProperty(r, key, next[key]);
            }
        }
    }

    /// One chart sample from the model's live `diag` push (wheel rad/s).
    function addSample(sample) {
        if (!sample || sample.act_rad_s === undefined)
            return;
        var now = Date.now() / 1000;
        var list = (panel.history || []).slice();
        list.push({ t: now, tgt: sample.tgt_rad_s, act: sample.act_rad_s });
        while (list.length > 0 && list[0].t < now - 21.0)
            list.shift();
        panel.history = list;
    }

    function buildSeries() {        if (!panel.tr)
            return;
        panel.speedSeries = [
            { key: "act", color: "#27ae60", width: 2, label: panel.tr.t("series_actual") },
            { key: "tgt", color: "#e74c3c", width: 2, dash: true, label: panel.tr.t("series_target") }
        ];
    }

    function decimalsOf(step) {
        var d = 0;
        while (step < 0.999 && d < 5) {
            step *= 10;
            d++;
        }
        return d;
    }

    function fmt3(v) {
        return v.toFixed(3);
    }

    function fmt1(v) {
        return v.toFixed(1);
    }

    /// Narrowing the voltage range must not leave a voltage applied that the
    /// slider can no longer show: re-send the clamped value.
    function clampVoltage() {
        var clamped = Math.max(panel.min_voltage, Math.min(panel.max_voltage, voltSlider.value));
        if (Math.abs(clamped - voltSlider.value) > 1e-9) {
            voltSlider.value = clamped;
            panel.sendVoltage();
        }
    }

    function sendTarget() {
        panel.send({ target: tgtSlider.value });
        statusLabel.text = panel.tr.tf("tune_target_status", [tgtSlider.value.toFixed(3)]);
    }

    function sendVoltage() {
        panel.send({ voltage: voltSlider.value });
        statusLabel.text = panel.tr.tf("tune_direct_status", [voltSlider.value.toFixed(3)]);
    }

    Chart {
        id: speedChart;
        anchors.top: panel.top;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        height: 190;
        samples: panel.history;
        series: panel.speedSeries;
        title: panel.tr.t("chart_speed");
        unitLabel: panel.tr.t("tune_axis_speed");
        windowS: 20.0;
    }

    Row {
        id: targetRow;
        anchors.top: speedChart.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 10;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        spacing: 8;

        Text {
            width: panel.rowLabelWidth;
            text: panel.tr.t("tune_target_speed");
            color: "#333333";
            font.pixelSize: 12;
        }

        Slider {
            id: tgtSlider;
            objectName: "tgtSlider";
            // Wheel speed the module regulates, rad/s; the module clamps to what
            // its own rail can deliver.
            width: targetRow.width - panel.rowLabelWidth - panel.rowFieldWidth - panel.rowUnitWidth - 40;
            min: -panel.target_max_rad_s;
            max: panel.target_max_rad_s;
            step: 0.05;
            property double lastSend: 0;
            onMoved: {
                var now = Date.now();
                if (now - tgtSlider.lastSend > 150) {
                    tgtSlider.lastSend = now;
                    panel.sendTarget();
                }
            }
            onPressedChanged: {
                if (!tgtSlider.pressed)
                    panel.sendTarget();
            }
        }

        NumField {
            id: tgtField;
            objectName: "tuneTgtField";
            fieldWidth: panel.rowFieldWidth;
            minValue: -panel.target_max_rad_s;
            maxValue: panel.target_max_rad_s;
            text: panel.fmt3(tgtSlider.value);
            onAccepted: {
                tgtSlider.value = Math.max(-panel.target_max_rad_s, Math.min(panel.target_max_rad_s, tgtField.parsedValue));
                panel.sendTarget();
            }
        }

        Text {
            width: panel.rowUnitWidth;
            text: panel.tr.t("unit_rad_s");
            color: "#888888";
            font.pixelSize: 11;
        }
    }

    Row {
        id: voltRow;
        anchors.top: targetRow.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 8;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        spacing: 8;

        Text {
            width: panel.rowLabelWidth;
            text: panel.tr.t("tune_direct_voltage");
            color: "#333333";
            font.pixelSize: 12;
        }

        Slider {
            id: voltSlider;
            objectName: "voltSlider";
            width: voltRow.width - panel.rowLabelWidth - panel.rowFieldWidth - panel.rowUnitWidth - 40;
            min: panel.min_voltage;
            max: panel.max_voltage;
            step: 0.05;
            property double lastSend: 0;
            onMoved: {
                var now = Date.now();
                if (now - voltSlider.lastSend > 150) {
                    voltSlider.lastSend = now;
                    panel.sendVoltage();
                }
            }
            onPressedChanged: {
                if (!voltSlider.pressed)
                    panel.sendVoltage();
            }
        }

        NumField {
            id: voltField;
            objectName: "voltField";
            fieldWidth: panel.rowFieldWidth;
            minValue: panel.min_voltage;
            maxValue: panel.max_voltage;
            text: panel.fmt3(voltSlider.value);
            onAccepted: {
                voltSlider.value = Math.max(panel.min_voltage, Math.min(panel.max_voltage, voltField.parsedValue));
                panel.sendVoltage();
            }
        }

        Text {
            width: panel.rowUnitWidth;
            text: panel.tr.t("unit_v");
            color: "#888888";
            font.pixelSize: 11;
        }
    }

    /// Voltage slider range: the module's ceiling moves with the rail, so the
    /// useful range is editable here instead of only on the command line.
    Row {
        id: rangeRow;
        anchors.top: voltRow.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 8;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        spacing: 8;

        Text {
            width: panel.rowLabelWidth;
            text: panel.tr.t("tune_voltage_range");
            color: "#555555";
            font.pixelSize: 12;
        }

        Item {
            width: rangeRow.width - panel.rowLabelWidth - 2 * panel.rowFieldWidth - 24;
            height: 1;
        }

        NumField {
            id: voltMinField;
            objectName: "voltMinField";
            fieldWidth: panel.rowFieldWidth;
            minValue: -40;
            maxValue: 0;
            text: panel.fmt1(panel.min_voltage);
            onAccepted: {
                panel.min_voltage = Math.min(0, Math.max(-40, voltMinField.parsedValue));
                voltMinField.text = panel.min_voltage.toFixed(1);
                panel.clampVoltage();
            }
        }

        NumField {
            id: voltMaxField;
            objectName: "voltMaxField";
            fieldWidth: panel.rowFieldWidth;
            minValue: 0;
            maxValue: 40;
            text: panel.fmt1(panel.max_voltage);
            onAccepted: {
                panel.max_voltage = Math.max(0, Math.min(40, voltMaxField.parsedValue));
                voltMaxField.text = panel.max_voltage.toFixed(1);
                panel.clampVoltage();
            }
        }
    }

    Row {
        id: buttonRow;
        anchors.top: rangeRow.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 8;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        spacing: 8;

        Button {
            // The stop: zeroes the drive sliders and both set-points and carries
            // the module's reset command, which zeroes its own set-points and
            // pulses the bridge — that is what clears a latched driver fault, so
            // a separate driver-reset button had nothing of its own. Parameters
            // stay.
            objectName: "resetBtn";
            text: panel.tr.t("tune_reset");
            onClicked: {
                tgtSlider.value = 0;
                voltSlider.value = 0;
                panel.send({ zero: true });
                statusLabel.text = panel.tr.t("tune_reset_status");
            }
        }

        Button {
            objectName: "diagBtn";
            text: panel.tr.t("window_diag");
            onClicked: { panel.send({ open: "diag" }) }
        }

        Button {
            objectName: "calibrateBtn";
            text: panel.tr.t("tune_calibrate");
            onClicked: { panel.send({ calibrate: true }) }
        }

        Button {
            objectName: "readbackBtn";
            visible: panel.readback;
            text: panel.tr.t("tune_readback");
            onClicked: { panel.send({ readback: true }) }
        }
    }

    Flickable {
        id: paramScroll;
        anchors.top: buttonRow.bottom;
        anchors.bottom: telemetryLabel.top;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.topMargin: 8;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        anchors.bottomMargin: 4;

        Column {
            id: paramColumn;
            width: paramScroll.width;
            spacing: 4;

            Repeater {
                model: paramModel;
                delegate: ParamRow {
                    width: paramColumn.width;
                    /// `tr`/`send`/`note` land before `param`: a parameter push
                    /// fires the row's help bindings the moment `param` lands.
                    tr: panel.tr;
                    send: panel.send;
                    note: statusLabel;
                    labelWidth: panel.rowLabelWidth;
                    fieldWidth: panel.rowFieldWidth;
                    unitWidth: panel.rowUnitWidth;
                    param: model;
                    echo: model.value;
                }
            }
        }
    }

    Text {
        id: telemetryLabel;
        objectName: "telemetryLabel";
        anchors.bottom: statusLabel.top;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.bottomMargin: 4;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        text: panel.status ? panel.status : panel.tr.t("tune_no_telemetry");
        color: "#555555";
        font.pixelSize: 12;
    }

    Text {
        id: statusLabel;
        objectName: "tuneStatusLabel";
        anchors.bottom: panel.bottom;
        anchors.left: panel.left;
        anchors.right: panel.right;
        anchors.bottomMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        wrapMode: Text.WordWrap;
        color: "#444444";
        font.pixelSize: 12;
        text: panel.tr.t("tune_hint");
    }
}
