import QtQuick;
import "../Widget";
import "../Panel";

/// The shell both front ends show: one tab bar over the shared panels.
///
/// The desktop host (qml/Main.qml) and the browser page (radapter's QmlPage
/// mounting this very file) hand it one model, and the contract is the same on
/// both sides: every panel property arrives as a flat `<tab>_<property>` key
/// (`tuner_params`, `nav_position`, `diagwin_text`, …) plus the chrome `lang`.
/// The page's bridge prefixes each hub namespace that way; gui.lua flattens each
/// cart namespace the same way. A flat key is what the compiler's dependency
/// tracking can follow — a nested `model.nav.position` would never re-evaluate
/// when only the nested key moves.
///
/// What the shell sends is wrapped in the tab's namespace, so both hosts route
/// the same way: `model.send({nav = {target = …}})`, and `{lang = …}` at the
/// root, which is a client-side choice and never travels to the cart.
///
/// Adding a tab: one `property var`-free block per panel, one Button, one index.
Item {
    id: shell;

    /// The one model the host hands the shell: on the desktop the GuiModel
    /// (qml/Main.qml passes `radapter.model`), on the page the shell's own node —
    /// the bridge lands every key on the page root, so `model` defaults to the
    /// shell and `model.tuner_params` reads the key the bridge just set.
    property var model: shell;
    property var tr;
    property int current: 0;

    /// Literals the panel bindings fall back to: the dialect cannot carry an
    /// array literal (or `undefined`) in a binding, only in a declaration.
    property var noList: [];
    property var none;

    readonly property string lang: shell.model && shell.model.lang !== undefined
        ? shell.model.lang : "ru";

    /// One message back to the host, namespaced by the tab it came from.
    function sendTo(tab, msg) {
        var out = {};
        out[tab] = msg;
        shell.model.send(out);
    }

    /// The client-side messages (the language) go out un-namespaced.
    function sendRoot(msg) {
        shell.model.send(msg);
    }

    /// The wheels the tuner's transport can drive (empty on a serial bench).
    function hasWheel(name) {
        var list = shell.model ? shell.model.tuner_wheels : null;
        if (!list || typeof list.length !== "number") return false;
        for (var i = 0; i < list.length; i++) {
            if (String(list[i]) === name) return true;
        }
        return false;
    }

    /// The diagnostics tab is the tuner's second window on the desktop: its
    /// Диагностика button raises a counter, and past the value the shell joined
    /// at that is the switch to the tab. "Nothing arrived yet" is -1, not 0 —
    /// the counter's first read happens before any host has said anything.
    property int diagRaise: shell.model && shell.model.diagwin_raise !== undefined
        ? shell.model.diagwin_raise : -1;
    property int diagSeen: -1;
    onDiagRaiseChanged: {
        if (shell.diagRaise < 0) return;
        if (shell.diagSeen < 0) {
            shell.diagSeen = shell.diagRaise;
            return;
        }
        if (shell.diagRaise > shell.diagSeen) {
            shell.diagSeen = shell.diagRaise;
            shell.current = 3;
        }
    }

    Row {
        id: tabBar;
        anchors.top: shell.top;
        anchors.left: shell.left;
        anchors.right: langRow.left;
        anchors.topMargin: 10;
        anchors.leftMargin: 12;
        anchors.rightMargin: 12;
        height: 28;
        spacing: 6;

        Button {
            objectName: "tabTuner";
            text: shell.tr.t("tab_tuner");
            selected: shell.current === 0;
            onClicked: { shell.current = 0 }
        }

        Button {
            objectName: "tabTeleop";
            text: shell.tr.t("tab_teleop");
            selected: shell.current === 1;
            onClicked: { shell.current = 1 }
        }

        Button {
            objectName: "tabNav";
            text: shell.tr.t("tab_nav");
            selected: shell.current === 2;
            onClicked: { shell.current = 2 }
        }

        Button {
            objectName: "tabDiag";
            text: shell.tr.t("tab_diag");
            selected: shell.current === 3;
            onClicked: { shell.current = 3 }
        }
    }

    Row {
        id: langRow;
        anchors.top: shell.top;
        anchors.right: shell.right;
        anchors.topMargin: 10;
        anchors.rightMargin: 12;
        height: 28;

        LangSwitch {
            objectName: "langSwitch";
            tr: shell.tr;
            lang: shell.lang;
            send: function(msg) { shell.sendRoot(msg) };
        }
    }

    // ---- tab 0: the tuner ----------------------------------------------------
    Item {
        objectName: "tunerTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 0;

        Row {
            id: tuneHead;
            anchors.top: parent.top;
            anchors.left: parent.left;
            anchors.right: parent.right;
            anchors.leftMargin: 12;
            anchors.rightMargin: 12;
            height: 26;
            spacing: 6;

            Text {
                id: tuneSourceLabel;
                objectName: "sourceLabel";
                width: 420;
                height: 26;
                verticalAlignment: Text.AlignVCenter;
                text: shell.model && shell.model.tuner_transport === "serial"
                    ? shell.tr.t("tune_source_serial")
                    : shell.tr.tf("tune_source_can",
                        shell.model && shell.model.tuner_wheel ? shell.model.tuner_wheel : "");
                color: "#333333";
                font.pixelSize: 12;
            }

            Button {
                objectName: "tuneWheelFl";
                text: "FL";
                visible: shell.hasWheel("fl");
                selected: shell.model && shell.model.tuner_wheel === "fl";
                onClicked: { shell.sendTo("tuner", { wheel: "fl" }) }
            }
            Button {
                objectName: "tuneWheelFr";
                text: "FR";
                visible: shell.hasWheel("fr");
                selected: shell.model && shell.model.tuner_wheel === "fr";
                onClicked: { shell.sendTo("tuner", { wheel: "fr" }) }
            }
            Button {
                objectName: "tuneWheelRl";
                text: "RL";
                visible: shell.hasWheel("rl");
                selected: shell.model && shell.model.tuner_wheel === "rl";
                onClicked: { shell.sendTo("tuner", { wheel: "rl" }) }
            }
            Button {
                objectName: "tuneWheelRr";
                text: "RR";
                visible: shell.hasWheel("rr");
                selected: shell.model && shell.model.tuner_wheel === "rr";
                onClicked: { shell.sendTo("tuner", { wheel: "rr" }) }
            }
        }

        TunerPanel {
            objectName: "tunerPanel";
            anchors.top: tuneHead.bottom;
            anchors.bottom: parent.bottom;
            anchors.left: parent.left;
            anchors.right: parent.right;
            tr: shell.tr;
            send: function(msg) { shell.sendTo("tuner", msg) };
            lang: shell.lang;
            params: shell.model && shell.model.tuner_params
                ? shell.model.tuner_params : shell.noList;
            status: shell.model && shell.model.tuner_status ? shell.model.tuner_status : "";
            wheel: shell.model && shell.model.tuner_wheel ? shell.model.tuner_wheel : "";
            diagnostics: !!(shell.model && shell.model.tuner_diagnostics === true);
            readback: !!(shell.model && shell.model.tuner_readback === true);
            target_max_rad_s: shell.model && shell.model.tuner_target_max_rad_s
                ? shell.model.tuner_target_max_rad_s : 5.0;
            max_voltage: shell.model && shell.model.tuner_max_voltage
                ? shell.model.tuner_max_voltage : 10.0;
            min_voltage: shell.model && shell.model.tuner_min_voltage !== undefined
                ? shell.model.tuner_min_voltage : -10.0;
            diag: shell.model ? shell.model.tuner_diag : shell.none;
        }
    }

    // ---- tab 1: teleop -------------------------------------------------------
    Item {
        objectName: "teleopTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 1;

        TeleopPanel {
            objectName: "teleopPanel";
            anchors.fill: parent;
            tr: shell.tr;
            send: function(msg) { shell.sendTo("teleop", msg) };
            source: shell.model && shell.model.teleop_source ? shell.model.teleop_source : "";
            cartV: shell.model && typeof shell.model.teleop_v === "number"
                ? shell.model.teleop_v : 0.0;
            cartOmega: shell.model && typeof shell.model.teleop_omega === "number"
                ? shell.model.teleop_omega : 0.0;
            stopped: !!(shell.model && shell.model.teleop_stopped === true);
            operatorName: shell.model && typeof shell.model.teleop_operator === "string"
                ? shell.model.teleop_operator : "keyboard";
        }
    }

    // ---- tab 2: the map ------------------------------------------------------
    Item {
        objectName: "navTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 2;

        NavPanel {
            objectName: "navPanel";
            anchors.fill: parent;
            tr: shell.tr;
            send: function(msg) { shell.sendTo("nav", msg) };
            costmap: shell.model ? shell.model.nav_costmap : undefined;
            path: shell.model && shell.model.nav_path ? shell.model.nav_path : shell.noList;
            scan: shell.model && shell.model.nav_scan && shell.model.nav_scan.points
                ? shell.model.nav_scan.points : shell.noList;
            localTarget: shell.model ? shell.model.nav_local_target : undefined;
            position: shell.model ? shell.model.nav_position : undefined;
            status: shell.model ? shell.model.nav_status : undefined;
            cmdVel: shell.model ? shell.model.nav_cmd_vel : undefined;
            discoveryEnabled: !!(shell.model && shell.model.nav_discovery_enabled === true);
            mapIoStatus: shell.model && shell.model.nav_map_io_status
                ? shell.model.nav_map_io_status : "";
        }
    }

    // ---- tab 3: diagnostics --------------------------------------------------
    DiagPanel {
        objectName: "diagPanel";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.current === 3;
        tr: shell.tr;
        send: function(msg) { shell.sendTo("diagwin", msg) };
        status: shell.model && shell.model.diagwin_status ? shell.model.diagwin_status : "";
        output: shell.model && shell.model.diagwin_text ? shell.model.diagwin_text : "";
        logPath: shell.model && shell.model.diagwin_log_path
            ? shell.model.diagwin_log_path : "";
        logActive: !!(shell.model && shell.model.diagwin_log_active === true);
        counters: !!(shell.model && shell.model.diagwin_counters === true);
    }
}
