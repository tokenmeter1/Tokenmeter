#!/bin/sh
# Desktops other than Plasma (Linux/install.sh --check): the installer says which parts of Qt 6 the window still
# needs and the command that brings them, by the system's package manager; that GNOME shows no app icons without its
# extension; and that the widget is Plasma's alone. Nothing is installed: Qt's folder of modules, the package
# manager and the desktop's answer are stand-ins in a folder of their own.
#
#   Linux/tests/desktops.sh
set -eu

install=$(cd "$(dirname "$0")/.." && pwd)/install.sh
work=$(mktemp -d)
trap 'rm -rf "${work:?}" || true' EXIT
fail() { echo "FAILED: $1" >&2; [ -f "$work/said.txt" ] && sed 's/^/    /' "$work/said.txt" >&2; exit 1; }

# A PATH with only what the installer's check runs, so the package manager and the desktop are the stand-ins'.
tools=$work/bin
mkdir -p "$tools"
for tool in sh dirname tr sed grep cat; do ln -s "$(command -v $tool)" "$tools/$tool"; done
# Qt's qml tool is a stand-in too, so the answer is the same whether or not this machine has Qt.
printf '#!/bin/sh\nexit 0\n' > "$tools/qml6"; chmod 755 "$tools/qml6"
manager() { # the one package manager this "system" has
    rm -f "$tools/apt-get" "$tools/dnf" "$tools/pacman" "$tools/zypper"
    printf '#!/bin/sh\nexit 0\n' > "$tools/$1"; chmod 755 "$tools/$1"
}
watcher() { # what the session answers when asked whether something shows app icons: true, false, or none (no session)
    rm -f "$tools/gdbus"
    [ "$1" = none ] && return 0
    printf '#!/bin/sh\necho "(%s,)"\n' "$1" > "$tools/gdbus"; chmod 755 "$tools/gdbus"
}
qt() { # a folder of Qt's QML modules holding the ones named; "settings" puts Settings in QtCore, as Qt 6.5 and later do
    rm -rf "$work/qml"; mkdir -p "$work/qml"
    for module in "$@"; do
        [ "$module" = settings ] && { echo 'Component { name: "QQmlSettings" }' >> "$work/qml/QtCore/plugins.qmltypes"; continue; }
        folder=$work/qml/$(echo "$module" | tr . /)
        mkdir -p "$folder"; : > "$folder/qmldir"
        [ "$module" = QtCore ] && echo 'Component { name: "QQmlStandardPaths" }' > "$folder/plugins.qmltypes"
    done
    return 0
}
check() { # desktop name; leaves what was said in said.txt and the exit status in $status
    status=0
    env -i PATH="$tools" HOME="$work/home" XDG_CURRENT_DESKTOP="$1" DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere \
        TOKENMETER_QML_FOLDER="$work/qml" sh "$install" --check > "$work/said.txt" 2>&1 || status=$?
}
says() { grep -qF -- "$1" "$work/said.txt" || fail "$2"; }
says_not() { ! grep -qF -- "$1" "$work/said.txt" || fail "$2"; }
all="QtQuick QtQuick.Controls QtQuick.Layouts QtQuick.Templates QtQuick.Window QtQml.WorkerScript QtCore"

# Ubuntu 24.04 with only Qt's qml tool installed (Qt 6.4, where Settings are still in Qt.labs.settings).
manager apt-get; watcher true; qt QtQuick QtCore
check ubuntu:GNOME
[ "$status" = 1 ] || fail "a desktop that lacks parts of Qt was reported as ready"
says "QtQuick.Controls, QtQuick.Layouts, QtQuick.Templates, QtQuick.Window, QtQml.WorkerScript, Qt.labs.settings" "the missing parts of Qt weren't named"
says "sudo apt install qml6-module-qtquick-controls qml6-module-qtquick-layouts qml6-module-qtquick-templates qml6-module-qtquick-window qml6-module-qtqml-workerscript qml6-module-qt-labs-settings" \
    "Ubuntu's packages for the missing parts weren't named"
says "shows app icons in its notification area" "Ubuntu's GNOME, which has the extension on, wasn't said to show app icons"
says "for Plasma 6 only" "the widget wasn't said to be Plasma's alone"

# All of it there: nothing to install, on an old Qt (with Qt.labs.settings) and a new one (Settings in QtCore).
qt $all Qt.labs.settings
check ubuntu:GNOME
[ "$status" = 0 ] || fail "a desktop with all of Qt 6.4's parts was reported as lacking some"
says "Qt 6 has what it needs" "a complete Qt wasn't said to be complete"
says_not "apt install" "packages were asked for though nothing is missing"
qt $all settings
check KDE
[ "$status" = 0 ] || fail "Qt 6.5 and later, which need no Qt.labs.settings, were reported as lacking it"

# Fedora's GNOME: Qt comes in one package, and nothing shows app icons until the extension is there.
manager dnf; watcher false; qt QtCore
check GNOME
[ "$status" = 1 ] || fail "GNOME without its extension was reported as ready"
says "sudo dnf install qt6-qtdeclarative-devel" "Fedora's package wasn't named"
says "AppIndicator and KStatusNotifierItem Support" "GNOME's extension wasn't named"
says "sudo dnf install gnome-shell-extension-appindicator" "Fedora's package for the extension wasn't named"

# Another desktop with no tray on its panel, and an install over SSH (no session to ask).
manager pacman; qt $all settings
check XFCE
[ "$status" = 1 ] || fail "a desktop with no tray was reported as ready"
says "no notification area that shows app icons" "a desktop with no tray wasn't told so"
says_not "AppIndicator" "GNOME's extension was named on a desktop that isn't GNOME"
watcher none
check ""
[ "$status" = 0 ] || fail "with no session to ask, the check failed"
says "No desktop session to ask" "with no session to ask, the check didn't say so"

echo "ok: the installer's check names the missing parts of Qt and their packages, GNOME's extension, and Plasma's widget"
