pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../launcher/logic/match.js" as Match

Scope {
    id: root
    required property var qmenu

    property bool active: false
    property string _prevStyle: "Default"
    property string _prevPrompt: ""

    readonly property string cdpScript: Quickshell.shellDir + "/modules/translate/translate-cdp.sh"

    function toggle() {
        active ? close() : open();
    }
    function open() {
        _prevStyle = qmenu.currentStyle;
        _prevPrompt = qmenu.prompt;
        qmenu.currentStyle = "Oneliner";
        qmenu.prompt = "Translate:";
        qmenu.applyPlaceholder("Translate · Auto AR ↔ EN");
        qmenu.items = [];
        active = true;
        qmenu.open();
    }
    function close() {
        if (!active)
            return;
        if (qmenu.visible)
            qmenu.close();
        _restore();
    }
    // qmenu is shared: leave it exactly as another module left it.
    function _restore() {
        if (!active)
            return;
        active = false;
        qmenu.currentStyle = _prevStyle;
        qmenu.prompt = _prevPrompt;
    }
    function doTranslate(text) {
        const t = String(text ?? "").trim();
        if (t.length === 0) {
            close();
            return;
        }
        const sl = Match.isArabic(t) ? "ar" : "en";
        const tl = sl === "ar" ? "en" : "ar";
        cdp.text = t;
        cdp.source = sl;
        cdp.target = tl;
        if (cdp.running)
            cdp.queued = true;
        else
            cdp.running = true;
        close();
    }

    // Keeps one window: the script clears and refills the open page over the
    // DevTools protocol, launches the window when there is nothing to fill, and
    // pulls it onto the current workspace.
    Process {
        id: cdp
        property string text
        property string source
        property string target
        property bool queued: false
        command: ["bash", root.cdpScript, cdp.text, cdp.source, cdp.target]
        onExited: {
            if (cdp.queued) {
                cdp.queued = false;
                cdp.running = true;
            }
        }
    }

    Connections {
        target: root.qmenu
        function onAccepted(item) {
            if (root.active)
                root.doTranslate(item);
        }
        function onVisibleChanged() {
            if (!root.qmenu.visible)
                root._restore();
        }
    }

    IpcHandler {
        target: "translate"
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
        name: "translateToggle"
        description: "Toggle translate"
        onPressed: root.toggle()
    }
}
