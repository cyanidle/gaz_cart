/// The tuner view — the web counterpart of qml/Tuner.qml's contents: the
/// speed chart, the drive controls (target speed, direct voltage, the voltage
/// range), the module command buttons and the parameter rows with hover help.
/// Everything it shows or sends travels the same model pushes and message
/// shapes the desktop window uses; webgui.lua injects mods/tuner.lua with hub
/// views, so this panel talks to the very same tuner.
///
/// The per-phase aux chart is deliberately absent: the web entry point always
/// rides the CAN service channel (transport="can"), which carries the
/// per-wheel state snapshot only — the serial bench diagnostics stay in the
/// desktop GUI.
Item {
	id: panel;

	property var tr;
	property var send;
	property var params: [];
	property string status: "";
	property string wheel: "";
	property real targetMax: 5.0;
	property real maxVoltage: 10.0;
	property real minVoltage: -10.0;
	property bool canReadBack: true;
	property var history: [];
	property bool diagnostics: false;
	/// Chart series carry translated legend labels, so they are rebuilt on a
	/// language switch (a binding cannot hold the object literals: the
	/// dialect's object syntax does not survive the expression parser).
	property var speedSeries: [];

	property int rowLabelWidth: 200;
	property int rowFieldWidth: 90;
	property int rowUnitWidth: 80;

	onParamsChanged: { paramModel.assign(value || []) }

	constructor: {
		var self = this
		/// The listener is registered with skip: the first build runs in
		/// onCompleted below, when the `tr` property the table reads has been
		/// assigned (a constructor runs before the setup assignments).
		this.connectOnChanged(this._context, "language", function() { self.buildSeries() }, true)
	}

	onCompleted: { this.buildSeries() }

	function buildSeries() {
		this.speedSeries = [
			{ key: "act", color: "#27ae60", width: 2, label: this.tr.t("series_actual") },
			{ key: "tgt", color: "#e74c3c", width: 2, dash: true, label: this.tr.t("series_target") },
		]
	}

	function decimalsOf(step) {
		var d = 0
		while (step < 0.999 && d < 5) { step *= 10; d++ }
		return d
	}

	function fmt3(v) {
		return v.toFixed(3)
	}

	function fmt1(v) {
		return v.toFixed(1)
	}

	/// Narrowing the voltage range must not leave a voltage applied that the
	/// slider can no longer show: re-send the clamped value.
	function clampVoltage() {
		var clamped = Math.max(panel.minVoltage, Math.min(panel.maxVoltage, voltSlider.value))
		if (Math.abs(clamped - voltSlider.value) > 1e-9) {
			voltSlider.value = clamped
			panel.sendVoltage()
		}
	}

	function sendTarget() {
		panel.send({ target: tgtSlider.value })
		statusLabel.text = panel.tr.tf("tune_target_status", [tgtSlider.value.toFixed(3)])
	}

	function sendVoltage() {
		panel.send({ voltage: voltSlider.value })
		statusLabel.text = panel.tr.tf("tune_direct_status", [voltSlider.value.toFixed(3)])
	}

	Chart {
		id: speedChart;
		anchors.top: panel.top;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 8;
		height: 190;
		samples: panel.history;
		series: panel.speedSeries;
		title: qsTr("chart_speed");
		windowS: 20.0;
	}

	Row {
		id: targetRow;
		anchors.top: speedChart.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 10;
		spacing: 8;

		Text {
			id: targetLabel;
			width: panel.rowLabelWidth;
			text: qsTr("tune_target_speed");
			color: "#333333";
			font.pixelSize: 12;
		}

		Slider {
			id: tgtSlider;
			// Wheel speed the module regulates, rad/s; the module clamps to
			// what its own rail can deliver.
			width: targetRow.width - panel.rowLabelWidth - panel.rowFieldWidth - panel.rowUnitWidth - 40;
			min: -panel.targetMax;
			max: panel.targetMax;
			step: 0.05;
			property double lastSend: 0;
			onMoved: {
				var now = Date.now()
				if (now - this.lastSend > 150) { this.lastSend = now; panel.sendTarget() }
			}
			onPressedChanged: {
				if (!this.pressed)
					panel.sendTarget()
			}
		}

		NumField {
			id: tgtField;
			fieldWidth: panel.rowFieldWidth;
			minValue: -panel.targetMax;
			maxValue: panel.targetMax;
			text: panel.fmt3(tgtSlider.value);
			onAccepted: {
				tgtSlider.value = Math.max(-panel.targetMax, Math.min(panel.targetMax, tgtField.parsedValue))
				panel.sendTarget()
			}
		}

		Text {
			width: panel.rowUnitWidth;
			text: qsTr("unit_rad_s");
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
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tune_direct_voltage");
			color: "#333333";
			font.pixelSize: 12;
		}

		Slider {
			id: voltSlider;
			width: voltRow.width - panel.rowLabelWidth - panel.rowFieldWidth - panel.rowUnitWidth - 40;
			min: panel.minVoltage;
			max: panel.maxVoltage;
			step: 0.05;
			property double lastSend: 0;
			onMoved: {
				var now = Date.now()
				if (now - this.lastSend > 150) { this.lastSend = now; panel.sendVoltage() }
			}
			onPressedChanged: {
				if (!this.pressed)
					panel.sendVoltage()
			}
		}

		NumField {
			id: voltField;
			fieldWidth: panel.rowFieldWidth;
			minValue: panel.minVoltage;
			maxValue: panel.maxVoltage;
			text: panel.fmt3(voltSlider.value);
			onAccepted: {
				voltSlider.value = Math.max(panel.minVoltage, Math.min(panel.maxVoltage, voltField.parsedValue))
				panel.sendVoltage()
			}
		}

		Text {
			width: panel.rowUnitWidth;
			text: qsTr("unit_v");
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
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tune_voltage_range");
			color: "#555555";
			font.pixelSize: 12;
		}

		Item { width: rangeRow.width - panel.rowLabelWidth - 2 * panel.rowFieldWidth - 24; height: 1; }

		NumField {
			id: voltMinField;
			fieldWidth: panel.rowFieldWidth;
			minValue: -40;
			maxValue: 0;
			text: panel.fmt1(panel.minVoltage);
			onAccepted: {
				panel.minVoltage = Math.min(0, Math.max(-40, voltMinField.parsedValue))
				voltMinField.text = panel.minVoltage.toFixed(1)
				panel.clampVoltage()
			}
		}

		NumField {
			id: voltMaxField;
			fieldWidth: panel.rowFieldWidth;
			minValue: 0;
			maxValue: 40;
			text: panel.fmt1(panel.maxVoltage);
			onAccepted: {
				panel.maxVoltage = Math.max(0, Math.min(40, voltMaxField.parsedValue))
				voltMaxField.text = panel.maxVoltage.toFixed(1)
				panel.clampVoltage()
			}
		}
	}

	Row {
		id: buttonRow;
		anchors.top: rangeRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 8;
		spacing: 8;

		Button {
			// Zeroes the drive sliders and both set-points; parameters stay.
			text: qsTr("tune_reset");
			onClicked: {
				tgtSlider.value = 0
				voltSlider.value = 0
				panel.send({ zero: true })
				statusLabel.text = panel.tr.t("tune_reset_status")
			}
		}

		Button {
			text: qsTr("window_diag");
			onClicked: { panel.send({ open: "diag" }) }
		}

		Button {
			text: qsTr("tune_calibrate");
			onClicked: { panel.send({ calibrate: true }) }
		}

		Button {
			// Pulses the bridge to clear a latched gate-driver fault; the
			// set-points stay zero, unlike the reset button above.
			text: qsTr("tune_driver_reset");
			onClicked: { panel.send({ driver_reset: true }) }
		}

		Button {
			visible: panel.canReadBack;
			text: qsTr("tune_readback");
			onClicked: { panel.send({ readback: true }) }
		}
	}

	ScrollView {
		id: paramScroll;
		anchors.top: buttonRow.bottom;
		anchors.bottom: telemetryLabel.top;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 8;
		anchors.bottomMargin: 4;

		Column {
			id: paramColumn;
			width: paramScroll.width;
			spacing: 4;

			Repeater {
				model: ListModel { id: paramModel; }
				delegate: ParamRow {
					width: paramColumn.width;
					/// `tr`/`send`/`note` must be assigned before `param`: a
					/// parameter push fires the row's help bindings the
					/// moment `param` lands, and they read `tr` through the
					/// row — with `param` first that happens while `tr` is
					/// still undefined.
					tr: panel.tr;
					send: panel.send;
					note: statusLabel;
					labelWidth: panel.rowLabelWidth;
					fieldWidth: panel.rowFieldWidth;
					unitWidth: panel.rowUnitWidth;
					param: model;
				}
			}
		}
	}

	Text {
		id: telemetryLabel;
		anchors.bottom: statusLabel.top;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.bottomMargin: 4;
		text: panel.status ? panel.status : qsTr("tune_no_telemetry");
		color: "#555555";
		font.pixelSize: 12;
	}

	Text {
		id: statusLabel;
		anchors.bottom: panel.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		wrapMode: Text.WordWrap;
		color: "#444444";
		font.pixelSize: 12;
		text: qsTr("tune_hint");
	}
}
