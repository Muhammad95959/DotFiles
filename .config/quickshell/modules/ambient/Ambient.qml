pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtMultimedia

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris

import "../common"

Scope {
    id: root

    property bool enabled: false
    property string filePath: ""
    property real volume: 0.75
    property bool otherPlaying: false
    // When off, ambient never ducks for other audio.
    property bool autoPause: true
    property string lastError: ""
    property bool pathOk: true
    // Text currently in the file field; committed when the dialog closes.
    property string _pathDraft: ""
    property var _pausedKeys: []

    property bool visible: false
    function toggle() {
        visible ? close() : open();
    }
    function open() {
        _pathDraft = filePath;
        visible = true;
    }
    function close() {
        if (visible && _pathDraft !== filePath)
            _setFile(_pathDraft);
        visible = false;
        if (saveTimer.running)
            _saveNow();
    }

    readonly property bool _broken: !pathOk && filePath !== ""
    // Gates MediaPlayer creation and audio polling so disabled ambient costs nothing.
    readonly property bool _audioActive: enabled && filePath !== ""
    // Function, not a binding: change handlers need the live value, not a cached one.
    function _wantPolling() {
        return enabled && autoPause;
    }

    readonly property string status: {
        if (!enabled)
            return "off";
        if (filePath === "")
            return "no file";
        if (otherPlaying)
            return "paused";
        return "playing";
    }

    function _clamp01(v) {
        return isFinite(v) ? Math.max(0, Math.min(1, v)) : 0;
    }
    function _appKey(s) {
        return String(s || "").split(/[._]/)[0].toLowerCase();
    }

    // ── Persistence ────────────────────────────────────────────────────
    function _save() {
        saveTimer.restart();
    }

    function _saveNow() {
        saveTimer.stop();
        stateFile.setText(JSON.stringify({
            enabled: enabled,
            filePath: filePath,
            volume: volume,
            autoPause: autoPause
        }));
    }

    function _applyState(raw) {
        try {
            const d = JSON.parse(String(raw || "{}"));
            if (typeof d.enabled === "boolean")
                enabled = d.enabled;
            if (typeof d.filePath === "string")
                filePath = d.filePath;
            if (typeof d.volume === "number")
                volume = _clamp01(d.volume);
            if (typeof d.autoPause === "boolean")
                autoPause = d.autoPause;
        } catch (e) {}
    }

    function _load() {
        if (!stateFile.loaded)
            stateFile.waitForJob();
        if (stateFile.loaded) {
            _applyState(stateFile.text());
            return;
        }
        if (!legacyState.loaded)
            legacyState.waitForJob();
        if (legacyState.loaded) {
            _applyState(legacyState.text());
            _saveNow();
        }
    }

    // ── File / volume ──────────────────────────────────────────────────
    function _setFile(p) {
        p = String(p || "").trim();
        if (p === filePath) {
            statCheckTimer.restart();
            return;
        }
        lastError = "";
        filePath = p; // onFilePathChanged reloads the source and re-checks the path
        _save();
    }

    function _setVolume(v) {
        volume = _clamp01(v);
        _save();
    }

    function _normalize(p) {
        if (!p)
            return "";
        let s = p;
        const home = Quickshell.env("HOME");
        if (s.startsWith("~/"))
            s = home + s.substring(1);
        else if (s.charAt(0) !== "/" && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s))
            s = home + "/" + s;
        if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(s))
            return s;
        // Percent-encode path segments so QUrl resolves spaces/unicode correctly.
        return "file://" + s.split("/").map(encodeURIComponent).join("/");
    }

    // ── Playback ───────────────────────────────────────────────────────
    // Lazy MediaPlayer child; the inner id is not visible under ComponentBehavior: Bound.
    function _player() {
        return audioLoader.item;
    }

    function _applyPlayback() {
        const p = _player();
        if (!p)
            return;
        if (enabled && filePath !== "" && !otherPlaying) {
            if (p.playbackState !== MediaPlayer.PlayingState)
                p.play();
        } else if (p.playbackState === MediaPlayer.PlayingState) {
            p.pause();
        }
    }

    function _syncSource() {
        statCheckTimer.restart();
        const p = _player();
        if (!p)
            return;
        if (p.playbackState === MediaPlayer.PlayingState)
            p.stop();
        p.source = _normalize(filePath);
        _applyPlayback();
    }

    onEnabledChanged: {
        _save();
        _applyPlayback();
        _updatePolling();
    }
    onOtherPlayingChanged: _applyPlayback()
    onAutoPauseChanged: {
        _save();
        if (!autoPause) {
            resumeTimer.stop();
            if (otherPlaying)
                otherPlaying = false;
            else
                _applyPlayback();
        }
        _updatePolling();
    }
    onFilePathChanged: _syncSource()

    LazyLoader {
        id: audioLoader
        active: root._audioActive

        onActiveChanged: if (active)
            root._syncSource()

        MediaPlayer {
            loops: -1
            audioOutput: AudioOutput {
                volume: root.volume
            }
            onMediaStatusChanged: {
                if (!root.pathOk)
                    return;
                root.lastError = (mediaStatus === MediaPlayer.InvalidMedia) ? "Invalid media" : "";
            }
        }
    }

    Timer {
        id: statCheckTimer
        interval: 150
        repeat: false
        onTriggered: root._runStat(root.filePath)
    }
    Process {
        id: statProc
        onExited: exitCode => {
            root.pathOk = (exitCode === 0);
            if (exitCode !== 0) {
                root.lastError = "File not found or unreadable";
            } else if (root.lastError === "File not found or unreadable") {
                root.lastError = "";
            }
        }
    }
    function _runStat(p) {
        if (!p) {
            root.pathOk = true;
            if (root.lastError === "File not found or unreadable")
                root.lastError = "";
            return;
        }
        statProc.command = ["sh", "-c", "[ -f \"$1\" ] && [ -r \"$1\" ]", "sh", p];
        statProc.running = true;
    }

    // ── Other-audio detection ──────────────────────────────────────────
    // MPRIS is read natively. Non-MPRIS streams are observed through one
    // long-lived `pactl subscribe` instead of a fork per second; a slow safety
    // poll covers any event the subscription misses.
    Process {
        id: audioProc
        command: ["pactl", "-f", "json", "list", "sink-inputs"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let busy = false;
                try {
                    const list = JSON.parse(String(text || "[]"));
                    for (let i = 0; i < list.length; i++) {
                        const si = list[i];
                        if (si.corked || si.mute)
                            continue;
                        const props = si.properties || {};
                        if (String(props["media.class"] || "") !== "Stream/Output/Audio")
                            continue;
                        const app = String(props["application.name"] || "").toLowerCase();
                        const node = String(props["node.name"] || "").toLowerCase();
                        if (app.includes("quickshell") || node.includes("quickshell"))
                            continue;
                        const key = root._appKey(app);
                        if (key && root._pausedKeys.indexOf(key) >= 0)
                            continue;
                        busy = true;
                        break;
                    }
                } catch (e) {}
                if (!root.autoPause)
                    return;
                if (busy)
                    root._onExternalBusy();
                else
                    root._onExternalIdle();
            }
        }
    }

    Process {
        id: audioSub
        command: ["pactl", "subscribe"]
        stdout: SplitParser {
            onRead: line => {
                if (String(line).indexOf("sink-input") >= 0)
                    root._scheduleAudioCheck();
            }
        }
        onExited: if (root._wantPolling())
            audioSubRestart.start()
    }

    Timer {
        id: audioSubRestart
        interval: 2000
        repeat: false
        onTriggered: if (root._wantPolling() && !audioSub.running)
            audioSub.running = true
    }

    // Coalesces bursts of pactl events into a single check.
    Timer {
        id: audioDebounce
        interval: 120
        repeat: false
        onTriggered: root._checkExternalAudio()
    }

    // Safety poll: catches state changes the subscription misses.
    Timer {
        id: audioTimer
        interval: 5000
        repeat: true
        running: false
        triggeredOnStart: true
        onTriggered: root._checkExternalAudio()
    }

    Timer {
        id: resumeTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (root.autoPause && root.otherPlaying)
                root.otherPlaying = false;
        }
    }

    function _scheduleAudioCheck() {
        if (root._wantPolling())
            audioDebounce.restart();
    }

    function _updatePolling() {
        if (_wantPolling())
            _startPolling();
        else
            _stopPolling();
    }
    function _startPolling() {
        if (!audioTimer.running)
            audioTimer.start();
        if (!audioSub.running)
            audioSub.running = true;
    }
    function _stopPolling() {
        if (audioTimer.running)
            audioTimer.stop();
        audioDebounce.stop();
        if (audioSub.running)
            audioSub.running = false;
    }

    function _mprisState() {
        let playing = false;
        const paused = [];
        let players = [];
        try {
            players = Mpris.players.values;
        } catch (e) {
            return {
                playing: false,
                paused: []
            };
        }
        for (let i = 0; i < players.length; i++) {
            const p = players[i];
            if (p.isPlaying) {
                playing = true;
            } else {
                const key = _appKey(p.desktopEntry || p.identity);
                if (key)
                    paused.push(key);
            }
        }
        return {
            playing: playing,
            paused: paused
        };
    }

    function _checkExternalAudio() {
        const st = _mprisState();
        _pausedKeys = st.paused;
        if (st.playing) {
            _onExternalBusy();
            return;
        }
        if (!audioProc.running)
            audioProc.running = true;
    }

    function _onExternalBusy() {
        if (!root.autoPause)
            return;
        resumeTimer.stop();
        if (!root.otherPlaying)
            root.otherPlaying = true;
    }
    function _onExternalIdle() {
        if (!root.autoPause)
            return;
        // Never restart the timer here or polls would postpone resume forever.
        if (root.otherPlaying && !resumeTimer.running)
            resumeTimer.start();
    }

    FileView {
        id: stateFile
        path: Quickshell.stateDir + "/ambient.json"
        blockLoading: true
        printErrors: false
    }

    // One-time migration from the old config-dir location.
    FileView {
        id: legacyState
        path: Quickshell.env("HOME") + "/.config/quickshell/ambient.json"
        blockLoading: true
        printErrors: false
    }

    Timer {
        id: saveTimer
        interval: 350
        repeat: false
        onTriggered: root._saveNow()
    }

    Component.onCompleted: _load()

    Process {
        id: pasteProc
        command: ["sh", "-c", "wl-paste 2>/dev/null | head -c 2048"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const p = String(text || "").trim();
                if (p) {
                    root._pathDraft = p;
                    root._setFile(p);
                }
            }
        }
    }
    function _paste() {
        pasteProc.running = true;
    }

    // ── UI ─────────────────────────────────────────────────────────────
    component Switch: Rectangle {
        id: sw
        property bool checked: false
        signal toggled
        width: 44
        height: 24
        radius: 12
        color: sw.checked ? Theme.accent : Qt.alpha(Theme.fg, 0.15)
        border.color: sw.checked ? Theme.accent : Theme.border
        border.width: 1
        Rectangle {
            width: 18
            height: 18
            radius: 9
            anchors.verticalCenter: parent.verticalCenter
            x: sw.checked ? sw.width - width - 3 : 3
            color: sw.checked ? Theme.bg : Theme.fg
            Behavior on x {
                NumberAnimation {
                    duration: 120
                }
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: sw.toggled()
        }
    }

    component SettingRow: Rectangle {
        id: row
        default property alias content: rowLayout.data
        property string label: ""
        property string description: ""
        Layout.fillWidth: true
        height: row.description !== "" ? 56 : 44
        radius: Theme.radiusMd
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        RowLayout {
            id: rowLayout
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 8
            spacing: 10
            ColumnLayout {
                spacing: 2
                Layout.alignment: Qt.AlignVCenter
                Text {
                    text: row.label
                    color: Theme.fg
                    font.family: Theme.monoFont
                    font.pixelSize: 12
                    font.bold: true
                }
                Text {
                    visible: row.description !== ""
                    text: row.description
                    color: Theme.fg
                    opacity: 0.55
                    font.family: Theme.monoFont
                    font.pixelSize: 10
                }
            }
            Item {
                Layout.fillWidth: true
            }
        }
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: Quickshell.screens

            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-ambient"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    width: (content.implicitHeight + 32) * 4 / 3
                    height: content.implicitHeight + 32
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    focus: true
                    LayoutMirroring.enabled: false

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.close();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Space) {
                            root.enabled = !root.enabled;
                            event.accepted = true;
                        } else if (event.key === Qt.Key_A) {
                            root.autoPause = !root.autoPause;
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Left) {
                            root._setVolume(root.volume - 0.05);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Right) {
                            root._setVolume(root.volume + 0.05);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_P) {
                            root._paste();
                            event.accepted = true;
                        }
                    }
                    Component.onCompleted: forceActiveFocus()

                    // Keeps dialog clicks from reaching the full-screen closer behind it.
                    MouseArea {
                        anchors.fill: parent
                    }

                    ColumnLayout {
                        id: content
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: "󰝚"
                            iconColor: Theme.accent
                            title: "Ambient Audio"
                            subtitle: "Status: " + root.status + (root._broken ? " (broken)" : "")
                            subtitleColor: root._broken ? Theme.urgent : (root.status === "playing" ? Theme.accent : (root.status === "paused" ? Theme.urgent : Theme.fg))
                            subtitleOpacity: 0.7
                            onClose: root.close()
                        }

                        SettingRow {
                            label: "Enable"
                            Switch {
                                checked: root.enabled
                                onToggled: root.enabled = !root.enabled
                            }
                        }

                        SettingRow {
                            label: "Auto-pause"
                            description: "Pause when other audio plays"
                            Switch {
                                checked: root.autoPause
                                onToggled: root.autoPause = !root.autoPause
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text {
                                text: "Audio file"
                                color: Theme.fg
                                opacity: 0.7
                                font.family: Theme.monoFont
                                font.pixelSize: 10
                                font.bold: true
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 40
                                    radius: Theme.radiusMd
                                    color: Theme.surface
                                    border.color: root._broken ? Theme.urgent : (pathField.activeFocus ? Qt.alpha(Theme.fg, 0.4) : Theme.border)
                                    border.width: 1
                                    clip: true
                                    TextInput {
                                        id: pathField
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        verticalAlignment: Text.AlignVCenter
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        text: root.filePath
                                        activeFocusOnTab: false
                                        onTextChanged: root._pathDraft = text
                                        onEditingFinished: root._setFile(text)
                                        Keys.onPressed: event => {
                                            if (event.key === Qt.Key_Escape) {
                                                root.close();
                                                event.accepted = true;
                                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                root._setFile(text);
                                                root.close();
                                                event.accepted = true;
                                            }
                                        }
                                    }
                                    Text {
                                        visible: pathField.text === ""
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "/path/to/audio.mp3"
                                        color: Theme.fg
                                        opacity: 0.4
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                    }
                                }
                            }
                            Text {
                                visible: root.lastError !== ""
                                text: root.lastError
                                color: Theme.urgent
                                font.family: Theme.monoFont
                                font.pixelSize: 10
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: "Volume"
                                    color: Theme.fg
                                    opacity: 0.7
                                    font.family: Theme.monoFont
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                Text {
                                    text: Math.round(root.volume * 100) + "%"
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 18
                                radius: 4
                                color: Theme.surface
                                border.color: Theme.border
                                border.width: 1
                                Rectangle {
                                    height: parent.height
                                    width: Math.max(2, parent.width * root.volume)
                                    radius: 3
                                    color: Theme.accent
                                }
                                Rectangle {
                                    x: Math.max(0, Math.min(parent.width - 8, parent.width * root.volume - 8))
                                    y: 1
                                    width: 16
                                    height: parent.height - 2
                                    radius: 4
                                    color: Theme.fg
                                    opacity: 0.9
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => root._setVolume(mouse.x / width)
                                    onPositionChanged: mouse => {
                                        if (pressed)
                                            root._setVolume(mouse.x / width);
                                    }
                                }
                            }
                        }

                        KeyHints {
                            items: ["Space Toggle", "|", "A Auto-pause", "|", "P Paste", "|", "←/→ Vol", "|", "Esc Close"]
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "ambient"
        function toggle() {
            root.toggle();
            return root.visible ? "open" : "closed";
        }
        function open() {
            root.open();
            return "ok";
        }
        function close() {
            root.close();
            return "ok";
        }
        function enable() {
            root.enabled = true;
            return "ok";
        }
        function disable() {
            root.enabled = false;
            return "ok";
        }
        function status() {
            return root.status + " autopause=" + (root.autoPause ? "on" : "off") + " file=" + root.filePath + " vol=" + root.volume.toFixed(2);
        }
        function setFile(p: string) {
            root._setFile(p);
            return "ok";
        }
        function setVolume(v: double) {
            root._setVolume(v);
            return "ok";
        }
        function autopause(v: string) {
            const s = String(v || "toggle").toLowerCase();
            if (s === "on" || s === "1" || s === "true")
                root.autoPause = true;
            else if (s === "off" || s === "0" || s === "false")
                root.autoPause = false;
            else
                root.autoPause = !root.autoPause;
            return root.autoPause ? "on" : "off";
        }
    }

    GlobalShortcut {
        name: "ambientToggle"
        description: "Toggle ambient audio panel"
        onPressed: root.toggle()
    }
}
