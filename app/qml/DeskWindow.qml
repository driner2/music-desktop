import QtQuick
import QtQuick.Window

// A frameless, see-through window for one widget. desktop_layer.py keeps a
// "bottom" one on the desktop under the other windows, and lets the pointer
// through it except over `hit` (null: the whole window takes it). A "top" one
// floats over everything and never takes the pointer (the music frame).
Window {
  id: w

  property var desk: null
  property bool on: false
  property string kind: "bottom"
  property Item hit: null

  color: "transparent"
  visible: !!desk && on
  // Qt.Tool keeps it off the taskbar; on macOS it would hide whenever the app
  // is in the background, which is always
  flags: Qt.FramelessWindowHint | Qt.NoDropShadowWindowHint
         | (Qt.platform.os === "osx" ? 0 : Qt.Tool)
         | (kind === "top" ? Qt.WindowStaysOnTopHint | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
                           : Qt.WindowStaysOnBottomHint)
  onVisibleChanged: if (visible) backend.place(w, kind, hit)
}
