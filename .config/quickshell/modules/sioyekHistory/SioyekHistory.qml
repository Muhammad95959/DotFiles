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
        const q = query.trim();
        if (q === "")
            return allEntries;
        return allEntries.filter(e => Nav.matches(q, e.title + " " + e.path));
    }

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        query = "";
        selectedIndex = 0;
        visible = true;
        refresh();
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
        Quickshell.execDetached(["sioyek", "--new-window", list[idx].path]);
        close();
    }

    onQueryChanged: selectedIndex = 0

    Process {
        id: proc
        command: ["python3", "-c", [
            "import json, os, sqlite3",
            "data = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'sioyek')",
            "shared = os.path.join(data, 'shared.db')",
            "local = os.path.join(data, 'local.db')",
            "def rows(db, sql):",
            "    try:",
            "        con = sqlite3.connect('file:' + db + '?mode=ro', uri=True, timeout=1)",
            "        try:",
            "            return con.execute(sql).fetchall()",
            "        finally:",
            "            con.close()",
            "    except Exception:",
            "        return []",
            "paths = {}",
            "for p, h in rows(local, 'SELECT path, hash FROM document_hash'):",
            "    if p and h:",
            "        paths[h] = p",
            "out, seen = [], set()",
            "for raw, name, _ in rows(shared, 'SELECT path, document_name, last_access_time FROM opened_books ORDER BY last_access_time DESC, id DESC'):",
            "    if not raw:",
            "        continue",
            "    path = os.path.expanduser(paths.get(raw, raw))",
            "    if path in seen or not os.path.exists(path):",
            "        continue",
            "    seen.add(path)",
            "    title = (name or '').strip() or os.path.basename(path) or path",
            "    out.append({'title': title, 'path': path})",
            "    if len(out) >= 1000:",
            "        break",
            "print(json.dumps(out))"
        ].join("\n")]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let list = [];
                try {
                    list = JSON.parse(String(text || "[]"));
                } catch (e) {}
                root.allEntries = Array.isArray(list) ? list : [];
                root.loading = false;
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
                visible: root.visible
                namespace: "quickshell-sioyek-history"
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
                    LayoutMirroring.enabled: false
                    focus: true
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }

                    ColumnLayout {
                        id: mainCol
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: "\uf1c1"
                            title: "Sioyek History"
                            subtitle: root.loading ? "Loading…" : root.filtered.length + " docs • " + root.allEntries.length + " total"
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
                                if (event.key === Qt.Key_R && (event.modifiers & Qt.ControlModifier)) {
                                    root.refresh();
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
                            Layout.fillHeight: true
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
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Text {
                                            text: del.modelData.title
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
                                            text: del.modelData.path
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
                                text: root.loading ? "Loading…" : (root.allEntries.length === 0 ? "No history yet" : "No matches")
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            items: ["↵ Open", "|", "Esc Close", "|", "Ctrl+R Refresh"]
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "sioyekHistory"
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
        name: "sioyekHistoryToggle"
        description: "Toggle sioyek history"
        onPressed: root.toggle()
    }
}
