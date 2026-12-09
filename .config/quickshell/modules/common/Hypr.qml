pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell

// Window dispatches are queued into one hyprctl process so multi-step moves
// land atomically and avoid one process spawn per command.
QtObject {
    function dispatch(cmd) {
        return "dispatch " + cmd;
    }
    function batch(cmds) {
        Quickshell.execDetached(["hyprctl", "--batch", cmds.join(";")]);
    }
    function floatOn() {
        return dispatch("hl.dsp.window.float({ action = \"on\" })");
    }
    function resize(w, h) {
        return dispatch("hl.dsp.window.resize({ x = " + Math.round(w) + ", y = " + Math.round(h) + " })");
    }
    function move(x, y) {
        return dispatch("hl.dsp.window.move({ x = " + Math.round(x) + ", y = " + Math.round(y) + " })");
    }
    function center() {
        return dispatch("hl.dsp.window.center()");
    }
}
