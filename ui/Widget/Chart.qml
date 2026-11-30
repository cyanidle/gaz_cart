import QtQuick;

/// Strip chart of the last `windowS` seconds: one polyline per series on a
/// canvas, auto-scaled with a 15 % pad. `samples` is a list of
/// `{ t: seconds, <key>: value }`, `series` says which keys to draw and how.
/// Shared: Qt Quick's Canvas here and radapter's qmlcore canvas child run this
/// very paint code.
Item {
    id: chart;

    property var samples: [];
    property var series: [];
    property string title: "";
    property string unitLabel: "";
    property real windowS: 20.0;

    property int padLeft: 52;
    property int padRight: 12;
    property int padTop: 24;
    property int padBottom: 20;

    onSamplesChanged: { canvas.requestPaint() }
    onSeriesChanged: { canvas.requestPaint() }
    onTitleChanged: { canvas.requestPaint() }
    onWindowSChanged: { canvas.requestPaint() }

    Canvas {
        id: canvas;
        anchors.fill: parent;
        onPaint: { chart.draw(canvas.getContext("2d")) }
    }

    function draw(ctx) {
        if (!ctx || chart.width <= 0 || chart.height <= 0)
            return;
        var w = chart.width;
        var h = chart.height;
        var x0 = chart.padLeft;
        var x1 = w - chart.padRight;
        var y0 = h - chart.padBottom;
        var y1 = chart.padTop;

        ctx.clearRect(0, 0, w, h);
        ctx.fillStyle = "#ffffff";
        ctx.fillRect(0, 0, w, h);

        var samples = chart.samples || [];
        var series = chart.series || [];
        var n = samples.length;
        var now = n > 0 ? samples[n - 1].t : 0;
        var tmin = now - chart.windowS;

        var lo = Infinity;
        var hi = -Infinity;
        for (var s = 0; s < series.length; s++) {
            var key = series[s].key;
            for (var i = 0; i < n; i++) {
                var v = samples[i][key];
                if (v === undefined)
                    continue;
                if (v < lo) lo = v;
                if (v > hi) hi = v;
            }
        }
        if (lo === Infinity) { lo = 0; hi = 1; }
        if (hi - lo < 1e-6) { lo -= 0.5; hi += 0.5; }
        var pad = (hi - lo) * 0.15;
        lo -= pad;
        hi += pad;
        var span = chart.windowS > 0 ? chart.windowS : 1;

        ctx.strokeStyle = "#e2e6ea";
        ctx.lineWidth = 1;
        if (lo < 0 && hi > 0) {
            var yz = y0 - (y0 - y1) * (0 - lo) / (hi - lo);
            ctx.beginPath();
            ctx.moveTo(x0, yz);
            ctx.lineTo(x1, yz);
            ctx.stroke();
        }
        ctx.strokeStyle = "#c8ccd0";
        ctx.beginPath();
        ctx.moveTo(x0, y1);
        ctx.lineTo(x0, y0);
        ctx.lineTo(x1, y0);
        ctx.stroke();

        ctx.fillStyle = "#888888";
        ctx.font = "10px sans-serif";
        ctx.fillText(hi.toFixed(2), 4, y1 + 4);
        ctx.fillText(((lo + hi) / 2).toFixed(2), 4, (y0 + y1) / 2 + 4);
        ctx.fillText(lo.toFixed(2), 4, y0 + 4);
        // the time axis runs from the oldest sample (left) to now (right)
        ctx.fillText("-" + Math.round(span), x0, y0 + 14);
        ctx.fillText("-" + Math.round(span / 2), (x0 + x1) / 2 - 6, y0 + 14);
        ctx.fillText("0", x1 - 8, y0 + 14);

        ctx.fillStyle = "#333333";
        ctx.font = "bold 11px sans-serif";
        ctx.fillText(chart.title, x0, 12);
        if (chart.unitLabel) {
            // the axis unit sits on the title line, right-aligned in the plot
            ctx.fillStyle = "#888888";
            ctx.font = "10px sans-serif";
            ctx.fillText(chart.unitLabel, x1 - ctx.measureText(chart.unitLabel).width, 12);
            ctx.fillStyle = "#333333";
            ctx.font = "bold 11px sans-serif";
        }
        var legendX = x0 + ctx.measureText(chart.title).width + 14;
        ctx.font = "10px sans-serif";
        for (var l = 0; l < series.length; l++) {
            var entry = series[l];
            ctx.strokeStyle = entry.color;
            ctx.lineWidth = 2;
            ctx.setLineDash(entry.dash ? [4, 3] : []);
            ctx.beginPath();
            ctx.moveTo(legendX, 9);
            ctx.lineTo(legendX + 14, 9);
            ctx.stroke();
            ctx.setLineDash([]);
            ctx.fillStyle = "#555555";
            ctx.fillText(entry.label, legendX + 18, 12);
            legendX += 18 + ctx.measureText(entry.label).width + 12;
        }

        for (var p = 0; p < series.length; p++) {
            var spec = series[p];
            ctx.strokeStyle = spec.color;
            ctx.lineWidth = spec.width || 2;
            ctx.setLineDash(spec.dash ? [4, 3] : []);
            ctx.beginPath();
            var started = false;
            for (var k = 0; k < n; k++) {
                var sample = samples[k];
                var value = sample[spec.key];
                if (value === undefined)
                    continue;
                var px = x0 + (x1 - x0) * (sample.t - tmin) / span;
                var py = y0 - (y0 - y1) * (value - lo) / (hi - lo);
                if (!started) {
                    ctx.moveTo(px, py);
                    started = true;
                } else {
                    ctx.lineTo(px, py);
                }
            }
            ctx.stroke();
            ctx.setLineDash([]);
        }
    }
}
