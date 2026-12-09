import QtQuick
import Quickshell
import Quickshell.Widgets

import "../common"

// Icon that falls back to its label when the icon theme doesn't provide it.
Item {
    id: root

    required property string icon
    required property string label

    readonly property string iconSource: Quickshell.iconPath(root.icon, true)
    readonly property bool hasIcon: iconSource !== ""

    implicitWidth: hasIcon ? image.implicitWidth : fallback.implicitWidth
    implicitHeight: Math.max(image.implicitHeight, fallback.implicitHeight)

    IconImage {
        id: image
        source: root.iconSource
        implicitSize: 22
        visible: root.hasIcon
    }

    Text {
        id: fallback
        visible: !root.hasIcon
        text: root.label
        color: Theme.fg
    }
}
