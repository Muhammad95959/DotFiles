pragma ComponentBehavior: Bound
import QtQuick
import Quickshell

import "../../common"

Row {
    id: root
    signal launchRequested()
    property var screenshotCmd: ["flameshot", "gui"]

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Rectangle {
        width: launcherText.implicitWidth + Theme.pLauncherLeft
        height: Theme.barHeight
        color: "transparent"
        Text {
            id: launcherText
            anchors.left: parent.left
            anchors.leftMargin: Theme.pLauncherLeft
            anchors.verticalCenter: parent.verticalCenter
            text: ""
            color: Theme.fg
            font.family: Theme.nerdFont
            font.pixelSize: Theme.fontSizeLauncherIcon
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: mouse => {
                if (mouse.button === Qt.LeftButton)
                    root.launchRequested();
                else if (mouse.button === Qt.RightButton)
                    Quickshell.execDetached(root.screenshotCmd);
            }
            acceptedButtons: Qt.LeftButton | Qt.RightButton
        }
    }
    Item {
        width: Theme.mLauncherRight
        height: 1
    }
}
