#!/bin/bash
# Prints MusicBee's state as JSON lines for the bar widget:
#   {"running":true,"playing":false,"artist":"…","title":"…","cover":"/path.jpg"}
# MusicBee runs under Wine, so there is no MPRIS. Instead:
#   - running/title: the Hyprland window (class musicbee.exe)
#   - playing:       its PipeWire stream is corked while paused/stopped
#   - track/cover:   the audio file the MusicBee process has open
# If the cover is not cached yet, a first line goes out at once without it and
# a second line follows once it is extracted, so the title never waits on
# ffmpeg. Covers of the other songs in the same folder are then pre-extracted
# in the background, so later track changes show their cover immediately.
set -u

cache="${XDG_CACHE_HOME:-$HOME/.cache}/music-desktop-bar"
mkdir -p "$cache"

client=$(hyprctl clients -j 2>/dev/null | jq -c 'first(.[] | select(.class == "musicbee.exe")) // empty')
if [ -z "$client" ]; then
  echo '{"running":false}'
  exit 0
fi

pid=$(jq -r '.pid' <<<"$client")
wtitle=$(jq -r '.title' <<<"$client")

playing=$(pactl -f json list sink-inputs 2>/dev/null \
  | jq -r 'any(.[]; .properties["application.name"] == "MusicBee" and .corked == false)' 2>/dev/null)
[ "$playing" = "true" ] || playing=false

audio_re='\.(mp3|flac|m4a|ogg|opus|wav|ape|wma|aac|wv|alac|aiff)$'

key_for() { printf '%s' "$1" | md5sum | cut -c1-16; }

# Tags of an audio file, cached per path: prints the meta JSON file path.
meta_for() {
  local meta
  meta="$cache/$(key_for "$1").json"
  if [ ! -s "$meta" ]; then
    ffprobe -v error -show_entries format_tags=artist,title -of json -- "$1" 2>/dev/null \
      | jq -c '{artist: (.format.tags.artist // .format.tags.ARTIST // ""), title: (.format.tags.title // .format.tags.TITLE // "")}' \
      > "$meta" 2>/dev/null || echo '{}' > "$meta"
  fi
  printf '%s' "$meta"
}

# Extract a 512px cover for a file into the cache (embedded art, else a
# cover/folder image beside it). Leaves "<key>-512.jpg.none" when there is none.
extract_cover() {
  local file=$1 art=$2 dir name
  [ -e "$art" ] || [ -e "$art.none" ] && return 0
  if ffmpeg -nostdin -v error -y -i "$file" -an -map 0:v:0 -frames:v 1 \
      -vf "scale=512:512:force_original_aspect_ratio=increase,crop=512:512" "$art.$BASHPID.tmp.jpg" 2>/dev/null \
      && [ -s "$art.$BASHPID.tmp.jpg" ]; then
    mv -f "$art.$BASHPID.tmp.jpg" "$art"; return 0
  fi
  rm -f "$art.$BASHPID.tmp.jpg"
  dir=$(dirname -- "$file")
  for name in cover.jpg cover.png folder.jpg folder.png Cover.jpg Folder.jpg front.jpg; do
    if [ -f "$dir/$name" ] && ffmpeg -nostdin -v error -y -i "$dir/$name" \
        -vf "scale=512:512:force_original_aspect_ratio=increase,crop=512:512" "$art.$BASHPID.tmp.jpg" 2>/dev/null \
        && [ -s "$art.$BASHPID.tmp.jpg" ]; then
      mv -f "$art.$BASHPID.tmp.jpg" "$art"; return 0
    fi
  done
  rm -f "$art.$BASHPID.tmp.jpg"
  touch "$art.none"
}

# Audio files MusicBee has open (kept open while playing or paused). One find
# instead of a readlink per descriptor: Wine holds a few hundred open.
mapfile -t files < <(find /proc/"$pid"/fd -maxdepth 1 -type l -printf '%l\n' 2>/dev/null \
  | grep -i -E "$audio_re" | sort -u)

# With gapless playback the next song can be open too: prefer the file whose
# title tag appears in the window title.
file=""
for f in "${files[@]}"; do
  [ -f "$f" ] || continue
  [ -z "$file" ] && file=$f
  [ ${#files[@]} -gt 1 ] || break
  t=$(jq -r '.title // ""' "$(meta_for "$f")" 2>/dev/null)
  if [ -n "$t" ] && [[ "$wtitle" == *"$t"* ]]; then file=$f; break; fi
done

artist=""; title=""; art=""
if [ -n "$file" ]; then
  meta=$(meta_for "$file")
  artist=$(jq -r '.artist // ""' "$meta" 2>/dev/null)
  title=$(jq -r '.title // ""' "$meta" 2>/dev/null)
  art="$cache/$(key_for "$file")-512.jpg"
fi

# Fall back to the window title: "Artist - Title - MusicBee".
if [ -z "$title" ]; then
  t=${wtitle% - MusicBee}
  if [ "$t" != "$wtitle" ] && [ -n "$t" ]; then
    case "$t" in
      *" - "*) artist=${t%% - *}; title=${t#* - } ;;
      *) title=$t ;;
    esac
  fi
fi

emit() {
  jq -cn --argjson playing "$playing" --arg artist "$artist" --arg title "$title" --arg cover "$1" \
    '{running: true, playing: $playing, artist: $artist[0:200], title: $title[0:200], cover: $cover}'
}

if [ -n "$art" ] && [ -s "$art" ]; then
  emit "$art"
elif [ -n "$art" ] && [ ! -e "$art.none" ]; then
  emit ""                       # title now, cover in a moment
  extract_cover "$file" "$art"
  [ -s "$art" ] && emit "$art"
else
  emit ""
fi

# Pre-extract the rest of this folder once, quietly, in the background.
if [ -n "$file" ]; then
  dir=$(dirname -- "$file")
  stamp="$cache/dir-$(key_for "$dir").done"
  # A run cut short (shell restart) leaves its lock behind; retry after 10 min.
  find "$cache" -maxdepth 1 -name "${stamp##*/}.lock" -mmin +10 -exec rmdir {} + 2>/dev/null
  if [ ! -e "$stamp" ] && mkdir "$stamp.lock" 2>/dev/null; then
    (
      renice -n 19 -p "$BASHPID" >/dev/null 2>&1
      ionice -c 3 -p "$BASHPID" >/dev/null 2>&1
      find "$dir" -maxdepth 1 -type f -regextype posix-extended -iregex ".*$audio_re" -print0 2>/dev/null \
        | while IFS= read -r -d '' f; do
            extract_cover "$f" "$cache/$(key_for "$f")-512.jpg"
            meta_for "$f" >/dev/null
          done
      touch "$stamp"; rmdir "$stamp.lock"
    ) </dev/null >/dev/null 2>&1 &
    disown
  fi
fi
exit 0
