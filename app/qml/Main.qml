import QtQml
import QtQuick
import "../../shell-plugin"

// The standalone app's root: the shared widget model, fed by `backend`
// (main.py) instead of the Omarchy shell, and the three widgets on every
// screen.
DeskModel {
  id: root

  Binding { target: root; property: "enabled"; value: backend.enabled }
  Binding { target: root; property: "frame"; value: backend.frame }
  Binding { target: root; property: "fx"; value: backend.fx }
  // listen to the sound only while it moves something
  Binding { target: backend; property: "listening"; value: root.shown && root.playing }

  onFrameRequested: function(on) { backend.frame = on }
  onCommand: function(line) { backend.send(line) }
  Connections {
    target: backend
    function onLine(line) { root.apply(line) }
    function onLevels(line) { root.applyLevels(line) }
  }

  // the tray icon's popup
  Panel { id: panel; desk: root }
  Connections {
    target: backend
    function onPanelRequested(icon, area) { panel.openAt(icon, area) }
  }

  Instantiator {
    model: Qt.application.screens

    delegate: QtObject {
      id: per
      required property var modelData

      // The record appears a moment after the centre widget, so it stacks
      // above it where the two meet.
      property bool miniOn: false
      readonly property bool centerOn: root.shown
      onCenterOnChanged: {
        if (per.centerOn) miniDelay.restart()
        else { miniDelay.stop(); per.miniOn = false }
      }
      Component.onCompleted: if (per.centerOn) miniDelay.restart()
      property Timer miniDelay: Timer { interval: 250; onTriggered: per.miniOn = per.centerOn }

      property var center: CenterWin { screen: per.modelData; desk: root; on: per.centerOn }
      property var mini: MiniWin { screen: per.modelData; desk: root; on: per.miniOn }
      property var frameWin: FrameWin { screen: per.modelData; desk: root; on: root.frame && root.shown && root.playing }
    }
  }
}
