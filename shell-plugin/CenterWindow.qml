import QtQuick
import Quickshell
import Quickshell.Wayland

// The centre widget's layer window (the widget itself is CenterView.qml).
PanelWindow {
  id: win

  property var desk: null
  // set per screen by Desktop.qml
  property bool on: false
  visible: !!desk && on && !desk.restacking
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-center"
  WlrLayershell.layer: WlrLayer.Bottom
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  // Centred left to right, and a little above the middle so it clears the
  // record widget in the bottom left corner.
  anchors.top: true
  margins.top: Math.max(0, Math.round((screen ? screen.height : 800) / 2 - 35 - implicitHeight / 2))
  implicitWidth: view.implicitWidth
  implicitHeight: view.implicitHeight
  mask: Region { item: view.hitItem }

  CenterView { id: view; anchors.fill: parent; desk: win.desk }
}
