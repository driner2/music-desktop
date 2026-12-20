#!/usr/bin/env python3
"""Bridge between the bar widget and the MusicBee Remote plugin (mbrc, protocol 4).

stdout: one JSON line whenever something changes
  {"connected": true, "state": "Playing", "playing": true,
   "artist": "...", "title": "...", "album": "...", "cover": "/path.jpg",
   "pos": 61234, "total": 245000}
  {"connected": false}
While MusicBee isn't playing and another player is (Spotify, VLC, mpv, ...;
never browsers, through MPRIS), that player is followed instead, with
"app": its app id ("musicbee" for MusicBee), and commands go to it. The MPRIS
part is mikhail.musicbee-desktop's (bridge.py), so both widgets agree.
stdin: one command per line
  playpause | stop | next | previous | seek <ms>

The plugin listens on 127.0.0.1:3000 (newline-separated JSON). Track, play
state and cover arrive as broadcasts the moment they change; the position is
polled once a second. Reconnects every 2s while MusicBee/the plugin is away,
and exits when the widget (its parent) goes away or closes stdin.
"""
import base64, hashlib, json, os, select, socket, sys, time

HOST, PORT = "127.0.0.1", int(os.environ.get("MBRC_PORT", "3000"))
CLIENT_ID = os.environ.get("MBRC_CLIENT_ID", "omarchy-bar")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "mikhail.musicbee")
MAX_COVER_BYTES = 25_000_000
COMMANDS = {"playpause": "playerplaypause", "stop": "playerstop",
            "next": "playernext", "previous": "playerprevious"}

parent = os.getppid()


def load_mpris():
    """bridge.py's Mpris (it only runs its own loop as __main__); None without it."""
    here = os.path.dirname(os.path.realpath(__file__))
    sys.path.insert(0, os.path.join(os.path.dirname(here), "mikhail.musicbee-desktop"))
    try:
        from bridge import Mpris
        return Mpris
    except Exception:
        return None
os.makedirs(CACHE, exist_ok=True)


def clip(v, n=300):
    return str(v if v is not None else "")[:n]


class Bridge:
    def __init__(self):
        self.sock = None
        self.buf = b""
        self.handshook = False
        self.next_try = 0.0
        self.next_poll = 0.0
        self.state = {}
        self.last_out = None
        cls = load_mpris()
        # A web cover arrives on a download thread: let the loop re-poll, not that thread write.
        self.mpris = cls(lambda: setattr(self, "next_mpris", 0.0)) if cls else None
        self.next_mpris = 0.0

    def musicbee_up(self):
        return self.sock is not None and self.handshook

    def other(self):
        """The other player to show instead of MusicBee, or None: one that
        plays while MusicBee doesn't, or any while MusicBee is away."""
        o = self.mpris.state if self.mpris else {}
        if not o.get("app") or o.get("app") == "musicbee":
            return None
        if not self.musicbee_up():
            return o if self.sock is None else None   # still saying hello to MusicBee: wait
        mb_playing = self.state.get("state") == "Playing"
        return o if o.get("state") == "Playing" and not mb_playing else None

    # ---------------------------------------------------------------- output
    def emit(self):
        o = self.other()
        if o is None and not self.musicbee_up():
            out = {"connected": False}
        else:
            s = o if o is not None else self.state
            out = {"connected": True, "app": s.get("app", "musicbee") if o is not None else "musicbee",
                   "state": s.get("state", "Stopped"),
                   "playing": s.get("state") == "Playing",
                   "artist": s.get("artist", ""), "title": s.get("title", ""),
                   "album": s.get("album", ""), "cover": s.get("cover", ""),
                   "pos": s.get("pos", 0), "total": s.get("total", 0)}
        line = json.dumps(out, ensure_ascii=False)
        if line != self.last_out:
            self.last_out = line
            sys.stdout.write(line + "\n")
            sys.stdout.flush()

    # --------------------------------------------------------------- network
    def send(self, context, data):
        try:
            self.sock.sendall((json.dumps({"context": context, "data": data}) + "\r\n").encode())
            return True
        except OSError:
            self.drop()
            return False

    def connect(self):
        try:
            s = socket.create_connection((HOST, PORT), timeout=2)
        except OSError:
            self.next_try = time.monotonic() + 2
            self.emit()
            return
        s.setblocking(False)
        self.sock, self.buf, self.handshook, self.state = s, b"", False, {}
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
        path = os.path.join(CACHE, "mbrc-%s.%s" % (hashlib.sha1(raw).hexdigest()[:20], ext))
        if not os.path.exists(path):
            tmp = path + ".tmp"
            with open(tmp, "wb") as fh:
                fh.write(raw)
            os.replace(tmp, path)
        self.state["cover"] = path

    def handle(self, msg):
        ctx, data = msg.get("context"), msg.get("data")
        st = self.state
        if ctx == "protocol":
            self.handshook = True
            self.send("init", None)           # pushes track, status, cover
            self.next_poll = time.monotonic()
        elif ctx == "ping":
            self.send("pong", "")
        elif ctx == "nowplayingtrack" and isinstance(data, dict):
            st.update(artist=clip(data.get("artist")), title=clip(data.get("title")),
                      album=clip(data.get("album")), pos=0)
            self.next_poll = time.monotonic()  # new song: fetch its length now
        elif ctx == "playerstate" and isinstance(data, str):
            st["state"] = data
        elif ctx == "playerstatus" and isinstance(data, dict):
            if isinstance(data.get("playerstate"), str):
                st["state"] = data["playerstate"]
        elif ctx == "nowplayingcover":
            self.save_cover(data)
        elif ctx == "nowplayingposition" and isinstance(data, dict):
            cur, tot = data.get("current"), data.get("total")
            if isinstance(cur, (int, float)) and isinstance(tot, (int, float)):
                st["pos"], st["total"] = int(cur), int(tot)
        else:
            return
        self.emit()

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
            self.buf = b""                    # garbage or runaway: resync on next line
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
        if self.other() is not None:
            cmd = parts[0]
            if cmd == "stop":
                cmd = "playpause" if self.mpris.state.get("state") == "Playing" else ""
            if cmd in ("playpause", "next", "previous"):
                self.mpris.command(cmd, None)
            elif cmd == "seek" and len(parts) == 2 and parts[1].isdigit():
                self.mpris.command("seek", int(parts[1]))
            self.next_mpris = 0.0         # show the result at once
            return
        if not self.musicbee_up():
            return
        if parts[0] in COMMANDS and len(parts) == 1:
            self.send(COMMANDS[parts[0]], None)
        elif parts[0] == "seek" and len(parts) == 2 and parts[1].isdigit():
            if self.send("nowplayingposition", int(parts[1])):
                self.state["pos"] = int(parts[1])
                self.emit()

    # ------------------------------------------------------------------ loop
    def run(self):
        self.emit()
        while os.getppid() == parent:
            now = time.monotonic()
            if self.sock is None and now >= self.next_try:
                self.connect()
            if self.mpris and now >= self.next_mpris:   # MPRIS players: once a second
                self.mpris.poll()
                self.next_mpris = now + 1.0
                self.emit()
            if self.sock is not None and self.handshook and now >= self.next_poll:
                self.send("nowplayingposition", None)
                # Ask for the play state too: a missed "Paused" broadcast would
                # otherwise keep MusicBee "Playing" and hide the other player.
                self.send("playerstatus", None)
                self.next_poll = now + 1.0
            rlist = [sys.stdin] + ([self.sock] if self.sock is not None else [])
            ready, _, _ = select.select(rlist, [], [], 0.25)
            if sys.stdin in ready:
                line = sys.stdin.readline()
                if not line:
                    return
                self.command(line)
            if self.sock is not None and self.sock in ready:
                self.read_socket()


if __name__ == "__main__":
    try:
        Bridge().run()
    except KeyboardInterrupt:
        pass
