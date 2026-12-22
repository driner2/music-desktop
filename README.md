# Music Desktop

## Install

**Windows:** download [music-desktop-windows.zip](https://github.com/driner2/music-desktop/releases/latest/download/music-desktop-windows.zip),
unzip it anywhere and run `Music Desktop.exe`. If Windows warns about an
unknown app, click *More info → Run anyway*.

**With MusicBee, also add its plugin:** download
[musicbee-remote-plugin.zip](https://github.com/driner2/music-desktop/releases/latest/download/musicbee-remote-plugin.zip),
don't unzip it, and pick it in MusicBee under *Edit → Preferences → Plugins →
Add Plugin*, then restart MusicBee. Without it the app still follows MusicBee,
but has no song list, covers of the next songs or volume.

**macOS:** download [music-desktop-macos.zip](https://github.com/driner2/music-desktop/releases/latest/download/music-desktop-macos.zip),
unzip it, move *Music Desktop* to Applications, and the first time
right-click it → *Open*.

**Linux:** download [music-desktop-linux.tar.gz](https://github.com/driner2/music-desktop/releases/latest/download/music-desktop-linux.tar.gz),
unpack it and run `Music Desktop/Music Desktop`.

**Omarchy:** use the shell plugin instead, which sits on the desktop layer:

```sh
git clone https://github.com/driner2/music-desktop && cd music-desktop && ./install.sh
```

The app lives in the tray (menu bar on macOS); click its icon for the player
and the settings. The widgets show while music plays. If something goes wrong,
its log is `log.txt` in `%APPDATA%\music-desktop\Music Desktop` (macOS:
`~/Library/Application Support/music-desktop/Music Desktop`). More in [the standalone app](#windows-macos-and-linux-the-standalone-app).

Desktop widgets for [MusicBee](https://getmusicbee.com) running under Wine on
[Omarchy](https://omarchy.org), and for any other player that speaks MPRIS
(Spotify, VLC, mpv, Strawberry, ...; not browsers, whose videos aren't music): MusicBee comes first,
another player takes over while it plays and MusicBee does not. The song list
round the record shows the player's queue when it shares one (MPRIS
TrackList: VLC, for one), else the songs it has played (kept across restarts); clicking one plays it.
It's a mode that you switch on and off. While
it's on, two widgets sit on the desktop, under your windows, and an optional
music frame glows round the screen:

![The two widgets on an Omarchy desktop](docs/screenshot.png)

- **In the centre:** the playing album cover as a circle, ringed by 240 rays.
  They react to the music (via [cava](https://github.com/karlstav/cava)) and
  turn slowly while a song plays. Right-click it for the song's lyrics on the
  cover's colour, synced like a karaoke: the sung line fills with colour letter
  by letter in the middle, the rest fades out towards the edges.
- **Round the screen (optional):** a soft fog of colour along the screen edges.
  It swells with the bass and rolls in waves to the beat, strong at the edge
  and fading to clear inwards. It sits above the windows but lets every click
  through. Click the centre cover to turn it on or off.
- **Bottom left:** the cover spinning like a record. A quarter of it hangs off
  the screen edge. Rays lead from it to the 3 previous and 3 next songs, each
  with its cover, title and artist.

The rays, rings, glow and fog take their colour from the playing album's cover, and
each song in the list uses its own cover's colour. The colour fades when the
song changes.

### Effects

Around the centre cover: **rays**, **turning rays**, a **halo** and a
**breathing cover** that pulse with the bass, **bass rings** that spread out on
each beat, **sparks** that fly off the cover, and a big **colour aura** behind
it all; plus the **screen frame**. They react to the music relative to the
song's own loudest moments, so quiet and loud tracks move them alike.

Each one turns on or off in the bar widget's popup (the gear → Effects). The
small dot on an effect's chip picks its colour: the cover's (default) or one of
9 fixed colours. The choice is kept in
`~/.local/state/music-desktop/effects.json`
(`{"sparks": false, "color_rays": "#4d8dff"}`) and the widgets follow it live.

## Using it

| What | How |
| --- | --- |
| Turn the mode on/off | <kbd>Super</kbd>+<kbd>Alt</kbd>+<kbd>M</kbd>, MusicBee's **View → Desktop Mode**, or `omarchy-shell music-desktop toggle` |
| Play / pause | Click the record |
| Move through the song | Scroll on the record (5 s a notch), or grab it and turn it (one turn = 30 s) |
| Change MusicBee's volume | Scroll on the centre cover (2 % a notch); a ring and the percentage show while it changes |
| Lyrics instead of the centre cover | Right-click the centre cover (again for the cover); scroll to look through them, they follow the song again after 4 s |
| Music frame round the screen on/off | Click the centre cover, or `omarchy-shell music-desktop frame on\|off\|toggle` |
| Hide the widgets while a workspace has windows | On by default (the music player's own window does not count); `omarchy-shell music-desktop hideOnWindows on\|off\|toggle` |
| Look through the queue | Scroll over the song list; it slides back to the playing song when the pointer leaves it |
| Jump to an artist | Point at the song list and type a letter: it scrolls to the first song by an artist starting with it (<kbd>R</kbd> → R.E.M.); the same letter again goes on to the next one. <kbd>Esc</kbd> goes back to the playing song |
| Play a song from the list | Click it |

The widgets hide while no player is open. While the mode is off, nothing runs.

Lyrics: MusicBee's own lyrics when they are timed (LRC), else timed lyrics from
[LRCLIB](https://lrclib.net) (free, no key; only the artist, title and length
are sent, and each song is looked up once, cached in
`~/.cache/music-desktop/lyrics`), else MusicBee's plain lyrics,
which then move at the song's pace. The line being sung lights up word by word,
timed to what you hear (Bluetooth headphones' delay included).

The song list re-reads MusicBee's queue every 20 seconds, so songs added to
it show up even when MusicBee doesn't announce them. A cover is read again
when the song's file is newer than the cached copy, so new artwork shows
after you edit the tags.

## Bar widget

A small icon on the bar for whatever is playing: MusicBee's bee, or the other
player's own icon (Spotify, VLC, ...) while that one plays and MusicBee doesn't.
It follows players the same way as the desktop widgets, browsers excepted.

| Do this | What happens |
|---|---|
| Click | A popup with the cover, the song, a progress bar you can click, and the controls |
| Right-click | Play / pause |
| Middle-click | Next song |
| Scroll | Previous / next song |

The gear in the popup swaps the player for its settings: the desktop widgets
on and off, and the **language**. *Auto* follows Omarchy's (Setup → Region →
Language), or pick one from the list: English, Русский, Español, Català,
Français, Deutsch, Italiano, Português, Polski, Українська, Nederlands, Türkçe,
日本語, 简体中文 or 한국어. The choice is kept in
`~/.local/state/music-desktop-bar/language`. To add a language, copy
`bar-plugin/i18n/en.json` to `<code>.json`, translate the values, and add the
code to `languages` in `Panel.qml`. The desktop widgets show no words of their
own, so they need no translation; lyrics come in the song's language.

## Requirements

- Omarchy, with its Quickshell-based shell.
- MusicBee under Wine, with the MusicBee Remote plugin
  ([download](https://github.com/driner2/music-desktop/releases/latest/download/musicbee-remote-plugin.zip)) listening on its default port, 3000. Unzip it into
  MusicBee's `Plugins` folder.
- `python3`, `ffmpeg`, `cava`, `jq` and `socat` (the bar widget): `omarchy pkg add ffmpeg cava jq socat`
- `qt6-5compat` for the music frame's fade (installed with Omarchy).

## Installing the Omarchy plugin

```sh
git clone https://github.com/driner2/music-desktop
cd music-desktop
./install.sh            # --no-keybind skips Super+Alt+M, --no-bar the bar widget
```

The installer does five things:

1. It copies the shell plugin to `~/.config/omarchy/plugins/music-desktop`.
2. It turns the plugin on in `~/.config/omarchy/shell.json`, backing the file up first.
3. It copies the bar widget to `~/.config/omarchy/plugins/music-desktop-bar` and puts it on the bar.
4. It binds <kbd>Super</kbd>+<kbd>Alt</kbd>+<kbd>M</kbd>.
5. It puts the MusicBee menu plugin into MusicBee's `Plugins` folder.

Restart MusicBee to get **View → Desktop Mode**. If it doesn't show up, enable
the plugin under Preferences → Plugins.

The installer looks for MusicBee in `~/.local/share/wineprefixes/musicbee`,
then in `~/.wine`. For any other Wine prefix, set it first:
`MUSICBEE_PREFIX=/path/to/prefix ./install.sh`. The shell plugin reads the same
variable.

To remove everything, run `./uninstall.sh`.

## Windows, macOS and Linux: the standalone app

`app/` holds the same widgets as a standalone app (Qt, through PySide6) for
any desktop: the centre cover with its rays and effects, the record with the
song list, the karaoke lyrics, and the music frame. It shares its views and
`bridge.py` with the shell plugin, so a change to either shows up in both.
It lives in the tray (the menu bar on macOS): click the icon for a popup like
the bar widget's, with the playing song and its controls. Its gear opens the
settings: the widgets on and off, every effect with its colour, and the
language (the same 15).

| System | Player it follows | The rays hear the music through |
| --- | --- | --- |
| Windows | MusicBee with the MusicBee Remote plugin; else any player in the system's media controls (Spotify, foobar2000, Media Player, ...; not browsers) | the output's loopback, built in |
| macOS | Music or Spotify (macOS asks once whether the app may control them) | [BlackHole](https://existential.audio/blackhole/) (free) in a Multi-Output Device; without it the rays rest |
| Linux | MusicBee under Wine, and MPRIS players, as the plugin does | PulseAudio/PipeWire's monitor |

Builds for all three come from GitHub Actions (`.github/workflows/app.yml`):
run it by hand, or push a `v*` tag to put them on a release. To run it from
the repo instead:

```sh
python3 -m venv app/.venv
app/.venv/bin/pip install -r app/requirements.txt
app/.venv/bin/python app/main.py
```

What's different from the Omarchy plugin:

- The widgets sit under the other windows (on macOS, just above the desktop
  icons) rather than on the desktop layer. **Win+D** (show desktop) hides
  them on Windows. Under Wayland outside Omarchy they are ordinary windows:
  there, use X11, or the shell plugin on Omarchy.
- No hiding while a workspace has windows (the widgets are under them
  anyway), and no bar widget.
- Players found through the Windows media controls can't change their volume
  or play a song picked in the list: the media controls offer neither.

## How it works

```
MusicBee (Wine) ── MusicBee Remote, TCP :3000 ──▶ bridge.py ──JSON lines──▶ Desktop.qml
PipeWire ─────────────────────────────────────▶ cava ──levels──────────────▶ CenterWindow.qml, FrameWindow.qml
MusicBee "View → Desktop Mode" ─▶ ~/.local/state/music-desktop/enabled ◀── Super+Alt+M
```

- **`shell-plugin/`** is an Omarchy shell *service* plugin. `DeskModel.qml` and
  the `*View.qml` widgets are plain Qt Quick, shared with the app; the
  `*Window.qml` files only put them on layer-shell windows.
  - `bridge.py` talks to MusicBee Remote, which provides the track, play
    state, position, cover and play queue.
  - It pulls the neighbouring songs' covers out of their files with ffmpeg,
    and picks each cover's main colour.
  - `Desktop.qml` runs the bridge and cava only while the mode is on.
  - `MiniWindow.qml` and `CenterWindow.qml` are the two layer-shell windows on
    the desktop layer. `FrameWindow.qml` is the music frame, on the overlay
    layer with an empty input region so clicks pass through.
- **`musicbee-plugin/`** is a small MusicBee plugin (C#, .NET 4) that adds the
  **View → Desktop Mode** item. It writes the same state file the shell
  watches, reaching the Linux home through Wine's `Z:` drive. A built
  `mb_DesktopMode.dll` is included. To rebuild it with the compiler inside your
  Wine prefix, run `musicbee-plugin/build.sh`. It downloads MusicBee's plugin
  API file (`MusicBeeInterface.cs`) the first time.

## Tweaking

- **Ray count, length and spin speed:** `rayCount`, `rayMax` and the `duration`
  of the rotation in `shell-plugin/CenterWindow.qml`.
- **Record size, seek steps and list geometry:** `discSize`, `msPerNotch`,
  `msPerTurn` and `fanRadius` at the top of `shell-plugin/MiniWindow.qml`.
- **How the rays react:** `shell-plugin/cava.conf`.
- **The music frame:** `maxLen` (how far it reaches), `bassSwell` (how much
  the bass swells it), the wave height (`amp`) in `contour()`, the blur and
  the fade (`fadeMask`) in `shell-plugin/FrameWindow.qml`.

Reinstall with `./install.sh` after changing the copy in the repo, or edit the
installed copy directly. The shell reloads it.

## License

MIT, see [LICENSE](LICENSE). MusicBee and MusicBee Remote belong to their
authors. `MusicBeeInterface.cs` is downloaded at build time and isn't part of
this repository.

`musicbee-remote-plugin.zip` on the releases page is the official, unmodified
[MusicBee Remote 1.5.0](https://github.com/musicbeeremote/mbrc-plugin/releases/tag/v1.5.0)
by its authors, under the GPL v3 (the licence is in the zip); its source code is
[here](https://github.com/musicbeeremote/mbrc-plugin/tree/v1.5.0).
