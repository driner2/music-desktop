import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.Commons

// Centre of the desktop: the playing cover as a circle, ringed by gold rays
// whose length follows the music (cava levels, mirrored left/right, bass at
// the top). Drawn under the windows; click-through except the cover, where
// the wheel turns MusicBee's volume (a ring and the percentage show while it
// changes), and a click turns the music frame round the screen on/off.
// A right click swaps the cover for the song's text on the rays' colour (the
// wheel then scrolls the text). The text follows the song: timed (LRC)
// lyrics light up line by line, plain ones at the song's pace; the sung line
// fills with colour in the middle and the text fades out towards the edges.
PanelWindow {
  id: win

  property var desk: null

  readonly property real coverSize: 250
  readonly property int rayCount: 240
  readonly property real rayStart: coverSize / 2 + 12
  readonly property real rayMax: 118
  readonly property real rayRest: 5
  readonly property var levels: desk ? desk.levels : []
  readonly property real bass: {
    var l = win.levels, n = Math.min(4, l.length), s = 0
    for (var i = 0; i < n; i++) s += l[i]
    return n ? s / n : 0
  }

  // A beat: the bass jumps well above its running average (cava sends 45
  // frames a second), at most one every 180 ms. Rings and sparks start on it.
  // cava's bass stays low in absolute terms (measured: peaks ~0.16), so
  // everything is measured against the song's own recent peak instead.
  signal beat(real strength)
  property real bassAvg: 0
  property real bassPeak: 0.02
  property double lastBeat: 0
  // the bass against its recent peak, 0..1: what the halo and cover pulse with
  property real punch: 0
  onBassChanged: {
    var now = Date.now()
    win.bassPeak = Math.max(win.bass, win.bassPeak * 0.996, 0.02)
    win.punch = win.bass / win.bassPeak
    if (win.punch > 0.55 && win.bass > win.bassAvg * 1.15 && now - win.lastBeat > 200) {
      win.lastBeat = now
      win.beat(win.punch)
    }
    win.bassAvg = win.bassAvg * 0.9 + win.bass * 0.1
  }
  // overall loudness against its recent peak, 0..1, for the aura
  property real energyPeak: 0.02
  readonly property real loud: {
    var l = win.levels, s = 0
    for (var i = 0; i < l.length; i++) s += l[i]
    return l.length ? s / l.length : 0
  }
  onLoudChanged: win.energyPeak = Math.max(win.loud, win.energyPeak * 0.996, 0.02)
  readonly property real energy: Math.min(1, win.loud / win.energyPeak)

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
  implicitWidth: 2 * (rayStart + rayMax + 24)
  implicitHeight: implicitWidth
  mask: Region { item: coverBox }

  // wheel: 2 % a notch, scrolling down turns it up (touchpads add up to a
  // notch first)
  property bool lyricsShown: false
  property real wheelRest: 0
  property bool volumeShown: false
  Timer { id: volumeHide; interval: 1200; onTriggered: win.volumeShown = false }
  function wheelVolume(wheel) {
    if (!desk || desk.volume < 0) return
    win.wheelRest += wheel.angleDelta.y || -wheel.angleDelta.x
    var n = win.wheelRest > 0 ? Math.floor(win.wheelRest / 120) : Math.ceil(win.wheelRest / 120)
    win.wheelRest -= n * 120
    win.volumeShown = true
    volumeHide.restart()
    if (n !== 0) desk.changeVolume(-n * 2)
  }

  Item {
    id: stage
    anchors.fill: parent

    // colour aura: a big soft glow in the cover's colours, swelling with
    // the loudness
    Item {
      anchors.fill: parent
      visible: !!desk && desk.fxOn("aura")
      opacity: 0.3 + win.energy * 0.6
      Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      layer.enabled: visible
      layer.effect: MultiEffect { blurEnabled: true; blur: 1.0; blurMax: 64 }
      Rectangle {
        anchors.centerIn: parent
        width: win.coverSize * 1.55
        height: width
        radius: width / 2
        color: desk ? desk.tone(desk.fxColor("aura", desk.pal1), 0.55) : "transparent"
      }
      Rectangle {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: -win.coverSize * 0.18
        anchors.verticalCenterOffset: -win.coverSize * 0.12
        width: win.coverSize * 1.1
        height: width
        radius: width / 2
        color: desk ? desk.tone(desk.fxColor("aura", desk.pal0), 0.5) : "transparent"
      }
      Rectangle {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: win.coverSize * 0.2
        anchors.verticalCenterOffset: win.coverSize * 0.15
        width: win.coverSize * 1.1
        height: width
        radius: width / 2
        color: desk ? desk.tone(desk.fxColor("aura", desk.pal3), 0.5) : "transparent"
      }
    }

    // bass rings: one spreads out from the cover on each beat (a pool of 6,
    // reused in turn)
    Item {
      id: rings
      anchors.fill: parent
      visible: !!desk && desk.fxOn("rings")
      property int nextRing: 0
      Connections {
        target: win
        enabled: rings.visible
        function onBeat(strength) {
          ringRep.itemAt(rings.nextRing).fire(strength)
          rings.nextRing = (rings.nextRing + 1) % 6
        }
      }
      Repeater {
        id: ringRep
        model: 6
        delegate: Rectangle {
          id: ring
          required property int index
          anchors.centerIn: parent
          width: win.coverSize
          height: width
          radius: width / 2
          color: "transparent"
          border.width: 3
          border.color: desk ? desk.fxLight("rings") : "gold"
          opacity: 0
          function fire(strength) {
            ringAnim.stop()
            ring.border.width = 2 + strength * 4
            ringAnim.start()
          }
          ParallelAnimation {
            id: ringAnim
            NumberAnimation { target: ring; property: "width"; from: win.coverSize + 6; to: win.width - 8; duration: 1100; easing.type: Easing.OutCubic }
            NumberAnimation { target: ring; property: "opacity"; from: 0.85; to: 0; duration: 1100; easing.type: Easing.InQuad }
          }
        }
      }
    }

    // sparks: a burst flies off the cover's rim on each beat (a pool of 48,
    // 8 a beat)
    Item {
      id: sparks
      anchors.fill: parent
      visible: !!desk && desk.fxOn("sparks")
      property int nextSpark: 0
      layer.enabled: visible
      layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: desk ? desk.fxColor("sparks", desk.gold) : "gold"
        shadowBlur: 0.6
        shadowHorizontalOffset: 0
        shadowVerticalOffset: 0
        blurMax: 16
      }
      Connections {
        target: win
        enabled: sparks.visible
        function onBeat(strength) {
          var n = 4 + Math.round(strength * 6)
          for (var i = 0; i < n; i++) {
            sparkRep.itemAt(sparks.nextSpark).fire(Math.random() * 2 * Math.PI, strength)
            sparks.nextSpark = (sparks.nextSpark + 1) % 48
          }
        }
      }
      Repeater {
        id: sparkRep
        model: 48
        delegate: Rectangle {
          id: spark
          required property int index
          property real angle: 0
          property real dist: 0
          width: 4
          height: 4
          radius: 2
          color: desk ? desk.fxLight("sparks") : "gold"
          opacity: 0
          x: sparks.width / 2 + Math.cos(angle) * dist - width / 2
          y: sparks.height / 2 + Math.sin(angle) * dist - height / 2
          function fire(a, strength) {
            sparkAnim.stop()
            spark.angle = a
            spark.width = spark.height = 3 + Math.random() * 3
            sparkFly.to = win.rayStart + 40 + strength * win.rayMax + Math.random() * 30
            sparkAnim.start()
          }
          ParallelAnimation {
            id: sparkAnim
            NumberAnimation { id: sparkFly; target: spark; property: "dist"; from: win.coverSize / 2; duration: 900; easing.type: Easing.OutQuad }
            NumberAnimation { target: spark; property: "opacity"; from: 1; to: 0; duration: 900; easing.type: Easing.InQuad }
          }
        }
      }
    }

    // soft gold halo behind the cover
    Rectangle {
      visible: !!desk && desk.fxOn("halo")
      anchors.centerIn: parent
      width: win.coverSize + 20
      height: width
      radius: width / 2
      color: "transparent"
      border.width: 6
      border.color: desk ? desk.tone(desk.fxColor("halo", desk.gold), 0.3 + win.punch * 0.6) : "transparent"
      layer.enabled: true
      layer.effect: MultiEffect {
        blurEnabled: true
        blur: 1.0
        blurMax: 48
      }
    }

    // rays
    Item {
      id: rays
      anchors.fill: parent
      visible: !!desk && desk.fxOn("rays")

      // the ring of rays turns while a song plays (a constant spin, so it
      // runs even with animations turned off)
      NumberAnimation on rotation {
        from: 0
        to: 360
        duration: 20000
        loops: Animation.Infinite
        running: true
        paused: !(win.desk && win.desk.playing && win.desk.fxOn("spin") && rays.visible)
      }
      layer.enabled: true
      layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: desk ? desk.fxColor("rays", desk.gold) : "gold"
        shadowBlur: 0.7
        shadowHorizontalOffset: 0
        shadowVerticalOffset: 0
        shadowOpacity: 0.9
        blurMax: 24
      }

      Repeater {
        model: win.rayCount

        delegate: Item {
          id: ray
          required property int index
          // Mirror: ray i and (count-1-i) share a band; band 0 (bass) at the top.
          readonly property int band: index < win.rayCount / 2 ? index : win.rayCount - 1 - index
          readonly property real level: band < win.levels.length ? win.levels[band] : 0

          x: rays.width / 2
          y: rays.height / 2
          width: 0
          height: 0
          rotation: (index + 0.5) * 360 / win.rayCount

          Rectangle {
            x: -1
            width: 2
            radius: 1
            height: win.rayRest + ray.level * win.rayMax
            y: -win.rayStart - height
            Behavior on height { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }
            gradient: Gradient {
              GradientStop { position: 0.0; color: desk ? desk.tone(desk.fxLight("rays"), 0.35) : "transparent" }
              GradientStop { position: 1.0; color: desk ? desk.fxLight("rays") : "gold" }
            }
          }
        }
      }
    }

    // cover + rim, breathing a little with the bass
    Item {
      id: coverBox
      anchors.centerIn: parent
      width: win.coverSize
      height: win.coverSize
      // no breathing under the text: scaling would blur it
      scale: win.lyricsShown || !(desk && desk.fxOn("breathe")) ? 1 : 1 + win.punch * 0.05
      Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

      RoundCover {
        anchors.fill: parent
        opacity: win.lyricsShown ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
        path: desk ? desk.cover : ""
        decodeSize: 512
      }
      Rectangle {
        anchors.fill: parent
        anchors.margins: -3
        radius: width / 2
        color: "transparent"
        border.width: 3
        border.color: desk ? desk.gold : "gold"
      }

      // the song's text, on the rays' colour
      Rectangle {
        id: lyricsView
        anchors.fill: parent
        radius: width / 2
        color: desk ? desk.gold : "gold"
        opacity: win.lyricsShown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
        readonly property bool light: color.hslLightness > 0.55

        // [mm:ss.xx]text lines (LRC) -> [{t: ms, s: text}], sorted; plain text
        // -> lines with t = -1
        readonly property var lines: {
          var src = desk && desk.lyrics ? desk.lyrics : "", out = [], synced = false
          src.split("\n").forEach(function(l) {
            var re = /^\s*\[(\d+):(\d+(?:[.:]\d+)?)\]/, m, ts = []
            while ((m = re.exec(l))) {
              ts.push((parseInt(m[1]) * 60 + parseFloat(m[2].replace(":", "."))) * 1000)
              l = l.slice(m[0].length)
            }
            if (ts.length) synced = true
            else if (/^\s*\[[a-z]+:.*\]\s*$/i.test(l)) return   // [ar:...] tags
            if (!ts.length) ts = [-1]
            ts.forEach(function(t) { out.push({ t: t, s: l.trim() }) })
          })
          if (synced) out = out.filter(function(x) { return x.t >= 0 }).sort(function(x, y) { return x.t - y.t })
          return out.length ? out : [{ t: -1, s: "No lyrics" }]
        }
        readonly property bool synced: lines[0].t >= 0
        // the song's position, running smoothly between the bridge's
        // once-a-second updates
        property real clock: 0
        property real baseMs: 0
        property double baseAt: 0
        Connections {
          target: win.desk
          // the position minus the audio delay = what is heard right now
          function onPosChanged() {
            var heard = desk.pos - desk.lag
            var guess = lyricsView.baseMs + Date.now() - lyricsView.baseAt
            if (desk.playing && Math.abs(heard - guess) < 120) return   // tiny drift: keep it smooth
            lyricsView.baseMs = heard; lyricsView.baseAt = Date.now(); lyricsView.clock = heard
          }
        }
        Timer {
          interval: 40
          repeat: true
          running: win.lyricsShown && !!win.desk && win.desk.playing
          onTriggered: lyricsView.clock = lyricsView.baseMs + Date.now() - lyricsView.baseAt
        }
        readonly property real total: desk ? desk.total : 0
        // start of line i in ms; plain lyrics share the song out evenly
        function lineStart(i) {
          if (i >= lines.length) return total
          return synced ? lines[i].t : total * i / lines.length
        }
        // when the singing of line i ends: the next line's start, but no
        // later than ~110 ms a letter, so a long instrumental gap after
        // it does not make the words crawl
        function lineEnd(i) {
          var a = lineStart(i), b = lineStart(i + 1)
          return synced ? Math.min(b, a + Math.max(1500, lines[i].s.length * 110)) : b
        }
        // #AARRGGBB for StyledText's <font color>
        function argb(c, a) {
          function h(v) { return ("0" + Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)).slice(-2) }
          return "#" + h(a) + h(c.r) + h(c.g) + h(c.b)
        }
        readonly property int current: {
          if (!synced) return total > 0 ? Math.min(lines.length - 1, Math.floor(lines.length * clock / total)) : 0
          // switch a little early, so the line is in place when it is sung
          var i = -1, t = clock + 300
          while (i + 1 < lines.length && lines[i + 1].t <= t) i++
          return i
        }
        // the wheel takes over for a while, then the text follows the song again
        property bool manual: false
        Timer { id: manualEnd; interval: 4000; onTriggered: lyricsView.manual = false }
        onLinesChanged: { manual = false; lyricsFlick.contentY = 0 }

        Flickable {
          id: lyricsFlick
          // the square inside the circle
          anchors.centerIn: parent
          width: parent.width * 0.72
          height: width
          clip: true
          interactive: false
          contentHeight: lyricsCol.height
          readonly property real maxY: Math.max(0, contentHeight - height)
          // the current line in the middle
          readonly property real followY: {
            var it = lyricsRep.itemAt(Math.max(0, lyricsView.current))
            return it ? lyricsBody.y + it.y + it.height / 2 - height / 2 : 0
          }
          Binding on contentY {
            when: !lyricsView.manual && lyricsView.opacity > 0
            value: Math.max(0, Math.min(lyricsFlick.maxY, lyricsFlick.followY))
            restoreMode: Binding.RestoreNone
          }
          Behavior on contentY {
            enabled: !lyricsView.manual
            NumberAnimation { duration: 450; easing.type: Easing.OutCubic }
          }

          Column {
            id: lyricsCol
            width: lyricsFlick.width
            // room to centre the first and last lines
            topPadding: lyricsFlick.height / 2
            bottomPadding: lyricsFlick.height / 2
            Column {
              id: lyricsBody
              width: parent.width
              Repeater {
                id: lyricsRep
                model: lyricsView.lines
                delegate: Text {
                  required property var modelData
                  required property int index
                  readonly property bool now: index === lyricsView.current
                  // narrower than the area, so the sung line still fits at 1.1x
                  width: lyricsBody.width * 0.9
                  x: lyricsBody.width * 0.05
                  textFormat: now ? Text.StyledText : Text.PlainText
                  text: now ? sungHtml : (modelData.s || " ")
                  wrapMode: Text.Wrap
                  horizontalAlignment: Text.AlignHCenter
                  readonly property color ink: lyricsView.light ? "#1a1b23" : "white"
                  // the sung line: still to come dim, the sung part filled in
                  color: now ? Qt.rgba(ink.r, ink.g, ink.b, 0.4) : ink
                  // the sung line lights up word by word (time shared by
                  // letters); the word being sung brightens as it goes
                  readonly property string sungHtml: {
                    if (!now) return ""
                    var parts = (modelData.s || " ").split(/(\s+)/), letters = 0
                    parts.forEach(function(w) { if (!/^\s*$/.test(w)) letters += w.length })
                    var done = fill * letters, acc = 0, out = ""
                    parts.forEach(function(w) {
                      var esc = w.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                      if (/^\s*$/.test(w)) { out += esc; return }
                      var k = Math.max(0, Math.min(1, (done - acc) / w.length))
                      acc += w.length
                      out += "<font color=\"" + lyricsView.argb(ink, 0.4 + 0.6 * k) + "\">" + esc + "</font>"
                    })
                    return out
                  }
                  property real base: now ? 1 : 0.4
                  Behavior on base { NumberAnimation { duration: 300 } }
                  // fades out smoothly towards the top and bottom edges
                  readonly property real mid: lyricsBody.y + y + height / 2 - lyricsFlick.contentY
                  readonly property real lin: Math.max(0, Math.min(1, Math.min(mid, lyricsFlick.height - mid) / (lyricsFlick.height * 0.4)))
                  opacity: base * lin * lin * (3 - 2 * lin)
                  font.family: Style.font.family
                  font.pixelSize: now ? 14 : 13
                  font.bold: now
                  renderType: Text.CurveRendering
                  // how far through the sung line we are, 0..1
                  readonly property real fill: {
                    if (!now) return 0
                    var a = lyricsView.lineStart(index), b = lyricsView.lineEnd(index)
                    return b > a ? Math.max(0, Math.min(1, (lyricsView.clock - a) / (b - a))) : 1
                  }
                  lineHeight: 1.15
                }
              }
            }
          }
        }
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          if (mouse.button === Qt.RightButton) win.lyricsShown = !win.lyricsShown
          else if (desk) desk.setFrame(!desk.frame)
        }
        onWheel: function(wheel) {
          if (!win.lyricsShown) return win.wheelVolume(wheel)
          var f = lyricsFlick
          lyricsView.manual = true
          manualEnd.restart()
          f.contentY = Math.max(0, Math.min(f.contentHeight - f.height, f.contentY - (wheel.angleDelta.y || -wheel.angleDelta.x) / 3))
        }
      }

      // volume, while the wheel turns it
      Item {
        id: volumeView
        anchors.fill: parent
        opacity: win.volumeShown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        readonly property real level: desk && desk.volume >= 0 ? desk.volume / 100 : 0
        property real arc: level
        Behavior on arc { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        Rectangle {
          anchors.fill: parent
          radius: width / 2
          color: Qt.rgba(0, 0, 0, 0.5)
        }

        Shape {
          anchors.fill: parent
          anchors.margins: -10
          preferredRendererType: Shape.CurveRenderer
          ShapePath {
            fillColor: "transparent"
            strokeColor: Qt.rgba(1, 1, 1, 0.18)
            strokeWidth: 6
            capStyle: ShapePath.RoundCap
            PathAngleArc {
              centerX: volumeView.width / 2 + 10
              centerY: volumeView.height / 2 + 10
              radiusX: volumeView.width / 2 + 4
              radiusY: radiusX
              startAngle: 0
              sweepAngle: 360
            }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: desk ? desk.goldLight : "gold"
            strokeWidth: 6
            capStyle: ShapePath.RoundCap
            PathAngleArc {
              centerX: volumeView.width / 2 + 10
              centerY: volumeView.height / 2 + 10
              radiusX: volumeView.width / 2 + 4
              radiusY: radiusX
              startAngle: -90
              sweepAngle: 360 * volumeView.arc
            }
          }
        }

        Column {
          anchors.centerIn: parent
          spacing: 0
          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: (desk && desk.volume >= 0 ? desk.volume : 0) + "%"
            color: "white"
            font.family: Style.font.family
            font.pixelSize: 54
            font.bold: true
          }
        }
      }
    }
  }
}
