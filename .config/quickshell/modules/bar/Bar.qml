pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower
import Quickshell.Widgets

import "../common"

Scope {
    id: barScope

    signal launcherRequested
    signal powermenuRequested

    readonly property color bg: Theme.bg
    readonly property color fg: Theme.fg
    readonly property color urgent: Theme.urgent

    readonly property string nerdFont: Theme.nerdFont
    readonly property string monoFont: Theme.monoFont

    // ── Shared metrics ─────────────────────────────────────────────────
    // Collected once in the scope; every bar binds to the same values.
    property var activeRedroids: []
    property string bwValue: "000.0"
    property string bwUnit: "KB"
    property double _prevRx: -1
    property double _prevTx: -1
    property double _prevBwTime: 0
    property int cpuUsage: 0
    property double _prevIdle: -1
    property double _prevTotal: -1
    property int wifiSignal: -1
    property bool wifiConnected: false
    property string wifiIface: ""
    property var wifiDevice: null
    property string bilalText: ""
    property string bilalMinute: ""
    property string kbLayout: ""
    readonly property bool kbLayoutReady: kbLayout !== ""
    property int kbTries: 0
    property string submapName: ""
    property int _hyprTick: 0
    property bool clockAlt: false

    property int metricsIntervalMs: 1000
    property int wirelessIntervalMs: 2000
    property int redroidIntervalMs: 15000
    property int bilalNotifyDurationMs: 30000
    property string bilalScriptPath: "~/Scripts/bilal.sh"

    SystemClock {
        id: sysClock
        precision: barScope.clockAlt ? SystemClock.Seconds : SystemClock.Minutes
    }

    // ── Hyprland events ────────────────────────────────────────────────
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            // None of these change anything the bar renders.
            const n = event.name;
            if (n === "windowtitle" || n === "activewindowv2" || n === "openlayer" || n === "closelayer")
                return;
            barScope._hyprTick++;
            if (event.name === "submap") {
                barScope.submapName = event.data;
            } else if (event.name === "activelayout") {
                const parts = event.data.split(",");
                if (parts.length >= 2 && parts[0] === "kanata") {
                    let full = parts.slice(1).join(",").trim();
                    if (full.length > 3)
                        full = barScope.shortForLayout(full);
                    barScope.kbLayout = full;
                }
            } else if (n === "monitoradded") {
                // A compositor restart resets layouts, so re-read the keymap.
                if (!kbProc.running)
                    kbProc.running = true;
            }
        }
    }

    function shortForLayout(full) {
        const m = full.toLowerCase();
        if (m.includes("english"))
            return "EN";
        if (m.includes("arabic"))
            return "AR";
        return full.slice(0, 2).toUpperCase();
    }

    // Cycle the keymap through Hyprland's Lua dispatcher: no process fork, and
    // classic dispatchers (switchxkblayout) are unavailable in Lua config mode.
    function cycleKbLayout() {
        Hyprland.dispatch("function() for _,d in ipairs(hl.get_devices()) do if d.name == \"kanata\" then " + "local l = {} for s in tostring(d.layout):gmatch(\"[^,]+\") do l[#l+1] = s end " + "if #l > 1 then local i = ((d.active_layout_index or 0) + 1) % #l + 1 " + "table.insert(l, 1, table.remove(l, i)) " + "hl.device({ name = d.name, kb_layout = table.concat(l, \",\") }) end end end end");
    }

    Process {
        id: kbProc
        command: ["hyprctl", "-j", "devices"]
        running: true
        onExited: {
            // hyprctl can run before Hyprland (or the kanata keyboard) is ready.
            if (barScope.kbLayout !== "" || barScope.kbTries >= 6)
                return;
            barScope.kbTries++;
            kbRetry.restart();
        }
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let d;
                try {
                    d = JSON.parse(String(text || ""));
                } catch (e) {
                    return;
                }
                const kbs = d.keyboards || [];
                let kb = null;
                for (let i = 0; i < kbs.length; i++)
                    if (kbs[i].name === "kanata") {
                        kb = kbs[i];
                        break;
                    }
                if (!kb)
                    return;
                const layout = String(kb.layout || "").split(",");
                const idx = kb.active_layout_index || 0;
                let v = (idx < layout.length && layout[idx]) ? layout[idx] : (kb.active_keymap || "");
                v = v.trim().toLowerCase();
                if (v === "us")
                    v = "EN";
                else if (v === "eg")
                    v = "AR";
                else if (v.length > 3)
                    v = barScope.shortForLayout(v);
                else
                    v = v.toUpperCase();
                barScope.kbLayout = v;
            }
        }
    }
    Timer {
        id: kbRetry
        interval: 1500
        onTriggered: kbProc.running = true
    }

    // ── Bandwidth + CPU (one 1s tick feeds both) ───────────────────────
    Timer {
        interval: barScope.metricsIntervalMs
        running: true
        repeat: true
        onTriggered: {
            netDevFile.reload();
            cpuFile.reload();
        }
    }
    FileView {
        id: netDevFile
        path: "/proc/net/dev"
        onLoaded: barScope.updateBandwidth()
    }
    function updateBandwidth() {
        const lines = String(netDevFile.text() || "").split("\n");
        let rx = 0;
        let tx = 0;
        for (let i = 2; i < lines.length; i++) {
            const idx = lines[i].indexOf(":");
            if (idx < 0)
                continue;
            if (!barScope.countsIface(lines[i].slice(0, idx).trim()))
                continue;
            const parts = lines[i].slice(idx + 1).trim().split(/\s+/);
            if (parts.length < 9)
                continue;
            rx += parseFloat(parts[0]);
            tx += parseFloat(parts[8]);
        }
        const now = Date.now();
        const dt = barScope._prevBwTime > 0 ? Math.max(0.2, (now - barScope._prevBwTime) / 1000) : 1;
        if (barScope._prevRx >= 0) {
            const drx = rx - barScope._prevRx;
            const dtx = tx - barScope._prevTx;
            const total = Math.max(0, drx + dtx) / dt;
            let num;
            let unit;
            if (total < 1024 * 1024) {
                num = (total / 1024).toFixed(1);
                unit = "KB";
            } else if (total < 1024 * 1024 * 1024) {
                num = (total / (1024 * 1024)).toFixed(1);
                unit = "MB";
            } else {
                num = (total / (1024 * 1024 * 1024)).toFixed(1);
                unit = "GB";
            }
            if (total >= 1024 * 1000 && total < 1024 * 1024) {
                num = "1.0";
                unit = "MB";
            } else if (total >= 1024 * 1024 * 1000 && total < 1024 * 1024 * 1024) {
                num = "1.0";
                unit = "GB";
            }
            barScope.bwValue = num.padStart(5, "0");
            barScope.bwUnit = unit;
        }
        barScope._prevRx = rx;
        barScope._prevTx = tx;
        barScope._prevBwTime = now;
    }

    // Skip loopback, bridges and tunnels: physical links already count their
    // traffic, so counting the overlay would double it.
    function countsIface(name) {
        return !/^(lo|docker|veth|br-|virbr|vnet|tun|tap|wg|zt|tailscale|nordlynx|gre|sit|ip6tnl|dummy|vmnet|vboxnet|waydroid|podman|redroid)/.test(name);
    }

    // ── CPU ────────────────────────────────────────────────────────────
    FileView {
        id: cpuFile
        path: "/proc/stat"
        onLoaded: barScope.updateCpu()
    }
    function updateCpu() {
        const raw = String(cpuFile.text() || "");
        const nl = raw.indexOf("\n");
        const first = nl < 0 ? raw : raw.slice(0, nl);
        const parts = first.trim().split(/\s+/);
        if (parts.length < 9)
            return;
        const v = parts.slice(1, 9).map(function (x) {
            return parseFloat(x);
        });
        const idle = v[3] + v[4];
        const total = v.reduce(function (a, b) {
            return a + b;
        }, 0);
        if (barScope._prevIdle >= 0) {
            const dIdle = idle - barScope._prevIdle;
            const dTotal = total - barScope._prevTotal;
            if (dTotal > 0)
                barScope.cpuUsage = Math.round(100 * (1 - dIdle / dTotal));
        }
        barScope._prevIdle = idle;
        barScope._prevTotal = total;
    }

    // ── Wi-Fi signal ───────────────────────────────────────────────────
    // NetworkManager only exposes whether the link is up; the driver's live
    // quality is read in-process from /proc so no subprocess is spawned.
    Instantiator {
        model: Networking.devices
        delegate: Connections {
            required property var modelData
            target: modelData
            Component.onCompleted: barScope.syncWifi()
            function onConnectedChanged() {
                barScope.syncWifi();
            }
            function onStateChanged() {
                barScope.syncWifi();
            }
            function onNameChanged() {
                barScope.syncWifi();
            }
        }
    }
    Timer {
        interval: barScope.wirelessIntervalMs
        running: true
        repeat: true
        onTriggered: wirelessFile.reload()
    }
    FileView {
        id: wirelessFile
        path: "/proc/net/wireless"
        printErrors: false
        onLoaded: barScope.updateWireless()
    }
    function syncWifi() {
        const ds = Networking.devices.values;
        let dev = null;
        for (let i = 0; i < ds.length; i++) {
            if (ds[i].type === DeviceType.Wifi && ds[i].connected) {
                dev = ds[i];
                break;
            }
        }
        barScope.wifiDevice = dev;
        const up = dev !== null;
        if (barScope.wifiConnected !== up)
            barScope.wifiConnected = up;
        if (!up) {
            barScope.wifiIface = "";
            barScope.wifiSignal = -1;
            return;
        }
        barScope.wifiIface = String(dev.name || "");
        barScope.updateWireless();
    }
    function updateWireless() {
        if (!barScope.wifiConnected) {
            barScope.wifiSignal = -1;
            return;
        }
        const iface = barScope.wifiIface;
        const lines = String(wirelessFile.text() || "").split("\n");
        let sig = -1;
        for (let i = 2; i < lines.length; i++) {
            const parts = lines[i].trim().split(/\s+/);
            if (parts.length < 3)
                continue;
            // Match the interface NetworkManager reports, not just the first line.
            if (iface !== "" && parts[0].replace(/:$/, "") !== iface)
                continue;
            if (parts[2].indexOf(".") < 0)
                continue;
            const q = parseInt(parts[2]);
            if (isNaN(q))
                continue;
            sig = Math.floor(Math.max(0, Math.min(70, q)) * 100 / 70);
            break;
        }
        // Drivers without the wireless extensions still exist; fall back to NM.
        if (sig < 0)
            sig = barScope.nmSignal();
        barScope.wifiSignal = sig;
    }
    function nmSignal() {
        const dev = barScope.wifiDevice;
        if (!dev)
            return -1;
        const nets = dev.networks.values;
        for (let i = 0; i < nets.length; i++) {
            if (!nets[i].connected)
                continue;
            const s = nets[i].signalStrength;
            if (typeof s === "number" && !isNaN(s))
                return Math.max(0, Math.min(100, Math.round(s)));
        }
        return -1;
    }

    // ── Bilal ──────────────────────────────────────────────────────────
    // Refresh on the wall-clock minute. Keyed on the minute, not the second,
    // so a clock precision change never looks like a new minute.
    Component.onCompleted: barScope.bilalMinute = Qt.formatDateTime(new Date(), "yyyyMMddhhmm")
    Connections {
        target: sysClock
        function onDateChanged() {
            const key = Qt.formatDateTime(sysClock.date, "yyyyMMddhhmm");
            if (key === barScope.bilalMinute)
                return;
            barScope.bilalMinute = key;
            bilalProc.running = true;
        }
    }
    Process {
        id: bilalProc
        running: true
        command: ["sh", "-c", barScope.bilalScriptPath + " -r 2>/dev/null || echo ''"]
        stdout: SplitParser {
            onRead: function (data) {
                barScope.bilalText = data.trim();
            }
        }
    }
    Process {
        id: bilalNotifyProc
        command: ["sh", "-c", "notify-send -t " + barScope.bilalNotifyDurationMs + " \"$(" + barScope.bilalScriptPath + " -a 2>/dev/null)\""]
    }

    // ── Redroid ────────────────────────────────────────────────────────
    Timer {
        interval: barScope.redroidIntervalMs
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            redroidTcp4.reload();
            redroidTcp6.reload();
        }
    }
    FileView {
        id: redroidTcp4
        path: "/proc/net/tcp"
        onLoaded: barScope.updateRedroids()
    }
    FileView {
        id: redroidTcp6
        path: "/proc/net/tcp6"
        printErrors: false
        onLoaded: barScope.updateRedroids()
    }
    function redroidPorts(text, ports) {
        const lines = String(text || "").split("\n");
        for (let i = 1; i < lines.length; i++) {
            const parts = lines[i].trim().split(/\s+/);
            if (parts.length < 4 || parts[3] !== "0A")
                continue;
            const colon = parts[1].lastIndexOf(":");
            if (colon < 0)
                continue;
            const port = parseInt(parts[1].slice(colon + 1), 16);
            if (port >= 5512 && port <= 5515)
                ports[port - 5500] = true;
        }
    }
    function updateRedroids() {
        const ports = ({});
        barScope.redroidPorts(redroidTcp4.text(), ports);
        barScope.redroidPorts(redroidTcp6.text(), ports);
        const out = [];
        for (let v = 12; v <= 15; v++)
            if (ports[v])
                out.push({
                    version: v,
                    port: 5500 + v
                });
        if (JSON.stringify(out) !== JSON.stringify(barScope.activeRedroids))
            barScope.activeRedroids = out;
    }

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: bar
            required property var modelData
            screen: modelData

            anchors {
                top: true
                left: true
                right: true
            }
            implicitHeight: bar.barHeight
            exclusiveZone: bar.barExclusiveZone
            color: "transparent"

            property int barHeight: Theme.barHeight
            property int barExclusiveZone: Theme.barHeight

            property int pLauncherLeft: 8
            property int mLauncherRight: 8
            property int mWorkspacesOuterPad: 8
            property int pWorkspacesBtnPad: 4
            property int mWorkspacesGap: 4
            property int mSubmapPad: 6
            property int pSubmapInnerPad: 8
            property int mWindowPad: 8
            property int mSepPad: 8
            property int mBandwidthPad: 5
            property int pBandwidthUnitGap: 2
            property int pBandwidthIconGap: 5
            property int mLanguagePad: 5
            property int pLanguageIconGap: 5
            property int mCpuPad: 5
            property int pCpuIconGap: 5
            property int mVolumePad: 5
            property int pVolumeIconGap: 5
            property int mBatteryPad: 5
            property int pBatteryIconGap: 5
            property int mNetworkPad: 5
            property int pNetworkIconGap: 5
            property int mTrayOuterPad: 5
            property int pTrayIconGap: 5
            property int mPowermenuLeft: 5
            property int pPowermenuRight: 8

            property int fontSizeText: 12
            property int fontSizeLauncherIcon: 14
            property int fontSizeWorkspaceIcon: 12
            property int fontSizePowermenuIcon: 14
            property int fontSizeLanguageIcon: 14
            property int fontSizeCpuIcon: 15
            property int fontSizeNetworkIcon: 13
            property int trayIconSize: 14

            property real bandwidthIconVerticalOffset: 0
            property real bandwidthTextVerticalOffset: 0
            property real languageIconVerticalOffset: 0
            property real languageTextVerticalOffset: 0.3
            property real cpuIconVerticalOffset: 1
            property real cpuTextVerticalOffset: 0
            property real volumeIconVerticalOffset: 1
            property real volumeTextVerticalOffset: 0
            property real batteryIconVerticalOffset: 0.6
            property real batteryTextVerticalOffset: 0
            property real networkContainerVerticalOffset: 0.6
            property real networkIconVerticalOffset: 0.5
            property real networkTextVerticalOffset: 0

            property var screenshotCmd: ["flameshot", "gui"]
            property var systemMonitorCmd: ["kitty", "-e", "--hold", "btm"]
            property var nmtuiCmd: ["kitty", "-e", "--hold", "nmtui"]

            property int windowTitleMaxWidth: 260
            property var windowTitleRewrites: ({
                    "brave-hnpfjngllnobngcgfapefoaidbinmjnm-Default": "whatsapp-web",
                    "brave-translate.google.com.eg__-Default": "brave-translate"
                })

            property var workspacePersistentIds: [1, 2, 3, 4, 5, 6, 7, 8, 9]
            property int workspaceUrgentWidth: 40
            property int workspaceUrgentRadius: 4

            Rectangle {
                anchors.fill: parent
                color: barScope.bg
            }

            function bwHead(v) {
                if (!/[1-9]/.test(v))
                    return "";
                let n = 0;
                while (n < v.length && v[n] === "0")
                    n++;
                if (v[n] === ".")
                    n--;
                return v.slice(0, n);
            }
            function bwTail(v) {
                if (!/[1-9]/.test(v))
                    return v;
                let n = 0;
                while (n < v.length && v[n] === "0")
                    n++;
                if (v[n] === ".")
                    n--;
                return v.slice(n);
            }

            property var hyprMonitor: {
                barScope._hyprTick;
                return Screens.monitorFor(bar.screen);
            }

            Item {
                anchors.fill: parent

                Row {
                    spacing: 0
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Rectangle {
                            width: launcherText.implicitWidth + bar.pLauncherLeft
                            height: bar.implicitHeight
                            color: "transparent"
                            Text {
                                id: launcherText
                                anchors.left: parent.left
                                anchors.leftMargin: bar.pLauncherLeft
                                anchors.verticalCenter: parent.verticalCenter
                                text: ""
                                color: barScope.fg
                                font.family: barScope.nerdFont
                                font.pixelSize: bar.fontSizeLauncherIcon
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: mouse => {
                                    if (mouse.button === Qt.LeftButton)
                                        barScope.launcherRequested();
                                    else if (mouse.button === Qt.RightButton)
                                        Quickshell.execDetached(bar.screenshotCmd);
                                }
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                            }
                        }
                        Item {
                            width: bar.mLauncherRight
                            height: 1
                        }
                    }

                    Item {
                        width: bar.mWorkspacesOuterPad
                        height: 1
                    }
                    Row {
                        spacing: bar.mWorkspacesGap
                        anchors.verticalCenter: parent.verticalCenter

                        Repeater {
                            model: bar.workspacePersistentIds
                            Rectangle {
                                id: wsBtn
                                required property int modelData
                                property var wsObj: {
                                    const all = Hyprland.workspaces.values;
                                    for (let i = 0; i < all.length; i++)
                                        if (all[i].id === modelData)
                                            return all[i];
                                    return null;
                                }
                                property bool isActive: {
                                    barScope._hyprTick;
                                    const mon = bar.hyprMonitor;
                                    if (mon && mon.activeWorkspace)
                                        return mon.activeWorkspace.id === modelData;
                                    return wsObj ? (wsObj.focused || wsObj.active) : false;
                                }
                                property bool isUrgent: wsObj ? wsObj.urgent : false
                                property bool isEmpty: {
                                    barScope._hyprTick;
                                    const hasWindow = Hyprland.toplevels.values.some(t => t.workspace && t.workspace.id === modelData);
                                    if (hasWindow)
                                        return false;
                                    if (wsObj)
                                        return wsObj.toplevels.values.length === 0;
                                    return true;
                                }

                                width: isUrgent ? bar.workspaceUrgentWidth : Math.max(bar.pWorkspacesBtnPad * 2 + 10, wsLabel.implicitWidth + bar.pWorkspacesBtnPad * 2)
                                height: bar.implicitHeight - 4
                                radius: isUrgent ? bar.workspaceUrgentRadius : 4
                                opacity: (!isActive && isEmpty) ? 0.5 : 1
                                color: {
                                    if (isUrgent)
                                        return barScope.urgent;
                                    if (wsMouse.containsMouse)
                                        return Qt.lighter(barScope.bg, 1.8);
                                    return "transparent";
                                }
                                border.color: wsMouse.containsMouse && !isActive ? Theme.border : "transparent"
                                border.width: wsMouse.containsMouse && !isActive ? 1 : 0

                                Text {
                                    id: wsLabel
                                    anchors.centerIn: parent
                                    text: wsBtn.isActive ? "󱓻" : String(wsBtn.modelData)
                                    color: wsBtn.isUrgent ? "white" : barScope.fg
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeWorkspaceIcon
                                    font.bold: wsBtn.isActive ? false : true
                                }
                                MouseArea {
                                    id: wsMouse
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    anchors.fill: parent
                                    onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + String(wsBtn.modelData) + "\" })")
                                }
                            }
                        }
                        Repeater {
                            model: Hyprland.workspaces.values.filter(w => w.name.startsWith("special:") && w.name !== "special:minimized" && w.name !== "special:hidden")
                            Rectangle {
                                required property var modelData
                                property bool isActive: modelData.focused || modelData.active
                                property bool isUrgent: modelData.urgent
                                width: isUrgent ? bar.workspaceUrgentWidth : Math.max(bar.pWorkspacesBtnPad * 2 + 10, sLabel.implicitWidth + bar.pWorkspacesBtnPad * 2)
                                height: bar.implicitHeight - 4
                                radius: isUrgent ? bar.workspaceUrgentRadius : 4
                                color: {
                                    if (isUrgent)
                                        return barScope.urgent;
                                    if (sMouse.containsMouse)
                                        return Qt.lighter(barScope.bg, 1.8);
                                    return "transparent";
                                }
                                border.color: sMouse.containsMouse && !isActive ? Theme.border : "transparent"
                                border.width: sMouse.containsMouse && !isActive ? 1 : 0
                                Text {
                                    id: sLabel
                                    anchors.centerIn: parent
                                    text: "󰫈"
                                    color: parent.isUrgent ? "white" : barScope.fg
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeWorkspaceIcon
                                }
                                MouseArea {
                                    id: sMouse
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    anchors.fill: parent
                                    onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + modelData.name + "\" })")
                                }
                            }
                        }
                    }
                    Item {
                        width: bar.mWorkspacesOuterPad
                        height: 1
                    }

                    Item {
                        width: barScope.submapName !== "" ? bar.mSubmapPad : 0
                        height: 1
                    }
                    Rectangle {
                        visible: barScope.submapName !== ""
                        width: submapText.implicitWidth + bar.pSubmapInnerPad * 2
                        height: bar.implicitHeight - 4
                        color: barScope.fg
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 4
                        Text {
                            id: submapText
                            anchors.centerIn: parent
                            text: barScope.submapName
                            color: barScope.bg
                            font.family: barScope.monoFont
                            font.pixelSize: bar.fontSizeText
                            font.bold: true
                            bottomPadding: 2
                        }
                    }
                    Item {
                        width: barScope.submapName !== "" ? bar.mSubmapPad : 0
                        height: 1
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mWindowPad
                            height: 1
                        }
                        Rectangle {
                            property var screenToplevel: {
                                barScope._hyprTick;
                                const mon = bar.hyprMonitor;
                                const ws = mon ? mon.activeWorkspace : null;
                                if (!ws)
                                    return null;
                                const toplevels = ws.toplevels.values;
                                for (let i = 0; i < toplevels.length; i++) {
                                    const t = toplevels[i];
                                    if (t.activated)
                                        return t;
                                }
                                return toplevels.length > 0 ? toplevels[0] : null;
                            }
                            width: Math.min(windowTitle.implicitWidth, bar.windowTitleMaxWidth)
                            height: bar.implicitHeight
                            color: "transparent"
                            Text {
                                id: windowTitle
                                anchors.centerIn: parent
                                property string rawClass: {
                                    const t = parent.screenToplevel;
                                    if (!t)
                                        return "";
                                    const obj = t.lastIpcObject || {};
                                    return obj.class || obj.initialClass || (t.wayland ? t.wayland.appId : "") || "";
                                }
                                text: {
                                    let c = rawClass;
                                    if (c === "")
                                        return "Desktop";
                                    if (bar.windowTitleRewrites[c])
                                        return bar.windowTitleRewrites[c];
                                    return c;
                                }
                                color: barScope.fg
                                font.family: barScope.monoFont
                                font.pixelSize: bar.fontSizeText
                                font.bold: true
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, bar.windowTitleMaxWidth)
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                                        const t = parent.screenToplevel;
                                        if (t)
                                            Hyprland.dispatch("hl.dsp.window.close({ address = \"" + t.address + "\" })");
                                        else
                                            Hyprland.dispatch("hl.dsp.window.close()");
                                    }
                                }
                            }
                        }
                        Item {
                            width: bar.mWindowPad
                            height: 1
                        }
                    }
                }

                Row {
                    spacing: 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Rectangle {
                            height: bar.implicitHeight
                            width: clockText.implicitWidth
                            color: "transparent"
                            Text {
                                id: clockText
                                anchors.centerIn: parent
                                color: barScope.fg
                                font.family: barScope.monoFont
                                font.pixelSize: bar.fontSizeText
                                font.bold: true
                                text: {
                                    const d = sysClock.date;
                                    if (barScope.clockAlt)
                                        return Qt.formatDateTime(d, "hh:mm:ss");
                                    return Qt.formatDateTime(d, "hh:mm AP");
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: barScope.clockAlt = !barScope.clockAlt
                            }
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mSepPad
                            height: 1
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "❯"
                            color: barScope.fg
                            font.family: barScope.monoFont
                            font.pixelSize: bar.fontSizeText
                            font.bold: true
                        }
                        Item {
                            width: bar.mSepPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Rectangle {
                            height: bar.implicitHeight
                            width: bilalText.implicitWidth
                            color: "transparent"
                            Text {
                                id: bilalText
                                anchors.centerIn: parent
                                text: barScope.bilalText
                                color: barScope.fg
                                font.family: barScope.monoFont
                                font.pixelSize: bar.fontSizeText
                                font.bold: true
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: bilalNotifyProc.running = true
                            }
                        }
                    }
                }

                Row {
                    spacing: 0
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mBandwidthPad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: bwRow.implicitWidth
                            color: "transparent"
                            Row {
                                id: bwRow
                                anchors.centerIn: parent
                                spacing: bar.pBandwidthIconGap
                                Text {
                                    text: "⇣⇡"
                                    color: barScope.fg
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText
                                    font.bold: true
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.bandwidthIconVerticalOffset
                                }
                                Row {
                                    spacing: bar.pBandwidthUnitGap
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.bandwidthTextVerticalOffset
                                    Row {
                                        spacing: 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        Text {
                                            text: bar.bwHead(barScope.bwValue)
                                            color: barScope.fg
                                            opacity: 0.2
                                            font.family: barScope.monoFont
                                            font.pixelSize: bar.fontSizeText
                                            font.bold: true
                                        }
                                        Text {
                                            text: bar.bwTail(barScope.bwValue)
                                            color: barScope.fg
                                            opacity: 0.7
                                            font.family: barScope.monoFont
                                            font.pixelSize: bar.fontSizeText
                                            font.bold: true
                                        }
                                    }
                                    Text {
                                        text: barScope.bwUnit
                                        color: barScope.fg
                                        opacity: 0.7
                                        font.family: barScope.monoFont
                                        font.pixelSize: bar.fontSizeText
                                        font.bold: true
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }
                            }
                        }
                        Item {
                            width: bar.mBandwidthPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        visible: barScope.kbLayoutReady
                        Item {
                            width: bar.mLanguagePad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: langText.implicitWidth + 18
                            color: "transparent"
                            Row {
                                anchors.centerIn: parent
                                spacing: bar.pLanguageIconGap
                                Text {
                                    text: "󰌌"
                                    color: barScope.fg
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeLanguageIcon
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.languageIconVerticalOffset
                                }
                                Text {
                                    id: langText
                                    text: barScope.kbLayout
                                    color: barScope.fg
                                    opacity: 0.7
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText - 1.5
                                    font.bold: true
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.languageTextVerticalOffset
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: barScope.cycleKbLayout()
                            }
                        }
                        Item {
                            width: bar.mLanguagePad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mCpuPad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: cpuRow.implicitWidth
                            color: "transparent"
                            Row {
                                id: cpuRow
                                anchors.centerIn: parent
                                spacing: bar.pCpuIconGap
                                Text {
                                    text: ""
                                    color: barScope.fg
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeCpuIcon
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.cpuIconVerticalOffset
                                }
                                Text {
                                    text: (barScope.cpuUsage < 10 ? "0" : "") + barScope.cpuUsage + "%"
                                    color: barScope.fg
                                    opacity: 0.7
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText
                                    font.bold: true
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.cpuTextVerticalOffset
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: Quickshell.execDetached(bar.systemMonitorCmd)
                            }
                        }
                        Item {
                            width: bar.mCpuPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mVolumePad
                            height: 1
                        }
                        Rectangle {
                            id: volRect
                            height: bar.implicitHeight
                            width: volRow.implicitWidth
                            color: "transparent"
                            opacity: {
                                const sink = Pipewire.defaultAudioSink;
                                if (!sink || !sink.audio)
                                    return 1;
                                return sink.audio.muted ? 0.5 : 1;
                            }
                            property var sink: Pipewire.defaultAudioSink
                            property bool isMuted: sink && sink.audio ? sink.audio.muted : false
                            property int volPct: {
                                const s = volRect.sink;
                                if (!s || !s.audio)
                                    return 0;
                                return Math.round(s.audio.volume * 100);
                            }
                            Row {
                                id: volRow
                                anchors.centerIn: parent
                                spacing: bar.pVolumeIconGap
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.volumeIconVerticalOffset
                                    color: barScope.fg
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeText + 3
                                    text: {
                                        if (volRect.isMuted)
                                            return "";
                                        const v = volRect.volPct;
                                        if (v === 0)
                                            return "";
                                        if (v < 50)
                                            return "";
                                        return "";
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.volumeTextVerticalOffset
                                    text: (volRect.volPct < 10 ? "0" : "") + volRect.volPct + "%"
                                    color: barScope.fg
                                    opacity: 0.7
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText
                                    font.bold: true
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.LeftButton) {
                                        const s = Pipewire.defaultAudioSink;
                                        if (s && s.audio)
                                            s.audio.muted = !s.audio.muted;
                                    } else if (mouse.button === Qt.RightButton) {
                                        Quickshell.execDetached(["pavucontrol"]);
                                    }
                                }
                                onWheel: wheel => {
                                    const s = Pipewire.defaultAudioSink;
                                    if (!s || !s.audio)
                                        return;
                                    const step = 0.05;
                                    let v = s.audio.volume + (wheel.angleDelta.y > 0 ? step : -step);
                                    v = Math.max(0, Math.min(1.5, v));
                                    s.audio.volume = v;
                                }
                            }
                        }
                        Item {
                            width: bar.mVolumePad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        visible: UPower.displayDevice && UPower.displayDevice.isLaptopBattery
                        Item {
                            width: bar.mBatteryPad
                            height: 1
                        }
                        Rectangle {
                            id: batRect
                            height: bar.implicitHeight
                            width: batRow.implicitWidth
                            color: "transparent"
                            property var dev: UPower.displayDevice
                            property int pct: dev ? Math.round(dev.percentage * 100) : 0
                            property bool charging: dev ? dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge : false
                            Row {
                                id: batRow
                                anchors.centerIn: parent
                                spacing: bar.pBatteryIconGap
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.batteryIconVerticalOffset
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeText
                                    color: {
                                        if (batRect.charging)
                                            return barScope.fg;
                                        if (batRect.pct <= 10)
                                            return barScope.urgent;
                                        return barScope.fg;
                                    }
                                    text: {
                                        if (batRect.charging) {
                                            let ic = "";
                                            const p = batRect.pct;
                                            if (p < 10)
                                                ic = "";
                                            else if (p < 40)
                                                ic = "";
                                            else if (p < 70)
                                                ic = "";
                                            else if (p < 85)
                                                ic = "";
                                            else
                                                ic = "";
                                            return "󱐋  " + ic;
                                        }
                                        const p = batRect.pct;
                                        const idx = Math.min(8, Math.floor(p / 12.5));
                                        const icons = ["", "", "", "", "", "", "", "", ""];
                                        return icons[idx];
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.batteryTextVerticalOffset
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText
                                    font.bold: true
                                    color: {
                                        if (batRect.pct <= 10 && !batRect.charging)
                                            return barScope.urgent;
                                        return barScope.fg;
                                    }
                                    opacity: 0.7
                                    text: (batRect.pct < 10 ? "0" : "") + batRect.pct + "%"
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: {
                                    const dev = batRect.dev;
                                    let state = "";
                                    if (dev && dev.state === UPowerDeviceState.FullyCharged)
                                        state = " (full)";
                                    else if (dev && (dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge))
                                        state = dev.timeToFull > 0 ? " · " + Math.round(dev.timeToFull / 60) + " min to full" : " (charging)";
                                    else if (dev && (dev.state === UPowerDeviceState.Discharging || dev.state === UPowerDeviceState.PendingDischarge) && dev.timeToEmpty > 0)
                                        state = " · " + Math.round(dev.timeToEmpty / 60) + " min left";
                                    Quickshell.execDetached(["notify-send", "-t", "5000", "Battery", batRect.pct + "%" + state]);
                                }
                            }
                        }
                        Item {
                            width: bar.mBatteryPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: bar.networkContainerVerticalOffset
                        opacity: barScope.wifiSignal < 0 ? 0.5 : 1
                        Item {
                            width: bar.mNetworkPad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: netRow.implicitWidth
                            color: "transparent"
                            Row {
                                id: netRow
                                anchors.centerIn: parent
                                spacing: bar.pNetworkIconGap
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.networkIconVerticalOffset
                                    font.family: barScope.nerdFont
                                    font.pixelSize: bar.fontSizeNetworkIcon
                                    color: barScope.fg
                                    text: {
                                        if (barScope.wifiSignal < 0)
                                            return "󰤮";
                                        const s = barScope.wifiSignal;
                                        if (s < 10)
                                            return "󰤯";
                                        if (s < 30)
                                            return "󰤟";
                                        if (s < 50)
                                            return "󰤢";
                                        if (s < 70)
                                            return "󰤥";
                                        return "󰤨";
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: bar.networkTextVerticalOffset
                                    font.family: barScope.monoFont
                                    font.pixelSize: bar.fontSizeText
                                    font.bold: true
                                    color: barScope.fg
                                    opacity: 0.7
                                    text: {
                                        if (barScope.wifiSignal < 0)
                                            return "00%";
                                        const v = barScope.wifiSignal;
                                        return (v < 10 ? "0" : "") + v + "%";
                                    }
                                }
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: Quickshell.execDetached(bar.nmtuiCmd)
                            }
                        }
                        Item {
                            width: bar.mNetworkPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        visible: barScope.activeRedroids.length > 0
                        Item {
                            width: bar.mTrayOuterPad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: bar.trayIconSize
                            color: "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "󰀲"
                                color: barScope.fg
                                font.family: barScope.nerdFont
                                font.pixelSize: bar.trayIconSize
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Quickshell.execDetached(["qs", "ipc", "call", "redroid", "open"])
                            }
                        }
                        Item {
                            width: SystemTray.items.values.length > 0 ? 0 : bar.mTrayOuterPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        visible: SystemTray.items.values.length > 0
                        Item {
                            width: bar.mTrayOuterPad
                            height: 1
                        }
                        Rectangle {
                            height: bar.implicitHeight
                            width: trayRow.implicitWidth
                            color: "transparent"
                            Row {
                                id: trayRow
                                anchors.centerIn: parent
                                spacing: bar.pTrayIconGap
                                Repeater {
                                    model: SystemTray.items
                                    IconImage {
                                        id: trayIcon
                                        required property SystemTrayItem modelData
                                        visible: !modelData.onlyMenu
                                        width: visible ? bar.trayIconSize : 0
                                        height: bar.trayIconSize
                                        anchors.verticalCenter: parent.verticalCenter
                                        source: {
                                            if (modelData.id === "TelegramDesktop")
                                                return Quickshell.iconPath("telegram", true);
                                            return modelData.icon;
                                        }
                                        implicitSize: bar.trayIconSize
                                        QsMenuAnchor {
                                            id: trayMenu
                                            anchor.window: bar
                                            anchor.edges: Edges.Bottom | Edges.Left
                                        }
                                        function openMenu() {
                                            if (!modelData.hasMenu || !modelData.menu) {
                                                modelData.secondaryActivate();
                                                return;
                                            }
                                            if (trayMenu.visible) {
                                                trayMenu.close();
                                                return;
                                            }
                                            trayMenu.menu = modelData.menu;
                                            trayMenu.anchor.rect.x = trayIcon.mapToItem(bar.contentItem, 0, 0).x;
                                            trayMenu.anchor.rect.y = trayIcon.mapToItem(bar.contentItem, 0, 0).y;
                                            trayMenu.anchor.rect.width = trayIcon.width;
                                            trayMenu.anchor.rect.height = trayIcon.height;
                                            try {
                                                trayMenu.open();
                                            } catch (e) {
                                                modelData.secondaryActivate();
                                            }
                                        }
                                        MouseArea {
                                            cursorShape: Qt.PointingHandCursor
                                            hoverEnabled: true
                                            anchors.fill: parent
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                            onPressed: mouse => {
                                                if (mouse.button === Qt.RightButton) {
                                                    parent.openMenu();
                                                    mouse.accepted = true;
                                                }
                                            }
                                            onClicked: mouse => {
                                                if (mouse.button === Qt.LeftButton) {
                                                    if (modelData.onlyMenu)
                                                        parent.openMenu();
                                                    else
                                                        modelData.activate();
                                                } else if (mouse.button === Qt.MiddleButton)
                                                    modelData.secondaryActivate();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Item {
                            width: bar.mTrayOuterPad
                            height: 1
                        }
                    }

                    Row {
                        spacing: 0
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: bar.mPowermenuLeft
                            height: 1
                        }
                        Rectangle {
                            width: powerText.implicitWidth + bar.pPowermenuRight
                            height: bar.implicitHeight
                            color: "transparent"
                            Text {
                                id: powerText
                                anchors.right: parent.right
                                anchors.rightMargin: bar.pPowermenuRight
                                anchors.verticalCenter: parent.verticalCenter
                                text: ""
                                color: barScope.fg
                                font.family: barScope.nerdFont
                                font.pixelSize: bar.fontSizePowermenuIcon
                            }
                            MouseArea {
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                anchors.fill: parent
                                onClicked: barScope.powermenuRequested()
                            }
                        }
                    }
                }
            }
        }
    }
}
