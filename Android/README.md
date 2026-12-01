# Tokenmeter for Android

The mesh's [web dashboard](../docs/wiki/Mesh.md#the-web-dashboard) in an app, read only. It pairs once with the code
a machine's Mesh page shows, then opens the dashboard of whichever machine of the mesh answers: the one that answered
last, then every member's other addresses (Tailscale name, Tailscale address, address at home). It asks nothing else
of the network and can change nothing; every service checks that on every request.

A **Share** button's sheet ([Sharing](../docs/wiki/Sharing.md)) saves its picture in Pictures/Tokenmeter and hands it to
Android's share sheet, which a web view can't do on its own.

## Install

Download `Tokenmeter-<version>-android.apk` from the [latest release](https://github.com/tokenmeter1/Tokenmeter/releases/latest)
(or build it, below, or take `tokenmeter-android` from a CI run's artifacts), copy it to the phone and open it. Android asks once to allow installing apps from wherever you opened it (Files, a browser). With a cable:
`adb install -r Android/Tokenmeter.apk`.

Then, on any machine's Mesh page, press **Add a Viewer** and scan the QR code with the phone's camera. Android offers
to open the link in Tokenmeter, which pairs with it. Or open the app and type the machine (such as
`studio.tail1234.ts.net:7733`) and the six digits.

Away from home, switch the Tailscale app on: the app then reaches the machines by their Tailscale names.

When the machine the dashboard reads through stops answering (since 0.8.64), the app moves to the next machine of
the mesh that answers, on the same page: it asks its machine every 15 seconds while the dashboard shows, and after two
misses in a row tries the others, the one that stopped last. Nothing changes on the phone; any member lets the viewer
in. [More →](../docs/wiki/Mesh.md#when-the-viewers-machine-stops-answering)

## Built-in Tailscale

No Tailscale app on the phone, or another VPN in Android's one VPN slot? Press **Use Built-in Tailscale** (under
the pairing form, or on the screen that says no machine answered). The app then starts its own Tailscale node,
`tokenmeter-<phone model>`, and shows **Sign In to Tailscale**: sign in once in the browser and come back, and it
carries on by itself. An auth key from the Tailscale admin console (Settings › Keys) works instead of signing in; it
is forgotten once the node is on the tailnet.

The node is `tailnet/`, a small Go program on Tailscale's own `tsnet` library, built into the app as
`lib/arm64-v8a/libtailnet.so`. It runs in userspace: no VPN, no root, nothing else on the phone goes through it. It
listens on 127.0.0.1 only for this app, which gives it a new secret key each time (another app on the phone gets
403), and passes each request to the machine the app chose, over the tailnet. It sends no logs to Tailscale (built
with `ts_omit_logtail`). It runs while the app does and stops with it, so the dashboard reconnects when the app is
opened again. **Use the Tailscale App Instead** switches it off. In the Tailscale admin console it is a device like
any other; remove it there to take it off the tailnet.

It is there on arm64 phones (every current one) in builds made with Go; 32-bit phones get the app without it.

To forget the mesh, clear the app's storage in Android's settings, or remove the viewer on any Mesh page (the app
then asks to pair again).

## Build

```sh
ANDROID_HOME=~/Android/Sdk Android/build.sh
```

It needs the Android SDK with a platform (35, or `ANDROID_PLATFORM`) and build-tools, and a JDK 17 or later; it uses
the SDK's own tools (`aapt2`, `d8`, `zipalign`, `apksigner`), with no Gradle and no libraries. With Go 1.27.4 or
later on the PATH it also builds the built-in Tailscale (`tailnet/`, pure Go, no NDK; Go fetches `tailscale.com`
the first time); `TAILNET=0` leaves it out. The APK is about 8 MB with it.

It writes `Android/Tokenmeter.apk`, and the same file as `dist/Tokenmeter-<version>-android.apk` beside the other
packages, where `scripts/release.sh` finds it and uploads it with the release. Build a release's APK with your kept
key (below), so that phones with the app can install it over the one they have.

Android installs an update only over a build signed with the same key. The first build makes one at
`~/.android/tokenmeter-viewer.keystore`; keep it. To use your own, put `storeFile`, `storePassword`, `keyAlias` and
`keyPassword` in `Android/keystore.properties`. A CI build is signed with a key made for that run, so an update from
another run has to be installed over an uninstall.

## Files

| File | What |
|---|---|
| `src/…/MainActivity.java` | Pairing, finding a machine that answers, and the web view |
| `src/…/Mesh.java` | Asking a machine as the viewer: the signature (an HMAC-SHA256 of the method, path, time and viewer id, as members sign), the addresses, the pairing link |
| `src/…/Viewer.java` | The viewer's id, key and the mesh's addresses, kept in the app's private storage |
| `src/…/SharedPictures.java` | The Share sheet's Save and Share…: the page hands its picture over, and a read-only provider gives it to the share sheet |
| `src/…/Tailnet.java` | The built-in Tailscale: starting its node, its state and sign-in link, the key and the machine it passes requests to |
| `tailnet/` | The built-in Tailscale's node (Go, `tsnet`), with `go test` for its passing on and its key |
| `tests/app.sh` | Checks `Mesh.java` against two real services on a plain JVM, and with Go also through the node run with `-direct` (CI's android job) |
