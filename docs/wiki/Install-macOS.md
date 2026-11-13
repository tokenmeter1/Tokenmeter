# Install on macOS

You need a Mac with Apple silicon and macOS 14 or later.

## From the DMG

1. Download `Tokenmeter-<version>.dmg` from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases).
2. Open it and drag **Tokenmeter** into **Applications**.
3. Open Tokenmeter. The release DMG is signed ad hoc, not by an Apple Developer ID, so the first time macOS may refuse to open it: right-click the app, choose **Open**, and confirm. (Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Tokenmeter.app`.)

The gauge appears in the menu bar. Click it for the server list, or choose **Open Monitor** for the full window.

To start it at login, switch on **Open at Login** in Settings › General.

## Building it yourself

You need **Xcode 26 or later** (the Command Line Tools alone are not enough: they lack SwiftUI's macro plugin).

```sh
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
./build-library-app.sh     # builds Tokenmeter.app with Xcode, even if xcode-select points at the Command Line Tools
```

Quit a running copy before opening the new build:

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
