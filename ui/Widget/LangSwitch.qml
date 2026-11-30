import QtQuick;
import ".";

/// The language tumbler, shared by the desktop windows and the browser page:
/// two buttons, the active one selected. A throw leaves as a root-level
/// `{lang = …}` message — the host tells Lua, which re-labels everything the
/// model carries and pushes the language back — so every window and every
/// connected page follows one value (the host also feeds the chrome text, the
/// page through its `tr` bridge).
Row {
    id: root;

    property var tr;
    /// The host's root channel: `{lang = …}` goes out un-namespaced.
    property var send;
    property string lang: "ru";

    height: 26;
    spacing: 4;

    Text {
        objectName: "langLabel";
        height: 26;
        verticalAlignment: Text.AlignVCenter;
        text: root.tr.t("lang_name");
        color: "#666666";
        font.pixelSize: 11;
    }

    Button {
        objectName: "langRu";
        text: root.tr.t("lang_ru");
        selected: root.lang === "ru";
        onClicked: { root.send({ lang: "ru" }) }
    }

    Button {
        objectName: "langEn";
        text: root.tr.t("lang_en");
        selected: root.lang === "en";
        onClicked: { root.send({ lang: "en" }) }
    }
}
