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

    // soft gold halo behind the cover
    Rectangle {
      anchors.centerIn: parent
      width: win.coverSize + 20
      height: width
      radius: width / 2
      color: "transparent"
      border.width: 6
      border.color: desk ? desk.tone(desk.gold, 0.35 + win.bass * 0.4) : "transparent"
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

      // the ring of rays turns while a song plays (a constant spin, so it
      // runs even with animations turned off)
      NumberAnimation on rotation {
        from: 0
        to: 360
        duration: 20000
        loops: Animation.Infinite
        running: true
        paused: !(win.desk && win.desk.playing)
      }
      layer.enabled: true
      layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: desk ? desk.gold : "gold"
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
              GradientStop { position: 0.0; color: desk ? desk.tone(desk.goldLight, 0.35) : "transparent" }
              GradientStop { position: 1.0; color: desk ? desk.goldLight : "gold" }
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
      scale: win.lyricsShown ? 1 : 1 + win.bass * 0.035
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
