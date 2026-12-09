pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// Cached 460x280 thumbnails for static wallpapers, keyed by
// <sha1(path)>-<mtime>, so a replaced file regenerates and a deleted one is
// collected. The picker paints the original file until a thumb exists, then
// swaps to the small cached copy.
Scope {
    id: store

    readonly property string home: Quickshell.env("HOME")
    readonly property string cacheBase: {
        const x = Quickshell.env("XDG_CACHE_HOME");
        return (x && x.length > 0 ? x : home + "/.cache") + "/quickshell/wallpaper";
    }
    readonly property string thumbDir: cacheBase + "/imgthumbs"

    // Bumped whenever a thumbnail appears (or the cache changes).
    property int revision: 0

    property var _keys: ({})     // image path -> "<sha1>-<mtime>"
    property var _files: ({})    // key -> true
    property var _failed: ({})
    property var _queue: []
    property var _queued: ({})
    property string _active: ""

    property bool _indexing: false
    property bool _reindex: false
    property bool _fullIndex: false

    function thumbFor(path) {
        if (!path)
            return "";
        const key = _keys[path];
        return key !== undefined && _files[key] ? thumbDir + "/" + key + ".jpg" : "";
    }

    // `priority` moves the path to the front of the queue (cards currently on
    // screen), ahead of the warm-up pass.
    function ensure(path, priority) {
        if (!path || _failed[path] || thumbFor(path) !== "")
            return;
        if (_active === path || _queued[path])
            return;
        if (_keys[path] === undefined) {
            _runIndex([path], false);
            return;
        }
        _queued[path] = true;
        if (priority)
            _queue.unshift(path);
        else
            _queue.push(path);
        _pump();
    }

    // Extract every wallpaper's thumbnail in the background, so navigating the
    // picker never has to decode a full size image.
    function warmUp() {
        if (!WallpaperLibrary.ready)
            return;
        const list = WallpaperLibrary.images;
        let added = false;
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (_keys[p] === undefined || _failed[p] || thumbFor(p) !== "" || _active === p || _queued[p])
                continue;
            _queued[p] = true;
            _queue.push(p);
            added = true;
        }
        if (added)
            _pump();
    }

    function _runIndex(list, full) {
        if (!list || list.length === 0)
            return;
        if (_indexing) {
            _reindex = true;
            return;
        }
        _indexing = true;
        _fullIndex = full === true;
        const script = "for p in \"$@\"; do\n" + "  [ -f \"$p\" ] || continue\n" + "  h=$(printf '%s' \"$p\" | sha1sum | cut -d' ' -f1)\n" + "  m=$(stat -c %Y \"$p\" 2>/dev/null || echo 0)\n" + "  z=$(stat -c %s \"$p\" 2>/dev/null || echo 0)\n" + "  printf '%s|%s-%s-%s\\n' \"$p\" \"$h\" \"$m\" \"$z\"\n" + "done";
        indexProc.command = ["sh", "-c", script, "sh"].concat(list);
        indexProc.running = true;
    }

    function _indexImages() {
        _runIndex(WallpaperLibrary.ready ? WallpaperLibrary.images : [], true);
    }

    function _parseKeys(text, full) {
        // A full run knows every image that still exists; a single-path run only
        // merges into the current map.
        const before = store._keys;
        const next = full ? ({}) : Object.assign({}, before);
        const lines = text.split("\n");
        let changed = false;
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const sep = line.lastIndexOf("|");
            if (sep <= 0)
                continue;
            const path = line.substring(0, sep);
            const key = line.substring(sep + 1);
            if (key.length === 0)
                continue;
            if (next[path] !== key) {
                next[path] = key;
                changed = true;
            }
        }
        if (full && Object.keys(next).length !== Object.keys(before).length)
            changed = true;
        const keys = [];
        for (const path in next)
            keys.push(next[path]);
        store._keys = next;
        if (changed)
            _gc(keys);
    }

    function _gc(keys) {
        gcProc.command = ["sh", "-c", "keys=\" $* \"\n" + "for f in \"$1\"/*.jpg; do\n" + "  [ -e \"$f\" ] || continue\n" + "  b=${f##*/}; b=${b%.jpg}\n" + "  case \"$keys\" in *\" $b \"*) ;; *) rm -f -- \"$f\" ;; esac\n" + "done", "sh", store.thumbDir].concat(keys);
        gcProc.running = true;
    }

    function _dropUnknown(list) {
        const keep = [];
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (store._keys[p] !== undefined) {
                keep.push(p);
            } else {
                const failed = Object.assign({}, store._failed);
                failed[p] = true;
                store._failed = failed;
                const queued = Object.assign({}, store._queued);
                delete queued[p];
                store._queued = queued;
            }
        }
        return keep;
    }

    function _pump() {
        if (_active !== "" || _queue.length === 0)
            return;
        const p = _queue[0];
        if (_keys[p] === undefined) {
            _runIndex([p], false);
            return;
        }
        _queue.shift();
        const queued = Object.assign({}, _queued);
        delete queued[p];
        _queued = queued;
        if (thumbFor(p) !== "") {
            _pump();
            return;
        }
        _active = p;
        const key = _keys[p];
        extractProc.command = ["sh", "-c", extractScript, "sh", p, thumbDir, thumbDir + "/" + key + ".jpg"];
        extractProc.running = true;
    }

    readonly property string extractScript: ["p=$1; d=$2; out=$3", "mkdir -p \"$d\"", "tmp=\"$out.tmp.jpg\"", "ffmpeg -nostdin -y -loglevel error -i \"$p\" -frames:v 1 -update 1 -q:v 4" + " -vf \"scale=460:280:force_original_aspect_ratio=increase,crop=460:280\" \"$tmp\" >/dev/null 2>&1", "if [ -s \"$tmp\" ]; then mv -f \"$tmp\" \"$out\"; echo ok; else rm -f \"$tmp\"; echo fail; fi"].join("\n")

    Component.onCompleted: {
        listProc.running = true;
        if (WallpaperLibrary.ready)
            store._indexImages();
    }

    Connections {
        target: WallpaperLibrary
        function onReadyChanged() {
            if (WallpaperLibrary.ready)
                store._indexImages();
        }
        // The file list is cached between scans, so a replaced image only shows up
        // through the revision bump; re-indexing is just a path hash plus stat.
        function onRevisionChanged() {
            if (WallpaperLibrary.ready)
                store._indexImages();
        }
    }

    // Existing thumbnails are known immediately, so a restart never re-runs
    // ffmpeg for one that is already on disk.
    Process {
        id: listProc
        command: ["sh", "-c", "find \"$1\" -maxdepth 1 -type f -name '*.jpg' -printf '%f\\n' 2>/dev/null", "sh", store.thumbDir]
        stdout: SplitParser {
            onRead: data => {
                let name = data.trim();
                if (!name.endsWith(".jpg"))
                    return;
                name = name.substring(0, name.length - 4);
                const files = Object.assign({}, store._files);
                files[name] = true;
                store._files = files;
            }
        }
        onExited: {
            store.revision++;
        }
    }

    Process {
        id: indexProc
        property string _out: ""
        stdout: SplitParser {
            onRead: data => indexProc._out += data + "\n"
        }
        onExited: {
            const out = indexProc._out;
            indexProc._out = "";
            store._parseKeys(out, store._fullIndex);
            store._failed = ({});
            store._indexing = false;
            store._queue = store._dropUnknown(store._queue);
            store.revision++;
            if (store._reindex) {
                store._reindex = false;
                store._indexImages();
            }
            store.warmUp();
            store._pump();
        }
    }

    Process {
        id: extractProc
        property string _out: ""
        stdout: SplitParser {
            onRead: data => extractProc._out += data.trim()
        }
        onExited: {
            const path = store._active;
            store._active = "";
            const result = extractProc._out;
            extractProc._out = "";
            const key = store._keys[path];
            if (result.indexOf("ok") === 0 && key !== undefined) {
                const files = Object.assign({}, store._files);
                files[key] = true;
                store._files = files;
                store.revision++;
            } else if (key !== undefined) {
                store._failed = Object.assign({}, store._failed, ({
                        [path]: true
                    }));
            }
            store._pump();
        }
    }

    Process {
        id: gcProc
    }
}
