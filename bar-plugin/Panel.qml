import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// MusicBee on the bar: just the app icon while MusicBee is open. When another
// player plays instead (Spotify, VLC…; never browsers; remote.py follows it over
// MPRIS), it shows that app's icon and name, and the controls go to it.
// Left click opens a popup (like RAM/battery) with the big cover on top and
// the transport controls below. Right click: play/pause. Scroll: prev/next.
//
// MusicBee runs under Wine, so there is no MPRIS: state and commands go
// through the MusicBee Remote plugin (remote.py), with the window watcher
// (watch.sh/status.sh) and Wine command line (ctl.sh) as a fallback.
Panel {
  id: root
  moduleName: "mikhail.musicbee"
  ipcTarget: "mikhail.musicbee"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // The language: "" follows Omarchy's (Setup > Region > Language), else a
  // catalog picked in the popup, kept in ~/.local/state/mikhail.musicbee/language.
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/mikhail.musicbee"
  // Each has i18n/<value>.json; the value is Omarchy's code, so Auto finds it too.
  readonly property var languages: [
    { value: "", label: "Auto" },
    { value: "en", label: "English" }, { value: "ru", label: "Русский" }, { value: "es", label: "Español" },
    { value: "ca", label: "Català" }, { value: "fr", label: "Français" }, { value: "de", label: "Deutsch" },
    { value: "it", label: "Italiano" }, { value: "pt", label: "Português" }, { value: "pl", label: "Polski" },
    { value: "uk", label: "Українська" }, { value: "nl", label: "Nederlands" }, { value: "tr", label: "Türkçe" },
    { value: "ja", label: "日本語" }, { value: "zh-CN", label: "简体中文" }, { value: "ko", label: "한국어" }
  ]
  // Read with the shell's WatchedFile, which follows a path that changes.
  property Commons.WatchedFile languageFile: Commons.WatchedFile { path: root.stateDir + "/language" }
  readonly property string language: {
    var v = languageFile.text.trim()
    return languages.some(function(l) { return l.value === v }) ? v : ""
  }
  property Commons.WatchedFile pickedFile: Commons.WatchedFile {
    path: root.language !== "" ? root.localPath("i18n/" + root.language + ".json") : ""
  }
  readonly property var picked: {
    try { return root.language !== "" ? JSON.parse(pickedFile.text) : ({}) } catch (e) { return ({}) }
  }
  function tr(key) {
    var v = picked[key]
    return typeof v === "string" && v !== "" ? v : strings.t(key)
  }
  function setLanguage(v) {
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/language\"", "sh", root.stateDir, v])
  }

  function localPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }
  readonly property string watchScript: localPath("watch.sh")
  readonly property string ctlScript: localPath("ctl.sh")
  readonly property string remoteScript: localPath("remote.py")

  // Two sources:
  //  - remote.py talks to the MusicBee Remote plugin (127.0.0.1:3000): track,
  //    play state, cover, position and all commands, pushed the moment they
  //    change. This is the main source whenever the plugin is reachable.
  //  - watch.sh watches the MusicBee window: whether it is open at all (shows/
  //    hides the icon), and a fallback for track/state if the plugin is not
  //    loaded. Fallback commands go through ctl.sh (Wine command line).
  property bool remoteConnected: false
  // The popup's settings (desktop widgets, language) sit behind its gear.
  property bool showSettings: false
  onOpenedChanged: if (!opened) showSettings = false
  property string app: "musicbee"      // whose song this is (remote.py)
  readonly property bool otherApp: remoteConnected && app !== "musicbee"
  readonly property var appEntry: {
    var appsLoaded = DesktopEntries.applications.values.length   // look again once apps load (as the dock does)
    return otherApp && appsLoaded > 0 ? DesktopEntries.heuristicLookup(app) : null
  }
  readonly property string appName: !otherApp ? "MusicBee" : appEntry && appEntry.name ? appEntry.name : app
  readonly property string appIcon: otherApp && appEntry && appEntry.icon ? Quickshell.iconPath(appEntry.icon, true) : ""

  // Fallback only: MusicBee fades out ~2s before its audio stream reports
  // "paused", so watch.sh reports that disagree are ignored for a moment.
  property bool expectPlaying: false
  property double holdUntil: 0

  property bool running: false
  property bool playing: false
  property string artist: ""
  property string title: ""
  property string cover: ""

  property int posMs: 0
  property int totalMs: 0
  property double posStamp: 0          // when posMs was reported (for smooth ticking)
  property double nowMs: Date.now()

  readonly property url coverUrl: cover !== "" ? "file://" + cover : ""
  readonly property color ink: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property string trackText: title === "" ? root.tr("nothingPlaying").replace("%1", appName)
    : (artist !== "" ? title + " — " + artist : title)

  // Position shown in the popup: last report + time since, while playing.
  readonly property int livePosMs: {
    var p = posMs + (playing && posStamp > 0 ? Math.max(0, nowMs - posStamp) : 0)
    return totalMs > 0 ? Math.min(p, totalMs) : p
  }

  function safeCover(c) {
    c = String(c || "")
    return /^\/[^\n]*\.(jpg|png)$/.test(c) ? c : ""
  }

  function fmtTime(ms) {
    var s = Math.max(0, Math.floor(ms / 1000))
    var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60
    var mm = h > 0 ? (m < 10 ? "0" + m : "" + m) : "" + m
    return (h > 0 ? h + ":" : "") + mm + ":" + (r < 10 ? "0" + r : r)
  }

  // watch.sh line: window open/closed, plus fallback track/state.
  function applyStatus(text) {
    var s
    try { s = JSON.parse(String(text || "").trim()) } catch (e) { return }
    if (!s || typeof s !== "object") return
    running = s.running === true
    if (!running && otherApp) return    // MusicBee closed, but another player is shown
    if (!running) {
      playing = false; artist = ""; title = ""; cover = ""
      posMs = 0; totalMs = 0
      if (opened) close()
      return
    }
    if (remoteConnected) return          // the plugin knows better
    var reported = s.playing === true
    if (Date.now() < holdUntil && reported !== expectPlaying) {
      // still fading / not caught up yet: keep what the user just chose
    } else {
      holdUntil = 0
      playing = reported
    }
    artist = String(s.artist || "").slice(0, 200)
    title = String(s.title || "").slice(0, 200)
    cover = safeCover(s.cover)
  }

  // remote.py line: the full state from the plugin.
  function applyRemote(line) {
    var m
    try { m = JSON.parse(line) } catch (e) { return }
    if (!m || typeof m !== "object") return
    remoteConnected = m.connected === true
    app = String(m.app || "musicbee")
    if (!remoteConnected) {
      if (!running) { playing = false; artist = ""; title = ""; cover = ""; posMs = 0; totalMs = 0; if (opened) close() }
      return
    }
    holdUntil = 0
    playing = m.playing === true
    artist = String(m.artist || "").slice(0, 200)
    title = String(m.title || "").slice(0, 200)
    cover = safeCover(m.cover)
    if (typeof m.pos === "number" && typeof m.total === "number") {
      posMs = Math.max(0, m.pos)
      totalMs = Math.max(0, m.total)
      posStamp = Date.now()
      nowMs = posStamp
    }
  }

  readonly property var remoteCommands: ({ PlayPause: "playpause", Stop: "stop", Next: "next", Previous: "previous" })

  // Which way the cover flips on the next track change (+1 next, -1 previous).
  property int skipDir: 1

  function send(cmd) {
    if (cmd === "Next") skipDir = 1
    else if (cmd === "Previous") skipDir = -1
    if (remoteConnected && remoteCommands[cmd]) {
      if (cmd === "PlayPause") playing = !playing      // the plugin confirms in ~50ms
      remoteProc.write(remoteCommands[cmd] + "\n")
      return
    }
    if (cmd === "Focus") {
      Quickshell.execDetached(["bash", root.ctlScript, "Focus", otherApp ? app : "musicbee.exe"])
      return
    }
    // Fallback (plugin not loaded): Wine command line.
    var expect = null
    if (cmd === "PlayPause") expect = !playing
    else if (cmd === "Next" || cmd === "Previous") expect = true
    else if (cmd === "Stop") expect = false
    if (expect !== null) {
      expectPlaying = expect
      playing = expect
      holdUntil = Date.now() + 3500
    }
    Quickshell.execDetached(["bash", root.ctlScript, cmd])
  }

  function seekTo(ms) {
    if (!remoteConnected || totalMs <= 0) return
    var t = Math.max(0, Math.min(totalMs - 500, Math.round(ms)))
    posMs = t
    posStamp = Date.now()
    nowMs = posStamp
    remoteProc.write("seek " + t + "\n")
  }

  Process {
    id: watchProc
    command: ["bash", root.watchScript]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.applyStatus(line) }
    }
    onExited: restartWatch.start()
  }

  Timer { id: restartWatch; interval: 2000; onTriggered: watchProc.running = true }

  Process {
    id: remoteProc
    command: ["python3", "-I", root.remoteScript]
    running: true                     // also follows other players while MusicBee is closed
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) { root.applyRemote(line) }
    }
    onExited: { root.remoteConnected = false; restartRemote.start() }
  }

  Timer { id: restartRemote; interval: 3000; onTriggered: remoteProc.running = true }

  // Ticks the clock between reports, only while the popup shows it.
  Timer {
    interval: 250
    repeat: true
    running: root.opened && root.playing && root.remoteConnected
    onTriggered: root.nowMs = Date.now()
  }

  visible: running || otherApp
  implicitWidth: visible ? button.implicitWidth : 0
  implicitHeight: button.implicitHeight

  // ---------------------------------------------------------- rounded cover
  component Cover: Item {
    id: coverItem
    property real radius: Style.space(4)
    property real glyphScale: 0.6
    property int decodeSize: 64

    // Two images take turns: the new cover loads into the back one while the
    // front one keeps showing, then the face turns away and comes back with it.
    property bool frontA: true
    property bool pending: false
    readonly property Image front: frontA ? imgA : imgB
    readonly property Image back: frontA ? imgB : imgA
    property int dir: 1          // +1 next, -1 previous

    Component.onCompleted: imgA.source = root.coverUrl
    Connections {
      target: root
      function onCoverUrlChanged() {
        coverItem.pending = true
        coverItem.back.source = root.coverUrl
        coverItem.tryFlip()
      }
    }
    function tryFlip() {
      if (!pending || back.status === Image.Loading) return
      pending = false
      dir = root.skipDir
      root.skipDir = 1
      // fast skipping: the back cover already holds the newest song, so just
      // slide again from the start
      shine.opacity = 0
      flip.restart()
    }

    Image {
      id: imgA
      anchors.fill: parent
      sourceSize.width: coverItem.decodeSize
      sourceSize.height: coverItem.decodeSize
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
      mipmap: true
      visible: false
      onStatusChanged: coverItem.tryFlip()
    }
    Image {
      id: imgB
      anchors.fill: parent
      sourceSize.width: coverItem.decodeSize
      sourceSize.height: coverItem.decodeSize
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
      mipmap: true
      visible: false
      onStatusChanged: coverItem.tryFlip()
    }

    // Blurred copy behind the popup content, tinting it with the cover.
    MultiEffect {
      id: glow
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.top
      anchors.topMargin: parent.height * 0.25
      width: parent.width * 1.1
      height: parent.height * 1.3
      source: coverItem.front
      visible: coverItem.front.status === Image.Ready
      blurEnabled: true
      blur: 1
      blurMax: 64
      saturation: 0.3
      opacity: 0.35
    }

    Rectangle {
      id: mask
      width: coverItem.width
      height: coverItem.height
      radius: coverItem.radius
      visible: false
      layer.enabled: true
    }

    // A strip of two covers, like a list scrolled by one item: the old cover
    // slides out and the new one follows it in (direction = next/previous).
    property real slide: 0                   // 0 old in place .. 1 new in place
    readonly property real step: width + Style.space(12)

    Item {
      id: strip
      anchors.fill: parent
      // rounded window instead of clip: so the edge cut is rounded too
      layer.enabled: true
      layer.effect: MultiEffect { maskEnabled: true; maskSource: mask }

      Repeater {
        model: 2
        delegate: Item {
          id: card
          required property int index
          readonly property Image art: index === 0 ? imgA : imgB
          readonly property bool isFront: (index === 0) === coverItem.frontA
          width: coverItem.width
          height: coverItem.height
          x: isFront ? -coverItem.dir * coverItem.slide * coverItem.step
                     : coverItem.dir * (1 - coverItem.slide) * coverItem.step
          visible: isFront || coverItem.slide > 0

          Rectangle {
            anchors.fill: parent
            radius: coverItem.radius
            color: Qt.rgba(0.2, 0.2, 0.2, 1)
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.12)
            visible: card.art.status !== Image.Ready
            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: "󰝚"
              color: root.ink
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Math.round(Math.min(coverItem.width, coverItem.height) * coverItem.glyphScale)
            }
          }

          MultiEffect {
            anchors.fill: parent
            source: card.art
            maskEnabled: true
            maskSource: mask
            visible: card.art.status === Image.Ready
          }
        }
      }
    }

    // Gloss that sweeps across as the new cover settles.
    Item {
      anchors.fill: parent
      layer.enabled: true
      layer.effect: MultiEffect { maskEnabled: true; maskSource: mask }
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

    SequentialAnimation {
      id: flip
      ParallelAnimation {
        SequentialAnimation {
          NumberAnimation { target: coverItem; property: "slide"; from: 0; to: 1; duration: Style.duration(380); easing.type: Easing.OutCubic }
          // the new cover is now in place: make it the front one
          ScriptAction { script: { coverItem.frontA = !coverItem.frontA; coverItem.slide = 0 } }
        }
        SequentialAnimation {
          NumberAnimation { target: glow; property: "opacity"; to: 0; duration: Style.duration(380) }  // hidden until the fronts swap
          NumberAnimation { target: glow; property: "opacity"; to: 0.35; duration: Style.duration(450); easing.type: Easing.OutCubic }
        }
        SequentialAnimation {
          PauseAnimation { duration: Style.duration(260) }
          PropertyAction { target: shine; property: "opacity"; value: 1 }
          NumberAnimation { target: shine; property: "x"; from: -shine.width * 2; to: coverItem.width + shine.width; duration: Style.duration(420); easing.type: Easing.InOutQuad }
          PropertyAction { target: shine; property: "opacity"; value: 0 }
        }
      }
    }
  }

  // ------------------------------------------------------------- bar cover
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    labelText: ""
    hasVisualContent: true
    slotSize: barIcon.width + Style.space(10)
    tooltipText: root.opened ? "" : root.trackText

    onPressed: function(b) {
      if (b === Qt.RightButton) root.send("PlayPause")
      else if (b === Qt.MiddleButton) root.send("Next")
      else root.toggle()
    }

    // MusicBee's bee as a one-color glyph: icon-mono.png is only a shape
    // (alpha), painted in the bar's foreground like the other bar icons.
    Item {
      id: barIcon
      anchors.centerIn: parent
      readonly property real d: Math.min(button.height - Style.space(6), Style.space(20))
      readonly property real radius: Style.space(4)
      width: d
      height: d
      scale: button.pressScale
      opacity: root.playing || root.opened ? 1 : 0.75
      Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

      // Same trick the shell uses for one-colour notification icons:
      // brighten to a silhouette, then tint with the bar's text colour.
      Image {
        anchors.fill: parent
        source: root.appIcon !== "" ? root.appIcon : Qt.resolvedUrl("icon-mono.png")
        sourceSize.width: 64
        sourceSize.height: 64
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        // Only the bee is a bare shape to tint; another app keeps its own colours.
        layer.enabled: root.appIcon === ""
        layer.effect: MultiEffect {
          brightness: 0.45
          colorization: 1.0
          colorizationColor: button.foreground
        }
      }
    }

    // Thin ring while the popup is open, like the other capsules light up.
    Rectangle {
      anchors.centerIn: barIcon
      width: barIcon.width + Style.space(4)
      height: width
      radius: barIcon.radius + Style.space(2)
      color: "transparent"
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, root.opened || button.tooltipHovered ? 0.35 : 0)
      Behavior on border.color { ColorAnimation { duration: Style.duration(140) } }
    }

    WheelHandler {
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      onWheel: function(event) {
        if (event.angleDelta.y > 0) root.send("Previous")
        else if (event.angleDelta.y < 0) root.send("Next")
      }
    }
  }

  // --------------------------------------------- desktop widget settings
  // The MusicBee desktop widgets (mikhail.musicbee-desktop) keep their
  // settings in small state files; the switches in the popup write them and
  // the widgets follow the change right away.
  readonly property string deskStateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/mikhail.musicbee-desktop"
  property bool deskOn: false
  property bool deskHideOnWindows: true

  function writeDeskSetting(name, on) {
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$3\" > \"$1/$2\"", "sh", root.deskStateDir, name, on ? "1" : "0"])
  }

  FileView {
    path: root.deskStateDir + "/enabled"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.deskOn = text().trim() === "1"
  }

  // The centre widget's effects: effects.json {"rays": false, ...}, a missing
  // name means on. The frame has its own file (off unless "1"); a click on
  // the cover writes it too.
  readonly property var deskFxNames: ["rays", "spin", "halo", "breathe", "rings", "sparks", "aura", "frame"]
  property var deskFx: ({})
  property bool deskFrame: false
  function deskFxOn(name) { return name === "frame" ? root.deskFrame : root.deskFx[name] !== false }
  function writeDeskFx(next) {
    root.deskFx = next
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/effects.json\"",
                             "sh", root.deskStateDir, JSON.stringify(next)])
  }
  function setDeskFx(name, on) {
    if (name === "frame") { root.deskFrame = on; root.writeDeskSetting("frame", on); return }
    var next = Object.assign({}, root.deskFx)
    next[name] = on
    root.writeDeskFx(next)
  }
  // Effects that have a colour: the cover's ("") or one picked here.
  readonly property var deskFxColored: ["rays", "halo", "rings", "sparks", "aura", "frame"]
  readonly property var deskSwatches: ["#ffffff", "#f5c451", "#ff8a3c", "#ff4d5e", "#ff5fd2",
                                       "#a66bff", "#4d8dff", "#3ce0e0", "#5ee07a"]
  // the effect whose colour row is open ("" = none)
  property string deskColorFor: ""
  onShowSettingsChanged: deskColorFor = ""
  function deskFxColor(name) {
    var c = String(root.deskFx["color_" + name] || "")
    return /^#[0-9a-fA-F]{6}$/.test(c) ? c : ""
  }
  function setDeskFxColor(name, hex) {
    var next = Object.assign({}, root.deskFx)
    if (hex) next["color_" + name] = hex
    else delete next["color_" + name]
    root.writeDeskFx(next)
  }

  FileView {
    path: root.deskStateDir + "/effects.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try { var d = JSON.parse(text()); root.deskFx = d && typeof d === "object" ? d : {} }
      catch (e) { root.deskFx = {} }
    }
  }

  FileView {
    path: root.deskStateDir + "/frame"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.deskFrame = text().trim() === "1"
  }

  FileView {
    path: root.deskStateDir + "/hide-on-windows"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    // a missing file means on
    onLoaded: root.deskHideOnWindows = text().trim() !== "0"
  }

  // ----------------------------------------------------------------- popup
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(300))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.send("PlayPause")
      onMoveRequested: function(dx, dy) {
        if (dx < 0) root.send("Previous")
        else if (dx > 0) root.send("Next")
      }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(12)

        // ---- settings (the gear): instead of the player while open
        Column {
          width: parent.width
          spacing: Style.space(4)
          visible: root.showSettings

          Item {
            width: parent.width
            height: backGear.implicitHeight
            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: root.tr("settings")
              color: root.ink
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            Button {
              id: backGear
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰒓"
              tooltipText: root.tr("settings")
              foreground: Commons.Color.accent
              horizontalPadding: Style.spacing.controlPaddingX
              verticalPadding: Style.spacing.controlPaddingY
              onClicked: root.showSettings = false
            }
          }

          Toggle {
            width: parent.width
            label: root.tr("desktopWidgets")
            foreground: root.ink
            fontFamily: root.fontFamily
            checked: root.deskOn
            onClicked: { root.deskOn = !root.deskOn; root.writeDeskSetting("enabled", root.deskOn) }
          }

          Toggle {
            width: parent.width
            enabled: root.deskOn
            opacity: enabled ? 1 : 0.45
            label: root.tr("hideOnWindows")
            foreground: root.ink
            fontFamily: root.fontFamily
            checked: root.deskHideOnWindows
            onClicked: { root.deskHideOnWindows = !root.deskHideOnWindows; root.writeDeskSetting("hide-on-windows", root.deskHideOnWindows) }
          }

          Text {
            width: parent.width
            topPadding: Style.space(6)
            text: root.tr("effects")
            color: root.ink
            opacity: root.deskOn ? 0.6 : 0.3
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }

          // one small chip per effect, lit while on (a click switches it)
          Flow {
            width: parent.width
            spacing: Style.space(4)
            enabled: root.deskOn
            opacity: enabled ? 1 : 0.45

            Repeater {
              model: root.deskFxNames
              delegate: Rectangle {
                id: chip
                required property string modelData
                readonly property bool on: root.deskFxOn(modelData)
                width: chipText.implicitWidth + Style.space(14)
                height: chipText.implicitHeight + Style.space(6)
                radius: height / 2
                color: on ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, chipHit.containsMouse ? 0.35 : 0.25)
                          : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, chipHit.containsMouse ? 0.12 : 0.06)
                border.width: 1
                border.color: on ? Commons.Color.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.18)
                Accessible.role: Accessible.CheckBox
                Accessible.name: chipText.text
                Accessible.checked: on
                readonly property bool colored: root.deskFxColored.indexOf(modelData) >= 0
                readonly property string own: root.deskFxColor(modelData)
                Text {
                  id: chipText
                  anchors.verticalCenter: parent.verticalCenter
                  x: Style.space(7)
                  // room on the right for the colour dot
                  rightPadding: chip.colored ? Style.space(14) : 0
                  text: root.tr("fx_" + chip.modelData)
                  color: root.ink
                  opacity: chip.on ? 1 : 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body - 2
                }
                MouseArea {
                  id: chipHit
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setDeskFx(chip.modelData, !chip.on)
                }
                // the effect's colour: a cover-coloured ring for "the cover's",
                // filled for its own; a click opens the colour row
                Rectangle {
                  visible: chip.colored
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(10)
                  height: width
                  radius: width / 2
                  color: chip.own !== "" ? chip.own : "transparent"
                  border.width: root.deskColorFor === chip.modelData ? 2 : 1
                  border.color: chip.own !== "" ? Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.5) : root.ink
                  Text {
                    visible: chip.own === ""
                    anchors.centerIn: parent
                    text: "◐"
                    color: root.ink
                    font.pixelSize: parent.width - 2
                  }
                  MouseArea {
                    anchors.fill: parent
                    anchors.margins: -Style.space(4)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.deskColorFor = root.deskColorFor === chip.modelData ? "" : chip.modelData
                  }
                }
              }
            }
          }

          Item {
            width: parent.width
            height: langList.implicitHeight
            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: root.tr("language")
              color: root.ink
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
            Dropdown {
              id: langList
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(160)
              showLabel: false
              options: root.languages.map(function(l) { return l.value === "" ? { value: "", label: root.tr("auto") } : l })
              value: root.language
              fontFamily: root.fontFamily
              onChanged: function(v) { root.setLanguage(v) }
            }
          }

          // the colour of the effect whose dot was clicked
          Flow {
            width: parent.width
            visible: root.deskColorFor !== "" && root.deskOn
            spacing: Style.space(4)
            Text {
              height: Style.space(20)
              verticalAlignment: Text.AlignVCenter
              rightPadding: Style.space(2)
              text: root.tr("fx_" + root.deskColorFor) + ":"
              color: root.ink
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.body - 2
            }
            Rectangle {
              readonly property bool picked: root.deskFxColor(root.deskColorFor) === ""
              width: coverText.implicitWidth + Style.space(12)
              height: Style.space(20)
              radius: height / 2
              color: picked ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25) : "transparent"
              border.width: 1
              border.color: picked ? Commons.Color.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.25)
              Accessible.role: Accessible.RadioButton
              Accessible.name: coverText.text
              Text {
                id: coverText
                anchors.centerIn: parent
                text: root.tr("fx_cover")
                color: root.ink
                font.family: root.fontFamily
                font.pixelSize: Style.font.body - 2
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.setDeskFxColor(root.deskColorFor, "")
              }
            }
            Repeater {
              model: root.deskSwatches
              delegate: Rectangle {
                required property string modelData
                readonly property bool picked: root.deskFxColor(root.deskColorFor).toLowerCase() === modelData
                width: Style.space(20)
                height: width
                radius: width / 2
                color: modelData
                border.width: picked ? 2 : 1
                border.color: picked ? root.ink : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.25)
                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setDeskFxColor(root.deskColorFor, parent.modelData)
                }
              }
            }
          }

          // room for the language list (up to 8 rows) inside the popup, only
          // while it is open: the popup grows for it and shrinks back after
          Item {
            width: 1
            height: langList.popupOpen
              ? Math.min(langList.options.length, 8) * (Style.spacing.popupRowHeight + Style.spacing.labelGap)
              : 0
          }
        }

        // ---- big cover (click: open MusicBee)
        Cover {
          visible: !root.showSettings
          id: bigCover
          width: parent.width
          height: width
          radius: Style.space(10)
          glyphScale: 0.35
          decodeSize: 512

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: { root.send("Focus"); root.close() }
          }
        }

        // ---- title / artist
        Column {
          visible: !root.showSettings
          width: parent.width
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: root.title !== "" ? root.title : root.tr("nothingPlaying").replace("%1", root.appName)
            color: root.ink
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            visible: text !== ""
            text: root.artist
            color: root.ink
            opacity: 0.65
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }

        // ---- time + seek bar (click, drag or scroll to move in the song)
        Item {
          id: seek
          width: parent.width
          visible: !root.showSettings && root.remoteConnected && root.totalMs > 0
          implicitHeight: track.height + Style.space(6) + timeRow.implicitHeight

          property bool dragging: false
          property real dragFrac: 0
          readonly property real frac: dragging ? dragFrac
            : (root.totalMs > 0 ? Math.max(0, Math.min(1, root.livePosMs / root.totalMs)) : 0)

          Rectangle {
            id: track
            anchors.top: parent.top
            anchors.topMargin: Style.space(4)
            width: parent.width
            height: seekArea.containsMouse || seek.dragging ? Style.space(6) : Style.space(4)
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.14)
            Behavior on height { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            Rectangle {
              width: Math.max(parent.height, parent.width * seek.frac)
              height: parent.height
              radius: parent.radius
              color: root.ink
              opacity: 0.85
            }

            Rectangle {
              readonly property real d: Style.space(12)
              width: d; height: d; radius: d / 2
              x: Math.max(0, Math.min(parent.width - d, parent.width * seek.frac - d / 2))
              anchors.verticalCenter: parent.verticalCenter
              color: root.ink
              visible: seekArea.containsMouse || seek.dragging
            }
          }

          MouseArea {
            id: seekArea
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: track.verticalCenter
            height: Style.space(18)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            function fracAt(x) { return Math.max(0, Math.min(1, x / width)) }
            onPressed: function(mouse) { seek.dragFrac = fracAt(mouse.x); seek.dragging = true }
            onPositionChanged: function(mouse) { if (seek.dragging) seek.dragFrac = fracAt(mouse.x) }
            onReleased: function(mouse) {
              if (!seek.dragging) return
              seek.dragging = false
              root.seekTo(fracAt(mouse.x) * root.totalMs)
            }
            onCanceled: seek.dragging = false
            // Scroll: 5 s per notch (up = forward).
            onWheel: function(wheel) {
              var step = wheel.angleDelta.y > 0 ? 5000 : (wheel.angleDelta.y < 0 ? -5000 : 0)
              if (step !== 0) root.seekTo(root.livePosMs + step)
            }
          }

          Item {
            id: timeRow
            anchors.top: track.bottom
            anchors.topMargin: Style.space(6)
            width: parent.width
            implicitHeight: curText.implicitHeight

            Text {
              id: curText
              textFormat: Text.PlainText
              anchors.left: parent.left
              text: root.fmtTime(seek.dragging ? seek.dragFrac * root.totalMs : root.livePosMs)
              color: root.ink
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.features: { "tnum": 1 }
            }

            Text {
              textFormat: Text.PlainText
              anchors.right: parent.right
              text: root.fmtTime(root.totalMs)
              color: root.ink
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.features: { "tnum": 1 }
            }
          }
        }

        // ---- controls (below the cover)
        Row {
          visible: !root.showSettings
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(6)
          // Transport controls keep their order in every language.
          LayoutMirroring.enabled: false
          LayoutMirroring.childrenInherit: true

          Button {
            iconText: "󰓛"
            tooltipText: root.tr("stop")
            foreground: root.ink
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.controlPaddingX
            verticalPadding: Style.spacing.controlPaddingY
            onClicked: root.send("Stop")
          }

          Button {
            iconText: "󰒮"
            tooltipText: root.tr("previous")
            foreground: root.ink
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.controlPaddingX
            verticalPadding: Style.spacing.controlPaddingY
            onClicked: root.send("Previous")
          }

          Button {
            iconText: root.playing ? "󰏤" : "󰐊"
            tooltipText: root.playing ? root.tr("pause") : root.tr("play")
            foreground: root.ink
            bordered: true
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.panelGap
            verticalPadding: Style.spacing.controlPaddingY
            iconSize: Style.font.iconLarge
            onClicked: root.send("PlayPause")
          }

          Button {
            iconText: "󰒭"
            tooltipText: root.tr("next")
            foreground: root.ink
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.controlPaddingX
            verticalPadding: Style.spacing.controlPaddingY
            onClicked: root.send("Next")
          }

          Button {
            iconText: "󰏌"
            tooltipText: root.tr("openApp").replace("%1", root.appName)
            foreground: root.ink
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.controlPaddingX
            verticalPadding: Style.spacing.controlPaddingY
            onClicked: { root.send("Focus"); root.close() }
          }

          Button {
            iconText: "󰒓"
            tooltipText: root.tr("settings")
            foreground: root.showSettings ? Commons.Color.accent : root.ink
            anchors.verticalCenter: parent.verticalCenter
            horizontalPadding: Style.spacing.controlPaddingX
            verticalPadding: Style.spacing.controlPaddingY
            onClicked: root.showSettings = !root.showSettings
          }
        }
      }
    }
  }
}
