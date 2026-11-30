import QtQuick;

/// Hover help for one tuner parameter: what the knob does plus a small sketch of
/// that effect at the parameter's current value. The sketch kind (`help.chart`)
/// comes from mods/tuner_help.lua and rides the model. Shared between the
/// desktop windows and the browser page; `tr` is whatever text lookup the shell
/// hands the panel.
Rectangle {
    id: help;
    objectName: help.visible ? "paramHelp" : "";

    property var param;
    /// The live value, so the sketch moves with the slider instead of freezing
    /// at the row's snapshot.
    property real value: 0.0;
    property var tr;

    width: 470;
    height: 200;
    color: "#fbfbfb";
    border.width: 1;
    border.color: "#c8c8c8";
    visible: false;
    z: 100;

    onParamChanged: { sketch.requestPaint() }
    onValueChanged: { sketch.requestPaint() }
    onVisibleChanged: { sketch.requestPaint() }

    function normalized() {
        if (!help.param)
            return 0;
        var span = help.param.max - help.param.min;
        if (!(span > 0))
            return 0;
        var frac = (help.value - help.param.min) / span;
        return Math.max(0, Math.min(1, frac));
    }

    function title(p) {
        if (!p || !help.tr)
            return "";
        return help.tr.tf("help_title", [p.label, p.unit]);
    }

    function whatText(p) {
        if (!p || !p.help)
            return "";
        return p.help.what || "";
    }

    Text {
        objectName: help.visible ? "helpTitle" : "";
        x: 10;
        y: 6;
        width: help.width - 20;
        text: help.title(help.param);
        font.pixelSize: 13;
        font.bold: true;
        color: "#333333";
    }

    Canvas {
        id: sketch;
        objectName: help.visible ? "helpSketch" : "";
        // the GUI test reads it to prove the sketch follows the value
        property real normalized: help.normalized();
        x: 10;
        y: 28;
        width: help.width - 20;
        height: 104;
        onPaint: { help.drawSketch(sketch.getContext("2d"), sketch.width, sketch.height) }
    }

    Text {
        objectName: help.visible ? "helpText" : "";
        x: 10;
        y: 138;
        width: help.width - 20;
        height: help.height - 144;
        text: help.whatText(help.param);
        wrapMode: Text.WordWrap;
        font.pixelSize: 11;
        color: "#333333";
    }

    function drawSketch(ctx, w, h) {
        if (!ctx || !help.visible || !help.param)
            return;
        var kind = help.param.help ? help.param.help.chart : "";
        var t = help.normalized();
        var pad = 10;
        var x0 = pad;
        var y0 = h - pad;
        var x1 = w - pad;
        var y1 = pad;
        var fg = "#2c7fb8";
        var grey = "#b0b0b0";
        var hot = "#e74c3c";
        var tr = help.tr;

        ctx.clearRect(0, 0, w, h);
        ctx.fillStyle = "#fbfbfb";
        ctx.fillRect(0, 0, w, h);
        ctx.strokeStyle = "#e2e2e2";
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(x0, y1);
        ctx.lineTo(x0, y0);
        ctx.lineTo(x1, y0);
        ctx.stroke();

        function line(points, color, width, dashed) {
            ctx.strokeStyle = color;
            ctx.lineWidth = width || 2;
            ctx.setLineDash(dashed ? [4, 3] : []);
            ctx.beginPath();
            for (var i = 0; i < points.length; i++) {
                if (i === 0) ctx.moveTo(points[i][0], points[i][1]);
                else ctx.lineTo(points[i][0], points[i][1]);
            }
            ctx.stroke();
            ctx.setLineDash([]);
        }

        function text(str, x, y, color) {
            ctx.fillStyle = color || "#666";
            ctx.font = "10px sans-serif";
            ctx.fillText(str, x, y);
        }

        function xAt(frac) { return x0 + (x1 - x0) * frac; }
        function yAt(frac) { return y0 - (y0 - y1) * frac; }

        function curve(fn, steps) {
            var pts = [];
            var count = steps || 60;
            for (var i = 0; i <= count; i++) {
                var u = i / count;
                pts.push([xAt(u), yAt(fn(u))]);
            }
            return pts;
        }

        switch (kind) {
        case "step": {
            var role = help.param.help.role || "kp";
            line([[x0, yAt(0.1)], [x0 + 6, yAt(0.1)], [x0 + 6, yAt(0.75)], [x1, yAt(0.75)]], grey, 1, true);
            var overshoot = 0;
            var rise = 0.35;
            if (role === "kp") { overshoot = 0.15 + 0.55 * t; rise = 0.42 - 0.25 * t; }
            else if (role === "ki") { overshoot = 0.05 + 0.35 * t; rise = 0.55 - 0.1 * t; }
            else { overshoot = 0.5 * (1 - t); rise = 0.3; }
            var f = function(u) {
                if (u < 0.06) return 0.1;
                var s = (u - 0.06) / 0.94;
                var body = 0.1 + 0.65 * (1 - Math.exp(-s / rise));
                var ring = overshoot * 0.4 * Math.exp(-s * 3.2) * Math.sin(s * 22);
                return Math.min(0.98, body + ring);
            };
            line(curve(f), fg, 2);
            text(role === "kp" ? tr.t("help_overshoot")
                : role === "ki" ? tr.t("help_integral")
                : tr.t("help_derivative"), x0 + 6, y1 + 2);
            break;
        }
        case "smoothing": {
            var noise = [];
            for (var j = 0; j <= 70; j++) {
                var uj = j / 70;
                noise.push([xAt(uj), yAt(0.5 + 0.22 * Math.sin(uj * 42) + 0.1 * Math.sin(uj * 91))]);
            }
            line(noise, grey, 1);
            var tau = 0.02 + 0.5 * t;
            line(curve(function(u) { return 0.5 + 0.22 * Math.sin((u - tau) * 42); }), fg, 2);
            text(tr.tf("help_filtered", [(t * 100).toFixed(0)]), x0 + 6, y1 + 2);
            break;
        }
        case "slope": {
            line([[x0, y0], [x0 + 8, y0], [x0 + 8, yAt(0.8)], [x1, yAt(0.8)]], grey, 1, true);
            var slope = 0.25 + 0.7 * (1 - t);
            line(curve(function(u) { return Math.min(0.8, Math.max(0, (u * slope) / 0.6)); }), fg, 2);
            text(tr.t("help_steeper"), x0 + 6, y1 + 2);
            break;
        }
        case "level": {
            var level = 0.25 + 0.6 * t;
            line(curve(function(u) { return 0.12 + 0.72 * Math.exp(-Math.pow((u - 0.45) / 0.16, 2)); }), grey, 1.5);
            line([[x0, yAt(level)], [x1, yAt(level)]], hot, 2, true);
            text(tr.tf("help_trip_level", [level.toFixed(2)]), x0 + 6, y1 + 2);
            break;
        }
        case "window": {
            var trip = 0.62;
            var band = 0.08 + 0.5 * t;
            ctx.fillStyle = "rgba(231,76,60,0.15)";
            ctx.fillRect(xAt(0.45 - band / 2), yAt(0.95), (x1 - x0) * band, yAt(0.1) - yAt(0.95));
            line(curve(function(u) { return 0.12 + 0.72 * Math.exp(-Math.pow((u - 0.45) / 0.16, 2)); }), grey, 1.5);
            line([[x0, yAt(trip)], [x1, yAt(trip)]], hot, 2, true);
            text(tr.tf("help_window", [(t * 100).toFixed(0)]), x0 + 6, y1 + 2);
            break;
        }
        case "clamp": {
            var ceil = 0.2 + 0.7 * t;
            line(curve(function(u) { return u < 0.55 ? u * 1.25 : Math.min(ceil, u * 1.25); }), fg, 2);
            line([[x0, yAt(ceil)], [x1, yAt(ceil)]], hot, 2, true);
            text(tr.tf("help_ceiling", [ceil.toFixed(2)]), x0 + 6, y1 + 2);
            break;
        }
        case "ceiling": {
            var mid = yAt(0.5);
            ctx.strokeStyle = "#e2e2e2";
            ctx.beginPath();
            ctx.moveTo(x0, mid);
            ctx.lineTo(x1, mid);
            ctx.stroke();
            var cap = 0.08 + 0.4 * t;
            ctx.fillStyle = "rgba(44,127,184,0.35)";
            ctx.fillRect(x0 + 12, yAt(0.92), 34, yAt(0.08) - yAt(0.92));
            ctx.fillStyle = "rgba(231,76,60,0.45)";
            ctx.fillRect(x0 + 60, mid, 34, (y0 - mid) * cap / 0.5);
            text(tr.t("help_driving"), x0 + 12, y0 - 2);
            text(tr.tf("help_braking", [(t * 100).toFixed(0)]), x0 + 60, y0 - 2);
            break;
        }
        case "speed_threshold": {
            var thr = 0.12 + 0.6 * t;
            ctx.fillStyle = "rgba(231,76,60,0.12)";
            ctx.fillRect(x0, yAt(thr), x1 - x0, y0 - yAt(thr));
            line(curve(function(u) { return 0.92 * Math.exp(-u * 2.6); }), fg, 2);
            line([[x0, yAt(thr)], [x1, yAt(thr)]], hot, 2, true);
            text(tr.t("help_stall_zone"), x0 + 6, y1 + 2);
            break;
        }
        default:
            text(tr.tf("help_no_sketch", [kind]), x0 + 6, y1 + 2);
        }
    }
}
