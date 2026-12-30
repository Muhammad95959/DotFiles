import QtQuick
import Quickshell
import Quickshell.Io

// Batched background renderer shared by every picker that turns entries into
// cached preview files. Items only need a stable `thumbPath`; the owner supplies
// `commandBuilder(batch)` returning the Process command and prints READY:<path>.
Item {
    id: queue
    visible: false
    width: 0
    height: 0

    property bool enabled: true
    property string cacheDir: ""
    property int maxBatch: 8
    property int maxTries: 2
    property string readyPrefix: "READY:"
    property var ready: ({})
    property var commandBuilder: null

    property var _attempted: ({})
    property var _tries: ({})
    property var _queue: []
    property var _batch: []
    property var _decoded: []
    property int _epoch: 0

    signal batchFinished()

    function isReady(key) {
        return !!(key && queue.ready[key]);
    }

    function _inBatch(key) {
        for (let i = 0; i < queue._batch.length; i++)
            if (queue._batch[i].thumbPath === key)
                return true;
        return false;
    }

    function requestItems(items, front) {
        if (!queue.enabled || !items || items.length === 0)
            return;
        let q = queue._queue.slice();
        let changed = false;
        if (front) {
            for (let i = items.length - 1; i >= 0; i--) {
                const e = items[i];
                if (!e || !e.thumbPath)
                    continue;
                const key = e.thumbPath;
                if (queue.ready[key] || queue._inBatch(key))
                    continue;
                let found = -1;
                for (let j = 0; j < q.length; j++) {
                    if (q[j].thumbPath === key) {
                        found = j;
                        break;
                    }
                }
                if (found >= 0) {
                    q.splice(found, 1);
                    q.unshift(e);
                    changed = true;
                    continue;
                }
                if (queue._attempted[key] && (queue._tries[key] || 0) >= queue.maxTries)
                    continue;
                queue._attempted[key] = 1;
                q.unshift(e);
                changed = true;
            }
        } else {
            for (let i = 0; i < items.length; i++) {
                const e = items[i];
                if (!e || !e.thumbPath)
                    continue;
                const key = e.thumbPath;
                if (queue.ready[key] || queue._attempted[key])
                    continue;
                queue._attempted[key] = 1;
                q.push(e);
                changed = true;
            }
        }
        if (changed)
            queue._queue = q;
        queue._start();
    }

    function _start() {
        if (renderProc.running || queue._queue.length === 0)
            return;
        const batch = queue._queue.slice(0, queue.maxBatch);
        const cmd = queue.commandBuilder ? queue.commandBuilder(batch) : null;
        if (!cmd || cmd.length === 0)
            return;
        queue._queue = queue._queue.slice(batch.length);
        queue._batch = batch;
        renderProc.ep = queue._epoch;
        renderProc.command = cmd;
        renderProc.running = true;
    }

    function _finishBatch() {
        const done = queue._decoded;
        const batch = queue._batch;
        queue._decoded = [];
        queue._batch = [];
        if (renderProc.ep !== queue._epoch) {
            for (let i = 0; i < batch.length; i++)
                delete queue._attempted[batch[i].thumbPath];
            return;
        }
        const readySet = ({});
        for (let i = 0; i < done.length; i++)
            readySet[done[i]] = 1;
        if (done.length > 0) {
            const next = Object.assign({}, queue.ready);
            let changed = false;
            for (let i = 0; i < done.length; i++) {
                const p = done[i];
                if (p && !next[p]) {
                    next[p] = 1;
                    changed = true;
                }
            }
            if (changed)
                queue.ready = next;
        }
        for (let i = 0; i < batch.length; i++) {
            const p = batch[i].thumbPath;
            if (readySet[p]) {
                delete queue._tries[p];
                continue;
            }
            const tries = (queue._tries[p] || 0) + 1;
            queue._tries[p] = tries;
            if (tries < queue.maxTries)
                delete queue._attempted[p];
        }
        if (queue._queue.length > 0)
            queue._start();
        else
            queue.batchFinished();
    }

    function cancel() {
        const batch = queue._batch;
        const queued = queue._queue;
        for (let i = 0; i < batch.length; i++)
            delete queue._attempted[batch[i].thumbPath];
        for (let i = 0; i < queued.length; i++)
            delete queue._attempted[queued[i].thumbPath];
        queue._queue = [];
        queue._batch = [];
        queue._decoded = [];
        if (renderProc.running)
            renderProc.running = false;
    }

    function reset() {
        queue._epoch++;
        queue._queue = [];
        queue._batch = [];
        queue._decoded = [];
        queue.ready = ({});
        queue._attempted = ({});
        queue._tries = ({});
        if (renderProc.running)
            renderProc.running = false;
    }

    function prune(maxAgeMinutes) {
        if (!queue.cacheDir)
            return;
        const dir = Util.shQuote(queue.cacheDir);
        pruneProc.command = ["sh", "-c", "mkdir -p " + dir + "; find " + dir + " -type f -mmin +" + (maxAgeMinutes || 1440) + " -delete 2>/dev/null || true"];
        pruneProc.running = true;
    }

    Process {
        id: renderProc
        property int ep: 0
        running: false
        stdout: SplitParser {
            onRead: d => {
                const s = String(d || "");
                const prefix = queue.readyPrefix;
                if (s.substring(0, prefix.length) === prefix)
                    queue._decoded.push(s.substring(prefix.length).trim());
            }
        }
        onExited: queue._finishBatch()
    }

    Process {
        id: pruneProc
        running: false
    }
}
