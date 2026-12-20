import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// The record widget's layer window (the widget itself is MiniView.qml).
PanelWindow {
  id: win

  property var desk: null
  // Mapped just after the centre widget, so it stacks above it where they meet.
  // set per screen by Desktop.qml
  property bool on: false
  visible: !!desk && on && !desk.restacking
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-mini"
  WlrLayershell.layer: WlrLayer.Bottom
  // The keyboard comes here only while the pointer is on the song list, so a
  // typed letter can find an artist (see typeAhead in MiniView.qml)
  WlrLayershell.keyboardFocus: view.listHovered && win.visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Normal
  anchors { left: true; bottom: true }
  margins { left: 0; bottom: 16 }
  implicitWidth: view.implicitWidth
  implicitHeight: view.implicitHeight
  mask: Region { item: view.yielding ? nothing : view.hitItem }

  // ------------------------------------- stepping aside for quick settings
  // The quick-settings widget (mikhail.bluetooth-desktop) opens its card on
  // the same left edge and the same layer, and this window can end up above
  // it: then it hides the bottom of the card and takes the pointer, which
  // closes the card. While an open card reaches down to here, this fades out
  // and lets the pointer through. That widget writes where its card is.
  property var quickCard: null
  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/mikhail-quick-settings-card.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { win.quickCard = JSON.parse(text())[win.screen ? win.screen.name : ""] || null }
      catch (e) { win.quickCard = null }
    }
    onLoadFailed: win.quickCard = null
  }
  Item { id: nothing; width: 0; height: 0 }

  MiniView {
    id: view
    anchors.fill: parent
    desk: win.desk
    yielding: !!win.quickCard
      && win.quickCard.left < view.implicitWidth
      && win.quickCard.bottomGap < win.margins.bottom + view.implicitHeight
  }
}
