import QtQuick;

/// Numeric entry field: a text input that applies on Enter and takes either
/// decimal separator (a comma is rewritten to a dot — `parseFloat` stops at a
/// comma). The parsed value lands in `parsedValue` right before `accepted`
/// fires. Shared between the desktop windows and the browser page.
Item {
    id: field;

    property real minValue: 0.0;
    property real maxValue: 1.0;
    property int fieldWidth: 90;
    property real parsedValue: 0.0;
    property alias text: input.text;
    signal accepted;

    width: fieldWidth;
    height: 24;

    Rectangle {
        anchors.fill: parent;
        radius: 3;
        color: "#ffffff";
        border.width: 1;
        border.color: "#c8ccd0";
    }

    TextInput {
        id: input;
        anchors.fill: parent;
        anchors.leftMargin: 4;
        anchors.rightMargin: 4;
        horizontalAlignment: TextInput.AlignHCenter;
        color: "#222222";
        font.pixelSize: 12;
        selectByMouse: true;
        onAccepted: {
            var parsed = parseFloat(String(input.text).replace(",", "."));
            if (isNaN(parsed))
                return;
            field.parsedValue = parsed;
            field.accepted();
        }
    }
}
