pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// One scan of ~/Backgrounds, shared by both pickers, random picks and the
// frame warmer. `root` is sink for the scan so a refresh keeps the previous
// list on screen until the new one lands.
Scope {
    id: lib

    readonly property string home: Quickshell.env("HOME")
    readonly property string root: home + "/Backgrounds"
    readonly property string liveDir: root + "/Live"

    property var images: []
    property var videos: []
    property bool ready: false
    property int revision: 0

    // Images directly in ~/Backgrounds (what the random picker uses).
    readonly property var rootImages: images.filter(p => p.indexOf("/", root.length + 1) === -1)

    property string _out: ""
    // Joined lists of the previous scan, so an unchanged rescan keeps the current
    // arrays (and the pickers' models) alive instead of rebuilding them.
    property string _imagesKey: ""
    property string _videosKey: ""

    function fileName(path) {
        return path ? path.substring(path.lastIndexOf("/") + 1) : "";
    }

    function categoryOf(path) {
        let rel = path;
        if (rel.startsWith(root))
            rel = rel.substring(root.length);
        rel = rel.replace(/^\/+/, "");
        const parts = rel.split("/");
        return parts.length === 1 ? "Root" : parts[0];
    }

    function reload() {
        if (scan.running)
            return;
        _out = "";
        scan.running = true;
    }

    Component.onCompleted: reload()

    Process {
        id: scan
        command: ["sh", "-c", "find \"$1\" -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\)" + " ! -path \"$1/Live/*\" ! -path '*/brave/*' ! -path '*/.git/*' 2>/dev/null | sort |" + " while IFS= read -r f; do printf 'I%s\\n' \"$f\"; done\n" + "find \"$2\" -maxdepth 1 -type f \\( -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.webm'" + " -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.avi' -o -iname '*.gif' \\) 2>/dev/null | sort |" + " while IFS= read -r f; do printf 'V%s\\n' \"$f\"; done", "sh", lib.root, lib.liveDir]
        stdout: SplitParser {
            onRead: data => lib._out += data + "\n"
        }
        onExited: {
            const imgs = [];
            const vids = [];
            const lines = lib._out.split("\n");
            for (let i = 0; i < lines.length; i++) {
                const line = lines[i];
                if (line.length < 2)
                    continue;
                if (line[0] === "I")
                    imgs.push(line.substring(1));
                else if (line[0] === "V")
                    vids.push(line.substring(1));
            }
            const imagesKey = imgs.join("\n");
            const videosKey = vids.join("\n");
            if (imagesKey !== lib._imagesKey) {
                lib._imagesKey = imagesKey;
                lib.images = imgs;
            }
            if (videosKey !== lib._videosKey) {
                lib._videosKey = videosKey;
                lib.videos = vids;
            }
            lib.ready = true;
            lib.revision++;
        }
    }
}
