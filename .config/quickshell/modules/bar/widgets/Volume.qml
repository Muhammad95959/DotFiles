pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

import "../../common"

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mVolumePad
        height: 1
    }
    Rectangle {
        id: volRect
        height: Theme.barHeight
        width: volRow.implicitWidth
        color: "transparent"
        opacity: {
            const sink = Pipewire.defaultAudioSink;
            if (!sink || !sink.audio)
                return 1;
            return sink.audio.muted ? 0.5 : 1;
        }
        property var sink: Pipewire.defaultAudioSink
        property bool isMuted: sink && sink.audio ? sink.audio.muted : false
        property int volPct: {
            const s = volRect.sink;
            if (!s || !s.audio)
                return 0;
            return Math.round(s.audio.volume * 100);
        }
        Row {
            id: volRow
            anchors.centerIn: parent
            spacing: Theme.pVolumeIconGap
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.volumeIconVerticalOffset
                color: Theme.fg
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeText + 3
                text: {
                    if (volRect.isMuted)
                        return "";
                    const v = volRect.volPct;
                    if (v === 0)
                        return "";
                    if (v < 50)
                        return "";
                    return "";
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.volumeTextVerticalOffset
                text: (volRect.volPct < 10 ? "0" : "") + volRect.volPct + "%"
                color: Theme.fg
                opacity: 0.7
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.LeftButton) {
                    const s = Pipewire.defaultAudioSink;
                    if (s && s.audio)
                        s.audio.muted = !s.audio.muted;
                } else if (mouse.button === Qt.RightButton) {
                    Quickshell.execDetached(["pavucontrol"]);
                }
            }
            onWheel: wheel => {
                const s = Pipewire.defaultAudioSink;
                if (!s || !s.audio)
                    return;
                const step = 0.05;
                let v = s.audio.volume + (wheel.angleDelta.y > 0 ? step : -step);
                v = Math.max(0, Math.min(1.5, v));
                s.audio.volume = v;
            }
        }
    }
    Item {
        width: Theme.mVolumePad
        height: 1
    }
}
