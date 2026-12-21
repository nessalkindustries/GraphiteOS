// Graphite Welcome wizard (first boot / on demand). Five guided steps: welcome, network & display,
// theme & look, hardware & safety check, apps & backups. All system information and actions go
// through graphite-welcome-backend (JSON, strict validation). Run with `graphite-welcome` or
// `graphite welcome`; opened at login with `graphite-welcome --autostart` until marked done.
// Window title "Welcome to Graphite"; IPC target "welcome" (step/next/back/current/quit).
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

ShellRoot {
    id: root
    property int step: 0
    readonly property var steps: ["Welcome", "Network & Display", "Theme & Look", "Hardware & Safety", "Apps & Backups"]
    property var st: ({})
    property bool dontShow: false
    property string msg: ""
    property bool msgError: false

    function parse(text, fallback) { try { return JSON.parse(text); } catch (e) { return fallback; } }
    function say(text, err) { root.msg = text || ""; root.msgError = !!err; }
    function refresh() { if (!statusP.running) statusP.running = true; }
    function complete() { doneP.command = ["graphite-welcome-backend", "complete", "--dont-show-again"]; doneP.running = true; }
    function setDontShow(v) {
        root.dontShow = v;
        markP.command = v ? ["graphite-welcome-backend", "complete", "--dont-show-again"] : ["graphite-welcome-backend", "reset"];
        markP.running = true;
    }
    function finish() { doneP.command = ["graphite-welcome-backend", "complete"]; doneP.running = true; }
    function pill(part) { const p = (root.st || {})[part]; return p && p.summary ? String(p.summary) : "Checking\u2026"; }
    function pillOk(part) {
        const s = root.st || {};
        if (part === "snapper") return !!(s.snapper && s.snapper.available);
        if (part === "printers") return !!(s.printers && s.printers.ready);
        if (part === "fingerprint") return !!(s.fingerprint && s.fingerprint.reader);
        if (part === "secureboot") return !!(s.secureboot && s.secureboot.enabled);
        if (part === "gpu") return !!(s.gpu && s.gpu.wayland);
        if (part === "power") return !!(s.power && s.power.available);
        return false;
    }

    Process { id: statusP; command: ["graphite-welcome-backend", "status", "--json"]; running: true
        property string out: ""
        stdout: StdioCollector { onStreamFinished: statusP.out = this.text }
        onExited: () => {
            const r = root.parse(statusP.out, null);
            if (r && r.ok) { root.st = r; if (r.done) root.dontShow = true; }
            else root.say((r && r.error) || "Could not read the system status", true);
        } }
    Process { id: markP
        property string out: ""
        stdout: StdioCollector { onStreamFinished: markP.out = this.text }
        onExited: () => { const r = root.parse(markP.out, null); root.say(r ? (r.message || r.error) : "", !(r && r.ok)); } }
    Process { id: doneP
        onExited: () => Qt.quit() }
    Process { id: themeP
        property string out: ""
        stdout: StdioCollector { onStreamFinished: themeP.out = this.text }
        onExited: () => {
            const r = root.parse(themeP.out, null);
            root.say(r ? (r.message || r.error) : "Theme change failed", !(r && r.ok));
            root.refresh();
        } }
    Process { id: appP
        property string out: ""
        stdout: StdioCollector { onStreamFinished: appP.out = this.text }
        onExited: () => { const r = root.parse(appP.out, null); if (r) root.say(r.message || r.error || "", !r.ok); } }

    Timer { interval: 15000; running: true; repeat: true; onTriggered: root.refresh() }

    IpcHandler {
        target: "welcome"
        function step(n: int): void { root.step = Math.max(0, Math.min(4, n)); }
        function next(): void { if (root.step < 4) root.step++; }
        function back(): void { if (root.step > 0) root.step--; }
        function current(): string { return root.steps[root.step]; }
        function quit(): void { Qt.quit(); }
    }

    component Btn: Rectangle {
        id: b
        property string label: ""
        property bool on: false
        property bool primary: false
        property bool enabled: true
        signal clicked()
        implicitWidth: Math.max(96, t.implicitWidth + 28); implicitHeight: 36; radius: 9
        opacity: enabled ? 1 : 0.45
        color: (on || primary) ? Colors.accent : (m.containsMouse && enabled ? Colors.overlay : Colors.surface)
        border.color: Colors.overlay; border.width: (on || primary) ? 0 : 1
        Behavior on color { ColorAnimation { duration: 120 } }
        Text { id: t; anchors.centerIn: parent; text: b.label; font.pixelSize: 14
               color: (b.on || b.primary) ? Colors.accentText : Colors.foreground }
        MouseArea { id: m; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: if (b.enabled) b.clicked() }
    }
    component Pill: Rectangle {
        id: p
        property string title: ""
        property string text: ""
        property bool good: false
        Layout.fillWidth: true; implicitHeight: 52; radius: 10; color: Colors.surface
        border.width: 1; border.color: Colors.overlay
        RowLayout { anchors { fill: parent; leftMargin: 14; rightMargin: 14 } spacing: 12
            Rectangle { implicitWidth: 10; implicitHeight: 10; radius: 5; color: p.good ? Colors.accent : Colors.muted }
            Text { text: p.title; color: Colors.foreground; font.pixelSize: 14; font.bold: true; Layout.preferredWidth: 120 }
            Text { text: p.text; color: Colors.muted; font.pixelSize: 13; Layout.fillWidth: true; elide: Text.ElideRight } }
    }
    component Check: RowLayout {
        id: c
        property bool checked: false
        property string label: ""
        signal toggled(bool value)
        spacing: 10
        Rectangle {
            implicitWidth: 22; implicitHeight: 22; radius: 5
            color: c.checked ? Colors.accent : Colors.surface
            border.width: 1; border.color: Colors.accent
            Text { anchors.centerIn: parent; text: "\u2713"; visible: c.checked; color: Colors.accentText; font.pixelSize: 13; font.bold: true }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: c.toggled(!c.checked) } }
        Text { text: c.label; color: Colors.foreground; font.pixelSize: 14
               MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: c.toggled(!c.checked) } }
    }

    FloatingWindow {
        id: win
        title: "Welcome to Graphite"
        implicitWidth: 860; implicitHeight: 640
        color: Colors.background
        onClosed: Qt.quit()

        ColumnLayout {
            anchors { fill: parent; margins: 28 } spacing: 18
            RowLayout { Layout.fillWidth: true; spacing: 14
                Image {   // GraphiteOS logo, as on the bar, the Store and the agent panel
                    // Design 3 mark: white/silver variant on dark themes, dark variant on light themes
                    source: Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"
                                                                 : "file:///usr/share/icons/hicolor/scalable/apps/graphiteos.svg"
                    sourceSize.width: 44; sourceSize.height: 44; Layout.preferredWidth: 44; Layout.preferredHeight: 44
                }
                ColumnLayout { spacing: 2
                    Text { text: "Welcome to Graphite"; color: Colors.foreground; font.family: "Chakra Petch"; font.pixelSize: 26; font.bold: true }
                    Text { text: "Step " + (root.step + 1) + " of 5: " + root.steps[root.step]; color: Colors.muted; font.pixelSize: 13 } } }

            RowLayout { spacing: 8   // step indicator
                Repeater { model: root.steps
                    Rectangle { required property string modelData; required property int index
                        implicitWidth: lbl.implicitWidth + 24; implicitHeight: 28; radius: 14
                        color: index === root.step ? Colors.accent : (index < root.step ? Colors.overlay : Colors.surface)
                        Text { id: lbl; anchors.centerIn: parent; text: (index + 1) + ". " + modelData; font.pixelSize: 12
                               color: index === root.step ? Colors.accentText : Colors.foreground }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.step = index } } } }

            Item { Layout.fillWidth: true; Layout.fillHeight: true
                // 1. Welcome & quick intro
                ColumnLayout { anchors.fill: parent; visible: root.step === 0; spacing: 14
                    Text { text: "Graphite is a fast, private desktop built on Arch Linux and Hyprland, with Btrfs snapshots so you can undo changes."; color: Colors.foreground; font.pixelSize: 16; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { text: "This short tour checks your network and displays, lets you pick a look, checks your hardware and safety features, and points you to apps and backups. You can skip it at any time."; color: Colors.muted; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    GridLayout { columns: 2; columnSpacing: 24; rowSpacing: 8
                        Text { text: "Super+Enter"; color: Colors.accent; font.pixelSize: 14 } ; Text { text: "Terminal"; color: Colors.foreground; font.pixelSize: 14 }
                        Text { text: "Super+D"; color: Colors.accent; font.pixelSize: 14 } ; Text { text: "App launcher"; color: Colors.foreground; font.pixelSize: 14 }
                        Text { text: "Super+I"; color: Colors.accent; font.pixelSize: 14 } ; Text { text: "Graphite Settings"; color: Colors.foreground; font.pixelSize: 14 }
                        Text { text: "Super+K"; color: Colors.accent; font.pixelSize: 14 } ; Text { text: "All keybindings"; color: Colors.foreground; font.pixelSize: 14 } }
                    Item { Layout.fillHeight: true }
                    Check { checked: root.dontShow; label: "Don't show on next login"; onToggled: (v) => root.setDontShow(v) } }

                // 2. Network & Display
                ColumnLayout { anchors.fill: parent; visible: root.step === 1; spacing: 12
                    Text { text: "Connection"; color: Colors.foreground; font.pixelSize: 18; font.bold: true }
                    Pill { title: "Network"
                           text: root.st.network ? String(root.st.network.summary || "") : "Checking\u2026"
                           good: !!(root.st.network && root.st.network.connected) }
                    Text { text: "Connect to Wi-Fi from the control center (Super+A) or Settings > Wi-Fi."; color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { text: "Displays"; color: Colors.foreground; font.pixelSize: 18; font.bold: true; Layout.topMargin: 8 }
                    Pill { title: "Displays"
                           text: root.st.displays ? String(root.st.displays.summary || "") : "Checking\u2026"
                           good: !!(root.st.displays && root.st.displays.available) }
                    RowLayout { spacing: 10
                        Btn { label: "Display scale & refresh rate"
                              onClicked: { appP.command = ["graphite-welcome-backend", "open-app", "displays"]; appP.running = true; } }
                        Btn { label: "Refresh"; onClicked: root.refresh() } }
                    Text { text: "Laptop with a dock? Graphite turns the laptop screen off only when the lid is closed and an external monitor is connected, and turns it back on when the monitor is unplugged."; color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Item { Layout.fillHeight: true } }

                // 3. Theme & Look
                ColumnLayout { anchors.fill: parent; visible: root.step === 2; spacing: 12
                    Text { text: "Pick a look. It changes live across the bar, windows, terminal and this wizard. Change it later with Super+T or Settings > Appearance."; color: Colors.muted; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Flow { Layout.fillWidth: true; spacing: 10
                        Repeater { model: (root.st.theme && root.st.theme.available) ? root.st.theme.available : []
                            Btn { required property string modelData
                                  label: modelData
                                  on: !!(root.st.theme && root.st.theme.current === modelData)
                                  enabled: !themeP.running
                                  onClicked: { themeP.command = ["graphite-welcome-backend", "set-theme", modelData]; themeP.running = true; } } } }
                    Text { text: root.st.theme ? "Current theme: " + root.st.theme.current : ""; color: Colors.muted; font.pixelSize: 13 }
                    Item { Layout.fillHeight: true } }

                // 4. Hardware & Safety Check
                ColumnLayout { anchors.fill: parent; visible: root.step === 3; spacing: 8
                    Pill { title: "Graphics"; text: root.pill("gpu"); good: root.pillOk("gpu") }
                    Pill { title: "Power"; text: root.pill("power"); good: root.pillOk("power") }
                    Pill { title: "Snapshots"; text: root.pill("snapper"); good: root.pillOk("snapper") }
                    Pill { title: "Printers"; text: root.pill("printers"); good: root.pillOk("printers") }
                    Pill { title: "Fingerprint"; text: root.pill("fingerprint"); good: root.pillOk("fingerprint") }
                    Pill { title: "Secure Boot"; text: root.pill("secureboot"); good: root.pillOk("secureboot") }
                    RowLayout { spacing: 10; Layout.topMargin: 4
                        Btn { label: "Refresh"; onClicked: root.refresh() }
                        Btn { label: "Hardware details"
                              onClicked: { appP.command = ["graphite-welcome-backend", "open-app", "hardware"]; appP.running = true; } } }
                    Text { text: "Printers, fingerprint readers and Secure Boot are optional. Command line: graphite hardware status"; color: Colors.muted; font.pixelSize: 12; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Item { Layout.fillHeight: true } }

                // 5. Apps & Backups
                ColumnLayout { anchors.fill: parent; visible: root.step === 4; spacing: 12
                    Text { text: "Get apps and keep your files safe."; color: Colors.foreground; font.pixelSize: 18; font.bold: true }
                    Text { text: "Graphite Store has curated apps and one-click Gaming, Developer and Creator bundles. Every install takes a snapshot first."; color: Colors.muted; font.pixelSize: 14; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    RowLayout { spacing: 10
                        Btn { label: "Open Graphite Store"
                              onClicked: { appP.command = ["graphite-welcome-backend", "open-app", "store"]; appP.running = true; } }
                        Btn { label: "Open Graphite Settings"
                              onClicked: { appP.command = ["graphite-welcome-backend", "open-app", "settings"]; appP.running = true; } }
                        Btn { label: "Backups"
                              onClicked: { appP.command = ["graphite-welcome-backend", "open-app", "backups"]; appP.running = true; } } }
                    Text { text: "Snapshots protect the system; backups protect your personal files. Keep a backup of important files on another disk."; color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Item { Layout.fillHeight: true }
                    Check { checked: root.dontShow; label: "Don't show on next login"; onToggled: (v) => root.setDontShow(v) } }
            }

            RowLayout { Layout.fillWidth: true; spacing: 10
                Btn { label: "Skip"; onClicked: Qt.quit() }
                Text { text: root.msg; color: root.msgError ? Colors.red : Colors.muted; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideRight }
                Btn { label: "Back"; visible: root.step > 0; onClicked: root.step-- }
                Btn { label: root.step < 4 ? "Next" : "Finish"; primary: true
                      onClicked: root.step < 4 ? root.step++ : root.finish() }
            }
        }
    }
}
