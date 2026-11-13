#!/bin/sh
# Installs flatpak and flatpak-builder on a GitHub Actions Ubuntu runner, for scripts/package-flatpak.sh.
set -eu
sudo apt-get update -qq
sudo apt-get install -y -qq flatpak flatpak-builder appstream dbus-daemon > /dev/null
# Ubuntu 24.04 stops unprivileged user namespaces, which flatpak-builder's sandbox (bubblewrap) needs.
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
