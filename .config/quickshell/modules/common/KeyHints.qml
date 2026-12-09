import QtQuick
import QtQuick.Layouts

// Footer legend. Entries are either labels or "|" for the thin divider.
// items: ["↵ Launch", "|", "Esc Close"]
// An entry can also be { text, visible, color, opacity, bold, family } when a
// legend has conditional or tinted items.
RowLayout {
    id: hints

    property var items: []
    property string family: Theme.monoFont
    property int pixelSize: 10
    property bool bold: true

    Layout.alignment: Qt.AlignHCenter
    spacing: 10

    Repeater {
        model: hints.items
        delegate: Item {
            id: cell
            required property var modelData
            readonly property var entry: (cell.modelData !== null && typeof cell.modelData === "object") ? cell.modelData : ({
                    text: cell.modelData
                })
            readonly property string labelText: cell.entry && cell.entry.text !== undefined && cell.entry.text !== null ? String(cell.entry.text) : ""
            readonly property bool isSeparator: cell.labelText === "|"
            readonly property bool shown: cell.entry && cell.entry.visible !== undefined ? Boolean(cell.entry.visible) : true

            visible: cell.shown
            implicitWidth: cell.isSeparator ? 1 : label.implicitWidth
            implicitHeight: cell.isSeparator ? 10 : label.implicitHeight
            Layout.preferredWidth: implicitWidth
            Layout.preferredHeight: implicitHeight

            Text {
                id: label
                visible: !cell.isSeparator
                text: cell.isSeparator ? "" : cell.labelText
                color: cell.entry && cell.entry.color !== undefined ? cell.entry.color : Theme.fg
                opacity: cell.entry && cell.entry.opacity !== undefined ? cell.entry.opacity : 0.85
                font.family: cell.entry && cell.entry.family !== undefined ? cell.entry.family : hints.family
                font.pixelSize: cell.entry && cell.entry.pixelSize !== undefined ? cell.entry.pixelSize : hints.pixelSize
                font.bold: cell.entry && cell.entry.bold !== undefined ? cell.entry.bold : hints.bold
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: cell.isSeparator
                width: 1
                height: 10
                color: Theme.border
                opacity: 0.6
            }
        }
    }
}
