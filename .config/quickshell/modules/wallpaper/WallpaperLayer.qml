pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

import "."
import "../common"

// One always-mapped background layer per screen. It owns the whole visual
// state (static image, cached live still, video) and sequences transitions
// locally, so there are no cross-surface handshakes.
//
// Nothing here polls: Hyprland events update the toplevel model and a
// debounced refresh fills in the few values (floating) without a dedicated
// property. Everything else is driven by WallpaperState.revision.
Scope {
  id: root

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      const n = event.name
      if (n === "openwindow" || n === "closewindow" || n === "movewindowv2" ||
          n === "fullscreen" || n === "workspacev2" || n === "focusedmon" ||
          n === "moveworkspacev2" || n === "changefloatingmode" || n === "togglegroup")
        refreshTimer.restart()
    }
  }

  Timer {
    id: refreshTimer
    interval: 120
    onTriggered: Hyprland.refreshToplevels()
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: win
      required property var modelData
      screen: modelData

      // The layer is always mapped, so a transition never races a new surface.
      color: Theme.bg
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Background
      anchors { top: true; bottom: true; left: true; right: true }

      // What this screen is currently showing.
      property string stillPath: ""
      property string incomingPath: ""
      property string videoPath: ""
      property string videoShown: ""
      property string posterPath: ""
      property bool enteringLive: false
      property bool transitionAnimate: true
      property bool started: false
      property bool _applied: false

      // ── per-screen auto-pause ─────────────────────────────────────────
      readonly property var hyprMonitor: {
        const list = Hyprland.monitors.values
        for (let i = 0; i < list.length; i++)
          if (list[i].name === win.screen.name)
            return list[i]
        return null
      }
      readonly property var activeWorkspace: hyprMonitor ? hyprMonitor.activeWorkspace : null
      readonly property bool autoPaused: {
        if (!WallpaperState.isLiveActive)
          return false
        const ws = activeWorkspace
        if (!ws)
          return false
        if (ws.hasFullscreen)
          return true
        const tops = Hyprland.toplevels.values
        for (let i = 0; i < tops.length; i++) {
          const t = tops[i]
          if (!t.workspace || t.workspace.id !== ws.id)
            continue
          if (t.monitor && hyprMonitor && t.monitor.name !== hyprMonitor.name)
            continue
          const o = t.lastIpcObject
          if (!o)
            continue
          if (!o.floating || (o.fullscreen && o.fullscreen !== 0))
            return true
        }
        return false
      }

      // ── transition helpers ────────────────────────────────────────────
      function _clearStill() {
        stillFade.stop()
        still.source = ""
        stillPath = ""
        still.opacity = 1
      }

      function _clearPoster() {
        posterIn.stop()
        posterFade.stop()
        poster.opacity = 0
        poster.source = ""
        posterPath = ""
      }

      function _showPoster(path, animate) {
        const frame = WallpaperFrames.stillFor(path)
        if (frame === "") {
          WallpaperFrames.ensure(path, true)
          return false
        }
        posterIn.stop()
        posterFade.stop()
        const url = WallpaperState.fileUrl(frame)
        if (String(poster.source) !== url)
          poster.opacity = 0
        poster.source = url
        posterPath = path
        if (animate) {
          posterIn.from = poster.opacity
          posterIn.restart()
        } else {
          poster.opacity = 1
        }
        return true
      }

      function _hidePoster(animate) {
        posterPath = ""
        posterIn.stop()
        posterFade.stop()
        if (!animate || poster.opacity === 0) {
          poster.opacity = 0
          poster.source = ""
          return
        }
        posterFade.from = poster.opacity
        posterFade.restart()
      }

      function _cancelIncoming() {
        incomingFade.stop()
        incoming.opacity = 0
        incoming.source = ""
        incomingPath = ""
      }

      function _endLive() {
        enteringLive = false
        watchdog.stop()
        videoShown = ""
        if (videoPath !== "")
          videoPath = ""
      }

      function _showStillNow(path) {
        incomingFade.stop()
        stillFade.stop()
        stillReveal.stop()
        incoming.opacity = 0
        incoming.source = ""
        incomingPath = ""
        still.opacity = 1
        still.source = WallpaperState.fileUrl(path)
        stillPath = path
      }

      function _startIncoming(animate) {
        if (incoming.source === "" || incomingPath === "")
          return
        if (incomingFade.running)
          return
        if (!animate) {
          // No fade, but never blank the screen while the image decodes.
          if (incoming.status === Image.Ready) {
            incomingFade.stop()
            incoming.opacity = 1
            _promoteIncoming()
          }
          return
        }
        incomingFade.duration = videoPath !== "" ? 400 : 320
        incomingFade.from = incoming.opacity
        incomingFade.restart()
      }

      // Keep the incoming image on top until the base finally has the same
      // picture, so switching Image.source can never blank the screen.
      function _promoteIncoming(instant) {
        if (incoming.source === "")
          return
        incomingFade.stop()
        if (instant)
          incoming.opacity = 1
        stillFade.stop()
        stillReveal.stop()
        still.opacity = 1
        still.source = incoming.source
        stillPath = incomingPath
        incomingPath = ""
        Qt.callLater(win._checkPromotion)
      }

      function _checkPromotion() {
        if (incoming.source === "")
          return
        if (incomingPath !== "" || stillPath === "")
          return
        if (String(still.source) !== String(incoming.source))
          return
        if (still.status !== Image.Ready)
          return
        _finishIncoming()
      }

      function _finishIncoming() {
        if (incoming.source === "" || incomingPath !== "")
          return
        incomingFade.stop()
        incoming.opacity = 0
        incoming.source = ""
        _clearPoster()
        _endLive()
      }

      // ── static wallpaper ──────────────────────────────────────────────
      function applyStatic(path, animate) {
        if (!path) {
          _clearStill()
          _clearPoster()
          _endLive()
          return
        }
        transitionAnimate = animate
        incomingFade.stop()
        stillFade.stop()
        stillReveal.stop()
        if (path === stillPath) {
          // Toggled back from live: bring the existing still back, no reload.
          _cancelIncoming()
          if (videoPath !== "") {
            _clearPoster()
            if (animate) {
              stillReveal.from = still.opacity
              stillReveal.restart()
            } else {
              still.opacity = 1
              _endLive()
            }
          }
          return
        }
        if (path === incomingPath && incoming.source !== "")
          return
        incomingPath = path
        incomingFade.stop()
        incoming.opacity = 0
        incoming.source = WallpaperState.fileUrl(path)
        _startIncoming(animate)
      }

      // ── live wallpaper ────────────────────────────────────────────────
      function applyLive(path, animate) {
        if (!path)
          return
        transitionAnimate = animate
        if (path === videoShown && posterPath === "")
          return
        if (path === videoPath) {
          if (videoShown === "" && posterPath === "" && stillPath === "")
            _showPoster(path, false)
          return
        }
        _cancelIncoming()
        stillReveal.stop()
        stillFade.stop()
        if (stillPath !== "" && still.opacity < 1)
          still.opacity = 1
        videoPath = path
        if (stillPath !== "" && videoShown === "") {
          // Fade the static wallpaper out once the video has a frame.
          enteringLive = true
          watchdog.restart()
        } else if (videoShown !== "") {
          // Live -> live: fade the new still over the running video.
          _showPoster(path, animate)
        } else {
          // Startup: paint the cached still before the video exists.
          _showPoster(path, false)
        }
      }

      function _onFirstFrame() {
        watchdog.stop()
        videoShown = videoPath
        if (enteringLive) {
          enteringLive = false
          if (stillPath !== "") {
            if (transitionAnimate) {
              stillFade.from = still.opacity
              stillFade.restart()
            } else {
              _clearStill()
            }
          }
        }
        if (posterPath !== "")
          _hidePoster(true)
      }

      function _onFramesRevision() {
        // A still that was being extracted when the video started can fill
        // the screen now, as long as the video has not painted yet.
        if (videoPath !== "" && videoShown === "" && posterPath === "" && !enteringLive)
          _showPoster(videoPath, false)
      }

      function sync() {
        if (!WallpaperState.restored)
          return
        const live = WallpaperState.isLiveActive
        if (live && !WallpaperFrames.indexed)
          return
        const animate = WallpaperState.animate && _applied
        if (!live && !_applied && WallpaperState.staticPath !== "") {
          // First paint after a restart: no transition, just show it.
          _applied = true
          _showStillNow(WallpaperState.staticPath)
          return
        }
        _applied = true
        if (live)
          applyLive(WallpaperState.livePath, animate)
        else
          applyStatic(WallpaperState.staticPath, animate)
      }

      Component.onCompleted: {
        sync()
        startTimer.restart()
      }

      Timer {
        id: startTimer
        interval: 300
        onTriggered: win.started = true
      }

      Timer {
        id: watchdog
        interval: 3000
        onTriggered: {
          win.enteringLive = false
          if (win.stillPath !== "")
            win._clearStill()
        }
      }

      // ── signals ───────────────────────────────────────────────────────
      Connections {
        target: WallpaperState
        function onRevisionChanged() { win.sync() }
        function onRestoredChanged() { win.sync() }
      }

      Connections {
        target: WallpaperFrames
        function onIndexedChanged() { win.sync() }
        function onRevisionChanged() { win._onFramesRevision() }
      }

      Image {
        id: still
        z: 1
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        sourceSize.width: win.screen ? win.screen.width : 1920
        sourceSize.height: win.screen ? win.screen.height : 1080
        onStatusChanged: win._checkPromotion()
      }

      Image {
        id: incoming
        z: 2
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        opacity: 0
        sourceSize.width: win.screen ? win.screen.width : 1920
        sourceSize.height: win.screen ? win.screen.height : 1080
        onStatusChanged: {
          if (status === Image.Ready) {
            win._startIncoming(win.transitionAnimate)
          } else if (status === Image.Error && win.incomingPath !== "") {
            win._cancelIncoming()
          }
        }
      }

      Image {
        id: poster
        z: 3
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        opacity: 0
        sourceSize.width: win.screen ? win.screen.width : 1920
        sourceSize.height: win.screen ? win.screen.height : 1080
      }

      Loader {
        id: videoLoader
        z: 0
        anchors.fill: parent
        active: win.started && win.videoPath !== ""
        sourceComponent: Component {
          VideoStage {
            source: win.videoPath
            paused: win.autoPaused
            onFirstFrame: win._onFirstFrame()
          }
        }
      }

      // ── animations ────────────────────────────────────────────────────
      NumberAnimation {
        id: incomingFade
        target: incoming
        property: "opacity"
        to: 1
        duration: 400
        easing.type: Easing.InOutCubic
        onFinished: win._promoteIncoming()
      }

      NumberAnimation {
        id: stillFade
        target: still
        property: "opacity"
        to: 0
        duration: 300
        easing.type: Easing.InOutCubic
        onFinished: win._clearStill()
      }

      NumberAnimation {
        id: stillReveal
        target: still
        property: "opacity"
        to: 1
        duration: 200
        easing.type: Easing.InOutCubic
        onFinished: win._endLive()
      }

      NumberAnimation {
        id: posterIn
        target: poster
        property: "opacity"
        to: 1
        duration: 200
        easing.type: Easing.InOutCubic
      }

      NumberAnimation {
        id: posterFade
        target: poster
        property: "opacity"
        to: 0
        duration: 180
        easing.type: Easing.InOutCubic
        onFinished: {
          poster.opacity = 0
          poster.source = ""
        }
      }
    }
  }
}
