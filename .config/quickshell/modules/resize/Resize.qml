pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: root

    // ── Sizes ──────────────────────────────────────────────────────────
    // Single source of truth for the resize presets. Edit sizes (and their
    // keys) here only; frames, hint chips, readout, keyboard and IPC all
    // derive from this list.
    readonly property var options: [
        { w: 1800, h: 825, hint: "a", key: Qt.Key_A },
        { w: 1600, h: 900, hint: "s", key: Qt.Key_S },
        { w: 1280, h: 720, hint: "d", key: Qt.Key_D },
        { w: 960, h: 600, hint: "f", key: Qt.Key_F },
        { w: 840, h: 525, hint: "g", key: Qt.Key_G },
        { w: 800, h: 450, hint: "h", key: Qt.Key_H },
        { w: 640, h: 360, hint: "j", key: Qt.Key_J },
        { w: 480, h: 270, hint: "k", key: Qt.Key_K },
        { w: 432, h: 243, hint: "l", key: Qt.Key_L },
        { w: 320, h: 180, hint: ";", key: Qt.Key_Semicolon }
    ]

    property bool visible: false
    property int selectedIndex: -1
    property var _screen: null

    function toggle() {
        visible ? close() : open();
    }
    function open() {
        if (visible)
            return;
        _screen = Screens.focusedScreen();
        selectedIndex = -1;
        visible = true;
    }
    function close() {
        visible = false;
    }

    // Screen-local work area: reserved space (the bar) is excluded, and the
    // coordinates are relative to the overlay, which covers one screen.
    function workArea(scr, fallbackW, fallbackH) {
        const mon = Screens.monitorFor(scr);
        const r = mon && mon.lastIpcObject ? mon.lastIpcObject.reserved : null;
        const ok = r && r.length === 4;
        const left = ok ? r[0] : 0;
        const top = ok ? r[1] : 0;
        const right = ok ? r[2] : 0;
        const bottom = ok ? r[3] : 0;
        const sw = Screens.widthOf(scr, fallbackW || 0);
        const sh = Screens.heightOf(scr, fallbackH || 0);
        return {
            x: left,
            y: top,
            w: Math.max(1, sw - left - right),
            h: Math.max(1, sh - top - bottom)
        };
    }

    // Presets are authored for 1080p; oversized ones shrink to keep a small
    // inset inside the work area. `area` lets callers reuse an existing lookup.
    function fit(w, h, area) {
        const a = area || workArea(_screen || Screens.focusedScreen(), w, h);
        const inset = 12;
        const k = Math.min(1, (a.w - inset * 2) / w, (a.h - inset * 2) / h);
        return {
            w: Math.max(1, Math.round(w * k)),
            h: Math.max(1, Math.round(h * k))
        };
    }
    function readoutText(o) {
        const f = fit(o.w, o.h);
        const base = o.w + " × " + o.h;
        return f.w === o.w && f.h === o.h ? base : base + "  →  " + f.w + " × " + f.h;
    }

    function activateAt(idx) {
        const o = options[idx];
        if (!o)
            return;
        close();
        const f = fit(o.w, o.h);
        Hypr.batch([Hypr.floatOn(), Hypr.resize(f.w, f.h), Hypr.center()]);
    }

    function step(delta) {
        const n = options.length;
        if (n === 0)
            return;
        if (selectedIndex < 0) {
            selectedIndex = delta < 0 ? n - 1 : 0;
            return;
        }
        selectedIndex = Math.max(0, Math.min(n - 1, selectedIndex + delta));
    }
    function handleKey(event) {
        if (!event)
            return;
        if (event.key === Qt.Key_Escape) {
            close();
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            if (selectedIndex >= 0)
                activateAt(selectedIndex);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
            step(-1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
            step(1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Home) {
            selectedIndex = 0;
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_End) {
            selectedIndex = options.length - 1;
            event.accepted = true;
            return;
        }
        for (let i = 0; i < options.length; i++) {
            if (options[i].key === event.key) {
                selectedIndex = i;
                activateAt(i);
                event.accepted = true;
                return;
            }
        }
    }

    LazyLoader {
        active: root.visible && root._screen !== null

        Modal {
            screen: root._screen
            visible: root.visible
            namespace: "quickshell-resize"
            onDismissed: root.close()

            Item {
                id: stage
                anchors.fill: parent
                focus: true

                readonly property var area: root.workArea(root._screen, width, height)
                readonly property int chipW: 26
                readonly property int chipH: 22

                // Every frame is the exact size and position the window will
                // take after activation, centered inside the work area.
                readonly property var rects: {
                    const out = [];
                    for (let i = 0; i < root.options.length; i++) {
                        const o = root.options[i];
                        const f = root.fit(o.w, o.h, area);
                        out.push({
                            x: Math.round(area.x + (area.w - f.w) / 2),
                            y: Math.round(area.y + (area.h - f.h) / 2),
                            w: f.w,
                            h: f.h
                        });
                    }
                    return out;
                }

                // Key chips straddle each frame's top border. Frames may
                // overlap, so colliding chips slide right until they clear.
                readonly property var hintRects: {
                    const pad = 6;
                    const maxX = area.x + area.w - chipW - 4;
                    const out = [];
                    for (let i = 0; i < rects.length; i++) {
                        const r = rects[i];
                        let x = r.x + 12;
                        let y = Math.max(area.y + 2, r.y - chipH / 2);
                        y = Math.min(y, area.y + area.h - chipH - 2);
                        for (let guard = 0; guard < 32; guard++) {
                            let hit = null;
                            for (let j = 0; j < out.length; j++) {
                                const p = out[j];
                                if (x < p.x + chipW + pad && x + chipW + pad > p.x && y < p.y + chipH + pad && y + chipH + pad > p.y) {
                                    hit = p;
                                    break;
                                }
                            }
                            if (!hit)
                                break;
                            x = hit.x + chipW + pad;
                        }
                        out.push({
                            x: Math.min(x, maxX),
                            y: y
                        });
                    }
                    return out;
                }

                Keys.onPressed: event => root.handleKey(event)

                Repeater {
                    model: root.options

                    delegate: Rectangle {
                        id: frame
                        required property int index

                        readonly property var r: stage.rects[index]
                        readonly property bool sel: root.selectedIndex === index

                        x: r.x
                        y: r.y
                        width: r.w
                        height: r.h
                        radius: Theme.radiusLg
                        color: sel ? Qt.alpha(Theme.accent, 0.07) : "transparent"
                        border.color: sel ? Theme.accent : Qt.alpha(Theme.fg, 0.25)
                        border.width: sel ? 2 : 1

                        Behavior on color {
                            ColorAnimation {
                                duration: 100
                            }
                        }
                        Behavior on border.color {
                            ColorAnimation {
                                duration: 100
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = frame.index
                            onPositionChanged: root.selectedIndex = frame.index
                            onClicked: root.activateAt(frame.index)
                        }
                    }
                }

                Repeater {
                    model: root.options

                    delegate: Rectangle {
                        id: chip
                        required property var modelData
                        required property int index

                        readonly property var r: stage.hintRects[index]
                        readonly property bool sel: root.selectedIndex === index

                        x: r.x
                        y: r.y
                        z: 2
                        width: stage.chipW
                        height: stage.chipH
                        radius: 5
                        color: sel ? Theme.accent : Theme.bg
                        border.color: sel ? Theme.accent : Qt.alpha(Theme.fg, 0.35)
                        border.width: 1

                        Behavior on color {
                            ColorAnimation {
                                duration: 100
                            }
                        }
                        Behavior on border.color {
                            ColorAnimation {
                                duration: 100
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: chip.modelData.hint
                            color: chip.sel ? Theme.bg : Theme.fg
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            font.bold: true
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = chip.index
                            onPositionChanged: root.selectedIndex = chip.index
                            onClicked: root.activateAt(chip.index)
                        }
                    }
                }

                Rectangle {
                    x: Math.round(stage.area.x + (stage.area.w - width) / 2)
                    y: Math.round(stage.area.y + (stage.area.h - height) / 2)
                    z: 3
                    visible: root.selectedIndex >= 0
                    width: readoutText.implicitWidth + 20
                    height: readoutText.implicitHeight + 10
                    radius: 6
                    color: Qt.alpha(Theme.bg, 0.85)
                    border.color: Theme.border
                    border.width: 1

                    Text {
                        id: readoutText
                        anchors.centerIn: parent
                        text: root.selectedIndex >= 0 ? root.readoutText(root.options[root.selectedIndex]) : ""
                        color: Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 12
                        font.bold: true
                    }
                }

                Component.onCompleted: forceActiveFocus()
            }
        }
    }

    IpcHandler {
        target: "resize"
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
        name: "resizeToggle"
        description: "Toggle resize picker"
        onPressed: root.toggle()
    }
}
