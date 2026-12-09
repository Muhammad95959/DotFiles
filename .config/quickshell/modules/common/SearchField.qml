import QtQuick
import QtQuick.Layouts

// The search row used by every filterable picker. Key handling stays with the
// module: hook `onKeyPressed` / `onKeyReleased` and set `event.accepted` there.
Rectangle {
    id: field

    property alias text: input.text
    property alias input: input
    property string icon: ""
    property string placeholder: "Search…"
    property int pixelSize: 14
    property string clearIcon: "\uf00d"

    signal accepted
    signal keyPressed(var event)
    signal keyReleased(var event)
    signal cleared
    signal edited(string text)

    function forceActiveFocus() {
        input.forceActiveFocus();
    }

    Layout.fillWidth: true
    implicitHeight: 42
    radius: Theme.radiusMd
    color: Theme.surface
    border.color: input.activeFocus ? Qt.alpha(Theme.fg, 0.40) : Theme.border
    border.width: 1

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 8

        Text {
            visible: field.icon !== ""
            text: field.icon
            color: Theme.fg
            opacity: 0.55
            font.family: Theme.nerdFont
            font.pixelSize: 14
        }

        TextInput {
            id: input
            Layout.fillWidth: true
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: field.pixelSize
            focus: true
            activeFocusOnTab: false
            onAccepted: field.accepted()
            onTextChanged: field.edited(input.text)
            Keys.onPressed: event => field.keyPressed(event)
            Keys.onReleased: event => field.keyReleased(event)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                visible: input.text === ""
                text: field.placeholder
                color: Theme.fg
                opacity: 0.45
                font.family: Theme.monoFont
                font.pixelSize: field.pixelSize
            }
        }

        Text {
            visible: input.text !== ""
            text: field.clearIcon
            color: Theme.fg
            opacity: 0.55
            font.family: Theme.nerdFont
            font.pixelSize: 12
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    input.text = "";
                    field.cleared();
                }
            }
        }
    }
}
