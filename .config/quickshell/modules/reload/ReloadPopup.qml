pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Widgets

import "../common"

Scope {
    id: root

    property bool failed: false
    property string errorString: ""
    // Bumped on every reload so a popup that is still on screen restarts its fade.
    property int generation: 0

    function showPopup() {
        Quickshell.inhibitReloadPopup();
        root.generation++;
        popupLoader.loading = true;
    }

    Connections {
        target: Quickshell

        function onReloadCompleted() {
            root.failed = false;
            root.errorString = "";
            root.showPopup();
        }

        function onReloadFailed(error: string) {
            root.failed = true;
            root.errorString = error;
            root.showPopup();
        }
    }

    LazyLoader {
        id: popupLoader

        PanelWindow {
            id: popup
            anchors {
                right: true
                top: true
            }
            margins {
                right: 16
                top: Theme.barHeight + 12
            }

            implicitWidth: Math.min(wrapper.implicitWidth, popup.maxWidth)
            implicitHeight: wrapper.implicitHeight

            color: "transparent"

            readonly property int maxWidth: Math.min(720, (screen ? screen.width : 1920) - 64)
            readonly property int maxErrorHeight: Math.min(420, (screen ? screen.height : 1080) / 3)

            // ── Lifecycle ────────────────────────────────────────────
            function restartFade() {
                fadeIn.stop();
                holdTimer.stop();
                fadeOut.stop();
                contentItem.opacity = 0;
                fadeIn.start();
            }

            function dismiss() {
                fadeIn.stop();
                holdTimer.stop();
                fadeOut.stop();
                popupLoader.active = false;
            }

            function copy(text) {
                Quickshell.clipboardText = text;
                popup.feedback = "Copied to clipboard";
                feedbackReset.restart();
            }

            Component.onCompleted: restartFade()

            Connections {
                target: root
                function onGenerationChanged() {
                    popup.restartFade();
                }
            }

            NumberAnimation {
                id: fadeIn
                target: popup.contentItem
                property: "opacity"
                from: 0
                to: 1
                duration: 250
                easing.type: Easing.OutQuad
                onFinished: holdTimer.start()
            }

            Timer {
                id: holdTimer
                interval: root.failed ? 2000 : 500
                onTriggered: fadeOut.start()
            }

            NumberAnimation {
                id: fadeOut
                target: popup.contentItem
                property: "opacity"
                to: 0
                duration: root.failed ? 3000 : 800
                easing.type: Easing.InQuad
                onFinished: popupLoader.active = false
            }

            property string feedback: ""
            Timer {
                id: feedbackReset
                interval: 1500
                onTriggered: popup.feedback = ""
            }

            WrapperRectangle {
                id: wrapper
                anchors.fill: parent
                color: Theme.bg
                border.color: root.failed ? Theme.urgent : Theme.accent
                border.width: 1
                radius: Theme.radiusMd
                margin: 10

                HoverHandler {
                    onHoveredChanged: {
                        if (hovered) {
                            holdTimer.stop();
                            fadeOut.stop();
                            popup.contentItem.opacity = 1;
                        } else if (!fadeIn.running) {
                            holdTimer.start();
                        }
                    }
                }

                ColumnLayout {
                    RowLayout {
                        Text {
                            color: Theme.fg
                            font.pixelSize: 20
                            text: `Quickshell: ${root.failed ? "Config reload failed" : "Config reloaded"}`
                        }

                        Item {
                            Layout.fillWidth: true
                        }

                        ReloadButton {
                            visible: root.failed
                            onClicked: popup.copy(root.errorString)

                            ReloadIcon {
                                icon: "edit-copy"
                                label: "Copy"
                            }
                        }

                        ReloadButton {
                            danger: true
                            onClicked: popup.dismiss()

                            ReloadIcon {
                                icon: "window-close"
                                label: "Close"
                            }
                        }
                    }

                    Rectangle {
                        visible: popup.feedback !== ""
                        Layout.fillWidth: true
                        implicitHeight: feedbackLabel.implicitHeight + 8
                        radius: Theme.radiusSm
                        color: Theme.surfaceHover
                        border.color: Theme.border
                        border.width: 1

                        Text {
                            id: feedbackLabel
                            anchors.centerIn: parent
                            text: popup.feedback
                            color: Theme.fg
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                        }
                    }

                    WrapperRectangle {
                        id: errorBox
                        visible: root.failed
                        color: Theme.surface
                        margin: 10
                        radius: Theme.radiusSm

                        Column {
                            spacing: 6

                            Flickable {
                                id: errorFlick
                                width: Math.min(errorText.implicitWidth, popup.maxWidth - 2 * (errorBox.margin + errorBox.border.width))
                                implicitWidth: width
                                implicitHeight: Math.min(contentHeight, popup.maxErrorHeight)
                                contentWidth: width
                                contentHeight: errorText.implicitHeight
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                interactive: contentHeight > height

                                Text {
                                    id: errorText
                                    width: errorFlick.width
                                    text: root.errorString
                                    textFormat: Text.PlainText
                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 12
                                }

                                WheelHandler {
                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                    onWheel: event => {
                                        const delta = event.angleDelta.y || event.pixelDelta.y;
                                        if (delta === 0)
                                            return;
                                        const maxY = Math.max(0, errorFlick.contentHeight - errorFlick.height);
                                        errorFlick.contentY = Math.max(0, Math.min(maxY, errorFlick.contentY - delta));
                                        event.accepted = true;
                                    }
                                }
                            }

                            ScrollHandle {
                                width: parent.width
                                visible: errorFlick.contentHeight > errorFlick.height
                                target: errorFlick
                            }
                        }
                    }

                    RowLayout {
                        Text {
                            text: "Run"
                            color: Theme.fg
                        }

                        ReloadButton {
                            padding: 2
                            Layout.topMargin: -padding
                            Layout.bottomMargin: -padding
                            onClicked: popup.copy(logText.text)

                            RowLayout {
                                Text {
                                    id: logText
                                    text: `qs log -i ${Quickshell.instanceId}`
                                    color: Theme.fg
                                }
                                IconImage {
                                    Layout.fillHeight: true
                                    implicitWidth: height
                                    source: Quickshell.iconPath("edit-copy", true)
                                    visible: source !== ""
                                }
                            }
                        }

                        Text {
                            text: "to view the log."
                            color: Theme.fg
                        }
                    }
                }
            }
        }
    }
}
