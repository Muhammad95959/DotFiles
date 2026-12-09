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
    function toggle() {
        visible ? close() : open();
    }
    function open() {
        visible = true;
    }
    function close() {
        visible = false;
    }

    property string query: ""
    property string sourceFilter: "All"
    property int selectedIndex: 0
    property var allEntries: []
    property bool loading: false
    property int rowsVisible: 8
    property real aspect: 4 / 3
    readonly property int _rowH: 40
    readonly property int _rowGap: 6
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap

    readonly property var sourceFilters: [
        {
            key: "All",
            label: "All",
            hint: "A"
        },
        {
            key: "File",
            label: "Files",
            hint: "F"
        },
        {
            key: "Url",
            label: "URL",
            hint: "U"
        }
    ]

    readonly property var filtered: {
        const q = query.toLowerCase().trim();
        const f = sourceFilter;
        let list = [];
        for (let i = 0; i < allEntries.length; i++) {
            const e = allEntries[i];
            const isUrl = e.isUrl;
            if (f === "File" && isUrl)
                continue;
            if (f === "Url" && !isUrl)
                continue;
            if (q !== "" && !Nav.matches(q, e.title + " " + e.path))
                continue;
            list.push(e);
        }
        return list;
    }

    function trySourceFilter(event) {
        if (!(event.modifiers & Qt.AltModifier))
            return false;
        const f = hintState.find(event, sourceFilters);
        if (!f)
            return false;
        sourceFilter = f.key;
        event.accepted = true;
        return true;
    }

    onQueryChanged: selectedIndex = 0
    onSourceFilterChanged: selectedIndex = 0
    onVisibleChanged: {
        hintState.reset();
        query = "";
        selectedIndex = 0;
        if (visible) {
            sourceFilter = "All";
            refresh();
        }
    }

    function refresh() {
        if (proc.running)
            return;
        allEntries = [];
        loading = true;
        proc.running = true;
    }
    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        const e = list[idx];
        Quickshell.execDetached(["mpv", "--", e.path]);
        close();
    }

    Hints {
        id: hintState
    }

    Process {
        id: proc
        command: ["python3", "-c", ["import os, re, json", "p = os.path.join(os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config'), 'mpv', 'history.log')", "out, seen = [], set()", "try:", "    lines = open(p, encoding='utf-8', errors='ignore').read().splitlines()", "except OSError:", "    lines = []", "for raw in reversed(lines):", "    m = re.match(r'^\\[.*?\\] \"(.*?)\" \\| (.*)$', raw)", "    if not m:", "        continue", "    title, path = m.group(1).strip(), m.group(2).strip()", "    if not path:", "        continue", "    is_url = re.match(r'^[A-Za-z][A-Za-z0-9+.-]*://', path) is not None", "    if not is_url:", "        path = os.path.expanduser(path)", "        if not os.path.exists(path):", "            continue", "    if path in seen:", "        continue", "    seen.add(path)", "    if not title:", "        title = os.path.basename(path) or path", "    out.append({\"title\": title.replace('\\t', ' '), \"path\": path, \"isUrl\": is_url})", "    if len(out) >= 1000:", "        break", "print(json.dumps(out))"].join("\n")]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let list = [];
                try {
                    list = JSON.parse(String(text || "[]"));
                } catch (e) {}
                root.allEntries = Array.isArray(list) ? list : [];
                root.loading = false;
                if (root.selectedIndex < 0 || root.selectedIndex >= root.filtered.length)
                    root.selectedIndex = 0;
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
                namespace: "quickshell-mpv-history"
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
                        hintState.press(event);
                        if (root.trySourceFilter(event))
                            return;
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                        }
                    }
                    Keys.onReleased: event => hintState.release(event)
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
                            icon: "󰎁"
                            title: "MPV History"
                            subtitle: root.loading ? "Loading…" : root.filtered.length + " videos • " + root.allEntries.length + " total • " + root.sourceFilter
                            showRefresh: true
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search video…"
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.activateAt(root.selectedIndex)
                            onKeyPressed: event => {
                                hintState.press(event);
                                if (root.trySourceFilter(event))
                                    return;
                                if (event.key === Qt.Key_Escape) {
                                    if (searchField.text.length > 0) {
                                        searchField.text = "";
                                        root.query = "";
                                    } else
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
                            onKeyReleased: event => hintState.release(event)
                        }

                        Flickable {
                            id: filterFlick
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            contentWidth: filterChips.width
                            contentHeight: 32
                            clip: true
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            Chips {
                                id: filterChips
                                height: 32
                                x: Math.max(0, (filterFlick.width - width) / 2)
                                items: root.sourceFilters
                                current: root.sourceFilter
                                hints: hintState
                                onPicked: key => root.sourceFilter = key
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
                                        text: del.modelData.isUrl ? "\uf16a" : "\uf008"
                                        color: Theme.fg
                                        opacity: 0.7
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 12
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Text {
                                            text: del.modelData.title
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                            font.bold: root.selectedIndex === del.index
                                        }
                                        Text {
                                            text: del.modelData.path
                                            color: Theme.fg
                                            opacity: 0.45
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            elide: Text.ElideMiddle
                                            Layout.fillWidth: true
                                            visible: !del.modelData.isUrl || root.filtered.length < 40
                                        }
                                    }
                                    Text {
                                        text: del.modelData.isUrl ? "URL" : "FILE"
                                        color: del.modelData.isUrl ? Theme.accent : Theme.fg
                                        opacity: del.modelData.isUrl ? 1 : 0.45
                                        font.family: Theme.monoFont
                                        font.pixelSize: 9
                                        font.bold: del.modelData.isUrl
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
                            items: ["↵ Open", "|", "Esc Close", "|", "Alt+key filter", "|", "Ctrl+R Refresh"]
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "mpvHistory"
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
        name: "mpvHistoryToggle"
        description: "Toggle mpv history"
        onPressed: root.toggle()
    }
}
