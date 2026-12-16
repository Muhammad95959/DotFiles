pragma ComponentBehavior: Bound
import QtQuick

import "../../common"

Row {
    id: root
    signal powerRequested()

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mPowermenuLeft
        height: 1
    }
    Rectangle {
        width: powerText.implicitWidth + Theme.pPowermenuRight
        height: Theme.barHeight
        color: "transparent"
        Text {
            id: powerText
            anchors.right: parent.right
            anchors.rightMargin: Theme.pPowermenuRight
            anchors.verticalCenter: parent.verticalCenter
            text: ""
            color: Theme.fg
            font.family: Theme.nerdFont
            font.pixelSize: Theme.fontSizePowermenuIcon
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: root.powerRequested()
        }
    }
}
