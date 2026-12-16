pragma ComponentBehavior: Bound
import QtQuick
import Quickshell

import "../../common"
import ".."

Row {
    id: root
    property var monitorCmd: ["kitty", "-e", "--hold", "btm"]

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mCpuPad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: cpuRow.implicitWidth
        color: "transparent"
        Row {
            id: cpuRow
            anchors.centerIn: parent
            spacing: Theme.pCpuIconGap
            Text {
                text: ""
                color: Theme.fg
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeCpuIcon
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.cpuIconVerticalOffset
            }
            Text {
                text: (BarState.cpuUsage < 10 ? "0" : "") + BarState.cpuUsage + "%"
                color: Theme.fg
                opacity: 0.7
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.cpuTextVerticalOffset
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: Quickshell.execDetached(root.monitorCmd)
        }
    }
    Item {
        width: Theme.mCpuPad
        height: 1
    }
}
