pragma ComponentBehavior: Bound
import QtQuick

QtObject {
    id: index

    property string blob: ""
    property var starts: []
    property string lcBlob: ""
    property int lineCount: 0
    property bool fullLoaded: false
    property var entries: ({})

    function setBlob(text, full) {
        blob = text;
        entries = ({});
        const out = [];
        const n = text.length;
        let p = 0;
        while (true) {
            out.push(p);
            const nl = text.indexOf("\n", p);
            if (nl < 0)
                break;
            p = nl + 1;
        }
        if (out.length > 0 && out[out.length - 1] >= n)
            out.pop();
        starts = out;
        lineCount = out.length;
        lcBlob = (text.indexOf("\u0000") >= 0 ? text.replace(/\u0000/g, "") : text).toLowerCase();
        fullLoaded = full;
    }

    function lineAt(i) {
        if (i < 0 || i >= starts.length)
            return "";
        const s = starts[i];
        const e = (i + 1 < starts.length) ? starts[i + 1] - 1 : blob.length;
        return blob.substring(s, e);
    }

    function firstId(sep) {
        if (lineCount === 0)
            return "";
        const line = lineAt(0);
        if (!sep)
            return line;
        const at = line.indexOf(sep);
        return (at < 0 ? line : line.substring(0, at)).trim();
    }

    function lineIndexOfId(id) {
        if (!id || blob === "")
            return -1;
        let off = -1;
        if (blob.length > id.length && blob.substring(0, id.length + 1) === id + "\t")
            off = 0;
        else {
            const at = blob.indexOf("\n" + id + "\t");
            if (at < 0)
                return -1;
            off = at + 1;
        }
        let lo = 0;
        let hi = starts.length - 1;
        while (lo <= hi) {
            const mid = (lo + hi) >> 1;
            const v = starts[mid];
            if (v === off)
                return mid;
            if (v < off)
                lo = mid + 1;
            else
                hi = mid - 1;
        }
        return -1;
    }

    function entryAt(i) {
        return entries[i];
    }

    function setEntry(i, entry) {
        entries[i] = entry;
    }

    function scanToken(tok) {
        const out = [];
        const lc = lcBlob;
        if (lc === "" || tok === "")
            return out;
        let li = 0;
        let lineEnd = lc.indexOf("\n");
        let hit = lc.indexOf(tok);
        while (hit !== -1) {
            while (lineEnd !== -1 && hit > lineEnd) {
                li++;
                lineEnd = lc.indexOf("\n", lineEnd + 1);
            }
            if (out.length === 0 || out[out.length - 1] !== li)
                out.push(li);
            hit = lc.indexOf(tok, hit + tok.length);
        }
        return out;
    }

    function filterIndices(query) {
        const all = [];
        const n = lineCount;
        const q = String(query === undefined || query === null ? "" : query).trim();
        if (q === "") {
            for (let i = 0; i < n; i++)
                all.push(i);
            return all;
        }
        const toks = q.toLowerCase().split(/\s+/).filter(t => t.length > 0);
        if (toks.length === 0) {
            for (let i = 0; i < n; i++)
                all.push(i);
            return all;
        }
        let hits = scanToken(toks[0]);
        for (let t = 1; t < toks.length && hits.length > 0; t++) {
            const set = scanToken(toks[t]);
            const seen = ({});
            for (let i = 0; i < set.length; i++)
                seen[set[i]] = 1;
            const next = [];
            for (let i = 0; i < hits.length; i++)
                if (seen[hits[i]])
                    next.push(hits[i]);
            hits = next;
        }
        return hits;
    }
}
