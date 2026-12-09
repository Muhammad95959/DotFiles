pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// Cached first frames for live wallpapers.
//
// Cache entries are keyed by <sha1(video path)>-<mtime>, so a replaced video
// can never show its old still and a failed extraction is retried on the next
// scan. A full size still (for the wallpaper layer) and a thumbnail (for the
// picker) are produced in one pass.
Scope {
    id: store

    readonly property string home: Quickshell.env("HOME")
    readonly property string cacheBase: {
        const x = Quickshell.env("XDG_CACHE_HOME");
        return (x && x.length > 0 ? x : home + "/.cache") + "/quickshell/wallpaper";
    }
    readonly property string stillDir: cacheBase + "/stills"
    readonly property string thumbDir: cacheBase + "/thumbs"
    // Old URL-encoded cache from the previous implementation.
    readonly property string legacyDir: cacheBase.substring(0, cacheBase.lastIndexOf("/")) + "/live-frames"

    // True once the cache has been listed and every video has a key. The
    // wallpaper layer waits for it before restoring a live wallpaper, so the
    // cached still is painted from the first frame.
    property bool indexed: false
    // Bumped whenever a still or thumbnail appears (or the cache changes).
    property int revision: 0

    property var _keys: ({})     // video path -> "<sha1>-<mtime>"
    property var _stills: ({})   // key -> true
    property var _thumbs: ({})
    property var _failed: ({})

    property var _queue: []
    property var _queued: ({})
    property string _active: ""

    property bool _listed: false
    property bool _indexedOnce: false
    property bool _indexing: false
    property bool _reindex: false
    property bool _fullIndex: false

    function stillFor(video) {
        if (!video)
            return "";
        const key = _keys[video];
        return key !== undefined && _stills[key] ? stillDir + "/" + key + ".jpg" : "";
    }

    function thumbFor(video) {
        if (!video)
            return "";
        const key = _keys[video];
        return key !== undefined && _thumbs[key] ? thumbDir + "/" + key + ".jpg" : "";
    }

    function hasFrame(video) {
        return stillFor(video) !== "";
    }

    // `priority` moves the video to the front of the queue (the live wallpaper
    // being switched to, ahead of the warm-up pass).
    function ensure(video, priority) {
        if (!video || _failed[video] || stillFor(video) !== "")
            return;
        if (_active === video || _queued[video])
            return;
        if (_keys[video] === undefined) {
            _runIndex([video], false);
            return;
        }
        _queued[video] = true;
        if (priority)
            _queue.unshift(video);
        else
            _queue.push(video);
        _pump();
    }

    function _mark(map, key) {
        const next = Object.assign({}, map);
        next[key] = true;
        return next;
    }

    function _tick() {
        if (_listed && _indexedOnce)
            store.indexed = true;
    }

    function _runIndex(list, full) {
        if (!list || list.length === 0) {
            _indexedOnce = true;
            _tick();
            return;
        }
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

    function _indexVideos() {
        _runIndex(WallpaperLibrary.ready ? WallpaperLibrary.videos : [], true);
    }

    // Extract every video's still in the background, so the picker fills in and
    // switching to a live wallpaper always has a frame ready.
    function warmUp() {
        if (!WallpaperLibrary.ready)
            return;
        const list = WallpaperLibrary.videos;
        let added = false;
        for (let i = 0; i < list.length; i++) {
            const v = list[i];
            if (_keys[v] === undefined || _failed[v] || stillFor(v) !== "" || _active === v || _queued[v])
                continue;
            _queued[v] = true;
            _queue.push(v);
            added = true;
        }
        if (added)
            _pump();
    }

    function _parseKeys(text, full) {
        // A full run knows every video that still exists; a single-path run only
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
            const video = line.substring(0, sep);
            const key = line.substring(sep + 1);
            if (key.length === 0)
                continue;
            if (next[video] !== key) {
                next[video] = key;
                changed = true;
            }
        }
        if (full && Object.keys(next).length !== Object.keys(before).length)
            changed = true;
        const keys = [];
        for (const video in next)
            keys.push(next[video]);
        store._keys = next;
        if (changed)
            _gc(keys);
    }

    function _gc(keys) {
        gcProc.command = ["sh", "-c", "keys=\" $* \"\n" + "for d in \"$1\" \"$2\"; do\n" + "  [ -d \"$d\" ] || continue\n" + "  for f in \"$d\"/*.jpg; do\n" + "    [ -e \"$f\" ] || continue\n" + "    b=${f##*/}; b=${b%.jpg}\n" + "    case \"$keys\" in *\" $b \"*) ;; *) rm -f -- \"$f\" ;; esac\n" + "  done\n" + "done", "sh", store.stillDir, store.thumbDir].concat(keys);
        gcProc.running = true;
    }

    function _dropUnknown(list) {
        const keep = [];
        for (let i = 0; i < list.length; i++) {
            const v = list[i];
            if (store._keys[v] !== undefined) {
                keep.push(v);
            } else {
                const failed = Object.assign({}, store._failed);
                failed[v] = true;
                store._failed = failed;
                const queued = Object.assign({}, store._queued);
                delete queued[v];
                store._queued = queued;
            }
        }
        return keep;
    }

    function _pump() {
        if (_active !== "" || _queue.length === 0)
            return;
        const v = _queue[0];
        if (_keys[v] === undefined) {
            _runIndex([v], false);
            return;
        }
        _queue.shift();
        const queued = Object.assign({}, _queued);
        delete queued[v];
        _queued = queued;
        if (stillFor(v) !== "") {
            _pump();
            return;
        }
        _active = v;
        const key = _keys[v];
        extractProc.command = ["sh", "-c", extractScript, "sh", v, stillDir, thumbDir, stillDir + "/" + key + ".jpg", thumbDir + "/" + key + ".jpg"];
        extractProc.running = true;
    }

    readonly property string extractScript: ["v=$1; sd=$2; td=$3; f=$4; t=$5", "mkdir -p \"$sd\" \"$td\"", "if [ ! -s \"$f\" ]; then", "  ffmpeg -nostdin -y -loglevel error -ss 1 -i \"$v\" -frames:v 1 -update 1 -q:v 3 -vf \"scale='min(1920,iw)':-2\" \"$f\" >/dev/null 2>&1", "  [ -s \"$f\" ] || ffmpeg -nostdin -y -loglevel error -i \"$v\" -frames:v 1 -update 1 -q:v 3 -vf \"scale='min(1920,iw)':-2\" \"$f\" >/dev/null 2>&1", "fi", "if [ ! -s \"$f\" ]; then echo fail; exit 0; fi", "if [ ! -s \"$t\" ]; then", "  ffmpeg -nostdin -y -loglevel error -i \"$f\" -frames:v 1 -update 1 -q:v 4 -vf \"scale=460:280:force_original_aspect_ratio=increase,crop=460:280\" \"$t\" >/dev/null 2>&1", "fi", "[ -s \"$t\" ] && echo ok || echo still"].join("\n")

    Component.onCompleted: {
        Quickshell.execDetached(["rm", "-rf", store.legacyDir]);
        _listed = false;
        listProc.running = true;
        _indexVideos();
    }

    Connections {
        target: WallpaperLibrary
        function onReadyChanged() {
            if (WallpaperLibrary.ready)
                store._indexVideos();
        }
        // The file list is cached between scans, so a replaced video only shows up
        // through the revision bump; re-indexing is just a path hash plus stat.
        function onRevisionChanged() {
            if (WallpaperLibrary.ready)
                store._indexVideos();
        }
    }

    // Existing cache files are known immediately, so a restart never re-runs
    // ffmpeg for stills that are already on disk.
    Process {
        id: listProc
        command: ["sh", "-c", "find \"$1\" \"$2\" -maxdepth 1 -type f -name '*.jpg' -printf '%h|%f\\n' 2>/dev/null", "sh", store.stillDir, store.thumbDir]
        stdout: SplitParser {
            onRead: data => {
                const sep = data.indexOf("|");
                if (sep <= 0)
                    return;
                const dir = data.substring(0, sep);
                let name = data.substring(sep + 1).trim();
                if (!name.endsWith(".jpg"))
                    return;
                name = name.substring(0, name.length - 4);
                if (dir === store.stillDir) {
                    const stills = Object.assign({}, store._stills);
                    stills[name] = true;
                    store._stills = stills;
                } else if (dir === store.thumbDir) {
                    const thumbs = Object.assign({}, store._thumbs);
                    thumbs[name] = true;
                    store._thumbs = thumbs;
                }
            }
        }
        onExited: {
            store._listed = true;
            store._tick();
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
            store._indexedOnce = true;
            store._indexing = false;
            store._queue = store._dropUnknown(store._queue);
            store._tick();
            store.revision++;
            if (store._reindex) {
                store._reindex = false;
                store._indexVideos();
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
            const video = store._active;
            store._active = "";
            const result = extractProc._out;
            extractProc._out = "";
            const key = store._keys[video];
            if (result.indexOf("fail") === 0) {
                store._failed = store._mark(store._failed, video);
            } else if (key !== undefined) {
                store._stills = store._mark(store._stills, key);
                if (result.indexOf("ok") === 0)
                    store._thumbs = store._mark(store._thumbs, key);
                store.revision++;
            }
            store._pump();
        }
    }

    Process {
        id: gcProc
    }
}
