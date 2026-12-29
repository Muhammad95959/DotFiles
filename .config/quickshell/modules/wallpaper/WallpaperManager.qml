pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell

import "."

// Random picking and the stable set/preview entry points. State and
// persistence live in WallpaperState; the collection comes from
// WallpaperLibrary. Previews go through the transient overlay there.
Scope {
    id: manager

    property bool _pendingRandom: false

    function setWallpaper(path) {
        WallpaperState.setStatic(path, true, true);
    }
    // Temporary wallpaper: shown now, not restored on the next start.
    function previewWallpaper(path, animate) {
        WallpaperState.setStatic(path, animate !== false, false);
    }

    function setRandomWallpaper() {
        if (!WallpaperLibrary.ready) {
            _pendingRandom = true;
            WallpaperLibrary.reload();
            return;
        }
        const pool = WallpaperLibrary.rootImages.length > 0 ? WallpaperLibrary.rootImages : WallpaperLibrary.images;
        if (pool.length === 0)
            return;
        const cur = WallpaperState.effectiveStaticPath;
        let choices = pool;
        if (pool.length > 1)
            choices = pool.filter(p => p !== cur);
        const pick = choices[Math.floor(Math.random() * choices.length)];
        // Instant and transient: a random pick should never cross-fade and must
        // not become the wallpaper restored on the next start.
        previewWallpaper(pick, false);
    }

    Connections {
        target: WallpaperLibrary
        function onReadyChanged() {
            if (WallpaperLibrary.ready && manager._pendingRandom) {
                manager._pendingRandom = false;
                manager.setRandomWallpaper();
            }
        }
    }
}
