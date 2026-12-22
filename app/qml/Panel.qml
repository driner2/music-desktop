import QtCore
import QtQuick
import QtQuick.Effects
import QtQuick.Window
import "I18n.js" as I18n

// The tray icon's popup, laid out like the Omarchy bar widget's
// (bar-plugin/Panel.qml): the big cover with the song, its seek bar and the
// controls; the gear swaps them for the settings (widgets, a chip per effect
// with its colour, language) and Quit. That one is made of the Omarchy
// shell's own controls, so this is a plain Qt version of it.
// Opened by main.py next to the tray icon; closes when it loses focus.
Window {
  id: w

  property var desk: null

  readonly property var fxNames: ["rays", "spin", "halo", "breathe", "rings", "sparks", "aura", "frame"]
  // effects that have a colour: the cover's ("") or one of the swatches
  readonly property var fxColored: ["rays", "halo", "rings", "sparks", "aura", "frame"]
  readonly property var swatches: ["#ffffff", "#f5c451", "#ff8a3c", "#ff4d5e", "#ff5fd2",
                                   "#a66bff", "#4d8dff", "#3ce0e0", "#5ee07a"]
  readonly property color ink: "#f4f4f7"
  readonly property color accent: desk ? desk.gold : "#f5c451"
  function tone(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  property bool showSettings: false
  property string colorFor: ""          // the effect whose colour row is open
  property bool langOpen: false
  onShowSettingsChanged: { colorFor = ""; langOpen = false }

  // ---------------------------------------------------------------- language
  Settings { id: kept; category: "panel"; property string language: "" }   // "": the system's
  readonly property string lang: {
    if (I18n.texts[kept.language]) return kept.language
    var sys = Qt.locale().name.split(/[_-]/)[0]
    return sys === "zh" ? "zh-CN" : I18n.texts[sys] ? sys : "en"
  }
  function tr(key) { return I18n.texts[w.lang][key] || I18n.texts.en[key] || key }

  // ---------------------------------------------------------------- the song
  readonly property bool connected: !!desk && desk.connected
  readonly property bool playing: connected && desk.playing
  readonly property real totalMs: connected ? desk.total : 0
  readonly property string appName: {
    var a = connected ? desk.app.replace(/\.exe$/, "") : ""
    return a === "" || a.indexOf("musicbee") >= 0 ? "MusicBee" : a.charAt(0).toUpperCase() + a.slice(1)
  }
  readonly property url coverUrl: {
    var p = connected ? desk.cover : ""
    if (!p) return ""
    // C:\a\b.jpg (Windows) -> file:///C:/a/b.jpg
    p = encodeURI(p.replace(/\\/g, "/")).replace(/#/g, "%23").replace(/\?/g, "%3F")
    return (p[0] === "/" ? "file://" : "file:///") + p
  }

  // the position runs on between the bridge's once-a-second reports
  property real posMs: 0
  property double posStamp: 0
  property double nowMs: 0
  readonly property real livePosMs: Math.min(totalMs, posMs + (playing ? Math.max(0, nowMs - posStamp) : 0))
  function markPos(ms) { posMs = ms; posStamp = Date.now(); nowMs = posStamp }
  Connections {
    target: w.desk
    function onPosChanged() { w.markPos(w.desk.pos) }
    function onPlayingChanged() { w.markPos(w.desk.pos) }
  }
  Timer { interval: 250; repeat: true; running: w.visible && w.playing; onTriggered: w.nowMs = Date.now() }

  property int skipDir: 1               // which way the cover slides on a new song
  function skip(dir) {
    if (!connected) return
    skipDir = dir
    desk.send(dir > 0 ? "next" : "previous")
  }
  function playPause() { if (connected) desk.send("playpause") }
  function seekTo(ms) {
    if (totalMs <= 0) return
    desk.seek(ms)
    markPos(desk.pos)
  }
  function fmt(ms) {
    var s = Math.max(0, Math.floor(ms / 1000)), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), r = s % 60
    return (h > 0 ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (r < 10 ? "0" : "") + r
  }

  // ----------------------------------------------------------------- effects
  function fxOn(name) { return name === "frame" ? backend.frame : !backend.fx || backend.fx[name] !== false }
  function setFx(name, on) {
    if (name === "frame") backend.frame = on
    else backend.setEffect(name, on)
  }
  function fxColor(name) {
    var c = String(backend.fx && backend.fx["color_" + name] || "").toLowerCase()
    return /^#[0-9a-f]{6}$/.test(c) ? c : ""
  }

  // ------------------------------------------------------------------ window
  property rect area: Qt.rect(0, 0, 0, 0)
  property bool upwards: true           // it grows up from a tray at the bottom
  property real edge: 0                 // the side next to the tray, which stays put
  property double closedAt: 0

  width: 328
  height: body.implicitHeight + 28
  y: Math.max(area.y + 8, Math.min(area.y + area.height - height - 8, upwards ? edge - height : edge))
  color: "transparent"
  flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
  onActiveChanged: if (!active && visible) { closedAt = Date.now(); visible = false }

  // Shown next to the tray icon `icon` (screen rect), inside the screen.
  function openAt(icon, area) {
    // the click on the icon that has just taken the focus away: it closes
    if (Date.now() - w.closedAt < 300) return
    w.showSettings = false
    w.area = area
    w.upwards = icon.y > area.y + area.height / 2
    w.edge = w.upwards ? icon.y - 8 : icon.y + icon.height + 8
    w.x = Math.max(area.x + 8, Math.min(area.x + area.width - w.width - 8, icon.x + icon.width / 2 - w.width / 2))
    if (w.desk) w.markPos(w.desk.pos)
    w.show()
    w.raise()
    w.requestActivate()
  }

  // ---------------------------------------------------------------- controls
  component Label: Text {
    color: w.ink
    font.pixelSize: 13
    textFormat: Text.PlainText
    elide: Text.ElideRight
  }

  component Hit: MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
  }

  component Gear: Canvas {
    id: gear
    property color tint: w.ink
    width: 18; height: 18
    onTintChanged: requestPaint()
    onPaint: {
      var c = getContext("2d"), r = width / 2, teeth = 8
      c.reset()
      c.fillStyle = tint
      c.beginPath()
      for (var i = 0; i < teeth; i++) {
        var a = i * 2 * Math.PI / teeth
        var pts = [[-0.24, 0.72], [-0.15, 0.98], [0.15, 0.98], [0.24, 0.72]]
        for (var k = 0; k < 4; k++) {
          var x = r + Math.cos(a + pts[k][0]) * r * pts[k][1], y = r + Math.sin(a + pts[k][0]) * r * pts[k][1]
          if (i + k === 0) c.moveTo(x, y); else c.lineTo(x, y)
        }
      }
      c.closePath()
      c.fill()
      c.globalCompositeOperation = "destination-out"
      c.beginPath()
      c.arc(r, r, r * 0.34, 0, 2 * Math.PI)
      c.fill()
    }
  }

  component Button: Rectangle {
    id: bt
    property string glyph: ""           // "": the gear
    property string label: ""           // for screen readers
    property bool bordered: false
    property color tint: w.ink
    signal clicked()
    width: bordered ? 52 : 38
    height: 38
    radius: 8
    color: w.tone(w.ink, btHit.pressed ? 0.18 : btHit.containsMouse ? 0.1 : 0)
    border.width: bordered ? 1 : 0
    border.color: w.tone(w.ink, 0.3)
    Accessible.role: Accessible.Button
    Accessible.name: label
    Text {
      visible: bt.glyph !== ""
      anchors.centerIn: parent
      text: bt.glyph
      color: bt.tint
      font.pixelSize: bt.bordered ? 24 : 19
    }
    Gear { visible: bt.glyph === ""; anchors.centerIn: parent; tint: bt.tint }
    Hit { id: btHit; onClicked: bt.clicked() }
  }

  component Toggle: Item {
    id: tg
    property string text
    property bool on
    signal toggled()
    width: parent ? parent.width : 0
    height: 32
    Accessible.role: Accessible.CheckBox
    Accessible.name: text
    Accessible.checked: on
    Label { anchors.verticalCenter: parent.verticalCenter; text: tg.text; width: parent.width - 46 }
    Rectangle {
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      width: 36; height: 20; radius: 10
      color: tg.on ? w.accent : w.tone(w.ink, 0.15)
      Behavior on color { ColorAnimation { duration: 140 } }
      Rectangle {
        width: 14; height: 14; radius: 7; y: 3
        x: tg.on ? parent.width - width - 3 : 3
        color: tg.on ? "#1a1b23" : w.ink
        Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
      }
    }
    Hit { onClicked: tg.toggled() }
  }

  component Art: Image {
    anchors.fill: parent
    sourceSize: Qt.size(600, 600)
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    mipmap: true
    visible: false
  }

  // The big cover. Two images take turns: the new cover loads into the back
  // one while the front one keeps showing, then they slide by like a list.
  component Cover: Item {
    id: cv
    property bool frontA: true
    property bool pending: false
    property int dir: 1
    property real slide: 0              // 0 the old one in place .. 1 the new one
    readonly property Image front: frontA ? imgA : imgB
    readonly property Image back: frontA ? imgB : imgA
    readonly property real step: width + 12

    Component.onCompleted: imgA.source = w.coverUrl
    Connections {
      target: w
      function onCoverUrlChanged() {
        cv.pending = true
        cv.back.source = w.coverUrl
        cv.tryFlip()
      }
    }
    function tryFlip() {
      if (!pending || back.status === Image.Loading) return
      pending = false
      dir = w.skipDir
      w.skipDir = 1
      shine.opacity = 0
      flip.restart()
    }

    Art { id: imgA; onStatusChanged: cv.tryFlip() }
    Art { id: imgB; onStatusChanged: cv.tryFlip() }

    // a blurred copy behind the popup's content, tinting it with the cover
    MultiEffect {
      id: glow
      anchors.horizontalCenter: parent.horizontalCenter
      y: parent.height * 0.25
      width: parent.width * 1.1
      height: parent.height * 1.3
      source: cv.front
      visible: cv.front.status === Image.Ready
      blurEnabled: true
      blur: 1
      blurMax: 64
      saturation: 0.3
      opacity: 0.35
    }

    Rectangle { id: mask; anchors.fill: parent; radius: 10; visible: false; layer.enabled: true }

    Item {
      anchors.fill: parent
      layer.enabled: true
      layer.effect: MultiEffect { maskEnabled: true; maskSource: mask; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }

      Repeater {
        model: 2
        delegate: Item {
          id: card
          required property int index
          readonly property Image art: index === 0 ? imgA : imgB
          readonly property bool isFront: (index === 0) === cv.frontA
          width: cv.width
          height: cv.height
          x: isFront ? -cv.dir * cv.slide * cv.step : cv.dir * (1 - cv.slide) * cv.step
          visible: isFront || cv.slide > 0

          Rectangle {
            anchors.fill: parent
            color: "#2a2b35"
            visible: card.art.status !== Image.Ready
            Text { anchors.centerIn: parent; text: "\u{F075A}"; color: w.ink; opacity: 0.7; font.pixelSize: cv.width * 0.35 }
          }
          ShaderEffectSource { anchors.fill: parent; sourceItem: card.art; visible: card.art.status === Image.Ready }
        }
      }

      // a gloss that sweeps across as the new cover settles
      Rectangle {
        id: shine
        width: parent.width * 0.35
        height: parent.height * 2
        y: -parent.height / 2
        x: -width * 2
        rotation: 20
        opacity: 0
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0) }
          GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.35) }
          GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0) }
        }
      }
    }

    ParallelAnimation {
      id: flip
      SequentialAnimation {
        NumberAnimation { target: cv; property: "slide"; from: 0; to: 1; duration: 380; easing.type: Easing.OutCubic }
        ScriptAction { script: { cv.frontA = !cv.frontA; cv.slide = 0 } }
      }
      SequentialAnimation {
        NumberAnimation { target: glow; property: "opacity"; to: 0; duration: 380 }
        NumberAnimation { target: glow; property: "opacity"; to: 0.35; duration: 450; easing.type: Easing.OutCubic }
      }
      SequentialAnimation {
        PauseAnimation { duration: 260 }
        PropertyAction { target: shine; property: "opacity"; value: 1 }
        NumberAnimation { target: shine; property: "x"; from: -shine.width * 2; to: cv.width + shine.width; duration: 420; easing.type: Easing.InOutQuad }
        PropertyAction { target: shine; property: "opacity"; value: 0 }
      }
    }
  }

  // ----------------------------------------------------------------- content
  Rectangle {
    id: card
    anchors.fill: parent
    radius: 14
    color: "#1a1b23"
    border.width: 1
    border.color: w.tone(w.ink, 0.12)
    clip: true
    focus: true
    Keys.onPressed: function(e) {
      if (e.key === Qt.Key_Escape) { if (w.showSettings) w.showSettings = false; else w.visible = false }
      else if (e.key === Qt.Key_Space || e.key === Qt.Key_Return) w.playPause()
      else if (e.key === Qt.Key_Left) w.skip(-1)
      else if (e.key === Qt.Key_Right) w.skip(1)
      else return
      e.accepted = true
    }

    Column {
      id: body
      x: 14; y: 14
      width: parent.width - 28

      // -------------------------------------------------- settings (the gear)
      Column {
        width: parent.width
        spacing: 4
        visible: w.showSettings

        Item {
          width: parent.width
          height: 38
          Label { anchors.verticalCenter: parent.verticalCenter; text: w.tr("settings"); font.bold: true; font.pixelSize: 14 }
          Button { anchors.right: parent.right; tint: w.accent; label: w.tr("settings"); onClicked: w.showSettings = false }
        }

        Toggle { text: w.tr("desktopWidgets"); on: backend.enabled; onToggled: backend.enabled = !backend.enabled }

        Label { topPadding: 6; bottomPadding: 2; text: w.tr("effects"); opacity: backend.enabled ? 0.6 : 0.3; font.bold: true }

        // one chip per effect, lit while on (a click switches it)
        Flow {
          width: parent.width
          spacing: 5
          enabled: backend.enabled
          opacity: enabled ? 1 : 0.45

          Repeater {
            model: w.fxNames
            delegate: Rectangle {
              id: chip
              required property string modelData
              readonly property bool on: w.fxOn(modelData)
              readonly property bool colored: w.fxColored.indexOf(modelData) >= 0
              readonly property string own: w.fxColor(modelData)
              width: chipText.implicitWidth + (colored ? 36 : 18)
              height: 26
              radius: 13
              color: on ? w.tone(w.accent, chipHit.containsMouse ? 0.35 : 0.25) : w.tone(w.ink, chipHit.containsMouse ? 0.12 : 0.06)
              border.width: 1
              border.color: on ? w.accent : w.tone(w.ink, 0.18)
              Accessible.role: Accessible.CheckBox
              Accessible.name: chipText.text
              Accessible.checked: on
              Label {
                id: chipText
                x: 9
                anchors.verticalCenter: parent.verticalCenter
                text: w.tr("fx_" + chip.modelData)
                opacity: chip.on ? 1 : 0.6
                font.pixelSize: 12
              }
              Hit { id: chipHit; onClicked: w.setFx(chip.modelData, !chip.on) }
              // its colour: half filled for the cover's, filled for its own;
              // a click opens the colour row
              Rectangle {
                visible: chip.colored
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: 12; height: 12; radius: 6
                color: chip.own || "transparent"
                border.width: w.colorFor === chip.modelData ? 2 : 1
                border.color: chip.own ? w.tone(w.ink, 0.6) : w.ink
                Item {
                  visible: !chip.own
                  width: 6; height: 12
                  clip: true
                  Rectangle { width: 12; height: 12; radius: 6; color: w.ink }
                }
                Hit { anchors.margins: -7; onClicked: w.colorFor = w.colorFor === chip.modelData ? "" : chip.modelData }
              }
            }
          }
        }

        // the colour of the effect whose dot was clicked
        Flow {
          width: parent.width
          topPadding: 4
          spacing: 5
          visible: w.colorFor !== "" && backend.enabled
          Label { height: 22; verticalAlignment: Text.AlignVCenter; rightPadding: 2; text: w.tr("fx_" + w.colorFor) + ":"; opacity: 0.7; font.pixelSize: 12 }
          Rectangle {
            readonly property bool picked: w.fxColor(w.colorFor) === ""
            width: coverText.implicitWidth + 16
            height: 22
            radius: 11
            color: picked ? w.tone(w.accent, 0.25) : "transparent"
            border.width: 1
            border.color: picked ? w.accent : w.tone(w.ink, 0.25)
            Label { id: coverText; anchors.centerIn: parent; text: w.tr("fx_cover"); font.pixelSize: 12 }
            Hit { onClicked: backend.setEffectColor(w.colorFor, "") }
          }
          Repeater {
            model: w.swatches
            delegate: Rectangle {
              required property string modelData
              readonly property bool picked: w.fxColor(w.colorFor) === modelData
              width: 22; height: 22; radius: 11
              color: modelData
              border.width: picked ? 3 : 1
              border.color: picked ? (modelData === "#ffffff" ? w.accent : w.ink) : w.tone(w.ink, 0.25)
              Accessible.role: Accessible.RadioButton
              Accessible.name: modelData
              Hit { onClicked: backend.setEffectColor(w.colorFor, parent.modelData) }
            }
          }
        }

        // language: the popup grows for the open list
        Item {
          width: parent.width
          height: 40
          Label { anchors.verticalCenter: parent.verticalCenter; text: w.tr("language") }
          Rectangle {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: 150; height: 30; radius: 8
            color: w.tone(w.ink, langHit.containsMouse ? 0.12 : 0.06)
            border.width: 1
            border.color: w.langOpen ? w.accent : w.tone(w.ink, 0.18)
            Label {
              x: 10
              width: parent.width - 34
              anchors.verticalCenter: parent.verticalCenter
              text: I18n.names[kept.language] || w.tr("auto")
            }
            Label { anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
              text: w.langOpen ? "▴" : "▾"; opacity: 0.7 }
            Hit { id: langHit; onClicked: w.langOpen = !w.langOpen }
          }
        }
        ListView {
          visible: w.langOpen
          width: parent.width
          height: 8 * 28
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          model: [""].concat(Object.keys(I18n.names))
          delegate: Rectangle {
            required property string modelData
            readonly property bool picked: kept.language === modelData
            width: ListView.view.width
            height: 28
            radius: 6
            color: picked ? w.tone(w.accent, 0.25) : w.tone(w.ink, rowHit.containsMouse ? 0.1 : 0)
            Label { x: 10; anchors.verticalCenter: parent.verticalCenter; text: I18n.names[parent.modelData] || w.tr("auto") }
            Hit { id: rowHit; onClicked: { kept.language = parent.modelData; w.langOpen = false } }
          }
        }

        Rectangle { width: parent.width; height: 1; color: w.tone(w.ink, 0.1) }
        Rectangle {
          width: parent.width
          height: 32
          radius: 8
          color: w.tone(w.ink, quitHit.containsMouse ? 0.1 : 0)
          Label { anchors.verticalCenter: parent.verticalCenter; x: quitHit.containsMouse ? 8 : 0; text: w.tr("quit"); opacity: 0.7; Behavior on x { NumberAnimation { duration: 100 } } }
          Hit { id: quitHit; onClicked: Qt.quit() }
        }
      }

      // ---------------------------------------------------------- the player
      Column {
        width: parent.width
        spacing: 12
        visible: !w.showSettings

        Cover { width: parent.width; height: width }

        Column {
          width: parent.width
          spacing: 2
          Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            font.bold: true
            font.pixelSize: 15
            text: !w.connected ? w.tr("noPlayer") : w.desk.title || w.tr("nothingPlaying").replace("%1", w.appName)
          }
          Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: text !== ""
            opacity: 0.65
            font.pixelSize: 12
            text: w.connected ? w.desk.artist : w.tr("noPlayerHint")
          }
        }

        // time + seek bar (click, drag or scroll to move in the song)
        Item {
          id: seek
          width: parent.width
          height: 28
          visible: w.totalMs > 0
          property bool dragging: false
          property real dragFrac: 0
          readonly property bool hot: seekArea.containsMouse || dragging
          readonly property real frac: dragging ? dragFrac : w.totalMs > 0 ? Math.max(0, Math.min(1, w.livePosMs / w.totalMs)) : 0

          Rectangle {
            id: track
            y: 6 - height / 2
            width: parent.width
            height: seek.hot ? 6 : 4
            radius: height / 2
            color: w.tone(w.ink, 0.14)
            Behavior on height { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            Rectangle { width: Math.max(parent.height, parent.width * seek.frac); height: parent.height; radius: parent.radius; color: w.ink; opacity: 0.85 }
            Rectangle {
              visible: seek.hot
              width: 12; height: 12; radius: 6
              x: Math.max(0, Math.min(parent.width - 12, parent.width * seek.frac - 6))
              anchors.verticalCenter: parent.verticalCenter
              color: w.ink
            }
          }
          MouseArea {
            id: seekArea
            width: parent.width
            y: -3
            height: 18
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            function fracAt(x) { return Math.max(0, Math.min(1, x / width)) }
            onPressed: function(m) { seek.dragFrac = fracAt(m.x); seek.dragging = true }
            onPositionChanged: function(m) { if (seek.dragging) seek.dragFrac = fracAt(m.x) }
            onReleased: function(m) {
              if (!seek.dragging) return
              w.seekTo(fracAt(m.x) * w.totalMs)
              seek.dragging = false
            }
            onCanceled: seek.dragging = false
            // 5 s a notch, up = forward
            onWheel: function(wheel) { if (wheel.angleDelta.y) w.seekTo(w.livePosMs + (wheel.angleDelta.y > 0 ? 5000 : -5000)) }
          }
          Label { anchors.bottom: parent.bottom; opacity: 0.7; font.pixelSize: 11; font.features: { "tnum": 1 }; text: w.fmt(seek.dragging ? seek.dragFrac * w.totalMs : w.livePosMs) }
          Label { anchors.bottom: parent.bottom; anchors.right: parent.right; opacity: 0.7; font.pixelSize: 11; font.features: { "tnum": 1 }; text: w.fmt(w.totalMs) }
        }

        // MusicBee seen only through the system's media controls: no queue,
        // covers or volume until its Remote plugin is in
        Rectangle {
          width: parent.width
          height: hint.implicitHeight + 16
          radius: 8
          color: w.tone(w.ink, 0.06)
          visible: w.connected && w.desk.source === "other" && w.desk.app.indexOf("musicbee") >= 0
          Text {
            id: hint
            x: 10; y: 8
            width: parent.width - 20
            wrapMode: Text.Wrap
            color: w.ink
            font.pixelSize: 11
            textFormat: Text.StyledText
            linkColor: w.accent
            text: w.tr("remoteHint").replace("%1", "<a href=\"https://github.com/driner2/music-desktop/releases/latest/download/musicbee-remote-plugin.zip\">MusicBee Remote</a>")
            onLinkActivated: function(link) { Qt.openUrlExternally(link) }
            HoverHandler { cursorShape: hint.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
          }
        }

        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: 6
          Button { visible: w.connected; glyph: "\u{F04AE}"; label: w.tr("previous"); onClicked: w.skip(-1) }
          Button {
            visible: w.connected
            bordered: true
            glyph: w.playing ? "\u{F03E4}" : "\u{F040A}"
            label: w.tr(w.playing ? "pause" : "play")
            onClicked: w.playPause()
          }
          Button { visible: w.connected; glyph: "\u{F04AD}"; label: w.tr("next"); onClicked: w.skip(1) }
          Button { label: w.tr("settings"); onClicked: w.showSettings = true }
        }
      }
    }
  }
}
