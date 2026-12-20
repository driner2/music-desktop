import QtQuick
import Quickshell
import Quickshell.Wayland

// The music frame's layer window (the frame itself is FrameView.qml): above
// the windows but click-through.
PanelWindow {
  id: win

  property var desk: null
  property bool on: false

  visible: !!desk && on
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-frame"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}

  FrameView { anchors.fill: parent; desk: win.desk; live: win.visible }
}
