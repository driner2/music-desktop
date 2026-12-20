import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons

// MusicBee desktop mode (service). When turned on, two layer windows per
// screen, on the desktop under the windows:
//   - MiniWindow:   bottom left, the playing cover spinning like a record
//                   (click: play/pause), the 3 previous and 3 next songs on
//                   gold rays to its right (cover, name, artist)
//   - CenterWindow: centre, the playing cover with gold rays that follow the
//                   music (levels from cava). Wheel: MusicBee volume (2 % a
//                   notch). Click: the screen frame on/off.
//   - FrameWindow:  bars round the screen edges that follow the music, in the
//                   cover's colours, above the windows (click-through). Kept
//                   in ~/.local/state/mikhail.musicbee-desktop/frame.
//                   omarchy-shell mikhail.musicbee-desktop frame on|off|toggle
// Turn on/off:  omarchy-shell mikhail.musicbee-desktop toggle   (Super+Alt+M)
// The choice is kept in ~/.local/state/mikhail.musicbee-desktop/enabled.
// While off, nothing runs. While on, the widgets hide if MusicBee is closed.
// "Hide when windows are open" (on unless ~/.local/state/mikhail.musicbee-desktop/hide-on-windows
// says 0; MusicBee's View menu writes it too): on a screen whose workspace has
// a window the widgets hide, and they come back once its last window closes.
//   omarchy-shell mikhail.musicbee-desktop hideOnWindows on|off|toggle
DeskModel {
  id: root

  property var shell: null

  // A live wallpaper (ascii-wall) suspends the shell's wallpaper, and the
  // shell then opens a clear full-screen click layer on the bottom layer.
  // Mapped after our windows, it sits above them and eats their clicks.
  // ascii-wall then calls `restack` (IPC), and our windows are shut and
  // reopened, which puts them back on top.
  property bool restacking: false
  Timer { id: restackStart; interval: 10; onTriggered: { root.restacking = true; restackEnd.restart() } }
  Timer { id: restackEnd; interval: 80; onTriggered: root.restacking = false }
  property var manifest: null

  function localPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  // ------------------------------------------------------------------ mode
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/mikhail.musicbee-desktop"
  function setEnabled(on) {
    root.enabled = on
    saveState.command = ["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/enabled\"", "sh", root.stateDir, on ? "1" : "0"]
    saveState.running = true
  }

  Process { id: saveState }

  FileView {
    path: root.stateDir + "/enabled"
    printErrors: false
    // MusicBee's View > Desktop Mode (mb_DesktopMode.dll) writes this file
    // too, so follow its changes.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.enabled = text().trim() === "1"
  }

  property bool hideOnWindows: true

  function setHideOnWindows(on) {
    root.hideOnWindows = on
    saveHide.command = ["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/hide-on-windows\"", "sh", root.stateDir, on ? "1" : "0"]
    saveHide.running = true
  }

  Process { id: saveHide }

  // the music frame round the screen (off unless the file says 1)
  onFrameRequested: function(on) {
    saveFrame.command = ["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/frame\"", "sh", root.stateDir, on ? "1" : "0"]
    saveFrame.running = true
  }

  Process { id: saveFrame }

  FileView {
    path: root.stateDir + "/frame"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.frame = text().trim() === "1"
  }

  FileView {
    path: root.stateDir + "/effects.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try { var d = JSON.parse(text()); root.fx = d && typeof d === "object" ? d : {} }
      catch (e) { root.fx = {} }
    }
    onLoadFailed: root.fx = {}
  }

  FileView {
    path: root.stateDir + "/hide-on-windows"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    // a missing file means on
    onLoaded: root.hideOnWindows = text().trim() !== "0"
  }

  ShellIpc {
    target: "mikhail.musicbee-desktop"
    function restack(): string { restackStart.restart(); return "ok" }

    function hideOnWindows(state: string): string {
      if (state === "on") root.setHideOnWindows(true)
      else if (state === "off") root.setHideOnWindows(false)
      else if (state === "toggle") root.setHideOnWindows(!root.hideOnWindows)
      return root.hideOnWindows ? "on" : "off"
    }

    function frame(state: string): string {
      if (state === "on") root.setFrame(true)
      else if (state === "off") root.setFrame(false)
      else if (state === "toggle") root.setFrame(!root.frame)
      return root.frame ? "on" : "off"
    }

    function toggle(): void { root.setEnabled(!root.enabled) }
    function show(): void { root.setEnabled(true) }
    function hide(): void { root.setEnabled(false) }
    function status(): string { return root.enabled ? "on" : "off" }
  }

  onCommand: function(line) {
    if (bridge.running) bridge.write(line + "\n")
  }

  Process {
    id: bridge
    command: ["python3", "-I", root.localPath("bridge.py")]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) { root.apply(line) }
    }
    onRunningChanged: if (!running) root.connected = false
  }

  Process {
    id: cava
    command: ["cava", "-p", root.localPath("cava.conf")]
    stdout: SplitParser {
      onRead: function(line) { root.applyLevels(line) }
    }
    onRunningChanged: if (!running) root.levels = []
  }

  // Starts and stops the helpers to match the mode, and restarts one that
  // died (or cava installed after the mode was turned on).
  function sync() {
    if (bridge.running !== root.enabled) bridge.running = root.enabled
    var wantCava = root.enabled && root.connected && root.playing
    if (cava.running !== wantCava) cava.running = wantCava
  }
  onEnabledChanged: sync()
  onConnectedChanged: sync()
  onPlayingChanged: sync()
  Timer { interval: 3000; repeat: true; running: root.enabled; onTriggered: root.sync() }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      Scope {
        id: perScreen
        required property var modelData

        // Whether the workspace showing on this screen has a window. One
        // minimized to the dock waits on a workspace of its own, and a
        // special workspace (scratchpad) is not the one showing.
        readonly property var monitor: Hyprland.monitorFor(perScreen.modelData)
        readonly property int workspaceId: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
        readonly property bool occupied: {
          var toplevels = Hyprland.toplevels.values
          for (var i = 0; i < toplevels.length; i++) {
            var t = toplevels[i]
            // the music player's own window does not count
            var app = t.wayland ? String(t.wayland.appId).toLowerCase() : ""
            if (t.workspace && t.workspace.id === perScreen.workspaceId && !(app && app === root.app)) return true
          }
          return false
        }
        readonly property bool centerOn: root.shown && !(root.hideOnWindows && perScreen.occupied)

        // The record panel appears a moment after the centre widget: layers
        // on the same level stack in the order they appear, and where the two
        // meet the panel has to be on top.
        property bool miniOn: false
        onCenterOnChanged: {
          if (perScreen.centerOn) miniDelay.restart()
          else { miniDelay.stop(); perScreen.miniOn = false }
        }
        Component.onCompleted: if (perScreen.centerOn) miniDelay.restart()
        Timer { id: miniDelay; interval: 250; onTriggered: perScreen.miniOn = perScreen.centerOn }

        CenterWindow { screen: perScreen.modelData; desk: root; on: perScreen.centerOn }
        MiniWindow { screen: perScreen.modelData; desk: root; on: perScreen.miniOn }
        FrameWindow { screen: perScreen.modelData; desk: root; on: root.frame && root.shown && root.playing }
      }
    }
  }
}
