# music-desktop: notes for Claude (Linux and Windows)

I write the code on Linux (Omarchy) and test the Windows build on a real Windows PC.
Both computers share this repo through git: pull before you start and push when you
finish, so the two never drift. Fix things wherever the session is; the code is the same.

## What runs where

| Part | Runs on | Built by |
| --- | --- | --- |
| `app/` standalone app (Python + PySide6) | Windows, macOS, Linux | PyInstaller via `.github/workflows/app.yml` |
| `musicbee-plugin/` `mb_DesktopMode.dll` (C#, .NET 4) | MusicBee on Windows or in Wine | `musicbee-plugin/build.sh`, with csc.exe inside the Wine prefix |
| `shell-plugin/`, `bar-plugin/` (QML) | Omarchy only | nothing to build |

- `app/` shares its views and `bridge.py` with the shell plugin: a change to either shows in both.
- The live copy of the shell plugin is `~/.config/omarchy/plugins/mikhail.musicbee-desktop`; keep `shell-plugin/` in sync with it.
- On Windows, ignore `shell-plugin/`, `bar-plugin/`, `install.sh` and `uninstall.sh`: they are Omarchy-only.

## Run and test

```sh
python3 -m venv app/.venv                      # Windows: py -m venv app\.venv
app/.venv/bin/pip install -r app/requirements.txt
app/.venv/bin/python app/main.py               # Windows: app\.venv\Scripts\python app\main.py
python app/levels.py                           # self-check, also run in CI
python app/audio_check.py                      # the audio listener's child process (needs a sound device)
```

Windows builds come only from CI: run the `app` workflow by hand (`gh workflow run app.yml`),
or push a `v*` tag for a release. CI starts the built app offscreen and checks its log.

## Debugging on Windows

- Read the log first: `%APPDATA%\music-desktop\Music Desktop\log.txt` (the app and Qt both write there).
  A healthy start has a `running` line and an `audio: ` line, and no `listener stopped`.
- The player is MusicBee with the MusicBee Remote plugin (TCP :3000). Otherwise the app uses
  any player in the Windows media controls (not browsers). Those players can't change volume
  or play a song picked from the list, because the media controls don't offer that. This is
  a known limit, not a bug.
- Audio levels use the output's loopback (`soundcard`), in a child process, so a crash there
  can't kill the app. `soundcard` must set COM up itself, in its one long-lived audio thread:
  setting COM up earlier broke the levels and crashed the app (commit 7d8df7b).
- Wine is not Windows: a bug seen on only one of them is real. Say which one it was in the commit.

## Rules

- Commit messages: `Area: what changes for the user`, with Area being App, CI, Build and so on, as in `git log`.
- `MusicBeeInterface.cs` is downloaded at build time and git-ignored; don't commit it.
- The public repo is github.com/driner2/music-desktop: no personal paths or secrets in commits.
