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
    // Bumped on every show() so a picker that is already open still clears its field.
    property int openTick: 0

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        show("");
    }
    function toggleTab(tab) {
        if (visible && currentTab === tab)
            close();
        else
            show(tab);
    }
    function show(tab) {
        if (!tab || !visible)
            _resetSections();
        if (tab) {
            currentTab = tab;
            setSection(tab, "All");
        }
        _reset();
        visible = true;
        openTick++;
        ensureData();
    }
    // Closing only hides: resetting the query/sections here rebuilds the
    // filtered grid while the surface is still being torn down.
    function close() {
        visible = false;
    }
    function _reset() {
        query = "";
        selectedIndex = 0;
        hintState.reset();
    }
    function _resetSections() {
        sectionEmoji = "All";
        sectionNerd = "All";
        sectionUnicode = "All";
    }

    property string currentTab: "emoji"
    property string query: ""
    property int selectedIndex: 0

    readonly property var tabs: [
        {
            key: "emoji",
            label: "Emoji",
            hint: "E",
            icon: "😀",
            iconFamily: "Noto Color Emoji",
            glyphFamily: "Noto Color Emoji",
            title: "Emoji"
        },
        {
            key: "nerd",
            label: "Nerd",
            hint: "N",
            icon: "󰀻",
            iconFamily: Theme.nerdFont,
            glyphFamily: Theme.nerdFont,
            title: "Nerd Fonts"
        },
        {
            key: "unicode",
            label: "Unicode",
            hint: "U",
            icon: "󰈚",
            iconFamily: Theme.nerdFont,
            glyphFamily: Theme.nerdFont,
            title: "Unicode"
        }
    ]
    readonly property var _tab: root.tabs.find(t => t.key === root.currentTab) || root.tabs[0]

    Hints {
        id: hintState
    }

    // Data rows are [char, name, category]; the worker adds [3] haystack and [4]
    // display name. null means "not loaded yet", so the view can tell loading
    // from empty.
    property var emojiEntries: null
    property var nerdEntries: null
    property var unicodeEntries: null
    property var _loading: ({})
    property bool _loadFailed: false

    function _entries(kind) {
        if (kind === "emoji")
            return root.emojiEntries;
        if (kind === "nerd")
            return root.nerdEntries;
        return root.unicodeEntries;
    }

    property string sectionEmoji: "All"
    property string sectionNerd: "All"
    property string sectionUnicode: "All"

    readonly property var _activeSource: _entries(currentTab)
    readonly property int activeCount: root._activeSource ? root._activeSource.length : 0

    function _keyList(src) {
        if (!src || src.length === 0)
            return [
                {
                    key: "All",
                    label: "All"
                }
            ];
        let set = {};
        for (let i = 0; i < src.length; i++)
            set[src[i][2]] = true;
        const keys = Object.keys(set).sort();
        keys.unshift("All");
        return keys.map(key => ({
                    key: key,
                    label: key
                }));
    }

    readonly property var emojiCategories: _keyList(emojiEntries)
    readonly property var nerdCategories: _keyList(nerdEntries)
    readonly property var unicodeBlocks: _keyList(unicodeEntries)

    readonly property var currentSectionList: {
        if (currentTab === "emoji")
            return emojiCategories;
        if (currentTab === "nerd")
            return nerdCategories;
        return unicodeBlocks;
    }

    function sectionOf(tab) {
        if (tab === "emoji")
            return sectionEmoji;
        if (tab === "nerd")
            return sectionNerd;
        return sectionUnicode;
    }
    function setSection(tab, key) {
        if (tab === "emoji")
            sectionEmoji = key;
        else if (tab === "nerd")
            sectionNerd = key;
        else
            sectionUnicode = key;
    }

    readonly property string _currentSectionKey: sectionOf(currentTab)

    // Results load a page at a time instead of building a 169k-entry model, and a
    // ListModel is appended to rather than reassigned: that keeps the grid's
    // currentIndex (and so the cursor) alive while more rows arrive.
    readonly property int pageSize: 360
    ListModel {
        id: results
    }
    readonly property int resultCount: results.count
    property int _scanPos: 0
    property bool _scanDone: false
    // Cells that fit on screen at once; the view keeps it up to date so the next
    // page is requested a full screenful before the loaded rows run out.
    property int visibleCells: 18

    readonly property string countLabel: root._activeSource === null ? "…" : root.resultCount + (root._scanDone ? "" : "+") + " shown"

    // Debounced so typing does not re-scan the whole dataset per keystroke.
    property string _filterQuery: ""
    onQueryChanged: {
        selectedIndex = 0;
        if (query === "") {
            queryDebounce.stop();
            if (_filterQuery !== "") {
                _filterQuery = "";
                refilter();
            }
        } else {
            queryDebounce.restart();
        }
    }
    function _flushQuery() {
        queryDebounce.stop();
        if (_filterQuery === query)
            return;
        _filterQuery = query;
        refilter();
    }
    Timer {
        id: queryDebounce
        interval: 90
        repeat: false
        onTriggered: {
            root._filterQuery = root.query;
            root.refilter();
        }
    }

    function _matches(e, toks, section) {
        if (section !== "All" && e[2] !== section)
            return false;
        const hay = e[3];
        for (let t = 0; t < toks.length; t++)
            if (!hay.includes(toks[t]))
                return false;
        return true;
    }

    function refilter() {
        results.clear();
        _scanPos = 0;
        _scanDone = false;
        selectedIndex = 0;
        loadPage();
    }

    function loadPage() {
        // Read the source through the raw property: the derived _activeSource
        // binding is stale inside the tab change handler that calls us, which would
        // page in the previous tab's rows.
        const src = _entries(root.currentTab);
        if (!src || src.length === 0 || root._scanDone)
            return;
        const toks = root._filterQuery === "" ? [] : root._filterQuery.toLowerCase().split(/\s+/);
        // Read the raw section property: the derived _currentSectionKey binding is
        // stale inside the section change handlers that call us.
        const section = sectionOf(root.currentTab);
        let added = 0;
        while (root._scanPos < src.length && added < root.pageSize) {
            const e = src[root._scanPos++];
            if (!root._matches(e, toks, section))
                continue;
            results.append({
                glyph: e[0],
                label: e[4]
            });
            added++;
        }
        root._scanDone = root._scanPos >= src.length;
    }

    // GridView clamps currentIndex to -1 on an empty model; re-seat the selection
    // when results arrive so keyboard navigation does not stay dead.
    onSelectedIndexChanged: {
        if (selectedIndex < 0) {
            selectedIndex = 0;
            return;
        }
        if (root.resultCount > 0 && !root._scanDone && root.selectedIndex >= root.resultCount - root.visibleCells)
            root.loadPage();
    }
    onCurrentTabChanged: {
        selectedIndex = 0;
        ensureData();
        refilter();
    }
    onSectionEmojiChanged: {
        selectedIndex = 0;
        refilter();
    }
    onSectionNerdChanged: {
        selectedIndex = 0;
        refilter();
    }
    onSectionUnicodeChanged: {
        selectedIndex = 0;
        refilter();
    }

    function ensureData() {
        const kind = root.currentTab;
        if (_entries(kind) !== null || _loading[kind])
            return;
        _loadFailed = false;
        _loading[kind] = true;
        if (kind === "emoji")
            emojiProc.running = true;
        else if (kind === "nerd")
            nerdProc.running = true;
        else
            unicodeProc.running = true;
    }

    // Parsing and the per-row derivations live in prepare.mjs: unicode.json is
    // ~6 MB and takes ~0.9 s to ready, which would stall the shell if done here.
    function _loadText(kind, text) {
        if (!text) {
            _loadFailed = true;
            delete _loading[kind];
            return;
        }
        glyphWorker.sendMessage({
            kind: kind,
            text: text
        });
    }

    function _loadInto(kind, rows) {
        delete _loading[kind];
        if (!rows) {
            _loadFailed = true;
            return;
        }
        if (kind === "emoji")
            root.emojiEntries = rows;
        else if (kind === "nerd")
            root.nerdEntries = rows;
        else
            root.unicodeEntries = rows;
        if (root.currentTab === kind) {
            root._loadFailed = false;
            root.refilter();
        }
    }

    function retry() {
        if (!_loadFailed)
            return;
        _loadFailed = false;
        ensureData();
    }

    function copyAt(idx, doType) {
        if (idx < 0 || idx >= results.count)
            return;
        const row = results.get(idx);
        const ch = row.glyph;
        if (!ch)
            return;
        Quickshell.execDetached(["sh", "-c", "printf %s \"$1\" | wl-copy", "sh", ch]);
        if (doType) {
            // The overlay owns the keyboard until it closes, so type after it is gone.
            Quickshell.execDetached(["sh", "-c", "sleep 0.2; printf '%s' \"$1\" | wtype -d 12 -", "sh", ch]);
        } else {
            Quickshell.execDetached(["notify-send", "-t", "1200", "--", "Copied", ch + "  " + row.label.slice(0, 40)]);
        }
        close();
    }

    WorkerScript {
        id: glyphWorker
        source: "prepare.mjs"
        onMessage: msg => root._loadInto(msg.kind, msg.error ? null : msg.rows)
    }

    // One reader per dataset: they stay loaded once fetched, and a tab switch
    // while another file is still arriving must not cancel it.
    Process {
        id: emojiProc
        command: ["cat", Quickshell.shellDir + "/modules/glyphPicker/data/emojis.json"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root._loadText("emoji", text)
        }
    }
    Process {
        id: nerdProc
        command: ["cat", Quickshell.shellDir + "/modules/glyphPicker/data/nerdfonts.json"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root._loadText("nerd", text)
        }
    }
    Process {
        id: unicodeProc
        command: ["cat", Quickshell.shellDir + "/modules/glyphPicker/data/unicode.json"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root._loadText("unicode", text)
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
                namespace: "quickshell-glyph-picker"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    // Non-grid vertical budget: header 32 + search 42 + tabs 34 + sections
                    // 32 + handle 8 + footer 24 + 6x12 spacing + 32 margins.
                    readonly property int chrome: 276
                    readonly property int cell: 154
                    readonly property int cols: parent.width > 0 ? Math.max(2, Math.min(6, Math.floor((parent.width - 32) / cell))) : 6
                    readonly property int rows: parent.height > 0 ? Math.max(1, Math.min(3, Math.floor((parent.height - 48 - chrome) / cell))) : 3
                    readonly property int cells: cols * rows
                    onCellsChanged: root.visibleCells = cells

                    width: cols * cell + 32
                    height: parent.height > 0 ? Math.min(mainCol.implicitHeight + 32, parent.height - 48) : mainCol.implicitHeight + 32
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
                        id: mainCol
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: root._tab.icon
                            iconSize: 16
                            iconFamily: root._tab.iconFamily
                            title: root._tab.title
                            subtitle: root.countLabel + " • " + root.activeCount + " in tab • " + root._currentSectionKey
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: "\uf002"
                            placeholder: "Search glyphs…"
                            onEdited: text => root.query = text
                            onKeyPressed: event => {
                                hintState.press(event);
                                const hit = (event.modifiers & Qt.AltModifier) ? hintState.find(event, root.tabs) : null;
                                if (hit) {
                                    root.currentTab = hit.key;
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key === Qt.Key_Escape) {
                                    if (searchField.text.length > 0) {
                                        searchField.text = "";
                                        root.query = "";
                                    } else
                                        root.close();
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    root._flushQuery();
                                    const doType = Boolean(event.modifiers & Qt.ShiftModifier) || Boolean(event.modifiers & Qt.AltModifier);
                                    root.copyAt(root.selectedIndex, doType);
                                    event.accepted = true;
                                    return;
                                }
                                // Only flush for real navigation keys: flushing on every keystroke
                                // would re-scan the dataset and defeat the debounce.
                                if (Nav.keyIndex(event, root.resultCount, root.selectedIndex, container.cols, container.rows) < 0)
                                    return;
                                root._flushQuery();
                                const ni = Nav.keyIndex(event, root.resultCount, root.selectedIndex, container.cols, container.rows);
                                if (ni >= 0)
                                    root.selectedIndex = ni;
                                event.accepted = true;
                            }
                            onKeyReleased: event => hintState.release(event)
                        }

                        Flickable {
                            id: tabFlick
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            contentWidth: tabRow.width
                            contentHeight: 34
                            clip: true
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            RowLayout {
                                id: tabRow
                                height: 34
                                spacing: 8
                                x: Math.max(0, (tabFlick.width - width) / 2)
                                Chips {
                                    Layout.preferredHeight: 34
                                    items: root.tabs
                                    current: root.currentTab
                                    hints: hintState
                                    onPicked: key => root.currentTab = key
                                }
                            }
                        }

                        Flickable {
                            id: sectionFlick
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            contentWidth: sectionRow.width
                            contentHeight: 32
                            clip: true
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            RowLayout {
                                id: sectionRow
                                height: 32
                                spacing: 8
                                x: Math.max(0, (sectionFlick.width - width) / 2)
                                Repeater {
                                    model: root.currentSectionList
                                    Rectangle {
                                        id: chip
                                        required property var modelData
                                        height: 26
                                        width: secLabel.width + 20
                                        radius: 13
                                        color: root._currentSectionKey === chip.modelData.key ? Theme.accent : Theme.surface
                                        border.color: root._currentSectionKey === chip.modelData.key ? Theme.accent : Theme.border
                                        border.width: 1
                                        Text {
                                            id: secLabel
                                            anchors.centerIn: parent
                                            text: chip.modelData.label.length > 22 ? chip.modelData.label.slice(0, 22) + "…" : chip.modelData.label
                                            color: root._currentSectionKey === chip.modelData.key ? Theme.bg : Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 11
                                            font.bold: root._currentSectionKey === chip.modelData.key
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.setSection(root.currentTab, chip.modelData.key)
                                        }
                                    }
                                }
                            }
                        }

                        ScrollHandle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 8
                            target: grid
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: container.rows * container.cell
                            clip: true
                            GridView {
                                id: grid
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: container.cols * container.cell
                                clip: true
                                cellWidth: container.cell
                                cellHeight: container.cell
                                model: results
                                currentIndex: root.selectedIndex
                                onCurrentIndexChanged: {
                                    if (currentIndex < 0)
                                        return;
                                    root.selectedIndex = currentIndex;
                                    Nav.snap(grid, currentIndex, container.cols, container.rows);
                                }
                                // The last screenful is the trigger: as soon as it scrolls into
                                // view, append the next page so a flick never hits a dead end.
                                // `_askedAt` stops the layout that follows an append from asking
                                // a second time before the new height is known.
                                property real _askedAt: -1
                                function maybeLoad() {
                                    if (root._scanDone || root.resultCount === 0)
                                        return;
                                    // A freshly built grid reports no height yet; that is not
                                    // "at the end" and must not pull a page on reopen.
                                    if (contentHeight <= height + 1)
                                        return;
                                    const trigger = contentHeight <= height * 2 ? atYEnd : contentY + height >= contentHeight - height;
                                    if (!trigger || contentHeight === _askedAt)
                                        return;
                                    _askedAt = contentHeight;
                                    root.loadPage();
                                }
                                onCountChanged: if (count === 0)
                                    _askedAt = -1
                                onContentYChanged: maybeLoad()
                                onHeightChanged: maybeLoad()
                                onAtYEndChanged: maybeLoad()
                                highlightMoveDuration: 80
                                boundsBehavior: Flickable.StopAtBounds
                                flickDeceleration: 6000
                                maximumFlickVelocity: 4800

                                FastWheel {
                                    view: grid
                                }

                                delegate: Rectangle {
                                    id: del
                                    required property int index
                                    required property string glyph
                                    required property string label
                                    readonly property bool _isRight: (index % container.cols) === container.cols - 1 || index === root.resultCount - 1
                                    width: grid.cellWidth - (del._isRight ? 0 : 10)
                                    height: grid.cellHeight - 10
                                    radius: Theme.radiusMd
                                    color: root.selectedIndex === index ? Theme.surfaceHover : "transparent"
                                    border.color: root.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : "transparent"
                                    border.width: root.selectedIndex === index ? 1 : 0
                                    clip: true
                                    ColumnLayout {
                                        anchors.centerIn: parent
                                        spacing: 5
                                        width: parent.width - 8
                                        Text {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 84
                                            text: del.glyph
                                            color: Theme.fg
                                            font.family: root._tab.glyphFamily
                                            font.pixelSize: 72
                                            fontSizeMode: Text.Fit
                                            minimumPixelSize: 14
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignHCenter
                                            text: del.label
                                            color: Theme.fg
                                            opacity: 0.75
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            elide: Text.ElideRight
                                            maximumLineCount: 2
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (root.selectedIndex === del.index)
                                                root.copyAt(del.index, false);
                                            else
                                                root.selectedIndex = del.index;
                                        }
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: root.resultCount === 0
                                    text: root._activeSource !== null ? "No matches for \"" + root.query + "\"" : (root._loadFailed ? "Failed to load — click to retry" : "Loading…")
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: root._loadFailed && root._activeSource === null
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.retry()
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 24
                            color: Theme.surface
                            radius: Theme.radiusSm
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10
                                KeyHints {
                                    items: ["↵ Copy", "|",
                                        {
                                            text: "⇧+↵ Type",
                                            opacity: 0.70,
                                            bold: false
                                        },
                                        "|",
                                        {
                                            text: "Alt+" + root.tabs.map(t => t.hint).join("/"),
                                            opacity: 0.70,
                                            bold: false
                                        },
                                        "|",
                                        {
                                            text: "Esc Close",
                                            opacity: 0.70,
                                            bold: false
                                        }
                                    ]
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                Text {
                                    text: root.countLabel
                                    color: Theme.fg
                                    opacity: 0.45
                                    font.family: Theme.monoFont
                                    font.pixelSize: 10
                                }
                            }
                        }
                    }

                    Component.onCompleted: searchField.forceActiveFocus()
                    Connections {
                        target: root
                        function onOpenTickChanged() {
                            searchField.text = "";
                            root.query = "";
                            searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "glyphPicker"
        function toggle(): string {
            root.toggle();
            return root.visible ? "open" : "closed";
        }
        function open(): string {
            root.open();
            return "ok";
        }
        function openEmoji(): string {
            root.show("emoji");
            return "ok";
        }
        function openNerd(): string {
            root.show("nerd");
            return "ok";
        }
        function openUnicode(): string {
            root.show("unicode");
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }
    IpcHandler {
        target: "emoji"
        function toggle(): string {
            root.toggleTab("emoji");
            return "ok";
        }
        function open(): string {
            root.show("emoji");
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }
    IpcHandler {
        target: "nerdfont"
        function toggle(): string {
            root.toggleTab("nerd");
            return "ok";
        }
        function open(): string {
            root.show("nerd");
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }
    IpcHandler {
        target: "unicode"
        function toggle(): string {
            root.toggleTab("unicode");
            return "ok";
        }
        function open(): string {
            root.show("unicode");
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }

    GlobalShortcut {
        name: "glyphPickerToggle"
        description: "Toggle glyph picker"
        onPressed: root.toggle()
    }
    GlobalShortcut {
        name: "emojiToggle"
        description: "Toggle emoji picker"
        onPressed: root.toggleTab("emoji")
    }
    GlobalShortcut {
        name: "nerdToggle"
        description: "Toggle nerd picker"
        onPressed: root.toggleTab("nerd")
    }
    GlobalShortcut {
        name: "unicodeToggle"
        description: "Toggle unicode picker"
        onPressed: root.toggleTab("unicode")
    }
}
