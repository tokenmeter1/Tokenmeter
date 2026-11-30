# Install on macOS

You need a Mac with Apple silicon and macOS 14 or later.

> No release has been published yet, so for now build from a clone (see below and [Development](Development.md)). The download steps apply once the first release is under Releases.

## From the DMG

1. Download `Tokenmeter-<version>.dmg` from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases).
2. Open it and drag **Tokenmeter** into **Applications**.
3. Open Tokenmeter. The release DMG is signed ad hoc, not by an Apple Developer ID, so the first time macOS may refuse to open it: right-click the app, choose **Open**, and confirm. (Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Tokenmeter.app`.)

The gauge appears in the menu bar. Click it for the server list, or choose **Open Monitor** for the full window.

To have the gauge at login, switch on **Open at Login** in Settings › General.

## The background service

The watching is done by Tokenmeter's service, as on Linux: counting, the Engine Proxies, agent reports, MCP, the status endpoint, alerts and the history keep going while the window is closed or Tokenmeter has quit, and it starts when you log in. The window only shows it and never does the work itself.

The service lives outside the app, in `~/Library/Application Support/Tokenmeter/service`, and macOS starts it from a launch agent in `~/Library/LaunchAgents` (`io.github.tokenmeter1.tokenmeter.service.plist`). Tokenmeter.app carries a copy and puts it there the first time it opens, and again whenever its own copy is later than the installed one; a later one that an update put there is kept. macOS says in a notification that a background item was added. (Before 0.7.13 the service ran from inside the app and was listed as Tokenmeter under Login Items; the first launch of a later version moves it.)

Settings › General › **Background Service** shows whether it answers and which version is installed, restarts it, and has **Start the Service at Login**. With that off, the service starts when Tokenmeter is opened and runs until you log out. Its alerts appear in Notification Center with Tokenmeter as their title, under Script Editor's name, since a program outside an app has no name of its own there.

### A Mac without the app, or without a screen

A Mac that only serves models needs no Tokenmeter.app. Take the service package, `tokenmeter-service-<version>-macos-arm64.tar.gz`, from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases) (or build it with `scripts/package-service.sh`), unpack it and run its installer:

```sh
tar -xzf tokenmeter-service-*-macos-arm64.tar.gz
cd tokenmeter-service-*-macos-arm64
./install.sh
```

It asks whether someone logs in to the Mac:

- **Yes** (`--login`): the service starts when you log in, as with the app. A Mac set to log in automatically counts.
- **No** (`--system`): the service starts when the Mac does, whether or not anyone is logged in, from a launch daemon in `/Library/LaunchDaemons` that runs as you. It asks for an administrator password. Such a service shows no alerts, as there is no screen session to show them in.

`--local-only` keeps other machines from reading it, and `--uninstall` removes it and keeps your history. Then put the Mac in your [mesh](Mesh.md): `~/Library/Application\ Support/Tokenmeter/service/tokenmeter join <address>`, or add it on the Mesh page of another machine. The system-wide way hasn't been tried on a real Mac yet.

If the window stays empty or `curl localhost:7733/status` doesn't answer with Tokenmeter quit:

- The service writes what it does, and why it stopped, to `~/Library/Logs/Tokenmeter/service.log`.
- Something else may hold the port: `lsof -nP -iTCP:7733 -sTCP:LISTEN` names it. An older `tokenmeter serve` started by hand is the usual one; stop it and the service takes over within a few seconds. Settings › General › Background Service says so too.
- The first time the service opens the port to other machines, macOS's firewall asks whether to allow it. Allow it (again after each build you make yourself, which is signed for this Mac only).

## Building it yourself

You need **Xcode 26 or later** (the Command Line Tools alone are not enough: they lack SwiftUI's macro plugin).

```sh
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
./build-library-app.sh     # builds Tokenmeter.app with Xcode, even if xcode-select points at the Command Line Tools
```

Quit a running copy before opening the new build (the new one restarts the background service with its own version):

```sh
pkill -x Tokenmeter
open Tokenmeter.app
```

To make a DMG, run `scripts/package.sh` (it writes `dist/Tokenmeter-<version>.dmg`). Signing and notarizing for sharing is covered in [Development](Development.md#signing-and-notarizing).

## The `tokenmeter` command

The app's binary doubles as a command-line tool. Link it into your path once (Settings has a button that copies this line):

```sh
sudo ln -sf /Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter /usr/local/bin/tokenmeter
```

See [Status endpoint and the `tokenmeter` command](Status-Endpoint.md) for what it does.

## Next

- [Engines](Engines.md): add servers on other ports or other Macs
- [What each page shows](Features.md)
