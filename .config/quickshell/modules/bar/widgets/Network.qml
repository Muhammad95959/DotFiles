pragma ComponentBehavior: Bound
import QtQuick
import Quickshell

import "../../common"
import ".."

Row {
    id: root
    property var nmtuiCmd: ["kitty", "-e", "--hold", "nmtui"]

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: Theme.networkContainerVerticalOffset
    opacity: BarState.wifiSignal < 0 ? 0.5 : 1
    Item {
        width: Theme.mNetworkPad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: netRow.implicitWidth
        color: "transparent"
        Row {
            id: netRow
            anchors.centerIn: parent
            spacing: Theme.pNetworkIconGap
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.networkIconVerticalOffset
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeNetworkIcon
                color: Theme.fg
                text: {
                    if (BarState.wifiSignal < 0)
                        return "󰤮";
                    const s = BarState.wifiSignal;
                    if (s < 10)
                        return "󰤯";
                    if (s < 30)
                        return "󰤟";
                    if (s < 50)
                        return "󰤢";
                    if (s < 70)
                        return "󰤥";
                    return "󰤨";
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.networkTextVerticalOffset
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
                color: Theme.fg
                opacity: 0.7
                text: {
                    if (BarState.wifiSignal < 0)
                        return "00%";
                    const v = BarState.wifiSignal;
                    return (v < 10 ? "0" : "") + v + "%";
                }
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: Quickshell.execDetached(root.nmtuiCmd)
        }
    }
    Item {
        width: Theme.mNetworkPad
        height: 1
    }
}
