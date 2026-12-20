import QtQuick
import "../../shell-plugin"

// The music frame round the screen, over the windows, click-through.
DeskWindow {
  id: w
  kind: "top"
  x: screen.virtualX
  y: screen.virtualY
  width: screen.width
  // a pixel short: Windows takes a topmost window covering the whole screen
  // for a full-screen app and hides the taskbar
  height: screen.height - 1

  FrameView { anchors.fill: parent; desk: w.desk; live: w.visible }
}
