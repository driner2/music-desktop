#!/bin/bash
# Sends a transport command to the running MusicBee (Wine) instance.
# Usage: ctl.sh PlayPause|Stop|Next|Previous|Focus [window class, default musicbee.exe]
set -u

case "${1:-}" in
  PlayPause|Stop|Next|Previous) ;;  # MusicBee ignores /Play and /Pause
  Focus)
    # Hyprland's Lua dispatch focuses by address: find the app's window by its class.
    want=$(tr '[:upper:]' '[:lower:]' <<<"${2:-musicbee.exe}")
    addr=$(hyprctl clients -j | jq -r --arg c "$want" 'first(.[] | select((.class | ascii_downcase) == $c) | .address) // empty')
    [ -n "$addr" ] && exec hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null
    exit 1 ;;
  *) echo "usage: $0 PlayPause|Stop|Next|Previous|Focus" >&2; exit 2 ;;
esac

export WINEPREFIX="$HOME/.local/share/wineprefixes/musicbee"
export WINEDEBUG=-all
exec timeout 20 wine "$WINEPREFIX/drive_c/Program Files (x86)/MusicBee/MusicBee.exe" "/$1"
