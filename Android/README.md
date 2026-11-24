# Tokenmeter for Android

The mesh's [web dashboard](../docs/wiki/Mesh.md#the-web-dashboard) in an app, read only. It pairs once with the code
a machine's Mesh page shows, then opens the dashboard of whichever machine of the mesh answers: the one that answered
last, then every member's other addresses (Tailscale name, Tailscale address, address at home). It asks nothing else
of the network and can change nothing; every service checks that on every request.

## Install

Build it (below), or take `tokenmeter-android` from a CI run's artifacts, copy `Tokenmeter.apk` to the phone and open
it. Android asks once to allow installing apps from wherever you opened it (Files, a browser). With a cable:
`adb install -r Android/Tokenmeter.apk`.

Then, on any machine's Mesh page, press **Add a Viewer** and scan the QR code with the phone's camera. Android offers
to open the link in Tokenmeter, which pairs with it. Or open the app and type the machine (such as
`studio.tail1234.ts.net:7733`) and the six digits.

Away from home, switch the Tailscale app on: the app then reaches the machines by their Tailscale names.

To forget the mesh, clear the app's storage in Android's settings, or remove the viewer on any Mesh page (the app
then asks to pair again).

## Build

```sh
ANDROID_HOME=~/Android/Sdk Android/build.sh
```

It needs the Android SDK with a platform (35, or `ANDROID_PLATFORM`) and build-tools, and a JDK 17 or later; it uses
the SDK's own tools (`aapt2`, `d8`, `zipalign`, `apksigner`), with no Gradle and no libraries, and fetches nothing.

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
| `tests/app.sh` | Checks `Mesh.java` against two real services on a plain JVM (CI's android job) |
