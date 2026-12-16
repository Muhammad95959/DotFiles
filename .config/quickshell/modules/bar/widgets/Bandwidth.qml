pragma ComponentBehavior: Bound
import QtQuick

import "../../common"
import ".."

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mBandwidthPad
        height: 1
    }
    Rectangle {
        height: Theme.barHeight
        width: bwRow.implicitWidth
        color: "transparent"
        Row {
            id: bwRow
            anchors.centerIn: parent
            spacing: Theme.pBandwidthIconGap
            Text {
                text: "⇣⇡"
                color: Theme.fg
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.bandwidthIconVerticalOffset
            }
            Row {
                spacing: Theme.pBandwidthUnitGap
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.bandwidthTextVerticalOffset
                Row {
                    spacing: 0
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        text: BarState.bwHead(BarState.bwValue)
                        color: Theme.fg
                        opacity: 0.2
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fontSizeText
                        font.bold: true
                    }
                    Text {
                        text: BarState.bwTail(BarState.bwValue)
                        color: Theme.fg
                        opacity: 0.7
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fontSizeText
                        font.bold: true
                    }
                }
                Text {
                    text: BarState.bwUnit
                    color: Theme.fg
                    opacity: 0.7
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fontSizeText
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }
    Item {
        width: Theme.mBandwidthPad
        height: 1
    }
}
