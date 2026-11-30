pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// Cached first frames of live wallpapers. A switch can show the still at once
// while the video loads, then hand over to the video without a visual jump.
Scope {
  id: frames

  readonly property string home: Quickshell.env("HOME")
  readonly property string liveDir: home + "/Backgrounds/Live"
  readonly property string cacheDir: {
    const x = Quickshell.env("XDG_CACHE_HOME")
    return (x && x.length > 0 ? x : home + "/.cache") + "/quickshell/live-frames"
  }

  // video path -> true once the still is on disk
  property var ready: ({})
  property var failed: ({})
  // Names of the stills already on disk from a previous run, so a restart can
  // show one immediately instead of waiting for the extraction queue.
  property var cachedNames: ({})
  // Bumped whenever a still becomes available (or extraction fails), so
  // callers can retry a switch that was waiting on one.
  property int revision: 0

  property var _queue: []
  property string _active: ""

  function framePath(videoPath) {
    if (!videoPath)
      return ""
    return cacheDir + "/" + encodeURIComponent(videoPath) + ".jpg"
  }

  // Path of the still if it exists already, otherwise "".
  function frameFor(videoPath) {
    if (!videoPath)
      return ""
    if (ready[videoPath])
      return framePath(videoPath)
    const name = encodeURIComponent(videoPath) + ".jpg"
    if (cachedNames[name])
      return framePath(videoPath)
    return ""
  }

  function failedFor(videoPath) {
    return failed[videoPath] === true
  }

  // Forces the singleton to load (and start warming the cache) even while the
  // live layer is not mounted.
  function warm() {}

  // `priority` puts the video at the front of the queue (the wallpaper being
  // restored at startup, instead of waiting for the warm-up pass).
  function ensure(videoPath, priority) {
    if (!videoPath)
      return
    if (ready[videoPath] || failed[videoPath])
      return
    if (_active === videoPath || _queue.indexOf(videoPath) !== -1)
      return
    if (priority)
      _queue.unshift(videoPath)
    else
      _queue.push(videoPath)
    _pump()
  }

  function _mark(map, videoPath) {
    const next = Object.assign({}, map)
    next[videoPath] = true
    return next
  }

  function _pump() {
    if (_active !== "" || _queue.length === 0)
      return
    _active = _queue.shift()
    extractProc.command = ["sh", "-c",
      "mkdir -p \"$2\" && { [ -s \"$3\" ] && [ ! \"$1\" -nt \"$3\" ] || ffmpeg -nostdin -y -loglevel error -i \"$1\" -frames:v 1 -update 1 -q:v 2 \"$3\" >/dev/null 2>&1; }; [ -s \"$3\" ] && echo ok || echo fail",
      "sh", _active, cacheDir, framePath(_active)]
    extractProc.running = true
  }

  Process {
    id: extractProc
    stdout: SplitParser {
      onRead: data => {
        const path = frames._active
        if (data.trim() === "ok")
          frames.ready = frames._mark(frames.ready, path)
        else
          frames.failed = frames._mark(frames.failed, path)
        frames._active = ""
        frames.revision++
        frames._pump()
      }
    }
  }

  // Warm the cache for every existing live wallpaper.
  Process {
    id: scanProc
    command: ["sh", "-c", "find \"$1\" -maxdepth 1 -type f \\( -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.avi' -o -iname '*.gif' \\) -print 2>/dev/null", "sh", frames.liveDir]
    stdout: SplitParser {
      onRead: data => {
        const p = data.trim()
        if (p.length > 0)
          frames.ensure(p)
      }
    }
  }

  // Stills left over from a previous run: no need to re-run ffmpeg for them.
  Process {
    id: cacheProc
    command: ["sh", "-c", "ls -1 \"$1\" 2>/dev/null", "sh", frames.cacheDir]
    stdout: SplitParser {
      onRead: data => {
        const name = data.trim()
        if (name.length === 0 || !name.endsWith(".jpg"))
          return
        const next = Object.assign({}, frames.cachedNames)
        next[name] = true
        frames.cachedNames = next
      }
    }
  }

  Component.onCompleted: {
    cacheProc.running = true
    scanProc.running = true
  }
}
