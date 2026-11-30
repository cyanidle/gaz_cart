import QtQuick;

/// Horizontal float slider: a track, a fill and a round handle over a
/// MouseArea. Click jumps to the position, dragging follows the cursor, values
/// snap to `step`. Part of the shared UI: the desktop windows (Qt Quick) and the
/// browser page (radapter's qmlcore) instantiate this very file, so it uses only
/// the dialect both accept.
Item {
    id: slider;

    property real min: 0.0;
    property real max: 1.0;
    property real step: 0.0;
    property real value: 0.0;
    property int handleWidth: 14;
    readonly property bool pressed: sliderMouse.pressed;
    signal moved;

    // A Row/Column does not lay out an item of zero height (Qt Quick's
    // positioners skip it), so the slider carries its own.
    height: slider.handleWidth + 6;

    /// Position of the value in the [min..max] span, clamped to 0..1. Kept
    /// inline: a binding that calls out to a function is evaluated once.
    property real fraction: slider.max > slider.min
        ? Math.max(0, Math.min(1, (slider.value - slider.min) / (slider.max - slider.min)))
        : 0;

    function clampToStep(v) {
        var out = v;
        if (out < slider.min)
            out = slider.min;
        if (out > slider.max)
            out = slider.max;
        if (slider.step > 0) {
            var n = Math.round((out - slider.min) / slider.step);
            out = slider.min + n * slider.step;
        }
        return out;
    }

    function valueAt(pos) {
        // the track starts half a handle in: the handle's centre is the value
        var w = slider.width - slider.handleWidth;
        if (w <= 0)
            return slider.value;
        var f = Math.max(0, Math.min(1, (pos - slider.handleWidth / 2) / w));
        return clampToStep(slider.min + (slider.max - slider.min) * f);
    }

    /// Set a new value and notify, skipping no-op moves.
    function applyValue(next) {
        var v = clampToStep(next);
        if (Math.abs(v - slider.value) < 1e-9)
            return;
        slider.value = v;
        slider.moved();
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
        onPressedChanged: {
            if (sliderMouse.pressed)
                slider.applyValue(slider.valueAt(sliderMouse.mouseX));
        }
        onPositionChanged: {
            if (sliderMouse.pressed)
                slider.applyValue(slider.valueAt(sliderMouse.mouseX));
        }
        onClicked: {
            slider.applyValue(slider.valueAt(sliderMouse.mouseX));
        }
    }
}
