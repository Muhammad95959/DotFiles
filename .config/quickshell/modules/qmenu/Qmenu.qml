pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"
import "styles"

Scope {
    id: root
    property bool visible: false
    property string _lastResult: ""
    property string _resultState: "idle"
    property string currentStyle: "Default"
    property string prompt: ""
    property string placeholder: "Search…"
    // True once a caller sets a custom placeholder; open() then keeps it.
    property bool _placeholderSet: false
    property var items: []
    property string query: ""
    property int selectedIndex: 0
    // PageUp/PageDown step size: how many rows the Default list shows at once.
    readonly property int rowsVisible: 6

    // Normalized once per items change, so typing only filters prebuilt strings
    // instead of rebuilding every entry on each keystroke.
    readonly property var normalized: {
        const src = Array.isArray(items) ? items : [];
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const e = norm(src[i]);
            e.sourceIndex = i;
            out.push(e);
        }
        return out;
    }

    readonly property var filtered: {
        const q = String(query || "").toLowerCase().trim();
        const src = normalized;
        if (q === "")
            return src;
        const toks = q.split(/\s+/);
        return src.filter(e => {
            const hay = (e.label + " " + e.detail).toLowerCase();
            for (let t = 0; t < toks.length; t++)
                if (!hay.includes(toks[t]))
                    return false;
            return true;
        });
    }

    signal accepted(var item, int index)
    signal cancelled

    function toggle() {
        visible ? close() : open();
    }
    function _reset() {
        query = "";
        selectedIndex = 0;
    }
    // Callers that want a custom placeholder set it before open(); open() then
    // leaves it alone instead of restoring the default.
    function applyPlaceholder(p) {
        placeholder = p;
        _placeholderSet = true;
    }
    function open() {
        _reset();
        if (!_placeholderSet)
            placeholder = "Search…";
        _placeholderSet = false;
        _resultState = "pending";
        _lastResult = "";
        visible = true;
    }
    // Closing only hides: clearing query/selection here would rebuild the list
    // and move the highlight while the surface is still being torn down.
    function close() {
        if (_resultState === "pending") {
            _resultState = "cancel";
            _lastResult = "";
            ipc.result("__CANCELLED__");
        }
        visible = false;
    }
    function forceClose() {
        visible = false;
    }

    function _parseStr(s) {
        if (!s)
            return "";
        try {
            const parsed = JSON.parse(s);
            if (typeof parsed === "string")
                return parsed;
        } catch (e) {}
        return String(s);
    }
    function _unwrapPrompt(s) {
        let v = _parseStr(s).trim();
        if (v.length >= 2 && ((v[0] === '"' && v[v.length - 1] === '"') || (v[0] === "'" && v[v.length - 1] === "'")))
            v = v.slice(1, -1);
        return v;
    }
    function _parseArray(json) {
        let v = JSON.parse(json);
        if (typeof v === "string") {
            try {
                const v2 = JSON.parse(v);
                if (Array.isArray(v2))
                    v = v2;
            } catch (e2) {}
        }
        return v;
    }
    function norm(e) {
        if (typeof e === "string")
            return {
                label: e,
                detail: "",
                raw: e
            };
        if (e && typeof e === "object") {
            const l = e.label ?? e.name ?? e.title ?? e.text ?? String(e);
            const d = e.detail ?? e.description ?? e.subtitle ?? "";
            return {
                label: String(l),
                detail: String(d),
                raw: e
            };
        }
        return {
            label: String(e),
            detail: "",
            raw: e
        };
    }

    function activateAt(idx) {
        const list = filtered;
        if (idx < 0 || idx >= list.length)
            return;
        const chosen = list[idx];
        _finish(chosen.label, chosen.raw, chosen.sourceIndex);
    }
    function submitFreeText() {
        const t = String(query || "").trim();
        if (t.length === 0)
            return;
        _finish(t, t, -1);
    }
    function acceptCurrent() {
        if (filtered.length > 0)
            activateAt(selectedIndex);
        else
            submitFreeText();
    }
    function _finish(label, item, sourceIndex) {
        if (!visible)
            return;
        _lastResult = label;
        _resultState = "ok";
        accepted(item, sourceIndex);
        forceClose();
        ipc.result(label);
    }

    function move(delta) {
        selectedIndex = Nav.wrap(filtered.length, selectedIndex, delta);
    }
    function moveNoWrap(delta) {
        selectedIndex = Nav.clamp(filtered.length, selectedIndex, delta);
    }
    function pageMove(dir) {
        selectedIndex = Nav.page(filtered.length, selectedIndex, 1, rowsVisible, dir);
    }

    // One key map for both styles. `horizontal` swaps the arrow axis for the
    // side-scrolling Oneliner list; `inputOnly` leaves arrows to the text caret.
    function handleKey(event, horizontal, inputOnly) {
        switch (event.key) {
        case Qt.Key_Escape:
            cancelled();
            close();
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            acceptCurrent();
            return true;
        case Qt.Key_Tab:
            move((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
            return true;
        case Qt.Key_Backtab:
            move(-1);
            return true;
        }
        if (inputOnly)
            return false;
        switch (event.key) {
        case Qt.Key_Up:
            moveNoWrap(-1);
            return true;
        case Qt.Key_Down:
            moveNoWrap(1);
            return true;
        case Qt.Key_Left:
            if (!horizontal)
                return false;
            moveNoWrap(-1);
            return true;
        case Qt.Key_Right:
            if (!horizontal)
                return false;
            moveNoWrap(1);
            return true;
        case Qt.Key_PageUp:
            pageMove(-1);
            return true;
        case Qt.Key_PageDown:
            pageMove(1);
            return true;
        }
        return false;
    }

    onQueryChanged: selectedIndex = 0
    onItemsChanged: if (selectedIndex >= filtered.length)
        selectedIndex = Math.max(0, filtered.length - 1)

    LazyLoader {
        active: root.visible && root.currentStyle === "Default"
        Variants {
            model: Quickshell.screens
            Default {
                qmenuRoot: root
            }
        }
    }

    LazyLoader {
        active: root.visible && root.currentStyle === "Oneliner"
        Variants {
            model: Quickshell.screens
            Oneliner {
                qmenuRoot: root
            }
        }
    }

    IpcHandler {
        id: ipc
        target: "qmenu"
        // Lets `qmenu` block on the selection instead of polling getResult.
        signal result(string value)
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
        function setPrompt(p: string): string {
            root.prompt = root._unwrapPrompt(p);
            return "ok";
        }
        function setPlaceholder(p: string): string {
            root.applyPlaceholder(root._unwrapPrompt(p));
            return "ok";
        }
        function setStyle(s: string): string {
            try {
                let v = root._parseStr(s);
                if (!/^[A-Za-z0-9_]+$/.test(v))
                    v = "Default";
                root.currentStyle = v;
                return "ok " + v;
            } catch (e) {
                return "err " + e;
            }
        }
        function setItems(json: string): string {
            try {
                const v = root._parseArray(json);
                if (!Array.isArray(v))
                    return "err not array got " + typeof v + ":" + String(v).slice(0, 60);
                root.items = v;
                return "ok " + v.length;
            } catch (e) {
                return "err " + e;
            }
        }
        function openWith(json: string, promptStr: string): string {
            try {
                if (promptStr && String(promptStr).trim().length > 0)
                    root.prompt = root._unwrapPrompt(promptStr);
                const v = root._parseArray(json);
                if (!Array.isArray(v))
                    return "err not array got " + typeof v + ":" + String(v).slice(0, 60);
                root.items = v;
                root.open();
                return "ok " + v.length;
            } catch (e) {
                return "err " + e;
            }
        }
        function getResult(): string {
            if (root._resultState === "pending")
                return "__PENDING__";
            if (root._resultState === "ok") {
                const r = root._lastResult;
                root._resultState = "idle";
                root._lastResult = "";
                return r;
            }
            if (root._resultState === "cancel") {
                root._resultState = "idle";
                root._lastResult = "";
                return "__CANCELLED__";
            }
            return "__PENDING__";
        }
        function clearResult(): string {
            root._resultState = "idle";
            root._lastResult = "";
            return "ok";
        }
        function isPending(): string {
            return root._resultState === "pending" ? "1" : "0";
        }
    }
    GlobalShortcut {
        name: "qmenuToggle"
        description: "Toggle qmenu"
        onPressed: root.toggle()
    }
}
