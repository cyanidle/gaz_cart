/// Browser entry — the web counterpart of gui.lua's window stack: one page
/// with a tab per desktop window — the tuner (with the diagnostics panel its
/// button opens beside it), the teleop view and the nav view. The page is a
/// dumb view: it opens one json websocket to the cart-side webgui.lua hub,
/// applies the model pushes the desktop QML windows would have got
/// ({tuner=…}, {diagwin=…}, {teleop=…}, {nav=…}) and sends back the very same
/// message shapes those windows send (each tab wrapped in its window's key).
/// Everything model-side (parameters, hover help, status lines, both
/// languages) arrives from Lua already localized; the chrome is translated
/// through the TrTable singleton, which pushes both languages into the page
/// context's l10n store, so switching context.language relabels every qsTr
/// binding at once — the same fan-out the Tr singleton gives the desktop
/// windows.
///
/// The websocket URL comes from ?ws=… when present (a page served from
/// elsewhere can point back at the cart), otherwise it is derived from the
/// page's own host with webgui.lua's default browser port. A dropped link is
/// retried every two seconds, and on every (re)connect the hub re-sends the
/// whole model, so a reload lands on the live state.
Item {
	id: root;
	anchors.fill: context;

	/// Which desktop window the page shows — the three gui.lua windows as
	/// tabs. The teleop stream and the keyboard grab live only while their
	/// tab is up (a hidden TeleopPanel parks its keys), exactly like a
	/// closed desktop window stops streaming.
	property string view: "tune";

	property var params: [];
	property string status: "";
	property string wheel: "";
	property var wheels: [];
	property real targetMax: 5.0;
	property real maxVoltage: 10.0;
	property real minVoltage: -10.0;
	property bool canReadBack: true;
	property var history: [];
	property bool diagOpen: false;
	property bool diagCounters: false;
	property bool diagLogActive: false;
	property string diagLogPath: "";
	property string diagText: "";
	property string diagStatus: "";

	TrTable { id: trTable; }

	WebSocketClient {
		id: ws;
		url: root.wsUrl();
		onMessage(data): { root.onData(data) }
	}

	Timer {
		id: reconnect;
		interval: 2000;
		repeat: true;
		running: true;
		onTriggered: { if (ws.state === ws.Closed) ws.connect() }
	}

	/// @param msg object one push out of the hub broadcast
	function onData(data) {
		var msg
		try { msg = JSON.parse(data) } catch (e) { return }
		if (msg.tuner !== undefined)
			this.applyTuner(msg.tuner)
		if (msg.diagwin !== undefined)
			this.applyDiag(msg.diagwin)
		if (msg.teleop !== undefined)
			teleopPanel.apply(msg.teleop)
		if (msg.nav !== undefined)
			navPanel.apply(msg.nav)
	}

	/// What a panel sends is what the desktop window sends — straight to the
	/// tuner's own dispatcher on the cart. Opening the diagnostics view is a
	/// local UI choice, so it takes effect on the page at once instead of
	/// waiting for the push that confirms it.
	function send(msg) {
		if (msg.open === "diag")
			this.diagOpen = true
		ws.send(JSON.stringify(msg))
	}

	/// The teleop and nav windows have no dispatcher of their own on the cart
	/// side — the bridge carries their messages through the control
	/// websocket — so each tab wraps what it sends in its window's key.
	function sendTeleop(msg) {
		ws.send(JSON.stringify({ teleop: msg }))
	}

	function sendNav(msg) {
		ws.send(JSON.stringify({ nav: msg }))
	}

	function wsUrl() {
		var search = this._context.location.search ? String(this._context.location.search) : ""
		var found = /[?&]ws=([^&]+)/.exec(search)
		if (found)
			return decodeURIComponent(found[1])
		var host = this._context.location.hostname || "127.0.0.1"
		return "ws://" + host + ":6082"
	}

	/// Apply one tuner model push; only the keys the push actually carries are
	/// touched, because the hub sends partial updates (a live {diag=…} sample
	/// is not the whole model).
	function applyTuner(t) {
		if (t.wheel !== undefined)
			this.wheel = t.wheel
		if (t.wheels !== undefined) {
			this.wheels = t.wheels
			var rows = []
			for (var i = 0; i < t.wheels.length; ++i)
				rows.push({ name: t.wheels[i] })
			wheelModel.assign(rows)
		}
		if (t.params !== undefined)
			this.params = t.params
		if (t.target_max_rad_s !== undefined)
			this.targetMax = t.target_max_rad_s
		if (t.max_voltage !== undefined)
			this.maxVoltage = t.max_voltage
		if (t.min_voltage !== undefined)
			this.minVoltage = t.min_voltage
		if (t.readback !== undefined)
			this.canReadBack = t.readback
		if (t.status !== undefined)
			this.status = t.status
		if (t.lang !== undefined)
			this._context.language = t.lang
		if (t.diag !== undefined) {
			var now = Date.now() / 1000
			var h = this.history
			h.push({ t: now, tgt: t.diag.tgt_rad_s, act: t.diag.act_rad_s })
			while (h.length > 0 && h[0].t < now - 21.0)
				h.shift()
			this.history = h.slice()
		}
	}

	/// Apply one diagnostics model push (arrives only after some page opened
	/// the view; the hub re-sends it to every reconnecting browser).
	function applyDiag(d) {
		if (d.counters !== undefined)
			this.diagCounters = d.counters
		if (d.log_active !== undefined)
			this.diagLogActive = d.log_active
		if (d.log_path !== undefined)
			this.diagLogPath = d.log_path
		if (d.text !== undefined)
			this.diagText = d.text
		if (d.status !== undefined)
			this.diagStatus = d.status
		if (d.lang !== undefined)
			this._context.language = d.lang
		if (d.raise !== undefined && d.raise > 0)
			this.diagOpen = true
	}

	onCompleted: { ws.connect() }

	Row {
		id: header;
		anchors.top: root.top;
		anchors.left: root.left;
		anchors.right: root.right;
		anchors.topMargin: 8;
		anchors.leftMargin: 10;
		spacing: 10;

		Text {
			id: title;
			y: 4;
			text: root.view === "teleop" ? qsTr("window_teleop") : (root.view === "nav" ? qsTr("window_nav") : qsTr("window_tune"));
			color: "#333333";
			font.pixelSize: 16;
			font.bold: true;
		}

		Button {
			text: qsTr("tab_tune");
			color: root.view === "tune" ? "#2c7fb8" : "#f0f0f0";
			textColor: root.view === "tune" ? "#ffffff" : "#333333";
			onClicked: { root.view = "tune" }
		}

		Button {
			text: qsTr("tab_teleop");
			color: root.view === "teleop" ? "#2c7fb8" : "#f0f0f0";
			textColor: root.view === "teleop" ? "#ffffff" : "#333333";
			onClicked: { root.view = "teleop" }
		}

		Button {
			text: qsTr("tab_nav");
			color: root.view === "nav" ? "#2c7fb8" : "#f0f0f0";
			textColor: root.view === "nav" ? "#ffffff" : "#333333";
			onClicked: { root.view = "nav" }
		}

		Text {
			id: sourceLabel;
			y: 7;
			visible: root.view === "tune";
			text: qsTr("tune_source_can", root.wheel);
			color: "#555555";
			font.pixelSize: 12;
		}

		Repeater {
			visible: root.view === "tune";
			model: ListModel { id: wheelModel; }
			delegate: Button {
				text: model.name;
				color: root.wheel === model.name ? "#2c7fb8" : "#f0f0f0";
				textColor: root.wheel === model.name ? "#ffffff" : "#333333";
				onClicked: { root.send({ wheel: model.name }) }
			}
		}

		Item { width: 12; height: 1; }

		Button {
			text: qsTr("lang_ru");
			color: context.language === "ru" ? "#2c7fb8" : "#f0f0f0";
			textColor: context.language === "ru" ? "#ffffff" : "#333333";
			onClicked: { root.setLang("ru") }
		}

		Button {
			text: qsTr("lang_en");
			color: context.language === "en" ? "#2c7fb8" : "#f0f0f0";
			textColor: context.language === "en" ? "#ffffff" : "#333333";
			onClicked: { root.setLang("en") }
		}

		Text {
			id: connLabel;
			y: 7;
			text: ws.state === ws.Closed ? qsTr("conn_closed") : (ws.state === ws.Open ? "" : qsTr("conn_connecting"));
			color: "#b94a48";
			font.pixelSize: 11;
		}
	}

	Item {
		id: body;
		anchors.top: header.bottom;
		anchors.left: root.left;
		anchors.right: root.right;
		anchors.bottom: root.bottom;
		anchors.topMargin: 8;

		Row {
			id: tunerRow;
			anchors.fill: parent;
			visible: root.view === "tune";

			TunerPanel {
				id: tuner;
				width: tunerRow.width - (root.diagOpen ? 408 : 0);
				height: tunerRow.height;
				tr: trTable;
				send: root.send;
				params: root.params;
				status: root.status;
				wheel: root.wheel;
				targetMax: root.targetMax;
				maxVoltage: root.maxVoltage;
				minVoltage: root.minVoltage;
				canReadBack: root.canReadBack;
				history: root.history;
			}

			DiagPanel {
				id: diag;
				visible: root.diagOpen;
				width: 400;
				height: tunerRow.height;
				send: root.send;
				counters: root.diagCounters;
				logActive: root.diagLogActive;
				logPath: root.diagLogPath;
				text: root.diagText;
				status: root.diagStatus;
			}
		}

		TeleopPanel {
			id: teleopPanel;
			anchors.fill: parent;
			visible: root.view === "teleop";
			tr: trTable;
			send: root.sendTeleop;
		}

		NavPanel {
			id: navPanel;
			anchors.fill: parent;
			visible: root.view === "nav";
			tr: trTable;
			send: root.sendNav;
		}
	}

	/// The language travels to the tuner (which re-labels the whole model and
	/// pushes it back) and is applied locally at once, so the chrome never
	/// waits for the round trip.
	function setLang(code) {
		this._context.language = code
		this.send({ lang: code })
	}
}
