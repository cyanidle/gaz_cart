import QtQuick;

/// A tab with its own «separate» corner: the label selects the tab, the glyph at
/// its right edge sends that tab to its own window (the desktop) or page (the
/// browser) and brings it back — the two zones are two mouse areas over one
/// look, so the glyph never steals the label's click.
///
/// `selected` and `pressed` are the runtime's `qc-selected`/`qc-pressed` hooks
/// (ui/webui.css styles them on the page); on the desktop the rectangle shows
/// the same states itself.
Item {
    id: tab;

    property string text: "";
    /// The corner control's glyph: `⧉` away, `↩` back.
    property string glyph: "⧉";
    /// objectName of the corner control, so a test can click it
    property string detachName: "";
    property bool selected: false;
    readonly property bool pressed: area.pressed;
    property color color: "#f0f0f0";
    property color textColor: "#333333";
    property int radius: 3;
    property int glyphWidth: 24;
    signal clicked;
    signal detachClicked;

    width: Math.max(44, tab.text.length * 7 + 18) + tab.glyphWidth;
    height: 26;

    Rectangle {
        anchors.fill: parent;
        radius: tab.radius;
        color: tab.pressed ? "#1a5f96" : tab.color;
        border.width: 1;
        border.color: "#c8ccd0";
    }

    Text {
        x: 9;
        y: 5;
        width: tab.width - tab.glyphWidth - 12;
        text: tab.text;
        color: tab.pressed ? "#ffffff" : tab.textColor;
        font.pixelSize: 12;
    }

    Text {
        objectName: tab.detachName + "Glyph";
        x: tab.width - tab.glyphWidth;
        y: 5;
        width: tab.glyphWidth;
        text: tab.glyph;
        horizontalAlignment: Text.AlignHCenter;
        color: tab.pressed || tab.selected ? "#ffffff" : "#64748b";
        font.pixelSize: 12;
    }

    MouseArea {
        id: area;
        x: 0;
        y: 0;
        width: tab.width - tab.glyphWidth;
        height: tab.height;
        onClicked: { tab.clicked() }
    }

    MouseArea {
        objectName: tab.detachName;
        x: tab.width - tab.glyphWidth;
        y: 0;
        width: tab.glyphWidth;
        height: tab.height;
        cursorShape: Qt.PointingHandCursor;
        onClicked: { tab.detachClicked() }
    }
}
