#!/usr/bin/env python3
"""Bridge between the MusicBee desktop widgets and the MusicBee Remote plugin
(mbrc, protocol 4, 127.0.0.1:3000). Any other player that speaks MPRIS
(Spotify, VLC, mpv, ...; never browsers) is followed too, when MusicBee is closed
or not playing while it plays: the same fields; the song list is its queue
when it shares one (MPRIS TrackList), else the songs it has played.

stdout: one JSON line whenever something changes
  {"connected": true, "playing": true, "state": "Playing",
   "source": "musicbee",              "musicbee" (MusicBee Remote) or "other"
   "app": "spotify",                  the player's window class (app id)
   "title": "...", "artist": "...", "album": "...", "cover": "/path.jpg",
   "pos": 61234, "total": 245000, "shuffle": "off", "repeat": "None",
   "volume": 70,                      MusicBee's own volume 0..100 (-1 unknown)
   "lyrics": "...",                   the playing song's text ("" if none), timed
                                      [mm:ss.xx] lines (LRC) when available
   "accent": "#e0a040",           the cover's main colour (rays, rings)
   "palette": ["#..", ...],       4 vivid colours of the cover (screen frame)
   "prev": [{"position": 11, "title": "...", "artist": "...", "cover": "/p.jpg",
             "accent": "#..."}, ...],
   "next": [...],                     prev/next: nearest first, up to 3 each
   "rows": [{..., "before": true}, ...], "browsing": false}
                                      rows: the 6 songs the list shows, top
                                      to bottom (never the playing one), with
                                      HIDDEN more above and below: 12 in all
  {"connected": false}
stdin: one command per line
  playpause | next | previous | shuffle | repeat | play <position> | seek <ms>
  volume <0..100>  set MusicBee's volume
  find <letter>   scroll the song list to the first artist starting with the
                  letter (again: the next such artist)
  browse <n>      scroll the song list n songs (+ later, - earlier); it goes
                  back to the playing song by itself after BROWSE_IDLE s

Covers: the playing track's comes from the plugin; the neighbours' are
extracted from their files with ffmpeg (embedded art, else cover/folder image
beside the file) into ~/.cache/music-desktop, in a background thread.
Exits when the shell (its parent) goes away or closes stdin.

The standalone app (app/) runs it in a thread instead: Bridge(out=, inp=,
players=) takes the lines, the command socket and the other players' class.
"""
import base64, colorsys, hashlib, json, os, queue, select, socket, subprocess, sys, threading, time

HOST, PORT = "127.0.0.1", int(os.environ.get("MBRC_PORT", "3000"))
CLIENT_ID = "omarchy-desktop"
PREFIX = os.environ.get("MUSICBEE_PREFIX") or next(
    (p for p in map(os.path.expanduser, ("~/.local/share/wineprefixes/musicbee", "~/.wine"))
     if os.path.isdir(os.path.join(p, "dosdevices"))), os.path.expanduser("~/.wine"))
CACHE = os.environ.get("MUSIC_DESKTOP_CACHE") or os.path.join(
    os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "music-desktop")
FFMPEG = os.environ.get("MUSIC_DESKTOP_FFMPEG", "ffmpeg")
# no console window flashing up for each ffmpeg run in the Windows app
NOWIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
MAX_COVER_BYTES = 25_000_000
NEIGHBOURS = 3
PAGE = 200
ROWS = 6
HIDDEN = 3                        # hidden rows above and below, to slide in
BROWSE_IDLE = 60.0                # fallback; the widget asks to go back sooner
LIST_REFRESH = 20.0               # re-read the queue this often: MusicBee does not
                                  # always say when songs are added to it
COMMANDS = {"playpause": "playerplaypause", "next": "playernext", "previous": "playerprevious"}

parent = os.getppid()
os.makedirs(CACHE, exist_ok=True)


def clip(v, n=300):
    return str(v if v is not None else "")[:n]


def linux_path(win_path):
    """C:\\users\\me\\Music\\a.mp3 -> real path through the prefix's dosdevices
    (on Windows itself, the path as it is)."""
    if not isinstance(win_path, str) or len(win_path) < 3 or win_path[1:3] != ":\\":
        return ""
    if os.name == "nt":
        return win_path if os.path.isfile(win_path) else ""
    drive = os.path.join(PREFIX, "dosdevices", win_path[0].lower() + ":")
    path = os.path.realpath(os.path.join(drive, win_path[3:].replace("\\", "/")))
    return path if os.path.isfile(path) else ""


FALLBACK = "#f5c451"
ACCENTS_FILE = os.path.join(CACHE, "accents.json")
try:
    with open(ACCENTS_FILE) as fh:
        _accents = {k: v for k, v in json.load(fh).items()
                    if isinstance(k, str) and isinstance(v, str) and os.path.exists(k)}
except (OSError, ValueError, AttributeError):
    _accents = {}


def accent(path):
    """The cover's main vivid colour as #rrggbb, made bright enough to glow on
    a dark desktop. Grey covers give a soft white; no cover gives gold."""
    if not path:
        return FALLBACK
    if path in _accents:
        return _accents[path]
    try:
        raw = subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", path, "-frames:v", "1",
                              "-vf", "scale=40:40", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                             stdin=subprocess.DEVNULL, capture_output=True, timeout=10,
                             creationflags=NOWIN).stdout
    except (OSError, subprocess.TimeoutExpired):
        raw = b""
    if len(raw) < 300:
        return FALLBACK
    bins = [[0.0, 0.0, 0.0, 0.0] for _ in range(24)]   # weight, r, g, b per hue
    for i in range(0, len(raw) - 2, 3):
        r, g, b = raw[i] / 255, raw[i + 1] / 255, raw[i + 2] / 255
        h, s, v = colorsys.rgb_to_hsv(r, g, b)
        if s < 0.22 or v < 0.18:
            continue
        w = s * s * (0.4 + v)
        bn = bins[int(h * 24) % 24]
        bn[0] += w; bn[1] += r * w; bn[2] += g * w; bn[3] += b * w
    # a hue counts together with its neighbours, so a gradient isn't split up
    score = [bins[i - 1][0] * 0.5 + bins[i][0] + bins[(i + 1) % 24][0] * 0.5 for i in range(24)]
    best = max(range(24), key=lambda i: score[i])
    w = bins[best][0]
    if w < 0.6:                                      # almost no colour at all
        out = "#e9e6f0"
    else:
        h, s, v = colorsys.rgb_to_hsv(bins[best][1] / w, bins[best][2] / w, bins[best][3] / w)
        r, g, b = colorsys.hsv_to_rgb(h, min(0.9, max(0.5, s)), max(0.88, v))
        out = "#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255))
    if len(_accents) > 3000:
        _accents.clear()
    _accents[path] = out
    return out


_palettes = {}


def palette(path):
    """4 vivid colours of the cover as #rrggbb, its strongest hues first (a
    cover with fewer gets shades of them), for the screen frame."""
    if not path:
        return [FALLBACK, "#f08a3c", "#f5e08a", "#e0603c"]
    if path in _palettes:
        return _palettes[path]
    try:
        raw = subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", path, "-frames:v", "1",
                              "-vf", "scale=40:40", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                             stdin=subprocess.DEVNULL, capture_output=True, timeout=10,
                             creationflags=NOWIN).stdout
    except (OSError, subprocess.TimeoutExpired):
        raw = b""
    bins = [[0.0, 0.0, 0.0, 0.0] for _ in range(24)]
    for i in range(0, len(raw) - 2, 3):
        r, g, b = raw[i] / 255, raw[i + 1] / 255, raw[i + 2] / 255
        h, sat, v = colorsys.rgb_to_hsv(r, g, b)
        if sat < 0.18 or v < 0.15:
            continue
        w = sat * sat * (0.4 + v)
        bn = bins[int(h * 24) % 24]
        bn[0] += w; bn[1] += r * w; bn[2] += g * w; bn[3] += b * w
    score = [bins[i - 1][0] * 0.5 + bins[i][0] + bins[(i + 1) % 24][0] * 0.5 for i in range(24)]
    hues = []                                        # (h, s) of distinct peaks
    for i in sorted(range(24), key=lambda i: -score[i]):
        w = bins[i][0]
        if w < 0.3 or score[i] < score[max(range(24), key=lambda j: score[j])] * 0.08:
            break
        if any(min(abs(i - j), 24 - abs(i - j)) < 3 for j, _ in hues):
            continue
        h, sat, _ = colorsys.rgb_to_hsv(bins[i][1] / w, bins[i][2] / w, bins[i][3] / w)
        hues.append((i, (h, sat)))
        if len(hues) == 4:
            break
    if not hues:                                     # a grey cover: soft whites and its accent
        base = colorsys.rgb_to_hsv(*(int(accent(path)[k:k + 2], 16) / 255 for k in (1, 3, 5)))
        hues = [(0, (base[0], base[1]))]
    cols = [hs for _, hs in hues]
    n = len(cols)
    for k in range(4 - n):                           # shades: the hue turned a little
        h, sat = cols[k % n]
        cols.append(((h + (0.06, -0.06, 0.12)[k]) % 1.0, sat))
    out = []
    for h, sat in cols:
        r, g, b = colorsys.hsv_to_rgb(h, min(0.9, max(0.55, sat)), 0.95)
        out.append("#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255)))
    if len(_palettes) > 500:
        _palettes.clear()
    _palettes[path] = out
    return out


def save_accents():
    try:
        tmp = ACCENTS_FILE + ".tmp"
        with open(tmp, "w") as fh:
            json.dump(dict(_accents), fh)
        os.replace(tmp, ACCENTS_FILE)
    except OSError:
        pass


_lag = [0.0, 0]
def audio_lag():
    """How long (ms) sound takes from the player to the ears: Bluetooth
    headphones buffer ~0.25 s. Rechecked every 10 s."""
    if not sys.platform.startswith("linux"):
        return 0                       # shortcut: no lag guess off PipeWire, add one if lyrics run late
    if time.monotonic() - _lag[0] > 10:
        try:
            sink = subprocess.run(["pactl", "get-default-sink"], stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=2).stdout
        except (OSError, subprocess.TimeoutExpired):
            sink = ""
        # shortcut: fixed guesses, not measured; tune here if lyrics run early/late
        _lag[:] = [time.monotonic(), 100 if sink.startswith("bluez_") else 0]
    return _lag[1]


class Lyrics:
    """Timed (LRC) lyrics from LRCLIB (lrclib.net, free, no key), fetched in
    one worker thread and cached in CACHE/lyrics ("" = none found). Only the
    artist, title and length are sent."""

    URL = "https://lrclib.net/api/search?"

    def __init__(self, on_ready):
        self.on_ready = on_ready
        self.jobs = queue.Queue()
        self.known = {}                # key -> text ("" none), None while fetching
        self.dir = os.path.join(CACHE, "lyrics")
        os.makedirs(self.dir, exist_ok=True)
        threading.Thread(target=self.work, daemon=True).start()

    def get(self, artist, title, total_ms):
        """Cached timed lyrics, "" if none; queues a lookup the first time."""
        if not title:
            return ""
        key = hashlib.sha1(("%s\0%s" % (artist.lower(), title.lower())).encode()).hexdigest()[:20]
        if key not in self.known:
            path = os.path.join(self.dir, key + ".lrc")
            try:
                with open(path, encoding="utf-8") as fh:
                    self.known[key] = fh.read()
            except OSError:
                self.known[key] = None
                self.jobs.put((key, path, artist, title, total_ms / 1000))
        return self.known[key] or ""

    def work(self):
        import urllib.parse, urllib.request
        while True:
            key, path, artist, title, dur = self.jobs.get()
            q = urllib.parse.urlencode({"track_name": title, "artist_name": artist})
            req = urllib.request.Request(self.URL + q, headers={"User-Agent": "musicbee-desktop-widget"})
            try:
                with urllib.request.urlopen(req, timeout=10) as r:
                    found = json.loads(r.read(2_000_000))
            except (OSError, ValueError):
                self.known.pop(key, None)  # offline: try again on the next emit
                time.sleep(30)
                continue
            hits = [h for h in found if isinstance(h, dict) and isinstance(h.get("syncedLyrics"), str)
                    and h["syncedLyrics"].strip()] if isinstance(found, list) else []
            # same artist first, then the version closest in length
            hits.sort(key=lambda h: (str(h.get("artistName", "")).lower() != artist.lower(),
                                     abs((h.get("duration") or 0) - dur) if dur > 0 else 0))
            text = hits[0]["syncedLyrics"][:20000] if hits else ""
            try:
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(text)
            except OSError:
                pass
            self.known[key] = text
            self.on_ready()


class Mpris:
    """Any other player (Spotify, VLC, mpv, ...; not browsers) through MPRIS on
    D-Bus, polled once a second: the playing one, else a paused one."""

    PRE = "org.mpris.MediaPlayer2."
    PLAYER = "org.mpris.MediaPlayer2.Player"
    PROPS = "org.freedesktop.DBus.Properties"
    PATH = "/org/mpris/MediaPlayer2"
    TRACKLIST = "org.mpris.MediaPlayer2.TrackList"
    # Browsers (and web apps, which run in Chromium) play videos, not music:
    # never followed. Chrome, Brave and Edge register as "chromium" too.
    BROWSERS = ("firefox", "chromium", "chrome", "brave", "vivaldi", "opera",
                "edge", "librewolf", "zen", "floorp", "waterfox", "epiphany",
                "falkon", "qutebrowser", "plasma-browser-integration")

    def is_browser(self, name):
        first = str(name)[len(self.PRE):].split(".")[0].lower()
        return any(first.startswith(b) for b in self.BROWSERS)

    def __init__(self, on_ready):
        self.on_ready = on_ready
        self.bus = None
        self.name = None
        self.state = {}                # same keys as Bridge.state, plus trackid
        self.arts = {}                 # web cover url -> cached file ("" while loading)
        self.items = {}                # position -> song, like Bridge.items
        self.history = []              # songs played, for players without a TrackList
        self.list_key = None           # (player, song) the TrackList was read for
        self.list_at = 0.0
        self.list_ok = False
        self.apps = {}                 # bus name -> the player's app id (DesktopEntry)

    def props(self, name):
        obj = self.bus.get_object(name, self.PATH, introspect=False)
        return obj.GetAll(self.PLAYER, dbus_interface=self.PROPS, timeout=0.5)

    def poll(self):
        try:
            if self.bus is None:
                import dbus
                self.dbus, self.bus = dbus, dbus.SessionBus()
            best, rank, bp = None, -1, None
            for n in self.bus.list_names():
                if not str(n).startswith(self.PRE) or self.is_browser(n):
                    continue
                try:
                    p = self.props(n)
                except self.dbus.DBusException:
                    continue
                r = {"Playing": 2, "Paused": 1}.get(str(p.get("PlaybackStatus")), 0) * 2 + (n == self.name)
                if r > rank:
                    best, rank, bp = n, r, p
        except Exception:              # no session bus, or it went away
            self.bus, self.name, self.state = None, None, {}
            return
        self.name = best
        if best is None:
            self.state = {}
            return
        m = bp.get("Metadata", {})
        song = self.song(m)
        vol = bp.get("Volume")
        if best not in self.apps:
            try:
                app = self.bus.get_object(best, self.PATH, introspect=False).Get(
                    "org.mpris.MediaPlayer2", "DesktopEntry", dbus_interface=self.PROPS, timeout=0.5)
            except self.dbus.DBusException:
                app = ""
            # e.g. org.mpris.MediaPlayer2.vlc.instance123 -> vlc, when it gives none
            self.apps[best] = str(app or best[len(self.PRE):].split(".")[0]).lower()
        if self.apps[best] != self.state.get("app"):   # another player: its own list
            self.history, self.items = self.load_history(self.apps[best]), {}
        self.state = dict(song, app=self.apps[best],
            state=str(bp.get("PlaybackStatus", "Stopped")),
            album=clip(m.get("xesam:album", "")),
            cover=self.cover(song["art"]),
            pos=int(bp.get("Position", 0)) // 1000,
            total=int(m.get("mpris:length", 0)) // 1000,
            volume=int(round(float(vol) * 100)) if vol is not None else -1)
        if not self.tracklist(song["path"]):
            # no queue to read: the list shows what it played, this one last
            if song["title"] and (not self.history or self.history[-1]["path"] != song["path"]):
                self.history = [h for h in self.history if h["path"] != song["path"]][-99:] + [song]
                self.save_history()
            self.items = dict(enumerate(self.history))

    def history_file(self, app):
        return os.path.join(CACHE, "history-%s.json" % hashlib.sha1(app.encode()).hexdigest()[:12])

    def load_history(self, app):
        """The songs this player played before, kept across restarts."""
        keys = ("title", "artist", "path", "trackid", "art", "url")
        try:
            with open(self.history_file(app), encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError):
            return []
        if not isinstance(data, list):
            return []
        return [{k: clip(h.get(k), 1000) for k in keys} for h in data[-100:]
                if isinstance(h, dict) and isinstance(h.get("path"), str) and h.get("title")]

    def save_history(self):
        path = self.history_file(self.state.get("app", ""))
        try:
            with open(path + ".tmp", "w", encoding="utf-8") as fh:
                json.dump(self.history, fh, ensure_ascii=False)
            os.replace(path + ".tmp", path)
        except OSError:
            pass

    @staticmethod
    def song(m):
        artist = m.get("xesam:artist", "")
        title = clip(m.get("xesam:title", ""))
        artist = clip(", ".join(map(str, artist)) if isinstance(artist, (list, tuple)) else artist)
        trackid = str(m.get("mpris:trackid", ""))
        # browsers give every song the same trackid: the key includes the name
        return {"title": title, "artist": artist, "path": "%s|%s|%s" % (trackid, title, artist),
                "trackid": trackid, "art": str(m.get("mpris:artUrl", "")),
                "url": str(m.get("xesam:url", ""))}

    def tracklist(self, key):
        """Read the player's queue (MPRIS TrackList) into items when it has
        one: again when the song changes, else every 10 s."""
        now = time.monotonic()
        if (self.name, key) == self.list_key and now < self.list_at:
            return self.list_ok
        self.list_key, self.list_at, self.list_ok = (self.name, key), now + 10, False
        try:
            obj = self.bus.get_object(self.name, self.PATH, introspect=False)
            if obj.Get("org.mpris.MediaPlayer2", "HasTrackList", dbus_interface=self.PROPS, timeout=0.5):
                ids = list(obj.Get(self.TRACKLIST, "Tracks", dbus_interface=self.PROPS, timeout=0.5))[:2000]
                metas = obj.GetTracksMetadata(ids, dbus_interface=self.TRACKLIST, timeout=2) if ids else []
                items = {i: self.song(m) for i, m in enumerate(metas)}
                if items:
                    self.items, self.list_ok = items, True
        except self.dbus.DBusException:
            pass
        return self.list_ok

    def cover(self, url):
        """A local path for the cover: file:// as is, web ones downloaded once."""
        import urllib.parse
        if url.startswith("file://"):
            path = urllib.parse.unquote(url[7:])
            return path if os.path.isfile(path) else ""
        if not url.startswith(("http://", "https://")):
            return ""
        if url not in self.arts:
            path = os.path.join(CACHE, "web-%s.jpg" % hashlib.sha1(url.encode()).hexdigest()[:20])
            if os.path.isfile(path):
                self.arts[url] = path
            else:
                self.arts[url] = ""
                threading.Thread(target=self.fetch, args=(url, path), daemon=True).start()
        return self.arts[url]

    def fetch(self, url, path):
        import urllib.request
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "musicbee-desktop-widget"})
            with urllib.request.urlopen(req, timeout=10) as r:
                data = r.read(MAX_COVER_BYTES)
            with open(path + ".part", "wb") as fh:
                fh.write(data)
            os.replace(path + ".part", path)
            self.arts[url] = path
            self.on_ready()
        except OSError:
            self.arts.pop(url, None)       # try again on a later poll

    def command(self, cmd, arg):
        if self.bus is None or self.name is None:
            return
        try:
            obj = self.bus.get_object(self.name, self.PATH, introspect=False)
            player = self.dbus.Interface(obj, self.PLAYER)
            if cmd == "playpause":
                player.PlayPause(timeout=1)
            elif cmd == "next":
                player.Next(timeout=1)
            elif cmd == "previous":
                player.Previous(timeout=1)
            elif cmd == "seek" and self.state.get("trackid"):
                player.SetPosition(self.dbus.ObjectPath(self.state["trackid"]), self.dbus.Int64(arg * 1000), timeout=1)
                self.state["pos"] = arg
            elif cmd == "volume":
                obj.Set(self.PLAYER, "Volume", self.dbus.Double(arg / 100), dbus_interface=self.PROPS, timeout=1)
                self.state["volume"] = arg
            elif cmd == "play" and arg in self.items:
                it = self.items[arg]
                if self.list_ok:          # a song in its queue
                    obj.GoTo(self.dbus.ObjectPath(it["trackid"]), dbus_interface=self.TRACKLIST, timeout=1)
                elif it["url"]:           # one it played before
                    player.OpenUri(it["url"], timeout=1)
        except self.dbus.DBusException:
            pass


class Covers:
    """Extracts neighbour covers in one worker thread; calls back when done."""

    def __init__(self, on_ready):
        self.on_ready = on_ready
        self.jobs = queue.Queue()
        self.pending = set()
        self.lock = threading.Lock()
        threading.Thread(target=self.work, daemon=True).start()

    def target(self, win_path):
        return os.path.join(CACHE, "nb-%s.jpg" % hashlib.sha1(win_path.encode()).hexdigest()[:20])

    def get(self, win_path):
        """Cached cover path, or "" (and queue an extraction) when not there yet."""
        if not win_path:
            return ""
        art = self.target(win_path)
        # a cached cover (or "none") older than the song's file is stale: the
        # tags were edited since (new artwork, or a read that failed while
        # MusicBee was writing the file), so read it again
        src = linux_path(win_path)
        try:
            changed = os.path.getmtime(src) if src else 0
        except OSError:
            changed = 0
        for cached in (art, art + ".none"):
            try:
                if os.path.getmtime(cached) < changed:
                    os.remove(cached)
            except OSError:
                pass
        if os.path.exists(art):
            return art
        if os.path.exists(art + ".none"):
            return ""
        with self.lock:
            if art not in self.pending:
                self.pending.add(art)
                self.jobs.put((win_path, art))
        return ""

    def ffmpeg(self, src, art, video_stream):
        tmp = art + ".tmp.jpg"
        args = [FFMPEG, "-nostdin", "-v", "error", "-y", "-i", src]
        if video_stream:
            args += ["-an", "-map", "0:v:0"]
        args += ["-frames:v", "1", "-vf", "scale=256:256:force_original_aspect_ratio=increase,crop=256:256", tmp]
        try:
            ok = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=20, creationflags=NOWIN).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            ok = False
        if ok and os.path.getsize(tmp) > 0:
            os.replace(tmp, art)
            return True
        try:
            os.remove(tmp)
        except OSError:
            pass
        return False

    def accent(self, art):
        """The cover's colour if known, else gold for now (and work it out in
        the worker): ffmpeg takes ~50 ms, too slow for the main loop while
        the list is being scrolled."""
        if not art:
            return FALLBACK
        if art in _accents:
            return _accents[art]
        with self.lock:
            if ("accent", art) not in self.pending:
                self.pending.add(("accent", art))
                self.jobs.put((None, art))
        return FALLBACK

    def work(self):
        while True:
            win_path, art = self.jobs.get()
            if win_path is None:              # an accent job
                accent(art)
                with self.lock:
                    self.pending.discard(("accent", art))
                    idle = self.jobs.empty()
                if idle:
                    save_accents()
                self.on_ready()
                continue
            src = linux_path(win_path)
            done = bool(src) and self.ffmpeg(src, art, True)
            if not done and src:
                folder = os.path.dirname(src)
                for name in ("cover.jpg", "cover.png", "folder.jpg", "folder.png", "Cover.jpg", "Folder.jpg", "front.jpg"):
                    p = os.path.join(folder, name)
                    if os.path.isfile(p) and self.ffmpeg(p, art, False):
                        done = True
                        break
            if not done:
                open(art + ".none", "w").close()
            if done:
                accent(art)                   # work out its colour here, not in the main loop
                if self.jobs.empty():
                    save_accents()
            with self.lock:
                self.pending.discard(art)
            self.on_ready()


class Bridge:
    def __init__(self, out=None, inp=None, players=None):
        self.out = out or self.print_line  # takes each JSON line
        self.inp = inp                     # a socket the commands come on, else stdin
        self.sock = None
        self.buf = b""
        self.handshook = False
        self.next_try = 0.0
        self.next_poll = 0.0
        self.state = {}
        self.items = {}            # position -> {title, artist, path}
        self.list_total = 0
        self.loading = None        # the queue being read in, swapped in when complete
        self.next_list = 0.0
        self.last_out = None
        self.shift = 0             # how far the list is scrolled from the playing song
        self.browse_until = 0.0
        self.order = None          # sorted list positions (cache)
        self.inbuf = b""
        # a socket pair, not a pipe: select() takes only sockets on Windows
        self.wake_r, self.wake_w = socket.socketpair()
        self.wake_w.setblocking(False)
        self.dialled = queue.Queue()       # connect()'s result: a socket, or None
        self.covers = Covers(self.wake)
        self.lyrics = Lyrics(self.wake)
        self.mpris = (players or Mpris)(self.wake)

    def wake(self):
        try:
            self.wake_w.send(b".")
        except OSError:                    # full: a wake is pending anyway
            pass

    @staticmethod
    def print_line(line):
        sys.stdout.write(line + "\n")
        sys.stdout.flush()

    # ---------------------------------------------------------------- output
    def queue(self):
        """The active player's songs (position -> song), its state, and the
        positions in order."""
        if self.source() == "mpris":
            return self.mpris.items, self.mpris.state, sorted(self.mpris.items)
        if self.order is None:
            self.order = sorted(self.items)
        return self.items, self.state, self.order

    def art(self, it):
        """A song's cover: MPRIS ones come as a url, MusicBee's from its file."""
        return self.mpris.cover(it["art"]) if "art" in it else self.covers.get(it["path"])

    def neighbours(self):
        items, st, _ = self.queue()
        path = st.get("path", "")
        if not path or not items:
            return [], []
        cur = next((p for p, it in items.items() if it["path"] == path), None)
        if cur is None:
            return [], []

        def pick(positions):
            out = []
            for p in positions:
                it = items.get(p)
                if it:
                    art = self.art(it)
                    out.append({"position": p, "title": it["title"], "artist": it["artist"],
                                "cover": art, "accent": self.covers.accent(art)})
            return out
        return (pick(range(cur - 1, cur - 1 - NEIGHBOURS, -1)),
                pick(range(cur + 1, cur + 1 + NEIGHBOURS)))

    def current(self):
        items, st, _ = self.queue()
        path = st.get("path", "")
        if not path:
            return None
        return next((p for p, it in items.items() if it["path"] == path), None)

    def window(self, cur):
        """List positions of the shown rows: ROWS songs of the queue without the
        playing one, centred on it and moved by self.shift (kept in range)."""
        others = [p for p in self.queue()[2] if p != cur]
        if not others:
            return []
        below = sum(1 for p in others if p < cur)          # songs before the playing one
        home = below - ROWS // 2
        lo, hi = min(0, home), max(home, len(others) - ROWS)
        start = max(lo, min(hi, home + self.shift))
        self.shift = start - home                           # don't scroll past either end
        # plus HIDDEN songs above and below, which slide in when the list
        # moves; past either end of the queue a row is empty (None)
        return [others[i] if 0 <= i < len(others) else None
                for i in range(start - HIDDEN, start + ROWS + HIDDEN)]

    @staticmethod
    def artist_key(artist):
        """The artist's name for matching a typed letter: lower case, without
        leading quotes, dots and spaces."""
        a = str(artist or "").strip().lower()
        i = 0
        while i < len(a) and not a[i].isalnum():
            i += 1
        return a[i:]

    def find(self, letter):
        """Scroll the list so the first song by an artist starting with letter
        is the top row. Pressing it again goes on to the next artist with that
        letter, and round to the first after the last."""
        letter = letter.lower()
        cur = self.current()
        if cur is None or not letter.isalnum():
            return
        items, _, order = self.queue()
        others = [p for p in order if p != cur]
        if not others:
            return
        keys = [self.artist_key(items[p]["artist"]) for p in others]
        home = sum(1 for p in others if p < cur) - ROWS // 2
        top = max(0, min(len(others) - 1, home + self.shift))
        start = 0
        if keys[top].startswith(letter):
            # already on such an artist: the next one with the same letter
            start = top + 1
            while start < len(keys) and keys[start] == keys[top]:
                start += 1
        for i in list(range(start, len(keys))) + list(range(0, start)):
            if keys[i].startswith(letter):
                self.shift = i - home
                return

    def rows(self):
        cur = self.current()
        if cur is None:
            return []
        items = self.queue()[0]
        out = []
        for p in self.window(cur):
            it = items.get(p) if p is not None else None
            if not it:
                out.append(None)
                continue
            art = self.art(it)
            out.append({"position": p, "title": it["title"], "artist": it["artist"],
                        "cover": art, "accent": self.covers.accent(art), "before": p < cur})
        return out

    def source(self):
        """MusicBee, unless another player plays while MusicBee does not."""
        mb = self.sock is not None and self.handshook
        other = self.mpris.state
        if mb and (self.state.get("state") == "Playing" or other.get("state") != "Playing"):
            return "musicbee"
        return "mpris" if other else ("musicbee" if mb else None)

    def emit(self):
        src = self.source()
        if src is None:
            out = {"connected": False}
        elif src == "mpris":
            s = self.mpris.state
            prev, nxt = self.neighbours()
            out = {"connected": True, "source": "other", "app": s["app"], "state": s["state"],
                   "playing": s["state"] == "Playing",
                   "title": s["title"], "artist": s["artist"], "album": s["album"],
                   "cover": s["cover"],
                   "lyrics": self.lyrics.get(s["artist"], s["title"], s["total"]),
                   "accent": accent(s["cover"]), "palette": palette(s["cover"]),
                   "pos": s["pos"], "total": s["total"], "shuffle": "off", "repeat": "None",
                   "volume": s["volume"], "prev": prev, "next": nxt,
                   "rows": self.rows(), "browsing": self.shift != 0, "lag": audio_lag()}
        else:
            s = self.state
            prev, nxt = self.neighbours()
            out = {"connected": True, "source": "musicbee", "app": "musicbee.exe",
                   "state": s.get("state", "Stopped"),
                   "playing": s.get("state") == "Playing",
                   "title": s.get("title", ""), "artist": s.get("artist", ""),
                   "album": s.get("album", ""), "cover": s.get("cover", ""),
                   # MusicBee's own text when it is timed, else LRCLIB's, else
                   # MusicBee's plain text
                   "lyrics": (s.get("lyrics", "") if "[" in s.get("lyrics", "")[:200] else
                              self.lyrics.get(s.get("artist", ""), s.get("title", ""), s.get("total", 0))
                              or s.get("lyrics", "")),
                   "accent": accent(s.get("cover", "")),
                   "palette": palette(s.get("cover", "")),
                   "pos": s.get("pos", 0), "total": s.get("total", 0),
                   "shuffle": s.get("shuffle", "off"), "repeat": s.get("repeat", "None"),
                   "volume": s.get("volume", -1),
                   "prev": prev, "next": nxt,
                   "rows": self.rows(), "browsing": self.shift != 0, "lag": audio_lag()}
        line = json.dumps(out, ensure_ascii=False)
        if line != self.last_out:
            self.last_out = line
            self.out(line)

    # --------------------------------------------------------------- network
    def send(self, context, data):
        try:
            self.sock.sendall((json.dumps({"context": context, "data": data}) + "\r\n").encode())
            return True
        except OSError:
            self.drop()
            return False

    def connect(self):
        """Dials in a thread: Windows takes 2 s to refuse a connection, and the
        buttons must not wait for it when MusicBee Remote is missing."""
        self.next_try = float("inf")          # until this attempt is over

        def dial():
            try:
                s = socket.create_connection((HOST, PORT), timeout=2)
            except OSError:
                s = None
            self.dialled.put(s)
            self.wake()
        threading.Thread(target=dial, daemon=True).start()

    def connected(self, s):
        if s is None:
            self.next_try = time.monotonic() + 2
            self.emit()
            return
        s.setblocking(False)
        self.sock, self.buf, self.handshook, self.state = s, b"", False, {}
        self.items, self.list_total, self.loading = {}, 0, None
        self.send("player", "Android")
        self.send("protocol", {"protocol_version": 4, "no_broadcast": False, "client_id": CLIENT_ID})

    def drop(self):
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
        self.sock, self.handshook = None, False
        self.next_try = time.monotonic() + 2
        self.emit()

    def fetch_list(self):
        """Read the whole queue again. The old one stays shown until the new
        one is complete, so a refresh never empties the list for a moment."""
        self.loading = {}
        self.next_list = time.monotonic() + LIST_REFRESH
        self.send("nowplayinglist", {"offset": 0, "limit": PAGE})

    # -------------------------------------------------------------- messages
    def save_cover(self, data):
        if not isinstance(data, dict):
            return
        status = data.get("status")
        if status == 1:                       # ready, but not included: ask for it
            self.send("nowplayingcover", None)
            return
        if status != 200 or not isinstance(data.get("cover"), str):
            self.state["cover"] = ""
            return
        b64 = data["cover"]
        if len(b64) > MAX_COVER_BYTES * 4 // 3:
            self.state["cover"] = ""
            return
        try:
            raw = base64.b64decode(b64, validate=False)
        except ValueError:
            self.state["cover"] = ""
            return
        if raw[:3] == b"\xff\xd8\xff":
            ext = "jpg"
        elif raw[:8] == b"\x89PNG\r\n\x1a\n":
            ext = "png"
        else:
            self.state["cover"] = ""
            return
        path = os.path.join(CACHE, "np-%s.%s" % (hashlib.sha1(raw).hexdigest()[:20], ext))
        if not os.path.exists(path):
            tmp = path + ".tmp"
            with open(tmp, "wb") as fh:
                fh.write(raw)
            os.replace(tmp, path)
        self.state["cover"] = path

    def take_page(self, data):
        if not isinstance(data, dict) or not isinstance(data.get("data"), list):
            return
        total, offset = data.get("total"), data.get("offset")
        if not isinstance(total, int) or not isinstance(offset, int):
            return
        if self.loading is None:
            return                            # a stray page from an older read
        self.list_total = min(total, 100_000)
        for it in data["data"][:PAGE]:
            if isinstance(it, dict) and isinstance(it.get("position"), int):
                self.loading[it["position"]] = {"title": clip(it.get("title")), "artist": clip(it.get("artist")),
                                                "path": clip(it.get("path"), 1000)}
        nxt = offset + PAGE
        if nxt < self.list_total and data["data"]:
            self.send("nowplayinglist", {"offset": nxt, "limit": PAGE})
            return
        if self.loading != self.items:        # complete: show it
            self.items, self.order = self.loading, None
        self.loading = None

    def handle(self, msg):
        ctx, data = msg.get("context"), msg.get("data")
        st = self.state
        if ctx == "protocol":
            self.handshook = True
            self.send("init", None)           # pushes track, status, cover
            self.send("playervolume", None)   # and the volume
            self.fetch_list()
            self.next_poll = time.monotonic()
        elif ctx == "ping":
            self.send("pong", "")
        elif ctx == "nowplayingtrack" and isinstance(data, dict):
            st.update(artist=clip(data.get("artist")), title=clip(data.get("title")),
                      album=clip(data.get("album")), path=clip(data.get("path"), 1000), pos=0,
                      lyrics="")
            self.send("nowplayinglyrics", None)
            self.shift = 0                    # a new song: the list shows its neighbours again
            self.next_poll = time.monotonic()
            if self.loading is None:          # and the queue may have grown meanwhile
                self.fetch_list()
        elif ctx == "playerstate" and isinstance(data, str):
            st["state"] = data
        elif ctx == "playerstatus" and isinstance(data, dict):
            if isinstance(data.get("playerstate"), str):
                st["state"] = data["playerstate"]
            if isinstance(data.get("playershuffle"), str):
                st["shuffle"] = data["playershuffle"]
            if isinstance(data.get("playerrepeat"), str):
                st["repeat"] = data["playerrepeat"]
            vol = self.as_volume(data.get("playervolume"))
            if vol is not None:
                st["volume"] = vol
        elif ctx == "playervolume":
            vol = self.as_volume(data)
            if vol is None:
                return
            st["volume"] = vol
        elif ctx == "playershuffle" and isinstance(data, (str, bool)):
            st["shuffle"] = data if isinstance(data, str) else ("shuffle" if data else "off")
        elif ctx == "playerrepeat" and isinstance(data, str):
            st["repeat"] = data
        elif ctx == "nowplayingcover":
            self.save_cover(data)
        elif ctx == "nowplayinglyrics":
            text = data.get("lyrics") if isinstance(data, dict) else data
            text = text.replace("\r\n", "\n").strip() if isinstance(text, str) else ""
            # the plugin answers with a status line while there are none
            st["lyrics"] = "" if text in ("Lyrics Not Found", "Retrieving Lyrics") else clip(text, 20000)
        elif ctx == "nowplayingposition" and isinstance(data, dict):
            cur, tot = data.get("current"), data.get("total")
            if isinstance(cur, (int, float)) and isinstance(tot, (int, float)):
                st["pos"], st["total"] = int(cur), int(tot)
        elif ctx == "nowplayinglist":
            self.take_page(data)
        elif ctx == "nowplayinglistchanged":
            self.fetch_list()
        else:
            return
        self.emit()

    @staticmethod
    def as_volume(v):
        try:
            v = int(float(v))
        except (TypeError, ValueError):
            return None
        return max(0, min(100, v))

    def read_socket(self):
        try:
            chunk = self.sock.recv(1 << 20)
        except BlockingIOError:
            return
        except OSError:
            chunk = b""
        if not chunk:
            self.drop()
            return
        self.buf += chunk
        if len(self.buf) > MAX_COVER_BYTES * 2:
            self.buf = b""
        while b"\n" in self.buf:
            raw, self.buf = self.buf.split(b"\n", 1)
            raw = raw.strip()
            if not raw:
                continue
            try:
                msg = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if isinstance(msg, dict):
                self.handle(msg)
                if self.sock is None:
                    return

    def command(self, line):
        parts = line.split()
        if not parts:
            return
        cmd = parts[0]
        if cmd == "browse" and len(parts) == 2 and parts[1].lstrip("+-").isdigit():
            n = max(-50, min(50, int(parts[1])))
            self.shift = 0 if n == 0 else self.shift + n
            self.browse_until = time.monotonic() + BROWSE_IDLE   # emitted after the batch
        elif cmd == "find" and len(parts) == 2 and len(parts[1]) == 1:
            self.find(parts[1])
            self.browse_until = time.monotonic() + BROWSE_IDLE
        elif self.source() == "mpris":
            if len(parts) == 1 or (len(parts) == 2 and parts[1].isdigit()):
                arg = int(parts[1]) if len(parts) == 2 else 0
                self.mpris.command(cmd, max(0, min(100, arg)) if cmd == "volume" else arg)
        elif self.sock is None or not self.handshook:
            return
        elif cmd in COMMANDS and len(parts) == 1:
            self.send(COMMANDS[cmd], None)
        elif cmd == "shuffle" and len(parts) == 1:
            self.send("playershuffle", "toggle")
        elif cmd == "repeat" and len(parts) == 1:
            self.send("playerrepeat", "toggle")
        elif cmd == "seek" and len(parts) == 2 and parts[1].isdigit():
            ms = int(parts[1])
            if self.send("nowplayingposition", ms):
                self.state["pos"] = ms
                self.next_poll = time.monotonic() + 0.4   # read back the real spot soon
                self.emit()
        elif cmd == "volume" and len(parts) == 2 and parts[1].isdigit():
            vol = max(0, min(100, int(parts[1])))
            if self.send("playervolume", vol):
                self.state["volume"] = vol
                self.emit()
        elif cmd == "play" and len(parts) == 2 and parts[1].isdigit():
            self.send("nowplayinglistplay", int(parts[1]))

    # ------------------------------------------------------------------ loop
    def run(self):
        self.emit()
        inp = self.inp if self.inp is not None else sys.stdin
        while self.inp is not None or os.getppid() == parent:
            now = time.monotonic()
            if self.sock is None and now >= self.next_try:
                self.connect()
            if self.shift and now >= self.browse_until:
                self.shift = 0                # back to the playing song
                self.emit()
            # (a read that never finished is given up after another round)
            if self.sock is not None and self.handshook and not self.shift \
                    and now >= self.next_list + (0 if self.loading is None else LIST_REFRESH):
                self.fetch_list()             # not while browsing: rows would jump
            if now >= self.next_poll:
                if self.sock is not None and self.handshook:
                    self.send("nowplayingposition", None)
                    self.send("playerstatus", None)   # a missed "Paused" must not stick
                was = self.mpris.state.get("path")
                self.mpris.poll()             # other players, MPRIS
                if self.source() == "mpris" and self.mpris.state.get("path") != was:
                    self.shift = 0
                self.next_poll = now + 1.0
                self.emit()
            rlist = [inp, self.wake_r] + ([self.sock] if self.sock is not None else [])
            ready, _, _ = select.select(rlist, [], [], 0.25)
            if self.wake_r in ready:
                self.wake_r.recv(4096)
                if not self.dialled.empty():
                    self.connected(self.dialled.get())
                self.emit()                   # a neighbour cover just arrived
            if inp in ready:
                # Read the pipe ourselves: sys.stdin.readline() would buffer a
                # burst of commands (fast scrolling) and leave all but the
                # first waiting, unseen by select, until more input came.
                chunk = (self.inp.recv(65536) if self.inp is not None
                         else os.read(sys.stdin.fileno(), 65536))
                if not chunk:
                    return
                self.inbuf += chunk
                *lines, self.inbuf = self.inbuf.split(b"\n")
                if len(self.inbuf) > 4096:
                    self.inbuf = b""
                for line in lines:
                    self.command(line.decode("utf-8", "replace"))
                self.emit()                   # once for the whole burst
            if self.sock is not None and self.sock in ready:
                self.read_socket()


if __name__ == "__main__":
    try:
        Bridge().run()
    except KeyboardInterrupt:
        pass
