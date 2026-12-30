pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland // GlobalShortcut
import Quickshell.Io

import "../common"

Scope {
    id: root

    // ── Lifecycle ────────────────────────────────────────────────────────
    property bool visible: false
    property bool _everOpened: false
    property var _screen: null
    property int _epoch: 0
    property bool _loading: false
    property bool _refreshPending: false

    // ── History blob (raw text, no object graph) ─────────────────────────
    property string _topId: ""
    property string sourceFilter: "All"

    BlobIndex {
        id: blob
    }

    // ── View ─────────────────────────────────────────────────────────────
    property string _typed: ""
    property string query: ""
    property var _matched: []
    property var _entries: []
    property string _appliedQuery: ""
    property int _scanPos: 0
    property int _pageLimit: 2 * pageSize
    property int selectedIndex: 0
    property string _selId: ""
    property bool _pinTop: false
    property int scrollNonce: 0
    property int fieldClearNonce: 0

    readonly property int rowHeight: 42
    readonly property int visibleRows: 8
    readonly property int listSpacing: 2
    readonly property int listMargins: 2
    readonly property int drawerHeight: 470
    readonly property int pageSize: 160
    readonly property int contentHeight: visibleRows * rowHeight + (visibleRows - 1) * listSpacing + listMargins * 2

    ListModel {
        id: listModel
    }

    // ── Preview ──────────────────────────────────────────────────────────
    property string previewTitle: ""
    property string previewPath: ""
    property bool previewIsUrl: false
    property string previewThumbPath: ""
    property string previewMeta: ""
    property string previewUpdateId: ""
    property string _previewRequestId: ""
    readonly property int maxMetaChars: 4096
    readonly property int previewDebounceMs: 25
    readonly property int postActivateRefreshMs: 600

    BoundedCache {
        id: metaCache
        maxChars: root.maxMetaChars
        maxBytes: 200000
    }

    // ── Thumbnails ───────────────────────────────────────────────────────
    property string thumbDir: "/tmp/quickshell-mpv"
    readonly property int maxThumbs: 4
    readonly property int thumbSize: 640

    RenderQueue {
        id: renderQueue
        enabled: root.visible
        cacheDir: root.thumbDir
        maxBatch: root.maxThumbs
        commandBuilder: function(batch) {
            return root.thumbBatchCommand(batch);
        }
        onBatchFinished: root.schedulePreview()
    }

    // ── Overlays ─────────────────────────────────────────────────────────
    property int _menuIndex: -1
    property var _deleteQueue: []

    readonly property string deleteSource: [
        "import os, re, sys",
        "target = sys.argv[1]",
        "p = os.path.join(os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config'), 'mpv', 'history.log')",
        "try:",
        "    with open(p, 'rb') as f:",
        "        lines = f.read().splitlines(keepends=True)",
        "except OSError:",
        "    sys.exit(0)",
        "out, removed = [], 0",
        "for raw in lines:",
        "    s = raw.decode('utf-8', 'surrogateescape').rstrip('\\r\\n')",
        "    m = re.match(r'^\\[.*?\\] \"(.*?)\" \\| (.*)$', s)",
        "    if m:",
        "        path = m.group(2).strip()",
        "        is_url = re.match(r'^[A-Za-z][A-Za-z0-9+.-]*://', path) is not None",
        "        if not is_url:",
        "            path = os.path.expanduser(path)",
        "        if path == target:",
        "            removed += 1",
        "            continue",
        "    out.append(raw)",
        "if removed:",
        "    tmp = p + '.tmp'",
        "    with open(tmp, 'wb') as f:",
        "        f.writelines(out)",
        "    os.chmod(tmp, os.stat(p).st_mode)",
        "    os.replace(tmp, p)"
    ].join("\n");

    readonly property string pySource: [
        "import os, re, sys",
        "limit = int(sys.argv[1]) if len(sys.argv) > 1 else 1000",
        "p = os.path.join(os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config'), 'mpv', 'history.log')",
        "out, seen = [], set()",
        "try:",
        "    lines = open(p, encoding='utf-8', errors='ignore').read().splitlines()",
        "except OSError:",
        "    lines = []",
        "for raw in reversed(lines):",
        "    m = re.match(r'^\\[.*?\\] \"(.*?)\" \\| (.*)$', raw)",
        "    if not m:",
        "        continue",
        "    title, path = m.group(1).strip(), m.group(2).strip()",
        "    if not path:",
        "        continue",
        "    is_url = re.match(r'^[A-Za-z][A-Za-z0-9+.-]*://', path) is not None",
        "    if not is_url:",
        "        path = os.path.expanduser(path)",
        "        if not os.path.exists(path):",
        "            continue",
        "    if path in seen:",
        "        continue",
        "    seen.add(path)",
        "    if not title:",
        "        title = os.path.basename(path) or path",
        "    title = title.replace('\\t', ' ').replace('\\r', ' ').replace('\\n', ' ')",
        "    path = path.replace('\\t', ' ').replace('\\r', ' ').replace('\\n', ' ')",
        "    out.append(path + '\\t' + title)",
        "    if len(out) >= limit:",
        "        break",
        "sys.stdout.write('\\n'.join(out))",
        "if out:",
        "    sys.stdout.write('\\n')"
    ].join("\n");

    // ════════════════════════════════════════════════════════════════════
    // Blob helpers
    // ════════════════════════════════════════════════════════════════════
    function thumbPathForPath(path) {
        return thumbDir + "/" + Util.hashPath(path) + ".png";
    }

    function filterLabel() {
        return sourceFilter === "File" ? "Files" : sourceFilter;
    }

    function parseLine(i) {
        const line = blob.lineAt(i);
        if (!line)
            return null;
        const tab = line.indexOf("\t");
        if (tab <= 0)
            return null;
        const path = line.substring(0, tab);
        const title = line.substring(tab + 1) || path;
        const isUrl = /^[A-Za-z][A-Za-z0-9+.-]*:\/\//.test(path);
        return {
            id: path,
            path: path,
            title: title,
            name: title,
            isUrl: isUrl,
            thumbPath: isUrl ? "" : thumbPathForPath(path),
            line: i
        };
    }

    function entryFor(i) {
        if (i < 0 || i >= blob.lineCount)
            return null;
        const hit = blob.entryAt(i);
        if (hit !== undefined)
            return hit;
        const e = parseLine(i);
        blob.setEntry(i, e);
        return e;
    }

    // ════════════════════════════════════════════════════════════════════
    // Search + window
    // ════════════════════════════════════════════════════════════════════
    function rowFor(e) {
        return {
            title: e.title,
            thumbPath: e.thumbPath,
            isUrl: e.isUrl
        };
    }

    function buildWindow(reset) {
        if (reset) {
            _entries = [];
            _scanPos = 0;
            listModel.clear();
        }
        const m = _matched;
        while (_entries.length < _pageLimit && _scanPos < m.length) {
            const e = entryFor(m[_scanPos]);
            _scanPos++;
            if (!e)
                continue;
            _entries.push(e);
            listModel.append(rowFor(e));
        }
    }

    function refilter() {
        let hits = blob.filterIndices(query);
        if (sourceFilter !== "All") {
            const wantUrl = sourceFilter === "Url";
            const filtered = [];
            for (let i = 0; i < hits.length; i++) {
                const e = entryFor(hits[i]);
                if (e && e.isUrl === wantUrl)
                    filtered.push(hits[i]);
            }
            hits = filtered;
        }
        _matched = hits;
        if (query !== _appliedQuery) {
            _appliedQuery = query;
            _pageLimit = 2 * pageSize;
        }
        buildWindow(true);
        scrollNonce++;
        restoreSelection();
    }

    function restoreSelection() {
        const n = _entries.length;
        if (n === 0) {
            _selId = "";
            selectedIndex = 0;
            showPreview();
            return;
        }
        let at = -1;
        if (_pinTop)
            at = 0;
        else if (_selId !== "") {
            for (let i = 0; i < n; i++)
                if (_entries[i].id === _selId) {
                    at = i;
                    break;
                }
        }
        if (at < 0)
            at = Math.max(0, Math.min(selectedIndex, n - 1));
        const changed = selectedIndex !== at;
        if (changed)
            selectedIndex = at;
        _selId = _entries[at].id;
        if (!changed) {
            showPreview();
            schedulePreview();
        }
    }

    function loadMore() {
        if (_entries.length < _matched.length) {
            _pageLimit += pageSize;
            buildWindow(false);
            return;
        }
        if (!blob.fullLoaded)
            requestFull();
    }

    function setSourceFilter(f) {
        if (sourceFilter === f)
            return;
        sourceFilter = f;
        _pageLimit = 2 * pageSize;
        _selId = "";
        selectedIndex = 0;
        refilter();
    }

    // ════════════════════════════════════════════════════════════════════
    // Navigation
    // ════════════════════════════════════════════════════════════════════
    function rememberSel() {
        const e = _entries[selectedIndex];
        if (e)
            _selId = e.id;
    }

    function move(delta) {
        _pinTop = false;
        selectedIndex = Nav.wrap(_entries.length, selectedIndex, delta);
    }

    function moveNoWrap(delta) {
        _pinTop = false;
        selectedIndex = Nav.clamp(_entries.length, selectedIndex, delta);
    }

    function moveTo(i) {
        _pinTop = false;
        selectedIndex = Nav.at(_entries.length, i);
    }

    function pageMove(dir) {
        _pinTop = false;
        selectedIndex = Nav.page(_entries.length, selectedIndex, 1, visibleRows, dir);
    }

    onSelectedIndexChanged: {
        if (selectedIndex >= _entries.length && _entries.length > 0) {
            selectedIndex = _entries.length - 1;
            return;
        }
        rememberSel();
        showPreview();
        schedulePreview();
        requestSelThumb();
    }

    // ════════════════════════════════════════════════════════════════════
    // Open / close / refresh
    // ════════════════════════════════════════════════════════════════════
    function toggle() {
        visible ? close() : open();
    }

    function open() {
        if (visible)
            return;
        _everOpened = true;
        _screen = Screens.focusedScreen();
        _typed = "";
        query = "";
        sourceFilter = "All";
        _pageLimit = 2 * pageSize;
        _selId = "";
        _pinTop = true;
        selectedIndex = 0;
        _menuIndex = -1;
        // Clear the field before mapping so the first frame is already empty.
        resetFieldText();
        visible = true;
        refilter();
        showPreview();
        schedulePreview();
        refresh();
    }

    function close() {
        if (!visible && !_everOpened)
            return;
        // Only hide and release resources. Query/selection/field text stay put:
        // resetting them here rebuilds the list while the surface is torn down.
        visible = false;
        queryTimer.stop();
        renderQueue.cancel();
    }

    function refresh() {
        if (fastProc.running || fullProc.running) {
            _refreshPending = true;
            return;
        }
        _loading = true;
        fastProc.ep = _epoch;
        fastProc.running = true;
    }

    function requestFull() {
        if (fullProc.running)
            return;
        fullProc.ep = _epoch;
        fullProc.running = true;
    }

    function ingestFast(t, ep) {
        if (ep !== _epoch)
            return;
        if (t.length === 0)
            return;
        const nl = t.indexOf("\n");
        const line = nl < 0 ? t : t.substring(0, nl);
        const tab = line.indexOf("\t");
        const id = tab < 0 ? line : line.substring(0, tab);
        if (id === "")
            return;
        if (id === _topId && blob.lineCount > 0)
            return;
        _topId = id;
        blob.setBlob(t, false);
        refilter();
        requestFull();
    }

    function ingestFull(t, ep) {
        if (ep !== _epoch)
            return;
        if (t.length === 0) {
            if (blob.lineCount > 0) {
                blob.setBlob("", true);
                _topId = "";
                refilter();
            } else {
                blob.fullLoaded = true;
            }
            _loading = false;
            return;
        }
        if (t === blob.blob) {
            blob.fullLoaded = true;
            _topId = blob.firstId("\t");
            _loading = false;
            return;
        }
        blob.setBlob(t, true);
        _topId = blob.firstId("\t");
        refilter();
        _loading = false;
    }

    function onFastExit() {
        _loading = false;
        if (_refreshPending) {
            _refreshPending = false;
            Qt.callLater(() => root.refresh());
        }
    }

    // ════════════════════════════════════════════════════════════════════
    // Open / copy path
    // ════════════════════════════════════════════════════════════════════
    function copyPath(e) {
        if (!e)
            return;
        copyProc.command = ["sh", "-c", "printf '%s' \"$1\" | wl-copy -t \"$2\"", "sh", e.path, "text/plain;charset=utf-8"];
        copyProc.running = true;
    }

    function activateAt(idx, keepOpen) {
        const e = _entries[idx];
        if (!e)
            return;
        Quickshell.execDetached(["mpv", "--", e.path]);
        _menuIndex = -1;
        if (!keepOpen)
            close();
        postActivateTimer.restart();
    }

    // ════════════════════════════════════════════════════════════════════
    // Delete
    // ════════════════════════════════════════════════════════════════════
    function deleteSelected() {
        const e = _entries[selectedIndex];
        if (e)
            deleteEntry(e);
    }

    function deleteEntry(e) {
        if (!e || !e.path)
            return;
        const li = blob.lineIndexOfId(e.path);
        if (li < 0)
            return;
        metaCache.drop(e.path);
        _deleteQueue.push(e.path);
        _menuIndex = -1;
        removeLineAt(li);
        startNextDelete();
    }

    function removeLineAt(li) {
        if (li < 0 || li >= blob.starts.length)
            return;
        const s = blob.starts[li];
        const e = (li + 1 < blob.starts.length) ? blob.starts[li + 1] : blob.blob.length;
        blob.setBlob(blob.blob.substring(0, s) + blob.blob.substring(e), blob.fullLoaded);
        _topId = blob.firstId("\t");
        if (blob.lineCount === 0)
            blob.fullLoaded = true;

        // shift matches rather than rebuilding the window: a model reset drops the scroll position
        const old = _matched;
        const matched = [];
        let removedPos = -1;
        for (let i = 0; i < old.length; i++) {
            if (old[i] === li) {
                removedPos = i;
                continue;
            }
            matched.push(old[i] > li ? old[i] - 1 : old[i]);
        }
        _matched = matched;
        if (removedPos >= 0 && removedPos < _scanPos)
            _scanPos--;

        let wi = -1;
        for (let i = 0; i < _entries.length; i++) {
            if (_entries[i].line === li)
                wi = i;
            else if (_entries[i].line > li)
                _entries[i].line--;
        }
        if (wi >= 0) {
            _entries.splice(wi, 1);
            if (wi < listModel.count)
                listModel.remove(wi);
        }
        buildWindow(false);

        let si = selectedIndex;
        if (si >= _entries.length)
            si = _entries.length - 1;
        if (si < 0)
            si = 0;
        scrollNonce++;
        if (si !== selectedIndex)
            selectedIndex = si;
        else {
            _selId = _entries.length > 0 ? _entries[si].id : "";
            showPreview();
            schedulePreview();
            requestSelThumb();
        }
    }

    function startNextDelete() {
        if (_deleteQueue.length === 0 || deleteProc.running)
            return;
        const path = _deleteQueue.shift();
        deleteProc.command = ["python3", "-c", root.deleteSource, path];
        deleteProc.running = true;
    }

    // ════════════════════════════════════════════════════════════════════
    // Metadata preview cache
    // ════════════════════════════════════════════════════════════════════
    function metaHasVideo(t) {
        return /^width=\d+/m.test(t) && /^height=\d+/m.test(t);
    }

    function metaSummary(t) {
        if (!t)
            return "";
        const dur = t.match(/^duration=([0-9.]+)/m);
        const w = t.match(/^width=(\d+)/m);
        const h = t.match(/^height=(\d+)/m);
        const size = t.match(/^size=(\d+)/m);
        const bits = [];
        if (dur) {
            const total = Math.round(Number(dur[1]));
            if (total > 0) {
                const hh = Math.floor(total / 3600);
                const mm = Math.floor((total % 3600) / 60);
                const ss = String(total % 60);
                const ss2 = ss.length < 2 ? "0" + ss : ss;
                if (hh > 0)
                    bits.push(hh + ":" + (mm < 10 ? "0" + mm : String(mm)) + ":" + ss2);
                else
                    bits.push(mm + ":" + ss2);
            }
        }
        if (w && h)
            bits.push(w[1] + "×" + h[1]);
        if (size) {
            const b = Number(size[1]);
            bits.push(b >= 1073741824 ? (b / 1073741824).toFixed(2) + " GB" : b >= 1048576 ? (b / 1048576).toFixed(1) + " MB" : b >= 1024 ? Math.round(b / 1024) + " KB" : b + " B");
        }
        return bits.join(" • ");
    }

    function showPreview() {
        if (!visible)
            return;
        const n = _entries.length;
        if (n === 0 || selectedIndex < 0 || selectedIndex >= n) {
            previewTitle = "";
            previewPath = "";
            previewIsUrl = false;
            previewThumbPath = "";
            previewMeta = "";
            previewUpdateId = "";
            _previewRequestId = "";
            return;
        }
        const e = _entries[selectedIndex];
        if (e.id === previewUpdateId)
            return;
        previewUpdateId = e.id;
        _previewRequestId = e.id;
        previewTitle = e.title;
        previewPath = e.path;
        previewIsUrl = e.isUrl;
        previewThumbPath = e.thumbPath;
        const hit = metaCache.get(e.id);
        previewMeta = hit !== null ? hit : "";
    }

    function fetchPreview() {
        if (!visible)
            return;
        const n = _entries.length;
        if (selectedIndex < 0 || selectedIndex >= n)
            return;
        const e = _entries[selectedIndex];
        if (e.id !== _previewRequestId)
            return;
        if (e.isUrl)
            return;
        if (!renderQueue.isReady(e.thumbPath))
            requestThumbs([e], true);
        if (metaCache.get(e.id) !== null)
            return;
        if (metaProc.running)
            return;
        metaProc.command = ["sh", "-c", "printf '__ID__%s\\n' \"$1\"; exec timeout 6 ffprobe -v error -show_entries format=duration,size:stream=width,height -of default=noprint_wrappers=1 \"$1\" 2>/dev/null | head -c " + maxMetaChars, "sh", e.path];
        metaProc.running = true;
    }

    function ingestMeta(raw) {
        const nl = raw.indexOf("\n");
        if (nl < 4)
            return;
        const head = raw.substring(0, nl);
        if (head.substring(0, 6) !== "__ID__")
            return;
        const id = head.substring(6);
        const body = raw.substring(nl + 1);
        metaCache.put(id, body);
        if (id !== _previewRequestId)
            return;
        previewMeta = body;
        prefetchTimer.restart();
    }

    function prefetchNext() {
        if (!visible)
            return;
        if (prefetchProc.running || metaProc.running)
            return;
        const i = selectedIndex + 1;
        if (i >= _entries.length)
            return;
        const e = _entries[i];
        if (!e || e.isUrl)
            return;
        if (metaCache.get(e.id) !== null)
            return;
        prefetchProc.command = ["sh", "-c", "printf '__ID__%s\\n' \"$1\"; exec timeout 6 ffprobe -v error -show_entries format=duration,size:stream=width,height -of default=noprint_wrappers=1 \"$1\" 2>/dev/null | head -c " + maxMetaChars, "sh", e.path];
        prefetchProc.running = true;
    }

    function schedulePreview() {
        previewTimer.restart();
    }

    // ════════════════════════════════════════════════════════════════════
    // Video thumbnails
    // ════════════════════════════════════════════════════════════════════
    function thumbSource(path) {
        if (!path || !renderQueue.isReady(path))
            return "";
        return Util.fileUrl(path);
    }

    function renderScript() {
        return "mkdir -p " + Util.shQuote(thumbDir) + "; while [ $# -gt 0 ]; do "
            + "p=\"$1\"; out=\"$2\"; shift 2; "
            + "[ -s \"$out\" ] && { echo \"READY:$out\"; continue; }; "
            + "base=\"${out%.png}\"; tmp=\"$base.tmp.png\"; rm -f \"$tmp\"; "
            + "if timeout 15 ffmpegthumbnailer -i \"$p\" -o \"$tmp\" -s " + thumbSize + " -t 10% -q 7 >/dev/null 2>&1 && [ -s \"$tmp\" ]; then "
            + "mv -f \"$tmp\" \"$out\"; echo \"READY:$out\"; "
            + "else rm -f \"$tmp\"; fi; done";
    }

    function thumbBatchCommand(batch) {
        const cmd = ["sh", "-c", renderScript(), "sh"];
        for (let i = 0; i < batch.length; i++) {
            cmd.push(batch[i].path);
            cmd.push(batch[i].thumbPath);
        }
        return cmd;
    }

    function requestThumbs(entries, front) {
        if (!entries || entries.length === 0 || !visible)
            return;
        const items = [];
        for (let i = 0; i < entries.length; i++) {
            const e = entries[i];
            if (e && !e.isUrl && e.path && e.thumbPath)
                items.push(e);
        }
        if (items.length > 0)
            renderQueue.requestItems(items, !!front);
    }

    function requestSelThumb() {
        const e = _entries[selectedIndex];
        if (e)
            requestThumbs([e], true);
    }

    // ════════════════════════════════════════════════════════════════════
    // Keyboard
    // ════════════════════════════════════════════════════════════════════
    function onTyped(t) {
        if (t === _typed)
            return;
        _typed = t;
        if (t === query)
            return;
        queryTimer.restart();
    }

    function resetFieldText() {
        fieldClearNonce++;
    }

    function clearSearch() {
        _typed = "";
        query = "";
        _pageLimit = 2 * pageSize;
        _selId = "";
        selectedIndex = 0;
        resetFieldText();
        refilter();
    }

    function handleKey(event) {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        const alt = (event.modifiers & Qt.AltModifier) !== 0;
        const k = event.key;

        if (alt) {
            if (k === Qt.Key_A) {
                setSourceFilter("All");
                return true;
            }
            if (k === Qt.Key_F) {
                setSourceFilter("File");
                return true;
            }
            if (k === Qt.Key_U) {
                setSourceFilter("Url");
                return true;
            }
        }
        if (k === Qt.Key_Escape) {
            if (_menuIndex >= 0) {
                _menuIndex = -1;
                return true;
            }
            if (_typed !== "" || query !== "")
                clearSearch();
            else
                close();
            return true;
        }
        if (ctrl && k === Qt.Key_R) {
            refresh();
            return true;
        }
        if (ctrl && k === Qt.Key_Y) {
            copyPath(_entries[selectedIndex]);
            return true;
        }
        if (k === Qt.Key_Delete) {
            deleteSelected();
            return true;
        }
        if (k === Qt.Key_Up) {
            moveNoWrap(-1);
            return true;
        }
        if (k === Qt.Key_Down) {
            moveNoWrap(1);
            return true;
        }
        if (k === Qt.Key_PageUp) {
            pageMove(-1);
            return true;
        }
        if (k === Qt.Key_PageDown) {
            pageMove(1);
            return true;
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            activateAt(selectedIndex);
            return true;
        }
        if (k === Qt.Key_Tab) {
            move(shift ? -1 : 1);
            return true;
        }
        if (k === Qt.Key_Backtab) {
            move(-1);
            return true;
        }
        if (ctrl && k === Qt.Key_N) {
            moveNoWrap(1);
            return true;
        }
        if (ctrl && k === Qt.Key_P) {
            moveNoWrap(-1);
            return true;
        }
        if (k === Qt.Key_Home && _typed === "") {
            moveTo(0);
            return true;
        }
        if (k === Qt.Key_End && _typed === "") {
            moveTo(_entries.length - 1);
            return true;
        }
        return false;
    }

    // ════════════════════════════════════════════════════════════════════
    // Processes
    // ════════════════════════════════════════════════════════════════════
    Process {
        id: fastProc
        property int ep: 0
        running: false
        command: ["python3", "-c", root.pySource, "400"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.ingestFast(String(text || ""), fastProc.ep)
        }
        onExited: root.onFastExit()
    }

    Process {
        id: fullProc
        property int ep: 0
        running: false
        command: ["python3", "-c", root.pySource, "1000"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.ingestFull(String(text || ""), fullProc.ep)
        }
        onExited: {
            if (fullProc.ep === root._epoch) {
                root._loading = false;
                if (root._refreshPending) {
                    root._refreshPending = false;
                    Qt.callLater(() => root.refresh());
                }
            }
        }
    }

    Process {
        id: copyProc
        running: false
        onExited: (code, status) => {
            if (code !== 0)
                Quickshell.execDetached(["notify-send", "-t", "2500", "-a", "MPV History", "Copy failed", "wl-copy exit " + code]);
        }
    }

    Process {
        id: deleteProc
        running: false
        onExited: (code, status) => {
            if (code !== 0)
                Quickshell.execDetached(["notify-send", "-t", "2500", "-a", "MPV History", "Delete failed", "history.log update exit " + code]);
            if (root._deleteQueue.length > 0)
                root.startNextDelete();
        }
    }

    Process {
        id: metaProc
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.ingestMeta(String(text || ""))
        }
        onExited: root.schedulePreview()
    }

    Process {
        id: prefetchProc
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const raw = String(text || "");
                const nl = raw.indexOf("\n");
                if (nl < 7)
                    return;
                const head = raw.substring(0, nl);
                if (head.substring(0, 6) !== "__ID__")
                    return;
                metaCache.put(head.substring(6), raw.substring(nl + 1));
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════
    // Timers
    // ════════════════════════════════════════════════════════════════════
    Timer {
        id: queryTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (root._typed === root.query)
                return;
            root.query = root._typed;
            root._pageLimit = 2 * root.pageSize;
            root._selId = "";
            root.selectedIndex = 0;
            root.refilter();
        }
    }

    Timer {
        id: previewTimer
        interval: root.previewDebounceMs
        repeat: false
        onTriggered: root.fetchPreview()
    }

    Timer {
        id: prefetchTimer
        interval: 260
        repeat: false
        onTriggered: root.prefetchNext()
    }

    Timer {
        id: postActivateTimer
        interval: root.postActivateRefreshMs
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        id: warmTimer
        interval: 900
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        id: fullWarmTimer
        interval: 3200
        repeat: false
        onTriggered: root.requestFull()
    }

    Component.onCompleted: {
        renderQueue.prune();
        warmTimer.restart();
        fullWarmTimer.restart();
    }

    // ════════════════════════════════════════════════════════════════════
    // UI
    // ════════════════════════════════════════════════════════════════════
    LazyLoader {
        active: root.visible || root._everOpened

        Variants {
            model: root._screen ? [root._screen] : []
            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-mpv-history"
                onDismissed: root.close()

                Rectangle {
                    width: parent.width
                    height: root.drawerHeight
                    anchors.top: parent.top
                    color: Theme.bg
                    clip: true
                    focus: true
                    Keys.onPressed: event => {
                        if (root.handleKey(event))
                            event.accepted = true;
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            root._menuIndex = -1;
                            header.forceActiveFocus();
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        anchors.topMargin: 0
                        spacing: 8

                        // ── Header ────────────────────────────────────────────────
                        PickerHeader {
                            id: header
                            placeholder: "MPV: search or select..."
                            countText: root._matched.length + "/" + blob.lineCount + (root.sourceFilter === "All" ? "" : " • " + root.filterLabel())
                            dimCount: root._loading
                            onTyped: text => root.onTyped(text)
                            onAccepted: root.activateAt(root.selectedIndex)
                            keyHandler: event => root.handleKey(event)
                            onClearRequested: root.clearSearch()
                        }

                        // ── Body ──────────────────────────────────────────────────
                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.contentHeight
                            clip: true
                            Row {
                                anchors.fill: parent
                                spacing: 0

                                Item {
                                    width: (parent.width - 1) / 2
                                    height: parent.height
                                    clip: true

                                    ListView {
                                        id: listView
                                        anchors.fill: parent
                                        anchors.margins: root.listMargins
                                        anchors.rightMargin: 10
                                        clip: true
                                        boundsBehavior: Flickable.StopAtBounds
                                        spacing: root.listSpacing
                                        model: listModel
                                        reuseItems: true
                                        cacheBuffer: 240

                                        function sync() {
                                            const idx = root.selectedIndex;
                                            if (idx < 0)
                                                return;
                                            const pitch = root.rowHeight + root.listSpacing;
                                            const start = Math.floor(idx / root.visibleRows) * root.visibleRows;
                                            const target = start * pitch;
                                            if (Math.abs(contentY - target) < 1)
                                                return;
                                            const n = Math.max(count, root._entries.length);
                                            const maxY = Math.max(0, n * pitch - root.listSpacing - height);
                                            contentY = Math.min(target, maxY);
                                        }

                                        Component.onCompleted: {
                                            sync();
                                            thumbTimer.restart();
                                        }
                                        onCountChanged: thumbTimer.restart()
                                        onMovementEnded: thumbTimer.restart()
                                        onContentYChanged: thumbTimer.restart()
                                        onHeightChanged: thumbTimer.restart()
                                        onAtYEndChanged: if (atYEnd && contentHeight > height + 1)
                                            root.loadMore()

                                        // lives here so `listView` resolves: the root scope cannot see ids inside this component
                                        Timer {
                                            id: thumbTimer
                                            interval: 120
                                            repeat: false
                                            onTriggered: {
                                                const pitch = root.rowHeight + root.listSpacing;
                                                const rows = Math.max(1, Math.ceil(listView.height / pitch));
                                                const first = Math.max(0, Math.floor(listView.contentY / pitch));
                                                const last = Math.min(listView.count - 1, first + rows - 1);
                                                const items = [];
                                                for (let i = first; i <= last; i++) {
                                                    const e = root._entries[i];
                                                    if (e)
                                                        items.push(e);
                                                }
                                                root.requestThumbs(items, false);
                                            }
                                        }

                                        Connections {
                                            target: root
                                            function onSelectedIndexChanged() {
                                                listView.sync();
                                            }
                                            function onScrollNonceChanged() {
                                                listView.sync();
                                            }
                                        }

                                        footer: Item {
                                            width: listView.width
                                            height: {
                                                const n = listView.count;
                                                if (n <= root.visibleRows)
                                                    return 0;
                                                const pitch = root.rowHeight + root.listSpacing;
                                                const lastPageStart = Math.floor((n - 1) / root.visibleRows) * root.visibleRows;
                                                const content = n * root.rowHeight + (n - 1) * root.listSpacing;
                                                const viewport = root.contentHeight - root.listMargins * 2;
                                                return Math.max(0, lastPageStart * pitch + viewport - content);
                                            }
                                        }

                                        delegate: Item {
                                            id: del
                                            required property string title
                                            required property string thumbPath
                                            required property bool isUrl
                                            required property int index
                                            width: listView.width - 8
                                            height: root.rowHeight

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 2
                                                color: root.selectedIndex === index ? Theme.surfaceHover : "transparent"
                                            }

                                            Item {
                                                id: thumbBox
                                                anchors.left: parent.left
                                                anchors.leftMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 28
                                                height: 28
                                                clip: true

                                                Rectangle {
                                                    anchors.fill: parent
                                                    color: Theme.surface
                                                    border.color: Theme.border
                                                    border.width: 1
                                                    radius: 2
                                                    opacity: 0.6
                                                }
                                                Image {
                                                    id: thumbImg
                                                    anchors.fill: parent
                                                    anchors.margins: 1
                                                    visible: !del.isUrl && status === Image.Ready
                                                    source: del.isUrl ? "" : root.thumbSource(del.thumbPath)
                                                    asynchronous: true
                                                    cache: true
                                                    smooth: true
                                                    fillMode: Image.PreserveAspectCrop
                                                    sourceSize.width: 56
                                                    sourceSize.height: 56
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: del.isUrl || thumbImg.status !== Image.Ready
                                                    text: del.isUrl ? "\uf16a" : "\uf008"
                                                    color: Theme.fg
                                                    opacity: 0.55
                                                    font.family: Theme.nerdFont
                                                    font.pixelSize: 13
                                                }
                                            }

                                            Text {
                                                anchors.left: thumbBox.right
                                                anchors.leftMargin: 10
                                                anchors.right: kindBadge.left
                                                anchors.rightMargin: 8
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: del.title
                                                textFormat: Text.PlainText
                                                color: Theme.fg
                                                font.family: Theme.monoFont
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                                maximumLineCount: 1
                                                horizontalAlignment: Text.AlignLeft
                                                LayoutMirroring.enabled: false
                                            }

                                            Text {
                                                id: kindBadge
                                                anchors.right: parent.right
                                                anchors.rightMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: del.isUrl ? "URL" : "FILE"
                                                color: del.isUrl ? Theme.accent : Theme.fg
                                                opacity: del.isUrl ? 1 : 0.4
                                                font.family: Theme.monoFont
                                                font.pixelSize: 9
                                                font.bold: del.isUrl
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                onClicked: mouse => {
                                                    root._pinTop = false;
                                                    if (mouse.button === Qt.RightButton) {
                                                        root.selectedIndex = del.index;
                                                        root._menuIndex = del.index;
                                                    } else if (root.selectedIndex === del.index) {
                                                        root.activateAt(del.index);
                                                    } else {
                                                        root.selectedIndex = del.index;
                                                    }
                                                }
                                                onDoubleClicked: root.activateAt(del.index)
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: root._everOpened && listModel.count === 0
                                            text: blob.lineCount === 0 ? (root._loading ? "Loading…" : "No history yet") : "No matches for \"" + root.query + "\""
                                            textFormat: Text.PlainText
                                            color: Theme.fg
                                            opacity: 0.5
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                        }

                                        Rectangle {
                                            visible: listView.contentHeight > listView.height + 1
                                            width: 4
                                            radius: 2
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            anchors.rightMargin: 2
                                            anchors.topMargin: 2
                                            anchors.bottomMargin: 2
                                            color: Theme.surface
                                            opacity: 0.6
                                            Rectangle {
                                                width: parent.width
                                                height: Math.max(8, parent.height * (listView.height / Math.max(1, listView.contentHeight)))
                                                y: (parent.height - height) * (listView.contentY / Math.max(1, listView.contentHeight - listView.height))
                                                radius: 2
                                                color: Theme.border
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    width: 1
                                    height: parent.height
                                    color: Theme.border
                                    opacity: 0.35
                                }

                                Rectangle {
                                    width: (parent.width - 1) / 2
                                    height: parent.height
                                    color: Theme.surface
                                    clip: true

                                    Image {
                                        id: previewImg
                                        visible: root.previewThumbPath !== "" && source !== "" && status === Image.Ready
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        source: root.previewThumbPath !== "" ? root.thumbSource(root.previewThumbPath) : ""
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        cache: false
                                        smooth: true
                                        sourceSize.width: 512
                                        sourceSize.height: 512
                                    }

                                    Column {
                                        readonly property bool audioOnly: root.previewMeta !== "" && !root.metaHasVideo(root.previewMeta)
                                        anchors.centerIn: parent
                                        spacing: 8
                                        visible: root.previewPath !== "" && previewImg.status !== Image.Ready
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: root.previewIsUrl ? "\uf16a" : (parent.audioOnly ? "\uf001" : "\uf008")
                                            color: Theme.fg
                                            opacity: 0.3
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 40
                                        }
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: root.previewIsUrl ? "URL — opens in mpv" : (parent.audioOnly ? "audio" : "rendering preview…")
                                            color: Theme.fg
                                            opacity: 0.4
                                            font.family: Theme.monoFont
                                            font.pixelSize: 11
                                        }
                                    }

                                    Rectangle {
                                        visible: root.previewPath !== ""
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 46
                                        color: Qt.alpha(Theme.bg, 0.84)

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 8
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: root.previewTitle
                                                    textFormat: Text.PlainText
                                                    color: Theme.fg
                                                    font.family: Theme.monoFont
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    horizontalAlignment: Text.AlignLeft
                                                    LayoutMirroring.enabled: false
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: root.previewPath
                                                    textFormat: Text.PlainText
                                                    color: Theme.fg
                                                    opacity: 0.55
                                                    font.family: Theme.monoFont
                                                    font.pixelSize: 10
                                                    elide: Text.ElideMiddle
                                                    maximumLineCount: 1
                                                    horizontalAlignment: Text.AlignLeft
                                                    LayoutMirroring.enabled: false
                                                }
                                            }
                                            Text {
                                                visible: text !== ""
                                                text: root.previewIsUrl ? "URL" : root.metaSummary(root.previewMeta)
                                                color: Theme.fg
                                                opacity: 0.65
                                                font.family: Theme.monoFont
                                                font.pixelSize: 10
                                            }
                                        }
                                    }

                                    Text {
                                        visible: root._everOpened && listModel.count === 0
                                        anchors.centerIn: parent
                                        text: "No preview"
                                        color: Theme.fg
                                        opacity: 0.35
                                        font.family: Theme.monoFont
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }

                        // ── Footer ────────────────────────────────────────────────
                        PickerFooter {
                            hints: [
                                {
                                    text: "↵ Open",
                                    opacity: 1
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Ctrl+Y Copy path",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Ctrl+R Refresh",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Del Delete",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Alt+A All",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Alt+F Files",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Alt+U URLs",
                                    opacity: 0.7,
                                    bold: false
                                },
                                {
                                    text: "•",
                                    opacity: 0.3,
                                    bold: false
                                },
                                {
                                    text: "Esc Close",
                                    opacity: 0.7,
                                    bold: false
                                }
                            ]
                            showMore: listModel.count < root._matched.length
                            countText: blob.lineCount + " items"
                        }
                    }

                    // ── Action menu (right click) ───────────────────────────────
                    ActionMenu {
                        id: actionMenu
                        visible: root._menuIndex >= 0 && root._menuIndex < listModel.count
                        title: {
                            const i = root._menuIndex;
                            const e = (i >= 0 && i < root._entries.length) ? root._entries[i] : null;
                            return e ? e.title : "";
                        }
                        actions: [
                            {
                                label: "Open",
                                action: "open"
                            },
                            {
                                label: "Copy path",
                                action: "copy"
                            },
                            {
                                label: "Copy & close",
                                action: "copyClose"
                            },
                            {
                                label: "Delete",
                                action: "delete",
                                danger: true
                            },
                            {
                                label: "Cancel",
                                action: "cancel"
                            }
                        ]
                        onTriggered: action => {
                            const i = root._menuIndex;
                            root._menuIndex = -1;
                            const e = root._entries[i];
                            if (!e)
                                return;
                            if (action === "open")
                                root.activateAt(i);
                            else if (action === "copy")
                                root.copyPath(e);
                            else if (action === "copyClose") {
                                root.copyPath(e);
                                root.close();
                            } else if (action === "delete")
                                root.deleteEntry(e);
                        }
                    }
                }

                Component.onCompleted: if (root.visible)
                    header.forceActiveFocus()
                Connections {
                    target: root
                    function onVisibleChanged() {
                        if (root.visible)
                            header.forceActiveFocus();
                    }
                    function onFieldClearNonceChanged() {
                        if (header.text !== "")
                            header.text = "";
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "mpvHistory"
        function toggle(): string {
            root.toggle();
            return root.visible ? "open" : "closed";
        }
        function open(): string {
            root.open();
            return "ok";
        }
        function close(): string {
            root.close();
            return "ok";
        }
    }
    GlobalShortcut {
        name: "mpvHistoryToggle"
        description: "Toggle mpv history"
        onPressed: root.toggle()
    }
}
