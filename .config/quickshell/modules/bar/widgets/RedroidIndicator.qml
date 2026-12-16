pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray

import "../../common"
import ".."

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    visible: BarState.activeRedroids.length > 0
    Item {
        width: Theme.mTrayOuterPad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: Theme.trayIconSize
        color: "transparent"
        Text {
            anchors.centerIn: parent
            text: "󰀲"
            color: Theme.fg
            font.family: Theme.nerdFont
            font.pixelSize: Theme.trayIconSize
        }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Quickshell.execDetached(["qs", "ipc", "call", "redroid", "open"])
        }
    }
    Item {
        width: SystemTray.items.values.length > 0 ? 0 : Theme.mTrayOuterPad
        height: 1
    }
}
