import QtQuick
import QtQuick.Layouts

// Icon badge + title/subtitle + optional trailing slot, back, refresh and close
// actions, shared by the modal pickers.
RowLayout {
    id: header

    property string icon: ""
    property int iconSize: 14
    property string title: ""
    property int titlePixelSize: 14
    property int titleMaxWidth: -1
    property string subtitle: ""
    property color iconColor: Theme.fg
    property string iconFamily: Theme.nerdFont
    property color subtitleColor: Theme.fg
    property real subtitleOpacity: 0.55
    property bool showBack: false
    property string backIcon: "\uf060"
    property bool showRefresh: false
    property string refreshIcon: "\uf021"
    property bool showClose: true
    property string closeIcon: "\uf00d"
    property bool trailingVisible: true

    signal back
    signal refresh
    signal close

    // Anything placed here sits after the title and before the action buttons.
    default property alias trailing: trailingSlot.data

    Layout.fillWidth: true
    Layout.preferredHeight: 32
    spacing: 10

    Rectangle {
        implicitWidth: 32
        implicitHeight: 32
        radius: 8
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        Text {
            anchors.centerIn: parent
            text: header.icon
            color: header.iconColor
            font.family: header.iconFamily
            font.pixelSize: header.iconSize
        }
    }

    ColumnLayout {
        Layout.fillWidth: true

        spacing: 2
        Text {
            visible: header.title !== ""
            text: header.title
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: header.titlePixelSize
            font.bold: true
            Layout.fillWidth: true
            Layout.maximumWidth: header.titleMaxWidth > 0 ? header.titleMaxWidth : Number.POSITIVE_INFINITY
            elide: Text.ElideRight
        }
        Text {
            visible: header.subtitle !== ""
            text: header.subtitle
            color: header.subtitleColor
            opacity: header.subtitleOpacity
            font.family: Theme.monoFont
            font.pixelSize: 11
            Layout.fillWidth: true
            elide: Text.ElideRight
        }
    }

    Item {
        id: trailingSlot
        Layout.alignment: Qt.AlignVCenter
        visible: header.trailingVisible && children.length > 0
        implicitWidth: childrenRect.width
        implicitHeight: 28
    }

    Rectangle {
        visible: header.showBack
        implicitWidth: 28
        implicitHeight: 28
        radius: 14
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        Text {
            anchors.centerIn: parent
            text: header.backIcon
            color: Theme.fg
            font.family: Theme.nerdFont
            font.pixelSize: 12
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: header.back()
        }
    }

    Rectangle {
        visible: header.showRefresh
        implicitWidth: 28
        implicitHeight: 28
        radius: 14
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        Text {
            anchors.centerIn: parent
            text: header.refreshIcon
            color: Theme.fg
            opacity: 0.6
            font.family: Theme.nerdFont
            font.pixelSize: 11
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: header.refresh()
        }
    }

    Rectangle {
        visible: header.showClose
        implicitWidth: 28
        implicitHeight: 28
        radius: 14
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        Text {
            anchors.centerIn: parent
            text: header.closeIcon
            color: Theme.fg
            opacity: 0.55
            font.family: Theme.nerdFont
            font.pixelSize: 11
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: header.close()
        }
    }
}
