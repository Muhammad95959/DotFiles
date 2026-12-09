pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell

// Desktop-entry catalogue shared by the launcher and the app grid. The search
// haystack is built once per entry instead of on every keystroke, the list is
// sorted once at build time so ranking never re-sorts it, and every launch goes
// through the same runInTerminal path.
QtObject {
    id: apps

    // { entry, name, nameLc, sub, hay, cats } sorted by nameLc.
    property var entries: []

    function refresh() {
        const list = DesktopEntries.applications.values;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const e = list[i];
            if (e.noDisplay)
                continue;
            const name = String(e.name || "");
            const cats = e.categories || [];
            const catsLc = [];
            for (let c = 0; c < cats.length; c++)
                catsLc.push(String(cats[c]).toLowerCase());
            out.push({
                entry: e,
                name: name,
                nameLc: name.toLowerCase(),
                sub: e.genericName || e.comment || "",
                hay: [name, e.genericName, e.comment, (e.keywords || []).join(" ")].filter(x => x).join(" ").toLowerCase(),
                cats: catsLc
            });
        }
        out.sort((a, b) => a.nameLc.localeCompare(b.nameLc));
        apps.entries = out;
    }

    function toksOf(text) {
        const q = String(text === undefined || text === null ? "" : text).toLowerCase().trim();
        return q === "" ? [] : q.split(/\s+/);
    }

    function hasAll(hay, toks) {
        for (let i = 0; i < toks.length; i++)
            if (!hay.includes(toks[i]))
                return false;
        return true;
    }

    function anyIn(cats, want) {
        for (let i = 0; i < want.length; i++)
            if (cats.indexOf(want[i]) !== -1)
                return true;
        return false;
    }

    // 0 = name starts with the query, 1 = contains it, 2 = matched elsewhere.
    function scoreOf(nameLc, q) {
        return nameLc.startsWith(q) ? 0 : nameLc.includes(q) ? 1 : 2;
    }

    // Entries matching every token, filtered to any of `cats` (lowercase category
    // tokens) when given, ranked starts-with > contains > rest. Because `entries`
    // is already name-sorted, bucketing keeps that order inside each rank.
    function search(toks, cats) {
        const ranked = toks && toks.length > 0;
        const want = cats && cats.length > 0 ? cats : null;
        const q = ranked ? toks.join(" ") : "";
        const hits = ranked ? [[], [], []] : [];
        for (let i = 0; i < apps.entries.length; i++) {
            const a = apps.entries[i];
            if (want && !anyIn(a.cats, want))
                continue;
            if (ranked && !hasAll(a.hay, toks))
                continue;
            if (ranked)
                hits[scoreOf(a.nameLc, q)].push(a);
            else
                hits.push(a);
        }
        return ranked ? hits[0].concat(hits[1], hits[2]) : hits;
    }

    // Quickshell's DesktopEntry.execute() ignores runInTerminal
    // (https://quickshell.org/docs/v0.3.0/types/Quickshell/DesktopEntry/).
    function runInTerminal(cmd, workingDirectory) {
        if (!Array.isArray(cmd) || cmd.length === 0)
            return;
        const script = 'if command -v xdg-terminal-exec >/dev/null 2>&1; then exec xdg-terminal-exec "$@"; elif command -v kitty >/dev/null 2>&1; then exec kitty -e "$@"; else exec "$@"; fi';
        const argv = ["sh", "-c", script, "sh"].concat(cmd);
        Quickshell.execDetached(workingDirectory ? {
            command: argv,
            workingDirectory: workingDirectory
        } : argv);
    }

    function launch(entry) {
        if (!entry)
            return;
        if (entry.runInTerminal)
            apps.runInTerminal(entry.command, entry.workingDirectory);
        else
            entry.execute();
    }

    Component.onCompleted: refresh()

    // Desktop entries land one at a time while the shell starts, so rebuilding on
    // every signal would re-sort the whole list dozens of times. Coalesce the
    // burst instead. (QtObject has no default property, so these are named.)
    property Connections entryWatcher: Connections {
        target: DesktopEntries.applications
        function onValuesChanged() {
            apps.rebuildTimer.restart();
        }
    }

    property Timer rebuildTimer: Timer {
        interval: 200
        onTriggered: apps.refresh()
    }
}
