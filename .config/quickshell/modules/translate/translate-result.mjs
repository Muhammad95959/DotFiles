// Usage: node translate-result.mjs <ws-url> <text> <target-lang>
// Fills the translate page once and prints the translation it shows.
const [wsUrl, text, tl] = process.argv.slice(2);
const ws = new WebSocket(wsUrl);
await new Promise((resolve, reject) => {
	ws.onopen = resolve;
	ws.onerror = reject;
});

let seq = 0;
const pending = new Map();
ws.onmessage = e => {
	const m = JSON.parse(e.data);
	const p = pending.get(m.id);
	if (!p) return;
	pending.delete(m.id);
	m.error ? p.reject(new Error(JSON.stringify(m.error))) : p.resolve(m.result);
};

const cdp = (method, params = {}) => new Promise((resolve, reject) => {
	const id = ++seq;
	pending.set(id, { resolve, reject });
	ws.send(JSON.stringify({ id, method, params }));
});

// The window is parked in the minimized workspace, so keep the page focused
// and active for the lifetime of this connection while it waits.
let activating = null;
const activate = () => {
	if (activating) return activating;
	activating = (async () => {
		await cdp("Emulation.setFocusEmulationEnabled", { enabled: true });
		await cdp("Emulation.setIdleOverride", { isUserActive: true, isScreenUnlocked: true });
		await cdp("Page.setWebLifecycleState", { state: "active" });
	})().finally(() => { activating = null; });
	return activating;
};
await activate();
const timer = setInterval(() => activate().catch(() => {}), 500);

const js = `(async (c) => {
	const sleep = ms => new Promise(r => setTimeout(r, ms));
	const deadline = Date.now() + 9000;
	const pair = () => new URLSearchParams(location.search).get("tl");
	let box;
	while (Date.now() < deadline) {
		box = document.querySelector("textarea");
		if (box && pair() === c.tl)
			break;
		await sleep(100);
	}
	if (!box || pair() !== c.tl)
		return "";

	const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value").set;
	const input = v => {
		box.focus();
		setValue.call(box, v);
		box.dispatchEvent(new Event("input", {bubbles: true}));
	};
	const out = () => {
		const node = document.querySelector('[jsname="W297wb"]');
		return node ? (node.textContent || "") : "";
	};

	// Drop any result left from the previous word before filling.
	if (out()) {
		input("");
		const clearBy = Math.min(deadline, Date.now() + 1500);
		while (Date.now() < clearBy && out())
			await sleep(50);
	}

	const want = c.text.trim();
	let candidate = "", since = 0, lastFill = 0;
	while (Date.now() < deadline) {
		// A freshly launched page can still be hydrating and reset the box.
		box = document.querySelector("textarea") || box;
		if ((box.value || "").trim() !== want) {
			if (Date.now() - lastFill >= 100) {
				input(c.text);
				lastFill = Date.now();
				candidate = "";
				since = 0;
			}
			await sleep(50);
			continue;
		}
		const now = out();
		if (now) {
			if (now === candidate) {
				if (Date.now() - since >= 150)
					return now;
			} else {
				candidate = now;
				since = Date.now();
			}
		} else {
			candidate = "";
			since = 0;
		}
		await sleep(50);
	}
	return "";
})`;

const r = await cdp("Runtime.evaluate", {
	expression: `${js}(${JSON.stringify({ text, tl })})`,
	returnByValue: true,
	awaitPromise: true,
	userGesture: true,
});
clearInterval(timer);
if (r.result?.value)
	console.log(r.result.value);
ws.close();
