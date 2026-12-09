pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: pmRoot
    property bool visible: false

    // Layer surface is created on the monitor that is focused when the menu
    // opens, so a multi-monitor setup gets one window, not one per screen.
    property var _screen: null

    function open() {
        if (visible)
            return;
        _screen = Screens.focusedScreen();
        visible = true;
    }
    function close() {
        visible = false;
    }
    function toggle() {
        visible ? close() : open();
    }

    onVisibleChanged: if (visible) {
        selectedIndex = 0;
        uptimeProc.running = true;
    }

    property int selectedIndex: 0
    readonly property int columns: 3
    readonly property int rows: Math.ceil(actions.length / columns)

    function activate(idx) {
        if (idx < 0 || idx >= actions.length)
            return;
        Quickshell.execDetached(actions[idx].cmd);
        close();
    }

    readonly property var actions: [
        {
            label: "Lock",
            icon: "",
            hint: "K",
            key: Qt.Key_K,
            cmd: ["loginctl", "lock-session"]
        },
        {
            label: "Suspend",
            icon: "󰒲",
            hint: "U",
            key: Qt.Key_U,
            cmd: ["systemctl", "suspend"]
        },
        {
            label: "Logout",
            icon: "󰍃",
            hint: "L",
            key: Qt.Key_L,
            cmd: ["hyprctl", "dispatch", "hl.dsp.exit()"]
        },
        {
            label: "Soft-Reboot",
            icon: "",
            hint: "S",
            key: Qt.Key_S,
            cmd: ["systemctl", "soft-reboot"]
        },
        {
            label: "Reboot",
            icon: "",
            hint: "R",
            key: Qt.Key_R,
            cmd: ["systemctl", "reboot"]
        },
        {
            label: "Poweroff",
            icon: "",
            hint: "P",
            key: Qt.Key_P,
            cmd: ["systemctl", "poweroff"]
        }
    ]

    property string uptimeText: "—"
    Process {
        id: uptimeProc
        command: ["sh", "-c", "u=$(uptime -p 2>/dev/null); echo \"${u#up }\""]
        stdout: SplitParser {
            onRead: data => {
                const v = data.trim();
                if (v.length > 0)
                    pmRoot.uptimeText = v;
            }
        }
    }
    Timer {
        interval: 60000
        running: pmRoot.visible
        repeat: true
        onTriggered: uptimeProc.running = true
    }

    LazyLoader {
        active: pmRoot.visible

        Variants {
            model: pmRoot._screen ? [pmRoot._screen] : []

            Modal {
                required property var modelData
                screen: modelData
                visible: pmRoot.visible
                namespace: "quickshell-power-menu"
                onDismissed: pmRoot.close()

                Rectangle {
                    width: Math.min(640, parent.width - 32)
                    height: Math.min(400, parent.height - 32)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    focus: true

                    // Swallow clicks on the backdrop so only outside clicks dismiss.
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            pmRoot.close();
                            event.accepted = true;
                            return;
                        }
                        const ni = Nav.keyIndex(event, pmRoot.actions.length, pmRoot.selectedIndex, pmRoot.columns, pmRoot.rows);
                        if (ni >= 0) {
                            pmRoot.selectedIndex = ni;
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            pmRoot.activate(pmRoot.selectedIndex);
                            event.accepted = true;
                            return;
                        }
                        for (let i = 0; i < pmRoot.actions.length; i++) {
                            if (event.key === pmRoot.actions[i].key) {
                                pmRoot.activate(i);
                                event.accepted = true;
                                return;
                            }
                        }
                        const digit = event.key - Qt.Key_1;
                        if (digit >= 0 && digit < pmRoot.actions.length) {
                            pmRoot.activate(digit);
                            event.accepted = true;
                        }
                    }

                    Component.onCompleted: if (pmRoot.visible)
                        forceActiveFocus()

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 18
                        spacing: 16

                        ModalHeader {
                            icon: "\uf011"
                            title: "Power Menu"
                            subtitle: "Select an action"
                            onClose: pmRoot.close()
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                            opacity: 0.6
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: pmRoot.columns
                            rowSpacing: 12
                            columnSpacing: 12

                            Repeater {
                                model: pmRoot.actions

                                Rectangle {
                                    id: btn
                                    required property var modelData
                                    required property int index
                                    readonly property bool sel: pmRoot.selectedIndex === index

                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: Theme.radiusLg
                                    color: btn.sel ? Theme.surfaceHover : Theme.surface
                                    border.color: btn.sel ? Theme.fg : Theme.border
                                    border.width: btn.sel ? 1.4 : 1
                                    scale: btn.sel ? 1.02 : 1

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: 120
                                        }
                                    }
                                    Behavior on border.color {
                                        ColorAnimation {
                                            duration: 120
                                        }
                                    }
                                    Behavior on scale {
                                        NumberAnimation {
                                            duration: 120
                                            easing.type: Easing.OutCubic
                                        }
                                    }

                                    ColumnLayout {
                                        anchors.centerIn: parent
                                        spacing: 10

                                        Rectangle {
                                            Layout.alignment: Qt.AlignHCenter
                                            implicitWidth: 56
                                            implicitHeight: 56
                                            radius: 16
                                            color: btn.sel ? Qt.alpha(Theme.fg, 0.08) : Theme.bg
                                            border.color: btn.sel ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                            border.width: 1
                                            Text {
                                                anchors.centerIn: parent
                                                text: btn.modelData.icon
                                                color: Theme.fg
                                                font.family: Theme.nerdFont
                                                font.pixelSize: 26
                                            }
                                        }

                                        Text {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: btn.modelData.label
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: btn.sel
                                        }
                                    }

                                    Rectangle {
                                        width: 22
                                        height: 18
                                        radius: 4
                                        color: btn.sel ? Theme.fg : Theme.surfaceHover
                                        border.color: btn.sel ? Theme.fg : Theme.border
                                        border.width: 1
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.topMargin: 8
                                        anchors.rightMargin: 8
                                        Text {
                                            anchors.centerIn: parent
                                            text: btn.modelData.hint
                                            color: btn.sel ? Theme.bg : Theme.fg
                                            opacity: btn.sel ? 1 : 0.6
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (btn.sel)
                                                pmRoot.activate(btn.index);
                                            else
                                                pmRoot.selectedIndex = btn.index;
                                        }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                            opacity: 0.6
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 8
                            Text {
                                text: "\uf017"
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.nerdFont
                                font.pixelSize: 12
                            }
                            Text {
                                text: "Uptime: " + pmRoot.uptimeText
                                color: Theme.fg
                                opacity: 0.75
                                font.family: Theme.monoFont
                                font.pixelSize: 11
                            }
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "powermenu"
        function toggle() {
            pmRoot.toggle();
        }
        function open() {
            pmRoot.open();
        }
        function close() {
            pmRoot.close();
        }
    }

    GlobalShortcut {
        name: "powermenuToggle"
        description: "Toggle power menu"
        onPressed: pmRoot.toggle()
    }
}
