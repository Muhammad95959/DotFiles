pragma ComponentBehavior: Bound
import QtQuick
import QtMultimedia

// Two alternating players so the incoming video always starts from an empty
// sink: a source change on a playing player reports leftover frames first,
// which would otherwise be mistaken for the new video's first frame.
Item {
    id: stage

    property url source: ""
    // Applied only after the first frame, so a paused decoder can still produce
    // one and a transition never stalls.
    property bool paused: false

    readonly property string path: String(source)
    readonly property MediaPlayer shownPlayer: shownA ? playerA : playerB

    signal firstFrame

    property bool shownA: true
    property bool _waiting: false
    property bool _pendingA: false
    property string _loaded: ""

    function stop() {
        playerA.stop();
        playerB.stop();
        playerA.source = "";
        playerB.source = "";
        _waiting = false;
        _loaded = "";
    }

    function _cancelPending() {
        if (!_waiting)
            return;
        const p = _pendingA ? playerA : playerB;
        p.stop();
        p.source = "";
        _waiting = false;
    }

    function _syncPlayback() {
        if (_waiting)
            return;
        const p = shownPlayer;
        if (String(p.source) === "")
            return;
        if (paused) {
            if (p.playbackState === MediaPlayer.PlayingState)
                p.pause();
            return;
        }
        if (p.playbackState !== MediaPlayer.PlayingState)
            p.play();
    }

    function _onFrame(isA) {
        if (!_waiting || isA !== _pendingA)
            return;
        _waiting = false;
        shownA = isA;
        const outgoing = isA ? playerB : playerA;
        outgoing.stop();
        outgoing.source = "";
        _syncPlayback();
        stage.firstFrame();
    }

    onSourceChanged: {
        const next = String(source);
        if (next === "")
            stop();
        else if (next !== _loaded || _waiting) {
            _cancelPending();
            _waiting = true;
            _pendingA = !shownA;
            _loaded = next;
            const p = _pendingA ? playerA : playerB;
            p.source = source;
            p.play();
        }
    }

    onPausedChanged: _syncPlayback()

    VideoOutput {
        id: outA
        z: stage.shownA ? 1 : 0
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }

    VideoOutput {
        id: outB
        z: stage.shownA ? 0 : 1
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }

    MediaPlayer {
        id: playerA
        videoOutput: outA
        loops: MediaPlayer.Infinite
        autoPlay: false
        audioOutput: AudioOutput {
            muted: true
        }
    }

    MediaPlayer {
        id: playerB
        videoOutput: outB
        loops: MediaPlayer.Infinite
        autoPlay: false
        audioOutput: AudioOutput {
            muted: true
        }
    }

    Connections {
        target: outA.videoSink
        function onVideoFrameChanged() {
            stage._onFrame(true);
        }
    }

    Connections {
        target: outB.videoSink
        function onVideoFrameChanged() {
            stage._onFrame(false);
        }
    }
}
