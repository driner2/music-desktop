import QtQuick
import "../../shell-plugin"

// The record and the song list, in the bottom left corner above the taskbar
// or dock.
DeskWindow {
  id: w
  readonly property rect area: backend.available(screen ? screen.name : "")
  width: view.implicitWidth
  height: view.implicitHeight
  x: area.x
  y: area.y + area.height - 16 - height

  MiniView { id: view; anchors.fill: parent; desk: w.desk }

  // the keyboard comes here while the pointer is on the song list, so a typed
  // letter finds an artist
  Connections {
    target: view
    function onListHoveredChanged() { if (view.listHovered) w.requestActivate() }
  }
}
