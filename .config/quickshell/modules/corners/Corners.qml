pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

import "../common"

Scope {
    id: root
    property bool visible: false
    function toggle() {
        visible ? close() : open();
    }

    readonly property int edgeMargin: 10
    readonly property int cellGap: 8
    readonly property var defaultSize: [800, 450]

    function open() {
        visible = true;
        selectedIndex = -1;
        activeFloating = false;
        activeSize = defaultSize;
        _queryWindow(_applyInfo);
    }
    function close() {
        visible = false;
    }

    property int selectedIndex: -1
    // Floating windows are only moved, so the preview mirrors their real size.
    property bool activeFloating: false
    property var activeSize: defaultSize

    readonly property var zones: [
        {
            key: "topleft",
            label: "top left",
            hint: "a",
            qt: Qt.Key_A,
            icon: "↖",
            col: 0,
            row: 0
        },
        {
            key: "top",
            label: "top",
            hint: "s",
            qt: Qt.Key_S,
            icon: "↑",
            col: 1,
            row: 0
        },
        {
            key: "topright",
            label: "top right",
            hint: "d",
            qt: Qt.Key_D,
            icon: "↗",
            col: 2,
            row: 0
        },
        {
            key: "left",
            label: "left",
            hint: "f",
            qt: Qt.Key_F,
            icon: "←",
            col: 0,
            row: 1
        },
        {
            key: "center",
            label: "center",
            hint: "g",
            qt: Qt.Key_G,
            icon: "●",
            col: 1,
            row: 1
        },
        {
            key: "right",
            label: "right",
            hint: "h",
            qt: Qt.Key_H,
            icon: "→",
            col: 2,
            row: 1
        },
        {
            key: "bottomleft",
            label: "bottom left",
            hint: "j",
            qt: Qt.Key_J,
            icon: "↙",
            col: 0,
            row: 2
        },
        {
            key: "bottom",
            label: "bottom",
            hint: "k",
            qt: Qt.Key_K,
            icon: "↓",
            col: 1,
            row: 2
        },
        {
            key: "bottomright",
            label: "bottom right",
            hint: "l",
            qt: Qt.Key_L,
            icon: "↘",
            col: 2,
            row: 2
        }
    ]

    function zoneAt(idx) {
        if (idx < 0 || idx >= zones.length)
            return null;
        return zones[idx];
    }

    function indexOf(field, value) {
        for (let i = 0; i < zones.length; i++)
            if (zones[i][field] === value)
                return i;
        return -1;
    }

    // Usable area: everything below the bar, inset from the screen edges.
    function bounds(sw, sh) {
        const ux = edgeMargin;
        const uy = Theme.barHeight + edgeMargin;
        return {
            ux: ux,
            uy: uy,
            uw: Math.max(1, sw - edgeMargin * 2),
            uh: Math.max(1, sh - uy - edgeMargin)
        };
    }

    function cellFor(z, sw, sh) {
        const b = bounds(sw, sh);
        const hw = Math.max(1, Math.round((b.uw - cellGap) / 2));
        const hh = Math.max(1, Math.round((b.uh - cellGap) / 2));
        return {
            w: z.col === 1 ? b.uw : hw,
            h: z.row === 1 ? b.uh : hh
        };
    }

    // Places a fixed-size rect in a zone, corner- and edge-anchored by col/row.
    function placeRect(z, sw, sh, w, h) {
        const b = bounds(sw, sh);
        const cx = z.col === 0 ? b.ux : (z.col === 1 ? b.ux + (b.uw - w) / 2 : b.ux + b.uw - w);
        const cy = z.row === 0 ? b.uy : (z.row === 1 ? b.uy + (b.uh - h) / 2 : b.uy + b.uh - h);
        return {
            x: Math.round(Math.min(Math.max(cx, b.ux), Math.max(b.ux + b.uw - w, b.ux))),
            y: Math.round(Math.min(Math.max(cy, b.uy), Math.max(b.uy + b.uh - h, b.uy))),
            w: w,
            h: h
        };
    }

    function geomFor(idx, sw, sh) {
        const z = zoneAt(idx);
        if (!z)
            return {
                x: 0,
                y: 0,
                w: 100,
                h: 100
            };
        const c = cellFor(z, sw, sh);
        return placeRect(z, sw, sh, c.w, c.h);
    }

    function hintPos(idx, sw, sh) {
        const z = zoneAt(idx);
        if (!z)
            return {
                x: sw / 2,
                y: sh / 2
            };
        const inset = 112;
        const b = bounds(sw, sh);
        return {
            x: z.col === 0 ? inset : (z.col === 1 ? sw / 2 : sw - inset),
            y: z.row === 0 ? b.uy + inset : (z.row === 1 ? b.uy + b.uh / 2 : b.uy + b.uh - inset)
        };
    }

    property string _winJson: ""
    property var _winCb: null

    function _queryWindow(cb) {
        _winCb = cb;
        // An in-flight query already targets the same window; reuse its result.
        if (winProc.running)
            return;
        _winJson = "";
        winProc.running = true;
    }

    function _winDone() {
        if (!_winCb)
            return;
        const cb = _winCb;
        _winCb = null;
        let info = {};
        try {
            info = JSON.parse(_winJson || "{}");
        } catch (e) {
            console.warn("corners: bad activewindow json", e);
        }
        cb(info);
    }

    Process {
        id: winProc
        command: ["hyprctl", "activewindow", "-j"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                root._winJson = String(text || "");
                root._winDone();
            }
        }
        onExited: root._winDone()
    }

    function _applyInfo(info) {
        if (!info.address) {
            activeFloating = false;
            activeSize = defaultSize;
            return;
        }
        activeFloating = Boolean(info.floating);
        if (info.size && info.size.length === 2)
            activeSize = info.size;
    }

    function snapAt(idx, sw, sh) {
        const z = zoneAt(idx);
        if (!z)
            return;
        if (z.key === "center") {
            Hypr.batch([Hypr.floatOn(), Hypr.center()]);
            close();
            return;
        }
        _queryWindow(info => _place(info, z, sw, sh));
    }

    function _place(info, z, sw, sh) {
        if (!info.address) {
            close();
            return;
        }
        const cmds = [Hypr.floatOn()];
        if (info.floating) {
            const sz = info.size || defaultSize;
            const p = placeRect(z, sw, sh, sz[0], sz[1]);
            cmds.push(Hypr.move(p.x, p.y));
        } else {
            const c = cellFor(z, sw, sh);
            const g = placeRect(z, sw, sh, c.w, c.h);
            cmds.push(Hypr.resize(g.w, g.h), Hypr.move(g.x, g.y));
        }
        Hypr.batch(cmds);
        close();
    }

    function step(dr, dc) {
        const z = zoneAt(selectedIndex);
        if (!z) {
            selectedIndex = indexOf("key", "center");
            return;
        }
        const nr = Math.min(2, Math.max(0, z.row + dr));
        const nc = Math.min(2, Math.max(0, z.col + dc));
        for (let i = 0; i < zones.length; i++) {
            if (zones[i].row === nr && zones[i].col === nc) {
                selectedIndex = i;
                return;
            }
        }
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: Quickshell.screens
            PanelWindow {
                required property var modelData
                screen: modelData
                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.keyboardFocus: modelData === Screens.focusedScreen() ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                WlrLayershell.namespace: "quickshell-corners"
                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                Item {
                    id: overlay
                    anchors.fill: parent
                    focus: true
                    // never assume cursor position until it first moves
                    property bool mouseArmed: false

                    Rectangle {
                        anchors.fill: parent
                        color: Theme.dim
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            onPositionChanged: overlay.mouseArmed = true
                            onClicked: root.close()
                        }
                    }

                    Rectangle {
                        x: parent.width / 2
                        y: Theme.barHeight
                        width: 1
                        height: parent.height - Theme.barHeight
                        color: Theme.fg
                        opacity: 0.07
                    }
                    Rectangle {
                        x: 0
                        y: (Theme.barHeight + parent.height) / 2
                        width: parent.width
                        height: 1
                        color: Theme.fg
                        opacity: 0.07
                    }

                    // preview jumps in place; sliding reads as other hints flashing
                    Rectangle {
                        id: preview
                        property var g: {
                            const z = root.zoneAt(root.selectedIndex);
                            if (!z)
                                return {
                                    x: 0,
                                    y: 0,
                                    w: 0,
                                    h: 0
                                };
                            if (z.key === "center" || root.activeFloating) {
                                const b = root.bounds(overlay.width, overlay.height);
                                const sz = root.activeSize;
                                return root.placeRect(z, overlay.width, overlay.height, Math.min(sz[0], b.uw), Math.min(sz[1], b.uh));
                            }
                            return root.geomFor(root.selectedIndex, overlay.width, overlay.height);
                        }
                        property real pop: 1
                        visible: root.selectedIndex >= 0
                        x: g.x
                        y: g.y
                        width: g.w
                        height: g.h
                        radius: Theme.radiusLg
                        color: Qt.alpha(Theme.accent, 0.16)
                        border.color: Theme.accent
                        border.width: 2
                        opacity: 0.9 * pop
                        scale: 0.94 + 0.06 * pop
                        SequentialAnimation {
                            id: previewPop
                            PropertyAction {
                                target: preview
                                property: "pop"
                                value: 0.35
                            }
                            NumberAnimation {
                                target: preview
                                property: "pop"
                                to: 1
                                duration: 180
                                easing.type: Easing.OutCubic
                            }
                        }
                        Connections {
                            target: root
                            function onSelectedIndexChanged() {
                                if (root.selectedIndex >= 0)
                                    previewPop.restart();
                            }
                        }
                    }

                    Repeater {
                        model: root.zones
                        delegate: Item {
                            id: hintRoot
                            required property var modelData
                            required property int index
                            property var pos: root.hintPos(index, overlay.width, overlay.height)
                            property bool isSel: root.selectedIndex === index
                            property bool isCenter: modelData.key === "center"
                            width: 140
                            height: 140
                            x: pos.x - width / 2
                            y: pos.y - height / 2

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: if (overlay.mouseArmed)
                                    root.selectedIndex = hintRoot.index
                                onPositionChanged: {
                                    overlay.mouseArmed = true;
                                    root.selectedIndex = hintRoot.index;
                                }
                                onClicked: root.snapAt(hintRoot.index, overlay.width, overlay.height)
                            }

                            Item {
                                id: popper
                                anchors.centerIn: parent
                                width: 64
                                height: 64
                                scale: hintRoot.isSel ? 1.14 : 1
                                Behavior on scale {
                                    NumberAnimation {
                                        duration: 180
                                        easing.type: Easing.OutCubic
                                    }
                                }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width + 22
                                    height: parent.height + 22
                                    radius: (parent.width + 22) / 2
                                    color: "transparent"
                                    border.color: Theme.accent
                                    border.width: hintRoot.isSel ? 2 : 0
                                    opacity: hintRoot.isSel ? 0.55 : 0
                                    Behavior on opacity {
                                        NumberAnimation {
                                            duration: 140
                                        }
                                    }
                                }

                                Rectangle {
                                    id: circle
                                    anchors.centerIn: parent
                                    width: hintRoot.isCenter ? 74 : 64
                                    height: hintRoot.isCenter ? 74 : 64
                                    radius: width / 2
                                    color: hintRoot.isSel ? Theme.fg : Theme.bg
                                    border.color: hintRoot.isSel ? Theme.fg : Theme.border
                                    border.width: hintRoot.isSel ? 2 : 1
                                    Behavior on color {
                                        ColorAnimation {
                                            duration: 120
                                        }
                                    }

                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 0
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: hintRoot.modelData.icon
                                            color: hintRoot.isSel ? Theme.bg : Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: hintRoot.isCenter ? 20 : 18
                                            font.bold: true
                                        }
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: hintRoot.modelData.hint
                                            color: hintRoot.isSel ? Theme.bg : Theme.fg
                                            opacity: hintRoot.isSel ? 1 : 0.55
                                            font.family: Theme.monoFont
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }
                                }

                                Text {
                                    anchors.top: circle.bottom
                                    anchors.topMargin: 6
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: hintRoot.modelData.label
                                    color: Theme.fg
                                    opacity: hintRoot.isSel ? 0.95 : 0.5
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                    style: Text.Outline
                                    styleColor: "#80000000"
                                }
                            }
                        }
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.close();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Left) {
                            root.step(0, -1);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Right) {
                            root.step(0, 1);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Up) {
                            root.step(-1, 0);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Down) {
                            root.step(1, 0);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            root.snapAt(root.selectedIndex, overlay.width, overlay.height);
                            event.accepted = true;
                            return;
                        }
                        const idx = root.indexOf("qt", event.key);
                        if (idx >= 0) {
                            root.selectedIndex = idx;
                            root.snapAt(idx, overlay.width, overlay.height);
                            event.accepted = true;
                            return;
                        }
                    }

                    Component.onCompleted: forceActiveFocus()
                }
            }
        }
    }

    IpcHandler {
        target: "corners"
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
        function moveTo(corner: string): string {
            const idx = root.indexOf("key", corner.toLowerCase());
            if (idx < 0)
                return "unknown corner: " + corner;
            const scr = Screens.focusedScreen();
            root.snapAt(idx, Screens.widthOf(scr, 1920), Screens.heightOf(scr, 1080));
            return "ok";
        }
    }
    GlobalShortcut {
        name: "cornersToggle"
        description: "Toggle corners picker"
        onPressed: root.toggle()
    }
}
