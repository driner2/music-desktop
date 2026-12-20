import QtQuick

// The desktop widgets' data and the actions they call, shared by the Omarchy
// shell plugin (Desktop.qml) and the standalone app (app/qml/Main.qml). The
// host feeds it the bridge's JSON lines (apply) and the audio levels
// (applyLevels), and carries out `command` (a line for the bridge) and
// `frameRequested` (keep the frame choice).
Item {
  id: root

  signal command(string line)
  signal frameRequested(bool on)

  // The accent follows the playing cover's main colour (from bridge.py);
  // "gold" is kept as the name everything uses. It fades on song change.
  property color accent: "#f5c451"
  property color gold: accent
  Behavior on gold { ColorAnimation { duration: 700; easing.type: Easing.InOutQuad } }
  readonly property color goldLight: Qt.tint(gold, Qt.rgba(1, 1, 1, 0.45))
  // 4 colours of the playing cover (from bridge.py), for the screen frame
  property color pal0: "#f5c451"
  property color pal1: "#f08a3c"
  property color pal2: "#f5e08a"
  property color pal3: "#e0603c"
  Behavior on pal0 { ColorAnimation { duration: 900; easing.type: Easing.InOutQuad } }
  Behavior on pal1 { ColorAnimation { duration: 900; easing.type: Easing.InOutQuad } }
  Behavior on pal2 { ColorAnimation { duration: 900; easing.type: Easing.InOutQuad } }
  Behavior on pal3 { ColorAnimation { duration: 900; easing.type: Easing.InOutQuad } }
  // the colour as r, g, b with any alpha, for gradients and rings
  function tone(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // the mode is on (the widgets show while a player is there)
  property bool enabled: false
  // the music frame round the screen
  property bool frame: false
  function setFrame(on) {
    root.frame = on
    root.frameRequested(on)
  }

  // Effects on or off: {"rays": false, ...}. A missing name means on.
  property var fx: ({})
  function fxOn(name) { return root.fx[name] !== false }
  // An effect's own colour ("color_<name>": "#rrggbb"), else the cover's
  // (fallback). fxLight is the lighter tint the rays, rings and sparks use.
  function fxColor(name, fallback) {
    var c = String(root.fx["color_" + name] || "")
    return /^#[0-9a-fA-F]{6}$/.test(c) ? Qt.color(c) : fallback
  }
  function fxLight(name) {
    var c = String(root.fx["color_" + name] || "")
    return /^#[0-9a-fA-F]{6}$/.test(c) ? Qt.tint(Qt.color(c), Qt.rgba(1, 1, 1, 0.3)) : root.goldLight
  }

  // ------------------------------------------------------------------ data
  property bool connected: false
  property bool playing: false
  property string app: ""
  // "musicbee" (through MusicBee Remote, with its queue) or "other"
  property string source: ""
  property string title: ""
  property string artist: ""
  property string cover: ""
  property string lyrics: ""
  property real pos: 0
  property real total: 0
  property real lag: 0          // ms the sound reaches the ears after the player's position
  property string shuffle: "off"
  property string repeat: "None"
  // MusicBee's own volume 0..100, -1 while unknown
  property int volume: -1
  // while the wheel turns the volume, the bridge's (older) value is ignored
  property double volumeHoldUntil: 0
  property var prev: []
  property var next: []
  // the 6 songs the list beside the record shows, top to bottom (it can be
  // scrolled away from the playing song: browsing)
  property var rows: []
  property bool browsing: false
  // When the rows move (scrolling, a new song) the list slides: slide is how
  // many rows they are still drawn away from their place, eased back to 0.
  property real slide: 0
  NumberAnimation { id: slideAnim; target: root; property: "slide"; to: 0; duration: 320; easing.type: Easing.OutCubic }

  // How many rows the songs moved from list a to list b (+ = they moved up).
  function rowsMoved(a, b) {
    for (var j = 0; j < b.length; j++) {
      if (!b[j]) continue
      for (var i = 0; i < a.length; i++)
        if (a[i] && a[i].position === b[j].position) return i - j
    }
    // no song in common (a far jump): slide in from the side it came from
    var fa = a.find(function(x) { return !!x }), fb = b.find(function(x) { return !!x })
    if (!fa || !fb || fa.position === fb.position) return 0
    return fb.position > fa.position ? 3 : -3
  }
  // Audio levels 0..1 (120 bands, low to high), empty while not playing.
  property var levels: []

  readonly property bool shown: root.enabled && root.connected

  function apply(line) {
    var d
    try { d = JSON.parse(line) } catch (e) { return }
    if (!d || typeof d !== "object") return
    root.connected = d.connected === true
    if (!root.connected) { root.playing = false; return }
    root.playing = d.playing === true
    root.app = String(d.app || "").toLowerCase()
    root.source = String(d.source || "")
    root.title = String(d.title || "")
    root.artist = String(d.artist || "")
    root.cover = String(d.cover || "")
    root.lyrics = String(d.lyrics || "")
    if (/^#[0-9a-fA-F]{6}$/.test(String(d.accent || ""))) root.accent = d.accent
    if (Array.isArray(d.palette) && d.palette.length === 4
        && d.palette.every(function(c) { return /^#[0-9a-fA-F]{6}$/.test(String(c)) })) {
      root.pal0 = d.palette[0]; root.pal1 = d.palette[1]
      root.pal2 = d.palette[2]; root.pal3 = d.palette[3]
    }
    root.pos = Number(d.pos) || 0
    root.total = Number(d.total) || 0
    root.lag = Math.max(0, Math.min(1000, Number(d.lag) || 0))
    root.shuffle = String(d.shuffle || "off")
    root.repeat = String(d.repeat || "None")
    var vol = Number(d.volume)
    if (isFinite(vol) && vol >= 0 && Date.now() > root.volumeHoldUntil) root.volume = Math.round(Math.min(100, vol))
    root.prev = Array.isArray(d.prev) ? d.prev.slice(0, 3) : []
    root.next = Array.isArray(d.next) ? d.next.slice(0, 3) : []
    var rows = Array.isArray(d.rows) ? d.rows.slice(0, 12) : []
    var moved = root.rowsMoved(root.rows, rows)
    root.rows = rows
    if (moved !== 0) {
      slideAnim.stop()
      // no further than the 3 hidden rows each side can fill
      root.slide = Math.max(-3, Math.min(3, root.slide + moved))
      slideAnim.start()
    }
    root.browsing = d.browsing === true
  }

  function applyLevels(line) {
    var parts = line.split(";")
    var out = []
    for (var i = 0; i < parts.length && out.length < 128; i++) {
      if (parts[i] === "") continue
      var v = Number(parts[i]) / 1000
      out.push(isFinite(v) ? Math.max(0, Math.min(1, v)) : 0)
    }
    root.levels = out
  }

  // Jump to ms in the playing song (shown right away, confirmed by the bridge).
  function seek(ms) {
    if (root.total <= 0) return
    var t = Math.round(Math.max(0, Math.min(root.total - 500, ms)))
    root.pos = t
    root.send("seek " + t)
  }

  // Change MusicBee's volume by delta (shown right away, sent to the bridge).
  function changeVolume(delta) {
    if (root.volume < 0) return
    var v = Math.max(0, Math.min(100, root.volume + delta))
    root.volumeHoldUntil = Date.now() + 800
    if (v === root.volume) return
    root.volume = v
    root.send("volume " + v)
  }

  function send(cmd) { root.command(cmd) }
}
