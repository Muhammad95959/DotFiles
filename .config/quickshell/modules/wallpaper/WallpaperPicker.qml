pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell

import "."
import "../common"

// One picker for both wallpaper kinds. `mode` only changes the collection,
// the delegate layout and the action; search, selection, keyboard handling and
// chrome are shared.
Scope {
    id: root

    property string mode: "static"
    readonly property bool liveMode: mode === "live"

    property bool visible: false
    property string query: ""
    property string selectedCategory: "All"
    property int selectedIndex: 0
    // The panel is built on first open and then kept alive, so reopening never
    // rebuilds the grid and cannot flash page 0 before jumping.
    property bool _built: false
    // True while the picker is resolving the active wallpaper itself, so the grid
    // does not treat that as keyboard navigation and page around.
    property bool _syncing: false
    // The library was not ready when the picker opened; sync once it is.
    property bool _pendingSync: false

    // Tuning knobs. Both panels are sized from their rows; the live width
    // additionally follows an aspect ratio.
    property int staticColumnWidth: 308
    property int staticRowHeight: 176
    property int staticRowsVisible: 3

    property int liveRowHeight: 64
    property int liveRowsVisible: 8
    property real liveAspectRatio: 3 / 4

    readonly property int columns: liveMode ? 1 : 4
    readonly property int rowsVisible: liveMode ? liveRowsVisible : staticRowsVisible
    readonly property int cellHeight: liveMode ? liveRowHeight : staticRowHeight
    // Thumbnails keep a 16:9 box inside the row.
    readonly property int liveThumbHeight: Math.max(16, liveRowHeight - 10)
    readonly property int liveThumbWidth: Math.round(liveThumbHeight * 16 / 9)

    readonly property var collection: liveMode ? WallpaperLibrary.videos : WallpaperLibrary.images
    readonly property string activePath: liveMode ? WallpaperState.livePath : (WallpaperState.persistedPath !== "" ? WallpaperState.persistedPath : WallpaperState.staticPath)

    // Re-evaluated when a cached frame or thumbnail appears.
    readonly property int framesRevision: WallpaperFrames.revision + (WallpaperFrames.indexed ? 1 : 0)
    readonly property int thumbsRevision: WallpaperThumbs.revision

    // Categories carry their own Alt accelerator: the first character of the
    // label that no earlier category claimed, skipping separators. Computing it
    // here keeps the chips dumb and makes Alt+letter unique across the row.
    readonly property var categories: {
        const base = [
            {
                key: "All",
                label: "All"
            },
            {
                key: "Root",
                label: "Root"
            },
            {
                key: "Arch",
                label: "Arch"
            },
            {
                key: "Arabic_Calligraphy",
                label: "Arabic"
            },
            {
                key: "Catppuccin",
                label: "Catppuccin"
            }
        ];
        const used = {};
        const out = [];
        for (let i = 0; i < base.length; i++) {
            const label = base[i].label || "";
            let at = -1;
            for (let j = 0; j < label.length; j++) {
                const c = label[j].toLowerCase();
                if (c === " " || c === "_" || c === "-" || c === "/")
                    continue;
                if (!/[a-z0-9]/.test(c))
                    continue;
                if (!used[c]) {
                    at = j;
                    used[c] = true;
                    break;
                }
            }
            out.push({
                key: base[i].key,
                label: base[i].label,
                at: at,
                hint: at >= 0 ? label[at] : ""
            });
        }
        return out;
    }

    Hints {
        id: hints
    }
    property alias altHeld: hints.held

    function handleAltCategory(event) {
        const cat = hints.find(event, categories);
        if (!cat)
            return false;
        selectedCategory = cat.key;
        return true;
    }

    readonly property var filtered: {
        const q = query.toLowerCase().trim();
        const toks = q === "" ? [] : q.split(/\s+/);
        const out = [];
        for (let i = 0; i < collection.length; i++) {
            const p = collection[i];
            if (!liveMode && selectedCategory !== "All" && WallpaperLibrary.categoryOf(p) !== selectedCategory)
                continue;
            if (toks.length > 0) {
                const hay = (WallpaperLibrary.fileName(p) + " " + p).toLowerCase();
                let ok = true;
                for (let t = 0; t < toks.length; t++)
                    if (!hay.includes(toks[t])) {
                        ok = false;
                        break;
                    }
                if (!ok)
                    continue;
            }
            out.push(p);
        }
        return out;
    }

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        hints.reset();
        query = "";
        selectedCategory = "All";
        selectedIndex = 0;
        // Resolve the cursor and build the panel before it is mapped; the grid is
        // therefore already on the right page for its first painted frame.
        _syncSelection();
        _built = true;
        visible = true;
        WallpaperLibrary.reload();
        _warmThumbs();
    }

    function close() {
        visible = false;
        hints.reset();
        query = "";
        selectedCategory = "All";
        selectedIndex = 0;
    }

    function _syncSelection() {
        const list = filtered;
        if (list.length === 0) {
            selectedIndex = 0;
            _pendingSync = true;
            return;
        }
        const idx = activePath ? list.indexOf(activePath) : -1;
        if (idx >= 0) {
            _syncing = true;
            selectedIndex = idx;
            _syncing = false;
            _pendingSync = false;
            return;
        }
        _pendingSync = false;
        _clampSelection();
    }

    // Keep the cursor inside the list after it shrank or was replaced, without
    // hunting for the active wallpaper again (that would scroll the picker).
    function _clampSelection() {
        const list = filtered;
        if (list.length === 0) {
            selectedIndex = 0;
            return;
        }
        if (selectedIndex >= list.length)
            selectedIndex = list.length - 1;
        else if (selectedIndex < 0)
            selectedIndex = 0;
    }

    // Queue the cards around the selection first, then the rest of the library.
    function _warmThumbs() {
        if (liveMode || !visible)
            return;
        const list = filtered;
        if (list.length > 0) {
            const start = Math.max(0, Math.floor(selectedIndex / columns) * columns - columns);
            const end = Math.min(list.length, start + columns * (rowsVisible + 2));
            for (let i = start; i < end; i++)
                WallpaperThumbs.ensure(list[i], true);
        }
        WallpaperThumbs.warmUp();
    }

    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        if (liveMode)
            WallpaperState.setLiveFile(list[idx], true, true);
        else
            WallpaperState.setStatic(list[idx], true, true);
        close();
    }

    function setPath(path) {
        if (!path)
            return;
        if (liveMode)
            WallpaperState.setLiveFile(path, true, true);
        else
            WallpaperState.setStatic(path, true, true);
        close();
    }

    function previewPath(path) {
        if (!path)
            return;
        if (liveMode)
            WallpaperState.setLiveFile(path, true, false);
        else
            WallpaperState.setStatic(path, true, false);
        close();
    }

    function move(delta) {
        selectedIndex = Nav.wrap(filtered.length, selectedIndex, delta);
    }

    // Left/right stay on the current row; the live list is one column wide, so
    // there they do nothing.
    function moveInRow(delta) {
        selectedIndex = Nav.row(filtered.length, selectedIndex, columns, delta);
    }

    function moveInColumn(delta) {
        selectedIndex = Nav.column(filtered.length, selectedIndex, columns, delta);
    }

    // Reported by the inner GridView (outer functions cannot see its ids).
    property real _gridHeight: 0

    function pageRows() {
        if (_gridHeight > 0 && cellHeight > 0)
            return Math.max(1, Math.floor(_gridHeight / cellHeight));
        return rowsVisible;
    }

    function pageMove(dir) {
        selectedIndex = Nav.page(filtered.length, selectedIndex, columns, pageRows(), dir);
    }

    function goHome() {
        selectedIndex = Nav.first(filtered.length);
    }
    function goEnd() {
        selectedIndex = Nav.last(filtered.length);
    }

    onQueryChanged: selectedIndex = 0
    onSelectedCategoryChanged: selectedIndex = 0

    onSelectedIndexChanged: _warmThumbs()

    Connections {
        target: WallpaperLibrary
        function onRevisionChanged() {
            if (!root.visible)
                return;
            // A rescan must not move the view: only finish the pending initial sync
            // or clamp a now-out-of-range cursor.
            if (root._pendingSync)
                root._syncSelection();
            else
                root._clampSelection();
            root._warmThumbs();
        }
    }

    LazyLoader {
        active: root._built

        Variants {
            model: Quickshell.screens

            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: root.liveMode ? "quickshell-livewall" : "quickshell-wallpaper"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    // Both panels are exactly tall enough for their rows; the width is
                    // the static grid's four columns, or the live aspect ratio.
                    readonly property int frame: 32   // 16px on each side of the layout
                    width: root.liveMode ? Math.min(Math.round(height * root.liveAspectRatio), parent.width - 40) : Math.min(root.columns * root.staticColumnWidth + frame, parent.width - 40)
                    height: Math.min(content.implicitHeight + frame, parent.height - 40)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    focus: true

                    Keys.onPressed: event => {
                        hints.press(event);
                        if ((event.modifiers & Qt.AltModifier) && root.handleAltCategory(event)) {
                            event.accepted = true;
                            return;
                        }
                        const inSearch = searchField.input.activeFocus;
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Slash && !inSearch && !(event.modifiers & Qt.AltModifier)) {
                            searchField.forceActiveFocus();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_R && !inSearch && !(event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                            WallpaperLibrary.reload();
                            event.accepted = true;
                        }
                    }
                    Keys.onReleased: event => hints.release(event)

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }

                    ColumnLayout {
                        id: content
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: root.liveMode ? "\uf03d" : "\uf03e"
                            title: root.liveMode ? "Live Wallpaper" : "Wallpaper"
                            subtitle: root.filtered.length + (root.liveMode ? " videos" : " wallpapers") + (!root.liveMode && root.selectedCategory !== "All" ? " · " + root.selectedCategory : "")
                            showRefresh: true
                            trailingVisible: root.liveMode
                            onRefresh: WallpaperLibrary.reload()
                            onClose: root.close()

                            Rectangle {
                                visible: root.liveMode
                                implicitWidth: 90
                                implicitHeight: 28
                                radius: 14
                                color: WallpaperState.isLiveActive ? Theme.accent : Theme.surface
                                border.color: WallpaperState.isLiveActive ? Theme.accent : Theme.border
                                border.width: 1
                                RowLayout {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Rectangle {
                                        width: 10
                                        height: 10
                                        radius: 5
                                        color: WallpaperState.isLiveActive ? Theme.bg : Qt.alpha(Theme.fg, 0.3)
                                    }
                                    Text {
                                        text: WallpaperState.isLiveActive ? "Live" : "Static"
                                        color: WallpaperState.isLiveActive ? Theme.bg : Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 11
                                        font.bold: true
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.toggleModeRequested()
                                }
                            }
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: root.liveMode ? "Search live…" : "Search wallpapers…"
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.activateAt(root.selectedIndex)
                            onKeyPressed: event => {
                                hints.press(event);
                                if ((event.modifiers & Qt.AltModifier) && root.handleAltCategory(event)) {
                                    event.accepted = true;
                                    return;
                                }
                                const inSearch = searchField.input.activeFocus;
                                if (event.key === Qt.Key_Escape) {
                                    root.close();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Slash && !inSearch && !(event.modifiers & Qt.AltModifier)) {
                                    searchField.forceActiveFocus();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_R && !inSearch && !(event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                                    WallpaperLibrary.reload();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Backtab) {
                                    root.move(-1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Tab) {
                                    if (event.modifiers & Qt.ShiftModifier)
                                        root.move(-1);
                                    else
                                        root.move(1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Down) {
                                    root.moveInColumn(1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Up) {
                                    root.moveInColumn(-1);
                                    event.accepted = true;
                                } else if (!root.liveMode && event.key === Qt.Key_Right) {
                                    root.moveInRow(1);
                                    event.accepted = true;
                                } else if (!root.liveMode && event.key === Qt.Key_Left) {
                                    root.moveInRow(-1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Home) {
                                    root.goHome();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_End) {
                                    root.goEnd();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_PageUp) {
                                    root.pageMove(-1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_PageDown) {
                                    root.pageMove(1);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    root.activateAt(root.selectedIndex);
                                    event.accepted = true;
                                }
                            }
                            onKeyReleased: event => hints.release(event)
                            Connections {
                                target: root
                                function onQueryChanged() {
                                    if (searchField.text !== root.query)
                                        searchField.text = root.query;
                                }
                            }
                        }

                        Flickable {
                            id: catFlick
                            visible: !root.liveMode
                            Layout.fillWidth: true
                            height: visible ? 32 : 0
                            contentWidth: catRow.width
                            contentHeight: 32
                            clip: true
                            LayoutMirroring.enabled: false
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds

                            RowLayout {
                                id: catRow
                                height: 32
                                spacing: 8
                                x: Math.max(0, (catFlick.width - width) / 2)
                                Chips {
                                    height: 32
                                    items: root.categories
                                    current: root.selectedCategory
                                    hints: hints
                                    onPicked: key => root.selectedCategory = key
                                }
                            }
                        }

                        ScrollHandle {
                            Layout.fillWidth: true
                            implicitHeight: 6
                            target: grid
                            minThumb: 32
                        }

                        Item {
                            id: gridHost
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.preferredHeight: root.rowsVisible * root.cellHeight
                            clip: true

                            GridView {
                                id: grid
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: root.liveMode ? parent.width : Math.min(parent.width, root.columns * root.staticColumnWidth)
                                clip: true
                                cellWidth: root.liveMode ? width : root.staticColumnWidth
                                cellHeight: root.cellHeight
                                cacheBuffer: root.cellHeight * 2
                                model: root.filtered
                                currentIndex: root.selectedIndex
                                highlightMoveDuration: 80

                                // The grid moves in whole pages: the view snaps to the page
                                // that holds the cursor instead of scrolling a row at a time.
                                // First paint has to be on the right page: the panel is rebuilt
                                // on every open, and waiting for the index would show page 0
                                // for a frame.
                                function positionNow() {
                                    const rows = root.pageRows();
                                    if (rows <= 0 || root.columns <= 0)
                                        return;
                                    Nav.snap(grid, Math.max(0, currentIndex), root.columns, rows);
                                }
                                Component.onCompleted: positionNow()
                                onCountChanged: positionNow()
                                onCurrentIndexChanged: {
                                    root.selectedIndex = currentIndex;
                                    if (root._syncing) {
                                        if (root.visible)
                                            positionNow();
                                        return;
                                    }
                                    root._pendingSync = false;
                                    if (root.visible)
                                        Nav.snap(grid, currentIndex, root.columns, root.pageRows());
                                }
                                // The panel is mapped once the cursor is on the right page, so
                                // the first visible frame is already the correct one.
                                Connections {
                                    target: root
                                    function onVisibleChanged() {
                                        if (root.visible)
                                            grid.positionNow();
                                    }
                                }
                                onHeightChanged: {
                                    root._gridHeight = height;
                                    positionNow();
                                }

                                FastWheel {
                                    view: grid
                                    rowsPerNotch: root.rowsVisible
                                }

                                delegate: Rectangle {
                                    id: del
                                    required property var modelData
                                    required property int index
                                    readonly property bool isActive: modelData === root.activePath
                                    readonly property bool isSelected: root.selectedIndex === index
                                    readonly property string thumb: {
                                        if (root.liveMode) {
                                            root.framesRevision;
                                            return WallpaperFrames.thumbFor(modelData);
                                        }
                                        root.thumbsRevision;
                                        const cached = WallpaperThumbs.thumbFor(modelData);
                                        return WallpaperState.fileUrl(cached !== "" ? cached : modelData);
                                    }
                                    readonly property bool rightEdge: {
                                        const row = Math.floor(index / root.columns);
                                        const end = Math.min(row * root.columns + root.columns, root.filtered.length) - 1;
                                        return index === end;
                                    }

                                    width: grid.cellWidth - (rightEdge ? 0 : 8)
                                    height: grid.cellHeight - (root.liveMode ? 8 : 8)
                                    radius: root.liveMode ? Theme.radiusSm : Theme.radiusMd
                                    color: isSelected ? Theme.surfaceHover : Theme.surface
                                    border.color: isSelected ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                    border.width: 1
                                    clip: true

                                    // Live: wide row with a thumbnail.
                                    RowLayout {
                                        visible: root.liveMode
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 12
                                        spacing: 10

                                        Rectangle {
                                            Layout.preferredWidth: root.liveThumbWidth
                                            Layout.preferredHeight: root.liveThumbHeight
                                            radius: 6
                                            color: Qt.alpha(Theme.fg, 0.06)
                                            border.color: Theme.border
                                            border.width: 1
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                source: del.thumb
                                                asynchronous: true
                                                cache: true
                                                mipmap: true
                                                fillMode: Image.PreserveAspectCrop
                                                visible: del.thumb !== ""
                                            }
                                            Text {
                                                anchors.centerIn: parent
                                                visible: del.thumb === ""
                                                text: "\uf03d"
                                                color: Theme.fg
                                                opacity: 0.4
                                                font.family: Theme.nerdFont
                                                font.pixelSize: 16
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Text {
                                                Layout.fillWidth: true
                                                text: WallpaperLibrary.fileName(del.modelData)
                                                color: Theme.fg
                                                font.family: Theme.monoFont
                                                font.pixelSize: 12
                                                elide: Text.ElideMiddle
                                                font.bold: del.isSelected || del.isActive
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: WallpaperLibrary.categoryOf(del.modelData)
                                                color: Theme.fg
                                                opacity: 0.4
                                                font.family: Theme.monoFont
                                                font.pixelSize: 10
                                            }
                                        }

                                        Text {
                                            visible: del.isActive
                                            text: "active"
                                            color: Theme.accent
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            font.bold: true
                                        }
                                    }

                                    // Static: card with a thumbnail and a name bar.
                                    Item {
                                        visible: !root.liveMode
                                        anchors.fill: parent

                                        Image {
                                            anchors.fill: parent
                                            anchors.margins: 4
                                            source: del.thumb
                                            asynchronous: true
                                            cache: true
                                            fillMode: Image.PreserveAspectCrop
                                            smooth: true
                                            sourceSize.width: 460
                                            sourceSize.height: 280
                                        }

                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: 26
                                            radius: Theme.radiusMd
                                            topLeftRadius: 0
                                            topRightRadius: 0
                                            bottomLeftRadius: Theme.radiusMd
                                            bottomRightRadius: Theme.radiusMd
                                            color: del.isSelected ? Theme.fg : Theme.bg
                                            opacity: del.isSelected ? 0.92 : 0.78
                                            clip: true
                                            Text {
                                                anchors.centerIn: parent
                                                width: parent.width - 8
                                                text: WallpaperLibrary.fileName(del.modelData)
                                                color: del.isSelected ? Theme.bg : Theme.fg
                                                font.family: Theme.monoFont
                                                font.pixelSize: 10
                                                elide: Text.ElideMiddle
                                                horizontalAlignment: Text.AlignHCenter
                                            }
                                        }

                                        Rectangle {
                                            visible: del.isActive
                                            width: 22
                                            height: 22
                                            radius: 11
                                            color: Theme.accent
                                            border.color: Theme.bg
                                            border.width: 1
                                            anchors.top: parent.top
                                            anchors.right: parent.right
                                            anchors.topMargin: 8
                                            anchors.rightMargin: 8
                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf00c"
                                                color: Theme.bg
                                                font.family: Theme.nerdFont
                                                font.pixelSize: 11
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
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
                                    text: {
                                        if (root.query !== "")
                                            return "No match";
                                        return root.liveMode ? "No live wallpapers in ~/Backgrounds/Live" : "No wallpapers";
                                    }
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                }
                            }
                        }

                        KeyHints {
                            items: [
                                {
                                    text: "↵ " + (root.liveMode ? "Set active" : "Set wallpaper")
                                },
                                "|",
                                {
                                    text: "Esc Close"
                                }
                            ]
                        }
                    }

                    // The panel outlives a close now, so focus has to be handed back to
                    // the search field every time it is mapped again.
                    Component.onCompleted: searchField.forceActiveFocus()
                    Connections {
                        target: root
                        function onVisibleChanged() {
                            if (root.visible)
                                searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }

    function toggleModeRequested() {
        WallpaperState.toggleMode();
    }
}
