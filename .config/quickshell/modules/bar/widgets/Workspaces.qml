pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland

import "../../common"
import ".."

Row {
    id: root
    property var monitor: null
    property var persistentIds: [1, 2, 3, 4, 5, 6, 7, 8, 9]
    property int urgentWidth: 40
    property int urgentRadius: 4

    spacing: Theme.mWorkspacesGap
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
        model: root.persistentIds
        Rectangle {
            id: wsBtn
            required property int modelData
            property var wsObj: {
                const all = Hyprland.workspaces.values;
                for (let i = 0; i < all.length; i++)
                    if (all[i].id === modelData)
                        return all[i];
                return null;
            }
            property bool isActive: {
                BarState._hyprTick;
                const mon = root.monitor;
                if (mon && mon.activeWorkspace)
                    return mon.activeWorkspace.id === modelData;
                return wsObj ? (wsObj.focused || wsObj.active) : false;
            }
            property bool isUrgent: wsObj ? wsObj.urgent : false
            property bool isEmpty: {
                BarState._hyprTick;
                const hasWindow = Hyprland.toplevels.values.some(t => t.workspace && t.workspace.id === modelData);
                if (hasWindow)
                    return false;
                if (wsObj)
                    return wsObj.toplevels.values.length === 0;
                return true;
            }

            width: isUrgent ? root.urgentWidth : Math.max(Theme.pWorkspacesBtnPad * 2 + 10, wsLabel.implicitWidth + Theme.pWorkspacesBtnPad * 2)
            height: Theme.barHeight - 4
            radius: isUrgent ? root.urgentRadius : 4
            opacity: (!isActive && isEmpty) ? 0.5 : 1
            color: {
                if (isUrgent)
                    return Theme.urgent;
                if (wsMouse.containsMouse)
                    return Qt.lighter(Theme.bg, 1.8);
                return "transparent";
            }
            border.color: wsMouse.containsMouse && !isActive ? Theme.border : "transparent"
            border.width: wsMouse.containsMouse && !isActive ? 1 : 0

            Text {
                id: wsLabel
                anchors.centerIn: parent
                text: wsBtn.isActive ? "󱓻" : String(wsBtn.modelData)
                color: wsBtn.isUrgent ? "white" : Theme.fg
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeWorkspaceIcon
                font.bold: wsBtn.isActive ? false : true
            }
            MouseArea {
                id: wsMouse
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                anchors.fill: parent
                onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + String(wsBtn.modelData) + "\" })")
            }
        }
    }
    Repeater {
        model: Hyprland.workspaces.values.filter(w => w.name.startsWith("special:") && w.name !== "special:minimized" && w.name !== "special:hidden")
        Rectangle {
            required property var modelData
            property bool isActive: modelData.focused || modelData.active
            property bool isUrgent: modelData.urgent
            width: isUrgent ? root.urgentWidth : Math.max(Theme.pWorkspacesBtnPad * 2 + 10, sLabel.implicitWidth + Theme.pWorkspacesBtnPad * 2)
            height: Theme.barHeight - 4
            radius: isUrgent ? root.urgentRadius : 4
            color: {
                if (isUrgent)
                    return Theme.urgent;
                if (sMouse.containsMouse)
                    return Qt.lighter(Theme.bg, 1.8);
                return "transparent";
            }
            border.color: sMouse.containsMouse && !isActive ? Theme.border : "transparent"
            border.width: sMouse.containsMouse && !isActive ? 1 : 0
            Text {
                id: sLabel
                anchors.centerIn: parent
                text: "󰫈"
                color: parent.isUrgent ? "white" : Theme.fg
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeWorkspaceIcon
            }
            MouseArea {
                id: sMouse
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                anchors.fill: parent
                onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + modelData.name + "\" })")
            }
        }
    }
}
