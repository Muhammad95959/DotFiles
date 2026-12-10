pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Widgets

import "../common"

Scope {
    id: appGridRoot

    property bool visible: false

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        // Reset before mapping so the first frame is already the fresh state.
        hintState.reset();
        query = "";
        selectedCategory = "All";
        selectedIndex = 0;
        Apps.refresh();
        visible = true;
    }
    function close() {
        visible = false;
    }

    property string query: ""
    property string selectedCategory: "All"
    property int selectedIndex: 0

    // ── Geometry ────────────────────────────────────────────────────────
    // The panel shrinks to the focused screen and the row/column counts follow
    // from it, so the grid fits a 768p laptop as well as a 4K display.
    readonly property int cellWidth: 132
    readonly property int cellHeight: 104
    readonly property int padding: 16
    readonly property int gap: 12
    // padding * 2 + search 42 + chips 32 + handle 8 + count 16 + hints 16 + 5 gaps
    readonly property int chromeHeight: padding * 2 + 42 + 32 + 8 + 16 + 16 + 5 * gap

    readonly property var screen: Screens.focusedScreen()
    readonly property int availableWidth: screen ? Math.max(480, Screens.widthOf(screen, 968) - 64) : 968
    readonly property int availableHeight: screen ? Math.max(320, Screens.heightOf(screen, 726) - 64) : 726
    readonly property int columns: Math.max(1, Math.floor((Math.min(968, availableWidth) - padding * 2) / cellWidth))
    readonly property int visibleRows: Math.max(1, Math.floor((Math.min(726, availableHeight) - chromeHeight) / cellHeight))
    readonly property int panelWidth: padding * 2 + columns * cellWidth
    readonly property int panelHeight: chromeHeight + visibleRows * cellHeight

    // freedesktop main categories + All (hint = Alt+letter)
    readonly property var categories: [
        {
            key: "All",
            label: "All",
            hint: "A"
        },
        {
            key: "Development",
            label: "Dev",
            hint: "D"
        },
        {
            key: "Office",
            label: "Office",
            hint: "O"
        },
        {
            key: "Graphics",
            label: "Graphics",
            hint: "G"
        },
        {
            key: "Network",
            label: "Internet",
            hint: "I"
        },
        {
            key: "AudioVideo",
            label: "Multimedia",
            hint: "M"
        },
        {
            key: "Game",
            label: "Games",
            hint: "E"
        },
        {
            key: "System",
            label: "System",
            hint: "S"
        },
        {
            key: "Utility",
            label: "Utility",
            hint: "U"
        },
        {
            key: "Settings",
            label: "Settings",
            hint: "T"
        }
    ]

    // Category keys whose desktop files use a different name in `Categories=`.
    readonly property var categoryAliases: ({
            network: ["network", "internet"],
            audiovideo: ["audiovideo", "audio", "video"]
        })

    function categoryLabel(key) {
        for (let i = 0; i < categories.length; i++)
            if (categories[i].key === key)
                return categories[i].label;
        return key;
    }

    // Lowercase category tokens the grid accepts, or null for "no filter".
    readonly property var categoryTokens: {
        if (selectedCategory === "All")
            return null;
        const key = selectedCategory.toLowerCase();
        return categoryAliases[key] || [key];
    }

    readonly property var filteredApps: Apps.search(Apps.toksOf(query), categoryTokens)

    readonly property string countLabel: {
        const n = filteredApps.length;
        return n + (n === 1 ? " app" : " apps") + (selectedCategory === "All" ? "" : " · " + categoryLabel(selectedCategory));
    }

    // Selection is per result set: any change to the filter starts at the top.
    onFilteredAppsChanged: selectedIndex = 0

    function handleKey(event) {
        hintState.press(event);
        if (event.modifiers & Qt.AltModifier) {
            const hit = hintState.find(event, categories);
            if (hit) {
                selectedCategory = hit.key;
                event.accepted = true;
                return;
            }
        }
        if (event.key === Qt.Key_Escape) {
            close();
            event.accepted = true;
            return;
        }
        const next = Nav.keyIndex(event, filteredApps.length, selectedIndex, columns, visibleRows);
        if (next >= 0) {
            selectedIndex = next;
            event.accepted = true;
        }
    }

    function launchAt(idx) {
        const list = filteredApps;
        if (idx < 0 || idx >= list.length)
            return;
        Apps.launch(list[idx].entry);
        close();
    }

    Hints {
        id: hintState
    }

    LazyLoader {
        active: appGridRoot.visible

        Variants {
            model: Quickshell.screens

            Modal {
                required property var modelData
                screen: modelData
                visible: appGridRoot.visible
                namespace: "quickshell-appgrid"
                onDismissed: appGridRoot.close()

                Rectangle {
                    id: container
                    width: appGridRoot.panelWidth
                    height: appGridRoot.panelHeight
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    focus: true
                    // The search field takes focus, but keys still land here when it does
                    // not, so both paths share one handler.
                    Keys.onPressed: event => appGridRoot.handleKey(event)
                    Keys.onReleased: event => hintState.release(event)
                    // Swallow clicks inside the panel; only the dimmed area dismisses.
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: appGridRoot.padding
                        spacing: appGridRoot.gap

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search apps..."
                            onEdited: text => appGridRoot.query = text
                            onCleared: appGridRoot.query = ""
                            onAccepted: appGridRoot.launchAt(appGridRoot.selectedIndex)
                            onKeyPressed: event => appGridRoot.handleKey(event)
                            onKeyReleased: event => hintState.release(event)
                        }

                        Flickable {
                            id: catFlick
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            contentWidth: chipsRow.width
                            contentHeight: 32
                            clip: true
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds

                            // Chips is already a RowLayout: centre it while it fits and let it
                            // scroll once the categories outgrow the panel.
                            Chips {
                                id: chipsRow
                                y: (catFlick.height - height) / 2
                                x: Math.max(0, (catFlick.width - width) / 2)
                                items: appGridRoot.categories
                                current: appGridRoot.selectedCategory
                                hints: hintState
                                onPicked: key => appGridRoot.selectedCategory = key
                            }
                        }

                        ScrollHandle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 8
                            target: grid
                        }

                        Text {
                            text: appGridRoot.countLabel
                            Layout.preferredHeight: 16
                            Layout.alignment: Qt.AlignHCenter
                            color: Theme.fg
                            opacity: 0.55
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: appGridRoot.visibleRows * appGridRoot.cellHeight
                            clip: true

                            GridView {
                                id: grid
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(parent.width, appGridRoot.columns * appGridRoot.cellWidth)
                                clip: true
                                cellWidth: appGridRoot.cellWidth
                                cellHeight: appGridRoot.cellHeight
                                model: appGridRoot.filteredApps
                                currentIndex: appGridRoot.selectedIndex
                                onCurrentIndexChanged: {
                                    appGridRoot.selectedIndex = currentIndex;
                                    Nav.snap(grid, currentIndex, appGridRoot.columns, appGridRoot.visibleRows);
                                }
                                // A new result set starts at the top, whatever the old scroll was.
                                onModelChanged: contentY = 0
                                boundsBehavior: Flickable.StopAtBounds
                                flickDeceleration: 6000
                                maximumFlickVelocity: 4800

                                FastWheel {
                                    view: grid
                                }

                                delegate: Rectangle {
                                    id: del
                                    required property var modelData
                                    required property int index
                                    readonly property bool selected: appGridRoot.selectedIndex === del.index
                                    // The trailing gap is dropped on the last cell of a row so the
                                    // grid stays centred instead of drifting left.
                                    readonly property bool lastInRow: (del.index + 1) % appGridRoot.columns === 0 || del.index === appGridRoot.filteredApps.length - 1
                                    width: grid.cellWidth - (del.lastInRow ? 0 : 8)
                                    height: grid.cellHeight - 8
                                    radius: Theme.radiusMd
                                    color: del.selected ? Theme.surfaceHover : "transparent"
                                    border.color: del.selected ? Qt.alpha(Theme.fg, 0.33) : "transparent"
                                    border.width: del.selected ? 1 : 0

                                    ColumnLayout {
                                        anchors.centerIn: parent
                                        spacing: 6
                                        width: parent.width - 12

                                        IconImage {
                                            Layout.alignment: Qt.AlignHCenter
                                            implicitSize: 34
                                            source: Quickshell.iconPath(del.modelData.entry.icon, true)
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignHCenter
                                            text: del.modelData.name
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 11
                                            font.bold: del.selected
                                            elide: Text.ElideRight
                                            maximumLineCount: 2
                                            wrapMode: Text.WordWrap
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (del.selected)
                                                appGridRoot.launchAt(del.index);
                                            else
                                                appGridRoot.selectedIndex = del.index;
                                        }
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: appGridRoot.filteredApps.length === 0
                                    text: "No results"
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                }
                            }
                        }

                        KeyHints {
                            Layout.preferredHeight: 16
                            items: ["↵ Launch", "|", "Esc Close"]
                        }
                    }

                    // The loader rebuilds this tree on every open, so completing here is
                    // the only focus hook needed.
                    Component.onCompleted: if (appGridRoot.visible)
                        searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "appgrid"
        function toggle() {
            appGridRoot.toggle();
        }
        function open() {
            appGridRoot.open();
        }
        function close() {
            appGridRoot.close();
        }
    }

    GlobalShortcut {
        name: "appgridToggle"
        description: "Toggle app grid"
        onPressed: appGridRoot.toggle()
    }
}
