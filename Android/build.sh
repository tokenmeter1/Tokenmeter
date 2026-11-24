#!/bin/bash
# Builds Tokenmeter for Android (Android/Tokenmeter.apk) with the Android SDK's own tools: no Gradle, no libraries,
# nothing fetched. Needs ANDROID_HOME (or ANDROID_SDK_ROOT) with a platform (35 by default, ANDROID_PLATFORM) and
# build-tools, and a JDK 17 or later. To install: copy the .apk to the phone and open it (allow installing from that
# app once), or `adb install -r Android/Tokenmeter.apk`.
#
# Signing: Android installs an update only over a build signed with the same key, so the key is kept: the one
# Android/keystore.properties names (storeFile, storePassword, keyAlias, keyPassword), else
# ~/.android/tokenmeter-viewer.keystore, made on the first build. Keep that file to update the app later.
set -euo pipefail
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[ -n "$sdk" ] || { echo "Set ANDROID_HOME to the Android SDK." >&2; exit 1; }
platform=${ANDROID_PLATFORM:-35}
jar=$sdk/platforms/android-$platform/android.jar
[ -f "$jar" ] || { echo "No $jar: install the platform with sdkmanager \"platforms;android-$platform\"." >&2; exit 1; }
tools=$(ls -d "$sdk"/build-tools/* | sort -V | tail -1)
version=${APP_VERSION:-0.8.16}
IFS=. read -r major minor patch <<<"$version.0.0"
code=$((major * 10000 + minor * 100 + ${patch%%[^0-9]*}))

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir -p "$out/res" "$out/gen" "$out/classes" "$out/dex"
"$tools/aapt2" compile --dir res -o "$out/res"
"$tools/aapt2" link -I "$jar" --manifest AndroidManifest.xml --java "$out/gen" -o "$out/unsigned.apk" \
    --min-sdk-version 26 --target-sdk-version "$platform" --version-code "$code" --version-name "$version" "$out"/res/*.flat
javac --release 17 -Xlint:-options -classpath "$jar" -d "$out/classes" $(find src "$out/gen" -name '*.java')
"$tools/d8" --release --min-api 26 --lib "$jar" --output "$out/dex" $(find "$out/classes" -name '*.class')
(cd "$out/dex" && zip -q -j "$out/unsigned.apk" classes.dex)
"$tools/zipalign" -f -p 4 "$out/unsigned.apk" "$out/aligned.apk"

if [ -f keystore.properties ]; then
    get() { sed -n "s/^$1=//p" keystore.properties; }
    store=$(get storeFile); pass=$(get storePassword); alias=$(get keyAlias); keypass=$(get keyPassword)
else
    store=$HOME/.android/tokenmeter-viewer.keystore; pass=tokenmeter; alias=tokenmeter; keypass=tokenmeter
    if [ ! -f "$store" ]; then
        mkdir -p "$(dirname "$store")"
        keytool -genkeypair -keystore "$store" -storepass "$pass" -keypass "$keypass" -alias "$alias" -keyalg RSA \
            -keysize 3072 -validity 10000 -dname "CN=Tokenmeter viewer" >/dev/null 2>&1
        echo "Made a signing key at $store. Keep it: updates must be signed with it."
    fi
fi
"$tools/apksigner" sign --ks "$store" --ks-pass "pass:$pass" --key-pass "pass:$keypass" --ks-key-alias "$alias" \
    --out Tokenmeter.apk "$out/aligned.apk"
rm -f Tokenmeter.apk.idsig
echo "Built Android/Tokenmeter.apk ($version)"
