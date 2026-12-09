pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

// Calculator: explicit `= expr` mode plus implicit math detection.
Scope {
    id: root
    required property string query
    required property string calcPrefix
    property string calcResult: ""
    property string calcExpr: ""
    property string calcError: ""
    property string _pendingExpr: ""

    // Names the evaluator exposes; anything else is a word, not math. Keeps
    // non-expressions ("gpt-4o") from spawning python on every keystroke.
    readonly property string _mathNames: "abs|acos|acosh|asin|asinh|atan|atan2|atanh|ceil|comb|copysign|cos|cosh|degrees|dist|e|erf|erfc|exp|expm1|fabs|factorial|floor|fmod|frexp|fsum|gamma|gcd|hypot|inf|isclose|isfinite|isinf|isnan|isqrt|ldexp|lgamma|log|log10|log1p|log2|max|min|modf|nan|nextafter|perm|pi|pow|prod|radians|remainder|round|sin|sinh|sqrt|tan|tanh|tau|trunc|ulp"

    function calcExprOf(q) {
        const s = String(q || "").replace(/\n/g, " ").replace(/^\s+/, "");
        return (root.calcPrefix !== "" && s.startsWith(root.calcPrefix)) ? s.slice(root.calcPrefix.length).trim() : s.trim();
    }
    function isMathCandidate(s, explicit) {
        const t = String(s || "").trim();
        if (t.length < (explicit ? 1 : 2) || t.length > 120)
            return false;
        if (/[;`$\\{}[\]]/.test(t))
            return false;
        if (!/\d/.test(t))
            return false;
        if (/^(https?:|ftp:|file:|\/|[a-zA-Z]:\\)/.test(t))
            return false;
        if (!/^[\d\s+\-*/%().,^a-zA-Z_!]+$/.test(t))
            return false;
        const stripped = t.replace(new RegExp("\\b(?:" + root._mathNames + ")\\b", "g"), "0");
        if (/[a-zA-Z_]/.test(stripped))
            return false;
        return explicit || /[+\-*/%^(),!]/.test(t);
    }
    function explicitItem(spaced) {
        const expr = String(spaced || "").slice(root.calcPrefix.length).trim();
        if (expr === "")
            return {
                kind: "calc",
                title: "Calculator",
                subtitle: "Type an expression",
                icon: "󰪚"
            };
        if (root.calcExpr === expr && root.calcResult !== "")
            return {
                kind: "calc",
                title: "= " + root.calcResult,
                subtitle: expr,
                icon: "󰪚"
            };
        if (root.calcExpr === expr && root.calcError !== "")
            return {
                kind: "calc",
                title: "= " + root.calcError,
                subtitle: expr,
                icon: "󰪚"
            };
        if (!root.isMathCandidate(expr, true))
            return {
                kind: "calc",
                title: "= " + expr,
                subtitle: "Invalid expression",
                icon: "󰪚"
            };
        return {
            kind: "calc",
            title: "= " + expr,
            subtitle: "Calculating…",
            icon: "󰪚"
        };
    }
    // Implicit hits only surface successful evaluations, never error text.
    function implicitHit(raw) {
        if (root.calcResult !== "" && root.calcExpr === raw)
            return {
                kind: "calc",
                title: "= " + root.calcResult,
                subtitle: raw,
                icon: "󰪚"
            };
        return null;
    }
    function reset() {
        calcTimer.stop();
        root.calcResult = "";
        root.calcExpr = "";
        root.calcError = "";
        root._pendingExpr = "";
    }
    function schedule() {
        calcTimer.restart();
    }

    onQueryChanged: schedule()

    Timer {
        id: calcTimer
        interval: 150
        repeat: false
        onTriggered: {
            const raw = String(root.query || "").replace(/\n/g, " ").replace(/^\s+/, "");
            const isExplicit = root.calcPrefix !== "" && raw.startsWith(root.calcPrefix);
            const expr = root.calcExprOf(root.query);
            const ok = root.isMathCandidate(expr, isExplicit);
            if (expr === "" || !ok) {
                root.calcResult = "";
                root.calcExpr = "";
                root.calcError = "";
                root._pendingExpr = "";
                return;
            }
            if (root.calcExpr === expr && (root.calcResult !== "" || root.calcError !== ""))
                return;
            if (calcProc.running) {
                calcTimer.restart();
                return;
            }
            root._pendingExpr = expr;
            calcProc.command = ["python3", "-c", "import math,sys,re\ne=sys.argv[1].replace('^','**')\ne=re.sub(r'(\\d+)!',r'factorial(\\1)',e)\nns={k:getattr(math,k) for k in dir(math) if not k.startswith('_')}\nns.update({'abs':abs,'round':round,'min':min,'max':max})\ntry:\n v=eval(e,{'__builtins__':{}},ns)\n print(v)\nexcept Exception as ex:\n print('ERR:'+str(ex))", expr];
            calcProc.running = true;
        }
    }

    Process {
        id: calcProc
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const expr = root._pendingExpr;
                // The query moved on while this ran; its output is already stale.
                if (root.calcExprOf(root.query) !== expr)
                    return;
                const t = String(text || "").trim();
                if (t.startsWith("ERR:"))
                    root.calcError = (t.slice(4).trim() || "Error").slice(0, 80);
                else if (t !== "")
                    root.calcResult = t.slice(0, 80);
                else
                    // Process died without a verdict; a terminal row beats "Calculating…".
                    root.calcError = "Error";
                root.calcExpr = expr;
            }
        }
    }
}
