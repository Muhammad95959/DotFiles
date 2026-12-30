pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

QtObject {
    function shQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function fileUrl(path) {
        if (!path)
            return "";
        return "file://" + String(path).split("/").map(p => p === "" ? "" : encodeURIComponent(p)).join("/");
    }

    function hashPath(p) {
        let h = 5381;
        let g = 0;
        for (let i = 0; i < p.length; i++) {
            const c = p.charCodeAt(i);
            h = (h * 33 + c) % 4294967296;
            g = (g * 65599 + c) % 4294967296;
        }
        return (h >>> 0).toString(36) + "_" + (g >>> 0).toString(36);
    }
}
