pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// Single source of truth for which wallpaper layer is showing.
//   mode      -> "static" | "live"   (persisted, restored on start)
//   staticPath/livePath -> backed by the ~/Backgrounds links
Scope {
  id: state

  readonly property string home: Quickshell.env("HOME")
  readonly property string liveDir: home + "/Backgrounds/Live"
  readonly property string staticLink: home + "/Backgrounds/active"
  readonly property string liveLink: liveDir + "/active"
  readonly property string stateDir: {
    const x = Quickshell.env("XDG_STATE_HOME")
    return (x && x.length > 0 ? x : home + "/.local/state") + "/quickshell"
  }
  readonly property string modeFile: stateDir + "/wallpaper-mode"

  property string mode: "static"
  property string staticPath: ""
  property string livePath: ""
  // Last wallpaper that was actually persisted (the active link target).
  // Transient previews only move staticPath, never this.
  property string persistedPath: ""
  // A static wallpaper set while live is showing: keep the live layer alive and
  // fade it out over the new image, instead of cutting to the old static one.
  property bool liveHandoff: false
  // The new static image has decoded, so the live layer can start fading out.
  property bool handoffReady: false
  // Keep the static layer visible underneath while a live wallpaper fades in.
  property bool staticHold: false
  // The shell restored a live wallpaper: the static layer shows its cached
  // still until the live layer has it on screen, so a restart paints as fast
  // as a static wallpaper.
  property bool startupLive: false
  property bool skipNextAnimation: true
  // True once the persisted mode and paths have been read, so the correct layer
  // is picked before anything is painted.
  property bool restored: false
  property int _pendingReads: 0
  // Set once something is chosen explicitly; a slow startup read must not clobber it.
  property bool _userModeSet: false
  property bool _userStaticSet: false
  property bool _userLiveSet: false

  // A live mode without a video falls back to the static wallpaper.
  readonly property bool isLiveActive: mode === "live" && livePath !== ""

  function fileUrl(path) {
    if (!path)
      return ""
    return "file://" + path.split("/").map(c => c === "" ? "" : encodeURIComponent(c)).join("/")
  }

  function _skipNext() {
    skipNextAnimation = true
    _resetSkipTimer.restart()
  }

  function _persistMode() {
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/wallpaper-mode\"",
                             "sh", state.stateDir, state.mode])
  }

  function beginLiveHandoff() {
    // Before liveHandoff: the change notifies the static layer synchronously, and
    // it may report the image as ready right away (same path, already decoded).
    handoffReady = false
    liveHandoff = true
    _handoffReadyTimer.restart()
  }

  // Called by the static layer once the replacement image has decoded (or after
  // the fallback timeout): let the live layer fade out over it.
  function completeLiveHandoff() {
    if (!liveHandoff || handoffReady)
      return
    _handoffReadyTimer.stop()
    handoffReady = true
    _handoffEndTimer.restart()
  }

  function _endLiveHandoff() {
    _handoffReadyTimer.stop()
    _handoffEndTimer.stop()
    liveHandoff = false
    handoffReady = false
  }

  function beginLiveEnter() {
    staticHold = true
    _staticHoldTimer.restart()
  }

  function endLiveEnter() {
    _staticHoldTimer.stop()
    staticHold = false
    startupLive = false
  }

  function setStatic(path, animate, persist) {
    if (!path)
      return
    // A live wallpaper may still be fading in over the static layer.
    endLiveEnter()
    // Static over a running live wallpaper: fade the live layer out over the new
    // image, so the old static one never shows.
    const fromLive = isLiveActive
    _userModeSet = true
    _userStaticSet = true
    // Must happen before staticPath changes: the background reads the flag
    // synchronously from onStaticPathChanged.
    if (animate === false || fromLive || liveHandoff)
      _skipNext()
    else
      skipNextAnimation = false
    staticPath = path.startsWith("/") ? path : home + "/Backgrounds/" + path
    // After the path change, so readiness is checked against the new image.
    if (fromLive && animate !== false)
      beginLiveHandoff()
    mode = "static"
    if (persist !== false) {
      persistedPath = state.staticPath
      Quickshell.execDetached(["ln", "-sfnr", state.staticPath, state.staticLink])
      _persistMode()
    }
  }

  function setLive(path, animate, persist) {
    if (!path)
      return
    // Fade in over the static layer while it is still visible.
    const fromStatic = !isLiveActive && staticPath !== ""
    _endLiveHandoff()
    startupLive = false
    _userModeSet = true
    _userLiveSet = true
    if (animate === false)
      _skipNext()
    else
      skipNextAnimation = false
    livePath = path
    // Before the mode flips, so the static layer is never hidden for a frame.
    if (fromStatic && animate !== false)
      beginLiveEnter()
    mode = "live"
    if (persist !== false) {
      Quickshell.execDetached(["ln", "-sfnr", path, state.liveLink])
      _persistMode()
    }
  }

  function setLiveFile(file, animate, persist) {
    if (!file)
      return
    setLive(file.startsWith("/") ? file : liveDir + "/" + file, animate, persist)
  }

  function toggleMode() {
    // Never fall back to a static layer that has nothing to show.
    if (isLiveActive) {
      if (staticPath === "")
        return
      endLiveEnter()
      _userModeSet = true
      // Same handoff as setting a static wallpaper: keep the live layer mounted
      // and fade it out over the static image once that image is on screen.
      beginLiveHandoff()
      mode = "static"
      _persistMode()
      return
    }
    if (livePath === "")
      return
    // Any explicit switch drops the startup still of the restored wallpaper.
    startupLive = false
    if (staticPath !== "")
      beginLiveEnter()
    _endLiveHandoff()
    mode = "live"
    _userModeSet = true
    skipNextAnimation = false
    _persistMode()
  }

  function reload() {
    _pendingReads = 3
    restored = false
    _restoreTimeoutTimer.restart()
    modeProc.running = true
    staticProc.running = true
    liveProc.running = true
  }

  function _readFinished() {
    if (_pendingReads > 0)
      _pendingReads--
    if (_pendingReads === 0) {
      _restoreTimeoutTimer.stop()
      // Restored on a live wallpaper: its still stands in for the video from
      // the first frame the shell paints. Before `restored`, so the static
      // wallpaper never paints behind it.
      if (mode === "live" && livePath !== "") {
        startupLive = true
        beginLiveEnter()
      }
      restored = true
    }
  }

  Component.onCompleted: {
    _resetSkipTimer.restart()
    reload()
  }

  Process {
    id: modeProc
    command: ["cat", state.modeFile]
    stdout: SplitParser {
      onRead: data => {
        if (state._userModeSet)
          return
        const m = data.trim()
        if (m === "live" || m === "static") {
          state.mode = m
          state._skipNext()
        }
      }
    }
    onExited: state._readFinished()
  }

  Process {
    id: staticProc
    command: ["readlink", "-e", state.staticLink]
    stdout: SplitParser {
      onRead: data => {
        if (state._userStaticSet)
          return
        const p = data.trim()
        if (p.length > 0) {
          state.staticPath = p
          state.persistedPath = p
          state._skipNext()
        }
      }
    }
    onExited: state._readFinished()
  }

  Process {
    id: liveProc
    command: ["readlink", "-e", state.liveLink]
    stdout: SplitParser {
      onRead: data => {
        if (state._userLiveSet)
          return
        const p = data.trim()
        if (p.length > 0) {
          state.livePath = p
          state._skipNext()
        }
      }
    }
    onExited: state._readFinished()
  }

  // Never hold the wallpaper layer back for long, even if a read misbehaves.
  Timer {
    id: _restoreTimeoutTimer
    interval: 500
    onTriggered: state.restored = true
  }

  Timer {
    id: _resetSkipTimer
    interval: 750
    onTriggered: state.skipNextAnimation = false
  }

  // Don't hold the live layer forever if the image never reports ready.
  Timer {
    id: _handoffReadyTimer
    interval: 900
    onTriggered: state.completeLiveHandoff()
  }

  // Matches the live layer fade-out before it is torn down.
  Timer {
    id: _handoffEndTimer
    interval: 550
    onTriggered: state._endLiveHandoff()
  }

  // Never keep the static layer held if the live layer cannot show a frame.
  Timer {
    id: _staticHoldTimer
    interval: 3000
    onTriggered: state.endLiveEnter()
  }
}
