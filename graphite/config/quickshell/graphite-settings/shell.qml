// Graphite Settings (desk-6 + milestone 3): a commercial-grade Settings app.
// Pages: Appearance, Displays, Input, Wi-Fi, Bluetooth, Audio, Power, Updates & Snapshots,
// Backups, Theme store, Apps, About. Run with `graphite-settings` (Super+I).
// Appearance/display scale/input go through the graphite-settings backend; the system panels
// (Displays, Wi-Fi, Bluetooth, Audio, Power, Updates & Snapshots, About) go through
// graphite-settings-backend, which returns JSON and validates every input.
// Window class/title "Graphite Settings"; IPC target "settings" (show/quit/page).
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

ShellRoot {
    id: root
    property var st: ({})
    property var about: ({})
    property var themes: []
    property var store: []
    property var apps: []
    property string appQuery: ""
    property string page: "appearance"
    property string msg: ""
    property bool msgError: false

    // system panels (JSON from graphite-settings-backend)
    property var disp: ({ available: false, monitors: [] })
    property var edits: ({})          // output -> { mode, position, scale }
    property var wifi: ({ available: false, networks: [], saved: [] })
    property string wifiAsk: ""       // SSID waiting for a password
    property var bt: ({ available: false, devices: [] })
    property var audio: ({ available: false, sinks: [], sources: [] })
    property var power: ({})
    property var upd: ({ snapshots: [], boot_status_lines: [] })
    property var updCheck: ({})
    property bool checkingUpdates: false
    // backups (graphite-settings-backend backups ...)
    property var bk: ({})
    property var bkSnaps: ({ snapshots: [] })
    property bool bkConfigOpen: false
    property string bkType: "local"
    property bool bkAllowSame: false
    property bool bkInitAfter: false
    property string bkRestoreId: ""
    property string bkRestoreDir: ""
    function defaultRestoreDir() {
        const d = new Date();
        const pad = n => (n < 10 ? "0" : "") + n;
        return (Quickshell.env("HOME") || "/tmp") + "/Restored-backup-" + d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate());
    }

    // confirmation dialog
    property bool confirmOpen: false
    property string confirmTitle: ""
    property string confirmText: ""
    property string confirmLabel: "Confirm"
    property var confirmCmd: []

    readonly property var nav: [
        ["appearance", "Appearance", "\u{f0d0}"], ["displays", "Displays", "\u{f0379}"], ["input", "Input", "\u{f030c}"],
        ["wifi", "Wi-Fi", "\u{f0928}"], ["bluetooth", "Bluetooth", "\u{f00af}"], ["audio", "Audio", "\u{f057e}"],
        ["power", "Power", "\u{f0079}"], ["updates", "Updates & Snapshots", "\u{f06b0}"],
        ["backups", "Backups", "\u{f0c7}"],
        ["store", "Theme store", "\u{f0e2}"], ["apps", "Apps", "\u{f003b}"], ["about", "About", "\u{f02fd}"]
    ]

    function kv(text) {
        const o = {};
        for (const l of text.split("\n")) { const i = l.indexOf("="); if (i > 0) o[l.slice(0, i)] = l.slice(i + 1); }
        return o;
    }
    function parse(text, fallback) { try { return JSON.parse(text); } catch (e) { return fallback; } }
    function refresh() { if (!getP.running) getP.running = true; }
    function set(k, v) { setP.command = ["graphite-settings", "set", k, String(v)]; msg = "Applying " + k + "…"; msgError = false; setP.running = true; }
    function say(text, err) { root.msg = text; root.msgError = !!err; }

    // run a backend action; the reply's "message" (or "error") is shown in the sidebar
    property var afterAction: ({})
    function act(args, pending) {
        if (actP.running) return;
        actP.command = ["graphite-settings-backend"].concat(args.map(a => String(a)));
        actP.pendingPw = "";
        say(pending || "Working…", false);
        actP.running = true;
    }
    function actStdin(args, secret, pending) {
        if (actP.running) return;
        actP.command = ["graphite-settings-backend"].concat(args.map(a => String(a)));
        actP.pendingPw = secret;
        actP.stdinEnabled = true;
        say(pending || "Working…", false);
        actP.running = true;
    }
    function loadPage(p) {
        if (p === "network") p = "wifi";
        if (p === "display") p = "displays";
        root.page = p;
        if (p === "displays" && !dispP.running) dispP.running = true;
        if (p === "wifi" && !wifiP.running) wifiP.running = true;
        if (p === "bluetooth" && !btP.running) btP.running = true;
        if (p === "audio" && !audioP.running) audioP.running = true;
        if (p === "power" && !powerP.running) powerP.running = true;
        if (p === "updates" && !updP.running) updP.running = true;
        if (p === "about" && !aboutP.running) aboutP.running = true;
        if (p === "backups") { if (!bkP.running) bkP.running = true; }
        if (p === "store") root.openStore();
        if (p === "apps") root.openApps("");
    }
    function ask(title, text, label, cmd) {
        confirmTitle = title; confirmText = text; confirmLabel = label; confirmCmd = cmd; confirmOpen = true;
    }
    function editFor(m) {
        const e = root.edits[m.name] || {};
        return { mode: e.mode !== undefined ? e.mode : "preferred",
                 position: e.position !== undefined ? e.position : (m.x + "x" + m.y),
                 scale: e.scale !== undefined ? e.scale : String(m.scale) };
    }
    function setEdit(name, key, value) {
        const all = Object.assign({}, root.edits);
        const cur = Object.assign({}, all[name] || {});
        cur[key] = value; all[name] = cur; root.edits = all;
    }

    Process { id: getP; command: ["graphite-settings", "get"]; running: true
        stdout: StdioCollector { onStreamFinished: root.st = root.kv(this.text) } }
    Process { id: aboutP; command: ["graphite-settings-backend", "about"]; running: true
        stdout: StdioCollector { onStreamFinished: root.about = root.parse(this.text, {}) } }
    Process { id: themeP; command: ["graphite-theme", "list"]; running: true
        stdout: StdioCollector { onStreamFinished: root.themes = this.text.split("\n").filter(l => l.length > 2).map(l => l.slice(2)) } }
    Process { id: setP
        stderr: StdioCollector { onStreamFinished: if (this.text.length) root.say(this.text.trim(), true) }
        onExited: (code) => { if (code === 0) root.say("Saved", false); root.refresh(); } }
    Process { id: runP }
    Process { id: storeP; command: ["graphite-theme", "browse", "--tsv"]
        stdout: StdioCollector { onStreamFinished: root.store = this.text.split("\n").filter(l => l.length > 0).map(l => l.split("\t")) } }
    function openStore() { storeP.running = true; themeP.running = true; }
    Process { id: appsP
        stdout: StdioCollector { onStreamFinished: root.apps = this.text.split("\n").filter(l => l.length > 0).map(l => l.split("\t")) } }
    function openApps(q) {
        root.appQuery = q || "";
        appsP.command = root.appQuery.length >= 2 ? ["graphite-apps", "search", root.appQuery, "--tsv"] : ["graphite-apps", "list", "--tsv"];
        appsP.running = true;
    }
    function appAction(verb, id) {
        runP.command = ["kitty", "--title", "Graphite: " + verb + " " + id, "sh", "-c", "graphite-apps " + verb + " \"$0\"; echo; read -r -p 'Press Enter to close' _", id];
        runP.running = true; root.say("Opening a terminal…", false);
    }

    // ---- backend readers
    Process { id: dispP; command: ["graphite-settings-backend", "displays"]
        stdout: StdioCollector { onStreamFinished: root.disp = root.parse(this.text, { available: false, monitors: [], error: "Could not read displays" }) } }
    Process { id: wifiP; command: ["graphite-settings-backend", "wifi"]
        stdout: StdioCollector { onStreamFinished: root.wifi = root.parse(this.text, { available: false, networks: [], saved: [], error: "Could not read Wi-Fi" }) } }
    Process { id: wifiScanP; command: ["graphite-settings-backend", "wifi", "--rescan"]
        stdout: StdioCollector { onStreamFinished: root.wifi = root.parse(this.text, root.wifi) }
        onExited: () => root.say("", false) }
    Process { id: btP; command: ["graphite-settings-backend", "bluetooth"]
        stdout: StdioCollector { onStreamFinished: root.bt = root.parse(this.text, { available: false, devices: [], error: "Could not read Bluetooth" }) } }
    Process { id: btScanP; command: ["graphite-settings-backend", "bluetooth-scan", "8"]
        stdout: StdioCollector { onStreamFinished: { const r = root.parse(this.text, null); if (r && r.devices) root.bt = r; } }
        onExited: () => root.say("", false) }
    Process { id: audioP; command: ["graphite-settings-backend", "audio"]
        stdout: StdioCollector { onStreamFinished: root.audio = root.parse(this.text, { available: false, sinks: [], sources: [], error: "Could not read audio devices" }) } }
    Process { id: powerP; command: ["graphite-settings-backend", "power"]
        stdout: StdioCollector { onStreamFinished: root.power = root.parse(this.text, {}) } }
    Process { id: updP; command: ["graphite-settings-backend", "updates"]
        stdout: StdioCollector { onStreamFinished: root.upd = root.parse(this.text, { snapshots: [], boot_status_lines: [] }) } }
    Process { id: updCheckP; command: ["graphite-settings-backend", "update-check"]
        stdout: StdioCollector { onStreamFinished: root.updCheck = root.parse(this.text, { available: false, error: "Could not check for updates" }) }
        onExited: () => { root.checkingUpdates = false; root.say("", false); } }

    Process { id: bkP; command: ["graphite-settings-backend", "backups", "status"]
        stdout: StdioCollector { onStreamFinished: {
            root.bk = root.parse(this.text, { configured: false, error: "Could not read the backup status" });
            if (root.bk.configured && !bkSnapP.running) bkSnapP.running = true;
        } } }
    Process { id: bkSnapP; command: ["graphite-settings-backend", "backups", "snapshots"]
        stdout: StdioCollector { onStreamFinished: root.bkSnaps = root.parse(this.text, { snapshots: [], error: "Could not list snapshots" }) } }

    // ---- backend actions
    Process { id: actP
        property string pendingPw: ""
        property string out: ""
        property string err: ""
        stdout: StdioCollector { onStreamFinished: actP.out = this.text }
        stderr: StdioCollector { onStreamFinished: actP.err = this.text }
        onStarted: { if (actP.stdinEnabled) { write(actP.pendingPw + "\n"); actP.pendingPw = ""; stdinEnabled = false; } }
        onExited: (code) => {
            const r = root.parse(actP.out, null);
            if (r && r.ok) root.say(r.message || "Done", false);
            else root.say((r && r.error) || actP.err.trim() || "The action failed", true);
            actP.out = ""; actP.err = "";
            if (root.bkInitAfter) {
                root.bkInitAfter = false;
                if (r && r.ok) {
                    root.bkConfigOpen = false;
                    root.say("Destination saved; creating the encrypted repository…", false);
                    bkInitP.running = true;
                    return;
                }
            }
            root.reloadCurrent();
        } }
    Process { id: bkInitP; command: ["graphite-settings-backend", "backups", "init"]
        property string out: ""
        stdout: StdioCollector { onStreamFinished: bkInitP.out = this.text }
        onExited: () => {
            const r = root.parse(bkInitP.out, null);
            if (r && r.ok) root.say(r.message || "Encrypted backup repository ready", false);
            else root.say("Destination saved, but the repository could not be created" + (r && r.error ? ": " + r.error : ""), true);
            bkInitP.out = "";
            root.reloadCurrent();
        } }
    function reloadCurrent() {
        const p = root.page;
        if (p === "displays") dispP.running = true;
        if (p === "wifi") wifiP.running = true;
        if (p === "bluetooth") btP.running = true;
        if (p === "audio") audioP.running = true;
        if (p === "power") powerP.running = true;
        if (p === "updates") updP.running = true;
        if (p === "backups") { bkP.running = true; if (root.bk.configured) bkSnapP.running = true; }
        root.refresh();
    }

    IpcHandler {
        target: "settings"
        function page(name: string): void { root.loadPage(name); }
        function search(q: string): void { root.page = "apps"; root.openApps(q); }
        function results(): int { return root.apps.length; }
        function current(): string { return root.page; }
        function quit(): void { Qt.quit(); }
    }

    component Btn: Rectangle {
        id: b
        property string label: ""
        property bool on: false
        property bool danger: false
        property bool enabled: true
        signal clicked()
        implicitWidth: Math.max(88, t.implicitWidth + 24); implicitHeight: 32; radius: 8
        opacity: enabled ? 1 : 0.45
        color: on ? Colors.accent : (m.containsMouse && enabled ? Colors.overlay : Colors.surface)
        border.color: danger ? Colors.red : Colors.overlay; border.width: on ? 0 : 1
        Behavior on color { ColorAnimation { duration: 120 } }
        Text { id: t; anchors.centerIn: parent; text: b.label; font.pixelSize: 13
               color: b.on ? Colors.accentText : (b.danger ? Colors.red : Colors.foreground) }
        MouseArea { id: m; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: if (b.enabled) b.clicked() }
    }
    component Row2: RowLayout {
        property string label: ""
        default property alias content: box.data
        Layout.fillWidth: true; spacing: 16
        Text { text: parent.label; color: Colors.foreground; font.pixelSize: 14; Layout.preferredWidth: 150 }
        Flow { id: box; Layout.fillWidth: true; spacing: 8 }
    }
    component Head: Text { color: Colors.foreground; font.pixelSize: 22; font.bold: true; Layout.bottomMargin: 4 }
    component Sub: Text { color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
    component Card: Rectangle {
        default property alias content: cardCol.data
        Layout.fillWidth: true; implicitHeight: cardCol.implicitHeight + 24; radius: 12
        color: Colors.surface; border.color: Colors.overlay; border.width: 1
        ColumnLayout { id: cardCol; anchors { fill: parent; margins: 12 } spacing: 8 }
    }
    component Spinner: Text {
        property bool active: false
        visible: active
        text: "\u{f051f}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16; color: Colors.accent
        NumberAnimation on rotation { running: active; loops: Animation.Infinite; from: 0; to: 360; duration: 900 }
    }
    component Empty: Rectangle {
        property string text: ""
        Layout.fillWidth: true; implicitHeight: 64; radius: 12; color: Colors.surface; border.color: Colors.overlay
        Text { anchors.centerIn: parent; text: parent.text; color: Colors.muted; font.pixelSize: 14 }
    }
    component Slider: Item {
        id: sl
        property real value: 0          // 0..100
        property bool enabled: true
        signal moved(int v)
        implicitHeight: 24; Layout.fillWidth: true; opacity: enabled ? 1 : 0.45
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 6; radius: 3; color: Colors.overlay }
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * Math.max(0, Math.min(100, sl.value)) / 100
                    height: 6; radius: 3; color: Colors.accent }
        Rectangle { width: 16; height: 16; radius: 8; color: Colors.foreground; anchors.verticalCenter: parent.verticalCenter
                    x: (parent.width - width) * Math.max(0, Math.min(100, sl.value)) / 100 }
        MouseArea { anchors.fill: parent; enabled: sl.enabled
            function pick(mx) { return Math.round(Math.max(0, Math.min(1, mx / width)) * 100); }
            onClicked: (e) => sl.moved(pick(e.x))
            onPositionChanged: (e) => { if (pressed) sl.value = pick(e.x); }
            onReleased: (e) => sl.moved(pick(e.x)) }
    }
    component Field: Rectangle {
        id: f
        property alias text: inp.text
        property alias placeholder: ph.text
        property bool secret: false
        signal accepted()
        implicitHeight: 34; Layout.fillWidth: true; radius: 8; color: Colors.background; border.color: inp.activeFocus ? Colors.accent : Colors.overlay; border.width: 1
        TextInput { id: inp; anchors { fill: parent; leftMargin: 12; rightMargin: 12 } verticalAlignment: TextInput.AlignVCenter
            color: Colors.foreground; font.pixelSize: 14; clip: true; echoMode: f.secret ? TextInput.Password : TextInput.Normal
            onAccepted: f.accepted()
            Text { id: ph; visible: !inp.text.length; anchors.verticalCenter: parent.verticalCenter; color: Colors.muted; font.pixelSize: 14 } }
        function focus() { inp.forceActiveFocus(); }
    }

    FloatingWindow {
        id: win
        title: "Graphite Settings"
        implicitWidth: 960; implicitHeight: 620
        color: Colors.background
        onClosed: Qt.quit()

        RowLayout {
            anchors.fill: parent; spacing: 0
            Rectangle {   // sidebar
                Layout.fillHeight: true; Layout.preferredWidth: 220; color: Colors.surface
                ColumnLayout {
                    anchors { fill: parent; margins: 12 } spacing: 3
                    RowLayout { Layout.bottomMargin: 8; spacing: 8
                        Text { text: "\u{f013}"; font.family: "JetBrainsMono Nerd Font"; color: Colors.accent; font.pixelSize: 16 }
                        Text { text: "Graphite Settings"; color: Colors.foreground; font.pixelSize: 14; font.bold: true } }
                    Repeater {
                        model: root.nav
                        Rectangle {
                            id: navItem
                            required property var modelData
                            Layout.fillWidth: true; implicitHeight: 36; radius: 8
                            color: root.page === navItem.modelData[0] ? Colors.overlay : (nm.containsMouse ? Colors.background : "transparent")
                            Behavior on color { ColorAnimation { duration: 120 } }
                            RowLayout { anchors { fill: parent; leftMargin: 12; rightMargin: 8 } spacing: 10
                                Text { text: navItem.modelData[2]; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 15
                                       color: root.page === navItem.modelData[0] ? Colors.accent : Colors.muted }
                                Text { text: navItem.modelData[1]; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight
                                       color: root.page === navItem.modelData[0] ? Colors.accent : Colors.foreground } }
                            MouseArea { id: nm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.loadPage(navItem.modelData[0]) }
                        }
                    }
                    Item { Layout.fillHeight: true }
                    RowLayout { Layout.fillWidth: true; spacing: 6
                        Spinner { active: actP.running || wifiScanP.running || btScanP.running || root.checkingUpdates }
                        Text { text: root.msg; color: root.msgError ? Colors.red : Colors.muted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true } }
                }
            }
            Flickable {
                Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                contentHeight: pageCol.implicitHeight + 48
                ColumnLayout {
                id: pageCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 24 } spacing: 14

                // ---------------- Appearance
                Head { text: "Appearance"; visible: root.page === "appearance" }
                Row2 { label: "Theme"; visible: root.page === "appearance"
                    Repeater { model: root.themes
                        Btn { required property string modelData; label: modelData; on: root.st.theme === modelData; onClicked: root.set("theme", modelData) } } }
                Row2 { label: "Bar"; visible: root.page === "appearance"
                    Btn { label: "Quickshell"; on: root.st.bar === "quickshell"; onClicked: root.set("bar", "quickshell") }
                    Btn { label: "Waybar"; on: root.st.bar === "waybar"; onClicked: root.set("bar", "waybar") } }
                Row2 { label: "From wallpaper"; visible: root.page === "appearance"
                    Btn { label: "Pick image…"; onClicked: { runP.command = ["sh", "-c", "f=$(zenity --file-selection --file-filter='Images | *.png *.jpg *.jpeg *.webp') && graphite-theme from-wallpaper \"$f\""]; runP.running = true; } } }
                Row2 { label: "Text size"; visible: root.page === "appearance" && root.st.text_scale !== undefined
                    Repeater { model: ["1", "1.1", "1.25", "1.5", "1.75", "2"]
                        Btn { required property string modelData; label: modelData + "×"; on: root.st.text_scale === modelData; onClicked: root.set("text_scale", modelData) } } }
                Row2 { label: "High contrast"; visible: root.page === "appearance" && root.st.high_contrast !== undefined
                    Btn { label: "On"; on: root.st.high_contrast === "true"; onClicked: root.set("high_contrast", "true") }
                    Btn { label: "Off"; on: root.st.high_contrast === "false"; onClicked: root.set("high_contrast", "false") } }

                // ---------------- Displays
                Head { text: "Displays"; visible: root.page === "displays" }
                Row2 { label: "All displays scale"; visible: root.page === "displays"
                    Repeater { model: ["auto", "1", "1.25", "1.5", "1.75", "2"]
                        Btn { required property string modelData; label: modelData; on: root.st.scale === modelData; onClicked: root.set("scale", modelData) } } }
                RowLayout { visible: root.page === "displays"; spacing: 8
                    Btn { label: "Refresh"; onClicked: dispP.running = true }
                    Btn { label: "Reset saved display rules"; onClicked: root.ask("Reset display rules?", "Remove every per-display rule saved by Settings and reload Hyprland.", "Reset", ["display-reset"]) }
                    Spinner { active: dispP.running } }
                Empty { visible: root.page === "displays" && !root.disp.available
                        text: root.disp.error || (dispP.running ? "Loading displays…" : "Display information is not available") }
                Repeater {
                    model: root.page === "displays" && root.disp.available ? (root.disp.monitors || []) : []
                    Card {
                        id: monCard
                        required property var modelData
                        readonly property var e: root.editFor(monCard.modelData)
                        RowLayout { Layout.fillWidth: true; spacing: 10
                            Text { text: "\u{f0379}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 18; color: Colors.accent }
                            ColumnLayout { Layout.fillWidth: true; spacing: 1
                                Text { text: monCard.modelData.name + (monCard.modelData.disabled ? "  (disabled)" : ""); color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                                Text { text: monCard.modelData.description; color: Colors.muted; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true } }
                            Text { text: monCard.modelData.disabled ? "" : (monCard.modelData.width + "×" + monCard.modelData.height + " @ " + monCard.modelData.refresh + " Hz · scale " + monCard.modelData.scale)
                                   color: Colors.muted; font.pixelSize: 12 } }
                        Row2 { label: "Resolution"
                            Btn { label: "Preferred"; on: monCard.e.mode === "preferred"; onClicked: root.setEdit(monCard.modelData.name, "mode", "preferred") }
                            Repeater { model: (monCard.modelData.modes || []).slice(0, 12)
                                Btn { required property string modelData; label: modelData.replace(/\.00$/, "")
                                      on: monCard.e.mode === modelData; onClicked: root.setEdit(monCard.modelData.name, "mode", modelData) } } }
                        Row2 { label: "Position"
                            Repeater { model: [["Keep", monCard.modelData.x + "x" + monCard.modelData.y], ["Auto", "auto"]]
                                Btn { required property var modelData; label: modelData[0]; on: monCard.e.position === modelData[1]; onClicked: root.setEdit(monCard.modelData.name, "position", modelData[1]) } }
                            Field { Layout.fillWidth: false; implicitWidth: 110; text: monCard.e.position; placeholder: "XxY"
                                    onAccepted: root.setEdit(monCard.modelData.name, "position", text.trim()) } }
                        Row2 { label: "Scale"
                            Repeater { model: ["auto", "1", "1.25", "1.5", "1.75", "2"]
                                Btn { required property string modelData; label: modelData; on: Number(monCard.e.scale) === Number(modelData) || monCard.e.scale === modelData
                                      onClicked: root.setEdit(monCard.modelData.name, "scale", modelData) } } }
                        RowLayout { spacing: 8
                            Btn { label: "Apply"; on: true; onClicked: root.act(["display-set", monCard.modelData.name, monCard.e.mode, monCard.e.position, monCard.e.scale, "enabled"], "Applying display settings…") }
                            Btn { label: monCard.modelData.disabled ? "Enable" : "Disable"; danger: !monCard.modelData.disabled
                                  onClicked: monCard.modelData.disabled
                                      ? root.act(["display-set", monCard.modelData.name, "preferred", "auto", "auto", "enabled"], "Enabling…")
                                      : root.ask("Disable " + monCard.modelData.name + "?", "This display will be turned off. You can enable it again here if another display stays on.", "Disable",
                                                 ["display-set", monCard.modelData.name, "preferred", "auto", "auto", "disabled"]) }
                            Btn { label: "Forget saved rule"; visible: monCard.modelData.saved !== null && monCard.modelData.saved !== undefined
                                  onClicked: root.act(["display-reset", monCard.modelData.name], "Resetting…") } }
                    }
                }

                // ---------------- Input
                Head { text: "Input"; visible: root.page === "input" }
                Row2 { label: "Keyboard layout"; visible: root.page === "input"
                    Repeater { model: ["us", "gb", "de", "fr", "es", "it", "se", "no", "dk", "fi", "pl", "pt", "ca"]
                        Btn { required property string modelData; label: modelData; on: root.st.kb_layout === modelData; onClicked: root.set("kb_layout", modelData) } } }
                Row2 { label: "Pointer speed"; visible: root.page === "input"
                    Repeater { model: ["-0.5", "-0.25", "0", "0.25", "0.5"]
                        Btn { required property string modelData; label: modelData; on: Number(root.st.sensitivity) === Number(modelData); onClicked: root.set("sensitivity", modelData) } } }
                Row2 { label: "Natural scrolling"; visible: root.page === "input"
                    Btn { label: "On"; on: root.st.natural_scroll === "true"; onClicked: root.set("natural_scroll", "true") }
                    Btn { label: "Off"; on: root.st.natural_scroll === "false"; onClicked: root.set("natural_scroll", "false") } }

                // ---------------- Wi-Fi
                Head { text: "Wi-Fi"; visible: root.page === "wifi" }
                Row2 { label: "Wi-Fi"; visible: root.page === "wifi" && root.wifi.available
                    Btn { label: "On"; on: root.wifi.enabled === true; onClicked: root.act(["wifi-radio", "on"]) }
                    Btn { label: "Off"; on: root.wifi.enabled === false; onClicked: root.act(["wifi-radio", "off"]) }
                    Btn { label: "Scan"; enabled: !wifiScanP.running; onClicked: { wifiScanP.running = true; root.say("Scanning…", false); } }
                    Btn { label: "Disconnect"; visible: (root.wifi.connected || "") !== ""; onClicked: root.act(["wifi-disconnect"]) }
                    Btn { label: "Advanced…"; onClicked: { runP.command = ["kitty", "-e", "nmtui"]; runP.running = true; } }
                    Spinner { active: wifiP.running || wifiScanP.running } }
                Empty { visible: root.page === "wifi" && !root.wifi.available
                        text: root.wifi.error || (wifiP.running ? "Loading Wi-Fi…" : "Wi-Fi is not available") }
                Sub { visible: root.page === "wifi" && root.wifi.available && (root.wifi.connected || "") !== ""
                      text: "Connected to " + root.wifi.connected }
                Sub { visible: root.page === "wifi" && root.wifi.available && root.wifi.enabled === false; text: "Wi-Fi is turned off." }
                Sub { visible: root.page === "wifi" && root.wifi.available && root.wifi.enabled !== false && (root.wifi.networks || []).length === 0
                      text: wifiScanP.running ? "Scanning…" : "No Wi-Fi networks found. Try Scan." }
                Repeater {
                    model: root.page === "wifi" && root.wifi.available ? (root.wifi.networks || []) : []
                    Card {
                        id: netCard
                        required property var modelData
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Text { text: netCard.modelData.secured ? "\u{f0928}" : "\u{f0928}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16
                                   color: netCard.modelData.in_use ? Colors.accent : Colors.muted }
                            ColumnLayout { Layout.fillWidth: true; spacing: 1
                                Text { text: netCard.modelData.ssid; color: netCard.modelData.in_use ? Colors.accent : Colors.foreground; font.pixelSize: 15 }
                                Text { text: netCard.modelData.signal + "%" + (netCard.modelData.secured ? "  ·  " + netCard.modelData.security : "  ·  open")
                                             + (netCard.modelData.saved ? "  ·  saved" : "") + (netCard.modelData.in_use ? "  ·  connected" : "")
                                       color: Colors.muted; font.pixelSize: 12 } }
                            Btn { label: "Connect"; visible: !netCard.modelData.in_use && !netCard.modelData.enterprise
                                  onClicked: {
                                      if (netCard.modelData.secured && !netCard.modelData.saved) { root.wifiAsk = netCard.modelData.ssid; pwField.text = ""; pwField.focus(); }
                                      else root.actStdin(["wifi-connect", netCard.modelData.ssid], "", "Connecting to " + netCard.modelData.ssid + "…");
                                  } }
                            Btn { label: "Disconnect"; visible: netCard.modelData.in_use; onClicked: root.act(["wifi-disconnect"]) }
                            Btn { label: "Forget"; danger: true; visible: netCard.modelData.saved
                                  onClicked: root.ask("Forget " + netCard.modelData.ssid + "?", "The saved password for this network will be removed.", "Forget",
                                                      ["wifi-forget", netCard.modelData.ssid, "--yes"]) } }
                        RowLayout { visible: root.wifiAsk === netCard.modelData.ssid; Layout.fillWidth: true; spacing: 8
                            Field { id: pwField; secret: true; placeholder: "Password for " + netCard.modelData.ssid
                                    onAccepted: joinBtn.clicked() }
                            Btn { id: joinBtn; label: "Join"; on: true
                                  onClicked: { const pw = pwField.text; pwField.text = ""; root.wifiAsk = "";
                                               root.actStdin(["wifi-connect", netCard.modelData.ssid], pw, "Connecting to " + netCard.modelData.ssid + "…"); } }
                            Btn { label: "Cancel"; onClicked: { pwField.text = ""; root.wifiAsk = ""; } } }
                    }
                }
                Sub { visible: root.page === "wifi" && root.wifi.available && (root.wifi.saved || []).filter(s => !s.visible).length > 0; text: "Saved networks not in range" }
                Repeater {
                    model: root.page === "wifi" && root.wifi.available ? (root.wifi.saved || []).filter(s => !s.visible) : []
                    RowLayout { required property var modelData; Layout.fillWidth: true; spacing: 12
                        Text { text: modelData.ssid; color: Colors.foreground; font.pixelSize: 14; Layout.fillWidth: true }
                        Btn { label: "Forget"; danger: true
                              onClicked: root.ask("Forget " + modelData.ssid + "?", "The saved password for this network will be removed.", "Forget",
                                                  ["wifi-forget", modelData.ssid, "--yes"]) } }
                }

                // ---------------- Bluetooth
                Head { text: "Bluetooth"; visible: root.page === "bluetooth" }
                Row2 { label: "Bluetooth"; visible: root.page === "bluetooth" && root.bt.available
                    Btn { label: "On"; on: root.bt.powered === true; onClicked: root.act(["bluetooth-power", "on"]) }
                    Btn { label: "Off"; on: root.bt.powered === false; onClicked: root.act(["bluetooth-power", "off"]) }
                    Btn { label: "Scan"; enabled: root.bt.powered === true && !btScanP.running; onClicked: { btScanP.running = true; root.say("Scanning for 8 seconds…", false); } }
                    Spinner { active: btP.running || btScanP.running } }
                Empty { visible: root.page === "bluetooth" && !root.bt.available
                        text: root.bt.error || (btP.running ? "Loading Bluetooth…" : "Bluetooth is not available") }
                Sub { visible: root.page === "bluetooth" && root.bt.available && root.bt.powered === false; text: "Bluetooth is turned off." }
                Sub { visible: root.page === "bluetooth" && root.bt.available && root.bt.powered === true && (root.bt.devices || []).length === 0
                      text: "No devices found. Put your device in pairing mode and press Scan." }
                Repeater {
                    model: root.page === "bluetooth" && root.bt.available ? (root.bt.devices || []) : []
                    Card {
                        id: devCard
                        required property var modelData
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Text { text: "\u{f00af}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16
                                   color: devCard.modelData.connected ? Colors.accent : Colors.muted }
                            ColumnLayout { Layout.fillWidth: true; spacing: 1
                                Text { text: devCard.modelData.name; color: devCard.modelData.connected ? Colors.accent : Colors.foreground; font.pixelSize: 15 }
                                Text { text: devCard.modelData.mac + (devCard.modelData.paired ? "  ·  paired" : "") + (devCard.modelData.connected ? "  ·  connected" : "")
                                             + (devCard.modelData.battery !== null && devCard.modelData.battery !== undefined ? "  ·  battery " + devCard.modelData.battery + "%" : "")
                                       color: Colors.muted; font.pixelSize: 12 } }
                            Btn { label: "Pair"; visible: !devCard.modelData.paired; onClicked: root.act(["bluetooth-pair", devCard.modelData.mac], "Pairing…") }
                            Btn { label: "Connect"; visible: devCard.modelData.paired && !devCard.modelData.connected; onClicked: root.act(["bluetooth-connect", devCard.modelData.mac], "Connecting…") }
                            Btn { label: "Disconnect"; visible: devCard.modelData.connected; onClicked: root.act(["bluetooth-disconnect", devCard.modelData.mac]) }
                            Btn { label: "Remove"; danger: true; visible: devCard.modelData.paired
                                  onClicked: root.ask("Remove " + devCard.modelData.name + "?", "The device will be unpaired. You can pair it again later.", "Remove",
                                                      ["bluetooth-remove", devCard.modelData.mac, "--yes"]) } }
                    }
                }

                // ---------------- Audio
                Head { text: "Audio"; visible: root.page === "audio" }
                RowLayout { visible: root.page === "audio"; spacing: 8
                    Btn { label: "Refresh"; onClicked: audioP.running = true }
                    Spinner { active: audioP.running } }
                Empty { visible: root.page === "audio" && !root.audio.available
                        text: root.audio.error || (audioP.running ? "Loading audio devices…" : "Audio is not available") }
                Text { visible: root.page === "audio" && root.audio.available; text: "Output"; color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                Sub { visible: root.page === "audio" && root.audio.available && (root.audio.sinks || []).length === 0; text: "No output devices found." }
                Repeater {
                    model: root.page === "audio" && root.audio.available ? (root.audio.sinks || []) : []
                    Card {
                        id: sinkCard
                        required property var modelData
                        readonly property string kind: "sink"
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Text { text: sinkCard.modelData.muted ? "\u{f075f}" : "\u{f057e}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16
                                   color: sinkCard.modelData.default ? Colors.accent : Colors.muted }
                            Text { text: sinkCard.modelData.name; color: Colors.foreground; font.pixelSize: 15; Layout.fillWidth: true; elide: Text.ElideRight }
                            Btn { label: sinkCard.modelData.default ? "Default" : "Make default"; on: sinkCard.modelData.default; enabled: !sinkCard.modelData.default
                                  onClicked: root.act(["audio-default", "sink", sinkCard.modelData.id]) }
                            Btn { label: sinkCard.modelData.muted ? "Unmute" : "Mute"; onClicked: root.act(["audio-mute", "sink", sinkCard.modelData.id, "toggle"]) } }
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Slider { value: sinkCard.modelData.volume === null ? 0 : sinkCard.modelData.volume
                                     onMoved: (v) => root.act(["audio-volume", "sink", sinkCard.modelData.id, v]) }
                            Text { text: (sinkCard.modelData.volume === null ? "—" : sinkCard.modelData.volume) + "%"; color: Colors.muted; font.pixelSize: 13; Layout.preferredWidth: 44 } }
                    }
                }
                Text { visible: root.page === "audio" && root.audio.available; text: "Input"; color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                Sub { visible: root.page === "audio" && root.audio.available && (root.audio.sources || []).length === 0; text: "No input devices found." }
                Repeater {
                    model: root.page === "audio" && root.audio.available ? (root.audio.sources || []) : []
                    Card {
                        id: srcCard
                        required property var modelData
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Text { text: srcCard.modelData.muted ? "\u{f036d}" : "\u{f036c}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16
                                   color: srcCard.modelData.default ? Colors.accent : Colors.muted }
                            Text { text: srcCard.modelData.name; color: Colors.foreground; font.pixelSize: 15; Layout.fillWidth: true; elide: Text.ElideRight }
                            Btn { label: srcCard.modelData.default ? "Default" : "Make default"; on: srcCard.modelData.default; enabled: !srcCard.modelData.default
                                  onClicked: root.act(["audio-default", "source", srcCard.modelData.id]) }
                            Btn { label: srcCard.modelData.muted ? "Unmute" : "Mute"; onClicked: root.act(["audio-mute", "source", srcCard.modelData.id, "toggle"]) } }
                        RowLayout { Layout.fillWidth: true; spacing: 12
                            Slider { value: srcCard.modelData.volume === null ? 0 : srcCard.modelData.volume
                                     onMoved: (v) => root.act(["audio-volume", "source", srcCard.modelData.id, v]) }
                            Text { text: (srcCard.modelData.volume === null ? "—" : srcCard.modelData.volume) + "%"; color: Colors.muted; font.pixelSize: 13; Layout.preferredWidth: 44 } }
                    }
                }

                // ---------------- Power
                Head { text: "Power"; visible: root.page === "power" }
                Row2 { label: "Power profile"; visible: root.page === "power"
                    Repeater { model: [["performance", "Performance"], ["balanced", "Balanced"], ["power-saver", "Power saver"]]
                        Btn { required property var modelData; label: modelData[1]; on: root.power.profile === modelData[0]
                              enabled: !(root.power.profiles || []).length || (root.power.profiles || []).indexOf(modelData[0]) >= 0
                              onClicked: root.act(["power-profile", modelData[0]]) } }
                    Spinner { active: powerP.running } }
                Sub { visible: root.page === "power" && String(root.power.profile || "").indexOf("unknown") === 0
                      text: "Power profiles are not available (power-profiles-daemon is not running)." }
                Card { visible: root.page === "power"
                    Repeater {
                        model: {
                            const p = root.power, rows = [];
                            if (p.battery) rows.push(["Battery", p.battery.percent + "%  ·  " + String(p.battery.state || "").toLowerCase()]);
                            else rows.push(["Battery", "No battery (desktop)"]);
                            rows.push(["Machine", p.machine || "—"]);
                            rows.push(["Graphics", p.gpu || "—"]);
                            if (p.lid) rows.push(["Lid close", p.lid]);
                            if (p.sleep) rows.push(["Sleep mode", p.sleep]);
                            for (const k in (p.nvidia_sleep || {})) rows.push([k, p.nvidia_sleep[k]]);
                            return rows;
                        }
                        RowLayout { required property var modelData; spacing: 16
                            Text { text: modelData[0]; color: Colors.muted; font.pixelSize: 14; Layout.preferredWidth: 150 }
                            Text { text: modelData[1]; color: Colors.foreground; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true } }
                    } }
                RowLayout { visible: root.page === "power"; spacing: 8
                    Btn { label: "Refresh"; onClicked: powerP.running = true } }

                // ---------------- Updates & Snapshots
                Head { text: "Updates & Snapshots"; visible: root.page === "updates" }
                Card { visible: root.page === "updates"
                    Text { text: "System status"; color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                    Repeater { model: root.upd.boot_status_lines || []
                        Text { required property string modelData; text: modelData; color: Colors.muted; font.family: "monospace"; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.NoWrap } }
                    Sub { visible: (root.upd.boot_status_lines || []).length === 0; text: updP.running ? "Loading boot status…" : "Boot status is not available." } }
                Card { visible: root.page === "updates"
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Text { text: "Software updates"; color: Colors.foreground; font.pixelSize: 16; font.bold: true; Layout.fillWidth: true }
                        Spinner { active: root.checkingUpdates }
                        Btn { label: "Check for updates"; enabled: !root.checkingUpdates
                              onClicked: { root.checkingUpdates = true; root.say("Checking for updates…", false); updCheckP.running = true; } }
                        Btn { label: "Update now…"; on: true
                              onClicked: root.ask("Update GraphiteOS?", "A terminal opens and runs 'sudo graphite update'. It asks for your password and takes a snapshot before changing anything.", "Update", ["update-start"]) } }
                    Sub { visible: root.updCheck.error !== undefined; text: root.updCheck.error || "" }
                    Sub { visible: root.updCheck.count === 0; text: "Your system is up to date." }
                    Sub { visible: root.updCheck.count > 0; text: root.updCheck.count + " package update(s) available." }
                    Repeater { model: root.updCheck.updates || []
                        Text { required property var modelData; text: modelData.name + "   " + modelData.from + "  →  " + modelData.to; color: Colors.muted; font.pixelSize: 12 } } }
                Card { visible: root.page === "updates"
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Text { text: "Snapshots"; color: Colors.foreground; font.pixelSize: 16; font.bold: true; Layout.fillWidth: true }
                        Btn { label: "Refresh"; onClicked: updP.running = true } }
                    Sub { visible: root.upd.snapshots_available === false; text: "Snapshot list is not available (Snapper needs administrator rights, or this system has no Snapper)." }
                    Sub { visible: root.upd.snapshots_available === true && (root.upd.snapshots || []).length === 0; text: "No snapshots yet." }
                    Sub { text: "Rolling back makes a snapshot the new system root. A safety snapshot of the current state is taken first; reboot afterwards." }
                    Repeater { model: root.upd.snapshots || []
                        RowLayout { required property var modelData; Layout.fillWidth: true; spacing: 12
                            Text { text: "#" + modelData.number; color: root.upd.undo_snapshot === modelData.number ? Colors.accent : Colors.foreground; font.pixelSize: 14; Layout.preferredWidth: 56 }
                            ColumnLayout { Layout.fillWidth: true; spacing: 1
                                Text { text: modelData.description || modelData.type; color: Colors.foreground; font.pixelSize: 13; elide: Text.ElideRight; Layout.fillWidth: true }
                                Text { text: modelData.date + (root.upd.undo_snapshot === modelData.number ? "  ·  before the last update" : ""); color: Colors.muted; font.pixelSize: 11 } }
                            Btn { label: "Roll back…"; danger: true
                                  onClicked: root.ask("Roll back to snapshot #" + modelData.number + "?",
                                                      "Your system root will be replaced by snapshot #" + modelData.number + " (" + (modelData.description || modelData.type) + "). The current state is kept as a safety snapshot. You will be asked for your password, then reboot.",
                                                      "Roll back", ["rollback", modelData.number, "--yes"]) } } } }

                // ---------------- Backups: built-in encrypted backups (graphite-backup + restic)
                Head { text: "Backups"; visible: root.page === "backups" }
                Sub { visible: root.page === "backups"
                      text: "Encrypted, deduplicated backups of your home folder with restic. Files are encrypted on this computer before they are written, so the USB drive, NAS or cloud storage never sees them unencrypted." }
                Empty { visible: root.page === "backups" && root.bk.restic_installed === false
                        text: "restic is not installed. Install it with: sudo pacman -S restic" }
                Card { visible: root.page === "backups"
                    RowLayout { Layout.fillWidth: true; spacing: 10
                        Rectangle {
                            id: bkPill
                            readonly property string state: !root.bk.configured ? "off" : (root.bk.last && root.bk.last.result === "failed" ? "failed"
                                                            : (root.bk.last ? "ok" : "ready"))
                            implicitHeight: 26; implicitWidth: pillText.implicitWidth + 22; radius: 13
                            color: Colors.background; border.width: 1
                            border.color: state === "ok" ? Colors.accent : (state === "failed" ? Colors.red : Colors.overlay)
                            Text { id: pillText; anchors.centerIn: parent; font.pixelSize: 12
                                   color: bkPill.state === "failed" ? Colors.red : (bkPill.state === "ok" ? Colors.accent : Colors.muted)
                                   text: bkPill.state === "off" ? "Not configured" : (bkPill.state === "failed" ? "Last backup failed"
                                         : (bkPill.state === "ok" ? "Protected" : "Ready")) } }
                        Text { text: "Status"; color: Colors.foreground; font.pixelSize: 16; font.bold: true; Layout.fillWidth: true }
                        Spinner { active: bkP.running }
                        Btn { label: "Refresh"; onClicked: { bkP.running = true; bkSnapP.running = root.bk.configured === true; } } }
                    Repeater {
                        model: {
                            const b = root.bk, rows = [];
                            const names = { local: "Local folder / USB drive", sftp: "NAS / server (SFTP)", s3: "Cloud storage (S3 / Cloudflare R2)" };
                            rows.push(["Destination", b.configured ? (names[b.type] || b.type) + "   " + (b.target || "") : "Not set up yet"]);
                            if (b.type === "local" && b.configured) {
                                if (b.target_available === false) rows.push(["Drive", "Not connected or not mounted"]);
                                else if (b.same_filesystem) rows.push(["Drive", "On the same disk as the system (use an external drive)"]);
                            }
                            if (b.last) rows.push(["Last backup", String(b.last.time || "").replace("T", " ").slice(0, 16) + "   " + (b.last.result || "")
                                                   + (b.last.message ? "   " + b.last.message : "")]);
                            else rows.push(["Last backup", "Never"]);
                            if (b.last && b.last.last_verify) rows.push(["Last verify", String(b.last.last_verify.time || "").replace("T", " ").slice(0, 16) + "   " + b.last.last_verify.result]);
                            const s = b.schedule || {};
                            rows.push(["Daily backup", s.enabled ? "On" + (s.next ? "   ·  next " + String(s.next).replace("T", " ").slice(0, 16) : "") : "Off"]);
                            if (b.keep) rows.push(["Kept", b.keep.daily + " daily, " + b.keep.weekly + " weekly, " + b.keep.monthly + " monthly"]);
                            return rows;
                        }
                        RowLayout { required property var modelData; spacing: 16
                            Text { text: modelData[0]; color: Colors.muted; font.pixelSize: 14; Layout.preferredWidth: 150 }
                            Text { text: modelData[1]; color: Colors.foreground; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true } } }
                    Row2 { label: "Daily schedule"
                        Btn { label: "On"; on: !!(root.bk.schedule && root.bk.schedule.enabled); enabled: root.bk.configured === true
                              onClicked: root.act(["backups", "schedule", "enable"], "Enabling daily backups…") }
                        Btn { label: "Off"; on: !(root.bk.schedule && root.bk.schedule.enabled)
                              onClicked: root.act(["backups", "schedule", "disable"], "Disabling daily backups…") } }
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Btn { label: "Back Up Now"; on: true; enabled: root.bk.configured === true && !actP.running
                              onClicked: root.act(["backups", "run"], "Backing up…") }
                        Btn { label: "Verify Integrity"; enabled: root.bk.configured === true && !actP.running
                              onClicked: root.act(["backups", "verify"], "Verifying the backup repository…") }
                        Btn { label: root.bk.configured ? "Configure Target" : "Set Up Backups"
                              onClicked: { root.bkConfigOpen = !root.bkConfigOpen; bkPw.text = ""; bkKey.text = ""; bkSecret.text = ""; } } } }
                Card { visible: root.page === "backups" && root.bkConfigOpen
                    Text { text: "Backup destination"; color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                    Row2 { label: "Type"
                        Repeater { model: [["local", "Local USB / disk"], ["sftp", "NAS (SFTP)"], ["s3", "S3 / Cloudflare R2"]]
                            Btn { required property var modelData; label: modelData[1]; on: root.bkType === modelData[0]
                                  onClicked: root.bkType = modelData[0] } } }
                    Row2 { label: "Destination"
                        Field { id: bkTarget
                                placeholder: root.bkType === "local" ? "/run/media/you/USB/graphite-backup"
                                             : (root.bkType === "sftp" ? "sftp:user@nas.local:/volume1/graphite" : "s3:https://<account>.r2.cloudflarestorage.com/<bucket>") } }
                    Row2 { label: "Encryption password"
                        Field { id: bkPw; secret: true; placeholder: root.bk.configured ? "Leave empty to keep the saved password" : "At least 8 characters; without it the backup cannot be restored" } }
                    Row2 { label: "Access key ID"; visible: root.bkType === "s3"
                        Field { id: bkKey; secret: true; placeholder: "S3 / R2 access key ID" } }
                    Row2 { label: "Secret access key"; visible: root.bkType === "s3"
                        Field { id: bkSecret; secret: true; placeholder: "S3 / R2 secret access key" } }
                    Row2 { label: "Same disk"; visible: root.bkType === "local"
                        Btn { label: root.bkAllowSame ? "Allowed (not recommended)" : "Not allowed"; on: root.bkAllowSame
                              onClicked: root.bkAllowSame = !root.bkAllowSame } }
                    Sub { text: "Keep the password somewhere safe (a password manager or on paper). It is stored only in ~/.config/graphite/backup.env (readable only by you) and is never shown or logged." }
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Btn { label: "Save & Initialize"; on: true
                              onClicked: {
                                  const args = ["backups", "configure", "--type", root.bkType, "--target", bkTarget.text.trim()];
                                  if (root.bkType === "local" && root.bkAllowSame) args.push("--allow-same-filesystem");
                                  let secret = bkPw.text;
                                  if (root.bkType === "s3") secret += "\n" + bkKey.text.trim() + "\n" + bkSecret.text.trim();
                                  bkPw.text = ""; bkKey.text = ""; bkSecret.text = "";
                                  root.bkInitAfter = true;
                                  root.actStdin(args, secret, "Saving the backup destination…");
                              } }
                        Btn { label: "Cancel"; onClicked: { bkPw.text = ""; bkKey.text = ""; bkSecret.text = ""; root.bkConfigOpen = false; } } } }
                Card { visible: root.page === "backups"
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Text { text: "Snapshots"; color: Colors.foreground; font.pixelSize: 16; font.bold: true; Layout.fillWidth: true }
                        Spinner { active: bkSnapP.running }
                        Btn { label: "Refresh"; enabled: root.bk.configured === true; onClicked: bkSnapP.running = true } }
                    Sub { visible: root.bk.configured !== true; text: "Set up a backup destination to see snapshots." }
                    Sub { visible: root.bk.configured === true && root.bkSnaps.error !== undefined; text: root.bkSnaps.error || "" }
                    Sub { visible: root.bk.configured === true && root.bkSnaps.error === undefined && (root.bkSnaps.snapshots || []).length === 0
                          text: bkSnapP.running ? "Loading snapshots…" : "No snapshots yet. Use Back Up Now." }
                    Sub { visible: (root.bkSnaps.snapshots || []).length > 0
                          text: "Restoring always writes into a new folder, never over your current files." }
                    Repeater { model: root.page === "backups" ? (root.bkSnaps.snapshots || []) : []
                        ColumnLayout { id: snapRow; required property var modelData; Layout.fillWidth: true; spacing: 6
                            RowLayout { Layout.fillWidth: true; spacing: 12
                                Text { text: snapRow.modelData.id; color: Colors.accent; font.family: "monospace"; font.pixelSize: 14; Layout.preferredWidth: 80 }
                                ColumnLayout { Layout.fillWidth: true; spacing: 1
                                    Text { text: String(snapRow.modelData.time || "").replace("T", " ").slice(0, 16); color: Colors.foreground; font.pixelSize: 13 }
                                    Text { text: (snapRow.modelData.paths || []).join(", "); color: Colors.muted; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true } }
                                Btn { label: root.bkRestoreId === snapRow.modelData.id ? "Close" : "Restore…"
                                      onClicked: root.bkRestoreId = root.bkRestoreId === snapRow.modelData.id ? "" : snapRow.modelData.id } }
                            RowLayout { visible: root.bkRestoreId === snapRow.modelData.id; Layout.fillWidth: true; spacing: 8
                                Field { id: restoreDir; text: root.bkRestoreDir; placeholder: root.defaultRestoreDir()
                                        onTextChanged: root.bkRestoreDir = text }
                                Btn { label: "Restore"; on: true
                                      onClicked: { const d = (restoreDir.text.trim() || root.defaultRestoreDir());
                                                   root.bkRestoreId = "";
                                                   root.act(["backups", "restore", snapRow.modelData.id, d], "Restoring snapshot " + snapRow.modelData.id + "…"); } } }
                            Sub { visible: root.bkRestoreId === snapRow.modelData.id
                                  text: "Restore preview: snapshot " + snapRow.modelData.id + " → " + (restoreDir.text.trim() || root.defaultRestoreDir()) } } } }

                // ---------------- Theme store: graphite-theme-* packages from the signed Graphite repo
                Head { text: "Theme store"; visible: root.page === "store" }
                Text { visible: root.page === "store"; text: root.store.length ? "Themes from the signed Graphite repo. Installing opens a terminal and asks for your password." : "No store themes found (run sudo pacman -Sy)."
                       color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                Repeater { model: root.store
                    RowLayout { required property var modelData; visible: root.page === "store"; Layout.fillWidth: true; spacing: 16
                        ColumnLayout { Layout.fillWidth: true; spacing: 2
                            Text { text: modelData[0]; color: Colors.foreground; font.pixelSize: 15 }
                            Text { text: modelData[1] || ""; color: Colors.muted; font.pixelSize: 12 } }
                        Btn { visible: modelData[2] !== "installed"; label: "Install"
                              onClicked: { runP.command = ["kitty", "--title", "Graphite: install theme", "sh", "-c", "graphite-theme install " + modelData[0] + " --set; echo; read -r -p 'Press Enter to close' _"]; runP.running = true; root.say("Opening a terminal…", false); } }
                        Btn { visible: modelData[2] === "installed"; label: root.st.theme === modelData[0] ? "In use" : "Use"; on: root.st.theme === modelData[0]
                              onClicked: root.set("theme", modelData[0]) } } }

                // ---------------- Apps: curated list, search across the Arch repos and Flathub (when enabled)
                Head { text: "Apps"; visible: root.page === "apps" }
                RowLayout { visible: root.page === "apps"; Layout.fillWidth: true; spacing: 8
                    Field { id: q; placeholder: "Search apps (Enter)"; onAccepted: root.openApps(text) }
                    Btn { label: "Featured"; onClicked: { q.text = ""; root.openApps(""); } }
                    Btn { label: "Enable Flathub"; onClicked: root.appAction("flathub", "") } }
                Text { visible: root.page === "apps" && root.apps.length === 0; text: appsP.running ? "Loading…" : "No apps found"; color: Colors.muted; font.pixelSize: 13 }
                Repeater { model: root.page === "apps" ? root.apps : []
                    RowLayout { required property var modelData; Layout.fillWidth: true; spacing: 12
                        ColumnLayout { Layout.fillWidth: true; spacing: 1
                            Text { text: modelData[3] + "  ·  " + modelData[2] + (modelData[1] === "flatpak" ? "  ·  Flathub" : ""); color: Colors.foreground; font.pixelSize: 14 }
                            Text { text: modelData[4] || ""; color: Colors.muted; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true } }
                        Btn { label: modelData[5] === "installed" ? "Remove" : "Install"; on: modelData[5] !== "installed"
                              onClicked: root.appAction(modelData[5] === "installed" ? "remove" : "install", modelData[0]) } } }

                // ---------------- About
                Head { text: "About"; visible: root.page === "about" }
                Image { visible: root.page === "about"; source: "file:///usr/share/graphite/branding/graphiteos-lockup.png"
                    sourceSize.height: 64; Layout.preferredHeight: 64; fillMode: Image.PreserveAspectFit }
                Repeater { model: [["os", "System"], ["version", "Graphite config"], ["kernel", "Kernel"], ["host", "Hostname"], ["cpu", "Processor"], ["memory", "Memory"], ["gpu", "Graphics"]]
                    RowLayout { required property var modelData; visible: root.page === "about"; spacing: 16
                        Text { text: modelData[1]; color: Colors.muted; font.pixelSize: 14; Layout.preferredWidth: 150 }
                        Text { text: root.about[modelData[0]] || "—"; color: Colors.foreground; font.pixelSize: 14 } } }

                Item { implicitHeight: 12 }
                }
            }
        }

        // confirmation dialog (rollback, forget network, remove device, disable display, update)
        Rectangle {
            id: scrim
            anchors.fill: parent; visible: root.confirmOpen; color: "#99000000"
            MouseArea { anchors.fill: parent; onClicked: root.confirmOpen = false }
            Rectangle {
                anchors.centerIn: parent; width: Math.min(460, parent.width - 48); implicitHeight: dlgCol.implicitHeight + 40
                radius: 14; color: Colors.surface; border.color: Colors.overlay; border.width: 1
                MouseArea { anchors.fill: parent }
                ColumnLayout { id: dlgCol; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 20 } spacing: 12
                    Text { text: root.confirmTitle; color: Colors.foreground; font.pixelSize: 18; font.bold: true; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { text: root.confirmText; color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    RowLayout { Layout.alignment: Qt.AlignRight; spacing: 8
                        Btn { label: "Cancel"; onClicked: root.confirmOpen = false }
                        Btn { label: root.confirmLabel; danger: true
                              onClicked: { root.confirmOpen = false; root.act(root.confirmCmd, root.confirmLabel + "…"); } } } }
            }
        }
    }
}
