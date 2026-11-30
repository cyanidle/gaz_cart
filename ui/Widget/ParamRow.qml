import QtQuick;

/// One tuner parameter row: name (hover it for the help), slider, value field
/// and unit. A send happens on a slider move (throttled) or on Enter in the
/// field; a read-back re-pushes the whole parameter list, which resets the row
/// to what the module reported. Shared between the desktop windows and the
/// browser page.
Item {
    id: row;

    // object names the GUI tests drive (the row, its name, slider, field)
    objectName: "paramrow_" + (row.param ? row.param.key : "");
    property var param;
    property var tr;
    property var send;
    /// The Text the "sent" feedback goes to (the panel's local status line).
    property var note;
    property int labelWidth: 200;
    property int fieldWidth: 90;
    property int unitWidth: 80;
    property real sentValue: 0.0;
    property double lastSend: 0.0;
    height: 30;

    /// The value the module reports (or echoes) for this parameter, bound by the
    /// panel to the delegate's model role so a push reaches the handle on both
    /// hosts. It is the only way in: a drag assigns the slider its own value and
    /// would break a `value:` binding, so the echo is applied here instead — and
    /// held back while the operator drags, because it trails the finger by a
    /// round trip and would fight it.
    property real echo: 0.0;

    function syncValue() {
        row.sentValue = row.echo;
        paramSlider.value = row.echo;
    }

    onEchoChanged: { if (!paramSlider.pressed) row.syncValue() }
    onParamChanged: { if (!paramSlider.pressed) row.sentValue = row.param.value }
    Component.onCompleted: { if (!paramSlider.pressed) row.syncValue() }

    function decimalsOf(step) {
        var d = 0;
        while (step < 0.999 && d < 5) {
            step *= 10;
            d++;
        }
        return d;
    }

    function clampValue(v) {
        return Math.max(row.param.min, Math.min(row.param.max, v));
    }

    /// The field text, formatted from the slider value — reactive because the
    /// value rides the call's argument (a method receiver is not tracked).
    function formatValue(v, p) {
        var stepBy = p ? p.step : 1;
        return v.toFixed(row.decimalsOf(stepBy));
    }

    /// Send a value the operator chose, unless it is what the row already
    /// sent/reported (a bare press on the slider is never a config write).
    function sendValue(v, force) {
        var value = row.clampValue(v);
        if (!force && Math.abs(value - row.sentValue) < 1e-9)
            return;
        row.sentValue = value;
        row.param.value = value;
        row.send({ set: { id: row.param.id, value: value } });
        if (row.note)
            row.note.text = row.tr.tf("tune_sent", [
                row.param.label,
                value.toFixed(row.decimalsOf(row.param.step)),
                row.param.unit]);
    }

    Text {
        id: label;
        objectName: "paramlabel_" + (row.param ? row.param.key : "");
        x: 0;
        y: 8;
        width: row.labelWidth;
        text: row.param ? row.param.label : "";
        color: labelMouse.containsMouse ? "#2c7fb8" : "#333333";
        font.pixelSize: 12;
    }

    MouseArea {
        id: labelMouse;
        x: 0;
        y: 0;
        width: row.labelWidth;
        height: row.height;
        hoverEnabled: true;
    }

    Slider {
        id: paramSlider;
        objectName: "param_" + (row.param ? row.param.key : "");
        x: row.labelWidth + 8;
        y: 8;
        width: row.width - row.labelWidth - row.fieldWidth - row.unitWidth - 32;
        min: row.param ? row.param.min : 0;
        max: row.param ? row.param.max : 1;
        step: row.param ? row.param.step : 0;
        // no `value` binding: a drag assigns the slider its own value, and an
        // assignment would break the binding anyway — `syncValue` is the way
        // the model reaches the handle, and it stands aside while pressed
        value: 0;
        onMoved: {
            // live sends throttled to ~7 Hz; the release below sends the rest
            var now = Date.now();
            if (now - row.lastSend > 150) {
                row.lastSend = now;
                row.sendValue(paramSlider.value);
            }
        }
        onPressedChanged: {
            if (!paramSlider.pressed)
                row.sendValue(paramSlider.value);
        }
    }

    NumField {
        id: paramField;
        objectName: "paramfield_" + (row.param ? row.param.key : "");
        x: row.width - row.unitWidth - row.fieldWidth - 16;
        y: 3;
        fieldWidth: row.fieldWidth;
        minValue: row.param ? row.param.min : 0;
        maxValue: row.param ? row.param.max : 1;
        text: row.formatValue(paramSlider.value, row.param);
        onAccepted: {
            paramSlider.value = row.clampValue(paramField.parsedValue);
            paramField.text = paramSlider.value.toFixed(row.decimalsOf(row.param.step));
            row.sendValue(paramSlider.value, true);
        }
    }

    Text {
        x: row.width - row.unitWidth;
        y: 8;
        width: row.unitWidth;
        text: row.param ? row.param.unit : "";
        color: "#555555";
        font.pixelSize: 11;
    }
    ParamHelp {
        tr: row.tr;
        param: row.param;
        value: paramSlider.value;
        x: 0;
        y: row.height + 2;
        visible: labelMouse.containsMouse;
    }
}
