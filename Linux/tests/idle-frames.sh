#!/bin/sh
# Checks that the KDE app stops drawing when nothing on the page changes. A page with sample data that stands still
# should draw no frames at all; before 0.6.13 two spinners running out of sight had the whole window drawn again at
# the screen's rate on every page. Opens the app's real pages with Qt's `qml` tool on a display of its own (Xvfb)
# and counts the frames the scene graph says it rendered.
#
#   Linux/tests/idle-frames.sh [path to Linux/kde]
#
# Needs qml (qml-qt6), the Qt Quick modules the app uses, and Xvfb. A page fails above its budget of frames a second.
set -eu

kde=$(realpath "${1:-$(dirname "$0")/../kde}")
work=$(mktemp -d)
app=
display=
trap '[ -n "$app" ] && kill $app 2>/dev/null || true; [ -n "$display" ] && kill $display 2>/dev/null || true; wait 2>/dev/null || true; rm -rf "$work"' EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }

qml=
for candidate in qml6 qml-qt6 /usr/lib/qt6/bin/qml /usr/lib64/qt6/bin/qml; do
    if command -v "$candidate" >/dev/null 2>&1; then qml=$candidate; break; fi
done
[ -n "$qml" ] || fail "Qt 6's qml tool isn't installed"
command -v Xvfb >/dev/null 2>&1 || fail "Xvfb isn't installed"

Xvfb :97 -screen 0 1400x900x24 >/dev/null 2>&1 &
display=$!
sleep 1

# frames <page> <seconds>: the frames drawn a second on that page, once it has settled.
frames() {
    log="$work/$1.log"
    DISPLAY=:97 XDG_RUNTIME_DIR="$work" QML_XHR_ALLOW_FILE_READ=1 QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$kde/ui" \
        QT_LOGGING_RULES="qt.scenegraph.time.renderloop.debug=true" \
        "$qml" "$kde/app/main.qml" -- --mock "file://$kde/mock" --page "$1" >"$log" 2>&1 &
    app=$!
    # The first page opens slowly on a cold or busy machine: wait for its first frame, then let it settle.
    for _ in $(seq 1 30); do grep -q "frame rendered in" "$log" 2>/dev/null && break; kill -0 $app 2>/dev/null || break; sleep 1; done
    sleep 8
    kill -0 $app 2>/dev/null || { cat "$log" >&2; fail "the app didn't open on $1"; }
    before=$(grep -c "frame rendered in" "$log" || true)
    sleep "$2"
    after=$(grep -c "frame rendered in" "$log" || true)
    kill $app 2>/dev/null; wait $app 2>/dev/null || true
    app=
    [ "$before" -gt 0 ] || { cat "$log" >&2; fail "nothing was drawn on $1, so nothing was measured"; }
    echo $(( (after - before) / $2 ))
}

# check <page> <most frames a second>
check() {
    drawn=$(frames "$1" 10)
    echo "$1: $drawn frames a second (at most $2)"
    [ "$drawn" -le "$2" ] || fail "$1 draws $drawn frames a second while nothing changes; something on it, or on a page out of sight, keeps moving"
}

# Pages that stand still between two reads of the service.
for page in usage settings engines performance models sessions insights lab mesh welcome; do check "$page" 1; done
# Gizmo's page: he moves for a few seconds after it opens, then stands still until he has something to say.
check gizmo 1
# The Monitor's sample data has a request an agent waits on, whose mark steps three times a second.
check monitor 5
echo "The app rests when nothing changes."
