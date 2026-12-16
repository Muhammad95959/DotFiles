pragma ComponentBehavior: Bound
import QtQuick

import "../../common"
import ".."

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Rectangle {
        height: Theme.barHeight
        width: clockText.implicitWidth
        color: "transparent"
        Text {
            id: clockText
            anchors.centerIn: parent
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: Theme.fontSizeText
            font.bold: true
            text: {
                const d = BarState.sysClock.date;
                if (BarState.clockAlt)
                    return Qt.formatDateTime(d, "hh:mm:ss");
                return Qt.formatDateTime(d, "hh:mm AP");
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: BarState.clockAlt = !BarState.clockAlt
        }
    }
}
