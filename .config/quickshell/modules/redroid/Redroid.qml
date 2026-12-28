pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "../common"

Scope {
    id: root

    property bool visible: false
    function toggle() {
        visible ? close() : open();
    }
    function open() {
        // Reset before mapping so the first frame is already the fresh state.
        stage = "versions";
        query = "";
        selectedIndex = 0;
        sizeMode = "start";
        pendingKind = "version";
        pendingVersion = -1;
        pendingAvd = "";
        pendingConfirmKey = "";
        flowFromStage = "";
        flowReturnIndex = 0;
        flowReturnQuery = "";
        hints.reset();
        visible = true;
        refresh();
        statusTimer.restart();
        emuTimer.restart();
    }
    function close() {
        visible = false;
    }

    readonly property string scriptPath: Quickshell.shellPath("modules/redroid/redroid.sh")
    // ── Config: Redroid versions ───────────────────────────────────────
    // redroid.sh owns image selection per version (see image_for there): Android
    // 15 and 16 always boot muhammad95959/redroid:{15,16}.0.0-gralloc, the
    // republished images with the gralloc SIGFPE fix (16 also carries the
    // ashmem/memfd fix needed on mainline kernels), and pull them on demand.
    // Version labels are zero-padded so the mono-font list stays aligned.
    readonly property var versionConfigs: [
        {
            version: 16,
            name: "Android 16.0"
        },
        {
            version: 15,
            name: "Android 15.0"
        },
        {
            version: 14,
            name: "Android 14.0"
        },
        {
            version: 13,
            name: "Android 13.0"
        },
        {
            version: 12,
            name: "Android 12.0"
        },
        {
            version: 11,
            name: "Android 11.0"
        },
        {
            version: 10,
            name: "Android 10.0"
        },
        {
            version: 9,
            name: "Android 09.0"
        },
        {
            version: 8,
            name: "Android 08.1"
        }
    ]
    readonly property var versions: versionConfigs.map(c => c.version)

    // Known AVDs seed the menu instantly; the live list from `android emulator
    // list` is merged in, so AVDs created later show up without editing this.
    readonly property var avdConfigs: [
        {
            id: "Android_07.0",
            name: "Android 07.0",
            api: "android-24",
            width: 720,
            height: 1280,
            density: 320,
            resizable: false
        }
    ]

    readonly property string iconWaydroid: "󰀲"
    readonly property string iconRedroid: "󰡨"
    readonly property string iconAvd: "󰦉"

    function nameFor(v) {
        for (let i = 0; i < versionConfigs.length; i++) {
            if (versionConfigs[i].version === v)
                return versionConfigs[i].name;
        }
        return "Android " + v;
    }

    property var versionStates: ({})
    property var versionSizes: ({})
    property var versionPorts: ({})
    property var emuStates: []
    // Assumed present until the first status poll says otherwise, so the
    // Waydroid row never pops in after the panel is already painted.
    property bool waydroidInstalled: true

    function mergeEmulator(base, live) {
        const s = live || ({});
        const presets = s.presets || [];
        return {
            id: base.id,
            name: s.name || base.name || base.id,
            api: s.api || base.api || "",
            width: s.width || base.width || 0,
            height: s.height || base.height || 0,
            density: s.density || base.density || 0,
            state: s.state || "stopped",
            serial: s.serial || "",
            resizable: s.presets ? presets.length > 0 : base.resizable === true,
            presets: presets
        };
    }

    readonly property var emulators: {
        const live = ({});
        for (let i = 0; i < emuStates.length; i++)
            live[emuStates[i].id] = emuStates[i];
        const out = [];
        for (let i = 0; i < avdConfigs.length; i++) {
            const c = avdConfigs[i];
            out.push(mergeEmulator(c, live[c.id]));
            delete live[c.id];
        }
        for (const id in live)
            out.push(mergeEmulator({
                id: id
            }, live[id]));
        return out;
    }
    property string stage: "versions"
    property string query: ""
    property int selectedIndex: 0
    property string sizeMode: "start"
    property string pendingKind: "version"
    property int pendingVersion: -1
    property string pendingAvd: ""
    property string pendingConfirmKey: ""
    property string flowFromStage: ""
    property int flowReturnIndex: 0
    property string flowReturnQuery: ""
    readonly property bool pendingWaydroid: pendingKind === "waydroid"
    readonly property bool pendingEmu: pendingKind === "emu"
    readonly property var defaultSize: ({
            width: 1080,
            height: 1920,
            density: 420
        })

    readonly property var sizeOptions: [
        {
            label: "Small Phone — 720×1280",
            width: 720,
            height: 1280,
            density: 320
        },
        {
            label: "Small Phone — 720×1600",
            width: 720,
            height: 1600,
            density: 320
        },
        {
            label: "Medium Phone — 1080×1920",
            width: 1080,
            height: 1920,
            density: 420
        },
        {
            label: "Medium Phone — 1080×2400",
            width: 1080,
            height: 2400,
            density: 420
        },
        {
            label: "Large Phone — 1200×2670",
            width: 1200,
            height: 2670,
            density: 440
        },
        {
            label: "Large Phone — 1440×3200",
            width: 1440,
            height: 3200,
            density: 560
        },
        {
            label: "Foldable (Outer) — 904×2316",
            width: 904,
            height: 2316,
            density: 380
        },
        {
            label: "Foldable (Inner) — 1812×2176",
            width: 1812,
            height: 2176,
            density: 420
        },
        {
            label: "Small Tablet — 1200×1920",
            width: 1200,
            height: 1920,
            density: 240
        },
        {
            label: "Large Tablet — 1600×2560",
            width: 1600,
            height: 2560,
            density: 320
        }
    ]

    readonly property var pendingEmulator: {
        for (let i = 0; i < emulators.length; i++)
            if (emulators[i].id === pendingAvd)
                return emulators[i];
        return null;
    }
    readonly property var pendingPresets: pendingEmulator ? (pendingEmulator.presets || []) : []

    // Actions are never removed from the list: state arrives from an async
    // `redroid.sh status` poll, and filtering on it made the panel reflow under
    // the cursor. Rows that don't apply are disabled instead.
    function buildActions(all, running, resizable) {
        return all.map(function (a) {
            return {
                key: a.key,
                label: a.label,
                subtitle: a.subtitle || "",
                icon: a.icon,
                hint: a.hint || "",
                at: a.at,
                disabled: (a.when === "running" && !running) || (a.when === "stopped" && running) || (a.needsPresets && !resizable)
            };
        });
    }

    // Disabled rows stay in the list but are never a keyboard stop.
    function stepEnabled(from, to) {
        const n = currentModel.length;
        if (n === 0)
            return from;
        const dir = to < from ? -1 : 1;
        for (let k = 0; k < n; k++) {
            const j = ((to + dir * k) % n + n) % n;
            if (currentModel[j].disabled !== true)
                return j;
        }
        return from;
    }

    readonly property var redroidActions: {
        const running = (versionStates[String(pendingVersion)] || "stopped") === "running";
        return buildActions([
            {
                key: running ? "open" : "start",
                label: running ? "Open" : "Start & open",
                subtitle: running ? "" : sizeLabel(sizeFor(pendingVersion)),
                icon: running ? "󰖯" : "󰐥",
                hint: "o",
                when: "any"
            },
            {
                key: running ? "resize" : "start-size",
                label: running ? "Resize screen…" : "Start with size…",
                icon: "󰍹",
                hint: "z",
                when: "any"
            },
            {
                key: "screenshot",
                label: "Screenshot",
                icon: "󰄀",
                hint: "t",
                when: "running"
            },
            {
                key: "restart",
                label: "Restart",
                icon: "󰑓",
                hint: "r",
                when: "running"
            },
            {
                key: "stop",
                label: "Stop",
                icon: "󰓛",
                hint: "s",
                when: "running"
            },
            {
                key: "kill",
                label: "Force kill",
                icon: "󰚌",
                hint: "k",
                when: "running"
            },
            {
                key: "logs",
                label: "Follow logs",
                icon: "󰈙",
                hint: "l",
                at: 7,
                when: "any"
            },
            {
                key: "shell",
                label: "Shell",
                icon: "󰆍",
                hint: "h",
                when: "running"
            },
            {
                key: "copy",
                label: "Copy ADB address",
                icon: "󰅇",
                hint: "y",
                when: "running"
            },
            {
                key: "doctor",
                label: "Diagnostics report",
                icon: "󰒓",
                hint: "d",
                when: "any"
            },
            {
                key: "clear",
                label: "Clear data (danger)",
                icon: "󰃢",
                hint: "c",
                when: "any"
            }
        ], running, true);
    }

    readonly property var waydroidActions: {
        const running = (versionStates["waydroid"] || "stopped") === "running";
        return buildActions([
            {
                key: running ? "open" : "start",
                label: running ? "Open UI" : "Start & open",
                icon: running ? "󰖯" : "󰐥",
                hint: "o",
                when: "any"
            },
            {
                key: "screenshot",
                label: "Screenshot",
                icon: "󰄀",
                hint: "t",
                when: "running"
            },
            {
                key: "restart",
                label: "Restart",
                icon: "󰑓",
                hint: "r",
                when: "running"
            },
            {
                key: "stop",
                label: "Stop",
                icon: "󰓛",
                hint: "s",
                when: "running"
            },
            {
                key: "logs",
                label: "Follow logs",
                icon: "󰈙",
                hint: "l",
                at: 7,
                when: "any"
            },
            {
                key: "shell",
                label: "Shell",
                icon: "󰆍",
                hint: "h",
                when: "running"
            },
            {
                key: "copy",
                label: "Copy ADB address",
                icon: "󰅇",
                hint: "y",
                when: "running"
            },
            {
                key: "doctor",
                label: "Diagnostics report",
                icon: "󰒓",
                hint: "d",
                when: "any"
            }
        ], running, true);
    }

    readonly property var emulatorActions: {
        const running = pendingEmulator ? pendingEmulator.state === "running" : false;
        const resizable = !!(pendingEmulator && pendingEmulator.resizable);
        return buildActions([
            {
                key: running ? "open" : "start",
                label: running ? "Focus window" : "Start & open",
                icon: running ? "󰖯" : "󰐥",
                hint: "o",
                when: "any"
            },
            {
                key: "cold",
                label: "Cold boot",
                icon: "󰜉",
                hint: "b",
                when: "stopped"
            },
            {
                key: "resize",
                label: "Resize display…",
                subtitle: "live adaptive AVD presets",
                icon: "󰍹",
                hint: "z",
                when: "running",
                needsPresets: true
            },
            {
                key: "screenshot",
                label: "Screenshot",
                icon: "󰄀",
                hint: "t",
                when: "running"
            },
            {
                key: "restart",
                label: "Restart",
                icon: "󰑓",
                hint: "r",
                when: "running"
            },
            {
                key: "stop",
                label: "Stop",
                icon: "󰓛",
                hint: "s",
                when: "running"
            },
            {
                key: "kill",
                label: "Force kill",
                icon: "󰚌",
                hint: "k",
                when: "running"
            },
            {
                key: "logs",
                label: "Follow logs",
                icon: "󰈙",
                hint: "l",
                at: 7,
                when: "any"
            },
            {
                key: "shell",
                label: "Shell",
                icon: "󰆍",
                hint: "h",
                when: "running"
            },
            {
                key: "copy",
                label: "Copy ADB serial",
                icon: "󰅇",
                hint: "y",
                when: "running"
            },
            {
                key: "doctor",
                label: "Diagnostics report",
                icon: "󰒓",
                hint: "d",
                when: "any"
            }
        ], running, resizable);
    }

    readonly property var deviceActions: pendingWaydroid ? waydroidActions : (pendingEmu ? emulatorActions : redroidActions)

    readonly property var confirmOptions: {
        const kill = pendingConfirmKey === "kill";
        return [
            {
                key: "yes",
                label: kill ? "Yes, force kill now" : "Yes, delete container and data",
                icon: kill ? "󰚌" : "󰃢",
                hint: "y"
            },
            {
                key: "no",
                label: "Cancel",
                icon: "󰅖",
                hint: "c"
            }
        ];
    }

    function parseSizeStr(s) {
        const m = /^(\d{2,4})x(\d{2,4})@(\d{2,3})$/.exec(String(s || "").trim());
        if (!m)
            return null;
        return {
            width: parseInt(m[1]),
            height: parseInt(m[2]),
            density: parseInt(m[3])
        };
    }

    function sizeFor(v) {
        return parseSizeStr(versionSizes[String(v)]) || defaultSize;
    }

    // redroid.sh reports each version's port, so the formula lives in one place.
    function portFor(v) {
        return versionPorts[String(v)] || (5500 + v);
    }

    function sizeLabel(s) {
        return s.width + "×" + s.height + " @" + s.density;
    }

    // Accepts "1440x3200@560", "1440×3200 560", "1440 3200 560".
    function sizeQuery(q) {
        const m = /^\s*(\d{2,4})\s*(?:[x×*]\s*|\s+)(\d{2,4})\s*[@:\s]\s*(\d{2,3})\s*$/.exec(String(q || ""));
        if (!m)
            return null;
        return {
            width: parseInt(m[1]),
            height: parseInt(m[2]),
            density: parseInt(m[3])
        };
    }

    readonly property var currentModel: {
        const q = query.toLowerCase().trim();
        let out = [];

        if (stage === "versions") {
            const wdState = versionStates["waydroid"] || "stopped";
            const wdTitle = "Waydroid";
            const wdSubtitle = "container session";
            if (Nav.matches(q, wdTitle + " " + wdSubtitle + " " + wdState + " android"))
                out.push({
                    kind: "waydroid",
                    version: "waydroid",
                    state: wdState,
                    disabled: !waydroidInstalled,
                    title: wdTitle,
                    subtitle: wdSubtitle,
                    icon: iconWaydroid
                });
            for (let i = 0; i < versions.length; i++) {
                const v = versions[i];
                const state = versionStates[String(v)] || "stopped";
                const title = nameFor(v);
                const saved = versionSizes[String(v)];
                const subtitle = "redroid" + v + " • " + (saved || "localhost:" + portFor(v));
                if (!Nav.matches(q, title + " " + subtitle + " " + state))
                    continue;
                out.push({
                    kind: "version",
                    version: v,
                    state: state,
                    title: title,
                    subtitle: subtitle,
                    icon: iconRedroid
                });
            }
            for (let i = 0; i < emulators.length; i++) {
                const e = emulators[i];
                const title = e.name || e.id;
                const subtitle = "AVD • " + (e.api || "android") + (e.width ? " • " + e.width + "×" + e.height : "") + (e.resizable ? " • resizable" : "") + (e.serial ? " • " + e.serial : "");
                if (!Nav.matches(q, title + " " + subtitle + " " + e.state + " emulator avd"))
                    continue;
                out.push({
                    kind: "emulator",
                    avd: e.id,
                    state: e.state,
                    title: title,
                    subtitle: subtitle,
                    icon: iconAvd
                });
            }
        } else if (stage === "presets") {
            const cur = pendingEmulator;
            for (let i = 0; i < pendingPresets.length; i++) {
                const p = pendingPresets[i];
                const isCurrent = !!cur && cur.width === p.width && cur.height === p.height && cur.density === p.density;
                const subtitle = p.width + "×" + p.height + " • " + p.density + " dpi • " + (isCurrent ? "current" : "applies live");
                if (!Nav.matches(q, p.label + " " + subtitle + " preset display"))
                    continue;
                out.push({
                    kind: "preset",
                    index: p.index,
                    title: p.label,
                    subtitle: subtitle,
                    icon: "󰍹"
                });
            }
        } else if (stage === "sizes") {
            const running = (versionStates[String(pendingVersion)] || "stopped") === "running";
            const saved = parseSizeStr(versionSizes[String(pendingVersion)]);
            const current = saved || defaultSize;
            out.push({
                kind: "size",
                key: "last",
                width: current.width,
                height: current.height,
                density: current.density,
                title: (saved ? "Last used" : "Default") + " — " + current.width + "×" + current.height,
                subtitle: current.density + " dpi" + (saved ? " • what " + nameFor(pendingVersion) + " ran with" : " • first-run default"),
                icon: "󰄬",
                hint: saved ? "l" : "f"
            });
            if (running && sizeMode === "resize")
                out.push({
                    kind: "size",
                    key: "reset",
                    title: "Container default",
                    subtitle: "wm size reset • native resolution",
                    icon: "󰑓",
                    hint: "d"
                });

            for (let i = 0; i < sizeOptions.length; i++) {
                const s = sizeOptions[i];
                const subtitle = s.width + "×" + s.height + " • " + s.density + " dpi";
                if (!Nav.matches(q, s.label + " " + subtitle))
                    continue;
                out.push({
                    kind: "size",
                    key: s.width + "x" + s.height + ":" + s.density,
                    width: s.width,
                    height: s.height,
                    density: s.density,
                    title: s.label,
                    subtitle: subtitle,
                    icon: "󰍹"
                });
            }

            const parsed = sizeQuery(query);
            if (parsed || Nav.matches(q, "custom size resolution")) {
                out.push({
                    kind: "size",
                    key: "custom",
                    custom: parsed,
                    title: parsed ? "Custom — " + parsed.width + "×" + parsed.height : "Custom size…",
                    subtitle: parsed ? parsed.density + " dpi" : "type 1440x3200@560 in the search field",
                    icon: "󰌷",
                    hint: "c"
                });
            }
        } else if (stage === "actions") {
            const list = deviceActions;
            for (let i = 0; i < list.length; i++) {
                const a = list[i];
                if (!Nav.matches(q, a.label + " " + (a.subtitle || "")))
                    continue;
                out.push({
                    kind: "action",
                    key: a.key,
                    title: a.label,
                    subtitle: a.subtitle || "",
                    icon: a.icon,
                    hint: a.hint,
                    at: a.at,
                    disabled: a.disabled
                });
            }
        } else if (stage === "confirm") {
            for (let i = 0; i < confirmOptions.length; i++) {
                const c = confirmOptions[i];
                if (!Nav.matches(q, c.label))
                    continue;
                out.push({
                    kind: "confirm",
                    key: c.key,
                    title: c.label,
                    subtitle: "",
                    icon: c.icon,
                    hint: c.hint,
                    at: c.at
                });
            }
        }
        return out;
    }

    readonly property int currentCount: currentModel.length
    // Filtering can shrink the list under the cursor; keep the index valid.
    onCurrentCountChanged: if (selectedIndex >= currentCount)
        selectedIndex = 0
    readonly property int rowH: 42
    readonly property int rowGap: 6
    // 11 rows per page; the panel keeps a 4:5 aspect.
    readonly property int rowsVisible: 11
    readonly property real aspect: 4 / 5
    // Every stage uses the same viewport so the panel never changes size.
    readonly property int listHeight: rowsVisible * rowH + (rowsVisible - 1) * rowGap

    readonly property int runningCount: {
        let n = 0;
        for (let i = 0; i < versions.length; i++)
            if ((versionStates[String(versions[i])] || "stopped") === "running")
                n++;
        for (let i = 0; i < emulators.length; i++)
            if (emulators[i].state === "running")
                n++;
        if ((versionStates["waydroid"] || "stopped") === "running")
            n++;
        return n;
    }

    readonly property string pendingName: pendingWaydroid ? "Waydroid" : (pendingEmu ? (pendingEmulator ? pendingEmulator.name : pendingAvd) : nameFor(pendingVersion))

    readonly property string stageIcon: {
        if (stage === "sizes" || stage === "presets")
            return "󰍹";
        if (stage === "confirm")
            return pendingConfirmKey === "kill" ? "󰚌" : "󰃢";
        return "󰀲";
    }

    readonly property string headerTitle: {
        if (stage === "versions")
            return "Redroid";
        if (stage === "sizes")
            return (sizeMode === "resize" ? "Resize " : "Start ") + pendingName + " • screen size";
        if (stage === "presets")
            return "Resize " + pendingName + " • display preset";
        if (stage === "actions")
            return pendingName;
        if (stage === "confirm")
            return pendingConfirmKey === "kill" ? "Force kill " + pendingName + "?" : "Clear " + nameFor(pendingVersion) + " data?";
        return "Redroid";
    }

    readonly property string headerSubtitle: {
        if (stage === "versions")
            return currentCount + " targets • " + runningCount + " running";
        if (stage === "sizes")
            return sizeMode === "resize" ? "applies live • pick a size" : "pick a size to boot with";
        if (stage === "presets")
            return "resizable AVD • applies instantly";
        if (stage === "actions") {
            if (pendingWaydroid)
                return (versionStates["waydroid"] || "stopped") === "running" ? "running • container session" : "stopped • container session";
            if (pendingEmu)
                return (pendingEmulator && pendingEmulator.state === "running" ? "running • " + (pendingEmulator.serial || "AVD") + (pendingEmulator.resizable ? " • resizable" : "") : "stopped • " + (pendingEmulator ? (pendingEmulator.api || "AVD") : "AVD") + (pendingEmulator && pendingEmulator.resizable ? " • resizable" : ""));
            return "localhost:" + portFor(pendingVersion) + " • " + (versionStates[String(pendingVersion)] || "stopped");
        }
        if (stage === "confirm")
            return pendingConfirmKey === "kill" ? "unsaved state will be lost" : "this deletes the container and its data volume";
        return "";
    }

    readonly property string searchPlaceholder: {
        if (stage === "versions")
            return "Search Android version…";
        if (stage === "sizes")
            return "Search size — or type 1440x3200@560";
        if (stage === "presets")
            return "Search display preset…";
        if (stage === "actions")
            return "Search action…";
        return "Search…";
    }

    function refreshStatus() {
        if (!listProc.running)
            listProc.running = true;
    }

    // `android emulator list` costs over a second per run, so AVDs poll slower
    // than container state and only push a new model when something changed.
    function refreshEmulators() {
        if (!emuProc.running)
            emuProc.running = true;
    }

    function refresh() {
        refreshStatus();
        refreshEmulators();
    }

    function sameJson(a, b) {
        return JSON.stringify(a) === JSON.stringify(b);
    }

    Process {
        id: listProc
        command: ["bash", root.scriptPath, "status"].concat(root.versions.map(function (v) {
            return String(v);
        }))
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const lines = String(text || "").split("\n");
                let states = {};
                let sizes = {};
                let ports = {};
                for (let i = 0; i < lines.length; i++) {
                    const p = lines[i].split("\t");
                    if (p.length < 2 || p[0] === "")
                        continue;
                    states[p[0]] = p[1];
                    if (p[2])
                        sizes[p[0]] = p[2];
                    if (p[3])
                        ports[p[0]] = parseInt(p[3]);
                }
                root.waydroidInstalled = states["waydroid"] !== undefined;
                if (!sameJson(states, root.versionStates))
                    root.versionStates = states;
                if (!sameJson(sizes, root.versionSizes))
                    root.versionSizes = sizes;
                if (!sameJson(ports, root.versionPorts))
                    root.versionPorts = ports;
            }
        }
    }

    Process {
        id: emuProc
        command: ["bash", root.scriptPath, "emulators"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const lines = String(text || "").split("\n");
                const states = [];
                for (let i = 0; i < lines.length; i++) {
                    if (lines[i].trim() === "")
                        continue;
                    const p = lines[i].split("\t");
                    if (p.length < 4)
                        continue;
                    const presets = (p[8] || "").split(";").filter(function (s) {
                        return s !== "";
                    }).map(function (s) {
                        const f = s.split(":");
                        return {
                            index: parseInt(f[0]),
                            label: f[1] || ("Preset " + f[0]),
                            width: parseInt(f[2]),
                            height: parseInt(f[3]),
                            density: parseInt(f[4])
                        };
                    });
                    states.push({
                        id: p[0],
                        name: p[1] || p[0],
                        api: p[2],
                        state: p[3],
                        serial: p[4] || "",
                        width: parseInt(p[5]) || 0,
                        height: parseInt(p[6]) || 0,
                        density: parseInt(p[7]) || 0,
                        presets: presets
                    });
                }
                if (!sameJson(states, root.emuStates))
                    root.emuStates = states;
            }
        }
    }

    Timer {
        id: statusTimer
        interval: 5000
        repeat: true
        running: root.visible
        onTriggered: root.refreshStatus()
    }

    Timer {
        id: emuTimer
        interval: 15000
        repeat: true
        running: root.visible
        onTriggered: root.refreshEmulators()
    }

    function runV(cmd, v, size) {
        const args = ["bash", scriptPath, cmd, String(v)];
        if (size)
            args.push(String(size.width), String(size.height), String(size.density));
        Quickshell.execDetached(args);
    }

    function runWaydroid(action) {
        Quickshell.execDetached(["bash", root.scriptPath, "waydroid", action]);
    }

    function runEmu(action, arg) {
        const args = ["bash", root.scriptPath, "emu", action, root.pendingAvd];
        if (arg !== undefined && arg !== null && String(arg) !== "")
            args.push(String(arg));
        Quickshell.execDetached(args);
    }

    function enterStage(s) {
        stage = s;
        selectedIndex = 0;
        query = "";
    }

    function selectTarget(kind, version, avd) {
        pendingKind = kind;
        pendingVersion = version;
        pendingAvd = avd || "";
        enterStage("actions");
    }

    function chooseVersion(idx) {
        const list = currentModel;
        if (idx < 0 || idx >= list.length)
            return;
        const e = list[idx];
        if (e.disabled)
            return;
        if (e.kind === "waydroid")
            return selectTarget("waydroid", -1, "");
        if (e.kind === "emulator")
            return selectTarget("emu", -1, e.avd);
        selectTarget("version", e.version, "");
    }

    function chooseSize(idx) {
        const list = currentModel;
        if (idx < 0 || idx >= list.length)
            return;
        const s = list[idx];
        if (pendingVersion < 0)
            return;
        if (s.key === "reset") {
            runV("size-reset", pendingVersion);
            if (!returnToOrigin())
                close();
            return;
        }
        let size = s;
        if (s.key === "custom") {
            size = s.custom || sizeQuery(query);
            if (!size)
                return;
        }
        runV(sizeMode === "resize" ? "resize" : "start", pendingVersion, size);
        if (!returnToOrigin())
            close();
    }

    function executeAction(a, keepOpen) {
        if (!a || a.disabled)
            return;
        if (pendingVersion < 0 && !pendingWaydroid && !pendingEmu)
            return;
        if (a.key === "clear" || a.key === "kill") {
            rememberOrigin();
            pendingConfirmKey = a.key;
            enterStage("confirm");
            selectedIndex = 1;
            return;
        }
        if (pendingWaydroid) {
            runWaydroid(a.key);
            if (!keepOpen)
                close();
            return;
        }
        if (pendingEmu) {
            if (a.key === "resize") {
                rememberOrigin();
                enterStage("presets");
            } else {
                runEmu(a.key);
                if (!keepOpen)
                    close();
            }
            return;
        }
        if (a.key === "start-size") {
            rememberOrigin();
            sizeMode = "start";
            enterStage("sizes");
            return;
        }
        if (a.key === "resize") {
            rememberOrigin();
            sizeMode = "resize";
            enterStage("sizes");
            return;
        }
        if (a.key === "start") {
            runV("start", pendingVersion, sizeFor(pendingVersion));
            if (!keepOpen)
                close();
            return;
        }
        runV(a.key, pendingVersion);
        if (!keepOpen)
            close();
    }

    function chooseAction(idx) {
        const list = currentModel;
        if (idx < 0 || idx >= list.length)
            return;
        executeAction(list[idx], false);
    }

    function choosePreset(idx) {
        const list = currentModel;
        if (idx < 0 || idx >= list.length)
            return;
        const p = list[idx];
        if (p.kind !== "preset")
            return;
        runEmu("resize", p.index);
        if (!returnToOrigin())
            close();
    }

    function applyConfirm(option) {
        if (!option)
            return;
        if (option.key === "yes") {
            if (pendingConfirmKey === "kill") {
                if (pendingEmu)
                    runEmu("kill");
                else if (pendingVersion >= 0)
                    runV("kill", pendingVersion);
            } else if (pendingConfirmKey === "clear" && pendingVersion >= 0) {
                runV("clear", pendingVersion);
            }
            if (!returnToOrigin())
                close();
        } else {
            onBack();
        }
    }

    function rememberOrigin() {
        flowFromStage = stage;
        flowReturnIndex = selectedIndex;
        flowReturnQuery = query;
    }

    function returnToOrigin() {
        if (flowFromStage !== "versions")
            return false;
        const idx = flowReturnIndex;
        const q = flowReturnQuery;
        flowFromStage = "";
        stage = "versions";
        query = q;
        selectedIndex = Math.max(0, Math.min(idx, Math.max(0, currentModel.length - 1)));
        return true;
    }

    function leaveConfirm() {
        pendingConfirmKey = "";
        if (!returnToOrigin())
            enterStage("actions");
    }

    function chooseConfirm(idx) {
        const list = currentModel;
        if (idx < 0 || idx >= list.length)
            return;
        applyConfirm(list[idx]);
    }

    function onAccepted() {
        if (stage === "versions")
            chooseVersion(selectedIndex);
        else if (stage === "sizes")
            chooseSize(selectedIndex);
        else if (stage === "presets")
            choosePreset(selectedIndex);
        else if (stage === "actions")
            chooseAction(selectedIndex);
        else if (stage === "confirm")
            chooseConfirm(selectedIndex);
    }

    function onBack() {
        if (stage === "versions")
            return close();
        if (stage === "confirm") {
            leaveConfirm();
            return;
        }
        if (stage === "sizes" || stage === "presets") {
            if (returnToOrigin())
                return;
        }
        enterStage(stage === "actions" ? "versions" : "actions");
    }

    function setPendingTarget(e) {
        if (e.kind === "waydroid") {
            pendingKind = "waydroid";
            pendingVersion = -1;
            pendingAvd = "";
        } else if (e.kind === "emulator") {
            pendingKind = "emu";
            pendingVersion = -1;
            pendingAvd = e.avd || "";
        } else {
            pendingKind = "version";
            pendingVersion = e.version;
            pendingAvd = "";
        }
    }

    function runAltAction(event) {
        if (!event || !(event.modifiers & Qt.AltModifier))
            return false;
        if (stage === "versions") {
            const list = currentModel;
            const e = list[selectedIndex];
            if (!e || e.disabled)
                return false;
            const pk = pendingKind;
            const pv = pendingVersion;
            const pa = pendingAvd;
            setPendingTarget(e);
            const hit = hints.find(event, deviceActions);
            if (!hit || hit.disabled) {
                pendingKind = pk;
                pendingVersion = pv;
                pendingAvd = pa;
                return !!hit;
            }
            executeAction(hit, true);
            return true;
        }
        if (stage === "actions") {
            const hit = hints.find(event, deviceActions);
            if (!hit)
                return false;
            executeAction(hit, false);
            return true;
        }
        if (stage === "confirm") {
            const hit = hints.find(event, confirmOptions);
            if (!hit)
                return false;
            applyConfirm(hit);
            return true;
        }
        if (stage === "sizes") {
            const hit = hints.find(event, currentModel);
            if (!hit)
                return false;
            chooseSize(currentModel.indexOf(hit));
            return true;
        }
        return false;
    }

    function openVersion(vstr) {
        const s = String(vstr || "");
        const isWaydroid = /^waydroid$/i.test(s);
        const isEmu = /^emu[: ]/i.test(s);
        const v = parseInt(s);
        if (!isWaydroid && !isEmu && isNaN(v))
            return;
        open();
        if (isWaydroid)
            return selectTarget("waydroid", -1, "");
        if (isEmu)
            return selectTarget("emu", -1, s.replace(/^emu[: ]\s*/i, ""));
        selectTarget("version", v, "");
    }

    Hints {
        id: hints
    }

    LazyLoader {
        active: root.visible

        Variants {
            model: Quickshell.screens

            Modal {
                required property var modelData
                screen: modelData
                visible: root.visible
                namespace: "quickshell-redroid"
                onDismissed: root.onBack()

                Rectangle {
                    id: container
                    height: mainCol.implicitHeight + 32
                    // Aspect-driven, but short stages (few rows) still fit the header.
                    width: Math.max(380, Math.round(height * root.aspect))
                    anchors.centerIn: parent
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.color: Theme.border
                    border.width: 1
                    clip: true
                    LayoutMirroring.enabled: false

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }

                    ColumnLayout {
                        id: mainCol
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ModalHeader {
                            icon: root.stageIcon
                            title: root.headerTitle
                            subtitle: root.headerSubtitle
                            showBack: root.stage !== "versions"
                            backIcon: "󰦛"
                            showRefresh: true
                            onBack: root.onBack()
                            onRefresh: root.refresh()
                            onClose: root.close()
                        }

                        SearchField {
                            id: searchField
                            icon: ""
                            placeholder: root.searchPlaceholder
                            onEdited: text => root.query = text
                            onCleared: root.query = ""
                            onAccepted: root.onAccepted()
                            onKeyPressed: event => {
                                hints.press(event);
                                if (event.key === Qt.Key_Escape) {
                                    if (root.stage === "versions")
                                        root.close();
                                    else
                                        root.onBack();
                                    event.accepted = true;
                                    return;
                                }
                                if (root.runAltAction(event)) {
                                    event.accepted = true;
                                    return;
                                }
                                const ni = Nav.keyIndex(event, root.currentCount, root.selectedIndex, 1, root.rowsVisible);
                                if (ni >= 0) {
                                    root.selectedIndex = root.stepEnabled(root.selectedIndex, ni);
                                    event.accepted = true;
                                }
                            }
                            onKeyReleased: event => hints.release(event)
                            Connections {
                                target: root
                                function onQueryChanged() {
                                    if (searchField.text !== root.query)
                                        searchField.text = root.query;
                                }
                            }
                        }

                        ListView {
                            id: listView
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.listHeight
                            Layout.fillHeight: false
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: root.rowGap
                            model: root.currentModel

                            Connections {
                                target: root
                                function onSelectedIndexChanged() {
                                    if (root.selectedIndex < 0)
                                        return;
                                    listView.currentIndex = root.selectedIndex;
                                    Nav.follow(listView, root.selectedIndex);
                                }
                            }

                            delegate: Rectangle {
                                id: del
                                required property var modelData
                                required property int index
                                readonly property bool isDeviceRow: modelData.kind === "version" || modelData.kind === "waydroid" || modelData.kind === "emulator"
                                readonly property bool dimmed: modelData.disabled === true
                                width: listView.width
                                height: root.rowH
                                radius: Theme.radiusSm
                                color: root.selectedIndex === index && !del.dimmed ? Theme.surfaceHover : Theme.surface
                                border.color: root.selectedIndex === index && !del.dimmed ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    Rectangle {
                                        width: 28
                                        height: 28
                                        radius: 6
                                        color: del.isDeviceRow ? (del.modelData.state === "running" ? Qt.alpha(Theme.accent, 0.2) : Theme.bg) : Qt.alpha(Theme.accent, 0.12)
                                        border.color: Theme.border
                                        border.width: 1
                                        Layout.alignment: Qt.AlignVCenter
                                        Text {
                                            anchors.centerIn: parent
                                            anchors.verticalCenterOffset: 0.5
                                            text: del.modelData.icon || "󰀲"
                                            color: del.isDeviceRow && del.modelData.state === "running" ? Theme.accent : Theme.fg
                                            opacity: del.dimmed ? 0.4 : 1
                                            font.family: Theme.nerdFont
                                            font.pixelSize: 12
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 2

                                        Text {
                                            text: hints.underline(del.modelData.title || "", del.modelData.hint, del.modelData.at)
                                            textFormat: hints.textFormat
                                            color: Theme.fg
                                            opacity: del.dimmed ? 0.4 : 1
                                            font.family: Theme.monoFont
                                            font.pixelSize: 12
                                            font.bold: root.selectedIndex === del.index
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                            verticalAlignment: Text.AlignVCenter
                                            lineHeight: 1.0
                                            lineHeightMode: Text.ProportionalHeight
                                        }

                                        Text {
                                            text: del.modelData.subtitle || ""
                                            visible: text !== ""
                                            color: Theme.fg
                                            opacity: del.dimmed ? 0.25 : 0.5
                                            font.family: Theme.monoFont
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            horizontalAlignment: Text.AlignLeft
                                            LayoutMirroring.enabled: false
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                    }

                                    Rectangle {
                                        visible: del.isDeviceRow
                                        width: stateText.implicitWidth + 14
                                        height: 18
                                        radius: 9
                                        color: del.modelData.state === "running" ? Qt.alpha(Theme.accent, 0.15) : Qt.alpha(Theme.fg, 0.06)
                                        border.color: del.modelData.state === "running" ? Qt.alpha(Theme.accent, 0.5) : Qt.alpha(Theme.fg, 0.15)
                                        border.width: 1
                                        Layout.alignment: Qt.AlignVCenter
                                        Text {
                                            id: stateText
                                            anchors.centerIn: parent
                                            text: del.modelData.state === "running" ? "running" : "stopped"
                                            color: del.modelData.state === "running" ? Theme.accent : Theme.fg
                                            opacity: del.modelData.state === "running" ? 1 : 0.55
                                            font.family: Theme.monoFont
                                            font.pixelSize: 9
                                            font.bold: del.modelData.state === "running"
                                        }
                                    }

                                    Text {
                                        visible: !!del.modelData.hint
                                        text: "Alt+" + String(del.modelData.hint || "").toUpperCase()
                                        color: Theme.fg
                                        opacity: 0.35
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: del.dimmed ? Qt.ArrowCursor : Qt.PointingHandCursor
                                    onClicked: {
                                        if (del.dimmed)
                                            return;
                                        if (root.selectedIndex === del.index)
                                            root.onAccepted();
                                        else
                                            root.selectedIndex = del.index;
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: root.currentCount === 0
                                text: {
                                    if (root.stage === "versions")
                                        return "No matching versions";
                                    if (root.stage === "sizes")
                                        return "No matching sizes";
                                    if (root.stage === "presets")
                                        return "No matching presets";
                                    return "No matching actions";
                                }
                                color: Theme.fg
                                opacity: 0.55
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                            }
                        }

                        KeyHints {
                            spacing: 8
                            items: [
                                {
                                    text: root.stage === "versions" ? "↵ select" : root.stage === "sizes" ? (root.sizeMode === "resize" ? "↵ resize" : "↵ start & open") : root.stage === "presets" ? "↵ resize" : root.stage === "actions" ? "↵ run" : "↵ confirm"
                                },
                                "|",
                                {
                                    text: root.stage === "versions" ? "Esc close" : "Esc back"
                                },
                                {
                                    text: "|",
                                    visible: root.stage === "versions"
                                },
                                {
                                    text: root.runningCount + " running",
                                    color: Theme.accent,
                                    pixelSize: 9,
                                    bold: false,
                                    opacity: 1,
                                    visible: root.stage === "versions"
                                }
                            ]
                        }
                    }

                    Component.onCompleted: if (root.visible)
                        searchField.forceActiveFocus()
                    Connections {
                        target: root
                        function onVisibleChanged() {
                            if (root.visible)
                                searchField.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "redroid"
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
        function openVersion(version: string): string {
            root.openVersion(version);
            return "ok";
        }
        function start(version: string, width: string, height: string, density: string): string {
            root.runV("start", parseInt(version), {
                width: parseInt(width),
                height: parseInt(height),
                density: parseInt(density)
            });
            return "ok";
        }
        function stop(version: string): string {
            root.runV("stop", parseInt(version));
            return "ok";
        }
        function waydroid(action: string): string {
            root.runWaydroid(action || "start");
            return "ok";
        }
        function emuResize(avd: string, index: string): string {
            Quickshell.execDetached(["bash", root.scriptPath, "emu", "resize", avd, index]);
            return "ok";
        }
        function doctor(): string {
            Quickshell.execDetached(["bash", root.scriptPath, "doctor"]);
            return "ok";
        }
    }

    GlobalShortcut {
        name: "redroidToggle"
        description: "Toggle Redroid manager"
        onPressed: root.toggle()
    }
}
