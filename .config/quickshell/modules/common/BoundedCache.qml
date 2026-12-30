pragma ComponentBehavior: Bound
import QtQuick

QtObject {
    id: cache

    property int maxChars: 16384
    property int maxBytes: 400000
    property var items: []
    property int bytes: 0

    function get(id) {
        for (let i = 0; i < items.length; i++) {
            if (items[i].id === id)
                return items[i].text;
        }
        return null;
    }

    function put(id, text) {
        if (!id)
            return;
        text = String(text);
        if (text.length > maxChars)
            text = text.substring(0, maxChars);
        const old = get(id);
        let list = items.filter(e => e.id !== id);
        let size = bytes - (old === null ? 0 : old.length);
        list.push({
            id: id,
            text: text
        });
        size += text.length;
        while (size > maxBytes && list.length > 1)
            size -= list.shift().text.length;
        items = list;
        bytes = size;
    }

    function drop(id) {
        const old = get(id);
        if (old === null)
            return;
        items = items.filter(e => e.id !== id);
        bytes -= old.length;
    }

    function clear() {
        items = [];
        bytes = 0;
    }
}
