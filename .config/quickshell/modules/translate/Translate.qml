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

    readonly property string translateUrl: "https://translate.google.com.eg/?hl=ar&tab=rT1&op=translate"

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
        const url = root.translateUrl + "&sl=" + sl + "&tl=" + tl + "&text=" + encodeURIComponent(t);
        Quickshell.execDetached(["brave-origin", "--app=" + url, "--test-type", "--password-store=basic"]);
        close();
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
