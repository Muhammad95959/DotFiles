pragma ComponentBehavior: Bound
import Quickshell
import Quickshell.Io
import "../../logic/match.js" as Match

// Web search: `<trigger> <query>` routing backed by engines.json.
Scope {
    id: root
    property var engines: []
    readonly property string moduleDir: Quickshell.shellDir + "/modules/launcher/providers/engines"
    readonly property string iconDir: root.moduleDir + "/icons"

    function engineByTrigger(t) {
        const needle = String(t || "").toLowerCase();
        for (let i = 0; i < root.engines.length; i++)
            if (String(root.engines[i].trigger || "").toLowerCase() === needle)
                return root.engines[i];
        return null;
    }
    function defaultEngine() {
        for (let i = 0; i < root.engines.length; i++)
            if (root.engines[i].default)
                return root.engines[i];
        return root.engines.length > 0 ? root.engines[0] : null;
    }
    function engineIconFile(eng) {
        const ic = String((eng && eng.iconFile) || "");
        if (ic === "")
            return "";
        if (ic.startsWith("/"))
            return ic;
        return root.iconDir + "/" + ic;
    }
    function loadEngines(text) {
        let arr = null;
        try {
            arr = JSON.parse(String(text || ""));
        } catch (e) {
            return;
        }
        if (!Array.isArray(arr))
            return;
        let out = [];
        for (let i = 0; i < arr.length; i++) {
            const e = arr[i];
            if (!e || !e.trigger || !e.url)
                continue;
            out.push({
                icon: "󰖟",
                iconFile: e.icon || "",
                name: e.name || e.trigger,
                trigger: e.trigger,
                url: e.url,
                default: e.default === true
            });
        }
        // An emptied engines.json should empty the list too, not keep stale data.
        root.engines = out;
    }
    function webItem(eng, rest, isPrivate) {
        const url = eng.url.replace("%s", encodeURIComponent(rest));
        // Show line breaks in the result row; a raw newline would break the layout.
        const preview = String(rest || "").replace(/\n/g, " ⏎ ");
        const label = isPrivate === true ? eng.name + " (private)" : eng.name;
        return {
            kind: "web",
            title: rest !== "" ? label + ": " + preview : label,
            subtitle: url,
            icon: "󰖟",
            iconFile: root.engineIconFile(eng),
            url: url,
            private: isPrivate === true
        };
    }
    function enginesMatching(prefix) {
        const p = String(prefix || "").toLowerCase();
        if (p === "")
            return root.engines.slice();
        let out = [];
        for (let i = 0; i < root.engines.length; i++) {
            const eng = root.engines[i];
            const triggerMatch = String(eng.trigger || "").toLowerCase().startsWith(p);
            const nameMatch = (eng.name || "").toLowerCase().startsWith(p);
            if (triggerMatch || nameMatch)
                out.push(eng);
        }
        return out;
    }
    function enginePickItems(prefix, triggerPrefix) {
        const matched = root.enginesMatching(prefix);
        const tp = String(triggerPrefix || "");
        let out = [];
        for (let i = 0; i < matched.length; i++) {
            const eng = matched[i];
            const trigger = tp + eng.trigger;
            out.push({
                kind: "engine",
                title: tp !== "" ? eng.name + " (private)" : eng.name,
                subtitle: trigger + " — space to search",
                icon: "󰖟",
                iconFile: root.engineIconFile(eng),
                trigger: trigger
            });
        }
        return out;
    }
    function engineHits(toks, limit) {
        const raw = toks.join(" ");
        let out = [];
        for (let i = 0; i < root.engines.length; i++) {
            const eng = root.engines[i];
            const hay = [eng.name, eng.trigger].filter(x => x).join(" ").toLowerCase();
            if (!hay.includes(raw))
                continue;
            out.push({
                kind: "engine",
                title: eng.name,
                subtitle: eng.trigger + " — w " + eng.trigger + " to search",
                icon: "󰖟",
                iconFile: root.engineIconFile(eng),
                trigger: eng.trigger,
                score: Match.scoreOf(eng.name, raw)
            });
        }
        out.sort((a, b) => a.score - b.score || String(a.title).localeCompare(String(b.title)));
        if (limit > 0)
            out = out.slice(0, limit);
        return out;
    }
    function refresh() {
        engineFile.reload();
    }

    FileView {
        id: engineFile
        path: root.moduleDir + "/engines.json"
        watchChanges: true
        onLoadedChanged: if (loaded)
            root.loadEngines(text())
        onFileChanged: root.loadEngines(text())
    }
}
