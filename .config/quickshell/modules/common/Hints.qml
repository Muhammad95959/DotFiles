import QtQuick

// Alt-hint state for one picker. Holding Alt underlines the shortcut letter of
// every chip, so the letters are discoverable without a legend line.
//
// One instance per modal, never a singleton: "Alt is down" is window state, and
// two open pickers must not share it. Reset on open/close like any other flag.
QtObject {
    property bool held: false

    readonly property int textFormat: held ? Text.RichText : Text.PlainText

    // Press carries two cases: the Alt key itself, or any key already holding it.
    function press(event) {
        if (!event)
            return;
        if (event.key === Qt.Key_Alt || (event.modifiers & Qt.AltModifier))
            held = true;
    }

    // Release only clears on a real Alt release; anything else re-checks the
    // modifier mask, which is what keeps the flag honest after Alt+Tab.
    function release(event) {
        if (!event)
            return;
        held = event.key === Qt.Key_Alt ? false : Boolean(event.modifiers & Qt.AltModifier);
    }

    function reset() {
        held = false;
    }

    // Underline `hint` in `label`: ("Active", "c") becomes A<u>c</u>tive, which is
    // how two chips can both start with A. `at` pins the position for labels that
    // repeat a letter ("Type Pass" wants index 5, not 0); without it the first
    // match wins. A hint with no home in the label is prefixed instead of being
    // silently dropped.
    function underline(label, hint, at) {
        const text = String(label === undefined || label === null ? "" : label);
        const h = String(hint === undefined || hint === null ? "" : hint);
        if (!held)
            return text;
        let i = -1;
        if (at !== undefined && at !== null && at >= 0 && at < text.length)
            i = at;
        else if (h !== "")
            i = text.toLowerCase().indexOf(h.toLowerCase());
        if (i < 0)
            return h === "" ? text : "<u>" + h + "</u> " + text;
        return text.slice(0, i) + "<u>" + text.charAt(i) + "</u>" + text.slice(i + 1);
    }

    // Does this key press carry the chip's hint letter?
    function matches(event, hint) {
        const h = String(hint === undefined || hint === null ? "" : hint);
        if (!event || h === "")
            return false;
        return event.key === h.toUpperCase().charCodeAt(0);
    }

    // First item in `items` whose `hint` this press carries, or null. Lets a
    // module dispatch Alt+letter in two lines instead of one branch per chip.
    function find(event, items) {
        if (!event || !items)
            return null;
        for (let i = 0; i < items.length; i++)
            if (matches(event, items[i].hint))
                return items[i];
        return null;
    }
}
