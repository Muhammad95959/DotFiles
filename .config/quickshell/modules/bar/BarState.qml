pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking

Scope {
    id: barState

    readonly property string redroidScriptPath: Quickshell.shellPath("modules/redroid/redroid.sh")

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
    property bool wiredConnected: false
    readonly property int networkConnectivity: Networking.connectivity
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

    readonly property alias sysClock: _sysClock
    SystemClock {
        id: _sysClock
        precision: barState.clockAlt ? SystemClock.Seconds : SystemClock.Minutes
    }

    // ── Hyprland events ────────────────────────────────────────────────
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            // None of these change anything the bar renders: title events
            // (the bar shows the class), layer churn, and per-frame move/resize
            // events while dragging or resizing windows. Workspace moves arrive
            // as movewindowv2 and still tick.
            const n = event.name;
            if (n === "windowtitle" || n === "windowtitlev2" || n === "activewindowv2"
                || n === "movewindow" || n === "resizewindow"
                || n === "openlayer" || n === "closelayer")
                return;
            barState._hyprTick++;
            if (event.name === "submap") {
                barState.submapName = event.data;
            } else if (event.name === "activelayout") {
                const parts = event.data.split(",");
                if (parts.length >= 2 && parts[0] === "kanata") {
                    let full = parts.slice(1).join(",").trim();
                    if (full.length > 3)
                        full = barState.shortForLayout(full);
                    barState.kbLayout = full;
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
            if (barState.kbLayout !== "" || barState.kbTries >= 6)
                return;
            barState.kbTries++;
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
                    v = barState.shortForLayout(v);
                else
                    v = v.toUpperCase();
                barState.kbLayout = v;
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
        interval: barState.metricsIntervalMs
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
        onLoaded: barState.updateBandwidth()
    }
    function updateBandwidth() {
        const lines = String(netDevFile.text() || "").split("\n");
        let rx = 0;
        let tx = 0;
        for (let i = 2; i < lines.length; i++) {
            const idx = lines[i].indexOf(":");
            if (idx < 0)
                continue;
            if (!barState.countsIface(lines[i].slice(0, idx).trim()))
                continue;
            const parts = lines[i].slice(idx + 1).trim().split(/\s+/);
            if (parts.length < 9)
                continue;
            rx += parseFloat(parts[0]);
            tx += parseFloat(parts[8]);
        }
        const now = Date.now();
        const dt = barState._prevBwTime > 0 ? Math.max(0.2, (now - barState._prevBwTime) / 1000) : 1;
        if (barState._prevRx >= 0) {
            const drx = rx - barState._prevRx;
            const dtx = tx - barState._prevTx;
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
            barState.bwValue = num.padStart(5, "0");
            barState.bwUnit = unit;
        }
        barState._prevRx = rx;
        barState._prevTx = tx;
        barState._prevBwTime = now;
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
        onLoaded: barState.updateCpu()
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
        if (barState._prevIdle >= 0) {
            const dIdle = idle - barState._prevIdle;
            const dTotal = total - barState._prevTotal;
            if (dTotal > 0)
                barState.cpuUsage = Math.round(100 * (1 - dIdle / dTotal));
        }
        barState._prevIdle = idle;
        barState._prevTotal = total;
    }

    // ── Wi-Fi signal ───────────────────────────────────────────────────
    // NetworkManager only exposes whether the link is up; the driver's live
    // quality is read in-process from /proc so no subprocess is spawned.
    Instantiator {
        model: Networking.devices
        delegate: Connections {
            required property var modelData
            target: modelData
            Component.onCompleted: barState.syncNetwork()
            function onConnectedChanged() {
                barState.syncNetwork();
            }
            function onStateChanged() {
                barState.syncNetwork();
            }
            function onNameChanged() {
                barState.syncNetwork();
            }
        }
    }
    Timer {
        interval: barState.wirelessIntervalMs
        running: true
        repeat: true
        onTriggered: wirelessFile.reload()
    }
    FileView {
        id: wirelessFile
        path: "/proc/net/wireless"
        printErrors: false
        onLoaded: barState.updateWireless()
    }
    function syncNetwork() {
        const ds = Networking.devices.values;
        let dev = null;
        let wired = false;
        for (let i = 0; i < ds.length; i++) {
            if (ds[i].type === DeviceType.Wifi && ds[i].connected && !dev)
                dev = ds[i];
            else if (ds[i].type === DeviceType.Wired && ds[i].connected)
                wired = true;
        }
        barState.wiredConnected = wired;
        barState.wifiDevice = dev;
        const up = dev !== null;
        if (barState.wifiConnected !== up)
            barState.wifiConnected = up;
        if (!up) {
            barState.wifiIface = "";
            barState.wifiSignal = -1;
            return;
        }
        barState.wifiIface = String(dev.name || "");
        barState.updateWireless();
    }
    function updateWireless() {
        if (!barState.wifiConnected) {
            barState.wifiSignal = -1;
            return;
        }
        const iface = barState.wifiIface;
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
            sig = barState.nmSignal();
        barState.wifiSignal = sig;
    }
    function nmSignal() {
        const dev = barState.wifiDevice;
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
    Component.onCompleted: barState.bilalMinute = Qt.formatDateTime(new Date(), "yyyyMMddhhmm")
    Connections {
        target: barState.sysClock
        function onDateChanged() {
            const key = Qt.formatDateTime(barState.sysClock.date, "yyyyMMddhhmm");
            if (key === barState.bilalMinute)
                return;
            barState.bilalMinute = key;
            bilalProc.running = true;
        }
    }
    Process {
        id: bilalProc
        running: true
        command: ["sh", "-c", barState.bilalScriptPath + " -r 2>/dev/null || echo ''"]
        stdout: SplitParser {
            onRead: function (data) {
                barState.bilalText = data.trim();
            }
        }
    }
    Process {
        id: bilalNotifyProc
        command: ["sh", "-c", "notify-send -t " + barState.bilalNotifyDurationMs + " \"$(" + barState.bilalScriptPath + " -a 2>/dev/null)\""]
    }
    function notifyBilal() {
        bilalNotifyProc.running = true
    }

    // ── Redroid ────────────────────────────────────────────────────────
    // State comes from redroid.sh (docker), so the icon shows a running
    // container even on a new version and ignores stray port listeners.
    Process {
        id: redroidProc
        command: ["bash", barState.redroidScriptPath, "status"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const out = [];
                const lines = String(text || "").split("\n");
                for (let i = 0; i < lines.length; i++) {
                    const p = lines[i].split("\t");
                    if (p.length < 4 || p[1] !== "running" || isNaN(parseInt(p[0])))
                        continue;
                    out.push({
                        version: parseInt(p[0]),
                        port: parseInt(p[3])
                    });
                }
                out.sort((a, b) => a.version - b.version);
                if (JSON.stringify(out) !== JSON.stringify(barState.activeRedroids))
                    barState.activeRedroids = out;
            }
        }
    }
    Timer {
        interval: barState.redroidIntervalMs
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: if (!redroidProc.running)
            redroidProc.running = true
    }

    // ── Helpers ────────────────────────────────────────────────────────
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
}
