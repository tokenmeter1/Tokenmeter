#!/bin/sh
# Builds the service package for this kind of machine:
#
#   dist/tokenmeter-service-<version>-<os>-<arch>.tar.gz    (and its .sha256)
#
# It holds Tokenmeter's service: the `tokenmeter` program, install.sh, a `version` file and manifest.json (and on
# Linux the KDE app's pages and the Plasma widget, in pages/, which an update by the mesh puts in place).
# It is what a machine without a desktop installs, the same file the app packages carry inside, and what one
# machine hands another to install or update it. <os>-<arch> is linux-x86_64, linux-aarch64 or macos-arm64.
#
#   scripts/package-service.sh                run on the kind of machine the package is for (needs Swift)
#   TOKENMETER_BINARY=path scripts/package-service.sh    pack a service that is already built
#   TOKENMETER_APP=path/Tokenmeter.app                   on a Mac, also carry this Tokenmeter.app (of the same version), so
#                                                        a Mac updated with the package gets its window updated too. Without
#                                                        it, the Tokenmeter.app that build-library-app.sh left in the project
#                                                        folder is carried when its version is the package's.
#
# On a Mac, SIGN_IDENTITY signs the program with a Developer ID; without it the program is ad-hoc signed.
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
version=${APP_VERSION:-0.9.14}
case "$(uname -s)" in
  Darwin) os=macos ;;
  Linux) os=linux ;;
  *) echo "This script packs Tokenmeter's service for Linux and macOS, not $(uname -s). On Windows, Windows/build.ps1 builds it." >&2; exit 1 ;;
esac
arch=$(uname -m)
name="tokenmeter-service-$version-$os-$arch"

cd "$project_dir"
binary=${TOKENMETER_BINARY:-}
if [ -z "$binary" ]; then
  if [ "$os" = linux ]; then
    # Swift's runtime is linked in, so the machine it runs on needs no Swift.
    swift build -c release --static-swift-stdlib ${SWIFT_BUILD_FLAGS:-}
  else
    swift build -c release --product tokenmeter
  fi
  binary=.build/release/tokenmeter
fi
[ -x "$binary" ] || { echo "There is no service at $binary." >&2; exit 1; }

stage="$project_dir/dist/$name"
rm -rf "${stage:?}"
mkdir -p "$stage"
cp "$binary" "$stage/tokenmeter"
chmod 755 "$stage/tokenmeter"
cp LICENSE "$stage/"
printf '%s\n' "$version" > "$stage/version"
if [ "$os" = linux ]; then
  # Linux/install.sh installs only the service when there is no app next to it.
  cp Linux/install.sh Linux/tokenmeter.service "$stage/"
  # The app's pages and the Plasma widget, so a machine updated with the package (by the mesh) gets its window
  # and widget updated too, not only the service. In pages/, not kde/: install.sh takes a package without kde/ for
  # a service alone (a machine without a desktop).
  mkdir -p "$stage/pages"
  cp -R Linux/kde/ui Linux/kde/app Linux/kde/plasmoid "$stage/pages/"
else
  cp Mac/install-service.sh "$stage/install.sh"
  if [ -n "${SIGN_IDENTITY:-}" ]; then
    /usr/bin/codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$stage/tokenmeter"
  else
    /usr/bin/codesign --force --sign - "$stage/tokenmeter"
  fi
  app=${TOKENMETER_APP:-}
  if [ -z "$app" ] && [ -d "$project_dir/Tokenmeter.app" ] &&
     [ "$(/usr/bin/defaults read "$project_dir/Tokenmeter.app/Contents/Info" CFBundleShortVersionString 2>/dev/null)" = "$version" ]; then
    app="$project_dir/Tokenmeter.app"
  fi
  if [ -n "$app" ]; then
    /usr/bin/ditto "$app" "$stage/Tokenmeter.app"
    echo "The package carries $app."
  fi
fi
chmod 755 "$stage/install.sh"

sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
app_field=
if [ -d "$stage/Tokenmeter.app" ]; then app_field=", \"app\": \"$(sum "$stage/Tokenmeter.app/Contents/MacOS/Tokenmeter")\""; fi
cat > "$stage/manifest.json" <<MANIFEST
{"name": "tokenmeter-service", "version": "$version", "os": "$os", "arch": "$arch", "sha256": "$(sum "$stage/tokenmeter")"$app_field}
MANIFEST

tar -C "$project_dir/dist" -czf "dist/$name.tar.gz" "$name"
rm -rf "${stage:?}"
(cd dist && printf '%s  %s\n' "$(sum "$name.tar.gz")" "$name.tar.gz" > "$name.tar.gz.sha256")
echo "dist/$name.tar.gz"
