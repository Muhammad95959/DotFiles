pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

// Todo list. Storage: todolist.txt next to this file ("<0|1><TAB><text>").
Scope {
    id: root
    property bool visible: false
    property string query: ""
    property int selectedIndex: 0
    property var allEntries: []

    // Inline edit state. Entries are replaced, never mutated, so the object
    // reference is a stable identity across model swaps and filtering.
    property var _editEntry: null
    property string _editDraft: ""
    property bool _editIsNew: false

    readonly property string storagePath: decodeURIComponent(String(Qt.resolvedUrl("todolist.txt")).replace(/^file:\/\//, ""))

    readonly property int rowHeight: 42
    readonly property int visibleRows: 8
    readonly property int listSpacing: 2
    readonly property int listMargins: 2
    readonly property int headerHeight: rowHeight
    readonly property int footerHeight: 28
    readonly property int pad: 8
    readonly property int contentHeight: visibleRows * rowHeight + (visibleRows - 1) * listSpacing + listMargins * 2
    readonly property int drawerHeight: headerHeight + contentHeight + footerHeight + pad * 3

    readonly property int pendingCount: {
        let n = 0;
        for (let i = 0; i < allEntries.length; i++)
            if (!allEntries[i].done)
                n++;
        return n;
    }

    // Empty rows are always listed so a freshly added task can be typed into.
    // Tokenized here rather than through Nav.matches: the query is split once
    // and this runs over the whole list on every keystroke.
    readonly property var filtered: {
        const q = query.trim().toLowerCase();
        if (q === "")
            return allEntries;
        const toks = q.split(/\s+/);
        const out = [];
        for (let i = 0; i < allEntries.length; i++) {
            const e = allEntries[i];
            if (e.text === "") {
                out.push(e);
                continue;
            }
            const hay = e.text.toLowerCase();
            let ok = true;
            for (let t = 0; t < toks.length; t++)
                if (!hay.includes(toks[t])) {
                    ok = false;
                    break;
                }
            if (ok)
                out.push(e);
        }
        return out;
    }

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        if (visible)
            return;
        query = "";
        selectedIndex = 0;
        visible = true;
    }
    function close() {
        if (!visible)
            return;
        // Commit the in-progress edit, then only hide. Clearing the query here
        // would rebuild the list while the surface is being torn down.
        settleEdit();
        visible = false;
    }

    onQueryChanged: selectedIndex = 0

    function notify(msg, body) {
        Quickshell.execDetached(["notify-send", "-t", "2000", "-a", "Todo", msg, body || ""]);
    }
    function sanitize(s) {
        return String(s == null ? "" : s).replace(/[\t\r\n]+/g, " ");
    }

    // ── Storage ──────────────────────────────────────────────────────────
    // Every entry carries a stable id: the ListView hands each delegate a copy
    // of the object, so the editing row can only be matched by id, not by
    // reference.
    property int _nextId: 0
    function makeEntry(done, text) {
        return {
            id: _nextId++,
            done: done,
            text: text
        };
    }

    function parse(raw) {
        const lines = String(raw || "").split("\n");
        const out = [];
        for (let i = 0; i < lines.length; i++) {
            let line = lines[i];
            if (line.endsWith("\r"))
                line = line.slice(0, -1);
            if (line === "")
                continue;
            if ((line[0] === "0" || line[0] === "1") && line[1] === "\t") {
                const t = line.slice(2).trim();
                if (t !== "")
                    out.push(makeEntry(line[0] === "1", t));
            } else if (line.trim() !== "") {
                out.push(makeEntry(false, line.trim()));
            }
        }
        return out;
    }

    function serialize() {
        const lines = [];
        for (let i = 0; i < allEntries.length; i++) {
            const t = sanitize(allEntries[i].text).trim();
            if (t !== "")
                lines.push((allEntries[i].done ? "1" : "0") + "\t" + t);
        }
        return lines.length ? lines.join("\n") + "\n" : "";
    }

    FileView {
        id: todoFile
        path: root.storagePath
        blockLoading: true
        atomicWrites: true
        printErrors: false
        onSaveFailed: root.notify("Todo", "Failed to save list")
    }

    // Reads the list from disk, replacing what is in memory.
    function load() {
        todoFile.reload();
        todoFile.waitForJob();
        allEntries = parse(todoFile.text());
        _editEntry = null;
        _editDraft = "";
        _editIsNew = false;
        selectedIndex = Nav.at(filtered.length, selectedIndex);
    }
    function save() {
        todoFile.setText(serialize());
    }

    Component.onCompleted: load()

    // ── Mutations ────────────────────────────────────────────────────────
    function realIndexOf(entry) {
        return allEntries.indexOf(entry);
    }

    function setEntry(ri, entry) {
        if (ri < 0)
            return;
        const next = allEntries.slice();
        next[ri] = entry;
        allEntries = next;
        save();
    }

    function removeEntry(entry) {
        const ri = realIndexOf(entry);
        if (ri < 0)
            return false;
        const next = allEntries.slice();
        next.splice(ri, 1);
        allEntries = next;
        save();
        return true;
    }

    function select(i) {
        selectedIndex = Nav.at(filtered.length, i);
    }
    function selectEntry(entry) {
        const i = filtered.indexOf(entry);
        if (i >= 0)
            selectedIndex = i;
    }
    function move(delta) {
        selectedIndex = Nav.clamp(filtered.length, selectedIndex, delta);
    }

    // ── Inline editing ───────────────────────────────────────────────────
    // Writes the draft back and clears the edit state. Returns the surviving
    // entry (a new object after a text change), or null when it is gone.
    function applyEdit(t) {
        const entry = _editEntry;
        const isNew = _editIsNew;
        _editEntry = null;
        _editDraft = "";
        _editIsNew = false;
        if (!entry)
            return null;
        if (t === "") {
            if (isNew)
                removeEntry(entry);
            return isNew ? null : entry;
        }
        if (!isNew && t === entry.text)
            return entry;
        const next = {
            id: entry.id,
            done: entry.done,
            text: t
        };
        setEntry(realIndexOf(entry), next);
        return next;
    }

    // Commits the in-progress edit (or `text` when given) and keeps the row
    // selected when it survives the commit.
    function settleEdit(text) {
        if (_editEntry === null)
            return null;
        const kept = applyEdit(sanitize(text === undefined ? _editDraft : text).trim());
        const i = kept ? filtered.indexOf(kept) : -1;
        selectedIndex = i >= 0 ? i : Nav.at(filtered.length, selectedIndex);
        return kept;
    }

    function cancelEdit() {
        if (_editEntry === null)
            return;
        const entry = _editEntry;
        const isNew = _editIsNew;
        _editEntry = null;
        _editDraft = "";
        _editIsNew = false;
        if (isNew)
            removeEntry(entry);
        selectedIndex = Nav.at(filtered.length, selectedIndex);
    }

    function startEdit(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        const entry = list[idx];
        if (_editEntry === entry)
            return;
        settleEdit();
        const i = filtered.indexOf(entry);
        if (i < 0)
            return;
        _editDraft = entry.text;
        _editIsNew = false;
        _editEntry = entry;
        selectedIndex = i;
    }

    function appendEmptyRow() {
        settleEdit();
        const item = makeEntry(false, "");
        allEntries = allEntries.concat([item]);
        _editDraft = "";
        _editIsNew = true;
        _editEntry = item;
        selectedIndex = filtered.indexOf(item);
    }

    // Commits any in-progress edit, then returns the filtered index of the row
    // that was at `idx`, or -1 when that row is gone.
    function settleAt(idx) {
        const list = filtered;
        const target = (idx >= 0 && idx < list.length) ? list[idx] : null;
        if (_editEntry === null)
            return target ? list.indexOf(target) : -1;
        settleEdit();
        return target ? filtered.indexOf(target) : -1;
    }

    // ── Actions ──────────────────────────────────────────────────────────
    function toggleAt(idx) {
        idx = settleAt(idx);
        if (idx < 0)
            return;
        const e = filtered[idx];
        setEntry(realIndexOf(e), {
            id: e.id,
            done: !e.done,
            text: e.text
        });
        select(idx);
    }

    function deleteAt(idx) {
        const list = filtered;
        const target = (idx >= 0 && idx < list.length) ? list[idx] : null;
        if (!target)
            return;
        if (_editEntry === target)
            cancelEdit();
        else
            settleEdit();
        const at = filtered.indexOf(target);
        if (!removeEntry(target))
            return;
        select(at);
    }

    function copyAt(idx) {
        idx = settleAt(idx);
        if (idx < 0)
            return;
        const t = filtered[idx].text;
        Quickshell.clipboardText = t;
        notify("Copied to clipboard", t);
        close();
    }

    function moveItem(idx, dir) {
        idx = settleAt(idx);
        if (idx < 0)
            return;
        const list = filtered;
        const entry = list[idx];
        const other = list[idx + dir];
        if (!other)
            return;
        const ri = realIndexOf(entry);
        const ni = realIndexOf(other);
        if (ri < 0 || ni < 0)
            return;
        const next = allEntries.slice();
        next[ri] = other;
        next[ni] = entry;
        allEntries = next;
        save();
        selectEntry(entry);
    }

    function handleKey(event) {
        const ctrl = Boolean(event.modifiers & Qt.ControlModifier);
        const alt = Boolean(event.modifiers & Qt.AltModifier);
        if (ctrl && event.key === Qt.Key_N) {
            appendEmptyRow();
            event.accepted = true;
            return true;
        }
        if (ctrl && event.key === Qt.Key_E) {
            startEdit(selectedIndex);
            event.accepted = true;
            return true;
        }
        if (ctrl && event.key === Qt.Key_Y) {
            copyAt(selectedIndex);
            event.accepted = true;
            return true;
        }
        if (alt && (event.key === Qt.Key_J || event.key === Qt.Key_Down)) {
            moveItem(selectedIndex, 1);
            event.accepted = true;
            return true;
        }
        if (alt && (event.key === Qt.Key_K || event.key === Qt.Key_Up)) {
            moveItem(selectedIndex, -1);
            event.accepted = true;
            return true;
        }
        return false;
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: Quickshell.screens
            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-todo"
                onDismissed: root.close()

                Rectangle {
                    id: drawer
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: root.drawerHeight
                    color: Theme.bg
                    clip: true
                    focus: true

                    Keys.onPressed: event => {
                        if (root.handleKey(event))
                            return;
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: searchField.forceActiveFocus()
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: root.pad
                        anchors.topMargin: 0
                        spacing: root.pad

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.headerHeight
                            color: Theme.bg
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 2
                                color: Theme.border
                                opacity: 0.6
                            }
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: addBtnRow.implicitWidth + 28
                                    Layout.preferredHeight: 28
                                    radius: 14
                                    color: addMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                                    border.color: addMouse.containsMouse ? Theme.fg : Theme.border
                                    border.width: 1
                                    RowLayout {
                                        id: addBtnRow
                                        anchors.centerIn: parent
                                        spacing: 6
                                        Text {
                                            text: ""
                                            color: Theme.fg
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 12
                                        }
                                        Text {
                                            text: "Add Task"
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }
                                    MouseArea {
                                        id: addMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.appendEmptyRow()
                                    }
                                }
                                Text {
                                    text: ""
                                    color: Theme.fg
                                    opacity: 0.85
                                    font.family: Theme.nerdFont
                                    font.pixelSize: 14
                                }
                                TextInput {
                                    id: searchField
                                    Layout.fillWidth: true
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                    focus: true
                                    activeFocusOnTab: false
                                    text: root.query
                                    onTextChanged: if (root.query !== text)
                                        root.query = text
                                    Keys.onPressed: event => {
                                        if (root.handleKey(event))
                                            return;
                                        if (event.key === Qt.Key_Escape) {
                                            root.close();
                                            event.accepted = true;
                                            return;
                                        }
                                        if (event.key === Qt.Key_Delete) {
                                            root.deleteAt(root.selectedIndex);
                                            event.accepted = true;
                                            return;
                                        }
                                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                            root.toggleAt(root.selectedIndex);
                                            event.accepted = true;
                                            return;
                                        }
                                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_R) {
                                            root.load();
                                            event.accepted = true;
                                            return;
                                        }
                                        const ni = Nav.keyIndex(event, root.filtered.length, root.selectedIndex, 1, root.visibleRows);
                                        if (ni >= 0) {
                                            root.selectedIndex = ni;
                                            event.accepted = true;
                                        }
                                    }
                                    Text {
                                        anchors.left: parent.left
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Search: Todo"
                                        color: Theme.fg
                                        opacity: 0.45
                                        font.family: Theme.monoFont
                                        font.pixelSize: 13
                                        visible: searchField.text === ""
                                    }
                                }
                                Text {
                                    visible: searchField.text !== ""
                                    text: ""
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.nerdFont
                                    font.pixelSize: 12
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.query = ""
                                    }
                                }
                                Text {
                                    text: root.filtered.length + "/" + root.allEntries.length
                                    color: Theme.fg
                                    opacity: 0.45
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.contentHeight
                            clip: true

                            ListView {
                                id: listView
                                anchors.fill: parent
                                anchors.margins: root.listMargins
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                spacing: root.listSpacing
                                model: root.filtered
                                onCountChanged: Nav.snap(listView, root.selectedIndex, 1, root.visibleRows)

                                Connections {
                                    target: root
                                    function onSelectedIndexChanged() {
                                        Nav.snap(listView, root.selectedIndex, 1, root.visibleRows);
                                    }
                                }

                                footer: Item {
                                    width: listView.width
                                    height: {
                                        const n = root.filtered.length;
                                        if (n <= root.visibleRows)
                                            return 0;
                                        const pitch = root.rowHeight + root.listSpacing;
                                        const lastPageStart = Math.floor((n - 1) / root.visibleRows) * root.visibleRows;
                                        const content = n * root.rowHeight + (n - 1) * root.listSpacing;
                                        const viewport = root.contentHeight - root.listMargins * 2;
                                        return Math.max(0, lastPageStart * pitch + viewport - content);
                                    }
                                }

                                delegate: Rectangle {
                                    id: del
                                    required property var modelData
                                    required property int index
                                    readonly property bool isEditing: root._editEntry !== null && del.modelData.id === root._editEntry.id

                                    width: listView.width - 15
                                    height: root.rowHeight
                                    color: root.selectedIndex === index ? Theme.surfaceHover : (rowMouse.containsMouse ? Theme.surface : "transparent")
                                    border.color: root.selectedIndex === index ? Theme.border : "transparent"
                                    border.width: root.selectedIndex === index ? 1 : 0

                                    function primeEditor() {
                                        editor.text = root._editDraft;
                                        editor.cursorPosition = editor.text.length;
                                        Qt.callLater(() => editor.forceActiveFocus());
                                    }
                                    onIsEditingChanged: {
                                        if (del.isEditing)
                                            del.primeEditor();
                                        else if (root._editEntry === null)
                                            searchField.forceActiveFocus();
                                    }
                                    Component.onCompleted: {
                                        if (del.isEditing)
                                            del.primeEditor();
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 14
                                        spacing: 10
                                        Text {
                                            text: del.modelData.done ? "󰄵" : "󰄱"
                                            color: del.modelData.done ? Theme.accent : Theme.fg
                                            opacity: del.modelData.done ? 1 : 0.7
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 15
                                            Layout.alignment: Qt.AlignVCenter
                                        }
                                        Text {
                                            visible: !del.isEditing
                                            text: del.modelData.text
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.strikeout: del.modelData.done
                                            opacity: del.modelData.done ? 0.45 : 1
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            font.bold: root.selectedIndex === del.index
                                        }
                                        TextInput {
                                            id: editor
                                            visible: del.isEditing
                                            Layout.fillWidth: true
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            activeFocusOnTab: false
                                            onTextChanged: root._editDraft = text
                                            Keys.onPressed: event => {
                                                if (event.key === Qt.Key_Escape) {
                                                    root.cancelEdit();
                                                    event.accepted = true;
                                                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                    root.settleEdit(editor.text);
                                                    event.accepted = true;
                                                } else if (event.key === Qt.Key_Up) {
                                                    root.settleEdit(editor.text);
                                                    root.move(-1);
                                                    event.accepted = true;
                                                } else if (event.key === Qt.Key_Down) {
                                                    root.settleEdit(editor.text);
                                                    root.move(1);
                                                    event.accepted = true;
                                                }
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: rowMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                        onClicked: mouse => {
                                            if (del.isEditing)
                                                return;
                                            if (mouse.button === Qt.RightButton)
                                                root.startEdit(del.index);
                                            else if (mouse.button === Qt.MiddleButton)
                                                root.deleteAt(del.index);
                                            else if (root.selectedIndex === del.index)
                                                root.toggleAt(del.index);
                                            else {
                                                const entry = del.modelData;
                                                root.settleEdit();
                                                root.selectEntry(entry);
                                            }
                                        }
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: root.filtered.length === 0
                                    text: root.allEntries.length === 0 ? "No todos yet — Ctrl+N to add" : "No matches"
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                }

                                Rectangle {
                                    visible: listView.contentHeight > listView.height + 1
                                    width: 4
                                    radius: 2
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.rightMargin: 2
                                    anchors.topMargin: 2
                                    anchors.bottomMargin: 2
                                    color: Theme.surface
                                    opacity: 0.6
                                    Rectangle {
                                        width: parent.width
                                        height: Math.max(8, parent.height * (listView.height / Math.max(1, listView.contentHeight)))
                                        y: (parent.height - height) * (listView.contentY / Math.max(1, listView.contentHeight - listView.height))
                                        radius: 2
                                        color: Theme.border
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.footerHeight
                            color: Theme.surface
                            radius: Theme.radiusSm
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10
                                KeyHints {
                                    items: ["↵ Toggle", "|", "Ctrl+N Add", "|", "Ctrl+E Edit", "|", "Ctrl+Y Yank", "|", "Del Delete", "|", "Alt+J/K Move", "|", "Esc Close"]
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                Text {
                                    text: root.pendingCount + " pending"
                                    color: Theme.fg
                                    opacity: 0.45
                                    font.family: Theme.monoFont
                                    font.pixelSize: 10
                                }
                            }
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "todo"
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
        name: "todoToggle"
        description: "Toggle todo list"
        onPressed: root.toggle()
    }
}
