pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Services.Pipewire

import "../common"
import "widgets"

Scope {
    id: barScope

    signal launcherRequested
    signal powermenuRequested

    // Tracked before the panels so the sink exists when Volume binds to it.
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: bar
            required property var modelData
            screen: modelData

            anchors {
                top: true
                left: true
                right: true
            }
            implicitHeight: bar.barHeight
            exclusiveZone: bar.barExclusiveZone
            color: "transparent"

            property int barHeight: Theme.barHeight
            property int barExclusiveZone: Theme.barHeight

            property var hyprMonitor: {
                BarState._hyprTick;
                return Screens.monitorFor(bar.screen);
            }

            Rectangle {
                anchors.fill: parent
                color: Theme.bg
            }

            Item {
                anchors.fill: parent

                Row {
                    spacing: 0
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter

                    Launcher {
                        onLaunchRequested: barScope.launcherRequested()
                    }

                    Item {
                        width: Theme.mWorkspacesOuterPad
                        height: 1
                    }
                    Workspaces {
                        monitor: bar.hyprMonitor
                    }
                    Item {
                        width: Theme.mWorkspacesOuterPad
                        height: 1
                    }

                    Item {
                        width: BarState.submapName !== "" ? Theme.mSubmapPad : 0
                        height: 1
                    }
                    Submap {}
                    Item {
                        width: BarState.submapName !== "" ? Theme.mSubmapPad : 0
                        height: 1
                    }

                    WindowTitle {
                        monitor: bar.hyprMonitor
                    }
                }

                Row {
                    spacing: 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter

                    Clock {}
                    BarSeparator {}
                    Bilal {}
                }

                Row {
                    spacing: 0
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter

                    Bandwidth {}
                    KeyboardLayout {}
                    Cpu {}
                    Volume {}
                    Battery {}
                    Network {}
                    RedroidIndicator {}
                    Tray {
                        window: bar
                    }
                    PowerButton {
                        onPowerRequested: barScope.powermenuRequested()
                    }
                }
            }
        }
    }
}
