import QtQuick;

/// Flat push button: a rounded rectangle, a centred label and the click. Shared
/// between the desktop windows and the browser page.
Item {
    id: button;

    property string text: "";
    property color color: "#f0f0f0";
    property color textColor: "#333333";
    property int radius: 3;
    readonly property bool pressed: area.pressed;
    /// The chosen one of a set (a tab in the browser page's shell): the theme
    /// paints it (the runtime turns it into a `qc-selected` class).
    property bool selected: false;
    signal clicked;

    width: Math.max(44, button.text.length * 7 + 18);
    height: 26;

    Rectangle {
        anchors.fill: parent;
        radius: button.radius;
        color: button.pressed ? "#1a5f96" : button.color;
        border.width: 1;
        border.color: "#c8ccd0";
    }

    Text {
        anchors.centerIn: parent;
        text: button.text;
        color: button.pressed ? "#ffffff" : button.textColor;
        font.pixelSize: 12;
    }

    MouseArea {
        id: area;
        anchors.fill: parent;
        onClicked: { button.clicked() }
    }
}
