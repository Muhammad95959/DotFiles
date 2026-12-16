pragma ComponentBehavior: Bound
import QtQuick

import "../../common"

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mSepPad
        height: 1
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "❯"
        color: Theme.fg
        font.family: Theme.monoFont
        font.pixelSize: Theme.fontSizeText
        font.bold: true
    }
    Item {
        width: Theme.mSepPad
        height: 1
    }
}
