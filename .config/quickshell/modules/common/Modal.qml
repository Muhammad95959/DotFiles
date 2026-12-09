import QtQuick

import Quickshell
import Quickshell.Wayland

// Fullscreen overlay that every picker shares: dimmed backdrop, outside-click
// dismissal and an exclusive keyboard surface. Content goes into `body`, on top
// of the backdrop.
PanelWindow {
    id: modal

    property string namespace: "quickshell-modal"
    property bool dismissOnClick: true
    signal dismissed

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: modal.namespace
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    default property alias content: body.data

    Rectangle {
        anchors.fill: parent
        color: Theme.dim
    }

    MouseArea {
        anchors.fill: parent
        enabled: modal.dismissOnClick
        onClicked: modal.dismissed()
    }

    Item {
        id: body
        anchors.fill: parent
    }
}
