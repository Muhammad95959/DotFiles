pragma ComponentBehavior: Bound
import QtQuick

import "../../common"
import ".."

Rectangle {
    visible: BarState.submapName !== ""
    width: submapText.implicitWidth + Theme.pSubmapInnerPad * 2
    height: Theme.barHeight - 4
    color: Theme.fg
    anchors.verticalCenter: parent.verticalCenter
    radius: 4
    Text {
        id: submapText
        anchors.centerIn: parent
        text: BarState.submapName
        color: Theme.bg
        font.family: Theme.monoFont
        font.pixelSize: Theme.fontSizeText
        font.bold: true
        bottomPadding: 2
    }
}
