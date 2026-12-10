pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland

import "."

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

    // Usable area of a screen in screen-local logical pixels: the screen minus
    // whatever layer surfaces reserve. The bar can sit on any edge, so all four
    // reservations are honoured; without monitor data only the bar is assumed.
    function workArea(screen, fallbackW, fallbackH) {
        const mon = monitorFor(screen);
        const r = mon && mon.lastIpcObject ? mon.lastIpcObject.reserved : null;
        const ok = r && r.length === 4;
        const sw = widthOf(screen, fallbackW || 0);
        const sh = heightOf(screen, fallbackH || 0);
        const left = ok ? r[0] : 0;
        const top = ok ? r[1] : Theme.barHeight;
        const right = ok ? r[2] : 0;
        const bottom = ok ? r[3] : 0;
        return {
            x: left,
            y: top,
            w: Math.max(1, sw - left - right),
            h: Math.max(1, sh - top - bottom)
        };
    }
}
