import QtQuick
import "../../shell-plugin"

// The centre widget: centred left to right, a little above the middle so it
// clears the record in the bottom left corner. Takes the pointer only on the
// cover.
DeskWindow {
  id: w
  width: view.implicitWidth
  height: view.implicitHeight
  x: screen.virtualX + Math.round((screen.width - width) / 2)
  y: screen.virtualY + Math.max(0, Math.round(screen.height / 2 - 35 - height / 2))
  hit: view.hitItem

  CenterView { id: view; anchors.fill: parent; desk: w.desk }
}
