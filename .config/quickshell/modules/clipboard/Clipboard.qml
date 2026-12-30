pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland // GlobalShortcut
import Quickshell.Io

import "../common"

Scope {
    id: clipRoot

    // ── Lifecycle ────────────────────────────────────────────────────────
    property bool visible: false
    property bool _everOpened: false
    property var _screen: null
    property int _epoch: 0
    property bool _loading: false
    property bool _refreshPending: false

    // ── History blob (raw text, no object graph) ─────────────────────────
    property string _topId: ""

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
    property string previewFullText: ""
    property string previewImagePath: ""
    property bool previewIsImage: false
    property bool _previewTruncated: false
    property string previewUpdateId: ""
    property string _previewRequestId: ""
    readonly property int maxPreviewChars: 16384
    readonly property int previewDebounceMs: 25
    readonly property int postActivateRefreshMs: 600

    BoundedCache {
        id: previewCache
        maxChars: clipRoot.maxPreviewChars
        maxBytes: 400000
    }

    // ── Thumbnails ───────────────────────────────────────────────────────
    property string thumbDir: "/tmp/quickshell-clipboard"
    readonly property int maxThumbs: 8

    RenderQueue {
        id: renderQueue
        enabled: clipRoot.visible
        cacheDir: clipRoot.thumbDir
        maxBatch: clipRoot.maxThumbs
        commandBuilder: function(batch) {
            return clipRoot.thumbBatchCommand(batch);
        }
        onBatchFinished: clipRoot.schedulePreview()
    }

    // ── Overlays ─────────────────────────────────────────────────────────
    property int _menuIndex: -1
    property bool _wipeArmed: false
    property var _deleteQueue: []
    property string _restoreId: ""
    property string _restoreMime: ""

    // ════════════════════════════════════════════════════════════════════
    // Blob helpers
    // ════════════════════════════════════════════════════════════════════
    // cliphist stores raw bytes without a charset; ASCII-dominant UTF-16 shows
    // up as NULs on every other byte in the list preview
    function utf16Endian(body) {
        const n = Math.min(body.length, 200);
        const units = Math.floor(n / 2);
        if (units < 2)
            return "";
        let even = 0;
        let odd = 0;
        for (let i = 0; i < n; i++) {
            if (body.charCodeAt(i) !== 0)
                continue;
            if (i % 2 === 0)
                even++;
            else
                odd++;
        }
        if (odd >= units * 0.5 && even <= units * 0.05)
            return "le";
        if (even >= units * 0.5 && odd <= units * 0.05)
            return "be";
        return "";
    }

    function utf16Pipe(endian) {
        if (endian === "le")
            return "iconv -c -f UTF-16LE -t UTF-8 | ";
        if (endian === "be")
            return "iconv -c -f UTF-16BE -t UTF-8 | ";
        return "";
    }

    function cleanPreview(s) {
        if (s.indexOf("\u0000") >= 0)
            s = s.replace(/\u0000/g, "");
        return s.replace(/[\u0001-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "·");
    }

    function parseLine(i) {
        const line = blob.lineAt(i);
        if (!line)
            return null;
        const tab = line.indexOf("\t");
        if (tab < 0)
            return null;
        const id = line.substring(0, tab).trim();
        if (!id)
            return null;
        const body = line.substring(tab + 1);
        const raw = body.trim();
        if (raw.indexOf("<meta http-equiv=") >= 0)
            return null;
        const isImage = raw.indexOf("[[ binary data") >= 0;
        let ext = "";
        let mime = "text/plain;charset=utf-8";
        if (isImage) {
            const m = raw.match(/(png|jpe?g|bmp|gif|webp|svg|tiff?|avif)/i);
            if (m)
                ext = m[1].toLowerCase().replace("jpeg", "jpg").replace("tif", "tiff");
            mime = ext === "" ? "application/octet-stream" : ext === "jpg" ? "image/jpeg" : "image/" + ext;
        }
        return {
            id: id,
            preview: cleanPreview(raw),
            isImage: isImage,
            utf16: isImage ? "" : utf16Endian(body),
            ext: ext,
            mime: mime,
            thumbPath: (isImage && ext !== "") ? thumbDir + "/" + id + "." + ext : "",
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
            preview: e.preview,
            isImage: e.isImage,
            thumbPath: e.thumbPath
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
        _matched = blob.filterIndices(query);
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
        _pageLimit = 2 * pageSize;
        _selId = "";
        _pinTop = true;
        selectedIndex = 0;
        _menuIndex = -1;
        _wipeArmed = false;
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
        const rid = _restoreId;
        const rmime = _restoreMime;
        _restoreId = "";
        _restoreMime = "";
        if (rid)
            startRestore(rid, rmime);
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
        const head = nl < 0 ? t : t.substring(0, nl);
        const tab = head.indexOf("\t");
        const id = (tab < 0 ? head : head.substring(0, tab)).trim();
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
        if (t.length === 0 || t === blob.blob) {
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
            Qt.callLater(() => clipRoot.refresh());
        }
    }

    // ════════════════════════════════════════════════════════════════════
    // Copy / delete / wipe
    // ════════════════════════════════════════════════════════════════════
    function copyEntry(e) {
        if (!e)
            return;
        _restoreId = "";
        _restoreMime = "";
        if (restoreProc.running)
            restoreProc.running = false;
        copyProc.command = ["sh", "-c", "exec cliphist decode \"$1\" | " + utf16Pipe(e.utf16) + "wl-copy -t \"$2\"", "sh", e.id, e.mime];
        copyProc.running = true;
    }

    function startRestore(id, mime) {
        const i = blob.lineIndexOfId(id);
        if (i < 0)
            return;
        const e = entryFor(i);
        restoreProc.command = ["sh", "-c", "exec cliphist decode \"$1\" | " + utf16Pipe(e ? e.utf16 : "") + "wl-copy -t \"$2\"", "sh", id, mime];
        restoreProc.running = true;
    }

    function activateAt(idx, keepOpen) {
        const e = _entries[idx];
        if (!e)
            return;
        copyEntry(e);
        if (!keepOpen)
            close();
    }

    function deleteSelected() {
        const e = _entries[selectedIndex];
        if (e)
            deleteId(e.id);
    }

    function armWipe() {
        if (_wipeArmed) {
            _wipeArmed = false;
            wipeArmTimer.stop();
            wipe();
            return;
        }
        _wipeArmed = true;
        wipeArmTimer.restart();
    }

    function deleteId(id) {
        if (!id)
            return;
        const idx = selectedIndex;
        const below = _entries[idx + 1] || null;
        const above = _entries[idx - 1] || null;
        const next = below || above;
        _selId = next ? next.id : "";
        const restore = above || below;
        if (restore) {
            _restoreId = restore.id;
            _restoreMime = restore.mime;
        }
        previewCache.drop(id);
        _deleteQueue.push(id);
        const li = blob.lineIndexOfId(id);
        if (li >= 0)
            removeLineAt(li);
        _menuIndex = -1;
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
        let removedPos = 0;
        for (let i = 0; i < old.length; i++) {
            if (old[i] === li) {
                removedPos = i;
                continue;
            }
            matched.push(old[i] > li ? old[i] - 1 : old[i]);
        }
        _matched = matched;
        if (removedPos < _scanPos)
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
            if (_entries.length > 0)
                _selId = _entries[si].id;
            showPreview();
            schedulePreview();
            requestSelThumb();
        }
    }

    function startNextDelete() {
        if (_deleteQueue.length === 0 || deleteProc.running)
            return;
        const id = _deleteQueue.shift();
        deleteProc.command = ["sh", "-c", "printf '%s' \"$1\" | cliphist delete; rm -f " + Util.shQuote(thumbDir) + "/$1.*", "sh", id];
        deleteProc.ep = _epoch;
        deleteProc.running = true;
    }

    function wipe() {
        _epoch++;
        if (fastProc.running)
            fastProc.running = false;
        if (fullProc.running)
            fullProc.running = false;
        if (deleteProc.running)
            deleteProc.running = false;
        if (previewProc.running)
            previewProc.running = false;
        if (prefetchProc.running)
            prefetchProc.running = false;
        if (copyProc.running)
            copyProc.running = false;
        if (restoreProc.running)
            restoreProc.running = false;
        _deleteQueue = [];
        _restoreId = "";
        _restoreMime = "";
        renderQueue.reset();
        previewCache.clear();
        _previewRequestId = "";
        previewUpdateId = "";
        previewFullText = "";
        previewImagePath = "";
        previewIsImage = false;
        _previewTruncated = false;
        blob.fullLoaded = true;
        _topId = "";
        blob.setBlob("", true);
        _selId = "";
        selectedIndex = 0;
        refilter();
        Quickshell.execDetached(["sh", "-c", "cliphist wipe; rm -rf " + Util.shQuote(thumbDir) + "/* 2>/dev/null || true"]);
    }

    // ════════════════════════════════════════════════════════════════════
    // Preview
    // ════════════════════════════════════════════════════════════════════
    function showPreview() {
        if (!visible)
            return;
        const n = _entries.length;
        if (n === 0 || selectedIndex < 0 || selectedIndex >= n) {
            previewFullText = "";
            previewImagePath = "";
            previewIsImage = false;
            previewUpdateId = "";
            _previewRequestId = "";
            return;
        }
        const e = _entries[selectedIndex];
        if (e.id === previewUpdateId)
            return;
        previewUpdateId = e.id;
        _previewRequestId = e.id;
        previewIsImage = e.isImage;
        _previewTruncated = false;
        if (e.isImage) {
            previewImagePath = e.thumbPath;
            previewFullText = e.preview;
        } else {
            previewImagePath = "";
            const hit = previewCache.get(e.id);
            previewFullText = hit !== null ? hit : e.preview;
        }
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
        if (e.isImage) {
            if (!e.thumbPath || renderQueue.isReady(e.thumbPath))
                return;
            renderQueue.requestItems([e], true);
        } else {
            if (previewCache.get(e.id) !== null)
                return;
            if (previewProc.running)
                return;
            previewProc.command = ["sh", "-c", "printf '__ID__%s\\n' \"$1\"; exec cliphist decode \"$1\" 2>/dev/null | " + utf16Pipe(e.utf16) + "head -c " + maxPreviewChars, "sh", e.id];
            previewProc.running = true;
        }
    }

    function ingestPreview(raw) {
        const nl = raw.indexOf("\n");
        if (nl < 4)
            return;
        const head = raw.substring(0, nl);
        if (head.substring(0, 6) !== "__ID__")
            return;
        const id = head.substring(6);
        const body = raw.substring(nl + 1);
        previewCache.put(id, body);
        if (id !== _previewRequestId)
            return;
        if (previewIsImage)
            return;
        previewFullText = body;
        _previewTruncated = body.length >= maxPreviewChars - 4;
        prefetchTimer.restart();
    }

    function prefetchNext() {
        if (!visible)
            return;
        if (prefetchProc.running || previewProc.running)
            return;
        const i = selectedIndex + 1;
        if (i >= _entries.length)
            return;
        const e = _entries[i];
        if (!e || e.isImage)
            return;
        if (previewCache.get(e.id) !== null)
            return;
        prefetchProc.command = ["sh", "-c", "printf '__ID__%s\\n' \"$1\"; exec cliphist decode \"$1\" 2>/dev/null | " + utf16Pipe(e.utf16) + "head -c " + maxPreviewChars, "sh", e.id];
        prefetchProc.running = true;
    }

    function schedulePreview() {
        previewTimer.restart();
    }

    // ════════════════════════════════════════════════════════════════════
    // Thumbnails
    // ════════════════════════════════════════════════════════════════════
    function thumbSource(path) {
        if (!path || !renderQueue.isReady(path))
            return "";
        return Util.fileUrl(path);
    }

    function thumbBatchCommand(batch) {
        const items = batch.map(e => Util.shQuote(e.id + ":" + e.thumbPath)).join(" ");
        return ["sh", "-c", "mkdir -p " + Util.shQuote(thumbDir) + "; for entry in " + items + "; do " + "id=\"${entry%%:*}\"; path=\"${entry#*:}\"; " + "[ -s \"$path\" ] && { echo \"READY:$path\"; continue; }; " + "t=\"$path.tmp\"; if cliphist decode \"$id\" > \"$t\" 2>/dev/null && [ -s \"$t\" ]; then mv -f \"$t\" \"$path\"; echo \"READY:$path\"; else rm -f \"$t\"; fi; done"];
    }

    function requestThumbs(entries, front) {
        if (!entries || entries.length === 0 || !visible)
            return;
        const items = [];
        for (let i = 0; i < entries.length; i++) {
            const e = entries[i];
            if (e && e.isImage && e.thumbPath)
                items.push(e);
        }
        renderQueue.requestItems(items, !!front);
    }

    function requestSelThumb() {
        const e = _entries[selectedIndex];
        if (e && e.isImage)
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
        const k = event.key;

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

        if (k === Qt.Key_Delete) {
            if (_typed === "" && shift) {
                armWipe();
                return true;
            }
            deleteSelected();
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
        command: ["sh", "-c", "exec cliphist list 2>/dev/null | head -n 400"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: clipRoot.ingestFast(String(text || ""), fastProc.ep)
        }
        onExited: clipRoot.onFastExit()
    }

    Process {
        id: fullProc
        property int ep: 0
        running: false
        command: ["cliphist", "list"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: clipRoot.ingestFull(String(text || ""), fullProc.ep)
        }
        onExited: {
            if (fullProc.ep === clipRoot._epoch)
                clipRoot._loading = false;
        }
    }

    Process {
        id: deleteProc
        property int ep: 0
        running: false
        onExited: (code, status) => {
            if (deleteProc.ep !== clipRoot._epoch)
                return;
            if (code !== 0) {
                clipRoot._epoch++;
                clipRoot.refresh();
            }
            if (clipRoot._deleteQueue.length > 0)
                clipRoot.startNextDelete();
        }
    }

    Process {
        id: copyProc
        running: false
        onExited: (code, status) => {
            if (code !== 0)
                Quickshell.execDetached(["notify-send", "-t", "2500", "-a", "Clipboard", "Copy failed", "cliphist decode / wl-copy exit " + code]);
            postActivateTimer.restart();
        }
    }

    Process {
        id: restoreProc
        running: false
        onExited: (code, status) => {
            if (code === 0 && clipRoot.visible)
                postActivateTimer.restart();
        }
    }

    Process {
        id: previewProc
        running: false
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: clipRoot.ingestPreview(String(text || ""))
        }
        onExited: clipRoot.schedulePreview()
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
                previewCache.put(head.substring(6), raw.substring(nl + 1));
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
            if (clipRoot._typed === clipRoot.query)
                return;
            clipRoot.query = clipRoot._typed;
            clipRoot._pageLimit = 2 * clipRoot.pageSize;
            clipRoot._selId = "";
            clipRoot.selectedIndex = 0;
            clipRoot.refilter();
        }
    }

    Timer {
        id: previewTimer
        interval: clipRoot.previewDebounceMs
        repeat: false
        onTriggered: clipRoot.fetchPreview()
    }

    Timer {
        id: prefetchTimer
        interval: 260
        repeat: false
        onTriggered: clipRoot.prefetchNext()
    }

    Timer {
        id: postActivateTimer
        interval: clipRoot.postActivateRefreshMs
        repeat: false
        onTriggered: clipRoot.refresh()
    }

    Timer {
        id: wipeArmTimer
        interval: 2500
        repeat: false
        onTriggered: clipRoot._wipeArmed = false
    }

    Timer {
        id: warmTimer
        interval: 900
        repeat: false
        onTriggered: clipRoot.refresh()
    }

    Timer {
        id: fullWarmTimer
        interval: 3200
        repeat: false
        onTriggered: clipRoot.requestFull()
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
        active: clipRoot.visible || clipRoot._everOpened

        Variants {
            model: clipRoot._screen ? [clipRoot._screen] : []
            Modal {
                required property var modelData
                screen: modelData
                visible: clipRoot.visible
                namespace: "quickshell-clipboard"
                onDismissed: clipRoot.close()

                Rectangle {
                    width: parent.width
                    height: clipRoot.drawerHeight
                    anchors.top: parent.top
                    color: Theme.bg
                    clip: true
                    focus: true
                    Keys.onPressed: event => {
                        if (clipRoot.handleKey(event))
                            event.accepted = true;
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            clipRoot._menuIndex = -1;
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
                            placeholder: "Clipboard: search or select..."
                            countText: clipRoot._matched.length + "/" + blob.lineCount
                            dimCount: clipRoot._loading
                            onTyped: text => clipRoot.onTyped(text)
                            onAccepted: clipRoot.activateAt(clipRoot.selectedIndex)
                            keyHandler: event => clipRoot.handleKey(event)
                            onClearRequested: clipRoot.clearSearch()
                        }

                        // ── Body ──────────────────────────────────────────────────
                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: clipRoot.contentHeight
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
                                        anchors.margins: clipRoot.listMargins
                                        anchors.rightMargin: 10
                                        clip: true
                                        boundsBehavior: Flickable.StopAtBounds
                                        spacing: clipRoot.listSpacing
                                        model: listModel
                                        reuseItems: true
                                        cacheBuffer: 240

                                        function sync() {
                                            const idx = clipRoot.selectedIndex;
                                            if (idx < 0)
                                                return;
                                            const pitch = clipRoot.rowHeight + clipRoot.listSpacing;
                                            const start = Math.floor(idx / clipRoot.visibleRows) * clipRoot.visibleRows;
                                            const target = start * pitch;
                                            if (Math.abs(contentY - target) < 1)
                                                return;
                                            const n = Math.max(count, clipRoot._entries.length);
                                            const maxY = Math.max(0, n * pitch - clipRoot.listSpacing - height);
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
                                            clipRoot.loadMore()

                                        // lives here so `listView` resolves: the root scope cannot see ids inside this component
                                        Timer {
                                            id: thumbTimer
                                            interval: 120
                                            repeat: false
                                            onTriggered: {
                                                const pitch = clipRoot.rowHeight + clipRoot.listSpacing;
                                                const rows = Math.max(1, Math.ceil(listView.height / pitch));
                                                const first = Math.max(0, Math.floor(listView.contentY / pitch));
                                                const last = Math.min(listView.count - 1, first + rows - 1);
                                                const items = [];
                                                for (let i = first; i <= last; i++) {
                                                    const e = clipRoot._entries[i];
                                                    if (e && e.isImage)
                                                        items.push(e);
                                                }
                                                clipRoot.requestThumbs(items);
                                            }
                                        }

                                        Connections {
                                            target: clipRoot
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
                                                if (n <= clipRoot.visibleRows)
                                                    return 0;
                                                const pitch = clipRoot.rowHeight + clipRoot.listSpacing;
                                                const lastPageStart = Math.floor((n - 1) / clipRoot.visibleRows) * clipRoot.visibleRows;
                                                const content = n * clipRoot.rowHeight + (n - 1) * clipRoot.listSpacing;
                                                const viewport = clipRoot.contentHeight - clipRoot.listMargins * 2;
                                                return Math.max(0, lastPageStart * pitch + viewport - content);
                                            }
                                        }

                                        delegate: Item {
                                            id: del
                                            required property string preview
                                            required property bool isImage
                                            required property string thumbPath
                                            required property int index
                                            width: listView.width - 8
                                            height: clipRoot.rowHeight

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 2
                                                color: clipRoot.selectedIndex === index ? Theme.surfaceHover : "transparent"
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
                                                    visible: del.isImage
                                                    color: "transparent"
                                                    border.color: Theme.border
                                                    border.width: 1
                                                    radius: 2
                                                    opacity: 0.4
                                                }
                                                Image {
                                                    id: thumbImg
                                                    anchors.fill: parent
                                                    visible: del.isImage && status === Image.Ready
                                                    source: del.isImage ? clipRoot.thumbSource(del.thumbPath) : ""
                                                    asynchronous: true
                                                    cache: true
                                                    smooth: true
                                                    fillMode: Image.PreserveAspectCrop
                                                    sourceSize.width: 56
                                                    sourceSize.height: 56
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: !del.isImage || thumbImg.status !== Image.Ready
                                                    text: "󰅍"
                                                    color: Theme.fg
                                                    opacity: 0.55
                                                    font.family: Theme.nerdFont
                                                    font.pixelSize: 14
                                                }
                                            }

                                            Text {
                                                anchors.left: thumbBox.right
                                                anchors.leftMargin: 10
                                                anchors.right: del.isImage ? imgBadge.left : parent.right
                                                anchors.rightMargin: del.isImage ? 8 : 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: del.preview
                                                textFormat: Text.PlainText
                                                color: Theme.fg
                                                font.family: Theme.monoFont
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                                maximumLineCount: 1
                                                opacity: del.isImage ? 0.8 : 1
                                            }

                                            Text {
                                                id: imgBadge
                                                anchors.right: parent.right
                                                anchors.rightMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: del.isImage
                                                text: "IMG"
                                                color: Theme.fg
                                                opacity: 0.4
                                                font.family: Theme.monoFont
                                                font.pixelSize: 9
                                                font.bold: true
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                onClicked: mouse => {
                                                    clipRoot._pinTop = false;
                                                    if (mouse.button === Qt.RightButton) {
                                                        clipRoot.selectedIndex = del.index;
                                                        clipRoot._menuIndex = del.index;
                                                    } else if (clipRoot.selectedIndex === del.index) {
                                                        clipRoot.activateAt(del.index);
                                                    } else {
                                                        clipRoot.selectedIndex = del.index;
                                                    }
                                                }
                                                onDoubleClicked: clipRoot.activateAt(del.index)
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: clipRoot._everOpened && listModel.count === 0
                                            text: blob.lineCount === 0 ? "Clipboard empty — copy something first" : "No matches for \"" + clipRoot.query + "\""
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
                                        visible: clipRoot.previewIsImage && clipRoot.previewImagePath !== "" && status === Image.Ready
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        source: clipRoot.previewIsImage ? clipRoot.thumbSource(clipRoot.previewImagePath) : ""
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        cache: false
                                        smooth: true
                                        sourceSize.width: 512
                                        sourceSize.height: 512
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: clipRoot.previewIsImage && previewImg.status !== Image.Ready
                                        text: "decoding image…"
                                        color: Theme.fg
                                        opacity: 0.4
                                        font.family: Theme.monoFont
                                        font.pixelSize: 11
                                    }

                                    Flickable {
                                        visible: !clipRoot.previewIsImage
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        contentHeight: previewText.implicitHeight
                                        contentWidth: width
                                        clip: true
                                        boundsBehavior: Flickable.StopAtBounds
                                        Text {
                                            id: previewText
                                            width: parent.width
                                            text: clipRoot.previewFullText
                                            color: Theme.fg
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                            textFormat: Text.PlainText
                                        }
                                    }

                                    Text {
                                        visible: text !== ""
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 8
                                        text: clipRoot._previewTruncated ? "showing first " + (clipRoot.maxPreviewChars / 1024) + " KB" : ""
                                        color: Theme.fg
                                        opacity: 0.35
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                    }

                                    Text {
                                        visible: clipRoot._everOpened && listModel.count === 0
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
                                    text: clipRoot._wipeArmed ? "Shift+Del again to wipe everything" : "↵ Copy",
                                    color: clipRoot._wipeArmed ? Theme.urgent : Theme.fg,
                                    opacity: 1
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
                                    text: "Esc Close",
                                    opacity: 0.7,
                                    bold: false
                                }
                            ]
                            showMore: listModel.count < clipRoot._matched.length
                            countText: blob.lineCount + " items"
                        }
                    }

                    // ── Action menu (right click) ───────────────────────────────
                    ActionMenu {
                        id: actionMenu
                        visible: clipRoot._menuIndex >= 0 && clipRoot._menuIndex < listModel.count
                        title: {
                            const i = clipRoot._menuIndex;
                            const e = (i >= 0 && i < clipRoot._entries.length) ? clipRoot._entries[i] : null;
                            return e ? e.preview : "";
                        }
                        actions: [
                            {
                                label: "Copy",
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
                            const i = clipRoot._menuIndex;
                            clipRoot._menuIndex = -1;
                            const e = clipRoot._entries[i];
                            if (!e)
                                return;
                            if (action === "copy")
                                clipRoot.copyEntry(e);
                            else if (action === "copyClose") {
                                clipRoot.copyEntry(e);
                                clipRoot.close();
                            } else if (action === "delete")
                                clipRoot.deleteId(e.id);
                        }
                    }
                }

                Component.onCompleted: if (clipRoot.visible)
                    header.forceActiveFocus()
                Connections {
                    target: clipRoot
                    function onVisibleChanged() {
                        if (clipRoot.visible)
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
        target: "clipboard"
        function toggle(): string {
            clipRoot.toggle();
            return "ok";
        }
        function open(): string {
            clipRoot.open();
            return "ok";
        }
        function close(): string {
            clipRoot.close();
            return "ok";
        }
    }

    GlobalShortcut {
        name: "clipboardToggle"
        description: "Toggle clipboard manager"
        onPressed: clipRoot.toggle()
    }
}
