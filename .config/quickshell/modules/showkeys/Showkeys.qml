pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import "../common"

Scope {
    id: root

    property bool enabled: false
    property bool opened: false
    property string notice: ""
    property int maxHistory: 4
    property int timeout: 1000
    property int restarts: 0
    property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/modules/showkeys/showkeys.py"

    readonly property bool showing: notice.length > 0

    // Appended to in place rather than reassigned so a keystroke only touches the
    // last row instead of rebuilding every delegate.
    ListModel {
        id: history
    }

    function toggle() {
        if (enabled) {
            disable();
            setNotice("Disabled");
        } else {
            enable();
            setNotice("Enabled");
        }
    }
    function enable() {
        enabled = true;
    }
    function disable() {
        enabled = false;
        clear();
    }
    function setNotice(text) {
        notice = text;
        noticeTimer.restart();
    }
    function clear() {
        history.clear();
        opened = false;
    }
    function push(combo) {
        const t = String(combo || "").trim();
        if (t.length === 0)
            return;
        notice = "";
        restarts = 0;

        const n = history.count;
        const last = n > 0 ? history.get(n - 1) : null;
        if (last && last.label === t) {
            history.setProperty(n - 1, "times", last.times + 1);
        } else if (last && t.startsWith(last.label + " + ")) {
            // A held modifier already showed as "CTRL"; collapse "CTRL + A" onto it.
            history.set(n - 1, {
                label: t,
                times: 1
            });
        } else {
            history.append({
                label: t,
                times: 1
            });
            while (history.count > maxHistory)
                history.remove(0);
        }
        opened = true;
        hideTimer.restart();
    }

    onEnabledChanged: {
        restartTimer.stop();
        if (enabled) {
            restarts = 0;
            if (!keyProc.running)
                keyProc.running = true;
        } else {
            keyProc.running = false;
        }
    }

    Process {
        id: keyProc
        running: false
        command: ["python3", root.scriptPath]
        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "").trim();
                if (line.length > 0)
                    root.push(line);
            }
        }
        stderr: SplitParser {
            onRead: data => console.warn(String(data || "").trim())
        }
        onExited: (exitCode, exitStatus) => {
            if (!root.enabled)
                return;
            const delay = Math.min(60000, 2000 * Math.pow(2, Math.min(root.restarts, 5)));
            root.restarts = Math.min(root.restarts + 1, 6);
            console.warn("showkeys: daemon exited code=" + exitCode + " — retrying in " + Math.round(delay / 1000) + "s (in input group? check `groups | grep input`)");
            restartTimer.interval = delay;
            restartTimer.restart();
        }
    }

    Timer {
        id: restartTimer
        interval: 2000
        onTriggered: {
            if (root.enabled && !keyProc.running)
                keyProc.running = true;
        }
    }

    Timer {
        id: hideTimer
        interval: root.timeout
        onTriggered: root.opened = false
    }

    Timer {
        id: noticeTimer
        interval: 750
        onTriggered: root.notice = ""
    }

    IpcHandler {
        target: "showkeys"
        function toggle(): string {
            root.toggle();
            return root.enabled ? "enabled" : "disabled";
        }
        function enable(): string {
            root.enable();
            root.setNotice("Enabled");
            return "enabled";
        }
        function disable(): string {
            root.disable();
            root.setNotice("Disabled");
            return "disabled";
        }
        function push(combo: string): string {
            root.enable();
            root.push(combo);
            return "ok";
        }
        function hide(): string {
            root.opened = false;
            return "ok";
        }
        function clear(): string {
            root.clear();
            return "ok";
        }
        function state(): string {
            return (root.enabled ? "enabled" : "disabled") + " " + (root.opened ? "open" : "closed");
        }
        function ping(): string {
            return "ok";
        }
    }

    // Gated on `enabled` so repeated keystrokes skip window-creation cost.
    LazyLoader {
        active: root.enabled || root.showing

        Variants {
            model: Quickshell.screens
            PanelWindow {
                required property var modelData
                screen: modelData
                visible: root.showing || (root.opened && history.count > 0)
                color: "transparent"
                WlrLayershell.namespace: "quickshell-showkeys"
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
                    id: pill
                    readonly property int pad: 20
                    readonly property int maxWidth: parent.width - 32
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 48
                    width: Math.min(maxWidth, Math.max(140, content.implicitWidth + pad * 2))
                    height: 64
                    radius: Theme.radiusLg
                    color: Qt.alpha(Theme.bg, 0.667)
                    border.color: Qt.alpha(Theme.border, 0.75)
                    border.width: 1
                    opacity: root.opened || root.showing ? 1 : 0
                    Behavior on opacity {
                        NumberAnimation {
                            duration: 140
                            easing.type: Easing.OutCubic
                        }
                    }

                    // Right-aligned and clipped, so a long history loses its oldest
                    // entries off the left edge instead of the newest one.
                    Item {
                        id: viewport
                        anchors.centerIn: parent
                        width: Math.min(pill.width - pill.pad * 2, content.implicitWidth)
                        height: parent.height
                        clip: true

                        Row {
                            id: content
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Row {
                                visible: !root.showing
                                spacing: 10

                                Repeater {
                                    model: history
                                    Row {
                                        id: entry
                                        required property string label
                                        required property int times
                                        required property int index
                                        readonly property bool isLast: index === history.count - 1
                                        spacing: 4

                                        Text {
                                            id: keyText
                                            text: entry.label
                                            color: entry.isLast ? Theme.fg : Qt.alpha(Theme.fg, 0.55)
                                            font.family: Theme.monoFont
                                            font.pixelSize: 22
                                            font.bold: entry.isLast
                                        }
                                        Text {
                                            visible: entry.times > 1
                                            text: "×" + entry.times
                                            color: Theme.accent
                                            font.family: Theme.monoFont
                                            font.pixelSize: 18
                                            font.bold: true
                                            anchors.baseline: keyText.baseline
                                        }
                                        Text {
                                            visible: !entry.isLast
                                            text: "▸"
                                            color: Qt.alpha(Theme.fg, 0.35)
                                            font.family: Theme.monoFont
                                            font.pixelSize: 18
                                        }
                                    }
                                }
                            }

                            Row {
                                visible: root.showing
                                spacing: 10
                                Text {
                                    text: "󰌌"
                                    color: Theme.accent
                                    font.family: Theme.nerdFont
                                    font.pixelSize: 24
                                }
                                Text {
                                    text: root.notice
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 20
                                    font.bold: true
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
