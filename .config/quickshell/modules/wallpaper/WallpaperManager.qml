pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

import "../common"

// Static wallpapers. State and persistence live in WallpaperState;
// this is the public API used by the chooser and IPC.
Scope {
  id: manager

  // Persisted wallpaper, not the transient preview currently on screen.
  readonly property string startupPath: WallpaperState.persistedPath !== ""
    ? WallpaperState.persistedPath
    : WallpaperState.staticPath

  // Scanned once, then kept for random picks (refreshed on each pick).
  property var wallpapers: []
  property bool _scanning: false
  property bool _pendingRandom: false
  property string _scanAccum: ""

  function setWallpaper(path) { WallpaperState.setStatic(path, true) }
  // Temporary wallpaper: shown now, not restored on the next start.
  function previewWallpaper(path, animate) { WallpaperState.setStatic(path, animate !== false, false) }

  function refreshWallpapers() {
    if (_scanning)
      return
    _scanAccum = ""
    _scanning = true
    scanProc.running = true
  }

  function setRandomWallpaper() {
    // Picking needs the list; only the first call after startup waits for it.
    if (wallpapers.length === 0) {
      _pendingRandom = true
      refreshWallpapers()
      return
    }
    _pickRandom()
    refreshWallpapers()
  }

  function _pickRandom() {
    const cur = WallpaperState.staticPath
    let pool = wallpapers
    if (pool.length > 1)
      pool = pool.filter(p => p !== cur)
    if (pool.length === 0)
      return
    const pick = pool[Math.floor(Math.random() * pool.length)]
    // Instant swap: a random pick should not cross-fade.
    previewWallpaper(pick, false)
  }

  Process {
    id: scanProc
    command: ["sh", "-c", "find \"$HOME/Backgrounds\" -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | sort -u"]
    stdout: SplitParser {
      onRead: data => {
        const p = data.trim()
        if (p.length > 0)
          manager._scanAccum += p + "\n"
      }
    }
    onExited: {
      manager._scanning = false
      const raw = manager._scanAccum.split("\n").map(s => s.trim()).filter(s => s.length > 0)
      manager.wallpapers = [...new Set(raw)]
      if (manager._pendingRandom) {
        manager._pendingRandom = false
        manager._pickRandom()
      }
    }
  }
}
