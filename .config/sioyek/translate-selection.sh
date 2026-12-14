#!/usr/bin/env bash
# Usage: translate-selection.sh <text>
# Fills the translate window with the selected text and brings it to front.
set -u

text=${1-}
[ -n "$text" ] || exit 0

sl=en
tl=ar
if printf '%s' "$text" | grep -qP '[\x{0600}-\x{06FF}]'; then
	sl=ar
	tl=en
fi

script=/home/muhammad/.config/quickshell/modules/translate/translate-cdp.sh
exec bash "$script" "$text" "$sl" "$tl"
