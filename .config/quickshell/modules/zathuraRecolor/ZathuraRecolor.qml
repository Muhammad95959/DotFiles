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

    readonly property int rowsVisible: 7
    readonly property int rowHeight: 36
    readonly property int rowGap: 6
    // Full rows only, so PageUp/PageDown move exactly the visible page.
    readonly property int listHeight: Math.min(rowsVisible, Math.max(1, filtered.length)) * (rowHeight + rowGap)
    readonly property string configDir: Quickshell.env("HOME") + "/.config/zathura"
    readonly property var filtered: allEntries.filter(e => Nav.matches(query, e.name))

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
        // The name travels as a positional argument, never spliced into shell code.
        Quickshell.execDetached(["sh", "-c", 'cp -- "$1" "$2" && wtype -s 60 -d 25 ":source" -k return -k escape -s 40 -M ctrl r 2>/dev/null || true', "sh", configDir + "/colors/" + list[idx].name + ".conf", configDir + "/colors.conf"]);
        close();
    }

    onQueryChanged: selectedIndex = 0
    onVisibleChanged: {
        if (!visible)
            return;
        query = "";
        selectedIndex = 0;
        refresh();
    }

    Process {
        id: proc
        command: ["sh", "-c", "d=\"$1\"; for f in \"$d\"/colors/*.conf; do [ -f \"$f\" ] || continue; n=${f##*/}; n=${n%.conf}; c=$(grep -m1 -E \"set recolor-lightcolor\" \"$f\" | grep -oE \"#[0-9a-fA-F]{6}\" | head -n1); [ -z \"$c\" ] && c=$(grep -m1 -E \"set default-bg\" \"$f\" | grep -oE \"#[0-9a-fA-F]{6}\" | head -n1); [ -z \"$c\" ] && c=$(grep -m1 -oE \"#[0-9a-fA-F]{6}\" \"$f\" | head -n1); printf \"%s:%s\\n\" \"$n\" \"$c\"; done", "sh", configDir]
        stdout: StdioCollector {
            id: stdoutCollector
            waitForEnd: true
            onStreamFinished: {
                const entries = [];
                for (const line of String(stdoutCollector.text || "").split("\n")) {
                    // Color is the last field, so a theme name may itself contain colons.
                    const sep = line.lastIndexOf(":");
                    if (sep <= 0)
                        continue;
                    const name = line.slice(0, sep).trim();
                    if (!name)
                        continue;
                    entries.push({
                        name,
                        color: line.slice(sep + 1).trim() || Theme.accent
                    });
                }
                root.allEntries = entries;
                if (root.selectedIndex >= root.filtered.length)
                    root.selectedIndex = 0;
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
                namespace: "quickshell-zathura-recolor"
                onDismissed: root.close()

                Rectangle {
                    width: Math.min(360, parent.width - 32)
                    height: Math.min(col.implicitHeight + 32, parent.height - 32)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    LayoutMirroring.enabled: false

                    MouseArea {
                        anchors.fill: parent
                    }

                    ColumnLayout {
                        id: col
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: "\uf1c1"
                            title: "Zathura Theme"
                            subtitle: root.filtered.length + " themes • " + root.allEntries.length + " total"
                            showRefresh: true
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search theme…"
                            onEdited: text => root.query = text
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
                            Layout.preferredHeight: root.listHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root.rowGap
                            model: root.filtered
                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: listView.width
                                height: root.rowHeight
                                radius: Theme.radiusSm
                                color: root.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: root.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Rectangle {
                                        width: 18
                                        height: 18
                                        radius: 9
                                        color: del.modelData.color
                                        border.color: Qt.alpha(Theme.fg, 0.25)
                                        border.width: 1
                                    }
                                    Text {
                                        text: del.modelData.name
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        font.bold: root.selectedIndex === del.index
                                        horizontalAlignment: Text.AlignLeft
                                        LayoutMirroring.enabled: false
                                    }
                                    Text {
                                        text: del.modelData.color
                                        color: Theme.fg
                                        opacity: 0.45
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        visible: root.filtered.length < 10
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
                                text: root.allEntries.length === 0 ? "No themes" : "No matches"
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            items: ["↵ Apply", "|", "Esc Close"]
                        }
                    }

                    Connections {
                        target: root
                        function onSelectedIndexChanged() {
                            Nav.follow(listView, root.selectedIndex);
                        }
                        function onQueryChanged() {
                            Nav.follow(listView, 0);
                        }
                    }

                    Component.onCompleted: searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "zathuraRecolor"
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
        name: "zathuraRecolorToggle"
        description: "Toggle zathura recolor"
        onPressed: root.toggle()
    }
}
