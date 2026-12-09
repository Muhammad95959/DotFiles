import QtQuick

// Draggable progress line for a Flickable/GridView. Bind `target` to the view.
Item {
    id: handle

    property var target: null
    property int minThumb: 24

    implicitHeight: 8

    readonly property bool scrollable: target !== null && target.contentHeight > target.height
    readonly property real ratio: {
        if (!handle.scrollable)
            return 0;
        const area = target.visibleArea ? target.visibleArea.heightRatio : 0;
        return Math.max(handle.minThumb / Math.max(1, handle.width), area);
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: 1
        color: Theme.border
        opacity: 0.6
    }

    Rectangle {
        id: thumb
        y: (handle.height - height) / 2
        height: 3
        radius: 1.5
        width: handle.scrollable ? handle.width * handle.ratio : 0
        Binding {
            target: thumb
            property: "x"
            when: !mouse.drag.active
            value: {
                if (!handle.scrollable)
                    return 0;
                const maxY = handle.target.contentHeight - handle.target.height;
                return (handle.target.contentY / Math.max(1, maxY)) * (handle.width - thumb.width);
            }
        }
        color: mouse.containsMouse || mouse.drag.active ? Theme.fg : Qt.alpha(Theme.fg, 0.55)
        opacity: handle.scrollable ? 1 : 0
        visible: handle.scrollable
        Behavior on color {
            ColorAnimation {
                duration: 120
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: 150
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        drag.target: thumb
        drag.axis: Drag.XAxis
        drag.minimumX: 0
        drag.maximumX: handle.width - thumb.width
        onWheel: wheel => wheel.accepted = false
        onPositionChanged: pointer => {
            if (!drag.active || !handle.scrollable)
                return;
            const ratio = thumb.x / Math.max(1, handle.width - thumb.width);
            handle.target.contentY = ratio * (handle.target.contentHeight - handle.target.height);
        }
        onPressed: pointer => {
            if (!handle.scrollable)
                return;
            if (pointer.x < thumb.x || pointer.x > thumb.x + thumb.width) {
                const ratio = (pointer.x - thumb.width / 2) / Math.max(1, handle.width - thumb.width);
                const clamped = Math.max(0, Math.min(1, ratio));
                handle.target.contentY = clamped * (handle.target.contentHeight - handle.target.height);
            }
        }
    }
}
