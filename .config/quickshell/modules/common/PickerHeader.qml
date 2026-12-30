import QtQuick
import QtQuick.Layouts

// Search header used by the clipboard-style top drawer pickers.
Rectangle {
    id: header

    property alias text: searchField.text
    property string icon: "\uf002 "
    property string placeholder: "Search…"
    property string countText: ""
    property bool dimCount: false
    property int pixelSize: 13
    property var keyHandler: null

    signal typed(string text)
    signal accepted
    signal clearRequested

    function forceActiveFocus() {
        searchField.forceActiveFocus();
    }

    Layout.fillWidth: true
    height: 42
    color: Theme.bg

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 2
        color: Theme.border
        opacity: 0.6
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 10

        Text {
            text: header.icon
            color: Theme.fg
            opacity: 0.85
            font.family: Theme.nerdFont
            font.pixelSize: 14
        }

        TextInput {
            id: searchField
            Layout.fillWidth: true
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: header.pixelSize
            focus: true
            activeFocusOnTab: false
            onTextChanged: header.typed(searchField.text)
            onAccepted: header.accepted()
            Keys.onPressed: event => {
                if (header.keyHandler && header.keyHandler(event))
                    event.accepted = true;
            }

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: header.placeholder
                color: Theme.fg
                opacity: 0.45
                font.family: Theme.monoFont
                font.pixelSize: header.pixelSize
                visible: searchField.text === ""
            }
        }

        Text {
            visible: searchField.text !== ""
            text: "\uf00d"
            color: Theme.fg
            opacity: 0.55
            font.family: Theme.nerdFont
            font.pixelSize: 12
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: header.clearRequested()
            }
        }

        Text {
            text: header.countText
            color: Theme.fg
            opacity: header.dimCount ? 0.25 : 0.45
            font.family: Theme.monoFont
            font.pixelSize: 11
        }
    }
}
