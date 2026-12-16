pragma ComponentBehavior: Bound
import QtQuick

import "../../common"
import ".."

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Rectangle {
        height: Theme.barHeight
        width: bilalText.implicitWidth
        color: "transparent"
        Text {
            id: bilalText
            anchors.centerIn: parent
            text: BarState.bilalText
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: Theme.fontSizeText
            font.bold: true
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: BarState.notifyBilal()
        }
    }
}
