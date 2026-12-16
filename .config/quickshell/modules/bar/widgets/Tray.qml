pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets

import "../../common"

Row {
    id: root
    property var window: null

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    visible: SystemTray.items.values.length > 0
    Item {
        width: Theme.mTrayOuterPad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: trayRow.implicitWidth
        color: "transparent"
        Row {
            id: trayRow
            anchors.centerIn: parent
            spacing: Theme.pTrayIconGap
            Repeater {
                model: SystemTray.items
                IconImage {
                    id: trayIcon
                    required property SystemTrayItem modelData
                    visible: !modelData.onlyMenu
                    width: visible ? Theme.trayIconSize : 0
                    height: Theme.trayIconSize
                    anchors.verticalCenter: parent.verticalCenter
                    source: {
                        if (modelData.id === "TelegramDesktop")
                            return Quickshell.iconPath("telegram", true);
                        return modelData.icon;
                    }
                    implicitSize: Theme.trayIconSize
                    QsMenuAnchor {
                        id: trayMenu
                        anchor.window: root.window
                        anchor.edges: Edges.Bottom | Edges.Left
                    }
                    function openMenu() {
                        if (!modelData.hasMenu || !modelData.menu) {
                            modelData.secondaryActivate();
                            return;
                        }
                        if (trayMenu.visible) {
                            trayMenu.close();
                            return;
                        }
                        trayMenu.menu = modelData.menu;
                        trayMenu.anchor.rect.x = trayIcon.mapToItem(root.window.contentItem, 0, 0).x;
                        trayMenu.anchor.rect.y = trayIcon.mapToItem(root.window.contentItem, 0, 0).y;
                        trayMenu.anchor.rect.width = trayIcon.width;
                        trayMenu.anchor.rect.height = trayIcon.height;
                        try {
                            trayMenu.open();
                        } catch (e) {
                            modelData.secondaryActivate();
                        }
                    }
                    MouseArea {
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        onPressed: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                parent.openMenu();
                                mouse.accepted = true;
                            }
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton) {
                                if (modelData.onlyMenu)
                                    parent.openMenu();
                                else
                                    modelData.activate();
                            } else if (mouse.button === Qt.MiddleButton)
                                modelData.secondaryActivate();
                        }
                    }
                }
            }
        }
    }
    Item {
        width: Theme.mTrayOuterPad
        height: 1
    }
}
