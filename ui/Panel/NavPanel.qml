import QtQuick;
import QtQuick.Dialogs;
import "../Widget";

/// Costmap visualisation + manual positioning + click-to-plan, shared between
/// the desktop navigation window and the browser page.
///
/// The costmap arrives as the planner's raw buffer (magic, w, h, resolution,
/// origin, one cost byte per cell — see nav_common.hpp) and is reinterpreted
/// here, so nothing repacks it.
///
/// A plain left click sets a planner target while keeping the robot heading;
/// Shift+left-click repositions the robot. A left press-drag-release sets a
/// target at the press point facing along the drag. Right click drops an
/// obstacle. The middle button pans, the wheel zooms. Small ticks show the path
/// headings, the orange arrow is the next local target.
Item {
    id: panel;

    property var tr;
    property var send;

    /// The planner's published state (one property per message key, exactly the
    /// names the cart's nav node uses).
    property var costmap;
    property var path: [];
    property var scan: [];
    property var localTarget;
    property var position;
    property var status;
    property var cmdVel;
    property bool discoveryEnabled: true;
    property string mapIoStatus: "";
    /// The robot pose, kept here because a reposition updates it at once.
    property var robot;
    property var target;
    property var colorCache;
    property int pageMargin: 8;

    Component.onCompleted: {
        if (!panel.robot) panel.robot = { x: 0, y: 0, theta: 0 };
        if (!panel.path) panel.path = [];
        if (!panel.scan) panel.scan = [];
        panel.colorCache = [];
    }

    /// A cost byte's fill, memoised: a room-scale grid is tens of thousands of
    /// cells and the table has 256 entries.
    function cellColor(cost) {
        var cached = panel.colorCache[cost];
        if (cached !== undefined) return cached;
        var color = cost === 255 ? "#25282b"
            : cost >= 100 ? "#e06c75"
            : Qt.rgba(0.9, 0.75 - 0.5 * cost / 100, 0.2, 0.25 + 0.6 * cost / 100);
        panel.colorCache[cost] = color;
        return color;
    }

    property int gridW: 0;
    property int gridH: 0;
    property real gridRes: 0.02;
    property real gridOriginX: 0;
    property real gridOriginY: 0;
    property var cells;

    onCostmapChanged: {
        if (!panel.costmap) return;
        var dv = new DataView(panel.costmap);
        if (dv.getInt32(0, true) !== 0x47414D50) {
            console.warn("costmap: bad magic");
            return;
        }
        panel.gridW = dv.getInt32(4, true);
        panel.gridH = dv.getInt32(8, true);
        panel.gridRes = dv.getFloat32(12, true);
        var cellCount = panel.gridW * panel.gridH;
        if (dv.byteLength !== 24 + cellCount) {
            console.warn("costmap: invalid buffer size");
            return;
        }
        panel.gridOriginX = dv.getFloat32(16, true);
        panel.gridOriginY = dv.getFloat32(20, true);
        panel.cells = new Uint8Array(panel.costmap, 24, cellCount);
        map.requestPaint();
    }
    onPathChanged: {
        if (panel.path && panel.path.length === 0) panel.localTarget = null;
        map.requestPaint();
    }
    onLocalTargetChanged: { map.requestPaint() }
    onScanChanged: { map.requestPaint() }
    onPositionChanged: {
        if (panel.position && panel.position.x !== undefined) panel.robot = panel.position;
        map.requestPaint();
    }
    onTargetChanged: { map.requestPaint() }

    Canvas {
        id: map;
        objectName: "map";
        anchors.left: panel.left;
        anchors.top: panel.top;
        anchors.bottom: panel.bottom;
        anchors.right: sidebar.left;
        anchors.topMargin: panel.pageMargin;
        anchors.leftMargin: panel.pageMargin;
        anchors.bottomMargin: panel.pageMargin;
        anchors.rightMargin: 8;

        property real zoom: 1.0;
        property real panX: 0;
        property real panY: 0;
        property real baseCellPx: panel.gridW > 0
            ? Math.min(width / panel.gridW, height / panel.gridH) : 1;
        property real cellPx: baseCellPx * zoom;
        property real mapOffsetX: (width - panel.gridW * cellPx) / 2 + panX;
        property real mapOffsetY: (height - panel.gridH * cellPx) / 2 + panY;

        function resetView() {
            zoom = 1;
            panX = 0;
            panY = 0;
            requestPaint();
        }

        function toScreenX(mx) {
            return map.mapOffsetX + (mx - panel.gridOriginX) / panel.gridRes * map.cellPx;
        }
        function toScreenY(my) {
            return map.mapOffsetY + panel.gridH * map.cellPx
                - (my - panel.gridOriginY) / panel.gridRes * map.cellPx;
        }
        function toMetersX(sx) {
            return panel.gridOriginX + (sx - map.mapOffsetX) / map.cellPx * panel.gridRes;
        }
        function toMetersY(sy) {
            return panel.gridOriginY
                + (map.mapOffsetY + panel.gridH * map.cellPx - sy) / map.cellPx * panel.gridRes;
        }

        function drawHeading(ctx, sx, sy, theta, len, width, color, arrowhead) {
            var ex = sx + len * Math.cos(theta);
            var ey = sy - len * Math.sin(theta);
            ctx.strokeStyle = color;
            ctx.lineWidth = width;
            ctx.beginPath();
            ctx.moveTo(sx, sy);
            ctx.lineTo(ex, ey);
            if (arrowhead) {
                var hl = Math.max(4, len * 0.35);
                var a1 = theta + Math.PI * 0.8;
                var a2 = theta - Math.PI * 0.8;
                ctx.moveTo(ex, ey);
                ctx.lineTo(ex + hl * Math.cos(a1), ey - hl * Math.sin(a1));
                ctx.moveTo(ex, ey);
                ctx.lineTo(ex + hl * Math.cos(a2), ey - hl * Math.sin(a2));
            }
            ctx.stroke();
        }

        onPaint: {
            var ctx = map.getContext("2d");
            ctx.reset();
            if (!panel.cells || panel.gridW <= 0 || !panel.robot) return;

            var w = panel.gridW;
            var h = panel.gridH;
            var px = map.cellPx;

            ctx.fillStyle = "#404449";
            ctx.fillRect(map.mapOffsetX, map.mapOffsetY, w * px, h * px);

            for (var y = 0; y < h; ++y) {
                var sy = map.mapOffsetY + (h - 1 - y) * px;
                var row = y * w;
                var x = 0;
                // one rect per run of equal cost: a clean map is mostly free
                // cells and long walls, so this is a handful of fills per row
                // instead of one per cell
                while (x < w) {
                    var cost = panel.cells[row + x];
                    if (!cost) { ++x; continue; }
                    var start = x;
                    while (x < w && panel.cells[row + x] === cost) ++x;
                    ctx.fillStyle = panel.cellColor(cost);
                    ctx.fillRect(map.mapOffsetX + start * px, sy, (x - start) * px + 0.5, px + 0.5);
                }
            }

            if (panel.scan && panel.scan.length) {
                ctx.fillStyle = "#2b90d9";
                for (var si = 0; si < panel.scan.length; ++si) {
                    var sp = panel.scan[si];
                    ctx.beginPath();
                    ctx.arc(map.toScreenX(sp.x), map.toScreenY(sp.y), 1.5, 0, 2 * Math.PI);
                    ctx.fill();
                }
            }

            if (panel.path && panel.path.length > 1) {
                ctx.strokeStyle = "#61afef";
                ctx.lineWidth = 2;
                ctx.beginPath();
                ctx.moveTo(map.toScreenX(panel.path[0].x), map.toScreenY(panel.path[0].y));
                for (var i = 1; i < panel.path.length; ++i)
                    ctx.lineTo(map.toScreenX(panel.path[i].x), map.toScreenY(panel.path[i].y));
                ctx.stroke();
                for (i = 0; i < panel.path.length; ++i) {
                    var p = panel.path[i];
                    map.drawHeading(ctx, map.toScreenX(p.x), map.toScreenY(p.y),
                        p.theta ? p.theta : 0, 7, 1, "#1a6daa", false);
                }
            }

            if (panel.localTarget) {
                var lx = map.toScreenX(panel.localTarget.x);
                var ly = map.toScreenY(panel.localTarget.y);
                var bx = map.toScreenX(panel.robot.x);
                var by = map.toScreenY(panel.robot.y);
                var ang = Math.atan2(ly - by, lx - bx);
                var hl = 9;
                ctx.strokeStyle = "#d19a66";
                ctx.lineWidth = 3;
                ctx.beginPath();
                ctx.moveTo(bx, by);
                ctx.lineTo(lx, ly);
                ctx.moveTo(lx, ly);
                ctx.lineTo(lx + hl * Math.cos(ang + Math.PI * 0.8),
                    ly + hl * Math.sin(ang + Math.PI * 0.8));
                ctx.moveTo(lx, ly);
                ctx.lineTo(lx + hl * Math.cos(ang - Math.PI * 0.8),
                    ly + hl * Math.sin(ang - Math.PI * 0.8));
                ctx.stroke();
                ctx.fillStyle = "#d19a66";
                ctx.beginPath();
                ctx.arc(lx, ly, 4, 0, 2 * Math.PI);
                ctx.fill();
            }

            if (panel.target) {
                var tx = map.toScreenX(panel.target.x);
                var ty = map.toScreenY(panel.target.y);
                ctx.strokeStyle = "#3d8025";
                ctx.lineWidth = 2;
                ctx.beginPath();
                ctx.moveTo(tx - 7, ty);
                ctx.lineTo(tx + 7, ty);
                ctx.moveTo(tx, ty - 7);
                ctx.lineTo(tx, ty + 7);
                ctx.stroke();
                if (panel.target.theta !== undefined)
                    map.drawHeading(ctx, tx, ty, panel.target.theta, 16, 2, "#3d8025", true);
            }

            if (mapMouse.pressPos && mapMouse.dragPos
                    && mapMouse.pressPos.button === Qt.LeftButton) {
                var sx0 = mapMouse.pressPos.x;
                var sy0 = mapMouse.pressPos.y;
                var dang = Math.atan2(-(mapMouse.dragPos.y - sy0), mapMouse.dragPos.x - sx0);
                var dlen = Math.hypot(mapMouse.dragPos.x - sx0, mapMouse.dragPos.y - sy0);
                map.drawHeading(ctx, sx0, sy0, dang, Math.max(dlen, 10), 2,
                    dlen >= mapMouse.dragThresholdPx ? "#3d8025" : "#5c6370", true);
            }

            var rx = map.toScreenX(panel.robot.x);
            var ry = map.toScreenY(panel.robot.y);
            ctx.fillStyle = "#c678dd";
            ctx.beginPath();
            ctx.arc(rx, ry, 6, 0, 2 * Math.PI);
            ctx.fill();
            map.drawHeading(ctx, rx, ry, panel.robot.theta, 12, 2, "#333333", false);
        }

        MouseArea {
            id: mapMouse;
            anchors.fill: parent;
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton;
            cursorShape: (pressedButtons & Qt.MiddleButton) !== 0
                ? Qt.ClosedHandCursor : Qt.ArrowCursor;

            property real dragThresholdPx: 10;
            property var pressPos;
            property var dragPos;

            onPressed: function (mouse) {
                mapMouse.pressPos = {
                    x: mouse.x, y: mouse.y, button: mouse.button, modifiers: mouse.modifiers
                };
                mapMouse.dragPos = mouse.button === Qt.MiddleButton
                    ? { x: mouse.x, y: mouse.y } : undefined;
            }
            onPositionChanged: function (mouse) {
                if (!mapMouse.pressPos) return;
                if (mapMouse.pressPos.button === Qt.MiddleButton) {
                    map.panX += mouse.x - mapMouse.dragPos.x;
                    map.panY += mouse.y - mapMouse.dragPos.y;
                    mapMouse.dragPos = { x: mouse.x, y: mouse.y };
                    map.requestPaint();
                    return;
                }
                mapMouse.dragPos = { x: mouse.x, y: mouse.y };
                map.requestPaint();
            }
            onWheel: function (wheel) {
                if (panel.gridW <= 0) return;
                var worldX = map.toMetersX(wheel.x);
                var worldY = map.toMetersY(wheel.y);
                var factor = Math.pow(1.0015, wheel.angleDelta.y);
                map.zoom = Math.max(0.2, Math.min(20, map.zoom * factor));
                map.panX += wheel.x - map.toScreenX(worldX);
                map.panY += wheel.y - map.toScreenY(worldY);
                map.requestPaint();
                wheel.accepted = true;
            }
            onReleased: function (mouse) {
                var press = mapMouse.pressPos;
                mapMouse.pressPos = undefined;
                mapMouse.dragPos = undefined;
                if (!press || panel.gridW <= 0) return;
                if (press.button === Qt.MiddleButton) return;
                var mx = map.toMetersX(press.x);
                var my = map.toMetersY(press.y);
                if (press.button === Qt.RightButton) {
                    panel.send({ obstacle: { x: mx, y: my } });
                } else {
                    var dx = mouse.x - press.x;
                    var dy = mouse.y - press.y;
                    var dragged = Math.hypot(dx, dy) >= mapMouse.dragThresholdPx;
                    var reposition = !dragged
                        && (press.modifiers & Qt.ShiftModifier) !== 0;
                    if (reposition) {
                        panel.target = undefined;
                        panel.robot = { x: mx, y: my, theta: panel.robot.theta };
                        panel.send({ reposition: panel.robot });
                    } else {
                        var theta = dragged
                            ? Math.atan2(-dy, dx)
                            : panel.robot.theta;
                        panel.target = { x: mx, y: my, theta: theta };
                        panel.send({ target: panel.target });
                    }
                }
                map.requestPaint();
            }
            onCanceled: {
                mapMouse.pressPos = undefined;
                mapMouse.dragPos = undefined;
                map.requestPaint();
            }
        }
    }

    Column {
        id: sidebar;
        objectName: "navSidebar";
        width: 200;
        anchors.right: panel.right;
        anchors.top: panel.top;
        anchors.bottom: panel.bottom;
        anchors.topMargin: panel.pageMargin;
        anchors.rightMargin: panel.pageMargin;
        anchors.bottomMargin: panel.pageMargin;
        spacing: 6;

        Text {
            objectName: "costmapLabel";
            width: sidebar.width;
            height: 18;
            color: "#333333";
            font.pixelSize: 12;
            text: panel.tr.tf("nav_costmap", [panel.gridW, panel.gridH, panel.gridRes.toFixed(3)]);
        }
        Text {
            objectName: "originLabel";
            width: sidebar.width;
            height: 18;
            color: "#333333";
            font.pixelSize: 12;
            text: panel.tr.tf("nav_origin", [panel.gridOriginX.toFixed(2), panel.gridOriginY.toFixed(2)]);
        }
        Text {
            objectName: "robotLabel";
            width: sidebar.width;
            height: 18;
            color: "#333333";
            font.pixelSize: 12;
            text: panel.robot
                ? panel.tr.tf("nav_robot", [panel.robot.x.toFixed(2),
                    panel.robot.y.toFixed(2), panel.robot.theta.toFixed(2)])
                : "";
        }
        Text {
            objectName: "pathLabel";
            width: sidebar.width;
            height: 18;
            color: "#333333";
            font.pixelSize: 12;
            text: panel.tr.tf("nav_path_points", panel.path ? panel.path.length : 0);
        }
        Text {
            objectName: "scanLabel";
            width: sidebar.width;
            height: 18;
            color: "#2b90d9";
            font.pixelSize: 12;
            text: panel.tr.tf("nav_scan_hits", panel.scan ? panel.scan.length : 0);
        }
        Text {
            objectName: "statusLabel";
            width: sidebar.width;
            height: 36;
            color: "#333333";
            font.pixelSize: 12;
            wrapMode: Text.WordWrap;
            text: {
                var s = panel.status;
                if (!s || s.reached === undefined) return panel.tr.t("nav_status_none");
                if (s.reached && s.rotated) return panel.tr.t("nav_status_done");
                if (s.reached) return panel.tr.t("nav_status_rotating");
                if (s.is_stuck) return panel.tr.t("nav_status_stuck");
                return panel.tr.t("nav_status_driving");
            }
        }
        Text {
            objectName: "cmdVelLabel";
            width: sidebar.width;
            height: 32;
            color: "#333333";
            font.pixelSize: 12;
            wrapMode: Text.WordWrap;
            text: panel.cmdVel
                ? panel.tr.tf("nav_cmd_vel", [panel.cmdVel.x.toFixed(2), panel.cmdVel.y.toFixed(2),
                    panel.cmdVel.theta.toFixed(2)])
                : "";
        }

        Button {
            objectName: "cancelBtn";
            width: sidebar.width;
            text: panel.tr.t("nav_cancel");
            onClicked: {
                panel.target = undefined;
                panel.send({ cancel: true });
                map.requestPaint();
            }
        }

        Button {
            objectName: "discoveryBtn";
            width: sidebar.width;
            text: panel.tr.t("nav_discovery");
            selected: panel.discoveryEnabled;
            onClicked: { panel.send({ discovery_enabled: !panel.discoveryEnabled }) }
        }

        Button {
            objectName: "loadMapBtn";
            width: sidebar.width;
            text: panel.tr.t("nav_load_map");
            onClicked: { loadMapDialog.open() }
        }

        Button {
            objectName: "dumpMapBtn";
            width: sidebar.width;
            text: panel.tr.t("nav_dump_map");
            onClicked: { dumpMapDialog.open() }
        }

        Button {
            objectName: "resetViewBtn";
            width: sidebar.width;
            text: panel.tr.t("nav_reset_view");
            onClicked: { map.resetView() }
        }

        Text {
            objectName: "mapIoLabel";
            width: sidebar.width;
            height: panel.mapIoStatus.length > 0 ? 32 : 0;
            visible: panel.mapIoStatus.length > 0;
            wrapMode: Text.WordWrap;
            color: "#555555";
            font.pixelSize: 11;
            text: panel.mapIoStatus;
        }

        Text {
            objectName: "navHelpLabel";
            width: sidebar.width;
            height: 86;
            wrapMode: Text.WordWrap;
            color: "#555555";
            font.pixelSize: 11;
            text: panel.tr.t("nav_help");
        }
    }

    FileDialog {
        id: loadMapDialog;
        title: panel.tr.t("nav_load_title");
        fileMode: FileDialog.OpenFile;
        nameFilters: [panel.tr.t("nav_filter_png"), panel.tr.t("nav_filter_images")];
        onAccepted: { panel.send({ load_map_file: loadMapDialog.selectedFile.toString() }) }
    }

    FileDialog {
        id: dumpMapDialog;
        title: panel.tr.t("nav_dump_title");
        fileMode: FileDialog.SaveFile;
        defaultSuffix: "png";
        nameFilters: [panel.tr.t("nav_filter_png")];
        onAccepted: { panel.send({ dump_map_file: dumpMapDialog.selectedFile.toString() }) }
    }
}
