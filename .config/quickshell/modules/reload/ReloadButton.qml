import QtQuick
import Quickshell.Widgets

import "../common"

// Clickable surface shared by the reload popup's buttons.
WrapperMouseArea {
    id: button

    property bool danger: false
    property real padding: 4
    default property alias content: box.data

    margin: padding
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor

    WrapperRectangle {
        id: box
        radius: 5

        color: button.danger ? (button.pressed ? Qt.tint(Theme.surface, Qt.alpha(Theme.urgent, 0.8)) : button.containsMouse ? Theme.urgent : Theme.surface) : (button.pressed ? Qt.tint(Theme.surface, Qt.alpha(Theme.accent, 0.3)) : button.containsMouse ? Qt.tint(Theme.surface, Qt.alpha(Theme.accent, 0.5)) : Theme.surface)

        border.color: button.danger ? (button.pressed ? Qt.tint(Theme.border, Qt.alpha(Theme.urgent, 0.8)) : button.containsMouse ? Theme.urgent : Theme.border) : (button.pressed ? Qt.tint(Theme.border, Qt.alpha(Theme.accent, 0.7)) : button.containsMouse ? Theme.accent : Theme.border)

        Behavior on color {
            ColorAnimation {
                duration: 100
            }
        }
        Behavior on border.color {
            ColorAnimation {
                duration: 100
            }
        }
    }
}
