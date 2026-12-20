# PyInstaller build of the standalone app, run from the repo root:
#   pyinstaller app/music-desktop.spec
# dist/Music Desktop/ (Windows, Linux) or dist/Music Desktop.app (macOS)
import os
import sys
from PyInstaller.utils.hooks import collect_data_files

root = os.path.abspath(os.path.join(SPECPATH, ".."))
shared = os.path.join(root, "shell-plugin")
datas = [(os.path.join(shared, f), "shell-plugin") for f in os.listdir(shared) if f.endswith(".qml")]
datas += [(os.path.join(root, "app", "qml"), "app/qml"), (os.path.join(root, "app", "fonts"), "app/fonts")]
datas += collect_data_files("imageio_ffmpeg")          # its own ffmpeg, for the covers' colours
datas += collect_data_files("soundcard")                # its C headers, read at import

a = Analysis([os.path.join(root, "app", "main.py")],
             pathex=[os.path.join(root, "app"), shared],
             datas=datas,
             hiddenimports=["bridge", "desktop_layer", "levels", "players"])
# Qt parts the widgets never use (PySide6 brings all of Qt: ~400 MB of it)
# (not ShaderTools: the frame's fade, Qt5Compat's OpacityMask, loads it)
UNUSED = ("WebEngine", "Qt3D", "3D", "Multimedia", "SpatialAudio", "Charts", "DataVisualization", "Graphs",
          "Location", "Positioning", "Pdf", "Designer", "TextToSpeech", "RemoteObjects", "Scxml", "Sensors",
          "WebView", "WebChannel", "WebSockets", "QtTest", "VirtualKeyboard", "Bluetooth", "Nfc", "SerialPort",
          "Sql", "Help", "Lottie", "QuickControls2Material", "QuickControls2Imagine",
          "QuickControls2Universal", "QuickControls2FluentWinUI3", "translations")
keep = lambda entries: [e for e in entries if not any(u in e[0] for u in UNUSED)]
a.binaries, a.datas = keep(a.binaries), keep(a.datas)

pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name="Music Desktop", console=False)
coll = COLLECT(exe, a.binaries, a.datas, name="Music Desktop")
if sys.platform == "darwin":
    app = BUNDLE(coll, name="Music Desktop.app", bundle_identifier="io.github.music-desktop",
                 info_plist={
                     "LSUIElement": True,              # no Dock icon: it lives in the menu bar
                     "NSAppleEventsUsageDescription": "Music Desktop shows what Music or Spotify is playing.",
                     "NSMicrophoneUsageDescription": "Music Desktop listens to a loopback device (BlackHole) to move the rays with the music.",
                 })
