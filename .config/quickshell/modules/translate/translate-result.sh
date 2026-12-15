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

# Open/activate the page and fix the language pair without filling the box;
# this script does the single fill itself.
TRANSLATE_BACKGROUND=1 TRANSLATE_PREPARE_ONLY=1 \
	bash "$dir/translate-cdp.sh" "$text" "$sl" "$tl" >/dev/null 2>&1

wsUrl() {
	curl -sf --max-time 1 "http://127.0.0.1:$port/json/list" |
		jq -r --arg o "$origin/" '[.[] | select(.type == "page") | select(.url | startswith($o))][0].webSocketDebuggerUrl // empty'
}

# The window may still be starting up when translate-cdp.sh launched it.
ws=""
for _ in $(seq 1 40); do
	ws=$(wsUrl)
	[ -n "$ws" ] && break
	sleep 0.25
done

result=""
if [ -n "$ws" ] && command -v node >/dev/null 2>&1; then
	result=$(node "$dir/translate-result.mjs" "$ws" "$text" "$tl" 2>/dev/null)
fi

if [ -z "$result" ]; then
	q=$(jq -rn --arg t "$text" '$t|@uri')
	result=$(curl -sf --max-time 10 "https://translate.googleapis.com/translate_a/single?client=gtx&sl=$sl&tl=$tl&dt=t&q=$q" |
		jq -r '[.[0][] | .[0]] | join("")' 2>/dev/null)
fi

[ -n "$result" ] && printf '%s\n' "$result"
