"""Keeps the widget windows where a desktop widget belongs, on each system.

Qt's window flags (DeskWindow.qml) already ask for a frameless see-through
window under the others ("bottom") or over them ("top", the music frame).
This adds what the flags can't do:

- Windows: a bottom window still comes up when clicked; a native event filter
  pushes it back under every other window whenever its place changes.
- macOS: the flag is ignored there, so the window's level is set just above
  the desktop icons, on every Space.
- Linux (X11): the flag is enough. Wayland has no "under the windows" for
  ordinary apps (the Omarchy shell plugin does it with layer-shell instead).

And on every system: a bottom window lets the pointer through to the desktop
except over its `hit` item (the centre widget's cover), checked 20 times a
second against the pointer.
"""
import ctypes
import sys

from PySide6.QtCore import QAbstractNativeEventFilter, QCoreApplication, QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QCursor


class Layer:
    def __init__(self):
        self.hits = {}                   # window -> [hit item, letting the pointer through now]
        self.timer = QTimer()
        self.timer.setInterval(50)
        self.timer.timeout.connect(self.track)
        self.timer.start()
        if sys.platform == "win32":
            self.filter = _KeepBottom()
            QCoreApplication.instance().installNativeEventFilter(self.filter)
        elif sys.platform == "darwin":
            _mac_accessory()

    def place(self, win, kind, hit):
        """Called each time a widget window shows."""
        if sys.platform == "win32" and kind == "bottom":
            self.filter.add(int(win.winId()))
        elif sys.platform == "darwin":
            _mac_level(win, kind)
        if hit is not None:
            self.hits[win] = [hit, None]
            self.track()
        else:
            self.hits.pop(win, None)

    def track(self):
        pos = QPointF(QCursor.pos())
        for win, entry in list(self.hits.items()):
            try:
                if not win.isVisible():
                    continue
                hit = entry[0]                # a QQuickItem seen as QObject: QML's own calls
                inside = QRectF(hit.mapToGlobal(0, 0),
                                hit.mapToGlobal(hit.property("width"), hit.property("height"))).contains(pos)
            except RuntimeError:             # the window went with its screen
                del self.hits[win]
                continue
            through = not inside
            if entry[1] != through:
                entry[1] = through
                win.setFlag(Qt.WindowTransparentForInput, through)
                if sys.platform == "darwin":
                    _mac_level(win, "bottom")   # Qt resets the level on a flag change


# ------------------------------------------------------------------ Windows
WM_WINDOWPOSCHANGING = 0x0046
HWND_BOTTOM = 1
SWP_NOSIZE, SWP_NOMOVE, SWP_NOZORDER, SWP_NOACTIVATE = 0x1, 0x2, 0x4, 0x10


class _WINDOWPOS(ctypes.Structure):
    _fields_ = [("hwnd", ctypes.c_void_p), ("hwndInsertAfter", ctypes.c_void_p),
                ("x", ctypes.c_int), ("y", ctypes.c_int), ("cx", ctypes.c_int), ("cy", ctypes.c_int),
                ("flags", ctypes.c_uint)]


class _MSG(ctypes.Structure):
    _fields_ = [("hwnd", ctypes.c_void_p), ("message", ctypes.c_uint),
                ("wParam", ctypes.c_size_t), ("lParam", ctypes.c_ssize_t),
                ("time", ctypes.c_uint), ("x", ctypes.c_long), ("y", ctypes.c_long)]


class _KeepBottom(QAbstractNativeEventFilter):
    """Every time Windows is about to move one of our bottom windows in the
    stack (a click raises it), the move is turned into "to the bottom"."""

    def __init__(self):
        super().__init__()
        self.hwnds = set()

    def add(self, hwnd):
        self.hwnds.add(hwnd)
        ctypes.windll.user32.SetWindowPos(ctypes.c_void_p(hwnd), ctypes.c_void_p(HWND_BOTTOM), 0, 0, 0, 0,
                                          SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)

    def nativeEventFilter(self, event_type, message):
        if bytes(event_type) == b"windows_generic_MSG":
            msg = _MSG.from_address(int(message))
            if msg.message == WM_WINDOWPOSCHANGING and msg.hwnd in self.hwnds:
                pos = _WINDOWPOS.from_address(msg.lParam)
                pos.hwndInsertAfter = HWND_BOTTOM
                pos.flags &= ~SWP_NOZORDER
        return False, 0


# -------------------------------------------------------------------- macOS
kCGDesktopIconWindowLevelKey = 18
NSWindowCollectionBehaviorCanJoinAllSpaces = 1 << 0
NSWindowCollectionBehaviorStationary = 1 << 4
NSWindowCollectionBehaviorIgnoresCycle = 1 << 6


def _mac_accessory():
    """No Dock icon and no menu bar: the app lives in the menu bar's tray."""
    import objc
    objc.lookUpClass("NSApplication").sharedApplication().setActivationPolicy_(1)


def _mac_level(win, kind):
    import objc
    nswin = objc.objc_object(c_void_p=int(win.winId())).window()
    if nswin is None:
        return
    if kind == "bottom":
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        cg.CGWindowLevelForKey.restype = ctypes.c_int32
        nswin.setLevel_(cg.CGWindowLevelForKey(kCGDesktopIconWindowLevelKey) + 1)
    nswin.setCollectionBehavior_(NSWindowCollectionBehaviorCanJoinAllSpaces
                                 | NSWindowCollectionBehaviorStationary
                                 | NSWindowCollectionBehaviorIgnoresCycle)
