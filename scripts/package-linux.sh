#!/bin/sh
# Builds the Linux download: dist/Tokenmeter-<version>-linux-<arch>.tar.gz, holding the `tokenmeter` service
# (with Swift's runtime linked in, so it needs no Swift on the machine it runs on), the KDE app and widget,
# and install.sh. Needs the Swift toolchain; run it on Linux.
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
version=${APP_VERSION:-0.6.17}
arch=$(uname -m)
name="Tokenmeter-$version-linux-$arch"

cd "$project_dir"
swift build -c release --static-swift-stdlib
stage="$project_dir/dist/$name"
rm -rf "$stage"
mkdir -p "$stage"
cp .build/release/tokenmeter Linux/install.sh Linux/tokenmeter.service LICENSE "$stage/"
cp -R Linux/kde "$stage/kde"
rm -rf "$stage/kde/mock"
# The window's source: install.sh compiles it when it can, so the task bar shows Tokenmeter's icon.
cp -R Linux/flatpak/window "$stage/window"
tar -C "$project_dir/dist" -czf "dist/$name.tar.gz" "$name"
rm -rf "$stage"
echo "dist/$name.tar.gz"
