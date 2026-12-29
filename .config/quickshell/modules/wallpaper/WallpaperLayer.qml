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
            const n = event.name;
            if (n === "openwindow" || n === "closewindow" || n === "movewindowv2" || n === "fullscreen" || n === "workspacev2" || n === "focusedmon" || n === "moveworkspacev2" || n === "changefloatingmode" || n === "togglegroup")
                refreshTimer.restart();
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
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            // What this screen is currently showing.
            property string stillPath: ""
            property string incomingPath: ""
            property string videoPath: ""
            property string videoShown: ""
            property string posterPath: ""
            // Live -> live: the new video, waiting for its still to be on screen
            // before the decoder opens it.
            property string pendingVideo: ""
            property bool enteringLive: false
            property bool transitionAnimate: true
            property bool started: false
            // False while the incoming still is being revealed: the decoder stalls
            // the GUI thread when it spins up, which would freeze that fade.
            property bool videoArmed: true
            property bool _applied: false

            // ── per-screen auto-pause ─────────────────────────────────────────
            readonly property var hyprMonitor: {
                const list = Hyprland.monitors.values;
                for (let i = 0; i < list.length; i++)
                    if (list[i].name === win.screen.name)
                        return list[i];
                return null;
            }
            readonly property var activeWorkspace: hyprMonitor ? hyprMonitor.activeWorkspace : null
            readonly property bool autoPaused: {
                if (!WallpaperState.isLiveActive)
                    return false;
                const ws = activeWorkspace;
                if (!ws)
                    return false;
                if (ws.hasFullscreen)
                    return true;
                const tops = Hyprland.toplevels.values;
                for (let i = 0; i < tops.length; i++) {
                    const t = tops[i];
                    if (!t.workspace || t.workspace.id !== ws.id)
                        continue;
                    if (t.monitor && hyprMonitor && t.monitor.name !== hyprMonitor.name)
                        continue;
                    const o = t.lastIpcObject;
                    if (!o)
                        continue;
                    if (!o.floating || (o.fullscreen && o.fullscreen !== 0))
                        return true;
                }
                return false;
            }

            // ── transition helpers ────────────────────────────────────────────
            function _clearStill() {
                stillFade.stop();
                still.source = "";
                stillPath = "";
                still.opacity = 1;
            }

            function _clearPoster() {
                posterIn.stop();
                posterFade.stop();
                poster.opacity = 0;
                poster.source = "";
                posterPath = "";
            }

            function _showPoster(path, animate) {
                const frame = WallpaperFrames.stillFor(path);
                if (frame === "") {
                    WallpaperFrames.ensure(path, true);
                    return false;
                }
                posterIn.stop();
                posterFade.stop();
                const url = WallpaperState.fileUrl(frame);
                if (String(poster.source) !== url)
                    poster.opacity = 0;
                poster.source = url;
                posterPath = path;
                if (animate) {
                    posterIn.from = poster.opacity;
                    posterIn.restart();
                } else {
                    poster.opacity = 1;
                }
                return true;
            }

            function _hidePoster(animate) {
                posterPath = "";
                posterIn.stop();
                posterFade.stop();
                if (!animate || poster.opacity === 0) {
                    poster.opacity = 0;
                    poster.source = "";
                    return;
                }
                posterFade.from = poster.opacity;
                posterFade.restart();
            }

            function _cancelIncoming() {
                incomingFade.stop();
                incoming.opacity = 0;
                incoming.source = "";
                incomingPath = "";
            }

            // A static wallpaper may still be fading in when the intent flips back to
            // live; letting that reveal finish would tear the video down.
            function _abortStaticReveal() {
                if (incomingPath === "" && !stillReveal.running)
                    return;
                _cancelIncoming();
                stillReveal.stop();
                _clearStill();
            }

            function _endLive() {
                enteringLive = false;
                watchdog.stop();
                videoArm.stop();
                videoShown = "";
                pendingVideo = "";
                // Clear the path before re-arming, or the loader would start a decoder
                // for a video that is already on its way out.
                if (videoPath !== "")
                    videoPath = "";
                videoArmed = true;
            }

            function _showStillNow(path) {
                incomingFade.stop();
                stillFade.stop();
                stillReveal.stop();
                incoming.opacity = 0;
                incoming.source = "";
                incomingPath = "";
                still.opacity = 1;
                still.source = WallpaperState.fileUrl(path);
                stillPath = path;
            }

            function _startIncoming(animate) {
                if (incoming.source === "" || incomingPath === "")
                    return;
                if (incomingFade.running)
                    return;
                if (!animate) {
                    // No fade, but never blank the screen while the image decodes.
                    if (incoming.status === Image.Ready) {
                        incomingFade.stop();
                        incoming.opacity = 1;
                        _promoteIncoming();
                    }
                    return;
                }
                incomingFade.duration = videoPath !== "" ? 400 : 320;
                incomingFade.from = incoming.opacity;
                incomingFade.restart();
            }

            // Keep the incoming image on top until the base finally has the same
            // picture, so switching Image.source can never blank the screen.
            function _promoteIncoming(instant) {
                if (incoming.source === "")
                    return;
                incomingFade.stop();
                if (instant)
                    incoming.opacity = 1;
                stillFade.stop();
                stillReveal.stop();
                still.opacity = 1;
                still.source = incoming.source;
                stillPath = incomingPath;
                incomingPath = "";
                Qt.callLater(win._checkPromotion);
            }

            function _checkPromotion() {
                if (incoming.source === "")
                    return;
                if (incomingPath !== "" || stillPath === "")
                    return;
                if (String(still.source) !== String(incoming.source))
                    return;
                if (still.status !== Image.Ready)
                    return;
                _finishIncoming();
            }

            function _finishIncoming() {
                if (incoming.source === "" || incomingPath !== "")
                    return;
                incomingFade.stop();
                incoming.opacity = 0;
                incoming.source = "";
                _clearPoster();
                _endLive();
            }

            // ── static wallpaper ──────────────────────────────────────────────
            function applyStatic(path, animate) {
                if (!path) {
                    _clearStill();
                    _clearPoster();
                    _endLive();
                    return;
                }
                transitionAnimate = animate;
                incomingFade.stop();
                stillFade.stop();
                stillReveal.stop();
                // Leaving live: a decoder that has not started yet is no longer
                // needed, and starting it would only stall this reveal.
                videoArm.stop();
                pendingVideo = "";
                if (posterPath !== "")
                    _clearPoster();
                if (path === stillPath) {
                    // Toggled back from live: bring the existing still back, no reload.
                    _cancelIncoming();
                    if (videoPath !== "") {
                        _clearPoster();
                        if (animate) {
                            stillReveal.from = still.opacity;
                            stillReveal.restart();
                        } else {
                            still.opacity = 1;
                            _endLive();
                        }
                    }
                    return;
                }
                if (path === incomingPath && incoming.source !== "")
                    return;
                incomingPath = path;
                incomingFade.stop();
                incoming.opacity = 0;
                incoming.source = WallpaperState.fileUrl(path);
                _startIncoming(animate);
            }

            // ── live wallpaper ────────────────────────────────────────────────
            function applyLive(path, animate) {
                if (!path)
                    return;
                transitionAnimate = animate;
                if (path === pendingVideo)
                    return;
                if (path === videoShown && pendingVideo !== "") {
                    // The running video was picked again: drop the pending swap and the
                    // still that was covering it.
                    pendingVideo = "";
                    videoArm.stop();
                    if (posterPath !== "")
                        _hidePoster(true);
                    return;
                }
                if (path === videoShown && posterPath === "") {
                    // The video is the current picture; a static wallpaper must not keep
                    // fading in and end the live layer behind our back.
                    _abortStaticReveal();
                    return;
                }
                if (path === videoPath && pendingVideo === "") {
                    // Synced again while the first frame is still pending: keep the still
                    // on screen and make sure the decoder is not left disarmed.
                    _abortStaticReveal();
                    if (videoShown === "" && posterPath === "" && stillPath === "")
                        _showPoster(path, false);
                    if (!videoArmed && !videoArm.running)
                        videoArm.restart();
                    return;
                }
                _cancelIncoming();
                stillReveal.stop();
                stillFade.stop();
                if (stillPath !== "" && still.opacity < 1)
                    still.opacity = 1;
                const frameFirst = stillPath !== "" && videoShown === "";
                const coldFirst = !frameFirst && videoShown === "";
                // Disarm before the path lands, or the loader would spin the decoder
                // up for a moment and then drop it again.
                if (frameFirst || coldFirst)
                    videoArmed = false;
                if (frameFirst) {
                    // Frame first: put the video's cached still over the static
                    // wallpaper, then start the decoder once it is visible. The decoder
                    // stalls the GUI thread when it spins up, which would otherwise
                    // freeze this reveal halfway.
                    videoPath = path;
                    enteringLive = true;
                    watchdog.restart();
                    _startAfterPoster(path, animate, true);
                } else if (videoShown !== "") {
                    // Live -> live: the running video stays until the new still has
                    // faded in, then the decoder swaps in behind it.
                    pendingVideo = path;
                    if (!_startAfterPoster(path, animate, false)) {
                        pendingVideo = "";
                        videoPath = path;
                    }
                } else {
                    // Startup: paint the cached still before the video exists.
                    videoPath = path;
                    _startAfterPoster(path, false, true);
                }
            }

            // Puts the cached still on screen and arms the decoder once it is
            // visible. A video with no cached frame starts right away instead, so a
            // first run is never worse than before.
            function _startAfterPoster(path, animate, allowFallback) {
                if (!_showPoster(path, animate)) {
                    if (allowFallback)
                        videoArmed = true;
                    return false;
                }
                // One frame for a cut, past the 200 ms fade for a fade, so the decoder
                // stall never lands inside the reveal.
                videoArm.interval = animate ? 260 : 16;
                videoArm.restart();
                return true;
            }

            function _onFirstFrame() {
                watchdog.stop();
                videoShown = videoPath;
                if (enteringLive) {
                    enteringLive = false;
                    if (stillPath !== "") {
                        if (posterPath !== "") {
                            // The poster is covering the still; fade only the poster out so
                            // the still never shows through during the reveal.
                            _clearStill();
                        } else if (transitionAnimate) {
                            stillFade.from = still.opacity;
                            stillFade.restart();
                        } else {
                            _clearStill();
                        }
                    }
                }
                if (posterPath !== "")
                    _hidePoster(transitionAnimate);
            }

            function _onFramesRevision() {
                // A still that was being extracted when the video started can fill
                // the screen now, as long as the video has not painted yet.
                const target = pendingVideo !== "" ? pendingVideo : videoPath;
                if (target !== "" && videoShown !== target && posterPath === "")
                    _showPoster(target, false);
            }

            function sync() {
                if (!WallpaperState.restored)
                    return;
                const live = WallpaperState.isLiveActive;
                if (live && !WallpaperFrames.indexed)
                    return;
                const animate = WallpaperState.animate && _applied;
                if (!live && !_applied && WallpaperState.effectiveStaticPath !== "") {
                    // First paint after a restart: no transition, just show it.
                    _applied = true;
                    _showStillNow(WallpaperState.effectiveStaticPath);
                    return;
                }
                _applied = true;
                if (live)
                    applyLive(WallpaperState.effectiveLivePath, animate);
                else
                    applyStatic(WallpaperState.effectiveStaticPath, animate);
            }

            Component.onCompleted: {
                sync();
                startTimer.restart();
            }

            Timer {
                id: startTimer
                interval: 300
                onTriggered: win.started = true
            }

            // Enables the decoder once the incoming still is on screen. The timer is
            // a backstop as well: an interrupted transition must never leave the
            // video permanently disarmed.
            Timer {
                id: videoArm
                interval: 260
                onTriggered: {
                    // Live -> live: the still is on screen, so the swap cannot freeze.
                    if (win.pendingVideo !== "") {
                        win.videoPath = win.pendingVideo;
                        win.pendingVideo = "";
                    }
                    win.videoArmed = true;
                }
            }

            Timer {
                id: watchdog
                interval: 3000
                onTriggered: {
                    win.enteringLive = false;
                    if (win.stillPath !== "")
                        win._clearStill();
                }
            }

            // ── signals ───────────────────────────────────────────────────────
            Connections {
                target: WallpaperState
                function onRevisionChanged() {
                    win.sync();
                }
                function onRestoredChanged() {
                    win.sync();
                }
            }

            Connections {
                target: WallpaperFrames
                function onIndexedChanged() {
                    win.sync();
                }
                function onRevisionChanged() {
                    win._onFramesRevision();
                }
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
                        win._startIncoming(win.transitionAnimate);
                    } else if (status === Image.Error && win.incomingPath !== "") {
                        win._cancelIncoming();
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
                active: win.started && win.videoArmed && win.videoPath !== ""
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
                    poster.opacity = 0;
                    poster.source = "";
                }
            }
        }
    }
}
