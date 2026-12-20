#!/bin/bash
# Long-running feed for the bar widget: prints a status.sh JSON line whenever
# MusicBee's state may have changed, instead of the widget polling.
#   - Hyprland socket2: MusicBee's window title changes (new song), open/close
#   - pactl subscribe:  audio stream changes (play/pause/stop)
#   - a 5s heartbeat as a safety net
# Exits by itself when the shell that started it goes away.
set -u
here=$(dirname -- "$(readlink -f -- "$0")")

# Run in our own process group so the cleanup below (kill 0) can never reach
# the shell that launched us.
if [ "$(ps -o pgid= -p $$ | tr -d ' ')" != "$$" ]; then
  exec setsid -- bash "$here/watch.sh" "$PPID"
fi
parent=${1:-$PPID}
trap 'trap - TERM; kill 0 2>/dev/null' EXIT INT TERM

sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr/${HYPRLAND_INSTANCE_SIGNATURE:-}/.socket2.sock"

{
  echo start
  if [ -S "$sock" ]; then
    socat -U - "UNIX-CONNECT:$sock" 2>/dev/null \
      | grep --line-buffered -E '^(windowtitlev2>>.*MusicBee$|openwindow>>[^,]*,[^,]*,musicbee\.exe,|closewindow>>)' &
  fi
  pactl subscribe 2>/dev/null | grep --line-buffered "sink-input" &
  # Heartbeat every 5s; every second check that both the shell and this
  # script's main process ($$, which a plugin reload may SIGKILL so its trap
  # never runs) are still alive, and take the whole group down if not.
  n=0
  while kill -0 "$parent" 2>/dev/null && kill -0 $$ 2>/dev/null; do
    [ $((n++ % 5)) -eq 0 ] && echo tick
    sleep 1
  done
  kill 0
} | while IFS= read -r _; do
  # Coalesce bursts of events (a track change fires several) into one update.
  while IFS= read -r -t 0.12 _; do :; done
  bash "$here/status.sh"
done &

# Wait in the background-able way so TERM from the shell is handled at once
# (bash postpones traps while a foreground pipeline runs).
wait
