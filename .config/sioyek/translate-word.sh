#!/usr/bin/env bash
# Usage: translate-word.sh <word> <begin "page x y"> <end "page x y"> <sioyek-path>
# Translates the selected text with the quickshell translate module, then
# highlights the selection and stores the translation as its comment. The
# translator window stays in the background (unfocused) throughout.
set -u

text=${1-}
begin=${2-}
end=${3-}
sioyek=${4:-sioyek}
result_script=/home/muhammad/.config/quickshell/modules/translate/translate-result.sh

# Single-quote a value for sioyek's command(data) syntax.
quote() {
	local s=$1
	s=${s//\\/\\\\}
	s=${s//\'/\\\'}
	printf "'%s'" "$s"
}

ipc() {
	"$sioyek" --execute-command "$1" --execute-command-data "$2" \
		--wait-for-response 2>/dev/null
}

notify() {
	notify-send -a Translate "$@" >/dev/null 2>&1 || true
}

# Updates the "Translating…" notification in place when the daemon supports it.
notify_replacing() {
	if [ -n "${notify_id-}" ]; then
		notify -r "$notify_id" "$@"
	else
		notify "$@"
	fi
}

shorten() {
	local s=$1 max=${2:-90}
	if [ "${#s}" -gt "$max" ]; then
		s=${s:0:$((max - 1))}…
	fi
	printf '%s' "$s"
}

if [ -z "$text" ]; then
	notify "No text selected" "Select a word or passage first."
	exit 0
fi

sl=en
tl=ar
if printf '%s' "$text" | grep -qP '[\x{0600}-\x{06FF}]'; then
	sl=ar
	tl=en
fi

notify_id=$(notify-send -a Translate -t 3000 -p "Translating…" "$(shorten "$text")" 2>/dev/null || true)

# Background mode fills the translate page without moving or focusing it.
result=$(TRANSLATE_BACKGROUND=1 bash "$result_script" "$text" "$sl" "$tl")
if [ -z "$result" ]; then
	notify_replacing -u critical "Translation failed" "Could not translate the selected text."
	exit 1
fi

result=$(printf '%s' "$result" | tr '\n' ' ')

# Only after the translation is ready: re-select the span by coordinates, add
# the highlight, and attach the translation as its comment.
coords="#${begin// /,} ${end// /,}"
ipc keyboard_select "$(quote "$coords")" >/dev/null
ipc add_highlight "$(quote t)" >/dev/null
ipc add_annot_to_selected_highlight "$(quote "$result")" >/dev/null

notify_replacing -t 5000 "Translation complete" "$(shorten "$result")"
