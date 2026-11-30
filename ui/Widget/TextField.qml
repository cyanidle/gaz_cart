import QtQuick;

/// Single-line text field: a framed input that applies on Enter. Shared between
/// the desktop windows and the browser page (the numeric entry is NumField).
Item {
    id: field;

    property alias text: input.text;
    property int fieldWidth: 200;
    property bool readOnly: false;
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
        anchors.leftMargin: 6;
        anchors.rightMargin: 6;
        color: "#222222";
        font.pixelSize: 12;
        selectByMouse: true;
        onAccepted: { field.accepted() }
    }
}
