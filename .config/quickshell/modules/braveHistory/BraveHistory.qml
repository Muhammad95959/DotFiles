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
    property bool loading: false
    property int rowsVisible: 8
    property real aspect: 4 / 3
    readonly property int _rowH: 48
    readonly property int _rowGap: 6
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap
    readonly property var filtered: {
        return allEntries.filter(e => Nav.matches(query, e.title + " " + e.url));
    }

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
        loading = true;
        proc.running = true;
    }
    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        Quickshell.execDetached(["brave-origin", "--test-type", "--password-store=basic", list[idx].url]);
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
        // mktemp gives a 0700 directory, so the copied history is never readable by
        // other users and disappears when the process exits.
        command: ["sh", "-c", ["hist=\"$HOME/.config/BraveSoftware/Brave-Origin/Default/History\"", "d=$(mktemp -d \"${XDG_RUNTIME_DIR:-/tmp}/brave-history.XXXXXX\") || exit 1", "trap 'rm -rf \"$d\"' EXIT", "cp --reflink=auto \"$hist\" \"$d/History\" 2>/dev/null || cp \"$hist\" \"$d/History\" 2>/dev/null", "cp \"${hist}-wal\" \"$d/History-wal\" 2>/dev/null", "cp \"${hist}-journal\" \"$d/History-journal\" 2>/dev/null", "sqlite3 -json \"$d/History\" \"SELECT COALESCE(title, '') AS title, url FROM urls WHERE url NOT LIKE 'file://%' ORDER BY last_visit_time DESC LIMIT 1000;\" 2>/dev/null"].join("\n")]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let rows = [];
                try {
                    rows = JSON.parse(String(text || "[]"));
                } catch (e) {}
                const out = [];
                for (const row of rows) {
                    if (!row || !row.url || row.url.startsWith("file://"))
                        continue;
                    out.push({
                        title: row.title || row.url,
                        url: row.url
                    });
                }
                root.allEntries = out;
                root.loading = false;
                // currentIndex may collapse to -1 while the model is empty; re-clamp once
                // the view has taken the new model.
                Qt.callLater(() => {
                    root.selectedIndex = Nav.at(root.filtered.length, root.selectedIndex);
                });
            }
        }
        onExited: root.loading = false
    }

    LazyLoader {
        active: root.visible
        Variants {
            model: Quickshell.screens
            Modal {
                required property var modelData
                screen: modelData
                namespace: "quickshell-brave-history"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    height: mainCol.implicitHeight + 32
                    width: Math.round(height * root.aspect)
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
                            icon: "󰃥"
                            title: "Brave History"
                            subtitle: root.filtered.length + " / " + root.allEntries.length + " entries"
                            showRefresh: true
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search history…"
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
                            Layout.fillHeight: false
                            clip: true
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
                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 6
                                    anchors.bottomMargin: 6
                                    spacing: 2
                                    Text {
                                        text: del.modelData.title
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        font.bold: root.selectedIndex === del.index
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignLeft
                                    }
                                    Text {
                                        text: del.modelData.url
                                        color: Theme.fg
                                        opacity: 0.55
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        elide: Text.ElideMiddle
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignLeft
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
                                text: root.loading ? "Loading…" : (root.allEntries.length === 0 ? "No history or DB locked" : "No matches")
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
        target: "braveHistory"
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
        name: "braveHistoryToggle"
        description: "Toggle brave history"
        onPressed: root.toggle()
    }
}
