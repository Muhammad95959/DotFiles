pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: root

    property int actionIndex: 0
    property var allEntries: []
    property int clearSearchToken: 0
    property string query: ""
    property int selectedIndex: 0
    property bool visible: false
    // Show exactly 8 rows per page; width follows the original 640x480 aspect.
    property int rowsVisible: 8
    property real aspect: 4 / 3
    readonly property int _rowH: _showActions ? 38 : 42
    readonly property int _rowGap: 4
    readonly property int listH: rowsVisible * _rowH + (rowsVisible - 1) * _rowGap

    Hints {
        id: hints
    }
    property string _currentStore: ""
    property bool _fetchPending: false
    property int _rootIndex: 0
    property var _roots: []
    property var _screen: null
    property bool _showActions: false
    property var _targetEntry: null
    property string _typed: ""

    readonly property var allActions: [
        {
            key: "type_pass",
            label: "Type Pass",
            icon: "",
            keycap: "Alt+P",
            hint: "P",
            at: 5
        },
        {
            key: "type_user",
            label: "Type User",
            icon: "",
            keycap: "Alt+U",
            hint: "U"
        },
        {
            key: "type_otp",
            label: "Type OTP",
            icon: "",
            keycap: "Alt+O",
            hint: "O"
        },
        {
            key: "autotype",
            label: "Autotype",
            icon: "󰌌",
            keycap: "Alt+A",
            hint: "A"
        },
        {
            key: "copy_pass",
            label: "Copy Pass",
            icon: "",
            keycap: "Alt+C",
            hint: "C"
        },
        {
            key: "copy_user",
            label: "Copy User",
            icon: "",
            keycap: "Alt+R",
            hint: "R"
        },
        {
            key: "copy_otp",
            label: "Copy OTP",
            icon: "",
            keycap: "Alt+Y",
            hint: "Y"
        },
        {
            key: "edit",
            label: "Edit",
            icon: "󰏫",
            keycap: "Alt+E",
            hint: "E"
        }
    ]

    function _toks(q) {
        return q.toLowerCase().trim().split(/\s+/).filter(t => t.length > 0);
    }
    function _matches(hay, toks) {
        const h = (hay || "").toLowerCase();
        for (let t = 0; t < toks.length; t++)
            if (!h.includes(toks[t]))
                return false;
        return true;
    }
    readonly property var _tokens: query.trim() === "" ? [] : _toks(query)
    function _filter(list, keyOf) {
        const toks = _tokens;
        if (toks.length === 0)
            return list;
        let out = [];
        for (let i = 0; i < list.length; i++) {
            if (_matches(keyOf(list[i]), toks))
                out.push(list[i]);
        }
        return out;
    }
    readonly property var filtered: _filter(allEntries, e => e.label)
    readonly property var filteredActions: _filter(allActions, a => a.key + " " + a.label)

    readonly property string storeName: {
        if (_currentStore === "")
            return "";
        const parts = _currentStore.split("/");
        return parts[parts.length - 1] || _currentStore;
    }

    onQueryChanged: {
        selectedIndex = 0;
        actionIndex = 0;
    }
    onVisibleChanged: {
        hints.reset();
        _showActions = false;
        _targetEntry = null;
        selectedIndex = 0;
        actionIndex = 0;
        _typed = "";
        query = "";
        if (visible) {
            if (_roots.length > 0)
                refresh();
            else
                envProc.running = true;
        } else {
            queryTimer.stop();
            _fetchPending = false;
        }
    }

    function setTyped(t) {
        _typed = t;
        if (t === "") {
            flushQuery();
            return;
        }
        if (t === query) {
            queryTimer.stop();
            return;
        }
        queryTimer.restart();
    }
    function flushQuery() {
        queryTimer.stop();
        if (_typed !== query)
            query = _typed;
    }
    function clearSearch() {
        queryTimer.stop();
        _typed = "";
        query = "";
        clearSearchToken++;
    }

    function close() {
        visible = false;
    }
    function open() {
        if (visible)
            return;
        _screen = Screens.focusedScreen();
        visible = true;
    }
    function toggle() {
        visible ? close() : open();
    }

    function notify(msg) {
        Quickshell.execDetached(["sh", "-c", "notify-send -t 2500 'Pass' " + shellEscape(msg)]);
    }
    function notifyErr(msg) {
        Quickshell.execDetached(["sh", "-c", "notify-send -t 3500 -u critical 'Pass' " + shellEscape(msg)]);
    }
    function shellEscape(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function copyOtp(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", "if out=$(PASSWORD_STORE_DIR=" + shellEscape(store) + " pass otp -c " + shellEscape(entry.label) + " 2>&1);" + " then notify-send -t 2500 'Pass' \"${out:-Copied OTP}\";" + " else notify-send -u critical 'Pass' \"${out:-OTP not configured}\"; fi"]);
        close();
    }
    function copyPass(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", "if out=$(PASSWORD_STORE_DIR=" + shellEscape(store) + " pass -c " + shellEscape(entry.label) + " 2>&1);" + " then notify-send -t 2000 'Pass' \"${out:-Copied pass}\";" + " else notify-send -u critical 'Pass' \"${out:-Failed to copy pass}\"; fi"]);
        close();
    }
    // Shared "decrypt, then read user/username" shell prologue.
    function _userShell(store, label) {
        return "PASSWORD_STORE_DIR=" + shellEscape(store) + " out=$(pass show " + shellEscape(label) + " 2>/dev/null);" + " u=$(printf '%s' \"$out\" | awk -F': ' '$1==\"user\"{print substr($0,index($0,\": \")+2); exit}');" + " [ -z \"$u\" ] && u=$(printf '%s' \"$out\" | awk -F': ' '$1==\"username\"{print substr($0,index($0,\": \")+2); exit}');" + " [ -z \"$u\" ] && { notify-send -u critical 'Pass' 'No user field'; exit 1; };";
    }
    function typeUser(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", _userShell(store, entry.label) + " sleep 0.2; printf '%s' \"$u\" | wtype -d 12 - 2>/dev/null || notify-send -u critical 'Pass' 'wtype not found'"]);
        close();
    }
    function copyUser(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", _userShell(store, entry.label) + " (printf '%s' \"$u\" | wl-copy) && notify-send -t 2500 'Pass' 'Copied user' || notify-send -u critical 'Pass' 'Failed to copy user'"]);
        close();
    }

    function doAutotype(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        const lab = shellEscape(entry.label);
        const escStore = shellEscape(store);
        Quickshell.execDetached(["sh", "-c", "PASSWORD_STORE_DIR=" + escStore + " out=$(pass show " + lab + " 2>/dev/null);" + " ec=$?; [ $ec -ne 0 ] && { notify-send -u critical 'Pass' 'Failed to show entry'; exit 1; };" + " passVal=$(printf '%s' \"$out\" | head -n1);" + " getF() { printf '%s' \"$out\" | awk -F': ' -v k=\"$1\" '$1==k{ print substr($0, index($0, \": \") + 2); exit }'; };" + " autotype=$(getF autotype 2>/dev/null); [ -z \"$autotype\" ] && autotype='user :tab pass';" + " sleep 0.2;" + " for word in $autotype; do case \"$word\" in" + " :tab) wtype -P Tab -s 50 -p Tab 2>/dev/null || wtype -k Tab 2>/dev/null ;;" + " :space) wtype -P space -s 50 -p space 2>/dev/null || wtype -k space 2>/dev/null ;;" + " :delay|:sleep) sleep 2 ;;" + " :enter) wtype -P Return -s 50 -p Return 2>/dev/null || wtype -k Return 2>/dev/null ;;" + " :otp|otp) PASSWORD_STORE_DIR=" + escStore + " pass otp " + lab + " 2>/dev/null | tr -d '\\n' | wtype -d 12 - 2>/dev/null ;;" + " pass) printf '%s' \"$passVal\" | wtype -d 12 - 2>/dev/null ;;" + " path) p=" + lab + "; printf '%s' \"${p##*/}\" | wtype -d 12 - 2>/dev/null ;;" + " *) v=$(getF \"$word\" 2>/dev/null); printf '%s' \"$v\" | wtype -d 12 - 2>/dev/null ;;" + " esac; sleep 0.06; done"]);
        close();
    }

    function typeOtp(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", "PASSWORD_STORE_DIR=" + shellEscape(store) + " otp=$(pass otp " + shellEscape(entry.label) + " 2>/dev/null | tr -d '\\n');" + " [ -n \"$otp\" ] || { notify-send -u critical 'Pass' 'OTP not configured'; exit 1; };" + " sleep 0.2; printf '%s' \"$otp\" | wtype -d 12 - 2>/dev/null || notify-send -u critical 'Pass' 'wtype not found'"]);
        close();
    }
    function typePass(entry) {
        if (!entry)
            return;
        const store = entry.store || _currentStore;
        Quickshell.execDetached(["sh", "-c", "PASSWORD_STORE_DIR=" + shellEscape(store) + " p=$(pass show " + shellEscape(entry.label) + " 2>/dev/null | head -n1);" + " [ -n \"$p\" ] || { notify-send -u critical 'Pass' 'No password'; exit 1; };" + " sleep 0.2; printf '%s' \"$p\" | wtype -d 12 - 2>/dev/null || notify-send -u critical 'Pass' 'wtype not found'"]);
        close();
    }
    function executeAction(entry, key) {
        if (!entry || !key)
            return;
        if (key === "type_pass")
            typePass(entry);
        else if (key === "type_user")
            typeUser(entry);
        else if (key === "type_otp")
            typeOtp(entry);
        else if (key === "autotype")
            doAutotype(entry);
        else if (key === "copy_pass")
            copyPass(entry);
        else if (key === "copy_user")
            copyUser(entry);
        else if (key === "copy_otp")
            copyOtp(entry);
        else if (key === "edit") {
            const store = entry.store || _currentStore;
            Quickshell.execDetached(["sh", "-c", "PASSWORD_STORE_DIR=" + shellEscape(store) + " kitty -e pass edit " + shellEscape(entry.label) + " &"]);
            notify("Editing " + entry.label);
            close();
        }
    }
    function _altRun(key) {
        const e = _showActions ? _targetEntry : (filtered.length > 0 ? filtered[selectedIndex] : null);
        if (e)
            executeAction(e, key);
    }

    function _count() {
        return _showActions ? filteredActions.length : filtered.length;
    }
    function _index() {
        return _showActions ? actionIndex : selectedIndex;
    }
    function _setIndex(i) {
        if (_showActions)
            actionIndex = i;
        else
            selectedIndex = i;
    }
    function move(delta) {
        _setIndex(Nav.wrap(_count(), _index(), delta));
    }
    function moveNoWrap(delta) {
        _setIndex(Nav.clamp(_count(), _index(), delta));
    }
    function pageMove(dir) {
        _setIndex(Nav.page(_count(), _index(), 1, rowsVisible, dir));
    }

    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        _targetEntry = list[idx];
        _showActions = true;
        actionIndex = 0;
        clearSearch();
    }
    function runCurrentAction() {
        const acts = filteredActions;
        if (_targetEntry && actionIndex >= 0 && actionIndex < acts.length)
            executeAction(_targetEntry, acts[actionIndex].key);
    }
    function activateCurrent() {
        if (_showActions)
            runCurrentAction();
        else
            activateAt(selectedIndex);
    }

    function handleKey(event, fromField) {
        if (!event)
            return false;
        hints.press(event);
        const shift = Boolean(event.modifiers & Qt.ShiftModifier);
        const alt = Boolean(event.modifiers & Qt.AltModifier);
        if (alt && !shift) {
            const act = hints.find(event, allActions);
            if (act) {
                _altRun(act.key);
                return true;
            }
        }
        if (alt && event.key === Qt.Key_BracketLeft) {
            nextStore();
            return true;
        }
        switch (event.key) {
        case Qt.Key_Escape:
            if (_showActions) {
                _showActions = false;
                _targetEntry = null;
                clearSearch();
            } else if (_typed !== "" || query !== "")
                clearSearch();
            else
                close();
            return true;
        case Qt.Key_Backtab:
            move(-1);
            return true;
        case Qt.Key_Tab:
            move(shift ? -1 : 1);
            return true;
        case Qt.Key_Up:
            moveNoWrap(-1);
            return true;
        case Qt.Key_Down:
            moveNoWrap(1);
            return true;
        case Qt.Key_PageUp:
            pageMove(-1);
            return true;
        case Qt.Key_PageDown:
            pageMove(1);
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            flushQuery();
            activateCurrent();
            return true;
        case Qt.Key_R:
            if (!fromField && !alt && !(event.modifiers & Qt.ControlModifier)) {
                refresh();
                return true;
            }
            return false;
        default:
            return false;
        }
    }

    function nextStore() {
        if (_roots.length <= 1)
            return;
        _rootIndex = (_rootIndex + 1) % _roots.length;
        _currentStore = _roots[_rootIndex];
        _showActions = false;
        _targetEntry = null;
        clearSearch();
        refresh();
        notify("Store: " + storeName);
    }

    function refresh() {
        if (_roots.length === 0) {
            envProc.running = true;
            return;
        }
        if (_currentStore === "")
            _currentStore = _roots[_rootIndex];
        if (_currentStore === "")
            return;
        if (fetchProc.running) {
            _fetchPending = true;
            return;
        }
        const store = _currentStore;
        fetchProc.command = ["sh", "-c", "set -e; s=" + shellEscape(store) + "; [ -d \"$s\" ] || { echo '[]'; exit 0; }; cd \"$s\" 2>/dev/null || { echo '[]'; exit 0; }; find -L . -name '*.gpg' -print0 2>/dev/null | tr '\\0' '\\n' | sed 's#^\\./##; s#\\.gpg$##' | grep -v '^$' | sort | python3 -c \"import sys,json; print(json.dumps([{'label':l.strip(),'store':sys.argv[1]} for l in sys.stdin if l.strip()]))\" " + shellEscape(store)];
        fetchProc.running = true;
    }

    Timer {
        id: queryTimer
        interval: 60
        repeat: false
        onTriggered: root.flushQuery()
    }

    Process {
        id: envProc
        running: false
        command: ["sh", "-c", "printf '%s|%s|%s' \"$ROOTS\" \"$PASSWORD_STORE_DIR\" \"$HOME\""]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const parts = String(text || "").split("|");
                const rootsRaw = (parts[0] || "").trim();
                const psd = (parts[1] || "").trim();
                const home = (parts[2] || "").trim() || "/tmp";
                let roots = [];
                if (rootsRaw !== "")
                    roots = rootsRaw.split(":").map(s => s.trim()).filter(s => s.length > 0);
                else if (psd !== "")
                    roots = [psd];
                else
                    roots = [home + "/.password-store"];
                root._roots = roots;
                if (roots.length > 0) {
                    root._currentStore = roots[0];
                    root._rootIndex = 0;
                }
                root.refresh();
            }
        }
        onExited: (code, status) => {
            if (code !== 0) {
                root._roots = [];
                root.notifyErr("Cannot read pass environment");
            }
        }
    }

    Process {
        id: fetchProc
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                try {
                    const arr = JSON.parse(String(text || "[]"));
                    const out = [];
                    for (let i = 0; i < arr.length; i++) {
                        const e = arr[i];
                        if (!e.label)
                            continue;
                        const segs = e.label.split("/");
                        out.push({
                            label: e.label,
                            store: e.store || root._currentStore,
                            name: segs[segs.length - 1],
                            dir: segs.slice(0, -1).join("/")
                        });
                    }
                    root.allEntries = out;
                    if (root.selectedIndex >= root.filtered.length)
                        root.selectedIndex = 0;
                    if (root.actionIndex >= root.filteredActions.length)
                        root.actionIndex = 0;
                } catch (e) {
                    root.allEntries = [];
                    root.notifyErr("Failed to list store");
                }
            }
        }
        onExited: (code, status) => {
            if (root._fetchPending) {
                root._fetchPending = false;
                Qt.callLater(() => root.refresh());
            } else if (code !== 0) {
                root.notifyErr("Store not found: " + root._currentStore);
            }
        }
    }

    IpcHandler {
        target: "pass"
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
        name: "passToggle"
        description: "Toggle password store"
        onPressed: root.toggle()
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: root._screen ? [root._screen] : []

            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-pass"
                onDismissed: root.close()

                Rectangle {
                    id: container
                    height: Math.min(mainCol.implicitHeight + 32, parent.height - 32)
                    width: Math.round(Math.min(height * root.aspect, parent.width - 32))
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    focus: true

                    Keys.onPressed: event => {
                        if (root.handleKey(event, false))
                            event.accepted = true;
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
                            icon: root._showActions ? "󰒓" : "󰌋"
                            title: root._showActions && root._targetEntry ? "Action for " + root._targetEntry.label : "Password Store"
                            subtitle: root._showActions ? root.filteredActions.length + " actions" : root.filtered.length + " entries • " + root.allEntries.length + " total • " + root.storeName
                            showRefresh: true
                            trailingVisible: root._roots.length > 1
                            titleMaxWidth: 420
                            onRefresh: root.refresh()
                            onClose: root.close()

                            Rectangle {
                                visible: root._roots.length > 1
                                implicitWidth: storeText.implicitWidth + 22
                                implicitHeight: 28
                                radius: 14
                                color: Theme.surface
                                border.color: Theme.border
                                border.width: 1
                                Text {
                                    id: storeText
                                    anchors.centerIn: parent
                                    text: root.storeName
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.nextStore()
                                }
                            }
                        }

                        SearchField {
                            id: searchField
                            icon: ""
                            placeholder: root._showActions ? "Search action…" : "Search entry…"
                            onEdited: text => root.setTyped(text)
                            onCleared: root.clearSearch()
                            onAccepted: {
                                root.flushQuery();
                                root.activateCurrent();
                            }
                            onKeyPressed: event => {
                                if (root.handleKey(event, true))
                                    event.accepted = true;
                            }
                            onKeyReleased: event => hints.release(event)
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.listH + 12
                            Layout.fillHeight: false
                            clip: true

                            Rectangle {
                                anchors.fill: parent
                                visible: !root._showActions
                                radius: Theme.radiusMd
                                color: Theme.surface
                                border.color: Theme.border
                                border.width: 1
                                clip: true

                                ListView {
                                    id: listView
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    spacing: 4
                                    model: root.filtered
                                    reuseItems: true
                                    cacheBuffer: 240
                                    currentIndex: root.selectedIndex
                                    onCurrentIndexChanged: {
                                        if (currentIndex >= 0)
                                            root.selectedIndex = currentIndex;
                                        Nav.snap(listView, currentIndex, 1, root.rowsVisible);
                                    }
                                    delegate: Rectangle {
                                        id: del
                                        required property var modelData
                                        required property int index
                                        width: listView.width
                                        height: 42
                                        radius: Theme.radiusSm
                                        color: root.selectedIndex === index ? Theme.surfaceHover : "transparent"
                                        border.color: root.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : "transparent"
                                        border.width: 1
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10
                                            Rectangle {
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                radius: 8
                                                color: root.selectedIndex === del.index ? Theme.bg : Theme.surface
                                                border.color: Theme.border
                                                border.width: 1
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "󰌋"
                                                    color: Theme.accent
                                                    font.family: Theme.nerdFont
                                                    font.pixelSize: 12
                                                }
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1
                                                Text {
                                                    text: del.modelData.name
                                                    color: Theme.fg
                                                    font.family: Theme.monoFont
                                                    font.pixelSize: 12
                                                    elide: Text.ElideMiddle
                                                    Layout.fillWidth: true
                                                    font.bold: root.selectedIndex === del.index
                                                }
                                                Text {
                                                    text: del.modelData.dir || "—"
                                                    color: Theme.fg
                                                    opacity: 0.45
                                                    font.family: Theme.monoFont
                                                    font.pixelSize: 10
                                                    elide: Text.ElideMiddle
                                                    Layout.fillWidth: true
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
                                        text: root.allEntries.length === 0 ? "No entries — store empty" : "No matches"
                                        color: Theme.fg
                                        opacity: 0.55
                                        font.family: Theme.monoFont
                                        font.pixelSize: 13
                                    }
                                }
                            }

                            ListView {
                                id: actionList
                                anchors.fill: parent
                                visible: root._showActions
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                spacing: 4
                                model: root.filteredActions
                                reuseItems: true
                                currentIndex: root.actionIndex
                                onCurrentIndexChanged: {
                                    if (currentIndex >= 0)
                                        root.actionIndex = currentIndex;
                                    Nav.snap(actionList, currentIndex, 1, root.rowsVisible);
                                }
                                delegate: Rectangle {
                                    id: ad
                                    required property var modelData
                                    required property int index
                                    width: actionList.width
                                    height: 38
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
                                            text: ad.modelData.icon
                                            color: Theme.fg
                                            opacity: 0.75
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 12
                                        }
                                        Text {
                                            text: hints.underline(ad.modelData.label, ad.modelData.hint, ad.modelData.at)
                                            textFormat: hints.textFormat
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            Layout.fillWidth: true
                                            font.bold: root.actionIndex === ad.index
                                        }
                                        Text {
                                            text: ad.modelData.keycap
                                            color: Theme.fg
                                            opacity: 0.35
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (root.actionIndex === ad.index) {
                                                if (root._targetEntry)
                                                    root.executeAction(root._targetEntry, ad.modelData.key);
                                            } else
                                                root.actionIndex = ad.index;
                                        }
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: root.filteredActions.length === 0
                                    text: "No actions"
                                    color: Theme.fg
                                    opacity: 0.55
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            text: root._showActions ? "↵ run • Esc back" : "↵ actions • Esc close"
                            color: Theme.fg
                            opacity: 0.65
                            font.family: Theme.monoFont
                            font.pixelSize: 10
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()
                    Connections {
                        target: root
                        function onClearSearchTokenChanged() {
                            searchField.text = "";
                            searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }
}
