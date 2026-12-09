pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland

// Screen lookup shared by window-placement modules. Hyprland knows the focused
// monitor; fall back to the first screen when it is unavailable.
QtObject {
    function focusedScreen() {
        const mon = Hyprland.focusedMonitor;
        const list = Quickshell.screens;
        if (mon) {
            for (let i = 0; i < list.length; i++) {
                try {
                    if (Hyprland.monitorFor(list[i]) === mon)
                        return list[i];
                } catch (e) {}
            }
        }
        return list.length > 0 ? list[0] : null;
    }

    function monitorFor(screen) {
        try {
            return Hyprland.monitorFor(screen);
        } catch (e) {
            return null;
        }
    }

    // Logical size first: layer surfaces and hyprctl dispatches share that space,
    // while Hyprland can report physical pixels for scaled outputs.
    function widthOf(screen, fallback) {
        if (screen && screen.width > 0)
            return screen.width;
        const mon = monitorFor(screen);
        return mon && mon.width > 0 ? mon.width : fallback;
    }

    function heightOf(screen, fallback) {
        if (screen && screen.height > 0)
            return screen.height;
        const mon = monitorFor(screen);
        return mon && mon.height > 0 ? mon.height : fallback;
    }
}
