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
    property string stage: "vms"
    property string query: ""
    property int selectedIndex: 0
    property var vms: []
    property bool loading: false
    property string pendingVm: ""
    property string pendingVmState: ""
    property var _screen: null

    readonly property int vmRows: 3
    readonly property int entryHeight: 42
    readonly property int entryGap: 6
    readonly property int menuWidth: 420
    readonly property int rowsVisible: stage === "vms" ? vmRows : actions.length
    readonly property int listHeight: rowsVisible * entryHeight + (rowsVisible - 1) * entryGap

    // Safe first: a stray Enter on the action list must not force a VM off.
    readonly property var actions: [
        {
            key: "view",
            label: "Open with virt-viewer",
            icon: "󰖃"
        },
        {
            key: "manager",
            label: "Open with virt-manager",
            icon: "󰣖"
        },
        {
            key: "shutdown",
            label: "Shutdown",
            icon: ""
        },
        {
            key: "destroy",
            label: "Force off",
            icon: "󰐥"
        }
    ]

    // virDomainState order from libvirt.
    readonly property var stateNames: ["no state", "running", "blocked", "paused", "in shutdown", "shut off", "crashed", "pmsuspended"]

    readonly property var filteredVms: vms.filter(v => Nav.matches(query, v.name))
    readonly property var filteredActions: actions.filter(a => Nav.matches(query, a.label))
    readonly property int currentCount: stage === "vms" ? filteredVms.length : filteredActions.length
    readonly property string selectedVmState: {
        if (stage !== "vms" || selectedIndex < 0 || selectedIndex >= filteredVms.length)
            return "";
        return filteredVms[selectedIndex].state || "";
    }

    // A live domain gets the action menu; anything else just starts and views.
    readonly property var activeStates: ({
            running: 1,
            blocked: 1,
            paused: 1,
            "in shutdown": 1,
            pmsuspended: 1,
            crashed: 1
        })

    function isActive(state) {
        return root.activeStates[state] === 1;
    }

    function stateName(code) {
        return root.stateNames[code] || "unknown";
    }

    function toggle() {
        visible ? close() : open();
    }

    function open() {
        _screen = Screens.focusedScreen();
        query = "";
        selectedIndex = 0;
        stage = "vms";
        pendingVm = "";
        pendingVmState = "";
        loading = true;
        visible = true;
        ensureProc.running = true;
    }

    function close() {
        visible = false;
        query = "";
        selectedIndex = 0;
        stage = "vms";
        pendingVm = "";
        pendingVmState = "";
        loading = false;
    }

    function refresh() {
        if (listProc.running)
            return;
        loading = true;
        listProc.running = true;
    }

    function shQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function accept() {
        if (stage === "vms")
            chooseVm(selectedIndex);
        else
            chooseAction(selectedIndex);
    }

    function back() {
        query = "";
        const idx = filteredVms.findIndex(v => v.name === root.pendingVm);
        stage = "vms";
        selectedIndex = idx >= 0 ? idx : 0;
        pendingVm = "";
        pendingVmState = "";
    }

    function chooseVm(idx) {
        const list = filteredVms;
        if (idx < 0 || idx >= list.length)
            return;
        const vm = list[idx];
        pendingVm = vm.name;
        pendingVmState = vm.state;
        if (isActive(vm.state)) {
            selectedIndex = 0;
            query = "";
            stage = "actions";
        } else {
            startAndView(vm.name);
        }
    }

    function chooseAction(idx) {
        const list = filteredActions;
        if (idx < 0 || idx >= list.length)
            return;
        const key = list[idx].key;
        const vm = shQuote(pendingVm);
        if (key === "view")
            Quickshell.execDetached(["sh", "-c", "SPICE_NOGRAB=1 virt-viewer --connect qemu:///system " + vm + " --full-screen &"]);
        else if (key === "manager")
            Quickshell.execDetached(["sh", "-c", "virt-manager --connect qemu:///system --show-domain-console " + vm + " &"]);
        else if (key === "shutdown")
            runVmCmd("virsh -c qemu:///system shutdown " + vm, "Shutdown");
        else if (key === "destroy")
            runVmCmd("virsh -c qemu:///system destroy " + vm, "Force off");
        close();
    }

    function startAndView(name) {
        const vm = shQuote(name);
        Quickshell.execDetached(["sh", "-c", "if out=$(virsh -c qemu:///system start " + vm + " 2>&1); then " + "SPICE_NOGRAB=1 virt-viewer --connect qemu:///system " + vm + " --full-screen & " + "else notify-send -u critical 'VM Launcher' " + shQuote("Failed to start " + name) + " \"$out\"; fi"]);
        close();
    }

    // Report the result of a mutating virsh call without interpolating its output.
    function runVmCmd(cmd, label) {
        Quickshell.execDetached(["sh", "-c", "if out=$(" + cmd + " 2>&1); then notify-send 'VM' \"${out:-" + label + " sent}\"; " + "else notify-send -u critical 'VM: " + label + " failed' \"$out\"; fi"]);
    }

    function applyDomStats(out) {
        const lines = out.split("\n");
        const list = [];
        let name = "";
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i].trim();
            if (line.startsWith("Domain: '")) {
                if (name !== "")
                    list.push({
                        name: name,
                        state: "unknown"
                    });
                name = line.slice(9, -1);
            } else if (name !== "" && line.startsWith("state.state=")) {
                list.push({
                    name: name,
                    state: root.stateName(parseInt(line.slice(12), 10))
                });
                name = "";
            }
        }
        list.sort((a, b) => (root.isActive(a.state) ? 0 : 1) - (root.isActive(b.state) ? 0 : 1) || a.name.localeCompare(b.name));
        root.vms = list;
        if (root.stage === "vms")
            root.selectedIndex = Nav.at(list.length, root.selectedIndex);
    }

    function handleKey(event) {
        if (!event)
            return;
        if (event.key === Qt.Key_Escape) {
            if (stage === "actions")
                back();
            else if (query !== "")
                query = "";
            else
                close();
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_R && (event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier)) {
            refresh();
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Backspace && stage === "actions" && query === "") {
            back();
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            accept();
            event.accepted = true;
            return;
        }
        const next = Nav.keyIndex(event, currentCount, selectedIndex, 1, rowsVisible);
        if (next >= 0) {
            selectedIndex = next;
            event.accepted = true;
        }
    }

    // libvirt is socket-activated; only the network needs a nudge. -n keeps a
    // password prompt from hanging with no terminal attached.
    Process {
        id: ensureProc
        command: ["sh", "-c", "systemctl is-active --quiet libvirtd 2>/dev/null || sudo -n systemctl start libvirtd 2>/dev/null; " + "virsh -c qemu:///system net-start default 2>/dev/null || sudo -n virsh -c qemu:///system net-start default 2>/dev/null; " + "true"]
        onExited: if (root.visible)
            root.refresh()
    }

    Process {
        id: listProc
        command: ["virsh", "-c", "qemu:///system", "domstats", "--list-active", "--list-inactive", "--state"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.applyDomStats(String(text || ""))
        }
        onExited: root.loading = false
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: root._screen ? [root._screen] : []

            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-virt"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    width: Math.min(root.menuWidth, parent.width - 48)
                    height: Math.min(mainCol.implicitHeight + 32, parent.height - 48)
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    LayoutMirroring.enabled: false
                    focus: true
                    Keys.onPressed: event => root.handleKey(event)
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
                            icon: root.stage === "vms" ? "󰢹" : "󰄾"
                            title: root.stage === "vms" ? "Virtual Machines" : root.pendingVm
                            subtitle: root.stage === "vms" ? (root.loading ? "loading…" : (root.query.trim() !== "" ? root.filteredVms.length + " matches in " + root.vms.length + " VMs" : root.vms.length + " VMs")) : (root.pendingVmState !== "" ? root.pendingVmState + " • choose action" : "choose action")
                            showBack: root.stage === "actions"
                            backIcon: "󰦛"
                            showRefresh: true
                            onBack: root.back()
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: ""
                            placeholder: root.stage === "vms" ? "Search VM…" : "Search action…"
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.accept()
                            onKeyPressed: event => root.handleKey(event)
                            Connections {
                                target: root
                                function onQueryChanged() {
                                    if (searchField.text !== root.query)
                                        searchField.text = root.query;
                                }
                            }
                        }

                        ListView {
                            id: listView
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.preferredHeight: root.listHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root.entryGap
                            model: root.stage === "vms" ? root.filteredVms : root.filteredActions
                            currentIndex: root.selectedIndex
                            onCurrentIndexChanged: Nav.follow(listView, currentIndex)

                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                width: listView.width
                                height: root.entryHeight
                                radius: Theme.radiusSm
                                color: root.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                                border.color: root.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    Rectangle {
                                        width: 28
                                        height: 28
                                        radius: 6
                                        color: root.stage !== "vms" ? Qt.alpha(Theme.accent, 0.12) : root.isActive(del.modelData.state) ? Qt.alpha(Theme.accent, 0.2) : Theme.bg
                                        border.color: Theme.border
                                        border.width: 1
                                        Layout.alignment: Qt.AlignVCenter
                                        Text {
                                            anchors.centerIn: parent
                                            text: root.stage === "vms" ? (root.isActive(del.modelData.state) ? "󰐥" : "󰢹") : del.modelData.icon
                                            color: root.stage === "vms" && root.isActive(del.modelData.state) ? Theme.accent : Theme.fg
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 12
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 2
                                        Text {
                                            text: root.stage === "vms" ? del.modelData.name : del.modelData.label
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: root.selectedIndex === del.index
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        Text {
                                            visible: root.stage === "vms"
                                            text: root.stage === "vms" ? (del.modelData.state || "") : ""
                                            color: root.isActive(del.modelData.state) ? Theme.accent : Theme.fg
                                            opacity: root.isActive(del.modelData.state) ? 0.85 : 0.5
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            verticalAlignment: Text.AlignVCenter
                                            LayoutMirroring.enabled: false
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.selectedIndex === del.index)
                                            root.accept();
                                        else {
                                            root.selectedIndex = del.index;
                                            searchField.forceActiveFocus();
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: root.currentCount === 0
                                text: root.loading ? "Loading…" : root.stage === "vms" ? (root.vms.length === 0 ? "No VMs" : "No match") : "No actions"
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            spacing: 8
                            items: [
                                {
                                    text: root.stage === "actions" ? "↵ Run" : root.selectedVmState === "" ? "↵ Select" : root.isActive(root.selectedVmState) ? "↵ Actions" : "↵ Start & View"
                                },
                                "|",
                                {
                                    text: root.stage === "actions" ? "Esc Back" : "Esc Close"
                                },
                                {
                                    text: "|",
                                    visible: root.stage === "vms"
                                },
                                {
                                    text: "Ctrl+R Refresh",
                                    visible: root.stage === "vms"
                                }
                            ]
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()

                    Connections {
                        target: root
                        function onVisibleChanged() {
                            if (!root.visible)
                                return;
                            searchField.text = "";
                            searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "virtManager"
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
        name: "virtManagerToggle"
        description: "Toggle VM manager"
        onPressed: root.toggle()
    }
}
