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
    property string query: ""
    property int selectedIndex: 0
    property var allEntries: []
    property int rowsVisible: 8
    property real aspect: 4 / 3
    readonly property int _rowH: 48
    readonly property int _rowGap: 6
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap
    readonly property var filtered: allEntries.filter(p => Nav.matches(query, p))

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        visible = true;
    }
    function close() {
        visible = false;
    }
    function refresh() {
        if (proc.running)
            return;
        proc.running = true;
    }
    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        Quickshell.execDetached(["zathura", "--", list[idx]]);
        close();
    }

    onQueryChanged: selectedIndex = 0
    onVisibleChanged: {
        query = "";
        selectedIndex = 0;
        if (visible)
            refresh();
    }

    Process {
        id: proc
        command: ["sh", "-c", ["DB=\"${XDG_DATA_HOME:-$HOME/.local/share}/zathura/bookmarks.sqlite\"", "sqlite3 \"$DB\" \"SELECT file FROM fileinfo ORDER BY time DESC\" 2>/dev/null | while IFS= read -r path; do", "  [ -e \"$path\" ] && printf '%s\\n' \"$path\"", "done"].join("\n")]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                root.allEntries = String(text || "").split("\n").map(s => s.trim()).filter(s => s.length > 0);
                root.selectedIndex = Nav.at(root.filtered.length, root.selectedIndex);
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
                namespace: "quickshell-zathura-history"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    height: Math.min(mainCol.implicitHeight + 32, parent.height - 48)
                    width: Math.min(Math.round(height * root.aspect), parent.width - 48)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    MouseArea {
                        anchors.fill: parent
                    }

                    ColumnLayout {
                        id: mainCol
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: "\uf1c1"
                            title: "Zathura History"
                            subtitle: root.filtered.length + " docs • " + root.allEntries.length + " total"
                            showRefresh: true
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search document…"
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.activateAt(root.selectedIndex)
                            onKeyPressed: event => {
                                if (event.key === Qt.Key_Escape) {
                                    root.close();
                                    event.accepted = true;
                                    return;
                                }
                                const ni = Nav.keyIndex(event, root.filtered.length, root.selectedIndex, 1, root.rowsVisible);
                                if (ni >= 0) {
                                    root.selectedIndex = ni;
                                    event.accepted = true;
                                }
                            }
                        }

                        ListView {
                            id: listView
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.listH
                            Layout.maximumHeight: root.listH
                            Layout.minimumHeight: 0
                            Layout.fillHeight: true
                            clip: true
                            LayoutMirroring.enabled: false
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root._rowGap
                            model: root.filtered
                            currentIndex: root.selectedIndex
                            onCurrentIndexChanged: {
                                if (currentIndex < 0)
                                    return;
                                root.selectedIndex = currentIndex;
                                Nav.snap(listView, currentIndex, 1, root.rowsVisible);
                            }
                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: listView.width
                                height: root._rowH
                                radius: Theme.radiusSm
                                color: root.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: root.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text {
                                        text: "\uf1c1"
                                        color: Theme.fg
                                        opacity: 0.7
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 12
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Text {
                                            text: del.modelData.split("/").pop()
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: root.selectedIndex === del.index
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                        }
                                        Text {
                                            text: del.modelData
                                            color: Theme.fg
                                            opacity: 0.55
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            Layout.fillWidth: true
                                            elide: Text.ElideMiddle
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                        }
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.selectedIndex === del.index)
                                            root.activateAt(del.index);
                                        else
                                            root.selectedIndex = del.index;
                                    }
                                }
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: root.filtered.length === 0
                                text: root.allEntries.length === 0 ? "No history yet" : "No matches"
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            items: ["↵ Open", "|", "Esc Close"]
                        }
                    }

                    Component.onCompleted: searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "zathuraHistory"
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
        name: "zathuraHistoryToggle"
        description: "Toggle zathura history"
        onPressed: root.toggle()
    }
}
