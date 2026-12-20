import QtQuick
import QtQuick.Window
import "../../shell-plugin"

// The tray icon's popup: the playing song with its controls, then the
// settings (widgets, frame, each effect on/off and its colour) and Quit.
// Opened by main.py next to the tray icon; closes when it loses focus.
Window {
  id: w

  property var desk: null

  // effect name -> label, in the order the Omarchy bar widget lists them
  readonly property var effects: [["rays", "Rays"], ["spin", "Turning rays"], ["halo", "Halo"],
                                  ["breathe", "Breathing cover"], ["rings", "Bass rings"],
                                  ["sparks", "Sparks"], ["aura", "Colour aura"], ["frame", "Music frame colour"]]
  // the colours an effect can take besides the cover's (as in the bar widget)
  readonly property var swatches: ["#ffffff", "#f5c451", "#ff8a3c", "#ff4d5e", "#ff5fd2",
                                   "#a66bff", "#4d8dff", "#3ce0e0", "#5ee07a"]
  readonly property color ink: "#f4f4f7"
  readonly property color dim: "#9a9db0"
  readonly property color line: Qt.rgba(1, 1, 1, 0.08)
  readonly property color accent: desk ? desk.gold : "#f5c451"

  width: 320
  height: body.implicitHeight + 24
  color: "transparent"
  flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
  onActiveChanged: if (!active) visible = false

  // Shown next to the tray icon `icon` (screen rect), inside the screen.
  function openAt(icon, area) {
    var x = icon.x + icon.width / 2 - width / 2
    // a tray at the bottom (Windows) opens upwards, a menu bar at the top (macOS) downwards
    var y = icon.y > area.y + area.height / 2 ? icon.y - height - 8 : icon.y + icon.height + 8
    w.x = Math.max(area.x + 8, Math.min(area.x + area.width - width - 8, x))
    w.y = Math.max(area.y + 8, Math.min(area.y + area.height - height - 8, y))
    w.show()
    w.raise()
    w.requestActivate()
  }

  function fmt(ms) {
    var t = Math.max(0, Math.floor(ms / 1000)), s = t % 60
    return Math.floor(t / 60) + ":" + (s < 10 ? "0" : "") + s
  }

  component Label: Text {
    color: w.ink
    font.pixelSize: 13
    elide: Text.ElideRight
    textFormat: Text.PlainText
  }

  // a row with a label and an on/off switch
  component Toggle: Item {
    id: tg
    property string text
    property bool on
    signal toggled(bool on)
    width: parent ? parent.width : 0
    height: 30
    Label { anchors.verticalCenter: parent.verticalCenter; text: tg.text; width: parent.width - 50 }
    Rectangle {
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      width: 34; height: 18; radius: 9
      color: tg.on ? w.accent : Qt.rgba(1, 1, 1, 0.15)
      Behavior on color { ColorAnimation { duration: 120 } }
      Rectangle {
        width: 14; height: 14; radius: 7; y: 2
        x: tg.on ? parent.width - width - 2 : 2
        color: "white"
        Behavior on x { NumberAnimation { duration: 120 } }
      }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tg.toggled(!tg.on) }
  }

  component Button: Rectangle {
    id: bt
    property string glyph
    property real size: 18
    signal clicked()
    width: 40; height: 40; radius: 20
    color: area.containsMouse ? Qt.rgba(1, 1, 1, 0.1) : "transparent"
    Text { anchors.centerIn: parent; text: bt.glyph; color: w.ink; font.pixelSize: bt.size }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bt.clicked() }
  }

  Rectangle {
    anchors.fill: parent
    radius: 14
    color: "#1a1b23"
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.1)

    Column {
      id: body
      x: 16; y: 12
      width: parent.width - 32
      spacing: 8

      // ----------------------------------------------------- the song
      Row {
        width: parent.width
        spacing: 12
        RoundCover { width: 56; height: 56; path: w.desk ? w.desk.cover : ""; tint: w.accent; decodeSize: 128 }
        Column {
          width: parent.width - 68
          anchors.verticalCenter: parent.verticalCenter
          Label {
            width: parent.width
            font.bold: true
            font.pixelSize: 14
            text: w.desk && w.desk.connected ? (w.desk.title || "—") : "No player"
          }
          Label {
            width: parent.width
            color: w.dim
            text: w.desk && w.desk.connected ? w.desk.artist
                  : "Open MusicBee (with MusicBee Remote) or play music"
          }
        }
      }

      // progress: click to jump there
      Item {
        width: parent.width
        height: 22
        visible: !!w.desk && w.desk.connected && w.desk.total > 0
        Rectangle {
          id: track
          y: 4; width: parent.width; height: 4; radius: 2
          color: Qt.rgba(1, 1, 1, 0.15)
          Rectangle {
            height: parent.height; radius: 2; color: w.accent
            width: w.desk && w.desk.total > 0 ? parent.width * Math.min(1, w.desk.pos / w.desk.total) : 0
          }
        }
        Text { anchors.left: parent.left; anchors.bottom: parent.bottom; color: w.dim; font.pixelSize: 10; text: w.desk ? w.fmt(w.desk.pos) : "" }
        Text { anchors.right: parent.right; anchors.bottom: parent.bottom; color: w.dim; font.pixelSize: 10; text: w.desk ? w.fmt(w.desk.total) : "" }
        MouseArea {
          anchors.fill: track; anchors.margins: -6
          cursorShape: Qt.PointingHandCursor
          onClicked: function(m) { w.desk.seek(w.desk.total * Math.max(0, Math.min(1, (m.x - 6) / track.width))) }
        }
      }

      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 16
        visible: !!w.desk && w.desk.connected
        Button { glyph: "󰒮"; onClicked: w.desk.send("previous") }
        Button { glyph: w.desk && w.desk.playing ? "󰏤" : "󰐊"; size: 22; onClicked: w.desk.send("playpause") }
        Button { glyph: "󰒭"; onClicked: w.desk.send("next") }
      }

      // MusicBee seen only through the system's media controls: no queue,
      // covers or volume until its Remote plugin is in
      Rectangle {
        width: parent.width
        height: hint.implicitHeight + 16
        radius: 8
        color: Qt.rgba(1, 1, 1, 0.06)
        visible: !!w.desk && w.desk.source === "other" && w.desk.app.indexOf("musicbee") >= 0
        Text {
          id: hint
          x: 10; y: 8
          width: parent.width - 20
          wrapMode: Text.Wrap
          color: w.ink
          font.pixelSize: 12
          textFormat: Text.StyledText
          linkColor: w.accent
          text: "For MusicBee's song list, covers and volume, add its <b>MusicBee Remote</b> plugin: "
                + "<a href=\"https://mbrc.kelsos.net\">download it</a>, then in MusicBee: "
                + "Edit → Preferences → Plugins → Add Plugin, and restart MusicBee."
          onLinkActivated: function(link) { Qt.openUrlExternally(link) }
          MouseArea { anchors.fill: parent; acceptedButtons: Qt.NoButton; cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
        }
      }

      Rectangle { width: parent.width; height: 1; color: w.line }

      // ----------------------------------------------------- settings
      Toggle { text: "Show on the desktop"; on: backend.enabled; onToggled: function(on) { backend.enabled = on } }
      Toggle { text: "Music frame round the screen"; on: backend.frame; onToggled: function(on) { backend.frame = on } }

      Rectangle { width: parent.width; height: 1; color: w.line }
      Label { text: "Effects"; color: w.dim; font.pixelSize: 11 }

      Repeater {
        model: w.effects
        delegate: Item {
          id: fxRow
          required property var modelData
          readonly property string name: modelData[0]
          // the frame has no on/off here (it has its own above), only a colour
          readonly property bool hasSwitch: name !== "frame"
          readonly property bool on: !backend.fx || backend.fx[name] !== false
          readonly property string colour: backend.fx && backend.fx["color_" + name] ? backend.fx["color_" + name] : ""
          width: body.width
          height: 28

          // the colour: the cover's (ringed dot) or one of the swatches; a click
          // goes on to the next
          Rectangle {
            id: dot
            anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16; radius: 8
            color: fxRow.colour || w.accent
            border.width: fxRow.colour ? 0 : 2
            border.color: "white"
            MouseArea {
              anchors.fill: parent; anchors.margins: -6
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                var i = w.swatches.indexOf(fxRow.colour)       // -1: the cover's
                backend.setEffectColor(fxRow.name, i + 1 < w.swatches.length ? w.swatches[i + 1] : "")
              }
            }
          }
          Label {
            anchors { left: dot.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: fxRow.modelData[1]
            opacity: fxRow.on || !fxRow.hasSwitch ? 1 : 0.5
          }
          Rectangle {
            visible: fxRow.hasSwitch
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: 34; height: 18; radius: 9
            color: fxRow.on ? w.accent : Qt.rgba(1, 1, 1, 0.15)
            Rectangle {
              width: 14; height: 14; radius: 7; y: 2
              x: fxRow.on ? parent.width - width - 2 : 2
              color: "white"
            }
            MouseArea {
              anchors.fill: parent; anchors.margins: -6
              cursorShape: Qt.PointingHandCursor
              onClicked: backend.setEffect(fxRow.name, !fxRow.on)
            }
          }
        }
      }

      Rectangle { width: parent.width; height: 1; color: w.line }
      Item {
        width: parent.width
        height: 28
        Label { anchors.verticalCenter: parent.verticalCenter; text: "Quit Music Desktop"; color: w.dim }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Qt.quit() }
      }
    }
  }
}
