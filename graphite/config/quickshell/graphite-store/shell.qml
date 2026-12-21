// Graphite Store: curated Arch (pacman) + Flathub (Flatpak) apps and one-click Gaming, Developer
// and Creator bundles. Every install/remove takes a labelled Btrfs snapshot first (Snapper).
// All package work goes through graphite-store-backend (JSON, strict validation); this window
// never calls pacman, flatpak or snapper itself. Run with `graphite-store` or `graphite store`.
// Window title "Graphite Store"; IPC target "store" (show/quit/category/search).
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

ShellRoot {
    id: root
    property string category: "Featured"
    property string query: ""
    property var items: []
    property var bundles: []
    property bool flatpakAvailable: false
    property bool flathubEnabled: false
    property bool snapshotsAvailable: true
    property bool loaded: false
    property string msg: ""
    property bool msgError: false
    property bool busy: false
    readonly property var nav: [
        ["Featured", "\u{f00a1}"], ["Bundles", "\u{f01ca}"], ["Browsers & Comms", "\u{f059f}"],
        ["Development", "\u{f0ebb}"], ["Gaming", "\u{f0297}"], ["Creative", "\u{f03d8}"],
        ["Utilities", "\u{f0493}"], ["Installed", "\u{f012c}"], ["Search", "\u{f0349}"]
    ]

    // confirmation preview dialog
    property bool confirmOpen: false
    property string confirmAction: "install"
    property string confirmId: ""
    property string confirmName: ""
    property var confirmPlan: ({})
    property bool confirmLoading: false

    function parse(text, fallback) { try { return JSON.parse(text); } catch (e) { return fallback; } }
    function say(text, err) { root.msg = text; root.msgError = !!err; }
    function reload() {
        if (!catP.running) catP.running = true;
        if (!bunP.running) bunP.running = true;
        if (root.category === "Search" && root.query.length >= 2 && !searchP.running) {
            searchP.command = ["graphite-store-backend", "search", root.query]; searchP.running = true;
        }
    }
    function loadCategory(c) {
        root.category = c;
        if (c === "Search") { if (root.query.length >= 2) root.doSearch(root.query); return; }
        catP.command = ["graphite-store-backend", "catalog", "--category", c];
        if (root.query.length && c !== "Bundles") catP.command = catP.command.concat(["--query", root.query]);
        catP.running = true;
    }
    function doSearch(q) {
        root.query = q.trim();
        if (root.query.length < 2) { root.loadCategory(root.category === "Search" ? "Featured" : root.category); return; }
        root.category = "Search";
        searchP.command = ["graphite-store-backend", "search", root.query];
        searchP.running = true;
    }
    function askChange(action, item) {
        root.confirmAction = action; root.confirmId = item.id; root.confirmName = item.name;
        root.confirmPlan = ({}); root.confirmLoading = true; root.confirmOpen = true;
        planP.command = ["graphite-store-backend", "plan", action, String(item.id)];
        planP.running = true;
    }
    function runChange() {
        if (actP.running) return;
        root.confirmOpen = false;
        actP.command = ["graphite-store-backend", root.confirmAction, String(root.confirmId)];
        root.busy = true;
        root.say((root.confirmAction === "install" ? "Installing " : "Removing ") + root.confirmName + "\u2026 (snapshot first)", false);
        actP.running = true;
    }
    function enableFlatpak() {
        if (actP.running) return;
        actP.command = ["graphite-store-backend", "enable-flatpak"];
        root.busy = true; root.say("Enabling Flathub\u2026", false); actP.running = true;
    }
    function glyph(item) {
        if (item.kind === "bundle") return "\u{f01ca}";
        const m = { "Browsers & Comms": "\u{f059f}", "Development": "\u{f0ebb}", "Gaming": "\u{f0297}",
                    "Creative": "\u{f03d8}", "Utilities": "\u{f0493}" };
        return m[item.category] || (item.source === "flatpak" ? "\u{f08c6}" : "\u{f003b}");
    }

    Process { id: catP; command: ["graphite-store-backend", "catalog", "--category", "Featured"]; running: true
        property string out: ""
        stdout: StdioCollector { onStreamFinished: catP.out = this.text }
        onExited: () => {
            const r = root.parse(catP.out, null); root.loaded = true;
            if (r && r.ok) {
                if (root.category !== "Search") root.items = r.items || [];
                root.flatpakAvailable = !!r.flatpak_available; root.flathubEnabled = !!r.flathub_enabled;
                root.snapshotsAvailable = !!r.snapshots_available;
            } else root.say((r && r.error) || "Could not load the app catalog", true);
        } }
    Process { id: bunP; command: ["graphite-store-backend", "bundles"]; running: true
        property string out: ""
        stdout: StdioCollector { onStreamFinished: bunP.out = this.text }
        onExited: () => { const r = root.parse(bunP.out, null); if (r && r.ok) root.bundles = r.bundles || []; } }
    Process { id: searchP
        property string out: ""
        stdout: StdioCollector { onStreamFinished: searchP.out = this.text }
        onExited: () => {
            const r = root.parse(searchP.out, null);
            if (r && r.ok) { root.items = r.items || []; root.say((r.notes || []).join(" "), false); }
            else root.say((r && r.error) || "Search failed", true);
        } }
    Process { id: planP
        property string out: ""
        stdout: StdioCollector { onStreamFinished: planP.out = this.text }
        onExited: () => {
            const r = root.parse(planP.out, null); root.confirmLoading = false;
            if (r && r.ok) root.confirmPlan = r.plan || {};
            else { root.confirmOpen = false; root.say((r && r.error) || "Could not prepare the preview", true); }
        } }
    Process { id: actP
        property string out: ""
        property string err: ""
        stdout: StdioCollector { onStreamFinished: actP.out = this.text }
        stderr: StdioCollector { onStreamFinished: actP.err = this.text }
        onExited: () => {
            const r = root.parse(actP.out, null); root.busy = false;
            if (r && r.ok) root.say(r.message || "Done", false);
            else root.say((r && r.error) || actP.err.trim() || "The action failed", true);
            actP.out = ""; actP.err = "";
            root.reload();
            if (root.category !== "Search") root.loadCategory(root.category);
        } }

    Timer { id: searchTimer; interval: 350; onTriggered: root.doSearch(searchField.text) }

    IpcHandler {
        target: "store"
        function category(name: string): void { root.loadCategory(name); }
        function search(q: string): void { searchField.text = q; root.doSearch(q); }
        function current(): string { return root.category; }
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
    component Badge: Rectangle {
        property string label: ""
        property bool accent: false
        implicitWidth: bt.implicitWidth + 14; implicitHeight: 20; radius: 10
        color: accent ? Colors.accent : Colors.overlay
        Text { id: bt; anchors.centerIn: parent; text: parent.label; font.pixelSize: 11; font.bold: true
               color: parent.accent ? Colors.accentText : Colors.foreground }
    }
    component Spinner: Text {
        property bool active: false
        visible: active
        text: "\u{f051f}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 16; color: Colors.accent
        NumberAnimation on rotation { running: active; loops: Animation.Infinite; from: 0; to: 360; duration: 900 }
    }

    FloatingWindow {
        id: win
        title: "Graphite Store"
        implicitWidth: 1040; implicitHeight: 680
        color: Colors.background
        onClosed: Qt.quit()

        RowLayout {
            anchors.fill: parent; spacing: 0
            Rectangle {   // sidebar
                Layout.fillHeight: true; Layout.preferredWidth: 220; color: Colors.surface
                ColumnLayout {
                    anchors { fill: parent; margins: 12 } spacing: 3
                    RowLayout { Layout.bottomMargin: 10; spacing: 8
                        Image {   // GraphiteOS logo, as on the bar and the agent panel
                            // Design 3 mark: white/silver variant on dark themes, dark variant on light themes
                            source: Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"
                                                                         : "file:///usr/share/icons/hicolor/scalable/apps/graphiteos.svg"
                            sourceSize.width: 22; sourceSize.height: 22; Layout.preferredWidth: 22; Layout.preferredHeight: 22
                        }
                        Text { text: "Graphite Store"; color: Colors.foreground; font.pixelSize: 15; font.bold: true } }
                    Repeater {
                        model: root.nav
                        Rectangle {
                            id: navItem
                            required property var modelData
                            Layout.fillWidth: true; implicitHeight: 36; radius: 8
                            color: root.category === navItem.modelData[0] ? Colors.overlay : (nm.containsMouse ? Colors.background : "transparent")
                            Behavior on color { ColorAnimation { duration: 120 } }
                            RowLayout { anchors { fill: parent; leftMargin: 12; rightMargin: 8 } spacing: 10
                                Text { text: navItem.modelData[1]; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 15
                                       color: root.category === navItem.modelData[0] ? Colors.accent : Colors.muted }
                                Text { text: navItem.modelData[0]; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight
                                       color: root.category === navItem.modelData[0] ? Colors.accent : Colors.foreground } }
                            MouseArea { id: nm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.loadCategory(navItem.modelData[0]) }
                        }
                    }
                    Item { Layout.fillHeight: true }
                    ColumnLayout { Layout.fillWidth: true; spacing: 4
                        Text { text: root.snapshotsAvailable ? "\u{f0132}  Snapshot before every change" : "No Snapper snapshots on this system"
                               font.family: "JetBrainsMono Nerd Font"; color: Colors.muted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                        Btn { visible: !root.flathubEnabled; label: root.flatpakAvailable ? "Enable Flathub" : "Enable Flatpak"
                              Layout.fillWidth: true; enabled: !root.busy; onClicked: root.enableFlatpak() } }
                    RowLayout { Layout.fillWidth: true; spacing: 6
                        Spinner { active: root.busy || catP.running || searchP.running }
                        Text { text: root.msg; color: root.msgError ? Colors.red : Colors.muted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; maximumLineCount: 4; elide: Text.ElideRight } }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0
                RowLayout {
                    Layout.fillWidth: true; Layout.leftMargin: 24; Layout.rightMargin: 24; Layout.topMargin: 20; spacing: 12
                    Text { text: root.category === "Search" ? "Results for \u201c" + root.query + "\u201d" : root.category
                           color: Colors.foreground; font.pixelSize: 22; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                    Rectangle {
                        Layout.preferredWidth: 320; implicitHeight: 36; radius: 8; color: Colors.surface
                        border.color: searchField.activeFocus ? Colors.accent : Colors.overlay; border.width: 1
                        RowLayout { anchors { fill: parent; leftMargin: 10; rightMargin: 10 } spacing: 8
                            Text { text: "\u{f0349}"; font.family: "JetBrainsMono Nerd Font"; color: Colors.muted; font.pixelSize: 14 }
                            TextInput {
                                id: searchField
                                Layout.fillWidth: true; color: Colors.foreground; font.pixelSize: 14; clip: true
                                onTextChanged: searchTimer.restart()
                                onAccepted: { searchTimer.stop(); root.doSearch(text); }
                                Keys.onEscapePressed: { text = ""; root.query = ""; root.loadCategory("Featured"); }
                                Text { visible: !searchField.text.length; anchors.verticalCenter: parent.verticalCenter
                                       text: "Search apps (Arch + Flathub)"; color: Colors.muted; font.pixelSize: 14 } }
                        }
                    }
                }

                Flickable {
                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                    contentHeight: grid.implicitHeight + 40
                    ColumnLayout {
                        id: grid
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 24 } spacing: 14

                        // ---------------- Bundles page: big bundle cards
                        Repeater {
                            model: root.category === "Bundles" ? root.bundles : []
                            Rectangle {
                                id: bc
                                required property var modelData
                                Layout.fillWidth: true; implicitHeight: bcCol.implicitHeight + 32; radius: 14
                                color: Colors.surface; border.color: Colors.overlay; border.width: 1
                                ColumnLayout { id: bcCol; anchors { fill: parent; margins: 16 } spacing: 10
                                    RowLayout { Layout.fillWidth: true; spacing: 12
                                        Rectangle { width: 48; height: 48; radius: 12; color: Colors.overlay
                                            Text { anchors.centerIn: parent; text: "\u{f01ca}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 22; color: Colors.accent } }
                                        ColumnLayout { Layout.fillWidth: true; spacing: 2
                                            RowLayout { spacing: 8
                                                Text { text: bc.modelData.name + " bundle"; color: Colors.foreground; font.pixelSize: 18; font.bold: true }
                                                Badge { label: bc.modelData.installed_count + " / " + bc.modelData.total_count + " installed"
                                                        accent: bc.modelData.installed } }
                                            Text { text: bc.modelData.summary; color: Colors.muted; font.pixelSize: 13 } }
                                        Btn { label: bc.modelData.installed ? "Installed" : "Install bundle"; on: !bc.modelData.installed
                                              enabled: !bc.modelData.installed && !root.busy
                                              onClicked: root.askChange("install", bc.modelData) } }
                                    Text { text: bc.modelData.description; color: Colors.muted; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                    Rectangle { Layout.fillWidth: true; implicitHeight: 6; radius: 3; color: Colors.overlay
                                        Rectangle { height: 6; radius: 3; color: Colors.accent
                                            width: parent.width * (bc.modelData.total_count ? bc.modelData.installed_count / bc.modelData.total_count : 0)
                                            Behavior on width { NumberAnimation { duration: 200 } } } }
                                    Flow { Layout.fillWidth: true; spacing: 6
                                        Repeater { model: bc.modelData.packages || []
                                            Rectangle { required property var modelData
                                                implicitWidth: pk.implicitWidth + 18; implicitHeight: 24; radius: 12
                                                color: modelData.installed ? Colors.accent : Colors.background; border.color: Colors.overlay
                                                Text { id: pk; anchors.centerIn: parent; font.pixelSize: 12
                                                       text: (parent.modelData.installed ? "\u2713 " : "") + parent.modelData.name
                                                       color: parent.modelData.installed ? Colors.accentText : Colors.foreground } } } }
                                }
                            }
                        }

                        // ---------------- app cards (Featured shows bundles first too)
                        GridLayout {
                            visible: root.category !== "Bundles"
                            Layout.fillWidth: true
                            columns: width > 760 ? 2 : 1
                            columnSpacing: 14; rowSpacing: 14
                            Repeater {
                                model: root.category === "Featured" ? root.bundles : []
                                Rectangle {
                                    id: fb
                                    required property var modelData
                                    Layout.fillWidth: true; implicitHeight: 118; radius: 12
                                    color: Colors.surface; border.color: Colors.accent; border.width: 1
                                    RowLayout { anchors { fill: parent; margins: 14 } spacing: 12
                                        Rectangle { width: 52; height: 52; radius: 12; color: Colors.overlay
                                            Text { anchors.centerIn: parent; text: "\u{f01ca}"; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 22; color: Colors.accent } }
                                        ColumnLayout { Layout.fillWidth: true; spacing: 3
                                            RowLayout { spacing: 8
                                                Text { text: fb.modelData.name + " bundle"; color: Colors.foreground; font.pixelSize: 16; font.bold: true }
                                                Badge { label: "Bundle" } }
                                            Text { text: fb.modelData.summary; color: Colors.muted; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                                            Text { text: fb.modelData.installed_count + " / " + fb.modelData.total_count + " installed"; color: Colors.accent; font.pixelSize: 12 } }
                                        Btn { label: fb.modelData.installed ? "Installed" : "Install"; on: !fb.modelData.installed
                                              enabled: !fb.modelData.installed && !root.busy
                                              onClicked: root.askChange("install", fb.modelData) } }
                                }
                            }
                            Repeater {
                                model: root.category !== "Bundles" ? root.items.filter(i => i.kind !== "bundle") : []
                                Rectangle {
                                    id: card
                                    required property var modelData
                                    Layout.fillWidth: true; implicitHeight: 118; radius: 12
                                    color: Colors.surface; border.color: ch.containsMouse ? Colors.accent : Colors.overlay; border.width: 1
                                    Behavior on border.color { ColorAnimation { duration: 120 } }
                                    HoverHandler { id: ch }
                                    RowLayout { anchors { fill: parent; margins: 14 } spacing: 12
                                        Rectangle { width: 52; height: 52; radius: 12; color: Colors.overlay
                                            Image {
                                                id: appIcon
                                                anchors.centerIn: parent; width: 36; height: 36
                                                source: card.modelData.icon ? "image://icon/" + card.modelData.icon : ""
                                                sourceSize.width: 36; sourceSize.height: 36
                                                visible: status === Image.Ready }
                                            Text { anchors.centerIn: parent; visible: !appIcon.visible; text: root.glyph(card.modelData)
                                                   font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 22; color: Colors.accent } }
                                        ColumnLayout { Layout.fillWidth: true; spacing: 3
                                            RowLayout { spacing: 8
                                                Text { text: card.modelData.name; color: Colors.foreground; font.pixelSize: 16; font.bold: true; elide: Text.ElideRight; Layout.maximumWidth: 220 }
                                                Badge { label: card.modelData.source_label || (card.modelData.source === "flatpak" ? "Flatpak" : "Arch") }
                                                Badge { visible: !!card.modelData.installed; label: "Installed"; accent: true } }
                                            Text { text: card.modelData.summary || ""; color: Colors.muted; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                                            Text { text: card.modelData.package; color: Colors.muted; font.pixelSize: 11; font.family: "monospace"; elide: Text.ElideRight; Layout.fillWidth: true } }
                                        ColumnLayout { spacing: 6
                                            Btn { visible: !card.modelData.installed; label: "Install"; on: true; enabled: !root.busy
                                                  onClicked: root.askChange("install", card.modelData) }
                                            Btn { visible: !!card.modelData.installed; label: "Remove"; danger: true; enabled: !root.busy
                                                  onClicked: root.askChange("remove", card.modelData) } }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            visible: root.loaded && root.category !== "Bundles" && root.items.filter(i => i.kind !== "bundle").length === 0
                                     && root.category !== "Featured"
                            Layout.fillWidth: true; implicitHeight: 64; radius: 12; color: Colors.surface; border.color: Colors.overlay
                            Text { anchors.centerIn: parent; color: Colors.muted; font.pixelSize: 14
                                   text: root.category === "Installed" ? "None of the curated apps are installed yet." : "No apps found." } }
                    }
                }
            }
        }

        // confirmation preview dialog: shows the snapshot notice and the exact commands
        Rectangle {
            id: scrim
            anchors.fill: parent; visible: root.confirmOpen; color: "#99000000"
            MouseArea { anchors.fill: parent; onClicked: root.confirmOpen = false }
            Rectangle {
                anchors.centerIn: parent; width: Math.min(540, parent.width - 48); implicitHeight: dlgCol.implicitHeight + 40
                radius: 14; color: Colors.surface; border.color: Colors.overlay; border.width: 1
                MouseArea { anchors.fill: parent }
                ColumnLayout { id: dlgCol; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 20 } spacing: 12
                    RowLayout { spacing: 10
                        Image {   // Design 3 mark: white/silver on dark themes, dark on light themes
                            source: Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"
                                                                         : "file:///usr/share/icons/hicolor/scalable/apps/graphiteos.svg"
                            sourceSize.width: 22; sourceSize.height: 22; Layout.preferredWidth: 22; Layout.preferredHeight: 22 }
                        Text { text: (root.confirmAction === "install" ? "Install " : "Remove ") + root.confirmName + "?"
                               color: Colors.foreground; font.pixelSize: 18; font.bold: true; wrapMode: Text.Wrap; Layout.fillWidth: true } }
                    Text { visible: root.confirmLoading; text: "Preparing preview\u2026"; color: Colors.muted; font.pixelSize: 13 }
                    Rectangle {
                        Layout.fillWidth: true; visible: !root.confirmLoading; radius: 10; color: Colors.background
                        border.color: Colors.accent; border.width: 1; implicitHeight: snapText.implicitHeight + 20
                        Text { id: snapText; anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                               wrapMode: Text.Wrap; font.pixelSize: 13; color: Colors.foreground
                               text: root.confirmPlan.snapshot_label
                                     ? (root.confirmPlan.snapshots_available
                                        ? "A Btrfs snapshot \u201c" + root.confirmPlan.snapshot_label + "\u201d is taken first. If it fails, nothing changes. You can undo later with Settings > Updates & Snapshots or graphite rollback."
                                        : "This system has no Snapper snapshots, so no undo point will be taken.")
                                     : "Nothing to do: " + (root.confirmAction === "install" ? "everything is already installed." : "it is not installed.") } }
                    Text { visible: !root.confirmLoading && (root.confirmPlan.packages || []).length > 0
                           text: (root.confirmAction === "install" ? "Will install: " : "Will remove: ") + (root.confirmPlan.packages || []).map(p => p.name).join(", ")
                           color: Colors.foreground; font.pixelSize: 13; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { visible: !root.confirmLoading && (root.confirmPlan.already || []).length > 0
                           text: (root.confirmAction === "install" ? "Already installed (skipped): " : "Not installed (skipped): ") + (root.confirmPlan.already || []).map(p => p.name).join(", ")
                           color: Colors.muted; font.pixelSize: 12; wrapMode: Text.Wrap; Layout.fillWidth: true }
                    Text { visible: !root.confirmLoading && (root.confirmPlan.commands || []).length > 0
                           text: (root.confirmPlan.commands || []).join("\n"); color: Colors.muted; font.family: "monospace"; font.pixelSize: 11
                           wrapMode: Text.WrapAnywhere; Layout.fillWidth: true }
                    Text { visible: !root.confirmLoading && (root.confirmPlan.commands || []).some(c => c.indexOf("pkexec") === 0)
                           text: "You will be asked for your password."; color: Colors.muted; font.pixelSize: 12 }
                    RowLayout { Layout.alignment: Qt.AlignRight; spacing: 8
                        Btn { label: "Cancel"; onClicked: root.confirmOpen = false }
                        Btn { label: root.confirmAction === "install" ? "Install" : "Remove"; on: root.confirmAction === "install"
                              danger: root.confirmAction === "remove"
                              enabled: !root.confirmLoading && (root.confirmPlan.packages || []).length > 0
                              onClicked: root.runChange() } } }
            }
        }
    }
}
