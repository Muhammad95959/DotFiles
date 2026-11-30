pragma ComponentBehavior: Bound
import QtQuick
import QtMultimedia

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

import "../common"
import "."

Scope {
  id: root
  // Set once the shell has painted; the video layer waits for it.
  property bool started: false
  // Auto-pause state is shared by every screen, so it is polled once here.
  property bool holdPlay: false
  // Static wallpaper taking over: keep this layer mounted and fade it out over
  // the new image once that image has decoded.
  readonly property bool liveHandoff: WallpaperState.liveHandoff
  readonly property bool handoffFade: WallpaperState.liveHandoff && WallpaperState.handoffReady
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1

  Timer {
    interval: 1000
    running: WallpaperState.isLiveActive
    repeat: true
    onTriggered: clientsProc.running = true
  }

  Process {
    id: clientsProc
    property string _out: ""
    command: ["hyprctl", "-j", "clients"]
    stdout: SplitParser { onRead: data => clientsProc._out += data + "\n" }
    onExited: {
      const raw = clientsProc._out
      clientsProc._out = ""
      let pause = false
      try {
        const list = JSON.parse(raw)
        const ws = root.focusedWorkspaceId
        for (let i = 0; ws >= 0 && i < list.length; i++) {
          const c = list[i]
          if (!c.workspace || c.workspace.id !== ws)
            continue
          if (!c.floating || c.fullscreen !== 0) {
            pause = true
            break
          }
        }
      } catch (e) {}
      root.holdPlay = pause
    }
  }

  // Poll immediately (instead of up to 1s later) whenever the live layer comes back.
  Connections {
    target: WallpaperState
    function onIsLiveActiveChanged() {
      if (!WallpaperState.isLiveActive)
        return
      root.holdPlay = false
      clientsProc.running = true
    }
  }

  LazyLoader {
    active: root.started && (WallpaperState.isLiveActive || root.liveHandoff)
    Variants {
      model: Quickshell.screens
      PanelWindow {
        id: win
        required property var modelData
        screen: modelData
        visible: true
        // Transparent so the layer appears without a colour jump; the still or
        // the first decoded video frame fades in on top of it.
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Bottom
        anchors { top: true; bottom: true; left: true; right: true }

        Item {
          id: stage
          anchors.fill: parent
          // Fade the whole layer out when a static wallpaper takes over.
          opacity: root.handoffFade ? 0 : 1
          Behavior on opacity { NumberAnimation { duration: 500; easing.type: Easing.InOutCubic } }

          // Mirrors the scope-wide auto-pause state.
          readonly property bool holdPlay: root.holdPlay

          // Path we are switching to, path whose still is on screen, and path
          // of the video that is on screen.
          property string targetPath: ""
          property string stillPath: ""
          property bool stillVisible: false
          property bool stillAnimated: true
          property string playerPath: ""
          // A player is loading the next video behind the still.
          property bool waitingFrame: false
          // Players alternate: the incoming one always starts from an empty
          // sink, so the first frame it reports really is the new video's.
          // A source change on a playing player reports leftover frames first,
          // which would hide the still for a black screen.
          property bool shownA: true
          property bool pendingA: false
          readonly property MediaPlayer shownPlayer: shownA ? playerA : playerB

          function _syncPlayback() {
            const p = shownPlayer
            if (String(p.source) === "")
              return
            // Never pause before the still is replaced: a paused decoder may not
            // produce the first frame.
            if (holdPlay && !stillVisible) {
              p.pause()
              return
            }
            if (!holdPlay && p.playbackState !== MediaPlayer.PlayingState)
              p.play()
          }

          // Startup / first appearance.
          function _start(path) {
            if (!path)
              return
            stillAnimated = !WallpaperState.skipNextAnimation
            _tryPath(path)
          }

          function _applyPath(path, animate) {
            if (!path)
              return
            stillAnimated = animate !== false && !WallpaperState.skipNextAnimation
            _tryPath(path)
          }

          function _tryPath(path) {
            targetPath = path
            if (path === playerPath && !waitingFrame && !stillVisible) {
              WallpaperState.endLiveEnter()
              return
            }
            if (stillPath === path && stillVisible)
              return
            const frame = LiveFrames.frameFor(path)
            if (frame !== "") {
              _showStill(path, frame)
              return
            }
            if (LiveFrames.failedFor(path)) {
              _directTo(path)
              return
            }
            // Extraction is running: keep the static wallpaper on screen, since
            // at startup the live layer has nothing else behind it.
            WallpaperState.beginLiveEnter()
            LiveFrames.ensure(path, true)
          }

          function _showStill(path, framePath) {
            const url = WallpaperState.fileUrl(framePath)
            stillPath = path
            stillVisible = true
            // A newer switch supersedes any video still loading behind the still.
            _cancelLoad()
            posterFade.enabled = false
            if (String(poster.source) !== url)
              poster.opacity = 0
            posterFade.enabled = true
            poster.source = url
            if (poster.status === Image.Ready)
              _fadeInStill()
          }

          function _cancelLoad() {
            if (waitingFrame) {
              const p = pendingA ? playerA : playerB
              p.stop()
              p.source = ""
            }
            waitingFrame = false
          }

          function _fadeInStill() {
            if (poster.opacity === 1) {
              _loadPending()
              return
            }
            posterFade.enabled = stillAnimated
            poster.opacity = 1
            posterFade.enabled = true
          }

          // The still fully covers the screen: the static layer can go away and
          // the video may load behind the still.
          function _loadPending() {
            if (waitingFrame || !stillVisible || stillPath !== targetPath)
              return
            // At startup the still is already on screen (painted by the static
            // layer) and the live surface is brand new: keep it until the video
            // actually shows, or hiding it would flash black.
            if (!WallpaperState.startupLive)
              WallpaperState.endLiveEnter()
            waitingFrame = true
            pendingA = !shownA
            playerPath = stillPath
            const p = pendingA ? playerA : playerB
            p.source = WallpaperState.fileUrl(stillPath)
            p.play()
          }

          // No still available: load the video and cut to it once it has a frame.
          function _directTo(path) {
            if (path === playerPath && !waitingFrame) {
              WallpaperState.endLiveEnter()
              return
            }
            stillVisible = false
            stillPath = ""
            targetPath = path
            posterFade.enabled = false
            poster.opacity = 0
            posterFade.enabled = true
            waitingFrame = true
            pendingA = !shownA
            playerPath = path
            const p = pendingA ? playerA : playerB
            p.source = WallpaperState.fileUrl(path)
            p.play()
          }

          function _onFrame(isA) {
            if (!waitingFrame || isA !== pendingA)
              return
            const outgoing = shownA ? playerA : playerB
            waitingFrame = false
            shownA = pendingA
            // Still -> video must be a hard cut: both show the same frame.
            posterFade.enabled = false
            poster.opacity = 0
            posterFade.enabled = true
            stillVisible = false
            stillPath = ""
            // Free the previous decoder (and leave its sink empty for reuse).
            if (outgoing !== shownPlayer) {
              outgoing.stop()
              outgoing.source = ""
            }
            // Startup: let the video frame be painted before the static still
            // that was standing in for it goes away.
            if (WallpaperState.startupLive)
              startupHoldTimer.restart()
            else
              WallpaperState.endLiveEnter()
            _syncPlayback()
          }

          Timer {
            id: startupHoldTimer
            interval: 120
            onTriggered: WallpaperState.endLiveEnter()
          }

          Component.onCompleted: {
            if (WallpaperState.livePath)
              _start(WallpaperState.livePath)
          }

          Image {
            id: poster
            // Above both video outputs: the still fades in over whatever is
            // showing, and the video loads behind it.
            z: 2
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            smooth: true
            mipmap: true
            sourceSize.width: win.screen ? win.screen.width : 1920
            sourceSize.height: win.screen ? win.screen.height : 1080
            opacity: 0

            Behavior on opacity { id: posterFade; NumberAnimation { duration: 500; easing.type: Easing.InOutCubic } }

            onStatusChanged: {
              if (status === Image.Ready && stage.stillVisible)
                stage._fadeInStill()
              else if (status === Image.Error && stage.stillVisible)
                stage._directTo(stage.targetPath)
            }
            onOpacityChanged: {
              if (opacity === 1 && stage.stillVisible)
                stage._loadPending()
            }
          }

          VideoOutput {
            id: videoA
            // The visible player is on top, so the incoming frame replaces the
            // outgoing one at the cut.
            z: stage.shownA ? 1 : 0
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectCrop
          }

          VideoOutput {
            id: videoB
            z: stage.shownA ? 0 : 1
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectCrop
          }

          MediaPlayer {
            id: playerA
            videoOutput: videoA
            loops: MediaPlayer.Infinite
            autoPlay: false
            audioOutput: AudioOutput { muted: true }
          }

          MediaPlayer {
            id: playerB
            videoOutput: videoB
            loops: MediaPlayer.Infinite
            autoPlay: false
            audioOutput: AudioOutput { muted: true }
          }

          Connections {
            target: videoA.videoSink
            function onVideoFrameChanged() { stage._onFrame(true) }
          }

          Connections {
            target: videoB.videoSink
            function onVideoFrameChanged() { stage._onFrame(false) }
          }

          Connections {
            target: WallpaperState
            function onLivePathChanged() {
              if (WallpaperState.isLiveActive)
                stage._applyPath(WallpaperState.livePath)
            }
            function onIsLiveActiveChanged() {
              if (WallpaperState.isLiveActive)
                stage._start(WallpaperState.livePath)
            }
          }

          Connections {
            target: LiveFrames
            function onRevisionChanged() {
              if (stage.targetPath !== "" && !stage.stillVisible && !stage.waitingFrame)
                stage._tryPath(stage.targetPath)
            }
          }

          onHoldPlayChanged: _syncPlayback()
        }
      }
    }
  }

  // Starting the media backend blocks the GUI thread for ~1s, so wait until the
  // rest of the shell has painted before mounting the video player.
  // Pre-extract stills even when the live layer is not mounted yet, so the
  // first live wallpaper switch already has a first frame to show.
  Component.onCompleted: LiveFrames.warm()

  Timer {
    interval: 300
    running: true
    onTriggered: root.started = true
  }
}
