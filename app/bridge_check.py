"""Self-check: the buttons answer at once while MusicBee Remote is missing.
Windows takes about 2 s to refuse a connection, faked here on every system."""
import os
import socket
import sys
import tempfile
import threading
import time

os.environ["MUSIC_DESKTOP_CACHE"] = tempfile.mkdtemp()
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "shell-plugin"))
import bridge

dialling, got = threading.Event(), threading.Event()


def refused(*_args, **_kw):
    dialling.set()
    time.sleep(2)
    raise ConnectionRefusedError


class Player:
    state, items = {"state": "Playing"}, {}

    def __init__(self, on_ready):
        pass

    def poll(self):
        pass

    def command(self, cmd, arg):
        got.set()


bridge.socket.create_connection = refused
bridge.Bridge.emit = lambda self: None
out, inp = socket.socketpair()
threading.Thread(target=bridge.Bridge(inp=inp, players=Player).run, daemon=True).start()
assert dialling.wait(5), "it never tried to connect"
out.sendall(b"playpause\n")
assert got.wait(0.5), "a command waited for the connection"
dialling.clear()
assert dialling.wait(6), "it did not try again after a refusal"
print("bridge: ok")
