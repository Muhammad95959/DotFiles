#!/usr/bin/env bash
# Usage: translate-result.sh <text> <source-lang> <target-lang>
# Prints the translation of <text>. Fills the translate app window the same way
# translate-cdp.sh does, then reads the result the page itself shows; the plain
# HTTP endpoint is only a fallback, since the page can display a different
# (newer) translation than that endpoint returns.
set -u

port=9999
text=${1-}
sl=${2-}
tl=${3-}
dir=$(dirname "$(readlink -f "$0")")

readonly origin="https://translate.google.com.eg"

bash "$dir/translate-cdp.sh" "$text" "$sl" "$tl" >/dev/null 2>&1

wsUrl() {
	curl -sf --max-time 1 "http://127.0.0.1:$port/json/list" |
		jq -r --arg o "$origin/" '[.[] | select(.type == "page") | select(.url | startswith($o))][0].webSocketDebuggerUrl // empty'
}

send() { # send <ws-url> <json-message>
	printf '%s' "$2" | websocat -n -1 -B 8000 "$1" 2>/dev/null
}

# A window parked in the minimized workspace is throttled: its timers stall and
# the translate request never renders. Making the page look focused and active
# unthrottles it without touching the real window.
activate() {
	local ws=$1
	send "$ws" '{"id":1,"method":"Emulation.setFocusEmulationEnabled","params":{"enabled":true}}' >/dev/null
	send "$ws" '{"id":2,"method":"Emulation.setIdleOverride","params":{"isUserActive":true,"isScreenUnlocked":true}}' >/dev/null
	send "$ws" '{"id":3,"method":"Page.setWebLifecycleState","params":{"state":"active"}}' >/dev/null
}

# The window may still be starting up when translate-cdp.sh launched it.
ws=""
for _ in $(seq 1 40); do
	ws=$(wsUrl)
	[ -n "$ws" ] && break
	sleep 0.25
done

result=""
if [ -n "$ws" ] && command -v websocat >/dev/null 2>&1; then
	activate "$ws"

	eval_js() { # eval_js <js-expression>
		send "$ws" "$(jq -cn --arg e "$1" \
			'{id: 1, method: "Runtime.evaluate", params: {expression: $e, returnByValue: true}}')" |
			jq -r '.result.result.value // empty' 2>/dev/null
	}

	# What the page shows: the first translation node, which is the headline
	# result in both the plain and the dictionary layout.
	state=$(cat <<'EOF'
JSON.stringify({
	src: (document.querySelector("textarea") || {}).value || "",
	out: ((document.querySelector('[jsname="W297wb"]') || {}).textContent || ""),
	count: document.querySelectorAll('[jsname="W297wb"]').length
})
EOF
)

	cfg=$(jq -cn --arg t "$text" '{text: $t}')
	clear_js=$(cat <<'EOF'
(c) => {
	const box = document.querySelector("textarea");
	if (!box) return "bail";
	const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value").set;
	setValue.call(box, "");
	box.dispatchEvent(new Event("input", {bubbles: true}));
	return "cleared";
}
EOF
)
	fill_js=$(cat <<'EOF'
(c) => {
	const box = document.querySelector("textarea");
	if (!box) return "bail";
	const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value").set;
	setValue.call(box, c.text);
	box.dispatchEvent(new Event("input", {bubbles: true}));
	return "filled";
}
EOF
)

	# Empty the box first so a result left over from the previous word cannot be
	# mistaken for this one.
	if [ "$(eval_js "($clear_js)($cfg)")" = cleared ]; then
		for _ in $(seq 1 20); do
			[ "$(eval_js "$state" | jq -r '.count // 0' 2>/dev/null)" = 0 ] && break
			sleep 0.1
		done
	fi

	eval_js "($fill_js)($cfg)" >/dev/null

	want=${text#"${text%%[![:space:]]*}"}
	want=${want%"${want##*[![:space:]]}"}
	seen=0
	for i in $(seq 1 60); do
		# A hidden window is re-throttled while it waits for the translation, so
		# nudge it again every second.
		[ $((i % 5)) -eq 0 ] && activate "$ws"
		s=$(eval_js "$state")
		if [ -n "$s" ]; then
			src=$(printf '%s' "$s" | jq -r '.src // ""' 2>/dev/null)
			src=${src#"${src%%[![:space:]]*}"}
			src=${src%"${src##*[![:space:]]}"}
			candidate=$(printf '%s' "$s" | jq -r '.out // ""' 2>/dev/null)
			if [ -n "$candidate" ] && [ "$src" = "$want" ]; then
				# Wait for the page to stop swapping it, then take it.
				if [ "$candidate" = "$result" ]; then
					seen=$((seen + 1))
				else
					seen=0
				fi
				result=$candidate
				[ "$seen" -ge 2 ] && break
			fi
		fi
		sleep 0.2
	done
fi

if [ -z "$result" ]; then
	q=$(jq -rn --arg t "$text" '$t|@uri')
	result=$(curl -sf --max-time 10 "https://translate.googleapis.com/translate_a/single?client=gtx&sl=$sl&tl=$tl&dt=t&q=$q" |
		jq -r '[.[0][] | .[0]] | join("")' 2>/dev/null)
fi

[ -n "$result" ] && printf '%s\n' "$result"
