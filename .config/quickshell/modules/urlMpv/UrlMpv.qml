pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: root
    property bool visible: false
    property string clipboardUrl: ""
    property int selectedIndex: 4
    property real aspect: 4 / 3
    // label: mpv height suffix. height: numeric cap. dim: frame size. tag: badge.
    readonly property var qualities: [
        {
            label: "144p",
            height: 144,
            dim: "256×144",
            tag: "Min"
        },
        {
            label: "240p",
            height: 240,
            dim: "426×240",
            tag: "Low"
        },
        {
            label: "360p",
            height: 360,
            dim: "640×360",
            tag: "nHD"
        },
        {
            label: "480p",
            height: 480,
            dim: "854×480",
            tag: "SD"
        },
        {
            label: "720p",
            height: 720,
            dim: "1280×720",
            tag: "HD"
        },
        {
            label: "1080p",
            height: 1080,
            dim: "1920×1080",
            tag: "Full HD"
        }
    ]
    readonly property var currentQuality: qualities[selectedIndex] ?? qualities[4]
    readonly property string urlText: clipboardUrl === "" ? "Clipboard empty — copy a URL first" : clipboardUrl
    readonly property bool clipboardIsValidUrl: /^[A-Za-z][A-Za-z0-9+.-]*:\/\/\S+$/.test(clipboardUrl)
    readonly property int rowsVisible: 6
    readonly property int _rowH: 40
    readonly property int _rowGap: 6
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        visible = true;
        fetchClipboard();
    }
    function close() {
        visible = false;
    }
    function fetchClipboard() {
        if (clipProc.running)
            return;
        clipProc.running = true;
    }
    function activate() {
        const url = clipboardUrl.trim();
        if (url.length === 0)
            return;
        const h = currentQuality.height;
        // argv form: no shell, so the URL never needs quoting.
        Quickshell.execDetached(["mpv", "--ytdl-format=bestvideo[height<=" + h + "]+bestaudio/best[height<=" + h + "]", "--", url]);
        close();
    }

    Process {
        id: clipProc
        command: ["sh", "-c", "wl-paste 2>/dev/null | head -c 2048"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.clipboardUrl = String(text || "").trim()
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
                namespace: "quickshell-url-mpv"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    // Clamp to the screen so short displays still show the whole dialog.
                    height: Math.min(mainCol.implicitHeight + 32, parent.height - 48)
                    width: Math.min(Math.round(height * root.aspect), parent.width - 48)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    LayoutMirroring.enabled: false
                    focus: true
                    // Swallow clicks inside the dialog; the backdrop handles dismissal.
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.activate();
                        } else {
                            const n = root.qualities.length;
                            let next = Nav.keyIndex(event, n, root.selectedIndex, 1, root.rowsVisible);
                            if (next < 0 && event.key === Qt.Key_Home)
                                next = Nav.first(n);
                            else if (next < 0 && event.key === Qt.Key_End)
                                next = Nav.last(n);
                            if (next < 0)
                                return;
                            root.selectedIndex = next;
                        }
                        event.accepted = true;
                    }
                    Component.onCompleted: if (root.visible)
                        forceActiveFocus()
                    Connections {
                        target: root
                        function onVisibleChanged() {
                            if (root.visible)
                                container.forceActiveFocus();
                        }
                    }

                    ColumnLayout {
                        id: mainCol
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: "󰛨"
                            iconColor: Theme.accent
                            title: "Open URL in MPV"
                            subtitle: root.clipboardUrl === "" ? "No URL" : root.currentQuality.label + " • " + root.qualities.length + " qualities"
                            showRefresh: true
                            onRefresh: root.fetchClipboard()
                            onClose: root.close()
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 42
                            radius: Theme.radiusMd
                            color: Theme.surface
                            border.color: Theme.border
                            border.width: 1
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 8
                                Text {
                                    text: "\uf0ea"
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.nerdFont
                                    font.pixelSize: 14
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: root.urlText
                                    color: root.clipboardUrl === "" ? Qt.alpha(Theme.fg, 0.5) : (root.clipboardIsValidUrl ? Theme.fg : Theme.urgent)
                                    font.family: Theme.monoFont
                                    font.pixelSize: 12
                                    elide: Text.ElideMiddle
                                    maximumLineCount: 1
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: "Select quality → mpv --ytdl-format"
                            color: Theme.fg
                            opacity: 0.45
                            font.family: Theme.monoFont
                            font.pixelSize: 10
                            horizontalAlignment: Text.AlignHCenter
                            visible: root.clipboardUrl !== ""
                        }

                        ListView {
                            id: qList
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.listH
                            // Shrinks (and scrolls) when the dialog is clamped on a short screen.
                            Layout.fillHeight: true
                            clip: true
                            spacing: root._rowGap
                            boundsBehavior: Flickable.StopAtBounds
                            model: root.qualities
                            currentIndex: root.selectedIndex
                            onCurrentIndexChanged: if (currentIndex >= 0)
                                Nav.follow(qList, currentIndex)
                            Component.onCompleted: Nav.follow(qList, root.selectedIndex)
                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: qList.width
                                height: root._rowH
                                radius: Theme.radiusSm
                                color: root.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: root.selectedIndex === index ? Qt.alpha(Theme.accent, 0.5) : Theme.border
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Rectangle {
                                        width: 26
                                        height: 26
                                        radius: 6
                                        color: root.selectedIndex === del.index ? Qt.alpha(Theme.accent, 0.18) : Qt.alpha(Theme.fg, 0.06)
                                        border.color: root.selectedIndex === del.index ? Qt.alpha(Theme.accent, 0.3) : "transparent"
                                        border.width: 1
                                        Text {
                                            anchors.centerIn: parent
                                            text: "\uf03d"
                                            color: root.selectedIndex === del.index ? Theme.accent : Theme.fg
                                            opacity: root.selectedIndex === del.index ? 1 : 0.6
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 11
                                        }
                                    }
                                    ColumnLayout {
                                        spacing: 0
                                        Layout.preferredWidth: 70
                                        Text {
                                            text: del.modelData.label
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: true
                                            lineHeight: 1
                                        }
                                        Text {
                                            text: del.modelData.dim
                                            color: Theme.fg
                                            opacity: 0.45
                                            font.family: Theme.monoFont
                                            font.pixelSize: 9
                                            lineHeight: 1
                                        }
                                    }
                                    Item {
                                        Layout.fillWidth: true
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: labelText.implicitWidth + 14
                                        Layout.preferredHeight: 22
                                        radius: 11
                                        color: root.selectedIndex === del.index ? Theme.accent : Qt.alpha(Theme.fg, 0.08)
                                        border.color: root.selectedIndex === del.index ? Theme.accent : Qt.alpha(Theme.fg, 0.12)
                                        border.width: 1
                                        Text {
                                            id: labelText
                                            anchors.centerIn: parent
                                            text: del.modelData.tag
                                            color: root.selectedIndex === del.index ? Theme.bg : Theme.fg
                                            opacity: root.selectedIndex === del.index ? 1 : 0.7
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            font.bold: root.selectedIndex === del.index
                                        }
                                    }
                                    Text {
                                        text: "\uf00c"
                                        color: Theme.accent
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 14
                                        visible: root.selectedIndex === del.index
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.selectedIndex === del.index)
                                            root.activate();
                                        else
                                            root.selectedIndex = del.index;
                                    }
                                }
                            }
                        }

                        KeyHints {
                            items: ["↵ Play", "|", "Esc Close"]
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "urlMpv"
        function toggle(): string {
            root.toggle();
            return root.visible ? "open" : "closed";
        }
        function open(): string {
            root.open();
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }
    GlobalShortcut {
        name: "urlMpvToggle"
        description: "Toggle url→mpv"
        onPressed: root.toggle()
    }
}
