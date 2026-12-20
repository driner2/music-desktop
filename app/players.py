"""The players followed besides MusicBee (whose Remote plugin bridge.py talks
to on every system): on Linux the bridge's own MPRIS; here the same thing for
Windows and macOS. Both share no queue, so the song list shows the songs the
player has played, kept across restarts (the MPRIS class's history).
"""
import asyncio
import datetime
import hashlib
import os
import subprocess
import sys

import bridge


def for_platform():
    """The class bridge.Bridge(players=) takes on this system (None: MPRIS)."""
    if sys.platform == "win32":
        return Smtc
    if sys.platform == "darwin":
        return MacPlayers
    return None


class _Polled(bridge.Mpris):
    def take(self, app, song, **extra):
        """The player's state after a poll; a new song goes on its history."""
        if app != self.state.get("app"):     # another player: its own list
            self.history, self.items = self.load_history(app), {}
        self.state = dict(song, app=app, **extra)
        if song["title"] and (not self.history or self.history[-1]["path"] != song["path"]):
            self.history = [h for h in self.history if h["path"] != song["path"]][-99:] + [song]
            self.save_history()
        self.items = dict(enumerate(self.history))

    @staticmethod
    def song(title, artist, key="", art="", url=""):
        title, artist = bridge.clip(title), bridge.clip(artist)
        return {"title": title, "artist": artist, "path": "%s|%s|%s" % (key, title, artist),
                "trackid": key, "art": art, "url": url}


# ------------------------------------------------------------------ Windows
class Smtc(_Polled):
    """Windows: any player in the system's media controls (Spotify, foobar2000,
    Media Player, MusicBee without its Remote plugin, ...; not browsers),
    through the Global System Media Transport Controls."""

    # browsers play videos, not music; Firefox shows as a hash
    BROWSERS = ("chrome", "msedge", "firefox", "brave", "opera", "vivaldi",
                "308046b0af4a39cb", "6f193ccc56814779")

    def __init__(self, on_ready):
        super().__init__(on_ready)
        self.loop = None
        self.manager = None
        self.session = None

    def run(self, coro):
        if self.loop is None:                # made in the bridge's thread, which polls
            self.loop = asyncio.new_event_loop()
        return self.loop.run_until_complete(coro)

    def poll(self):
        try:
            self.run(self.read())
        except Exception:                    # no media controls, or a player went away
            self.manager, self.session, self.name, self.state = None, None, None, {}

    async def read(self):
        from winrt.windows.media.control import (
            GlobalSystemMediaTransportControlsSessionManager as Manager,
            GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status)
        if self.manager is None:
            self.manager = await Manager.request_async()
        best, rank, status = None, -1, None
        for s in self.manager.get_sessions():
            app = str(s.source_app_user_model_id or "")
            if any(b in app.lower() for b in self.BROWSERS):
                continue
            st = s.get_playback_info().playback_status
            r = {Status.PLAYING: 2, Status.PAUSED: 1}.get(st, 0) * 2 + (app == self.name)
            if r > rank:
                best, rank, status = s, r, st
        self.session = best
        if best is None:
            self.name, self.state = None, {}
            return
        self.name = str(best.source_app_user_model_id)
        props = await best.try_get_media_properties_async()
        song = self.song(props.title, props.artist)
        cover = await self.thumbnail(props, song["path"])
        song["art"] = "file://" + cover if cover else ""
        tl = best.get_timeline_properties()
        total = (tl.end_time - tl.start_time).total_seconds() * 1000
        pos = tl.position.total_seconds() * 1000
        playing = status == Status.PLAYING
        if playing:                          # players update the position only now and then
            ago = (datetime.datetime.now(datetime.timezone.utc) - tl.last_updated_time).total_seconds() * 1000
            if 0 <= ago < max(total, 1):
                pos += ago
        self.take(self.name.lower(), song,
                  state="Playing" if playing else "Paused" if status == Status.PAUSED else "Stopped",
                  album=bridge.clip(props.album_title), cover=cover,
                  pos=int(max(0, min(pos, total))), total=int(max(0, total)), volume=-1)

    async def thumbnail(self, props, key):
        """The cover the player shares, saved once per song ("" if none yet)."""
        if props.thumbnail is None:
            return ""
        path = os.path.join(bridge.CACHE, "smtc-%s.img" % hashlib.sha1(key.encode()).hexdigest()[:20])
        if os.path.isfile(path):
            return path
        from winrt.windows.storage.streams import Buffer, DataReader, InputStreamOptions
        stream = await props.thumbnail.open_read_async()
        size = min(int(stream.size), bridge.MAX_COVER_BYTES)
        buf = Buffer(size)
        await stream.read_async(buf, size, InputStreamOptions.READ_AHEAD)
        try:
            data = bytes(memoryview(buf))[:buf.length]
        except TypeError:                    # an older winrt without the buffer protocol
            data = bytearray(buf.length)
            DataReader.from_buffer(buf).read_bytes(data)
        if not data:
            return ""
        with open(path + ".part", "wb") as fh:
            fh.write(data)
        os.replace(path + ".part", path)
        return path

    def command(self, cmd, arg):
        s = self.session
        if s is None:
            return
        try:
            if cmd == "playpause":
                self.run(s.try_toggle_play_pause_async())
            elif cmd == "next":
                self.run(s.try_skip_next_async())
            elif cmd == "previous":
                self.run(s.try_skip_previous_async())
            elif cmd == "seek":
                self.run(s.try_change_playback_position_async(arg * 10_000))   # 100 ns ticks
                self.state["pos"] = arg
            # shortcut: no volume and no "play this song from the list": the
            # media controls offer neither
        except Exception:
            pass


# -------------------------------------------------------------------- macOS
_SPOTIFY = """tell application "Spotify"
  set t to current track
  return (player state as text) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & ((player position * 1000) as integer) & tab & (duration of t) & tab & sound volume & tab & (artwork url of t) & tab & (id of t)
end tell"""
_MUSIC = """tell application "Music"
  set t to current track
  return (player state as text) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & ((player position * 1000) as integer) & tab & ((duration of t * 1000) as integer) & tab & sound volume & tab & "" & tab & (persistent ID of t)
end tell"""
_MUSIC_ART = """tell application "Music" to set d to raw data of artwork 1 of current track
set f to open for access (POSIX file "%s") with write permission
set eof f to 0
write d to f
close access f"""


def _osascript(script, timeout=3):
    try:
        r = subprocess.run(["osascript", "-e", script], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.rstrip("\n") if r.returncode == 0 else None


def _quote(s):
    return str(s).replace("\\", "\\\\").replace('"', '\\"')


class MacPlayers(_Polled):
    """macOS: Music and Spotify, asked through AppleScript once a second, and
    only while they run (asking would start them). The first time, macOS asks
    whether Music Desktop may control them."""

    APPS = {"spotify": ("Spotify", _SPOTIFY), "music": ("Music", _MUSIC)}

    def poll(self):
        best, rank = None, -1
        for app, (proc, script) in self.APPS.items():
            if subprocess.run(["pgrep", "-xq", proc]).returncode != 0:
                continue
            out = _osascript(script)
            f = out.split("\t") if out else []
            if len(f) != 9:
                continue                     # stopped, no song
            r = {"playing": 2, "paused": 1}.get(f[0], 0) * 2 + (app == self.name)
            if r > rank:
                best, rank = (app, f), r
        if best is None:
            self.name, self.state = None, {}
            return
        app, (state, title, artist, album, pos, total, volume, art_url, key) = best
        self.name = app
        song = self.song(title, artist, key=key, url=key,
                         art=art_url if app == "spotify" else self.music_art(key))
        num = lambda v: int(v) if v.lstrip("-").isdigit() else 0
        self.take(app, song, state=state.capitalize(), album=bridge.clip(album),
                  cover=self.cover(song["art"]), pos=num(pos), total=num(total), volume=num(volume))

    def music_art(self, key):
        """Music's cover of the playing song, written out once ("" if none)."""
        path = os.path.join(bridge.CACHE, "music-%s.img" % hashlib.sha1(key.encode()).hexdigest()[:20])
        if not os.path.isfile(path) and not os.path.isfile(path + ".none"):
            if _osascript(_MUSIC_ART % _quote(path)) is None:
                open(path + ".none", "w").close()
        return "file://" + path if os.path.isfile(path) else ""

    def command(self, cmd, arg):
        if self.name not in self.APPS:
            return
        proc = self.APPS[self.name][0]
        if cmd == "playpause":
            do = "playpause"
        elif cmd == "next":
            do = "next track"
        elif cmd == "previous":
            do = "previous track"
        elif cmd == "seek":
            do = "set player position to %.1f" % (arg / 1000)
            self.state["pos"] = arg
        elif cmd == "volume":
            do = "set sound volume to %d" % arg
            self.state["volume"] = arg
        elif cmd == "play" and arg in self.items and self.items[arg]["url"]:
            key = _quote(self.items[arg]["url"])
            do = ('play track "%s"' % key if self.name == "spotify" else
                  'play (some track of library playlist 1 whose persistent ID is "%s")' % key)
        else:
            return
        _osascript('tell application "%s" to %s' % (proc, do))
