pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import "../../common"

Modal {
    required property var modelData
    required property var qmenuRoot
    screen: modelData
    visible: qmenuRoot.visible
    namespace: "quickshell-qmenu"
    onDismissed: qmenuRoot.close()

    readonly property bool inputOnly: qmenuRoot.normalized.length === 0

    Rectangle {
        width: parent.width
        height: Theme.barHeight
        anchors.top: parent.top
        color: Theme.bg

        RowLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.preferredWidth: inputOnly ? parent.width : Math.floor(parent.width * 0.20)
                Layout.fillHeight: true
                color: Theme.bg
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    spacing: 8
                    Text {
                        text: qmenuRoot.prompt
                        color: Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 13
                        verticalAlignment: Text.AlignVCenter
                        visible: text !== ""
                    }
                    TextInput {
                        id: entry
                        Layout.fillWidth: true
                        color: Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 13
                        focus: true
                        activeFocusOnTab: false
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: qmenuRoot.query = text
                        onAccepted: qmenuRoot.acceptCurrent()
                        // No list, no navigation: an input-only menu (Translate) leaves the
                        // arrows to the text caret instead of swallowing them.
                        Keys.onPressed: event => {
                            if (qmenuRoot.handleKey(event, true, inputOnly))
                                event.accepted = true;
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            visible: entry.text === "" && qmenuRoot.placeholder !== ""
                            text: qmenuRoot.placeholder
                            color: Theme.fg
                            opacity: 0.35
                            font.family: Theme.monoFont
                            font.pixelSize: 13
                        }
                    }
                }
            }

            ListView {
                id: listView
                visible: !inputOnly
                Layout.fillWidth: true
                Layout.fillHeight: true
                orientation: ListView.Horizontal
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: 0
                model: qmenuRoot.filtered
                currentIndex: qmenuRoot.selectedIndex
                onCurrentIndexChanged: {
                    if (currentIndex >= 0)
                        Nav.follow(listView, currentIndex);
                }
                LayoutMirroring.enabled: false
                delegate: Rectangle {
                    id: del
                    required property var modelData
                    required property int index
                    width: Math.max(150, delText.implicitWidth + 16)
                    height: ListView.view.height
                    color: qmenuRoot.selectedIndex === index ? Theme.fg : "transparent"
                    Text {
                        id: delText
                        anchors.centerIn: parent
                        text: del.modelData.label
                        color: qmenuRoot.selectedIndex === index ? Theme.bg : Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 13
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignLeft
                        LayoutMirroring.enabled: false
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton) {
                                if (qmenuRoot.selectedIndex === del.index)
                                    qmenuRoot.acceptCurrent();
                                else
                                    qmenuRoot.selectedIndex = del.index;
                            }
                        }
                    }
                }
            }
        }

        Component.onCompleted: if (qmenuRoot.visible)
            entry.forceActiveFocus()
        Connections {
            target: qmenuRoot
            function onVisibleChanged() {
                if (qmenuRoot.visible)
                    entry.forceActiveFocus();
            }
        }
    }
}
