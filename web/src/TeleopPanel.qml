/// The teleop view — the web counterpart of qml/TeleopView.qml: arrow keys or
/// WASD drive the cart (a normalized −1..1 twist, streamed at ~20 Hz for as
/// long as the tab is open), Space forces zero, and the drive-arbiter mirror
/// (v, ω, the owning source, the stop organ) shows what the cart is actually
/// executing. The bench single-wheel mode drives exactly one wheel, the other
/// three parked.
///
/// Keys arrive as the page context's own keyDown/keyUp signals, so they work
/// with no focus chain — but never while the cursor sits in a text field, or
/// typing a value would drive the cart. A hidden tab parks the keys and stops
/// the stream, the way closing the desktop window stops it.
Item {
	id: panel;

	property var tr;
	property var send;
	property real linFrac: 1.0;
	property real rotFrac: 1.0;

	property real cartV: 0;
	property real cartOmega: 0;
	property string cartSource: "none";
	property bool cartStopped: false;
	property string operatorInput: "keyboard";

	property bool keyForward: false;
	property bool keyBackward: false;
	property bool keyLeft: false;
	property bool keyRight: false;
	property bool keyStop: false;
	property real cmdV: 0;
	property real cmdOmega: 0;

	property bool singleWheel: false;
	property string singleWheelName: "fl";

	property int rowLabelWidth: 130;
	property int pctWidth: 44;

	constructor: {
		var self = this
		this.connectOn(this._context, 'keyDown', function(key) { self.applyKey(key, true) })
		this.connectOn(this._context, 'keyUp', function(key) { self.applyKey(key, false) })
		/// A page that lost focus never sees the keyup: park the keys the way
		/// a dead-man switch would, or a held key stays latched on the cart.
		var win = this._context.window
		if (win)
			win.on('blur', function() { self.parkKeys() })
	}

	onCompleted: {
		wheelModel.assign([
			{ name: "fl" }, { name: "fr" }, { name: "rl" }, { name: "rr" },
		])
	}

	/// What the drive arbiter accepted, pushed through the bridge as
	/// {teleop = …}; only the keys the push carries are touched.
	function apply(t) {
		if (t.v !== undefined)
			this.cartV = t.v
		if (t.omega !== undefined)
			this.cartOmega = t.omega
		if (t.source !== undefined)
			this.cartSource = t.source
		if (t.stopped !== undefined)
			this.cartStopped = t.stopped === true
		if (t.operator !== undefined)
			this.operatorInput = t.operator
	}

	/// A hidden tab must not command the wheels: park the keys and send one
	/// zero twist, the way closing the desktop window stops the stream.
	onVisibleChanged: {
		if (!this.visible)
			this.parkKeys()
	}

	/// Bindings cannot call a method on an id-property value in this dialect
	/// (the compiler emits a one-time assignment), so every numeric field is
	/// refreshed here instead, on each property that feeds it.
	onCartVChanged: { this.updateNumbers() }
	onCartOmegaChanged: { this.updateNumbers() }
	onCmdVChanged: { this.updateNumbers() }
	onCmdOmegaChanged: { this.updateNumbers() }

	function updateNumbers() {
		cartVText.text = this.cartV.toFixed(3)
		cartWText.text = this.cartOmega.toFixed(3)
		cmdVText.text = this.cmdV.toFixed(3)
		cmdWText.text = this.cmdOmega.toFixed(3)
	}

	function parkKeys() {
		this.keyForward = false
		this.keyBackward = false
		this.keyLeft = false
		this.keyRight = false
		this.keyStop = false
		this.updateTwist()
	}

	function applyKey(key, down) {
		if (!this.visible)
			return
		var active = document.activeElement
		if (active && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA'))
			return
		var known = true
		if (key === 'W' || key === 'Up')
			this.keyForward = down
		else if (key === 'S' || key === 'Down')
			this.keyBackward = down
		else if (key === 'A' || key === 'Left')
			this.keyLeft = down
		else if (key === 'D' || key === 'Right')
			this.keyRight = down
		else if (key === 'Space')
			this.keyStop = down
		else
			known = false
		if (known)
			this.updateTwist()
	}

	/// The desktop contract: the current twist is re-sent at ~20 Hz for as
	/// long as the view lives, so a dropped link cannot leave a held key
	/// latched on the cart.
	function updateTwist() {
		var v = 0, omega = 0
		if (!this.keyStop) {
			if (this.keyForward) v += this.linFrac
			if (this.keyBackward) v -= this.linFrac
			if (this.keyLeft) omega += this.rotFrac
			if (this.keyRight) omega -= this.rotFrac
			v = Math.max(-1, Math.min(1, v))
			omega = Math.max(-1, Math.min(1, omega))
		}
		this.cmdV = v
		this.cmdOmega = this.singleWheel ? 0 : omega
		if (this.singleWheel)
			this.send({ action: "wheel", wheel: this.singleWheelName, v: v })
		else
			this.send({ action: "twist", v: v, omega: omega })
	}

	function setSingleWheel(on) {
		if (this.singleWheel === on)
			return
		this.singleWheel = on
		this.send({ action: "wheel", wheel: on ? this.singleWheelName : "", v: 0 })
	}

	function pickWheel(name) {
		if (this.singleWheelName === name)
			return
		this.singleWheelName = name
		if (this.singleWheel)
			this.send({ action: "wheel", wheel: name, v: 0 })
	}

	/// The percentage label's formatting: a method call on a parenthesised
	/// expression is not a valid binding initializer in this dialect (the
	/// compiler drops the id resolution inside it), so the arithmetic lives
	/// here and the binding passes the tracked property as the argument.
	function pct(v) {
		return (v * 100).toFixed(0) + "%"
	}

	Timer {
		id: cmdTimer;
		interval: 50;
		repeat: true;
		running: panel.visible;
		onTriggered: { panel.updateTwist() }
	}

	Text {
		id: title;
		anchors.top: panel.top;
		anchors.left: panel.left;
		anchors.topMargin: 8;
		anchors.leftMargin: 10;
		text: qsTr("tele_title");
		color: "#333333";
		font.pixelSize: 16;
		font.bold: true;
	}

	Text {
		id: hint;
		anchors.top: title.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		wrapMode: Text.WordWrap;
		text: qsTr("tele_hint");
		color: "#555555";
		font.pixelSize: 12;
	}

	Text {
		id: fractionTitle;
		anchors.top: hint.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 14;
		anchors.leftMargin: 10;
		text: qsTr("tele_speed_fraction");
		color: "#333333";
		font.pixelSize: 13;
		font.bold: true;
	}

	Row {
		id: linRow;
		anchors.top: fractionTitle.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			y: 7;
			text: qsTr("tele_linear");
			color: "#333333";
			font.pixelSize: 12;
		}

		Slider {
			width: linRow.width - panel.rowLabelWidth - panel.pctWidth - 36;
			min: 0;
			max: 1;
			step: 0.05;
			value: 1.0;
			onMoved: { panel.linFrac = this.value }
		}

		Text {
			width: panel.pctWidth;
			y: 7;
			text: panel.pct(panel.linFrac);
			color: "#333333";
			font.pixelSize: 12;
		}
	}

	Row {
		id: rotRow;
		anchors.top: linRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			y: 7;
			text: qsTr("tele_angular");
			color: "#333333";
			font.pixelSize: 12;
		}

		Slider {
			width: rotRow.width - panel.rowLabelWidth - panel.pctWidth - 36;
			min: 0;
			max: 1;
			step: 0.05;
			value: 1.0;
			onMoved: { panel.rotFrac = this.value }
		}

		Text {
			width: panel.pctWidth;
			y: 7;
			text: panel.pct(panel.rotFrac);
			color: "#333333";
			font.pixelSize: 12;
		}
	}

	Text {
		id: cartTitle;
		anchors.top: rotRow.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 14;
		anchors.leftMargin: 10;
		text: qsTr("tele_cart_group");
		color: "#333333";
		font.pixelSize: 13;
		font.bold: true;
	}

	Rectangle {
		id: stopBanner;
		anchors.top: cartTitle.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		anchors.rightMargin: 10;
		height: 30;
		radius: 4;
		visible: panel.cartStopped;
		color: "#fdecea";
		border.width: 1;
		border.color: "#c62828";

		Text {
			anchors.centerIn: parent;
			text: qsTr("tele_stop_banner");
			color: "#c62828";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Row {
		id: operatorRow;
		anchors.top: stopBanner.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_operator");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			text: qsTr("source_" + panel.operatorInput);
			color: "#1565c0";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Row {
		id: sourceRow;
		anchors.top: operatorRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_issued_by");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			text: qsTr("source_" + panel.cartSource);
			color: "#1565c0";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Row {
		id: cartVRow;
		anchors.top: sourceRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_linear_v");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			id: cartVText;
			text: "0.000";
			color: "#1565c0";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Row {
		id: cartWRow;
		anchors.top: cartVRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_angular_w");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			id: cartWText;
			text: "0.000";
			color: "#1565c0";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Text {
		id: windowTitle;
		anchors.top: cartWRow.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 14;
		anchors.leftMargin: 10;
		text: qsTr("tele_window_group");
		color: "#333333";
		font.pixelSize: 13;
		font.bold: true;
	}

	Row {
		id: cmdVRow;
		anchors.top: windowTitle.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_linear_v");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			id: cmdVText;
			text: "0.000";
			color: "#777777";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Row {
		id: cmdWRow;
		anchors.top: cmdVRow.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.leftMargin: 10;
		spacing: 8;

		Text {
			width: panel.rowLabelWidth;
			text: qsTr("tele_angular_w");
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			id: cmdWText;
			text: "0.000";
			color: "#777777";
			font.pixelSize: 12;
			font.bold: true;
		}
	}

	Text {
		id: benchTitle;
		anchors.top: cmdWRow.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 14;
		anchors.leftMargin: 10;
		text: qsTr("tele_bench_group");
		color: "#333333";
		font.pixelSize: 13;
		font.bold: true;
	}

	Text {
		id: benchHint;
		anchors.top: benchTitle.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 4;
		anchors.leftMargin: 10;
		wrapMode: Text.WordWrap;
		text: qsTr("tele_bench_hint");
		color: "#555555";
		font.pixelSize: 11;
	}

	Row {
		id: benchRow;
		anchors.top: benchHint.bottom;
		anchors.left: panel.left;
		anchors.right: panel.right;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 8;

		Item {
			id: singleCheck;
			width: 16;
			height: 16;

			Rectangle {
				anchors.fill: parent;
				radius: 3;
				color: panel.singleWheel ? "#2c7fb8" : "#f0f0f0";
				border.width: 1;
				border.color: panel.singleWheel ? "#174e75" : "#9aa0a6";
			}

			MouseArea {
				anchors.fill: parent;
				cursor: "pointer";
				onClicked: { panel.setSingleWheel(!panel.singleWheel) }
			}
		}

		Text {
			y: 1;
			text: qsTr("tele_single_wheel");
			color: "#333333";
			font.pixelSize: 12;
		}

		Repeater {
			model: ListModel { id: wheelModel; }
			delegate: Button {
				text: model.name;
				enabled: panel.singleWheel;
				color: panel.singleWheel && panel.singleWheelName === model.name ? "#2c7fb8" : "#f0f0f0";
				textColor: panel.singleWheel && panel.singleWheelName === model.name ? "#ffffff" : "#333333";
				onClicked: { panel.pickWheel(model.name) }
			}
		}
	}

	Text {
		id: controlsTitle;
		anchors.top: benchRow.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 14;
		anchors.leftMargin: 10;
		text: qsTr("tele_controls");
		color: "#333333";
		font.pixelSize: 13;
		font.bold: true;
	}

	Column {
		id: keyGrid;
		anchors.top: controlsTitle.bottom;
		anchors.left: panel.left;
		anchors.topMargin: 6;
		anchors.leftMargin: 10;
		spacing: 4;

		Row {
			spacing: 4;
			Item { width: 60; height: 40; }
			Rectangle {
				width: 60; height: 40;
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
			Item { width: 60; height: 40; }
		}

		Row {
			spacing: 4;
			Rectangle {
				width: 60; height: 40;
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
				width: 60; height: 40;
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
				width: 60; height: 40;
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
			spacing: 4;
			Item { width: 60; height: 40; }
			Rectangle {
				width: 60; height: 40;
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
			Item { width: 60; height: 40; }
		}
	}
}
