pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Networking

import "../../common"
import ".."

Row {
    id: root
    property var nmtuiCmd: ["kitty", "-e", "--hold", "nmtui"]

    readonly property string kind: {
        const c = BarState.networkConnectivity;
        const noInternet = c === NetworkConnectivity.Limited || c === NetworkConnectivity.None;
        if (BarState.wifiConnected) {
            if (noInternet)
                return "alert";
            if (c === NetworkConnectivity.Portal)
                return "portal";
            return "online";
        }
        if (BarState.wiredConnected) {
            if (noInternet)
                return "alert";
            if (c === NetworkConnectivity.Portal)
                return "portal";
            return "wired";
        }
        return "offline";
    }
    readonly property bool hasWired: BarState.wiredConnected && !BarState.wifiConnected

    function signalIcon() {
        if (root.kind === "alert")
            return "󱚵";
        if (root.kind === "portal")
            return "󰖟";
        if (root.kind === "wired")
            return "󰈀";
        if (root.kind === "offline")
            return "󰤭";
        const s = BarState.wifiSignal;
        if (s < 0)
            return "󰤨";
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

    function signalText() {
        if (!BarState.wifiConnected)
            return "00%";
        const v = BarState.wifiSignal;
        if (v < 0)
            return "--%";
        return (v < 10 ? "0" : "") + v + "%";
    }

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: Theme.networkContainerVerticalOffset
    opacity: kind === "offline" ? 0.5 : 1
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
                text: root.signalIcon()
            }
            Text {
                visible: !root.hasWired
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.networkTextVerticalOffset
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
                color: Theme.fg
                opacity: 0.7
                text: root.signalText()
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
