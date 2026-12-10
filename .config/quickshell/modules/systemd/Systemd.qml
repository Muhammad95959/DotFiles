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
        // Reset before mapping so the first frame is already the fresh state.
        query = "";
        selectedIndex = 0;
        _showActions = false;
        hints.reset();
        _target = null;
        view = "All";
        visible = true;
        refresh();
    }
    // Closing only hides: resetting query/view here would rebuild the list and
    // move the highlight while the surface is still being torn down.
    function close() {
        visible = false;
    }

    property string query: ""
    property string view: "All"
    property int selectedIndex: 0
    property int actionIndex: 0

    property var allUnits: []
    property bool loading: false

    property bool _showActions: false
    property var _target: null
    property int _unitIndex: 0
    property string _pendingLabel: ""

    readonly property string scriptPath: Quickshell.shellDir + "/modules/systemd/units.py"

    property int rowsVisible: 8
    property real aspect: 4 / 3
    readonly property int _unitRowH: 44
    readonly property int _actionRowH: 36
    readonly property int _gap: 6
    readonly property int listH: rowsVisible * _unitRowH + (rowsVisible - 1) * _gap
    // Fixed width basis: header, search, chips, hints, spacings, margins.
    readonly property int panelH: 32 + 42 + 28 + 14 + 4 * 12 + 32 + listH

    readonly property var views: [
        {
            key: "All",
            label: "All",
            hint: "A"
        },
        {
            key: "System",
            label: "System",
            hint: "S"
        },
        {
            key: "User",
            label: "User",
            hint: "U"
        },
        {
            key: "Active",
            label: "Active",
            hint: "C"
        },
        {
            key: "Enabled",
            label: "Enabled",
            hint: "E"
        },
        {
            key: "Failed",
            label: "Failed",
            hint: "F"
        }
    ]

    readonly property int failedCount: {
        let n = 0;
        for (let i = 0; i < allUnits.length; i++)
            if (allUnits[i].active === "failed")
                n++;
        return n;
    }

    function matchesView(u) {
        switch (view) {
        case "Active":
            return u.active === "active" || u.active === "failed";
        case "Failed":
            return u.active === "failed";
        case "Enabled":
            return u.file === "enabled" || u.file === "enabled-runtime";
        case "User":
            return u.scope === "user";
        case "System":
            return u.scope === "system";
        default:
            return true;
        }
    }

    readonly property var filtered: {
        const q = query.toLowerCase().trim();
        const toks = q === "" ? [] : q.split(/\s+/);
        // A query searches everything; tabs only filter browsing. Otherwise a
        // typed name can miss a stopped unit just because of the open tab.
        const searching = toks.length > 0;
        let out = [];
        for (let i = 0; i < allUnits.length; i++) {
            const u = allUnits[i];
            if (!searching && !matchesView(u))
                continue;
            if (searching) {
                const hay = (u.name + " " + u.desc + " " + u.sub + " " + u.scope).toLowerCase();
                let ok = true;
                for (let t = 0; t < toks.length; t++)
                    if (!hay.includes(toks[t])) {
                        ok = false;
                        break;
                    }
                if (!ok)
                    continue;
            }
            out.push(u);
        }
        return out;
    }

    // Verbs are derived from the unit's own state, so there is no dead entry
    // like "enable" on a static unit or "stop" on something already stopped.
    readonly property var actions: {
        const u = _target;
        if (!u)
            return [];
        let out = [];
        if (u.active === "active")
            out.push({
                key: "stop",
                label: "stop",
                icon: "󰓛"
            });
        else
            out.push({
                key: "start",
                label: "start",
                icon: "󰐊"
            });
        out.push({
            key: "restart",
            label: "restart",
            icon: "󰑓"
        });
        if (u.file === "enabled" || u.file === "enabled-runtime")
            out.push({
                key: "disable",
                label: "disable",
                icon: "󰅖"
            });
        else if (u.file === "disabled")
            out.push({
                key: "enable",
                label: "enable",
                icon: "󰄬"
            });
        if (u.active === "failed")
            out.push({
                key: "reset-failed",
                label: "reset-failed",
                icon: "󰃢"
            });
        out.push({
            key: "logs",
            label: "logs",
            icon: "󰈙"
        });
        return out;
    }

    function stateColor(u) {
        if (!u)
            return Theme.border;
        if (u.active === "failed")
            return Theme.urgent;
        if (u.active === "active")
            return "#a6e3a1";
        if (u.file === "enabled" || u.file === "enabled-runtime")
            return Theme.accent;
        if (u.file === "disabled")
            return Qt.alpha(Theme.fg, 0.45);
        return Qt.alpha(Theme.fg, 0.22);
    }

    function stateLabel(u) {
        if (!u)
            return "";
        if (u.active === "active" || u.active === "failed")
            return u.sub;
        const f = u.file || "";
        if (f === "enabled-runtime")
            return "enabled";
        if (f === "masked-runtime")
            return "masked";
        return f !== "" ? f : "inactive";
    }

    function setView(k) {
        view = k;
        selectedIndex = 0;
    }

    onQueryChanged: selectedIndex = 0

    function refresh() {
        loading = true;
        unitsProc.running = true;
    }

    function activate() {
        if (_showActions) {
            runAction(actionIndex);
            return;
        }
        const list = filtered;
        if (selectedIndex < 0 || selectedIndex >= list.length)
            return;
        _unitIndex = selectedIndex;
        _target = list[selectedIndex];
        _showActions = true;
        actionIndex = 0;
    }

    function back() {
        _showActions = false;
        _target = null;
        selectedIndex = Nav.at(filtered.length, _unitIndex);
    }

    function runAction(idx) {
        const u = _target;
        const acts = actions;
        if (!u || idx < 0 || idx >= acts.length)
            return;
        const key = acts[idx].key;
        const name = shq(u.name);
        const scopeFlag = u.scope === "user" ? " --user" : "";

        if (key === "logs") {
            Quickshell.execDetached(["sh", "-c", "kitty -e --hold journalctl" + scopeFlag + " -u " + name]);
            close();
            return;
        }

        const prefix = u.scope === "user" ? "systemctl --user " : "pkexec systemctl ";
        _pendingLabel = u.name + " " + key;
        runner.command = ["sh", "-c", prefix + key + " " + name + " 2>&1"];
        runner.running = true;
        close();
    }

    function shq(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function move(delta, wrap) {
        if (_showActions) {
            actionIndex = wrap ? Nav.wrap(actions.length, actionIndex, delta) : Nav.clamp(actions.length, actionIndex, delta);
            return;
        }
        selectedIndex = wrap ? Nav.wrap(filtered.length, selectedIndex, delta) : Nav.clamp(filtered.length, selectedIndex, delta);
    }
    function pageMove(dir) {
        if (_showActions) {
            actionIndex = Nav.clamp(actions.length, actionIndex, dir * 4);
            return;
        }
        const ni = Nav.page(filtered.length, selectedIndex, 1, rowsVisible, dir);
        selectedIndex = ni;
        Nav.snap(listView, ni, 1, rowsVisible);
    }

    Hints {
        id: hints
    }
    property alias altHeld: hints.held

    Process {
        id: unitsProc
        command: ["python3", root.scriptPath]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                try {
                    const arr = JSON.parse(String(text || "[]"));
                    root.allUnits = arr.filter(u => u && u.name);
                } catch (e) {
                    root.allUnits = [];
                }
                root.loading = false;
                Qt.callLater(() => {
                    root.selectedIndex = Nav.at(root.filtered.length, root.selectedIndex);
                });
            }
        }
        onExited: root.loading = false
    }

    // One run per verb, then report only on failure. No double execution.
    Process {
        id: runner
        running: false
        stdout: StdioCollector {
            id: runnerOut
            waitForEnd: true
        }
        onExited: (code, status) => {
            const out = String(runnerOut.text || "").trim();
            if (code !== 0) {
                Quickshell.execDetached(["notify-send", "-u", "critical", "systemd: " + root._pendingLabel, out || "failed"]);
            }
            root.refresh();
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
                namespace: "quickshell-systemd"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    // Width comes from the list layout, not the live height, so the
                    // panel does not jump sideways when it shrinks to the action list.
                    height: mainCol.implicitHeight + 32
                    width: Math.round(root.panelH * root.aspect)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    focus: true

                    function handleKey(event) {
                        const alt = event.modifiers & Qt.AltModifier;
                        hints.press(event);
                        if (event.key === Qt.Key_Escape) {
                            if (root._showActions)
                                root.back();
                            else if (root.query.length > 0) {
                                searchField.text = "";
                                root.query = "";
                            } else
                                root.close();
                            return true;
                        }
                        if (!root._showActions && alt) {
                            for (let i = 0; i < root.views.length; i++) {
                                const v = root.views[i];
                                if (hints.matches(event, v.hint)) {
                                    root.setView(v.key);
                                    return true;
                                }
                            }
                        }

                        if (root._showActions) {
                            if (event.key === Qt.Key_Up) {
                                root.move(-1, false);
                                return true;
                            }
                            if (event.key === Qt.Key_Down) {
                                root.move(1, false);
                                return true;
                            }
                            if (event.key === Qt.Key_Backtab) {
                                root.move(-1, true);
                                return true;
                            }
                            if (event.key === Qt.Key_Tab) {
                                root.move(1, true);
                                return true;
                            }
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                root.runAction(root.actionIndex);
                                return true;
                            }
                            return false;
                        }

                        if (event.key === Qt.Key_Slash && !searchField.input.activeFocus) {
                            searchField.forceActiveFocus();
                            return true;
                        }
                        if (event.key === Qt.Key_R && !alt && (event.modifiers & Qt.ControlModifier)) {
                            root.refresh();
                            return true;
                        }
                        if (event.key === Qt.Key_Up) {
                            root.move(-1, false);
                            return true;
                        }
                        if (event.key === Qt.Key_Down) {
                            root.move(1, false);
                            return true;
                        }
                        if (event.key === Qt.Key_PageUp) {
                            root.pageMove(-1);
                            return true;
                        }
                        if (event.key === Qt.Key_PageDown) {
                            root.pageMove(1);
                            return true;
                        }
                        if (event.key === Qt.Key_Backtab) {
                            root.move(-1, true);
                            return true;
                        }
                        if (event.key === Qt.Key_Tab) {
                            root.move(1, true);
                            return true;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.activate();
                            return true;
                        }
                        return false;
                    }

                    Keys.onPressed: event => {
                        event.accepted = container.handleKey(event);
                    }
                    Keys.onReleased: event => hints.release(event)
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
                            icon: root._showActions ? "󰒲" : "󰒓"
                            title: root._showActions && root._target ? root._target.name : "Services"
                            subtitle: {
                                if (root._showActions) {
                                    const u = root._target;
                                    if (!u)
                                        return "";
                                    const parts = [root.stateLabel(u), u.scope];
                                    if (u.file)
                                        parts.push(u.file === "enabled-runtime" ? "enabled" : u.file);
                                    return parts.join(" • ");
                                }
                                if (root.loading)
                                    return "loading…";
                                if (root.query.trim() !== "")
                                    return root.filtered.length + " matches in all units";
                                if (root.view === "Failed")
                                    return root.failedCount + " failed of " + root.allUnits.length + " units";
                                if (root.view === "All")
                                    return root.filtered.length + " units";
                                return root.filtered.length + " " + root.view.toLowerCase() + " units";
                            }
                            showRefresh: true
                            refreshIcon: "󰑐"
                            closeIcon: "󰅖"
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            visible: !root._showActions
                            icon: "󰍉"
                            clearIcon: "󰅖"
                            placeholder: "Search services…"
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.activate()
                            onKeyPressed: event => {
                                event.accepted = container.handleKey(event);
                            }
                            onKeyReleased: event => hints.release(event)
                        }

                        Chips {
                            visible: !root._showActions
                            Layout.alignment: Qt.AlignHCenter
                            opacity: root.query.trim() === "" ? 1 : 0.45

                            items: root.views
                            current: root.view
                            hints: hints
                            badge: item => item.key === "Failed" && root.failedCount > 0 ? root.failedCount : ""
                            accent: item => item.key === "Failed" && root.failedCount > 0
                            onPicked: key => root.setView(key)
                        }

                        ListView {
                            id: listView
                            visible: !root._showActions
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.listH
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root._gap
                            model: root.filtered
                            currentIndex: root.selectedIndex
                            onCurrentIndexChanged: {
                                root.selectedIndex = currentIndex;
                                Nav.snap(listView, currentIndex, 1, root.rowsVisible);
                            }
                            onCountChanged: Nav.snap(listView, currentIndex, 1, root.rowsVisible)

                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: listView.width
                                height: root._unitRowH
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
                                        width: 8
                                        height: 8
                                        radius: 4
                                        color: root.stateColor(del.modelData)
                                        border.color: Qt.alpha(Theme.fg, 0.15)
                                        border.width: 1
                                        Layout.alignment: Qt.AlignVCenter
                                    }

                                    Text {
                                        text: del.modelData.scope === "user" ? "󰀄" : "󰒓"
                                        color: Theme.fg
                                        opacity: 0.6
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 12
                                        Layout.alignment: Qt.AlignVCenter
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Text {
                                            text: del.modelData.name
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: root.selectedIndex === index
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                        }
                                        Text {
                                            visible: del.modelData.desc !== ""
                                            text: del.modelData.desc
                                            color: Theme.fg
                                            opacity: 0.45
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                        }
                                    }

                                    Text {
                                        visible: root.view === "Failed" || root.view === "All"
                                        text: del.modelData.scope === "user" ? "user" : "system"
                                        color: Theme.fg
                                        opacity: del.modelData.scope === "user" ? 0.55 : 0.35
                                        font.family: Theme.monoFont
                                        font.pixelSize: 9
                                    }

                                    Text {
                                        text: root.stateLabel(del.modelData)
                                        color: root.stateColor(del.modelData)
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        Layout.preferredWidth: 64
                                        horizontalAlignment: Text.AlignRight
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.selectedIndex === del.index)
                                            root.activate();
                                        else {
                                            root.selectedIndex = del.index;
                                            searchField.forceActiveFocus();
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: root.filtered.length === 0
                                text: {
                                    if (root.loading)
                                        return "";
                                    if (root.allUnits.length === 0)
                                        return "No units found";
                                    if (root.view === "Failed")
                                        return "󰄬  No failed units";
                                    if (root.view === "Active" && root.query === "")
                                        return "󰄬  Nothing running";
                                    return "No matches";
                                }
                                color: root.view === "Failed" ? Theme.accent : Theme.fg
                                opacity: root.view === "Failed" ? 1 : 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        ListView {
                            id: actionList
                            visible: root._showActions
                            Layout.fillWidth: true
                            Layout.preferredHeight: {
                                const n = Math.min(root.actions.length, root.rowsVisible);
                                return n <= 0 ? 0 : n * root._actionRowH + (n - 1) * root._gap;
                            }
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root._gap
                            model: root.actions
                            currentIndex: root.actionIndex
                            onCurrentIndexChanged: root.actionIndex = currentIndex

                            delegate: Rectangle {
                                id: act
                                required property var modelData
                                required property int index
                                width: actionList.width
                                height: root._actionRowH
                                radius: Theme.radiusSm
                                color: root.actionIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: root.actionIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text {
                                        text: act.modelData.icon
                                        color: Theme.fg
                                        opacity: 0.75
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 12
                                    }
                                    Text {
                                        text: act.modelData.label
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 12
                                        font.bold: root.actionIndex === index
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignLeft
                                        LayoutMirroring.enabled: false
                                    }
                                    Text {
                                        visible: root._target && root._target.scope !== "user" && act.modelData.key !== "logs"
                                        text: "󰌾 auth"
                                        color: Theme.fg
                                        opacity: 0.35
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 10
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.actionIndex === act.index)
                                            root.runAction(act.index);
                                        else
                                            root.actionIndex = act.index;
                                    }
                                }
                            }
                        }

                        KeyHints {
                            items: [
                                {
                                    text: root._showActions ? "↵ run" : "↵ actions"
                                },
                                "|",
                                {
                                    text: root._showActions ? "Esc back" : "Esc close"
                                },
                                "|",
                                {
                                    text: "Alt+letter tab",
                                    visible: !root._showActions
                                },
                                {
                                    text: "|",
                                    visible: !root._showActions
                                },
                                {
                                    text: "Ctrl+R reload",
                                    visible: !root._showActions
                                }
                            ]
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()

                    Connections {
                        target: root
                        function onVisibleChanged() {
                            if (root.visible)
                                searchField.forceActiveFocus();
                        }
                        function on_ShowActionsChanged() {
                            if (root._showActions)
                                container.forceActiveFocus();
                            else
                                searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "systemd"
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
        name: "systemdToggle"
        description: "Toggle systemd units"
        onPressed: root.toggle()
    }
}
