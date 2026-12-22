"""Music Desktop as a standalone app, for Windows, macOS and Linux.

The same widgets as the Omarchy shell plugin (the views in shell-plugin/ are
shared), hosted by plain Qt instead of the shell:

  bridge.py (a thread here)  ──JSON lines──▶ backend.line  ─▶ Main.qml (DeskModel)
  levels.py (loopback audio) ──levels────▶ backend.levels ─▶ the rays, the frame
  tray icon ─▶ on/off, the frame, the effects (kept with QSettings)

Run from the repo: app/.venv/bin/python app/main.py (see app/README.md).
"""
import faulthandler
import multiprocessing
import json
import os
import socket
import sys
import threading

# where the shared files are: the repo, or the bundle PyInstaller unpacks
BASE = getattr(sys, "_MEIPASS", os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(BASE, "shell-plugin"))

from PySide6.QtCore import QObject, QRect, QSettings, QStandardPaths, QUrl, Property, Signal, Slot, qInstallMessageHandler
from PySide6.QtGui import QColor, QFont, QFontDatabase, QGuiApplication, QIcon, QPainter, QPixmap
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtWidgets import QApplication, QSystemTrayIcon

APP = "Music Desktop"


def setup_log():
    """Everything the app and Qt say goes to log.txt in the app's data folder:
    a windowed build has no console, and a crash would leave no trace."""
    folder = QStandardPaths.writableLocation(QStandardPaths.AppDataLocation)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, "log.txt")
    sys.stdout = sys.stderr = open(path, "w", buffering=1, encoding="utf-8")
    qInstallMessageHandler(lambda mode, context, message: print(message))
    faulthandler.enable(sys.stderr)          # a native crash leaves its trace here too
    print(APP, "starting;", sys.platform, "; log:", path)
    return path


def setup_env():
    """Before bridge.py is imported: its cache folder, ffmpeg, and web
    certificates, from the app's own copies."""
    cache = QStandardPaths.writableLocation(QStandardPaths.CacheLocation)
    os.makedirs(cache, exist_ok=True)
    os.environ.setdefault("MUSIC_DESKTOP_CACHE", cache)
    try:
        import imageio_ffmpeg
        os.environ.setdefault("MUSIC_DESKTOP_FFMPEG", imageio_ffmpeg.get_ffmpeg_exe())
    except Exception:                        # then ffmpeg on the PATH, if any
        pass
    try:
        import certifi                       # macOS Pythons carry no certificates of their own
        os.environ.setdefault("SSL_CERT_FILE", certifi.where())
    except ImportError:
        pass


class Backend(QObject):
    """What Main.qml sees as `backend`."""

    line = Signal(str)
    levels = Signal(str)
    enabledChanged = Signal()
    frameChanged = Signal()
    fxChanged = Signal()
    listeningChanged = Signal()
    panelRequested = Signal(QRect, QRect)   # the tray icon, the screen area round it

    def __init__(self):
        super().__init__()
        import bridge, desktop_layer, levels, players
        self.settings = QSettings()
        self._enabled = self.settings.value("enabled", True, bool)
        self._frame = self.settings.value("frame", False, bool)
        try:
            fx = json.loads(self.settings.value("effects", "{}", str))
            self._fx = fx if isinstance(fx, dict) else {}
        except ValueError:
            self._fx = {}
        self._listening = False
        self.layer = desktop_layer.Layer()
        self.audio = levels.Levels(self.levels.emit)
        if os.environ.get("MUSIC_DESKTOP_LISTEN"):   # CI: listen without music playing
            self.audio.set_running(True)
        # commands go to the bridge's thread over a socket pair, which its
        # select() loop waits on
        self.cmd_out, cmd_in = socket.socketpair()
        self._player = None
        self.line.connect(self.note_player)
        b = bridge.Bridge(out=self.line.emit, inp=cmd_in, players=players.for_platform())
        # started once the QML listens: a paused player reports only once
        self.start = threading.Thread(target=b.run, daemon=True).start

    def note_player(self, line):
        """Logs each change of the player followed (or that there is none)."""
        d = json.loads(line)
        player = d.get("app") or "none (open MusicBee with MusicBee Remote, or play something)"
        if player != self._player:
            self._player = player
            print("player:", player)

    def get_enabled(self):
        return self._enabled

    def set_enabled(self, on):
        if on != self._enabled:
            self._enabled = on
            self.settings.setValue("enabled", on)
            self.enabledChanged.emit()

    enabled = Property(bool, get_enabled, set_enabled, notify=enabledChanged)

    def get_frame(self):
        return self._frame

    def set_frame(self, on):
        if on != self._frame:
            self._frame = on
            self.settings.setValue("frame", on)
            self.frameChanged.emit()

    frame = Property(bool, get_frame, set_frame, notify=frameChanged)

    def get_fx(self):
        return self._fx

    fx = Property("QVariantMap", get_fx, notify=fxChanged)

    @Slot(str, bool)
    def setEffect(self, name, on):
        self.change_fx(name, None if on else False)    # a missing name means on

    @Slot(str, str)
    def setEffectColor(self, name, color):
        self.change_fx("color_" + name, color or None)  # none: the cover's

    def change_fx(self, key, value):
        fx = dict(self._fx)
        if value is None:
            fx.pop(key, None)
        else:
            fx[key] = value
        self._fx = fx
        self.settings.setValue("effects", json.dumps(fx))
        self.fxChanged.emit()

    def get_listening(self):
        return self._listening

    def set_listening(self, on):
        if on != self._listening:
            self._listening = on
            self.audio.set_running(on)
            self.listeningChanged.emit()

    listening = Property(bool, get_listening, set_listening, notify=listeningChanged)

    @Slot(str)
    def send(self, line):
        self.cmd_out.sendall((line + "\n").encode())

    @Slot(QObject, str, QObject)
    def place(self, win, kind, hit):
        self.layer.place(win, kind, hit)

    @Slot(str, result=QRect)
    def available(self, name):
        """The screen's area without the taskbar, dock or panels."""
        screens = QGuiApplication.screens()
        s = next((s for s in screens if s.name() == name), QGuiApplication.primaryScreen())
        return s.availableGeometry()


def tray_icon():
    """A gold record: no image file to ship."""
    pix = QPixmap(64, 64)
    pix.fill(QColor(0, 0, 0, 0))
    p = QPainter(pix)
    p.setRenderHint(QPainter.Antialiasing)
    p.setPen(QColor(0, 0, 0, 0))
    p.setBrush(QColor("#f5c451"))
    p.drawEllipse(4, 4, 56, 56)
    p.setBrush(QColor("#1a1b23"))
    p.drawEllipse(24, 24, 16, 16)
    p.end()
    return QIcon(pix)


def make_tray(backend):
    """The tray icon; a click (either button) opens the popup (Panel.qml)."""
    tray = QSystemTrayIcon(tray_icon())
    tray.setToolTip(APP)

    def open_panel(_reason):
        icon = tray.geometry()
        screen = QGuiApplication.screenAt(icon.center()) or QGuiApplication.primaryScreen()
        backend.panelRequested.emit(icon, screen.availableGeometry())
    tray.activated.connect(open_panel)
    tray.show()
    # the first time: say where it is, since nothing shows until music plays
    settings = QSettings()
    if not settings.value("greeted", False, bool):
        settings.setValue("greeted", True)
        tray.showMessage(APP, "Running here in the tray. The widgets appear on the desktop "
                              "while music plays; click this icon for the player and settings.")
    return tray


def main():
    multiprocessing.freeze_support()     # the audio listener's child process (levels.py)
    app = QApplication(sys.argv)
    app.setApplicationName(APP)
    app.setOrganizationName("music-desktop")
    app.setQuitOnLastWindowClosed(False)
    log = setup_log()
    setup_env()

    # the play/pause/note icons: the UI font falls back to them for glyphs it lacks
    fid = QFontDatabase.addApplicationFont(os.path.join(BASE, "app", "fonts", "icons.ttf"))
    for family in QFontDatabase.applicationFontFamilies(fid):
        QFont.insertSubstitution(app.font().family(), family)

    backend = Backend()
    engine = QQmlApplicationEngine()
    engine.addImportPath(os.path.join(BASE, "app", "qml"))
    engine.rootContext().setContextProperty("backend", backend)
    engine.load(QUrl.fromLocalFile(os.path.join(BASE, "app", "qml", "Main.qml")))
    if not engine.rootObjects():
        print("The widgets' QML failed to load (see above)")
        sys.exit(1)
    backend.start()
    tray = make_tray(backend)  # noqa: F841 (kept alive)
    print("running; the log is", log)
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
