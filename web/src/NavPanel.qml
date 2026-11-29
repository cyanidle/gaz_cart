/// The nav view — the web counterpart of qml/NavView.qml: the costmap canvas
/// with click-to-plan (a plain left click sets a target, a drag sets target +
/// heading), Shift+left-click repositions the robot, right click drops an
/// obstacle, middle drag pans, the wheel zooms around the cursor; the planner
/// telemetry (path, scan, pose, local target, cmd_vel, statuses) drawn over
/// it. The costmap buffer is the very same binary CostmapServer emits — the
/// bridge carries it as base64, this side decodes it back into a DataView, no
/// repacking anywhere, exactly like the desktop view.
///
/// Map files live on the operator's machine, so the page handles them itself:
/// the load button opens a file picker and streams the picked file to the
/// bridge as base64, the dump button asks for the image by name and saves
/// what comes back through a browser download. Status lines arrive already
/// localized from Lua.
///
/// Mouse events below the MouseArea level (right/middle button, press-drag)
/// ride a private EventBinder over the canvas element: the shared MouseArea
/// knows clicks, the wheel and any-button press, but not which button.
Item {
	id: panel;

	property var tr;
	property var send;
	property int gridW: 0;
	property int gridH: 0;
	property real gridRes: 0.02;
	property real gridOriginX: 0;
	property real gridOriginY: 0;
	property var cells: null;
	property var path: [];
	property var scan: [];
	/// object literals are not a valid binding initializer in this dialect —
	/// both are seeded in onCompleted, and every reader guards the gap.
	property var robot: null;
	property var target: null;
	property var localTarget: null;
	property var cmdVel: null;
	property bool discoveryEnabled: true;
	property string mapIoStatus: "";
	property bool mapIoActive: false;
	property string statusKey: "nav_status_none";
	property string pendingDumpFile: "";

	property int dragThresholdPx: 10;

	constructor: {
		var self = this
		/// skip: the first update runs in onCompleted below, when the `tr`
		/// property the labels read has been assigned (a constructor runs
		/// before the setup assignments).
		this.connectOnChanged(this._context, "language", function() { self.updateLabels() }, true)
	}

	onCompleted: {
		this.robot = { x: 0, y: 0, theta: 0 }
		this.cmdVel = { x: 0, y: 0, theta: 0 }
		this.updateView()
	}

	onCellsChanged: { this.updateView() }
	onRobotChanged: { this.updateView() }
	onPathChanged: { this.updateView() }
	onScanChanged: { this.updateView() }
	onLocalTargetChanged: { this.updateView() }
	onTargetChanged: { this.updateView() }

	/// One nav push, the shape the bridge forwards (binary fields already
	/// base64); only the keys the push carries are touched.
	function apply(n) {
		if (n.costmap_b64 !== undefined)
			this.decodeCostmap(n.costmap_b64)
		if (n.map_image_b64 !== undefined)
			this.saveMapImage(n.map_image_b64)
		if (n.path !== undefined) {
			this.path = n.path
			if (n.path.length === 0)
				this.localTarget = null
		}
		if (n.local_target !== undefined)
			this.localTarget = n.local_target
		if (n.scan !== undefined)
			this.scan = n.scan.points || []
		if (n.position !== undefined)
			this.robot = n.position
		if (n.status !== undefined) {
			var s = n.status
			if (s.reached === undefined)
				this.statusKey = "nav_status_none"
			else if (s.reached && s.rotated)
				this.statusKey = "nav_status_done"
			else if (s.reached)
				this.statusKey = "nav_status_rotating"
			else if (s.is_stuck)
				this.statusKey = "nav_status_stuck"
			else
				this.statusKey = "nav_status_driving"
		}
		if (n.cmd_vel !== undefined)
			this.cmdVel = n.cmd_vel
		if (n.discovery_enabled !== undefined)
			this.discoveryEnabled = n.discovery_enabled === true
		if (n.map_io_status !== undefined) {
			this.mapIoStatus = n.map_io_status
			/// the visible binding cannot call .length on the id-property
			/// value (its deps pin the build-time string), so the flag it
			/// tracks is maintained here
			this.mapIoActive = n.map_io_status.length > 0
		}
	}

	/// The grid header CostmapServer emits: "PMAG" magic, int32 w/h, float32
	/// resolution and origin, then one cost byte per cell.
	function decodeCostmap(b64) {
		var bin = atob(b64)
		if (bin.length < 24)
			return
		var raw = new Uint8Array(bin.length)
		for (var i = 0; i < bin.length; ++i)
			raw[i] = bin.charCodeAt(i)
		var dv = new DataView(raw.buffer)
		if (dv.getInt32(0, true) !== 0x47414D50) {
			log("nav: bad costmap magic")
			return
		}
		var w = dv.getInt32(4, true)
		var h = dv.getInt32(8, true)
		if (w <= 0 || h <= 0 || bin.length !== 24 + w * h) {
			log("nav: invalid costmap buffer size")
			return
		}
		this.gridW = w
		this.gridH = h
		this.gridRes = dv.getFloat32(12, true)
		this.gridOriginX = dv.getFloat32(16, true)
		this.gridOriginY = dv.getFloat32(20, true)
		this.cells = new Uint8Array(raw.buffer, 24, w * h)
	}

	function cancelTarget() {
		this.target = null
		this.send({ cancel: true })
	}

	function toggleDiscovery() {
		this.send({ discovery_enabled: !this.discoveryEnabled })
	}

	/// The desktop FileDialog reads the picked file on the operator's disk;
	/// the page reads it in the browser and hands the bytes to the bridge as
	/// base64 (readAsDataURL gives exactly that after the comma).
	function loadMap() {
		var input = document.createElement('input')
		input.type = 'file'
		input.accept = 'image/png,image/jpeg,image/bmp'
		var self = this
		input.onchange = function() {
			var file = input.files && input.files[0]
			if (!file)
				return
			var reader = new FileReader()
			reader.onload = function() {
				var url = String(reader.result)
				var comma = url.indexOf(',')
				self.send({ load_map_b64: url.substring(comma + 1), map_file: file.name })
			}
			reader.readAsDataURL(file)
		}
		input.click()
	}

	function dumpMap() {
		var name = dumpName.text
		if (!name || !name.length)
			return
		this.pendingDumpFile = name
		this.send({ dump_map_file: name })
	}

	/// The image the cart dumped arrives as base64; the page saves it the
	/// browser way — a data: URL download under the name the operator typed.
	function saveMapImage(b64) {
		if (!this.pendingDumpFile || !this.pendingDumpFile.length)
			return
		var link = document.createElement('a')
		link.href = 'data:image/png;base64,' + b64
		link.download = this.pendingDumpFile
		this.pendingDumpFile = ""
		var body = document.body
		if (body) {
			body.appendChild(link)
			link.click()
			body.removeChild(link)
		}
	}

	function onMouseDown(event) {
		if (event.button === 1)
			$core.callMethod(event, 'preventDefault')
		this._press = { x: event.offsetX, y: event.offsetY, button: event.button, shift: event.shiftKey }
		this._drag = event.button === 1 ? { x: event.offsetX, y: event.offsetY } : null
	}

	function onMouseMove(event) {
		if (!this._press)
			return
		if (this._press.button === 1) {
			canvas.panX += event.offsetX - this._drag.x
			canvas.panY += event.offsetY - this._drag.y
			this._drag = { x: event.offsetX, y: event.offsetY }
			this.updateView()
			return
		}
		this._drag = { x: event.offsetX, y: event.offsetY }
		this.updateView()
	}

	function onMouseUp(event) {
		var press = this._press
		this._press = null
		this._drag = null
		if (!press || this.gridW <= 0)
			return
		if (press.button === 1)
			return
		var mx = canvas.toMetersX(press.x)
		var my = canvas.toMetersY(press.y)
		if (press.button === 2) {
			this.send({ obstacle: { x: mx, y: my } })
			return
		}
		var dx = event.offsetX - press.x
		var dy = event.offsetY - press.y
		var dragged = Math.sqrt(dx * dx + dy * dy) >= this.dragThresholdPx
		if (!dragged && press.shift) {
			this.target = null
			this.robot = { x: mx, y: my, theta: this.robot.theta }
			this.send({ reposition: this.robot })
		} else {
			var theta = dragged ? Math.atan2(-dy, dx) : this.robot.theta
			this.target = { x: mx, y: my, theta: theta }
			this.send({ target: this.target })
		}
		this.updateView()
	}

	/// Zoom around the cursor: the world point under it stays put.
	function onWheel(notches, sx, sy) {
		if (this.gridW <= 0)
			return
		var worldX = canvas.toMetersX(sx)
		var worldY = canvas.toMetersY(sy)
		var zoom = canvas.zoom * Math.pow(1.2, notches)
		canvas.zoom = Math.max(0.2, Math.min(20, zoom))
		canvas.panX += sx - canvas.toScreenX(worldX)
		canvas.panY += sy - canvas.toScreenY(worldY)
		this.updateView()
	}

	/// One nav push touches several properties at once; the named
	/// delayedAction dedup coalesces them into a single rAF repaint.
	function updateView() {
		this._context.delayedAction('updateView', this, function() {
			canvas.redraw()
			this.updateLabels()
		}, 0)
	}

	/// Multi-placeholder lines cannot ride qsTr (it replaces only the first
	/// %N), so they are rebuilt here — on every view update and on a language
	/// throw, the same explicit rebuild the tuner's chart legend uses.
	/// The path/scan counts ride here too, not in bindings: the deps the
	/// compiler derives from `panel.path.length` pin the array instance, so
	/// replacing the array (what every nav push does) would never re-run
	/// them.
	function updateLabels() {
		if (!this.tr || !this.robot || !this.cmdVel)
			return
		costmapLabel.text = this.tr.tf("nav_costmap", [this.gridW, this.gridH, this.gridRes.toFixed(3)])
		originLabel.text = this.tr.tf("nav_origin", [this.gridOriginX.toFixed(2), this.gridOriginY.toFixed(2)])
		robotLabel.text = this.tr.tf("nav_robot", [this.robot.x.toFixed(2), this.robot.y.toFixed(2), this.robot.theta.toFixed(2)])
		cmdVelLabel.text = this.tr.tf("nav_cmd_vel", [this.cmdVel.x.toFixed(2), this.cmdVel.y.toFixed(2), this.cmdVel.theta.toFixed(2)])
		pathLabel.text = this.tr.tf("nav_path_points", [this.path.length])
		scanLabel.text = this.tr.tf("nav_scan_hits", [this.scan.length])
	}

	Canvas {
		id: canvas;
		anchors.top: panel.top;
		anchors.left: panel.left;
		anchors.bottom: panel.bottom;
		anchors.right: sidebar.left;
		anchors.topMargin: 8;
		anchors.leftMargin: 10;
		anchors.bottomMargin: 8;
		anchors.rightMargin: 8;

		property real zoom: 1.0;
		property real panX: 0;
		property real panY: 0;
		property real baseCellPx: panel.gridW > 0 ? Math.min(canvas.width / panel.gridW, canvas.height / panel.gridH) : 1;
		property real cellPx: canvas.baseCellPx * canvas.zoom;
		property real mapOffsetX: (canvas.width - panel.gridW * canvas.cellPx) / 2 + canvas.panX;
		property real mapOffsetY: (canvas.height - panel.gridH * canvas.cellPx) / 2 + canvas.panY;

		onWidthChanged: { this.redraw() }
		onHeightChanged: { this.redraw() }
		onZoomChanged: { this.redraw() }

		onCompleted: {
			var binder = new $core.EventBinder(this.element)
			binder.on('mousedown', function(event) { panel.onMouseDown(event) })
			binder.on('mousemove', function(event) { panel.onMouseMove(event) })
			binder.on('mouseup', function(event) { panel.onMouseUp(event) })
			binder.on('contextmenu', function(event) { $core.callMethod(event, 'preventDefault') })
			binder.on('mousewheel', function(event) { panel.onWheel(event.wheelDelta / 120, event.offsetX, event.offsetY) })
			binder.enable(true)
			this.style('cursor', 'crosshair')
		}

		function resetView() {
			this.zoom = 1
			this.panX = 0
			this.panY = 0
			this.redraw()
		}

		function toScreenX(mx) {
			return canvas.mapOffsetX + (mx - panel.gridOriginX) / panel.gridRes * canvas.cellPx
		}

		function toScreenY(my) {
			return canvas.mapOffsetY + panel.gridH * canvas.cellPx
				- (my - panel.gridOriginY) / panel.gridRes * canvas.cellPx
		}

		function toMetersX(sx) {
			return panel.gridOriginX + (sx - canvas.mapOffsetX) / canvas.cellPx * panel.gridRes
		}

		function toMetersY(sy) {
			return panel.gridOriginY
				+ (canvas.mapOffsetY + panel.gridH * canvas.cellPx - sy) / canvas.cellPx * panel.gridRes
		}

		/// Heading tick/arrow at a screen point; theta is world-frame (y up),
		/// the screen y grows down, hence the minus on sin.
		function drawHeading(ctx, sx, sy, theta, len, width, color, arrowhead) {
			var ex = sx + len * Math.cos(theta)
			var ey = sy - len * Math.sin(theta)
			ctx.strokeStyle = color
			ctx.lineWidth = width
			ctx.beginPath()
			ctx.moveTo(sx, sy)
			ctx.lineTo(ex, ey)
			if (arrowhead) {
				var hl = Math.max(4, len * 0.35)
				var a1 = theta + Math.PI * 0.8
				var a2 = theta - Math.PI * 0.8
				ctx.moveTo(ex, ey)
				ctx.lineTo(ex + hl * Math.cos(a1), ey - hl * Math.sin(a1))
				ctx.moveTo(ex, ey)
				ctx.lineTo(ex + hl * Math.cos(a2), ey - hl * Math.sin(a2))
			}
			ctx.stroke()
		}

		function costColor(cost) {
			if (cost === 255)
				return "#25282b"
			if (cost >= 100)
				return "#e06c75"
			var alpha = 0.25 + 0.6 * cost / 100
			return "rgba(230," + Math.round(191.25 - 127.5 * cost / 100) + ",51," + alpha.toFixed(3) + ")"
		}

		function redraw() {
			var ctx = this.getContext("2d")
			if (!ctx || this.width <= 0 || this.height <= 0)
				return
			ctx.clearRect(0, 0, this.width, this.height)
			if (!panel.cells || panel.gridW <= 0 || !panel.robot)
				return

			var w = panel.gridW, h = panel.gridH, px = this.cellPx

			ctx.fillStyle = '#404449'
			ctx.fillRect(this.mapOffsetX, this.mapOffsetY, w * px, h * px)

			/// cells: cost 0 transparent, 1..99 yellow→red, 100+ solid red,
			/// 255 unknown
			for (var y = 0; y < h; ++y) {
				var sy = this.mapOffsetY + (h - 1 - y) * px
				var row = y * w
				for (var x = 0; x < w; ++x) {
					var cost = panel.cells[row + x]
					if (!cost)
						continue
					ctx.fillStyle = this.costColor(cost)
					ctx.fillRect(this.mapOffsetX + x * px, sy, px + 0.5, px + 0.5)
				}
			}

			/// lidar scan: raw world-frame hit points
			if (panel.scan.length) {
				ctx.fillStyle = "#2b90d9"
				for (var si = 0; si < panel.scan.length; ++si) {
					var sp = panel.scan[si]
					ctx.beginPath()
					ctx.arc(this.toScreenX(sp.x), this.toScreenY(sp.y), 1.5, 0, 2 * Math.PI)
					ctx.fill()
				}
			}

			/// global path + a small heading tick on every point
			if (panel.path.length > 1) {
				ctx.strokeStyle = "#61afef"
				ctx.lineWidth = 2
				ctx.beginPath()
				ctx.moveTo(this.toScreenX(panel.path[0].x), this.toScreenY(panel.path[0].y))
				for (var i = 1; i < panel.path.length; ++i)
					ctx.lineTo(this.toScreenX(panel.path[i].x), this.toScreenY(panel.path[i].y))
				ctx.stroke()
				for (i = 0; i < panel.path.length; ++i) {
					var p = panel.path[i]
					this.drawHeading(ctx, this.toScreenX(p.x), this.toScreenY(p.y),
						p.theta || 0, 7, 1, "#1a6daa", false)
				}
			}

			/// the local planner's chosen lookahead point
			if (panel.localTarget) {
				var lx = this.toScreenX(panel.localTarget.x)
				var ly = this.toScreenY(panel.localTarget.y)
				var bx = this.toScreenX(panel.robot.x)
				var by = this.toScreenY(panel.robot.y)
				var ang = Math.atan2(ly - by, lx - bx)
				var hl = 9
				ctx.strokeStyle = "#d19a66"
				ctx.lineWidth = 3
				ctx.beginPath()
				ctx.moveTo(bx, by)
				ctx.lineTo(lx, ly)
				ctx.moveTo(lx, ly)
				ctx.lineTo(lx + hl * Math.cos(ang + Math.PI * 0.8), ly + hl * Math.sin(ang + Math.PI * 0.8))
				ctx.moveTo(lx, ly)
				ctx.lineTo(lx + hl * Math.cos(ang - Math.PI * 0.8), ly + hl * Math.sin(ang - Math.PI * 0.8))
				ctx.stroke()
				ctx.fillStyle = "#d19a66"
				ctx.beginPath()
				ctx.arc(lx, ly, 4, 0, 2 * Math.PI)
				ctx.fill()
			}

			/// target: cross + commanded heading
			if (panel.target) {
				var tx = this.toScreenX(panel.target.x), ty = this.toScreenY(panel.target.y)
				ctx.strokeStyle = '#3d8025'
				ctx.lineWidth = 2
				ctx.beginPath()
				ctx.moveTo(tx - 7, ty); ctx.lineTo(tx + 7, ty)
				ctx.moveTo(tx, ty - 7); ctx.lineTo(tx, ty + 7)
				ctx.stroke()
				if (panel.target.theta !== undefined)
					this.drawHeading(ctx, tx, ty, panel.target.theta, 16, 2, "#3d8025", true)
			}

			/// drag preview: arrow from the press point along the drag
			if (panel._press && panel._drag && panel._press.button === 0) {
				var sx0 = panel._press.x, sy0 = panel._press.y
				var dang = Math.atan2(-(panel._drag.y - sy0), panel._drag.x - sx0)
				var dlen = Math.sqrt((panel._drag.x - sx0) * (panel._drag.x - sx0)
					+ (panel._drag.y - sy0) * (panel._drag.y - sy0))
				this.drawHeading(ctx, sx0, sy0, dang, Math.max(dlen, 10), 2,
					dlen >= panel.dragThresholdPx ? "#3d8025" : "#5c6370", true)
			}

			/// robot: circle + heading
			var rx = this.toScreenX(panel.robot.x), ry = this.toScreenY(panel.robot.y)
			ctx.fillStyle = "#c678dd"
			ctx.beginPath()
			ctx.arc(rx, ry, 6, 0, 2 * Math.PI)
			ctx.fill()
			this.drawHeading(ctx, rx, ry, panel.robot.theta, 12, 2, "#333333", false)
		}
	}

	Column {
		id: sidebar;
		width: 200;
		anchors.top: panel.top;
		anchors.bottom: panel.bottom;
		anchors.right: panel.right;
		anchors.topMargin: 8;
		anchors.rightMargin: 10;
		spacing: 6;

		Text {
			id: costmapLabel;
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
			text: "";
		}

		Text {
			id: originLabel;
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
			text: "";
		}

		Text {
			id: robotLabel;
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
			text: "";
		}

		Text {
			id: pathLabel;
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
		}

		Text {
			id: scanLabel;
			width: sidebar.width;
			color: "#2b90d9";
			font.pixelSize: 12;
		}

		Text {
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
			text: qsTr(panel.statusKey);
		}

		Text {
			id: cmdVelLabel;
			width: sidebar.width;
			color: "#333333";
			font.pixelSize: 12;
			text: "";
		}

		Button {
			text: qsTr("nav_cancel");
			onClicked: { panel.cancelTarget() }
		}

		Row {
			spacing: 6;

			Item {
				id: discoveryCheck;
				width: 16;
				height: 16;

				Rectangle {
					anchors.fill: parent;
					radius: 3;
					color: panel.discoveryEnabled ? "#2c7fb8" : "#f0f0f0";
					border.width: 1;
					border.color: panel.discoveryEnabled ? "#174e75" : "#9aa0a6";
				}

				MouseArea {
					anchors.fill: parent;
					cursor: "pointer";
					onClicked: { panel.toggleDiscovery() }
				}
			}

			Text {
				y: 1;
				text: qsTr("nav_discovery");
				color: "#333333";
				font.pixelSize: 12;
			}
		}

		Row {
			spacing: 6;

			Text {
				width: 34;
				y: 5;
				text: qsTr("nav_dump_file");
				color: "#333333";
				font.pixelSize: 12;
			}

			TextInput {
				id: dumpName;
				width: sidebar.width - 40;
				height: 22;
				text: "map.png";
				backgroundColor: "#ffffff";
				color: "#222222";
				border: Border { width: 1; color: "#c8ccd0"; };
			}
		}

		Button {
			text: qsTr("nav_load_map");
			onClicked: { panel.loadMap() }
		}

		Button {
			text: qsTr("nav_dump_map");
			onClicked: { panel.dumpMap() }
		}

		Button {
			text: qsTr("nav_reset_view");
			onClicked: { canvas.resetView() }
		}

		Text {
			width: sidebar.width;
			wrapMode: Text.WordWrap;
			visible: panel.mapIoActive;
			text: panel.mapIoStatus;
			color: "#555555";
			font.pixelSize: 11;
		}

		Text {
			width: sidebar.width;
			wrapMode: Text.WordWrap;
			text: qsTr("nav_help");
			color: "#555555";
			font.pixelSize: 11;
		}
	}
}
