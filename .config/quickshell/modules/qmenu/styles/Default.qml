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

    readonly property int rowHeight: 34
    readonly property int rowSpacing: 4
    readonly property int shownRows: Math.min(qmenuRoot.rowsVisible, Math.max(1, qmenuRoot.filtered.length))

    Rectangle {
        width: 420
        height: Math.min(420, col.implicitHeight + 32)
        anchors.centerIn: parent
        radius: Theme.radiusLg
        color: Theme.bg
        border.color: Theme.border
        border.width: 1
        clip: true
        LayoutMirroring.enabled: false
        // Swallow clicks on the panel so only the backdrop dismisses the menu.
        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            ModalHeader {
                icon: "\uf002"
                title: qmenuRoot.prompt
                titlePixelSize: 13
                subtitle: qmenuRoot.filtered.length + " / " + qmenuRoot.normalized.length
                onClose: qmenuRoot.close()
            }

            SearchField {
                id: searchField
                pixelSize: 13
                placeholder: qmenuRoot.placeholder
                onEdited: text => qmenuRoot.query = text
                onCleared: qmenuRoot.query = ""
                onAccepted: qmenuRoot.acceptCurrent()
                onKeyPressed: event => {
                    if (qmenuRoot.handleKey(event, false, false))
                        event.accepted = true;
                }
            }

            ListView {
                id: listView
                Layout.fillWidth: true
                Layout.preferredHeight: shownRows * rowHeight + (shownRows - 1) * rowSpacing
                Layout.fillHeight: false
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: rowSpacing
                model: qmenuRoot.filtered
                currentIndex: qmenuRoot.selectedIndex
                onCurrentIndexChanged: {
                    if (currentIndex >= 0) {
                        if (currentIndex !== qmenuRoot.selectedIndex)
                            qmenuRoot.selectedIndex = currentIndex;
                        Nav.follow(listView, currentIndex);
                    }
                }
                delegate: Rectangle {
                    id: del
                    required property var modelData
                    required property int index
                    width: listView.width
                    height: rowHeight
                    radius: Theme.radiusSm
                    color: qmenuRoot.selectedIndex === index ? Theme.surfaceHover : Theme.surface
                    border.color: qmenuRoot.selectedIndex === index ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                    border.width: 1
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10
                        Text {
                            text: del.modelData.label
                            color: Theme.fg
                            font.family: Theme.monoFont
                            font.pixelSize: 12
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            font.bold: qmenuRoot.selectedIndex === del.index
                            horizontalAlignment: Text.AlignLeft
                            LayoutMirroring.enabled: false
                        }
                        Text {
                            text: del.modelData.detail
                            color: Theme.fg
                            opacity: 0.45
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            visible: del.modelData.detail !== ""
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignLeft
                            LayoutMirroring.enabled: false
                            Layout.preferredWidth: Math.min(180, implicitWidth)
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (qmenuRoot.selectedIndex === del.index)
                                qmenuRoot.acceptCurrent();
                            else
                                qmenuRoot.selectedIndex = del.index;
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    visible: qmenuRoot.filtered.length === 0
                    text: qmenuRoot.normalized.length === 0 ? "No items" : "No match for \"" + qmenuRoot.query + "\""
                    color: Theme.fg
                    opacity: 0.55
                    font.family: Theme.monoFont
                    font.pixelSize: 12
                }
            }
        }

        Component.onCompleted: if (qmenuRoot.visible)
            searchField.forceActiveFocus()
        Connections {
            target: qmenuRoot
            function onVisibleChanged() {
                if (qmenuRoot.visible)
                    searchField.forceActiveFocus();
            }
        }
    }
}
