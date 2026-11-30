import QtQuick;
import "../Widget";
import "../Panel";

/// The browser page's shell: a tab bar over the shared panels. Each tab is one
/// panel, and a panel is one file in ui/Panel that the desktop windows host too
/// — the shell only decides which one is on screen and hands each its model.
///
/// The page sends each hub namespace here as a whole model (`tuner`, `diag`),
/// so a tab's panel is fed the way the desktop shell feeds it from the
/// GuiModel: per key, from the model.
///
/// Adding a tab: one `property var` for its model, one Button, one panel block
/// with `visible: shell.current === <index>`.
Item {
    id: shell;

    /// The page's model namespaces land flat (the tuner, `params`/`status`/…)
    /// and prefixed (`diagwin_text`, `diagwin_status`): a shell hands each
    /// panel the keys of its own namespace.
    property var tr;
    property int current: 0;
    property int tabHeight: 42;
    /// Literals the panel bindings fall back to: the dialect cannot carry an
    /// array literal (or `undefined`) in a binding, only in a declaration.
    property var noList: [];
    property var none;

    /// The diagnostics model raises its `raise` counter on every press of the
    /// tuner's Diagnostics button: that is the desktop's bring-to-front, and
    /// here it is the switch to the tab. The counter arrives with the state the
    /// cart already has (a page that joins late is not a press), so only a value
    /// past the one seen at connect switches.
    property int diagRaise: shell.diagwin_raise ? shell.diagwin_raise : 0;
    property int diagSeen: -1;
    onDiagRaiseChanged: {
        if (shell.diagSeen < 0) {
            shell.diagSeen = shell.diagRaise;
            return;
        }
        if (shell.diagRaise > shell.diagSeen) {
            shell.diagSeen = shell.diagRaise;
            shell.current = 1;
        }
    }

    function tabColor(index) { return shell.current === index ? "#2f6feb" : "#ffffff" }
    function tabTextColor(index) { return shell.current === index ? "#ffffff" : "#334155" }

    Row {
        id: tabBar;
        anchors.top: shell.top;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 10;
        anchors.leftMargin: 12;
        height: 28;
        spacing: 6;

        Button {
            objectName: "tabTuner";
            text: shell.tr.t("tab_tuner");
            color: shell.tabColor(0);
            textColor: shell.tabTextColor(0);
            onClicked: { shell.current = 0 }
        }

        Button {
            objectName: "tabDiag";
            text: shell.tr.t("tab_diag");
            color: shell.tabColor(1);
            textColor: shell.tabTextColor(1);
            onClicked: { shell.current = 1 }
        }
    }

    TunerPanel {
        objectName: "tunerPanel";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 0;
        tr: shell.tr;
        send: function(msg) { shell.send(msg) };
        params: shell.params ? shell.params : shell.noList;
        status: shell.status ? shell.status : "";
        wheel: shell.wheel ? shell.wheel : "";
        lang: shell.lang ? shell.lang : "";
        readback: shell.readback === true;
        target_max_rad_s: shell.target_max_rad_s ? shell.target_max_rad_s : 5.0;
        max_voltage: shell.max_voltage ? shell.max_voltage : 10.0;
        min_voltage: shell.min_voltage !== undefined ? shell.min_voltage : -10.0;
        diag: shell.diag ? shell.diag : shell.none;
    }

    DiagPanel {
        objectName: "diagPanel";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 1;
        tr: shell.tr;
        send: function(msg) { shell.diagwin_send(msg) };
        status: shell.diagwin_status ? shell.diagwin_status : "";
        output: shell.diagwin_text ? shell.diagwin_text : "";
        logPath: shell.diagwin_log_path ? shell.diagwin_log_path : "";
        logActive: shell.diagwin_log_active === true;
        counters: shell.diagwin_counters === true;
        transportSerial: shell.diagwin_transport !== "can";
    }
}
