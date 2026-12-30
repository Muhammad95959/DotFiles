import QtQuick
import QtQuick.Layouts

// Footer legend shared by the clipboard-style top drawer pickers.
Rectangle {
    id: footer

    property var hints: []
    property bool showMore: false
    property string countText: ""

    Layout.fillWidth: true
    height: 28
    color: Theme.surface
    radius: Theme.radiusSm

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 10

        KeyHints {
            items: footer.hints
        }

        Item {
            Layout.fillWidth: true
        }

        Text {
            visible: footer.showMore
            text: "scroll for more"
            color: Theme.fg
            opacity: 0.4
            font.family: Theme.monoFont
            font.pixelSize: 10
        }

        Text {
            text: footer.countText
            color: Theme.fg
            opacity: 0.45
            font.family: Theme.monoFont
            font.pixelSize: 10
        }
    }
}
