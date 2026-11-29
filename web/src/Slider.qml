/// Horizontal float slider for the web tuner: a track with a fill and a round
/// handle over a MouseArea. Click jumps to the position, dragging follows the
/// cursor while the button is down, the wheel steps by `step` (or a hundredth
/// of the span when there is no step). Values snap to `step` like the desktop
/// slider's SnapAlways. The user throttles the sends on `moved`.
Item {
	id: slider;

	property real min: 0.0;
	property real max: 1.0;
	property real step: 0.0;
	property real value: 0.0;
	property int handleWidth: 14;
	signal moved;

	/// Position of the value in the [min..max] span, clamped to 0..1. Kept
	/// inline: a binding that calls out to a function is evaluated once and
	/// never tracks the properties that function reads.
	property real fraction: slider.max > slider.min
		? Math.max(0, Math.min(1, (slider.value - slider.min) / (slider.max - slider.min)))
		: 0;

	function clampToStep(v) {
		if (v < slider.min)
			v = slider.min
		if (v > slider.max)
			v = slider.max
		if (slider.step > 0) {
			var n = Math.round((v - slider.min) / slider.step)
			v = slider.min + n * slider.step
		}
		return v
	}

	function valueAt(x) {
		var w = slider.width - slider.handleWidth
		if (w <= 0)
			return slider.value
		var f = Math.max(0, Math.min(1, x / w))
		return clampToStep(slider.min + (slider.max - slider.min) * f)
	}

	/// Set a new value and notify, skipping no-op moves.
	function applyValue(v) {
		var nv = clampToStep(v)
		if (Math.abs(nv - slider.value) < 1e-9)
			return
		slider.value = nv
		slider.moved()
	}

	Rectangle {
		anchors.verticalCenter: parent.verticalCenter;
		x: slider.handleWidth / 2;
		width: slider.width - slider.handleWidth;
		height: 6;
		radius: 3;
		color: "#d4d9de";
	}

	Rectangle {
		anchors.verticalCenter: parent.verticalCenter;
		x: slider.handleWidth / 2;
		width: (slider.width - slider.handleWidth) * slider.fraction;
		height: 6;
		radius: 3;
		color: "#2c7fb8";
	}

	Rectangle {
		id: handle;
		anchors.verticalCenter: parent.verticalCenter;
		width: slider.handleWidth;
		height: slider.handleWidth;
		radius: slider.handleWidth / 2;
		x: (slider.width - slider.handleWidth) * slider.fraction;
		color: sliderMouse.pressed ? "#1a5f96" : "#2c7fb8";
		border.width: 1;
		border.color: "#174e75";
	}

	MouseArea {
		id: sliderMouse;
		anchors.fill: parent;
		cursor: "pointer";
		// the press itself jumps (mouseX tracks the hover position, which is
		// the cursor by the time the button goes down)
		onPressedChanged: {
			if (this.pressed)
				slider.applyValue(slider.valueAt(this.mouseX))
		}
		onMouseMove: {
			if (this.pressed)
				slider.applyValue(slider.valueAt(this.mouseX))
		}
		onClicked: {
			slider.applyValue(slider.valueAt(this.mouseX))
		}
		onWheelEvent(delta): {
			var stepBy = slider.step > 0 ? slider.step : (slider.max - slider.min) / 100
			slider.applyValue(slider.value + (delta > 0 ? stepBy : -stepBy))
		}
	}
}
