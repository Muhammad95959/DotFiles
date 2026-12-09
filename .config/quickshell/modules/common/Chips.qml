import QtQuick
import QtQuick.Layouts

// The pill row a picker uses to switch views. Shape, selected colours and the
// Alt underline are defined here once; what a chip means, and how it filters,
// stays in the module that owns the data.
//
// Wrap it in a Flickable when the row can outgrow the panel.
RowLayout {
    id: chips

    property var items: []
    property string current: ""
    // Hints instance. Omit it and the row simply has no Alt support.
    property var hints: null
    // function(item) -> string, appended after the label (a count, usually).
    property var badge: null
    // function(item) -> bool, gives a chip the urgent tint (failures).
    property var accent: null

    signal picked(string key)

    spacing: 8

    function labelOf(item) {
        const base = String(item.label === undefined || item.label === null ? item.key : item.label);
        const marked = chips.hints ? chips.hints.underline(base, item.hint, item.at) : base;
        const extra = chips.badge ? String(chips.badge(item)) : "";
        return extra === "" ? marked : marked + " " + extra;
    }

    Repeater {
        model: chips.items

        Rectangle {
            id: pill
            required property var modelData

            readonly property bool selected: chips.current === modelData.key
            readonly property bool tinted: chips.accent ? Boolean(chips.accent(modelData)) : false
            readonly property color fill: pill.tinted ? Theme.urgent : Theme.fg

            height: 28
            width: pillText.implicitWidth + 22
            radius: 14
            color: pill.selected ? pill.fill : Theme.surface
            border.color: pill.selected ? pill.fill : Theme.border
            border.width: 1

            Text {
                id: pillText
                anchors.centerIn: parent
                text: chips.labelOf(pill.modelData)
                textFormat: chips.hints ? chips.hints.textFormat : Text.PlainText
                color: pill.selected ? Theme.bg : (pill.tinted ? Theme.urgent : Theme.fg)
                font.family: Theme.monoFont
                font.pixelSize: 11
                font.bold: pill.selected
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: chips.picked(pill.modelData.key)
            }
        }
    }
}
