pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: root
    required property var qmenu

    property bool active: false
    property string _prevStyle: "Default"
    property string _prevPrompt: ""
    property string _prevPlaceholder: "Search…"
    readonly property var options: [
        {
            label: "(a) 1800 x 825",
            w: 1800,
            h: 825
        },
        {
            label: "(s) 1600 x 900",
            w: 1600,
            h: 900
        },
        {
            label: "(d) 1280 x 720",
            w: 1280,
            h: 720
        },
        {
            label: "(f) 960 x 600",
            w: 960,
            h: 600
        },
        {
            label: "(g) 840 x 525",
            w: 840,
            h: 525
        },
        {
            label: "(h) 800 x 450",
            w: 800,
            h: 450
        },
        {
            label: "(j) 640 x 360",
            w: 640,
            h: 360
        },
        {
            label: "(k) 480 x 270",
            w: 480,
            h: 270
        },
        {
            label: "(l) 432 x 243",
            w: 432,
            h: 243
        },
        {
            label: "(;) 320 x 180",
            w: 320,
            h: 180
        }
    ]

    function toggle() {
        active ? close() : open();
    }
    function open() {
        if (active)
            return;
        _prevStyle = qmenu.currentStyle;
        _prevPrompt = qmenu.prompt;
        _prevPlaceholder = qmenu.placeholder;
        qmenu.currentStyle = "Oneliner";
        qmenu.prompt = "dimensions:";
        qmenu.placeholder = "";
        qmenu.items = options.map(o => labelFor(o));
        active = true;
        qmenu.open();
    }
    function close() {
        if (!active)
            return;
        active = false;
        if (qmenu.visible)
            qmenu.close();
        qmenu.currentStyle = _prevStyle;
        qmenu.prompt = _prevPrompt;
        qmenu.placeholder = _prevPlaceholder;
    }

    // Presets are authored for 1080p; shrink to fit smaller or scaled monitors.
    function fit(w, h) {
        const scr = Screens.focusedScreen();
        const sw = Screens.widthOf(scr, w);
        const sh = Screens.heightOf(scr, h);
        const k = Math.min(1, (sw - 24) / w, (sh - 24) / h);
        return {
            w: Math.round(w * k),
            h: Math.round(h * k)
        };
    }
    function labelFor(o) {
        const f = fit(o.w, o.h);
        return f.w === o.w && f.h === o.h ? o.label : o.label + " → " + f.w + " x " + f.h;
    }

    function activateAt(idx) {
        close();
        const o = options[idx];
        if (!o)
            return;
        const f = fit(o.w, o.h);
        Hypr.batch([Hypr.floatOn(), Hypr.resize(f.w, f.h), Hypr.center()]);
    }

    Connections {
        target: root.qmenu
        function onAccepted(item, idx) {
            if (root.active)
                root.activateAt(idx);
        }
        function onCancelled() {
            root.close();
        }
        function onVisibleChanged() {
            if (root.active && !root.qmenu.visible)
                root.close();
        }
    }

    IpcHandler {
        target: "resize"
        function toggle(): string {
            root.toggle();
            return root.active ? "open" : "closed";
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
