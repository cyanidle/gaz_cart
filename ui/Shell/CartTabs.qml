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

    /// Which panel this shell shows, and nothing else: the host mounts a shell
    /// with `panel = "nav"` as the *detached* view of that panel (a window on the
    /// desktop, `?panel=nav` in the browser). Empty is the tabbed shell.
    property string panel: "";
    readonly property bool single: shell.panel !== "";

    /// A detached panel's own page cannot open or close anything by itself: the
    /// host provides these (a window is declarative on the desktop, the browser
    /// needs a tab). Unset means "the host decides" — the desktop's windows
    /// follow `<tab>_detached` in the model.
    property var openPage;
    property var closePage;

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

    /// Each panel's way back is a method passed *by reference*, never a closure
    /// in a binding: every model push writes the shell, so a `send: function
    /// (msg) { … }` binding would produce a new function object on each push,
    /// assign it down the panel tree (the panel, then every row) and re-run every
    /// binding behind it — measured at 43 000 property writes a second on the
    /// browser page, which is what made it lag.
    function sendTuner(msg) { shell.sendTo("tuner", msg) }
    function sendTeleop(msg) { shell.sendTo("teleop", msg) }
    function sendNav(msg) { shell.sendTo("nav", msg) }
    function sendDiag(msg) { shell.sendTo("diagwin", msg) }

    /// The wheels the tuner's transport can drive (empty on a serial bench).
    function hasWheel(name) {
        var list = shell.model ? shell.model.tuner_wheels : null;
        if (!list || typeof list.length !== "number") return false;
        for (var i = 0; i < list.length; i++) {
            if (String(list[i]) === name) return true;
        }
        return false;
    }

    /// The model key a tab's state arrives under (the diagnostics namespace is
    /// `diagwin`, everything else is named after its tab).
    function prefixOf(index) {
        return index === 0 ? "tuner" : (index === 1 ? "teleop" : (index === 2 ? "nav" : "diagwin"));
    }

    /// Is this tab the one on screen? A host that mounted the shell for one
    /// panel (`panel = "nav"`) shows exactly that one and no tab bar.
    function tabUp(index) {
        if (shell.single) return shell.panel === shell.prefixOf(index);
        return shell.current === index;
    }

    /// The panel of this tab lives in its own window/page right now.
    function tabDetached(index) {
        var key = shell.prefixOf(index) + "_detached";
        return !!(shell.model && shell.model[key] === true);
    }

    /// Send this tab to its own window (the desktop opens a QML window, the
    /// browser a page — the host says which by providing `openPage`), or bring
    /// it back into the tab bar, which also closes the view it left there: the
    /// page that opened a browser tab closes it, a detached page closes itself.
    /// Nothing is closed behind the model's back — a view that went away on its
    /// own would take its place in the tab bar with it.
    function setDetached(index, detached) {
        var tab = shell.prefixOf(index);
        var out = {};
        out[detached ? "detach" : "attach"] = tab;
        shell.model.send(out);
        if (detached && shell.openPage) shell.openPage(tab);
        if (!detached && shell.closePage) shell.closePage(tab);
    }

    /// The panel of this tab is on screen: inside the tab bar, or as the one view
    /// the host mounted this shell for (`panel = "nav"` — a window or a page).
    /// The detach flag says where the panel lives, not that it is hidden: the
    /// detached view *is* the panel the flag announces.
    function tabShown(index) {
        if (!shell.tabUp(index)) return false;
        return shell.single || !shell.tabDetached(index);
    }

    /// The panel of this shell is on screen — for the detached view (a window or
    /// a page mounting this shell with `panel` set) the one thing a test can ask
    /// a shell that has no tab bar to press.
    readonly property bool panelUp: shell.tabShown(shell.panelIndex());

    function panelIndex() {
        for (var i = 0; i < 4; i++) {
            if (shell.prefixOf(i) === shell.panel) return i;
        }
        return 0;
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
        objectName: "tabBar";
        anchors.top: shell.top;
        anchors.left: shell.left;
        anchors.right: langRow.left;
        anchors.topMargin: 10;
        anchors.leftMargin: 12;
        anchors.rightMargin: 12;
        height: 28;
        spacing: 6;

        /// A detached view shows its panel alone, with the way back.
        Button {
            objectName: "returnBtn";
            text: shell.tr.t("win_attach");
            visible: shell.single;
            onClicked: { shell.setDetached(shell.panelIndex(), false) }
        }

        /// Every tab carries its own way into its window/page: the label selects
        /// the tab, the glyph at its right edge detaches it — and brings it back
        /// while it is away (the tab then shows a placeholder).
        TabButton {
            objectName: "tabTuner";
            detachName: "tabTunerDetach";
            text: shell.tr.t("tab_tuner");
            glyph: shell.tabDetached(0) ? "↩" : "⧉";
            visible: !shell.single;
            selected: shell.current === 0;
            onClicked: { shell.current = 0 }
            onDetachClicked: { shell.setDetached(0, !shell.tabDetached(0)) }
        }

        TabButton {
            objectName: "tabTeleop";
            detachName: "tabTeleopDetach";
            text: shell.tr.t("tab_teleop");
            glyph: shell.tabDetached(1) ? "↩" : "⧉";
            visible: !shell.single;
            selected: shell.current === 1;
            onClicked: { shell.current = 1 }
            onDetachClicked: { shell.setDetached(1, !shell.tabDetached(1)) }
        }

        TabButton {
            objectName: "tabNav";
            detachName: "tabNavDetach";
            text: shell.tr.t("tab_nav");
            glyph: shell.tabDetached(2) ? "↩" : "⧉";
            visible: !shell.single;
            selected: shell.current === 2;
            onClicked: { shell.current = 2 }
            onDetachClicked: { shell.setDetached(2, !shell.tabDetached(2)) }
        }

        TabButton {
            objectName: "tabDiag";
            detachName: "tabDiagDetach";
            text: shell.tr.t("tab_diag");
            glyph: shell.tabDetached(3) ? "↩" : "⧉";
            visible: !shell.single;
            selected: shell.current === 3;
            onClicked: { shell.current = 3 }
            onDetachClicked: { shell.setDetached(3, !shell.tabDetached(3)) }
        }
    }

    /// The placeholder a detached tab leaves behind: the panel is in its own
    /// window, and one press brings it back.
    Item {
        id: placeholder;
        objectName: "detachPlaceholder";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: !shell.single && shell.tabDetached(shell.current);

        Column {
            anchors.centerIn: parent;
            spacing: 10;

            Text {
                objectName: "detachHint";
                text: shell.tr.t("win_detached");
                color: "#555555";
                font.pixelSize: 13;
            }

            Button {
                objectName: "attachBtn";
                text: shell.tr.t("win_attach");
                onClicked: { shell.setDetached(shell.current, false) }
            }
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
            send: shell.sendRoot;
        }
    }

    // ---- tab 0: the tuner ----------------------------------------------------
    Item {
        objectName: shell.single ? "tunerTabSingle" : "tunerTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.tabShown(0);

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
            send: shell.sendTuner;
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
        objectName: shell.single ? "teleopTabSingle" : "teleopTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.tabShown(1);

        TeleopPanel {
            objectName: "teleopPanel";
            anchors.fill: parent;
            tr: shell.tr;
            send: shell.sendTeleop;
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
        objectName: shell.single ? "navTabSingle" : "navTab";
        anchors.top: tabBar.bottom;
        anchors.bottom: shell.bottom;
        anchors.left: shell.left;
        anchors.right: shell.right;
        anchors.topMargin: 8;
        visible: shell.tabShown(2);

        NavPanel {
            objectName: "navPanel";
            anchors.fill: parent;
            tr: shell.tr;
            send: shell.sendNav;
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
        visible: shell.tabShown(3);
        tr: shell.tr;
        send: shell.sendDiag;
        status: shell.model && shell.model.diagwin_status ? shell.model.diagwin_status : "";
        output: shell.model && shell.model.diagwin_text ? shell.model.diagwin_text : "";
        logPath: shell.model && shell.model.diagwin_log_path
            ? shell.model.diagwin_log_path : "";
        logActive: !!(shell.model && shell.model.diagwin_log_active === true);
        counters: !!(shell.model && shell.model.diagwin_counters === true);
    }
}
