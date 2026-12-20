pragma Singleton
import QtQuick

// Stands in for the Omarchy shell's Style singleton, so the shared widget
// views (shell-plugin/*View.qml) load outside Omarchy: only what they use.
QtObject {
  // the system's UI font; the icon glyphs come from fonts/icons.ttf, a
  // fallback family that main.py registers
  readonly property QtObject font: QtObject { property string family: Qt.application.font.family }
  function duration(ms) { return ms }
}
