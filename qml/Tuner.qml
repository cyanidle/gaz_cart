import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCharts 2.3
import "Tr"
import "../ui/Panel"
import "../ui/Widget"

// The desktop tuner window's shell: the shared panel (ui/Panel/TunerPanel.qml,
// the file the browser page is built from too) plus what only the desktop has —
// the wheel selector, the source line, the language tumbler and the serial
// bench's per-phase auxiliary chart. The GuiModel is the model: its keys are the
// panel's property names, so the wiring below is one line per key.
Item {
    id: root

    property var model

    // Full scale of the target-speed slider, wheel rad/s (the module clamps to
    // what its own rail can regulate).
    readonly property string transport: model && model.transport ? model.transport : "serial"
    readonly property bool diagnostics: model && model.diagnostics === true
    readonly property string modelLang: (model && model.lang !== undefined) ? model.lang : "ru"
    onModelLangChanged: Tr.lang = modelLang

    // Wheels the CAN transport can drive (empty on the serial channel, which is
    // attached to exactly one module). Lua pushes a list, which arrives as an
    // array-like object, so copy it into a real JS array here.
    property var wheelList: {
        var source = model ? model.wheels : null
        var out = []
        if (!source || typeof source.length !== "number") return out
        for (var i = 0; i < source.length; i++) out.push(source[i])
        return out
    }

    // The panels' way back is one method passed by reference: a closure inside
    // a binding is a fresh function object on every re-evaluation, and every
    // model write re-evaluates it — which re-runs the whole panel tree behind it
    // (see ui/Shell/CartTabs.qml).
    function sendModel(msg) { root.model.send(msg) }

    Component.onCompleted: {
        model.ensure("params")
        model.ensure("diag")
        model.ensure("status")
        model.ensure("target_max_rad_s")
        model.ensure("max_voltage")
        model.ensure("min_voltage")
        model.ensure("wheels")
    }

    // ---- the serial bench's auxiliary chart (the browser panel never has it) --
    // Feed the latest sample into the series at ~25 Hz over a 20 s window.
    property double chartTime: 0

    function scroll(axis) {
        axis.min = Math.max(0, chartTime - 20.0)
        axis.max = Math.max(20.0, chartTime)
    }

    function rescale(axis, series) {
        var lo = Infinity, hi = -Infinity
        for (var s = 0; s < series.length; s++) {
            for (var i = 0; i < series[s].count; i++) {
                var y = series[s].at(i).y
                if (y < lo) lo = y
                if (y > hi) hi = y
            }
        }
        if (lo === Infinity) { lo = 0; hi = 0 }
        var pad = Math.max((hi - lo) * 0.15, 0.05)
        axis.min = lo - pad
        axis.max = hi + pad
    }

    Timer {
        interval: 40
        running: root.diagnostics
        repeat: true
        onTriggered: {
            var d = root.model.diag
            if (!d || d.uq === undefined) return
            root.chartTime += 0.04
            iqSeries.append(root.chartTime, d.iq || 0)
            uqSeries.append(root.chartTime, d.uq || 0)
            udSeries.append(root.chartTime, d.ud || 0)
            imSeries.append(root.chartTime, d.im || 0)
            busSeries.append(root.chartTime, d.bus || 0)
            var cutoff = root.chartTime - 20.0
            while (iqSeries.count > 0 && iqSeries.at(0).x < cutoff) {
                iqSeries.remove(0)
                uqSeries.remove(0)
                udSeries.remove(0)
                imSeries.remove(0)
                busSeries.remove(0)
            }
            root.scroll(auxX)
            root.rescale(auxY, [iqSeries, uqSeries, udSeries, imSeries])
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        // ---- where the values come from ------------------------------------
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                text: Tr.t("wheel")
                visible: wheelBox.visible
            }

            ComboBox {
                id: wheelBox
                objectName: "tuneWheelBox"
                visible: root.wheelList.length > 0
                Layout.preferredWidth: 90
                model: root.wheelList
                currentIndex: Math.max(0, root.wheelList.indexOf(root.model.wheel))
                onActivated: root.model.send({ wheel: currentText })
            }

            Label {
                objectName: "sourceLabel"
                text: root.transport === "serial"
                    ? Tr.t("tune_source_serial")
                    : Tr.tf("tune_source_can", root.model.wheel)
                font.bold: true
                color: "#333"
            }

            Item { Layout.fillWidth: true }

            LangSwitch {
                tr: Tr
                lang: root.modelLang
                send: root.sendModel
            }
        }

        ChartView {
            id: auxChart
            objectName: "auxChart"
            visible: root.diagnostics
            Layout.fillWidth: true
            Layout.preferredHeight: 150
            antialiasing: true
            theme: ChartView.ChartThemeLight
            legend.alignment: Qt.AlignTop
            title: Tr.t("tune_chart_aux")

            ValueAxis {
                id: auxX
                min: 0
                max: 20
                titleText: Tr.t("axis_time")
                labelFormat: "%.0f"
            }

            ValueAxis {
                id: auxY
                min: -1
                max: 8
                labelFormat: "%.1f"
            }

            LineSeries {
                id: iqSeries
                objectName: "iqSeries"
                name: Tr.t("tune_series_iq")
                color: "#2980b9"
                width: 2
                axisX: auxX
                axisY: auxY
            }

            LineSeries {
                id: uqSeries
                objectName: "uqSeries"
                name: Tr.t("tune_series_uq")
                color: "#8e44ad"
                width: 1
                axisX: auxX
                axisY: auxY
            }

            LineSeries {
                id: udSeries
                objectName: "udSeries"
                name: Tr.t("tune_series_ud")
                color: "#d35400"
                width: 1
                axisX: auxX
                axisY: auxY
            }

            LineSeries {
                id: imSeries
                objectName: "imSeries"
                name: Tr.t("tune_series_im")
                color: "#16a085"
                width: 1
                axisX: auxX
                axisY: auxY
            }

            LineSeries {
                id: busSeries
                objectName: "busSeries"
                name: Tr.t("tune_series_bus")
                color: "#2c3e50"
                width: 1
                axisX: auxX
                axisY: auxY
            }
        }

        // ---- the shared panel ------------------------------------------------
        TunerPanel {
            objectName: "tunerPanel"
            Layout.fillWidth: true
            Layout.fillHeight: true
            tr: Tr
            send: root.sendModel
            params: root.model && root.model.params ? root.model.params : []
            status: root.model && root.model.status ? root.model.status : ""
            wheel: root.model && root.model.wheel ? root.model.wheel : ""
            lang: root.modelLang
            diagnostics: root.diagnostics
            readback: root.model && root.model.readback === true
            target_max_rad_s: root.model && root.model.target_max_rad_s ? root.model.target_max_rad_s : 5.0
            max_voltage: root.model && root.model.max_voltage ? root.model.max_voltage : 10.0
            min_voltage: root.model && root.model.min_voltage ? root.model.min_voltage : -10.0
            diag: root.model ? root.model.diag : undefined
        }
    }
}
