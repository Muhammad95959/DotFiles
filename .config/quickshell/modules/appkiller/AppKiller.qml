pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: killerRoot
    property bool visible: false
    function toggle() {
        visible = !visible;
    }
    function open() {
        visible = true;
    }
    function close() {
        visible = false;
    }

    property string query: ""
    property int selectedIndex: 0
    property var allApps: []
    readonly property int rowsVisible: 8
    readonly property real aspect: 4 / 3
    readonly property int _rowH: 36
    readonly property int _rowGap: 6
    readonly property int _pad: 12
    readonly property int _colGap: 12
    readonly property int _pidW: 80
    readonly property int _memW: 60
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap
    // Fixed width basis, so the panel never derives its width from live layout height.
    readonly property int panelH: 32 + 42 + 28 + 14 + 4 * 12 + 32 + listH

    readonly property var filteredApps: allApps.filter(a => Nav.matches(query, a.pid + " " + a.mem + " " + a.comm))

    onQueryChanged: selectedIndex = 0
    onVisibleChanged: {
        if (!visible)
            return;
        query = "";
        selectedIndex = 0;
        refresh();
    }

    function refresh() {
        if (!psProc.running)
            psProc.running = true;
    }

    function _appAt(idx) {
        const list = filteredApps;
        return idx >= 0 && idx < list.length ? list[idx] : null;
    }
    function killAt(idx, all) {
        const a = _appAt(idx);
        if (!a || killProc.running)
            return;
        killProc.command = all ? ["killall", "--", a.comm] : ["kill", a.pid];
        killProc.running = true;
        close();
    }

    Process {
        id: psProc
        // LC_ALL=C keeps %MEM on a dot separator; no row cap so search reaches
        // every process, not just the top 200 by memory.
        command: ["env", "LC_ALL=C", "ps", "-eo", "pid,%mem,comm", "--sort=-%mem", "--no-headers"]
        stdout: StdioCollector {
            id: psOut
            waitForEnd: true
            onStreamFinished: {
                const prev = (killerRoot.filteredApps[killerRoot.selectedIndex] || {}).pid;
                let out = [];
                const lines = String(psOut.text || "").split("\n");
                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].trim().split(/\s+/);
                    if (parts.length < 3)
                        continue;
                    out.push({
                        pid: parts[0],
                        mem: parts[1],
                        comm: parts.slice(2).join(" ")
                    });
                }
                killerRoot.allApps = out;
                // Keep the highlighted process across a refresh when it still exists.
                // Index into filteredApps, not `out`, since a query may be active.
                const idx = killerRoot.filteredApps.findIndex(a => a.pid === prev);
                killerRoot.selectedIndex = idx >= 0 ? idx : 0;
            }
        }
    }

    // Surface kill failures instead of closing as if they worked.
    Process {
        id: killProc
        stderr: StdioCollector {
            id: killErr
            waitForEnd: true
        }
        onExited: (code, status) => {
            if (code === 0)
                return;
            const msg = String(killErr.text || "").trim();
            Quickshell.execDetached(["notify-send", "-u", "critical", "App Killer", msg || "kill failed"]);
        }
    }

    LazyLoader {
        active: killerRoot.visible

        Variants {
            model: Quickshell.screens

            Modal {
                required property var modelData
                screen: modelData
                visible: killerRoot.visible
                namespace: "quickshell-appkiller"
                onDismissed: killerRoot.close()

                Rectangle {
                    id: container
                    height: mainCol.implicitHeight + 32
                    width: Math.round(killerRoot.panelH * killerRoot.aspect)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    LayoutMirroring.enabled: false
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
                            icon: "󰽉"
                            title: "Kill Application"
                            subtitle: killerRoot.filteredApps.length + " processes • sorted by %MEM"
                            showRefresh: true
                            onRefresh: killerRoot.refresh()
                            onClose: killerRoot.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search pid / name..."
                            onEdited: text => killerRoot.query = text
                            onKeyPressed: event => {
                                if (event.key === Qt.Key_Escape) {
                                    killerRoot.close();
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    killerRoot.killAt(killerRoot.selectedIndex, event.modifiers & Qt.ControlModifier);
                                    event.accepted = true;
                                    return;
                                }
                                const ni = Nav.keyIndex(event, killerRoot.filteredApps.length, killerRoot.selectedIndex, 1, killerRoot.rowsVisible);
                                if (ni >= 0) {
                                    killerRoot.selectedIndex = ni;
                                    event.accepted = true;
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            radius: Theme.radiusSm
                            color: Theme.surface
                            border.color: Theme.border
                            border.width: 1
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: killerRoot._pad
                                anchors.rightMargin: killerRoot._pad
                                spacing: killerRoot._colGap
                                Text {
                                    text: "PID"
                                    color: Theme.fg
                                    opacity: 0.7
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                    font.bold: true
                                    Layout.preferredWidth: killerRoot._pidW
                                }
                                Text {
                                    text: "%MEM"
                                    color: Theme.fg
                                    opacity: 0.7
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                    font.bold: true
                                    Layout.preferredWidth: killerRoot._memW
                                }
                                Text {
                                    text: "COMMAND"
                                    color: Theme.fg
                                    opacity: 0.7
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                    font.bold: true
                                    Layout.fillWidth: true
                                }
                            }
                        }

                        ListView {
                            id: listView
                            Layout.fillWidth: true
                            Layout.preferredHeight: killerRoot.listH
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: killerRoot.filteredApps
                            spacing: killerRoot._rowGap
                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: listView.width
                                height: killerRoot._rowH
                                radius: Theme.radiusSm
                                color: killerRoot.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: killerRoot.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: killerRoot._pad
                                    anchors.rightMargin: killerRoot._pad
                                    spacing: killerRoot._colGap
                                    Text {
                                        text: del.modelData.pid
                                        color: Theme.fg
                                        opacity: killerRoot.selectedIndex === del.index ? 1 : 0.8
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        font.bold: killerRoot.selectedIndex === del.index
                                        Layout.preferredWidth: killerRoot._pidW
                                    }
                                    Text {
                                        text: del.modelData.mem + "%"
                                        color: {
                                            const m = parseFloat(del.modelData.mem);
                                            if (m > 10)
                                                return Theme.urgent;
                                            return Theme.fg;
                                        }
                                        opacity: 0.9
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        Layout.preferredWidth: killerRoot._memW
                                    }
                                    Text {
                                        text: del.modelData.comm
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        horizontalAlignment: Text.AlignLeft
                                        LayoutMirroring.enabled: false
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                    onClicked: mouse => {
                                        if (mouse.button === Qt.RightButton)
                                            killerRoot.killAt(del.index, true);
                                        else if (mouse.button === Qt.MiddleButton)
                                            killerRoot.killAt(del.index, false);
                                        else if (killerRoot.selectedIndex === del.index)
                                            killerRoot.killAt(del.index, false);
                                        else
                                            killerRoot.selectedIndex = del.index;
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: killerRoot.filteredApps.length === 0
                                text: "No processes"
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            items: ["Enter: kill", "|", "Ctrl+Enter/RMB: killall", "|", "Esc: close"]
                        }
                    }

                    Component.onCompleted: if (killerRoot.visible)
                        searchField.forceActiveFocus()
                    Connections {
                        target: killerRoot
                        function onVisibleChanged() {
                            if (!killerRoot.visible)
                                return;
                            searchField.text = "";
                            searchField.forceActiveFocus();
                        }
                        function onSelectedIndexChanged() {
                            Nav.snap(listView, killerRoot.selectedIndex, 1, killerRoot.rowsVisible);
                        }
                        function onAllAppsChanged() {
                            Nav.snap(listView, killerRoot.selectedIndex, 1, killerRoot.rowsVisible);
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "appkiller"
        function toggle() {
            killerRoot.toggle();
        }
        function open() {
            killerRoot.open();
        }
        function close() {
            killerRoot.close();
        }
    }

    GlobalShortcut {
        name: "appkillerToggle"
        description: "Toggle app killer"
        onPressed: killerRoot.toggle()
    }
}
