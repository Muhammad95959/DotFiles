pragma ComponentBehavior: Bound
import QtQuick
import QtQml.Models

import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Wayland

import "../common"

Scope {
    id: osdRoot

    property bool opened: false   // content should be visible
    property bool mapped: false   // layer surface is mapped; kept up during fade-out
    property string icon: ""
    property string message: ""
    property int value: 0
    property int maxValue: 100
    property bool hasProgress: true
    property int duration: 1400
    property string iconKey: ""
    property bool mutedTint: false
    property bool urgentTint: false
    property bool positiveTint: false
    property bool accentTint: false
    property bool orangeTint: false
    property bool networkOsd: true
    property bool batteryOsd: true
    property bool bluetoothOsd: true

    readonly property color _fgColor: urgentTint ? Theme.urgent : positiveTint ? Theme.positive : orangeTint ? Theme.orange : accentTint ? Theme.accent : mutedTint ? Qt.alpha(Theme.fg, 0.45) : Theme.fg
    readonly property color _barColor: urgentTint ? Theme.urgent : positiveTint ? Theme.positive : orangeTint ? Theme.orange : accentTint ? Theme.accent : mutedTint ? Qt.alpha(Theme.fg, 0.45) : Theme.fg

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    function iconFor(name, percent) {
        const n = String(name || "").toLowerCase();
        if (n === "volume-muted" || n === "muted" || n === "mute")
            return "";
        if (n === "caps-on" || n === "capslock-on" || n === "caps")
            return "󰪛";
        if (n === "caps-off" || n === "capslock-off")
            return "󰪛";
        if (n === "num-on" || n === "numlock-on" || n === "num")
            return "󰎣";
        if (n === "num-off" || n === "numlock-off")
            return "󰎣";
        if (n === "volume-low")
            return "";
        if (n === "volume-medium")
            return "";
        if (n === "volume-high" || n === "volume")
            return "";
        if (n === "microphone-muted" || n === "mic-muted" || n === "mic-off")
            return "󰍭";
        if (n === "microphone" || n === "mic")
            return "󰍬";
        if (n === "keyboard")
            return "󰌌";
        if (n === "wifi" || n === "network-wireless")
            return "󰤨";
        if (n === "wifi-off" || n === "network-wireless-off")
            return "󰤭";
        if (n === "wifi-check" || n === "internet-ok")
            return "󱚽";
        if (n === "wifi-alert")
            return "󱚵";
        if (n === "headphones" || n === "headphones-bt" || n === "bluetooth")
            return "󰥰";
        if (n === "ethernet" || n === "wired")
            return "󰈀";
        if (n === "network" || n === "internet")
            return "󰖟";
        if (n === "network-off" || n === "no-internet")
            return "󰖟";
        if (n === "brightness" || n === "display") {
            if (percent <= 33)
                return "󰃞";
            if (percent <= 66)
                return "󰃟";
            return "󰃠";
        }
        if (n === "brightness-low")
            return "󰃞";
        if (n === "brightness-medium")
            return "󰃟";
        if (n === "brightness-high")
            return "󰃠";
        if (n === "battery-charging" || n === "charging")
            return "󰂄";
        if (n === "battery-plugged")
            return "󰚥";
        if (n === "battery-unplugged" || n === "battery-on-battery")
            return "󰚦";
        if (n === "battery-full")
            return "󱟢";
        if (n === "battery-low")
            return "󰂃";
        if (n === "battery-empty" || n === "battery-critical")
            return "󱉝";
        if (n === "battery" || n === "battery-discharging") {
            if (percent <= 10)
                return "󰁺";
            if (percent <= 30)
                return "󰁼";
            if (percent <= 50)
                return "󰁾";
            if (percent <= 70)
                return "󰂀";
            if (percent <= 90)
                return "󰂂";
            return "󰁹";
        }
        if (n.length > 0)
            return name;
        if (percent <= 0)
            return "";
        if (percent <= 33)
            return "";
        if (percent <= 66)
            return "";
        return "";
    }

    function isMutedIcon(key) {
        return key === "volume-muted" || key === "mic-muted" || key === "microphone-muted";
    }

    // Typed presentation entry point. null value = no progress bar.
    function present(iconName, text, progressValue, maxV, dur) {
        const hasProg = progressValue !== null && progressValue !== undefined;
        const max = hasProg ? Math.max(1, Math.round(maxV || 100)) : 100;
        const val = hasProg ? Math.max(0, Math.min(max, Math.round(progressValue))) : 0;
        const pct = hasProg ? Math.round(val * 100 / max) : -1;
        const label = String(text === null || text === undefined ? "" : text);

        iconKey = String(iconName || "").toLowerCase();
        maxValue = max;
        value = val;
        hasProgress = hasProg;
        mutedTint = isMutedIcon(iconKey);
        urgentTint = false;
        positiveTint = false;
        accentTint = false;
        orangeTint = false;
        message = hasProg ? (label !== "" ? label : val + "%") : label;
        icon = iconFor(iconName, pct);
        duration = Math.max(0, Math.round(dur === undefined ? 1400 : dur));

        opened = true;
        mapped = true;
        unmapTimer.stop();
        if (duration > 0)
            hideTimer.restart();
        else
            hideTimer.stop();
    }

    // String-based API kept for IPC and the JSON `open()` payload.
    function show(iconName, rawMessage, rawValue, rawMax, rawProgressText, rawDuration) {
        const msg = rawMessage === undefined || rawMessage === null ? "" : String(rawMessage);
        const hasRaw = rawValue !== undefined && rawValue !== null && String(rawValue) !== "";
        const parsed = hasRaw ? parseInt(rawValue, 10) : NaN;
        const useProgress = hasRaw && !isNaN(parsed) && msg === "";
        const text = useProgress ? (rawProgressText === undefined || rawProgressText === null ? "" : String(rawProgressText)) : msg;
        const max = parseInt(rawMax, 10);
        const dur = parseInt(rawDuration, 10);
        present(iconName, text, useProgress ? parsed : null, isNaN(max) ? 100 : max, isNaN(dur) ? 1400 : dur);
    }

    function toInt(v) {
        const n = parseInt(v, 10);
        return isNaN(n) ? 0 : n;
    }

    // ── Lock keys ──────────────────────────────────────────────────────
    // lockkeys.py reports instantly; the sysfs poll below is only a fallback.
    property bool capsOn: false
    property bool numOn: false
    property bool _capsInit: false
    property bool _numInit: false
    property int lockRetries: 0
    property string lockScriptPath: Quickshell.env("HOME") + "/.config/quickshell/modules/osd/lockkeys.py"

    Process {
        id: lockProc
        running: true
        command: ["python3", osdRoot.lockScriptPath]
        stdout: SplitParser {
            onRead: data => {
                const parts = String(data || "").trim().split(/\s+/);
                if (parts[0] === "init" && parts.length >= 5) {
                    osdRoot.capsOn = parts[2] === "1";
                    osdRoot.numOn = parts[4] === "1";
                    osdRoot._capsInit = true;
                    osdRoot._numInit = true;
                    osdRoot.lockRetries = 0;
                    return;
                }
                if (parts[0] === "caps" && parts.length >= 2) {
                    const v = parts[1] === "1";
                    osdRoot.capsOn = v;
                    if (!osdRoot._capsInit) {
                        osdRoot._capsInit = true;
                        return;
                    }
                    osdRoot.showCaps(v);
                    return;
                }
                if (parts[0] === "num" && parts.length >= 2) {
                    const v = parts[1] === "1";
                    osdRoot.numOn = v;
                    if (!osdRoot._numInit) {
                        osdRoot._numInit = true;
                        return;
                    }
                    osdRoot.showNum(v);
                    return;
                }
            }
        }
        stderr: SplitParser {
            onRead: data => console.warn("lockkeys:", String(data || "").trim())
        }
        onExited: exitCode => {
            const delay = Math.min(60000, 2000 * Math.pow(2, Math.min(osdRoot.lockRetries, 5)));
            osdRoot.lockRetries = Math.min(osdRoot.lockRetries + 1, 6);
            console.warn("lockkeys: daemon exited code=" + exitCode + " — retrying in " + Math.round(delay / 1000) + "s (in input group? check `groups | grep input`)");
            lockRestartTimer.interval = delay;
            lockRestartTimer.restart();
        }
    }
    Timer {
        id: lockRestartTimer
        interval: 2000
        onTriggered: {
            if (!lockProc.running)
                lockProc.running = true;
        }
    }
    Process {
        id: capsProc
        command: ["sh", "-c", "cat /sys/class/leds/input*::capslock/brightness 2>/dev/null | grep -qx '1' && echo 1 || echo 0"]
        stdout: SplitParser {
            onRead: data => {
                const v = data.trim() === "1";
                if (!osdRoot._capsInit) {
                    osdRoot.capsOn = v;
                    osdRoot._capsInit = true;
                    return;
                }
                if (v !== osdRoot.capsOn) {
                    osdRoot.capsOn = v;
                    osdRoot.showCaps(v);
                }
            }
        }
    }
    Process {
        id: numProc
        command: ["sh", "-c", "cat /sys/class/leds/input*::numlock/brightness 2>/dev/null | grep -qx '1' && echo 1 || echo 0"]
        stdout: SplitParser {
            onRead: data => {
                const v = data.trim() === "1";
                if (!osdRoot._numInit) {
                    osdRoot.numOn = v;
                    osdRoot._numInit = true;
                    return;
                }
                if (v !== osdRoot.numOn) {
                    osdRoot.numOn = v;
                    osdRoot.showNum(v);
                }
            }
        }
    }
    // Poll only when the evdev daemon is unavailable, so the healthy path is idle.
    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (lockProc.running)
                return;
            if (!capsProc.running)
                capsProc.running = true;
            if (!numProc.running)
                numProc.running = true;
        }
    }

    function showLock(on, onIcon, offIcon, label) {
        present(on ? onIcon : offIcon, label, null, 100, 1300);
        mutedTint = !on;
    }
    function showCaps(on) {
        showLock(on, "caps-on", "caps-off", "Caps Lock");
    }
    function showNum(on) {
        showLock(on, "num-on", "num-off", "Num Lock");
    }

    function open(payloadJson) {
        try {
            const p = JSON.parse(payloadJson || "{}");
            show(p.icon || "", p.message || "", p.value === undefined ? "" : String(p.value), p.max === undefined ? "100" : String(p.max), p.progressText || "", p.duration === undefined ? "1400" : String(p.duration));
        } catch (e) {
            console.warn("OSD open parse failed:", e);
        }
    }
    function close() {
        opened = false;
        if (mapped)
            unmapTimer.restart();
    }

    // ── Audio ──────────────────────────────────────────────────────────
    property int _lastVol: -1
    property bool _lastMuted: false
    property bool _initialized: false
    property bool _sinkSwitching: false
    property int _lastMicVol: -1
    property bool _lastMicMuted: false
    property bool _micInitialized: false
    property bool _micSwitching: false

    Connections {
        target: Pipewire
        ignoreUnknownSignals: true
        function onDefaultAudioSinkChanged() {
            osdRoot._sinkSwitching = true;
            osdRoot._initialized = false;
            sinkSettle.restart();
        }
        function onDefaultAudioSourceChanged() {
            osdRoot._micSwitching = true;
            osdRoot._micInitialized = false;
            micSettle.restart();
        }
    }
    Timer {
        id: sinkSettle
        interval: 450
        onTriggered: {
            osdRoot.syncSinkBaseline();
            osdRoot._sinkSwitching = false;
        }
    }
    Timer {
        id: micSettle
        interval: 450
        onTriggered: {
            osdRoot.syncMicBaseline();
            osdRoot._micSwitching = false;
        }
    }
    Connections {
        target: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
        ignoreUnknownSignals: true
        function onVolumeChanged() {
            osdRoot.volumeChanged();
        }
        function onMutedChanged() {
            osdRoot.volumeChanged();
        }
    }
    Connections {
        target: Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.audio : null
        ignoreUnknownSignals: true
        function onVolumeChanged() {
            osdRoot.micChanged();
        }
        function onMutedChanged() {
            osdRoot.micChanged();
        }
    }

    function syncSinkBaseline() {
        const sink = Pipewire.defaultAudioSink;
        if (!sink || !sink.audio) {
            _initialized = false;
            return;
        }
        _lastVol = Math.round(sink.audio.volume * 100);
        _lastMuted = sink.audio.muted;
        _initialized = true;
    }
    function syncMicBaseline() {
        const src = Pipewire.defaultAudioSource;
        if (!src || !src.audio) {
            _micInitialized = false;
            return;
        }
        _lastMicVol = Math.round(src.audio.volume * 100);
        _lastMicMuted = src.audio.muted;
        _micInitialized = true;
    }
    function volumeChanged() {
        const sink = Pipewire.defaultAudioSink;
        if (!sink || !sink.audio || _sinkSwitching)
            return;
        const vol = Math.round(sink.audio.volume * 100);
        const muted = sink.audio.muted;
        if (!_initialized) {
            _lastVol = vol;
            _lastMuted = muted;
            _initialized = true;
            return;
        }
        if (vol !== _lastVol || muted !== _lastMuted) {
            _lastVol = vol;
            _lastMuted = muted;
            present(muted ? "volume-muted" : "volume", "", vol, 150, 1400);
        }
    }
    function micChanged() {
        const src = Pipewire.defaultAudioSource;
        if (!src || !src.audio || _micSwitching)
            return;
        const vol = Math.round(src.audio.volume * 100);
        const muted = src.audio.muted;
        if (!_micInitialized) {
            _lastMicVol = vol;
            _lastMicMuted = muted;
            _micInitialized = true;
            return;
        }
        if (vol !== _lastMicVol || muted !== _lastMicMuted) {
            _lastMicVol = vol;
            _lastMicMuted = muted;
            present(muted ? "mic-muted" : "mic", "", vol, 100, 1400);
        }
    }
    function showBrightness(pct) {
        present("brightness", "", Math.max(0, Math.min(100, parseInt(pct, 10) || 0)), 100, 1400);
    }

    // ── Networking ─────────────────────────────────────────────────────
    // All event-driven through NetworkManager; no polling or subprocesses.
    property var _netStates: ({})
    property int _lastConnectivity: -1
    property bool _netReady: false
    property bool _lastDisconnectedWifi: true

    Timer {
        interval: 2500
        running: true
        onTriggered: {
            osdRoot._netReady = true;
            osdRoot.batteryChanged();
        }
    }
    Timer {
        id: netOutcomeTimer
        interval: 2000
        onTriggered: osdRoot.showNetworkOutcome(true)
    }
    Timer {
        id: netDisconnectTimer
        interval: 700
        onTriggered: {
            if (!osdRoot._netReady || !osdRoot.networkOsd)
                return;
            if (osdRoot.hasConnectedDevice() || !Networking.wifiEnabled)
                return;
            osdRoot.present(osdRoot._lastDisconnectedWifi ? "wifi-off" : "network-off", "Disconnected", null, 100, 1800);
            osdRoot.mutedTint = true;
        }
    }

    Component.onCompleted: {
        const ds = Networking.devices.values;
        for (let i = 0; i < ds.length; i++)
            osdRoot._netStates[ds[i].name] = ds[i].state;
        osdRoot._lastConnectivity = Networking.connectivity;
        if (Networking.canCheckConnectivity)
            Networking.connectivityCheckEnabled = true;
        osdRoot.batteryChanged();
    }

    Instantiator {
        model: Networking.devices
        delegate: Connections {
            required property var modelData
            target: modelData
            Component.onCompleted: osdRoot._netStates[modelData.name] = modelData.state
            function onStateChanged() {
                osdRoot.networkDeviceChanged(modelData);
            }
        }
    }

    Connections {
        target: Networking
        function onWifiEnabledChanged() {
            netOutcomeTimer.stop();
            netDisconnectTimer.stop();
            if (!osdRoot._netReady || !osdRoot.networkOsd)
                return;
            if (Networking.wifiEnabled)
                osdRoot.present("wifi", "Wi-Fi on", null, 100, 1600);
            else
                osdRoot.present("wifi-off", "Wi-Fi off", null, 100, 1600);
        }
        function onConnectivityChanged() {
            osdRoot.networkConnectivityChanged();
        }
    }

    function networkDeviceName(dev) {
        if (dev.type !== DeviceType.Wifi || !dev.networks)
            return "";
        const nets = dev.networks.values;
        let connecting = "";
        for (let i = 0; i < nets.length; i++) {
            const n = nets[i];
            if (n.connected && n.name)
                return n.name;
            if (connecting === "" && n.state === ConnectionState.Connecting && n.name)
                connecting = n.name;
        }
        return connecting;
    }

    function connectedDeviceInfo() {
        const ds = Networking.devices.values;
        for (let i = 0; i < ds.length; i++) {
            const d = ds[i];
            if (!d.connected)
                continue;
            if (d.type === DeviceType.Wifi) {
                const name = networkDeviceName(d);
                return {
                    wired: false,
                    label: name !== "" ? name : "Wi-Fi"
                };
            }
            if (d.type === DeviceType.Wired)
                return {
                    wired: true,
                    label: "Ethernet"
                };
        }
        return null;
    }

    function showNetworkFull(info) {
        if (!info)
            return;
        osdRoot.present(info.wired ? "ethernet" : "wifi-check", info.label, null, 100, 1800);
    }

    function showNetworkOutcome(allowFallback) {
        const info = connectedDeviceInfo();
        if (!info || !osdRoot._netReady || !osdRoot.networkOsd)
            return;
        const c = Networking.connectivity;
        if (c === NetworkConnectivity.Full) {
            showNetworkFull(info);
        } else if (c === NetworkConnectivity.None) {
            osdRoot.present("wifi-alert", "No internet", null, 100, 2200);
            osdRoot.mutedTint = true;
        } else if (c === NetworkConnectivity.Portal) {
            osdRoot.present("network", "Sign in to network", null, 100, 2600);
        } else if (allowFallback) {
            osdRoot.present(info.wired ? "ethernet" : "wifi", info.label, null, 100, 1800);
        }
    }

    function networkDeviceChanged(dev) {
        const key = dev.name || "";
        const prev = osdRoot._netStates[key];
        osdRoot._netStates[key] = dev.state;
        if (prev === dev.state)
            return;
        const isWifi = dev.type === DeviceType.Wifi;
        const isWired = dev.type === DeviceType.Wired;
        if (!isWifi && !isWired)
            return;
        if (!osdRoot._netReady || !osdRoot.networkOsd)
            return;
        if (dev.state === ConnectionState.Connected) {
            osdRoot._lastDisconnectedWifi = isWifi;
            netDisconnectTimer.stop();
            const c = Networking.connectivity;
            if (c === NetworkConnectivity.Full) {
                netOutcomeTimer.stop();
                showNetworkFull(connectedDeviceInfo());
            } else {
                netOutcomeTimer.restart();
            }
        } else if (dev.state === ConnectionState.Disconnected) {
            netOutcomeTimer.stop();
            osdRoot._lastDisconnectedWifi = isWifi;
            netDisconnectTimer.restart();
        }
    }

    function hasConnectedDevice() {
        const ds = Networking.devices.values;
        for (let i = 0; i < ds.length; i++)
            if (ds[i].connected)
                return true;
        return false;
    }

    function networkConnectivityChanged() {
        const c = Networking.connectivity;
        if (osdRoot._lastConnectivity === c)
            return;
        const prev = osdRoot._lastConnectivity;
        osdRoot._lastConnectivity = c;
        if (!osdRoot._netReady || !osdRoot.networkOsd || prev === -1)
            return;
        if (c === NetworkConnectivity.Unknown)
            return;
        if (!connectedDeviceInfo())
            return;
        netOutcomeTimer.stop();
        showNetworkOutcome(false);
    }

    // ── Bluetooth ──────────────────────────────────────────────────────
    property var _btStates: ({})
    property bool _btReady: false

    Timer {
        interval: 2500
        running: true
        onTriggered: osdRoot._btReady = true
    }

    Instantiator {
        model: Bluetooth.devices
        delegate: Connections {
            required property var modelData
            target: modelData
            Component.onCompleted: osdRoot._btStates[modelData.address || modelData.name || ""] = modelData.connected
            function onConnectedChanged() {
                osdRoot.bluetoothDeviceChanged(modelData);
            }
        }
    }

    function isBluetoothAudioDevice(dev) {
        const ic = String(dev.icon || "").toLowerCase();
        if (ic === "")
            return true;
        return ic.indexOf("audio") !== -1 || ic.indexOf("headset") !== -1 || ic.indexOf("headphone") !== -1 || ic.indexOf("speaker") !== -1;
    }

    function bluetoothDeviceChanged(dev) {
        const key = dev.address || dev.name || "";
        const prev = osdRoot._btStates[key];
        const now = !!dev.connected;
        osdRoot._btStates[key] = now;
        if (!osdRoot._btReady || !osdRoot.bluetoothOsd || prev === now)
            return;
        if (!isBluetoothAudioDevice(dev))
            return;
        const label = dev.deviceName || dev.name || "Bluetooth device";
        if (now) {
            osdRoot.present("headphones-bt", label + " connected", null, 100, 1800);
        } else {
            osdRoot.present("headphones-bt", label + " disconnected", null, 100, 1600);
            osdRoot.mutedTint = true;
        }
    }

    // ── Battery ───────────────────────────────────────────────────────
    // UPower is DBus signal-driven; the bar widget already loads the service.
    property int _lastBatteryCategory: -1
    property bool _lastOnBattery: false
    property bool _batInit: false
    property bool _lowWarned: false
    property bool _criticalWarned: false
    property double _lastPlugInAt: 0
    property double _lastPlugOutAt: 0

    Connections {
        target: UPower.displayDevice
        ignoreUnknownSignals: true
        function onStateChanged() {
            osdRoot.batteryChanged();
        }
        function onPercentageChanged() {
            osdRoot.batteryChanged();
        }
    }
    Connections {
        target: UPower
        ignoreUnknownSignals: true
        function onOnBatteryChanged() {
            osdRoot.batteryChanged();
        }
    }
    Timer {
        id: batteryTimer
        interval: 180
        onTriggered: osdRoot.evaluateBattery()
    }

    function batteryCategory(dev) {
        if (!dev)
            return -1;
        switch (dev.state) {
        case UPowerDeviceState.Charging:
        case UPowerDeviceState.PendingCharge:
            return 1;
        case UPowerDeviceState.Discharging:
        case UPowerDeviceState.PendingDischarge:
            return 2;
        case UPowerDeviceState.FullyCharged:
            return 3;
        case UPowerDeviceState.Empty:
            return 4;
        }
        return 0;
    }

    function batteryChanged() {
        const dev = UPower.displayDevice;
        if (!dev || !dev.isLaptopBattery)
            return;
        const cat = batteryCategory(dev);
        const pct = Math.max(0, Math.min(100, Math.round(dev.percentage * 100)));
        if (!_batInit) {
            _lastBatteryCategory = cat;
            _lastOnBattery = UPower.onBattery;
            _lowWarned = _lastOnBattery && pct < 20;
            _criticalWarned = _lastOnBattery && pct <= 5;
            _batInit = true;
            return;
        }
        batteryTimer.restart();
    }

    function evaluateBattery() {
        const dev = UPower.displayDevice;
        if (!dev || !dev.isLaptopBattery)
            return;
        const cat = batteryCategory(dev);
        const pct = Math.max(0, Math.min(100, Math.round(dev.percentage * 100)));
        const onBat = UPower.onBattery;
        if (!_batInit) {
            _lastBatteryCategory = cat;
            _lastOnBattery = onBat;
            _lowWarned = onBat && pct < 20;
            _criticalWarned = onBat && pct <= 5;
            _batInit = true;
            return;
        }
        const prevCat = _lastBatteryCategory;
        const prevOnBat = _lastOnBattery;
        _lastBatteryCategory = cat;
        _lastOnBattery = onBat;
        const catChanged = cat !== prevCat;
        const plugged = prevOnBat && !onBat;
        const unplugged = !prevOnBat && onBat;
        const pluggedIn = !onBat || cat === 1 || cat === 3;
        if (pluggedIn) {
            _lowWarned = false;
            _criticalWarned = false;
        }
        if (!batteryOsd)
            return;
        if (unplugged) {
            _lastPlugOutAt = Date.now();
            osdRoot.present("battery-unplugged", "On battery " + pct + "%", null, 100, 2000);
            osdRoot.orangeTint = true;
            if (pct < 20) {
                osdRoot.urgentTint = true;
                _lowWarned = true;
                _criticalWarned = pct <= 5;
            }
            return;
        }
        if (plugged) {
            _lastPlugInAt = Date.now();
            if (cat === 3 || pct >= 100) {
                osdRoot.present("battery-full", "Fully charged", null, 100, 2000);
                osdRoot.accentTint = true;
            } else {
                osdRoot.present("battery-charging", "Charging " + pct + "%", null, 100, 2000);
                osdRoot.positiveTint = true;
            }
            return;
        }
        if (cat === 3 && catChanged) {
            if (!(pct >= 100 && Date.now() - _lastPlugInAt < 5000)) {
                osdRoot.present("battery-full", "Fully charged", null, 100, 2000);
                osdRoot.accentTint = true;
            }
            return;
        }
        if (cat === 4 && catChanged) {
            osdRoot.present("battery-empty", "Battery empty", null, 100, 2800);
            osdRoot.urgentTint = true;
            _lowWarned = true;
            _criticalWarned = true;
            return;
        }
        if (onBat && pct <= 5 && !_criticalWarned) {
            _criticalWarned = true;
            _lowWarned = true;
            osdRoot.present("battery-empty", "Battery critical " + pct + "%", null, 100, 2800);
            osdRoot.urgentTint = true;
            return;
        }
        if (onBat && pct < 20 && !_lowWarned) {
            _lowWarned = true;
            osdRoot.present("battery-low", "Low battery " + pct + "%", null, 100, 2600);
            osdRoot.urgentTint = true;
            return;
        }
        if (cat === 2 && catChanged && onBat && Date.now() - _lastPlugOutAt > 5000) {
            osdRoot.present("battery-unplugged", "On battery " + pct + "%", null, 100, 2000);
            osdRoot.orangeTint = true;
            if (pct < 20)
                osdRoot.urgentTint = true;
        }
    }
    Timer {
        id: hideTimer
        interval: osdRoot.duration
        onTriggered: osdRoot.close()
    }
    Timer {
        id: unmapTimer
        interval: 180
        onTriggered: {
            if (!osdRoot.opened)
                osdRoot.mapped = false;
        }
    }

    IpcHandler {
        target: "osd"
        function show(payloadJson: string): string {
            osdRoot.open(payloadJson);
            return "ok";
        }
        function close(): string {
            osdRoot.close();
            return "ok";
        }
        function state(): string {
            return osdRoot.opened ? "open" : "closed";
        }
        function ping(): string {
            return "ok";
        }
        function volume(level: string): string {
            osdRoot.present("volume", "", osdRoot.toInt(level), 150, 1400);
            return "ok";
        }
        function brightness(level: string): string {
            osdRoot.showBrightness(level);
            return "ok";
        }
        function muted(): string {
            osdRoot.present("volume-muted", "", osdRoot._lastVol >= 0 ? osdRoot._lastVol : 0, 150, 1400);
            return "ok";
        }
        function mic(level: string): string {
            osdRoot.present("mic", "", osdRoot.toInt(level), 100, 1400);
            return "ok";
        }
        function micmuted(): string {
            osdRoot.present("mic-muted", "", osdRoot._lastMicVol >= 0 ? osdRoot._lastMicVol : 0, 100, 1400);
            return "ok";
        }
        function caps(state: string): string {
            const on = String(state || "").toLowerCase();
            osdRoot.showCaps(on === "on" || on === "1" || on === "true");
            return "ok";
        }
        function num(state: string): string {
            const on = String(state || "").toLowerCase();
            osdRoot.showNum(on === "on" || on === "1" || on === "true");
            return "ok";
        }
        function battery(level: string): string {
            const dev = UPower.displayDevice;
            const pct = level !== "" ? osdRoot.toInt(level) : (dev ? Math.round(dev.percentage * 100) : 0);
            const cat = dev ? osdRoot.batteryCategory(dev) : -1;
            if (cat === 1) {
                osdRoot.present("battery-charging", "Charging " + pct + "%", null, 100, 1800);
                osdRoot.positiveTint = true;
            } else if (cat === 3) {
                osdRoot.present("battery-full", "Fully charged", null, 100, 1800);
                osdRoot.accentTint = true;
            } else {
                const low = pct < 20 && (UPower.onBattery || cat === 2 || cat === 4);
                osdRoot.present(low ? "battery-low" : "battery", low ? "Low " + pct + "%" : pct + "%", null, 100, 1800);
                osdRoot.orangeTint = true;
                if (low)
                    osdRoot.urgentTint = true;
            }
            return "ok";
        }
    }

    LazyLoader {
        active: osdRoot.mapped

        Variants {
            model: Quickshell.screens
            PanelWindow {
                required property var modelData
                screen: modelData
                visible: osdRoot.mapped
                color: "transparent"
                WlrLayershell.namespace: "quickshell-osd"
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                exclusionMode: ExclusionMode.Ignore
                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }
                mask: Region {}

                Rectangle {
                    width: osdRoot.hasProgress ? Math.max(280, row.implicitWidth + 32) : Math.max(240, row.implicitWidth + 32)
                    height: 72
                    radius: Theme.radiusLg
                    color: Qt.alpha(Theme.bg, 0.867)
                    border.color: Qt.alpha(Theme.border, 0.75)
                    border.width: 1
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 48
                    opacity: osdRoot.opened ? 1 : 0
                    Behavior on opacity {
                        NumberAnimation {
                            duration: 140
                            easing.type: Easing.OutCubic
                        }
                    }

                    Row {
                        id: row
                        anchors.centerIn: parent
                        spacing: 16

                        Text {
                            text: osdRoot.icon
                            color: osdRoot._fgColor
                            font.family: Theme.nerdFont
                            font.pixelSize: 28
                            width: 36
                            horizontalAlignment: Text.AlignHCenter
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Rectangle {
                            visible: osdRoot.hasProgress
                            width: 132
                            height: 6
                            radius: 3
                            color: Qt.alpha(Theme.fg, 0.22)
                            anchors.verticalCenter: parent.verticalCenter
                            clip: true
                            Rectangle {
                                height: parent.height
                                width: {
                                    if (!osdRoot.hasProgress)
                                        return 0;
                                    if (osdRoot.maxValue === 150) {
                                        const pct100 = 100 / 150 * parent.width;
                                        const filled = parent.width * (osdRoot.value / osdRoot.maxValue);
                                        return Math.min(filled, pct100);
                                    }
                                    return parent.width * (osdRoot.value / osdRoot.maxValue);
                                }
                                radius: 3
                                color: osdRoot._barColor
                                Behavior on width {
                                    enabled: osdRoot.opened
                                    NumberAnimation {
                                        duration: 140
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }
                            Rectangle {
                                visible: osdRoot.hasProgress && osdRoot.maxValue === 150 && osdRoot.value > 100
                                height: parent.height
                                width: parent.width * (Math.max(0, osdRoot.value - 100) / osdRoot.maxValue)
                                x: parent.width * (100 / 150)
                                radius: 3
                                color: osdRoot.mutedTint ? Qt.alpha(Theme.fg, 0.25) : Theme.urgent
                                Behavior on width {
                                    enabled: osdRoot.opened
                                    NumberAnimation {
                                        duration: 140
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }
                        }

                        Text {
                            visible: osdRoot.message !== "" && osdRoot.hasProgress
                            text: osdRoot.message
                            color: Theme.fg
                            font.family: Theme.monoFont
                            font.pixelSize: 15
                            font.bold: true
                            width: Math.min(220, Math.max(36, implicitWidth))
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            visible: osdRoot.message !== "" && !osdRoot.hasProgress
                            text: osdRoot.message
                            color: Theme.fg
                            font.family: Theme.monoFont
                            font.pixelSize: 13
                            font.bold: true
                            horizontalAlignment: Text.AlignLeft
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }
        }
    }
}
