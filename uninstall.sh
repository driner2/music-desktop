#!/usr/bin/env bash
# Removes what install.sh added (the shell plugin, its shell.json entry, the
# bar widget and its place on the bar, the Super+Alt+M binding, the MusicBee
# menu plugin, the state and cache).
set -euo pipefail

ID=mikhail.musicbee-desktop
BAR_ID=mikhail.musicbee
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
SHELL_JSON="$CONFIG/omarchy/shell.json"
BINDINGS="$CONFIG/hypr/bindings.lua"

if [[ -f $SHELL_JSON ]] && command -v jq >/dev/null; then
  tmp=$(mktemp)
  cp "$SHELL_JSON" "$SHELL_JSON.bak.$(date +%s)"
  jq --arg id "$ID" --arg bar "$BAR_ID" '
    (if .plugins then .plugins |= map(select(.id != $id)) else . end)
    | (if .bar.layout then .bar.layout |= map_values(if type == "array" then map(select(.id? != $bar)) else . end) else . end)
  ' "$SHELL_JSON" > "$tmp" && mv "$tmp" "$SHELL_JSON"
fi
rm -rf "$CONFIG/omarchy/plugins/$ID" "$CONFIG/omarchy/plugins/$BAR_ID"

if [[ -f $BINDINGS ]]; then
  sed -i '/^-- Super+Alt+M turns the MusicBee desktop mode on\/off/d;/'"$ID"' toggle/d' "$BINDINGS"
fi

for p in "${MUSICBEE_PREFIX:-}" ~/.local/share/wineprefixes/musicbee ~/.wine; do
  [[ -n $p ]] || continue
  rm -f "$p/drive_c/Program Files (x86)/MusicBee/Plugins/mb_DesktopMode.dll" \
        "$p/drive_c/Program Files/MusicBee/Plugins/mb_DesktopMode.dll"
done

rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/$ID" "${XDG_CACHE_HOME:-$HOME/.cache}/$ID" \
       "${XDG_STATE_HOME:-$HOME/.local/state}/$BAR_ID" "${XDG_CACHE_HOME:-$HOME/.cache}/$BAR_ID"
echo "Removed. Restart MusicBee to drop its menu item."
