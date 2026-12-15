#!/usr/bin/env bash
# Fills the translate app window over the DevTools protocol instead of opening
# a new one: the source box is cleared, the language pair flipped in place when
# it is the wrong way round, and the text typed in.
#
# Usage: translate-cdp.sh <text> <source-lang> <target-lang>
# Set TRANSLATE_BACKGROUND=1 to fill the window without moving or focusing it;
# a newly launched window is parked in the minimized workspace instead.
# Set TRANSLATE_PREPARE_ONLY=1 to only open/activate the window and fix the
# language pair, leaving the source box untouched.
# The window is launched when no translate page is open, or when the port is
# dead because the browser is not running.
set -u

port=9999
text=${1-}
sl=${2-}
tl=${3-}
background=${TRANSLATE_BACKGROUND:-0}
prepare_only=${TRANSLATE_PREPARE_ONLY:-0}

readonly origin="https://translate.google.com.eg/"
readonly base="${origin}?hl=ar&tab=rT1&op=translate&sl=$sl&tl=$tl"
readonly target="$base&text=$(jq -rn --arg t "$text" '$t|@uri')"
launch_url=$target
[ "$prepare_only" = 1 ] && launch_url=$base

# Chromium derives an app window's class from the url, so this only matches the
# translate app window -- not the browser's own window.
readonly appClass="brave-translate"

# "<address>\t<workspace>" of the translate window, empty when it is not open.
translateWindow() {
	hyprctl -j clients 2>/dev/null |
		jq -r --arg c "$appClass" '[.[] | select(.class | startswith($c))][0]
			| select(. != null) | "\(.address)\t\(.workspace.name)"'
}

# Brings the window over to the active workspace and focuses it. A plain focus
# would stay on the window's own workspace, and hyprminimizer parks it on a
# special one, which only a following move gets it out of.
bringToFront() {
	local win= tries=1
	[ "${1-}" = "--wait" ] && tries=40
	while [ -z "$win" ] && [ "$tries" -gt 0 ]; do
		win=$(translateWindow)
		tries=$((tries - 1))
		[ -n "$win" ] && break
		sleep 0.05
	done
	[ -n "$win" ] || return 0

	local addr wsname
	IFS=$'\t' read -r addr wsname <<<"$win"
	local sel="window = \"address:$addr\""
	hyprctl dispatch "hl.dsp.window.move({ workspace = hl.get_active_workspace(), $sel, follow = true })" >/dev/null 2>&1
	hyprctl dispatch "hl.dsp.window.alter_zorder({ $sel, mode = \"top\" })" >/dev/null 2>&1
	hyprctl dispatch "hl.dsp.focus({ $sel })" >/dev/null 2>&1
	# Rewriting hyprminimizer's tray list spawns node, so only do it for a window
	# that actually came out of the special workspace.
	case $wsname in
	special:*) command -v hyprminimizer >/dev/null && hyprminimizer cleanup >/dev/null 2>&1 & ;;
	esac
}

# Park the window in the minimized workspace without following it or focusing it.
parkInMinimized() {
	local win= tries=40
	while [ -z "$win" ] && [ "$tries" -gt 0 ]; do
		win=$(translateWindow)
		tries=$((tries - 1))
		[ -n "$win" ] && break
		sleep 0.05
	done
	[ -n "$win" ] || return 0

	local addr wsname
	IFS=$'\t' read -r addr wsname <<<"$win"
	case $wsname in
	special:minimized) ;;
	*) hyprctl dispatch "hl.dsp.window.move({ workspace = \"special:minimized\", window = \"address:$addr\", follow = false })" >/dev/null 2>&1 ;;
	esac
	# Reconcile hyprminimizer's state and tray icon, including for a window the
	# window rule already parked. Detached, because it spawns node.
	command -v hyprminimizer >/dev/null && hyprminimizer cleanup >/dev/null 2>&1 &
}

launch() {
	# The profile may be owned by a process without the debugging port (a fresh
	# login after the browser was reopened by hand); asking for it again is
	# ignored when it is, and fixes it when it is not.
	setsid brave-origin --app="$launch_url" --test-type --password-store=basic \
		--remote-debugging-port="$port" >/dev/null 2>&1 &
	if [ "$background" = 1 ]; then
		parkInMinimized
	else
		bringToFront --wait
	fi
}

wsUrl() {
	curl -sf --max-time 1 "http://127.0.0.1:$port/json/list" |
		jq -r --arg o "$origin" '[.[] | select(.type == "page") | select(.url | startswith($o))][0].webSocketDebuggerUrl // empty'
}

send() { # send <ws-url> <json-message>
	printf '%s' "$2" | websocat -n -1 -B 8000 "$1" 2>/dev/null
}

# A window parked in the minimized workspace is throttled, so the page never
# renders the translation. Pretending the page is focused and active unthrottles
# it without touching the real window.
activate() {
	send "$1" '{"id": 1, "method": "Emulation.setFocusEmulationEnabled", "params": {"enabled": true}}' >/dev/null
	send "$1" '{"id": 2, "method": "Emulation.setIdleOverride", "params": {"isUserActive": true, "isScreenUnlocked": true}}' >/dev/null
	send "$1" '{"id": 3, "method": "Page.setWebLifecycleState", "params": {"state": "active"}}' >/dev/null
}

ws=$(wsUrl)
if [ -z "$ws" ] || ! command -v websocat >/dev/null 2>&1; then
	launch
	exit 0
fi

activate "$ws"

cfg=$(jq -cn --arg t "$text" --arg tl "$tl" --argjson fill "$([ "$prepare_only" = 1 ] && echo false || echo true)" \
	'{text: $t, tl: $tl, fill: $fill}')

# One round trip: swap the languages when the page points the other way, then
# overwrite the source box. Google re-translates on the input event.
# Setting `value` directly would not reach the framework, hence the native
# setter plus the event.
js=$(cat <<'EOF'
(async (c) => {
	const field = () => document.querySelector("textarea");
	const fill = (el) => {
		const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value").set;
		el.focus();
		setValue.call(el, "");
		el.dispatchEvent(new Event("input", { bubbles: true }));
		setValue.call(el, c.text);
		el.dispatchEvent(new Event("input", { bubbles: true }));
	};
	let box = field();
	if (!box)
		return "bail";
	const pair = () => new URLSearchParams(location.search).get("tl");
	if (pair() !== c.tl) {
		// The shortcut label is locale independent, unlike the rest of the ui.
		const swap = [...document.querySelectorAll("button[aria-label]")]
			.find(b => (b.getAttribute("aria-label") || "").includes("Ctrl+Shift+S"));
		if (!swap)
			return "bail";
		swap.click();
		await new Promise(r => setTimeout(r, 500));
		// A target that is neither the wanted one nor its swap partner (the page
		// was switched by hand) needs a reload to get the right pair.
		box = field();
		if (!box || pair() !== c.tl)
			return "bail";
	}
	if (!c.fill)
		return "ready";
	fill(box);
	return "filled";
})
EOF
)

out=$(send "$ws" "$(jq -cn --arg e "$js($cfg)" \
	'{id: 1, method: "Runtime.evaluate", params: {expression: $e, returnByValue: true, awaitPromise: true, userGesture: true}}')")

case $out in
*'"value":"filled"'*|*'"value":"ready"'*)
	[ "$background" = 1 ] || bringToFront
	exit 0
	;;
esac

# Not usable: a page mid-load, a pair the swap cannot reach, or a changed UI.
# Reloading always lands on the right state; prepare-only omits the text.
send "$ws" "$(jq -cn --arg u "$launch_url" '{id: 1, method: "Page.navigate", params: {url: $u}}')" >/dev/null
[ "$background" = 1 ] || bringToFront
