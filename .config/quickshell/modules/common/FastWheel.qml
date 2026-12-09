import QtQuick

// Faster mouse-wheel scrolling for GridViews (~1.7 rows per notch).
WheelHandler {
    id: wheel

    property var view: null
    property real rowsPerNotch: 1.7

    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onWheel: event => {
        const v = wheel.view;
        if (!v)
            return;
        const angle = event.angleDelta.y;
        const pixel = event.pixelDelta.y;
        if (angle === 0 && pixel === 0)
            return;
        const maxY = Math.max(0, v.contentHeight - v.height);
        let next;
        if (angle !== 0) {
            const cell = v.cellHeight || (v.height / 5);
            next = v.contentY + (angle > 0 ? -1 : 1) * cell * wheel.rowsPerNotch;
        } else {
            next = v.contentY - pixel;
        }
        v.contentY = Math.max(0, Math.min(maxY, next));
        event.accepted = true;
    }
}
