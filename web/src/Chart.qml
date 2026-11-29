/// Strip chart on a real &lt;canvas&gt;: the last `windowS` seconds of the
/// samples, one polyline per series, auto-scaled like the desktop chart (a
/// 15 % pad, never a zero-height range). `samples` is a list of
/// { t: seconds, &lt;key&gt;: value } — the model's diag history — and
/// `series` tells which keys to draw and how.
Canvas {
	id: chart;

	property var samples: [];
	property var series: [];
	property string title: "";
	property string unitLabel: "";
	property real windowS: 20.0;

	property int padL: 52;
	property int padR: 12;
	property int padT: 24;
	property int padB: 20;

	onSamplesChanged: { this.redraw() }
	onWidthChanged: { this.redraw() }
	onHeightChanged: { this.redraw() }
	onSeriesChanged: { this.redraw() }
	onTitleChanged: { this.redraw() }
	onUnitLabelChanged: { this.redraw() }
	onCompleted: { this.redraw() }

	function redraw() {
		var ctx = this.getContext("2d")
		if (!ctx || this.width <= 0 || this.height <= 0)
			return
		var w = this.width, h = this.height
		var x0 = this.padL, x1 = w - this.padR, y0 = h - this.padB, y1 = this.padT

		ctx.clearRect(0, 0, w, h)
		ctx.fillStyle = "#ffffff"
		ctx.fillRect(0, 0, w, h)

		var samples = this.samples
		var n = samples.length
		var now = n > 0 ? samples[n - 1].t : 0
		var tmin = now - this.windowS

		var lo = Infinity, hi = -Infinity
		for (var s = 0; s < this.series.length; s++) {
			var key = this.series[s].key
			for (var i = 0; i < n; i++) {
				var v = samples[i][key]
				if (v === undefined)
					continue
				if (v < lo) lo = v
				if (v > hi) hi = v
			}
		}
		if (lo === Infinity) { lo = 0; hi = 1 }
		if (hi - lo < 1e-6) { lo -= 0.5; hi += 0.5 }
		var pad = (hi - lo) * 0.15
		lo -= pad
		hi += pad

		function xAt(t) { return x0 + (x1 - x0) * (t - tmin) / chart.windowS }
		function yAt(v) { return y0 - (y0 - y1) * (v - lo) / (hi - lo) }

		// grid: the zero line when it is in range, plus the frame
		ctx.strokeStyle = "#e2e6ea"
		ctx.lineWidth = 1
		if (lo < 0 && hi > 0) {
			ctx.beginPath()
			ctx.moveTo(x0, yAt(0)); ctx.lineTo(x1, yAt(0))
			ctx.stroke()
		}
		ctx.strokeStyle = "#c8ccd0"
		ctx.beginPath()
		ctx.moveTo(x0, y1); ctx.lineTo(x0, y0); ctx.lineTo(x1, y0)
		ctx.stroke()

		// y labels: top, middle, bottom of the range
		ctx.fillStyle = "#888888"
		ctx.font = "10px sans-serif"
		ctx.fillText(hi.toFixed(2), 4, y1 + 4)
		ctx.fillText(((lo + hi) / 2).toFixed(2), 4, (y0 + y1) / 2 + 4)
		ctx.fillText(lo.toFixed(2), 4, y0 + 4)

		// x labels: window seconds
		ctx.fillText("0", x0, y0 + 14)
		ctx.fillText("-" + Math.round(this.windowS / 2), (x0 + x1) / 2 - 6, y0 + 14)
		ctx.fillText("-" + Math.round(this.windowS), x1 - 18, y0 + 14)

		// title + legend
		ctx.fillStyle = "#333333"
		ctx.font = "bold 11px sans-serif"
		ctx.fillText(this.title, x0, 12)
		var legendX = x0 + ctx.measureText(this.title).width + 14
		ctx.font = "10px sans-serif"
		for (var s2 = 0; s2 < this.series.length; s2++) {
			var entry = this.series[s2]
			ctx.strokeStyle = entry.color
			ctx.lineWidth = 2
			ctx.setLineDash(entry.dash ? [4, 3] : [])
			ctx.beginPath()
			ctx.moveTo(legendX, 9); ctx.lineTo(legendX + 14, 9)
			ctx.stroke()
			ctx.setLineDash([])
			ctx.fillStyle = "#555555"
			ctx.fillText(entry.label, legendX + 18, 12)
			legendX += 18 + ctx.measureText(entry.label).width + 12
		}

		// series
		for (var s3 = 0; s3 < this.series.length; s3++) {
			var serie = this.series[s3]
			ctx.strokeStyle = serie.color
			ctx.lineWidth = serie.width || 2
			ctx.setLineDash(serie.dash ? [4, 3] : [])
			ctx.beginPath()
			var started = false
			for (var i2 = 0; i2 < n; i2++) {
				var sample = samples[i2]
				var v2 = sample[serie.key]
				if (v2 === undefined)
					continue
				var x = xAt(sample.t), y = yAt(v2)
				if (!started) {
					ctx.moveTo(x, y)
					started = true
				} else {
					ctx.lineTo(x, y)
				}
			}
			ctx.stroke()
			ctx.setLineDash([])
		}
	}
}
