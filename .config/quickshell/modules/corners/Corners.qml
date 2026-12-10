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
    readonly property int hintInset: 112
    readonly property var defaultSize: [800, 450]
    // Tiled windows get a sane floating size when centered, matching the
    // float-toggle keybind. Floating windows keep their own size.
    readonly property var centerSize: [1600, 900]

    property int selectedIndex: -1
    // Floating windows are only moved, so the preview mirrors their real size.
    property bool activeFloating: false
    property var activeSize: defaultSize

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

    readonly property int maxRow: zones.reduce((m, z) => Math.max(m, z.row), 0)
    readonly property int maxCol: zones.reduce((m, z) => Math.max(m, z.col), 0)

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

    // Work area plus an edge inset, in screen-local logical pixels.
    function bounds(a) {
        return {
            ux: a.x + edgeMargin,
            uy: a.y + edgeMargin,
            uw: Math.max(1, a.w - edgeMargin * 2),
            uh: Math.max(1, a.h - edgeMargin * 2)
        };
    }

    function cellFor(z, a) {
        const b = bounds(a);
        const hw = Math.max(1, Math.round((b.uw - cellGap) / 2));
        const hh = Math.max(1, Math.round((b.uh - cellGap) / 2));
        return {
            w: z.col === 1 ? b.uw : hw,
            h: z.row === 1 ? b.uh : hh
        };
    }

    // Places a fixed-size rect in a zone, corner- and edge-anchored by col/row.
    function placeRect(z, a, w, h) {
        const b = bounds(a);
        const cx = z.col === 0 ? b.ux : (z.col === 1 ? b.ux + (b.uw - w) / 2 : b.ux + b.uw - w);
        const cy = z.row === 0 ? b.uy : (z.row === 1 ? b.uy + (b.uh - h) / 2 : b.uy + b.uh - h);
        return {
            x: Math.round(Math.min(Math.max(cx, b.ux), Math.max(b.ux + b.uw - w, b.ux))),
            y: Math.round(Math.min(Math.max(cy, b.uy), Math.max(b.uy + b.uh - h, b.uy))),
            w: w,
            h: h
        };
    }

    function geomFor(idx, a) {
        const z = zoneAt(idx);
        if (!z)
            return {
                x: 0,
                y: 0,
                w: 0,
                h: 0
            };
        const c = cellFor(z, a);
        return placeRect(z, a, c.w, c.h);
    }

    // Center size for a tiled window, shrunk only if the work area is smaller.
    function centerFit(a) {
        const b = bounds(a);
        const k = Math.min(1, b.uw / centerSize[0], b.uh / centerSize[1]);
        return [Math.max(1, Math.round(centerSize[0] * k)), Math.max(1, Math.round(centerSize[1] * k))];
    }

    function hintPos(idx, a) {
        const z = zoneAt(idx);
        if (!z)
            return {
                x: a.x + a.w / 2,
                y: a.y + a.h / 2
            };
        const b = bounds(a);
        // Pull the grid in on small work areas so the three rows still fit.
        const inset = Math.min(hintInset, Math.max(48, Math.round(Math.min(b.uw, b.uh) / 2) - 84));
        return {
            x: z.col === 0 ? b.ux + inset : (z.col === 1 ? b.ux + b.uw / 2 : b.ux + b.uw - inset),
            y: z.row === 0 ? b.uy + inset : (z.row === 1 ? b.uy + b.uh / 2 : b.uy + b.uh - inset)
        };
    }

    property var _winCb: null

    function _queryWindow(cb) {
        // An in-flight query already targets the same window; the newest
        // callback wins and the shared result is handed to it.
        _winCb = cb;
        if (!winProc.running)
            winProc.running = true;
    }

    function _winDone(raw) {
        if (!_winCb)
            return;
        const cb = _winCb;
        _winCb = null;
        let info = {};
        try {
            info = JSON.parse(raw || "{}");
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
            onStreamFinished: root._winDone(String(text || ""))
        }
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

    function snapAt(idx, area) {
        const z = zoneAt(idx);
        if (!z)
            return;
        _queryWindow(info => _place(info, z, area));
    }

    function _place(info, z, area) {
        if (!info.address) {
            close();
            return;
        }
        const cmds = [Hypr.floatOn()];
        if (z.key === "center") {
            if (!info.floating) {
                const sz = centerFit(area);
                cmds.push(Hypr.resize(sz[0], sz[1]));
            }
            cmds.push(Hypr.center());
        } else if (info.floating) {
            const sz = info.size || defaultSize;
            const p = placeRect(z, area, sz[0], sz[1]);
            cmds.push(Hypr.move(p.x, p.y));
        } else {
            const c = cellFor(z, area);
            const g = placeRect(z, area, c.w, c.h);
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
        const nr = Math.min(maxRow, Math.max(0, z.row + dr));
        const nc = Math.min(maxCol, Math.max(0, z.col + dc));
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
                id: panel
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
                    readonly property var scr: panel.modelData
                    readonly property var wa: Screens.workArea(scr, width, height)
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
                        x: Math.round(overlay.wa.x + overlay.wa.w / 2)
                        y: overlay.wa.y
                        width: 1
                        height: overlay.wa.h
                        color: Theme.fg
                        opacity: 0.07
                    }
                    Rectangle {
                        x: overlay.wa.x
                        y: Math.round(overlay.wa.y + overlay.wa.h / 2)
                        width: overlay.wa.w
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
                            if (z.key === "center") {
                                const sz = root.activeFloating ? root.activeSize : root.centerFit(overlay.wa);
                                return root.placeRect(z, overlay.wa, sz[0], sz[1]);
                            }
                            if (root.activeFloating)
                                return root.placeRect(z, overlay.wa, root.activeSize[0], root.activeSize[1]);
                            return root.geomFor(root.selectedIndex, overlay.wa);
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
                            property var pos: root.hintPos(index, overlay.wa)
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
                                onClicked: root.snapAt(hintRoot.index, overlay.wa)
                            }

                            Item {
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
                            root.snapAt(root.selectedIndex, overlay.wa);
                            event.accepted = true;
                            return;
                        }
                        const idx = root.indexOf("qt", event.key);
                        if (idx >= 0) {
                            root.selectedIndex = idx;
                            root.snapAt(idx, overlay.wa);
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
            root.snapAt(idx, Screens.workArea(scr, Screens.widthOf(scr, 1920), Screens.heightOf(scr, 1080)));
            return "ok";
        }
    }
    GlobalShortcut {
        name: "cornersToggle"
        description: "Toggle corners picker"
        onPressed: root.toggle()
    }
}
