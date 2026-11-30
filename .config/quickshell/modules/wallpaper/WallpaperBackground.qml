pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Wayland

import "../common"
import "../liveWall"

Scope {
  Variants {
    model: Quickshell.screens
    PanelWindow {
      id: win
      required property var modelData
      screen: modelData
      // Never show the static wallpaper while the persisted mode says live.
      // During a live handoff it stays hidden until the new image has decoded,
      // then the live layer fades out on top of it.
      visible: WallpaperState.restored && WallpaperState.staticPath !== ""
               && (!WallpaperState.isLiveActive || WallpaperState.staticHold)
               && (!WallpaperState.liveHandoff || WallpaperState.handoffReady)
      color: Theme.bg
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Background
      anchors { top: true; bottom: true; left: true; right: true }

      function _handoffImageReady() {
        // Image.source is a QUrl, so compare its string form.
        return WallpaperState.liveHandoff
               && bottomImage.status === Image.Ready
               && String(bottomImage.source) === WallpaperState.fileUrl(WallpaperState.staticPath)
      }

      function _crossFadeTo(path) {
        fadeBehavior.enabled = false
        topImage.opacity = 0
        fadeBehavior.enabled = true
        topImage.source = WallpaperState.fileUrl(path)
        if (topImage.status === Image.Ready)
          topImage.opacity = 1
      }
      function _instantTo(path) {
        // No fade: keep the current frame on screen (bottom layer) and cut to the
        // new one as soon as it has decoded. Loading it twice is slow.
        fadeBehavior.enabled = false
        topImage.opacity = 0
        topImage.source = ""
        bottomImage.source = WallpaperState.fileUrl(path)
        fadeBehavior.enabled = true
      }

      Component.onCompleted: {
        const p = WallpaperState.staticPath
        // A restored live wallpaper shows its still in this layer instead.
        if (p && WallpaperState.restored && !WallpaperState.startupLive)
          _instantTo(p)
      }

      Item {
        anchors.fill: parent

        Image {
          id: bottomImage
          anchors.fill: parent
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: true
          smooth: true
          mipmap: true
          sourceSize.width: win.screen ? win.screen.width : 1920
          sourceSize.height: win.screen ? win.screen.height : 1080

          onStatusChanged: {
            if (String(source) !== "")
            if (win._handoffImageReady())
              WallpaperState.completeLiveHandoff()
          }
        }

        Image {
          id: topImage
          anchors.fill: parent
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: true
          smooth: true
          mipmap: true
          sourceSize.width: win.screen ? win.screen.width : 1920
          sourceSize.height: win.screen ? win.screen.height : 1080
          opacity: 0

          Behavior on opacity { id: fadeBehavior; NumberAnimation { duration: 500; easing.type: Easing.InOutCubic } }

          onStatusChanged: {
            if (status === Image.Ready && !WallpaperState.skipNextAnimation && opacity === 0)
              opacity = 1
          }
          onOpacityChanged: {
            if (opacity === 1 && status === Image.Ready)
              bottomImage.source = source
          }
        }

        // Restored live wallpaper: its cached first frame stands in for the
        // video until the live layer has it on screen, so a restart paints it
        // as fast as a static wallpaper.
        Image {
          id: liveStill
          z: 1
          anchors.fill: parent
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: true
          smooth: true
          mipmap: true
          sourceSize.width: win.screen ? win.screen.width : 1920
          sourceSize.height: win.screen ? win.screen.height : 1080
          source: WallpaperState.startupLive && WallpaperState.isLiveActive
                  ? WallpaperState.fileUrl(LiveFrames.frameFor(WallpaperState.livePath))
                  : ""
        }
      }

      Connections {
        target: WallpaperState
        function onStaticPathChanged() {
          const p = WallpaperState.staticPath
          // Wait for the restore to finish: if it lands on a live wallpaper this
          // layer must stay empty, or its image flashes before the live still.
          if (!p || !WallpaperState.restored || WallpaperState.startupLive)
            return
          if (String(bottomImage.source) === "" && String(topImage.source) === "") {
            _instantTo(p)
            return
          }
          if (WallpaperState.skipNextAnimation)
            _instantTo(p)
          else
            _crossFadeTo(p)
        }
        function onRestoredChanged() {
          if (!WallpaperState.restored || WallpaperState.startupLive
              || WallpaperState.staticPath === "")
            return
          if (String(bottomImage.source) === "" && String(topImage.source) === "")
            _instantTo(WallpaperState.staticPath)
        }
        // A restored live wallpaper owns the screen: the static wallpaper must
        // not paint under its still (it would flash before the still appears).
        function onStartupLiveChanged() {
          if (!WallpaperState.startupLive)
            return
          bottomImage.source = ""
          topImage.source = ""
        }
        // Back to static without a path change (e.g. toggleLive): the images
        // were cleared for the live startup still.
        function onIsLiveActiveChanged() {
          if (!WallpaperState.isLiveActive && !WallpaperState.startupLive
              && String(bottomImage.source) === "" && String(topImage.source) === ""
              && WallpaperState.staticPath !== "")
            _instantTo(WallpaperState.staticPath)
        }
        // Same path as the previous static wallpaper: no path change fires, but
        // the image is already there — let the live layer fade out right away.
        function onLiveHandoffChanged() {
          if (WallpaperState.liveHandoff && _handoffImageReady())
            WallpaperState.completeLiveHandoff()
        }
      }
    }
  }
}
