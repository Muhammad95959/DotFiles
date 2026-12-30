import QtQuick
import QtQuick.Layouts

// Right-click action sheet used by the clipboard-style top drawer pickers.
Rectangle {
    id: menu

    property string title: ""
    property var actions: []

    signal triggered(string action)

    width: Math.max(340, actions.length * 80 + 20)
    height: 124
    anchors.centerIn: parent
    color: Theme.bgAlt
    border.color: Theme.border
    border.width: 1
    radius: Theme.radiusMd
    z: 100

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: menu.title
            color: Theme.fg
            opacity: 0.75
            font.family: Theme.monoFont
            font.pixelSize: 11
            textFormat: Text.PlainText
            elide: Text.ElideRight
            maximumLineCount: 2
            wrapMode: Text.WrapAnywhere
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: menu.actions
                Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    height: 26
                    radius: 4
                    color: hover.containsMouse ? Theme.surfaceHover : Theme.surface

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        color: modelData.danger ? Theme.urgent : Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 10
                    }

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: menu.triggered(modelData.action)
                    }
                }
            }
        }
    }
}
