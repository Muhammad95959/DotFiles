pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Io

// Single source of truth for the wallpaper intent.
//
//   mode       "static" | "live"
//   staticPath wallpaper for the static layer
//   livePath   video for the live layer
//   animate    fade (true) or cut (false), consumed by the next transition
//   revision   bumped on every intent change, screens sequence their own
//              transitions from it and from what they are currently showing
//
// Previews live in a separate overlay (previewMode/previewPath) and are
// discarded on any mode switch or persistent selection. The JSON document is
// the only persisted state; the ~/Backgrounds links mirror only the persisted
// selection, never a preview.
Scope {
    id: state

    readonly property string home: Quickshell.env("HOME")
    // The picture other tools show (hyprlock): the static wallpaper, or the
    // cached first frame when a live wallpaper is active.
    readonly property string activeLink: home + "/Backgrounds/active"
    readonly property string liveLink: home + "/Backgrounds/Live/active"
    readonly property string stateDir: {
        const x = Quickshell.env("XDG_STATE_HOME");
        return (x && x.length > 0 ? x : home + "/.local/state") + "/quickshell";
    }
    readonly property string stateFile: stateDir + "/wallpaper.json"

    property string mode: "static"
    property string staticPath: ""
    property string livePath: ""
    // Transient preview overlay. Empty previewMode means nothing is previewed.
    property string previewMode: ""
    property string previewPath: ""

    readonly property string effectiveMode: previewMode !== "" ? previewMode : mode
    readonly property string effectiveStaticPath: previewMode === "static" ? previewPath : staticPath
    readonly property string effectiveLivePath: previewMode === "live" ? previewPath : livePath

    // True once the persisted intent has been read (or migrated). Screens wait
    // for it before painting anything.
    property bool restored: false
    property bool animate: false
    property int revision: 0

    readonly property bool isLiveActive: effectiveMode === "live" && effectiveLivePath !== ""

    // Set by anything that changes the intent, so a slow restore cannot clobber
    // a choice made right after startup.
    property bool _touched: false
    // A migrated state is written back once, so the JSON becomes the source of
    // truth instead of re-reading the legacy files on every start.
    property bool _needsWrite: false
    // What activeLink currently resolves to, so the mirror is only rewritten
    // when the picture changes.
    property string _mirroredTo: ""

    function fileUrl(path) {
        if (!path)
            return "";
        return "file://" + path.split("/").map(c => c === "" ? "" : encodeURIComponent(c)).join("/");
    }

    // A live wallpaper has no image of its own, so the link points at its cached
    // first frame. That frame only appears once the cache has extracted it, so
    // this also runs on every cache revision; until then the static wallpaper
    // stands in rather than leaving a broken link behind.
    function _mirror() {
        let target = state.mode === "live" ? WallpaperFrames.stillFor(state.livePath) : "";
        if (target === "")
            target = state.staticPath;
        if (target === "" || target === state._mirroredTo)
            return;
        state._mirroredTo = target;
        Quickshell.execDetached(["ln", "-sfnr", target, state.activeLink]);
    }

    function setStatic(path, animate, persist) {
        if (!path)
            return;
        const resolved = path.startsWith("/") ? path : home + "/Backgrounds/" + path;
        if (persist === false) {
            previewMode = "static";
            previewPath = resolved;
            _emit(animate !== false);
            return;
        }
        _touched = true;
        previewMode = "";
        previewPath = "";
        mode = "static";
        staticPath = resolved;
        _write();
        _emit(animate !== false);
    }

    function setLive(path, animate, persist) {
        if (!path)
            return;
        if (persist === false) {
            previewMode = "live";
            previewPath = path;
            _emit(animate !== false);
            return;
        }
        _touched = true;
        previewMode = "";
        previewPath = "";
        mode = "live";
        livePath = path;
        _write();
        _emit(animate !== false);
    }

    function setLiveFile(file, animate, persist) {
        if (!file)
            return;
        setLive(file.startsWith("/") ? file : home + "/Backgrounds/Live/" + file, animate, persist);
    }

    function toggleMode() {
        const target = isLiveActive ? "static" : "live";
        if ((target === "static" && staticPath === "") || (target === "live" && livePath === ""))
            return;
        _touched = true;
        previewMode = "";
        previewPath = "";
        mode = target;
        _write();
        _emit(true);
    }

    function _emit(animate) {
        state.animate = animate;
        state.revision++;
        _mirror();
    }

    function _write() {
        const doc = JSON.stringify({
            version: 1,
            mode: state.mode,
            static: state.staticPath,
            live: state.livePath
        });
        const script = "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/wallpaper.json.tmp\" && mv -f \"$1/wallpaper.json.tmp\" \"$1/wallpaper.json\"";
        Quickshell.execDetached(["sh", "-c", script, "sh", state.stateDir, doc]);
        if (state.livePath !== "")
            Quickshell.execDetached(["ln", "-sfnr", state.livePath, state.liveLink]);
        _mirror();
    }

    function _restore(text) {
        let doc = null;
        try {
            doc = JSON.parse(text);
        } catch (e) {
            doc = null;
        }
        if (doc && typeof doc === "object") {
            if (!state._touched) {
                state.staticPath = typeof doc.static === "string" ? doc.static : "";
                state.livePath = typeof doc.live === "string" ? doc.live : "";
                state.mode = doc.mode === "live" ? "live" : "static";
            }
            state._finishRestore();
            return;
        }
        // No document yet (first run after the old file/link based state).
        state._needsWrite = true;
        migrateProc.running = true;
    }

    function _migrated(line) {
        const i = line.indexOf(":");
        if (i < 0 || state._touched)
            return;
        const key = line.substring(0, i);
        const value = line.substring(i + 1).trim();
        if (key === "mode")
            state.mode = value === "live" ? "live" : "static";
        else if (key === "static" && value.length > 0) {
            // A live wallpaper leaves its cached still behind; that is not a static
            // wallpaper and the still is garbage collected.
            if (!value.startsWith(WallpaperFrames.stillDir + "/"))
                state.staticPath = value;
        } else if (key === "live" && value.length > 0)
            state.livePath = value;
    }

    function _finishRestore() {
        if (state.restored)
            return;
        state.animate = false;
        state.restored = true;
        state.revision++;
        _mirror();
        if (state._needsWrite) {
            state._needsWrite = false;
            state._write();
            Quickshell.execDetached(["rm", "-f", state.stateDir + "/wallpaper-mode"]);
        }
    }

    Component.onCompleted: readProc.running = true

    // Frames are extracted in the background, so a live wallpaper's still may
    // appear after the link was first written.
    Connections {
        target: WallpaperFrames
        function onRevisionChanged() {
            state._mirror();
        }
    }

    Process {
        id: readProc
        property string _out: ""
        command: ["cat", state.stateFile]
        stdout: SplitParser {
            onRead: data => readProc._out += data + "\n"
        }
        onExited: state._restore(readProc._out)
    }

    Process {
        id: migrateProc
        command: ["sh", "-c", "m=$(cat \"$1/wallpaper-mode\" 2>/dev/null || true)\n" + "s=$(readlink -e \"$2\" 2>/dev/null || true)\n" + "l=$(readlink -e \"$3\" 2>/dev/null || true)\n" + "printf 'mode:%s\\nstatic:%s\\nlive:%s\\n' \"$m\" \"$s\" \"$l\"", "sh", state.stateDir, state.activeLink, state.liveLink]
        stdout: SplitParser {
            onRead: data => state._migrated(data)
        }
        onExited: state._finishRestore()
    }
}
