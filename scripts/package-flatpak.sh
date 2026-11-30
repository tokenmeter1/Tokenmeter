#!/bin/sh
# Builds the Flatpak: dist/Tokenmeter-<version>-linux-<arch>.flatpak, a single-file bundle that installs with
# `flatpak install --user Tokenmeter-….flatpak` (or by opening it in Discover). It holds the KDE app, the Plasma
# widget and the `tokenmeter` service; see Linux/flatpak/tokenmeter-app for how the service runs.
#
# Run scripts/package-linux.sh first: it builds the service this packs (.build/release/tokenmeter).
# Needs flatpak and flatpak-builder; the KDE runtime and SDK are fetched from Flathub.
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
version=${APP_VERSION:-0.8.101}
arch=$(uname -m)
id=io.github.tokenmeter1.tokenmeter
name="Tokenmeter-$version-linux-$arch"

cd "$project_dir"
[ -x .build/release/tokenmeter ] || { echo "Build the service first: scripts/package-linux.sh" >&2; exit 1; }

# Everything the manifest names, gathered in one folder, with the version filled in.
stage="$project_dir/.build/flatpak"
rm -rf "$stage"
mkdir -p "$stage" dist
cp -R Linux/flatpak/window "$stage/window"
cp Linux/flatpak/$id.yml Linux/flatpak/host-setup.sh .build/release/tokenmeter "$stage/"
sed "s/@VERSION@/$version/" Linux/flatpak/tokenmeter-app > "$stage/tokenmeter-app"
sed -e "s/@VERSION@/$version/" -e "s/@DATE@/$(date -u +%Y-%m-%d)/" Linux/flatpak/$id.metainfo.xml > "$stage/$id.metainfo.xml"
cp -R Linux/kde "$stage/kde"
rm -rf "$stage/kde/mock"
printf '.pragma library\nvar version = "%s"\n' "$version" > "$stage/kde/app/AppVersion.js"

flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak-builder --user --install-deps-from=flathub --force-clean --disable-rofiles-fuse \
    --repo="$stage/repo" "$stage/build" "$stage/$id.yml"
flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
    "$stage/repo" "dist/$name.flatpak" "$id"
echo "dist/$name.flatpak"
