pragma ComponentBehavior: Bound
import QtQuick

import "../../common"
import ".."

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    visible: BarState.kbLayoutReady
    Item {
        width: Theme.mLanguagePad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: langText.implicitWidth + 18
        color: "transparent"
        Row {
            anchors.centerIn: parent
            spacing: Theme.pLanguageIconGap
            Text {
                text: "󰌌"
                color: Theme.fg
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeLanguageIcon
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.languageIconVerticalOffset
            }
            Text {
                id: langText
                text: BarState.kbLayout
                color: Theme.fg
                opacity: 0.7
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText - 1.5
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.languageTextVerticalOffset
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: BarState.cycleKbLayout()
        }
    }
    Item {
        width: Theme.mLanguagePad
        height: 1
    }
}
