/// The diagnostics view — the web counterpart of qml/Diag.qml, shown next to
/// the tuner (the page has no second window to raise): the module's own
/// output in a scrollback, the counters/trace buttons that produce it, and
/// the record controls. `K`/`W` and the `counters` flag they ride exist on the
/// serial bench channel only — the web entry always rides CAN, whose service
/// channel carries a per-wheel state snapshot — so the page normally shows
/// the note instead, and the scrollback holds the JSON snapshots recording
/// writes. Status lines arrive already localized from Lua; the chrome is
/// translated here.
Item {
	id: panel;

	property var send;
	property bool counters: false;
	property bool logActive: false;
	property string logPath: "";
	property string text: "";
	property string status: "";
	property int rowLabelWidth: 90;

	/// The newest line is the interesting one after a `K` or a dump.
	onTextChanged: { outputScroll.element.setScrollY(1000000) }

	Row {
		id: counterRow;
		anchors.top: panel.top;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 8;
		spacing: 8;

		Button {
			visible: panel.counters;
			text: qsTr("tune_counters");
			onClicked: { panel.send({ line: "K" }) }
		}

		Button {
			visible: panel.counters;
			text: qsTr("tune_trace_arm");
			onClicked: { panel.send({ line: "W1" }) }
		}

		Button {
			visible: panel.counters;
			text: qsTr("tune_trace_dump");
			onClicked: { panel.send({ line: "W" }) }
		}

		Text {
			visible: !panel.counters;
			width: counterRow.width - 8;
			wrapMode: Text.WordWrap;
			text: qsTr("diag_serial_only");
			color: "#888888";
			font.pixelSize: 11;
		}
	}

	Row {
		id: recordRow;
		anchors.top: counterRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 10;
		spacing: 8;

		Text {
			id: recordLabel;
			width: panel.rowLabelWidth;
			y: 5;
			text: qsTr("diag_log_path");
			color: "#333333";
			font.pixelSize: 12;
		}

		TextInput {
			id: logField;
			width: recordRow.width - panel.rowLabelWidth - 16;
			height: 24;
			text: panel.logPath;
			enabled: !panel.logActive;
			backgroundColor: "#ffffff";
			color: "#222222";
			border: Border { width: 1; color: "#c8ccd0"; };
		}
	}

	Row {
		id: recordButtons;
		anchors.top: recordRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		spacing: 8;

		Button {
			text: qsTr("diag_log_start");
			enabled: !panel.logActive && logField.text.length > 0;
			onClicked: { panel.send({ record: "start", path: logField.text }) }
		}

		Button {
			text: qsTr("diag_log_stop");
			enabled: panel.logActive;
			onClicked: { panel.send({ record: "stop" }) }
		}
	}

	Text {
		id: outputLabel;
		anchors.top: recordButtons.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 10;
		text: qsTr("diag_output");
		color: "#555555";
		font.pixelSize: 12;
	}

	ScrollView {
		id: outputScroll;
		anchors.top: outputLabel.bottom;
		anchors.bottom: diagStatusLabel.top;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.bottomMargin: 4;

		Text {
			id: outputText;
			width: outputScroll.width - 4;
			/// Wrapped, not horizontally scrolled: the JSON snapshots the CAN
			/// transport records are wider than this side panel.
			wrapMode: Text.WordWrap;
			text: panel.text;
			color: "#333333";
			font.family: "monospace";
			font.pixelSize: 11;
		}
	}

	Text {
		id: diagStatusLabel;
		anchors.bottom: panel.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		wrapMode: Text.WordWrap;
		text: panel.status;
		color: "#444444";
		font.pixelSize: 12;
	}
}
