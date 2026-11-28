#!/bin/sh
# Checks that Gizmo, in the corner of the KDE window, still finds what he points at: opens each page on the sample
# answers (Linux/kde/mock, whose gizmo/notes/<page>.json pops up with a note about a figure) and has him point at
# it. A page change that drops a figure's objectName ("figure:<id>") fails here.
#
#   Linux/tests/gizmo-screens.sh [path to Linux/kde]
#
# Needs qml (qml-qt6), the Qt Quick modules the app uses and Xvfb.
set -eu

kde=$(realpath "${1:-$(dirname "$0")/../kde}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }

qml=
for candidate in qml6 qml-qt6 /usr/lib/qt6/bin/qml /usr/lib64/qt6/bin/qml; do
    if command -v "$candidate" >/dev/null 2>&1; then qml=$candidate; break; fi
done
[ -n "$qml" ] || fail "Qt 6's qml tool isn't installed"
command -v Xvfb >/dev/null 2>&1 || fail "Xvfb isn't installed"
Xvfb :95 -screen 0 1180x800x24 >/dev/null 2>&1 &
pids="$pids $!"
sleep 1

for page in monitor insights usage performance sessions; do
    log="$work/$page.log"
    DISPLAY=:95 XDG_RUNTIME_DIR="$work" XDG_CONFIG_HOME="$work/config" QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$kde/ui" \
        QML_XHR_ALLOW_FILE_READ=1 timeout 12 "$qml" "$kde/app/main.qml" -- --mock "$kde/mock" --page "$page" --gizmo-point >"$log" 2>&1 || true
    pointed=$(sed -n 's/.*GIZMO-POINT //p' "$log" | tail -1)
    case "$pointed" in
        *" found") echo "$page: Gizmo points at ${pointed% found}" ;;
        "") tail -20 "$log" >&2; fail "$page: Gizmo never popped up" ;;
        *) fail "$page: Gizmo can't find ${pointed% missing}" ;;
    esac
done

# Each page's tour: every stop is on the page.
for page in monitor insights usage performance sessions lab agents mesh; do
    log="$work/tour-$page.log"
    DISPLAY=:95 XDG_RUNTIME_DIR="$work" XDG_CONFIG_HOME="$work/config" QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$kde/ui" \
        QML_XHR_ALLOW_FILE_READ=1 timeout 11 "$qml" "$kde/app/main.qml" -- --mock "$kde/mock" --page "$page" --gizmo-tour >"$log" 2>&1 || true
    stops=$(grep -c "GIZMO-TOUR .* found" "$log" || true)
    missing=$(sed -n 's/.*GIZMO-TOUR \(.*\) missing/\1/p' "$log" | tr '\n' ' ')
    [ -z "$missing" ] || fail "$page: the tour can't find $missing"
    [ "$stops" -ge 3 ] || { tail -20 "$log" >&2; fail "$page: the tour stopped after $stops stops"; }
    echo "$page: tour of $stops stops"
done

# Explain mode: ? starts it, the figure under the pointer is explained, Esc ends it. Needs xdotool.
if command -v xdotool >/dev/null 2>&1; then
    log="$work/explain.log"
    DISPLAY=:95 XDG_RUNTIME_DIR="$work" XDG_CONFIG_HOME="$work/config" QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$kde/ui" \
        QML_XHR_ALLOW_FILE_READ=1 timeout 20 "$qml" "$kde/app/main.qml" -- --mock "$kde/mock" --page monitor --gizmo-point >"$log" 2>&1 &
    pids="$pids $!"
    sleep 6
    window=$(DISPLAY=:95 xdotool search --onlyvisible --name . 2>/dev/null | tail -1)
    [ -n "$window" ] || fail "explain: no window"
    DISPLAY=:95 xdotool windowfocus --sync "$window" 2>/dev/null || true
    DISPLAY=:95 xdotool mousemove --window "$window" 460 300 key question
    sleep 1
    DISPLAY=:95 xdotool mousemove --window "$window" 470 310
    sleep 1
    DISPLAY=:95 xdotool mousemove --window "$window" 465 160
    sleep 1
    DISPLAY=:95 xdotool key Escape
    sleep 1
    grep -q "GIZMO-EXPLAIN on" "$log" || { tail -20 "$log" >&2; fail "explain: ? didn't start Explain mode"; }
    grep "GIZMO-EXPLAIN monitor\." "$log" | grep -vq unknown || { tail -20 "$log" >&2; fail "explain: nothing explained under the pointer"; }
    grep -q "GIZMO-EXPLAIN off" "$log" || fail "explain: Esc didn't end it"
    echo "explain: $(sed -n 's/.*GIZMO-EXPLAIN monitor\./monitor./p' "$log" | sort -u | tr '\n' ';')"

    # The page scrolls under a still pointer: the ring follows the figure, and the one now under the pointer is
    # explained (it used to stay where the figure had been).
    log="$work/explain-scroll.log"
    DISPLAY=:95 XDG_RUNTIME_DIR="$work" XDG_CONFIG_HOME="$work/config" QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$kde/ui" \
        QML_XHR_ALLOW_FILE_READ=1 timeout 20 "$qml" "$kde/app/main.qml" -- --mock "$kde/mock" --page usage --gizmo-point >"$log" 2>&1 &
    pids="$pids $!"
    sleep 6
    window=$(DISPLAY=:95 xdotool search --onlyvisible --name . 2>/dev/null | tail -1)
    [ -n "$window" ] || fail "explain scroll: no window"
    DISPLAY=:95 xdotool windowfocus --sync "$window" 2>/dev/null || true
    DISPLAY=:95 xdotool mousemove --window "$window" 500 400 key question
    sleep 1
    DISPLAY=:95 xdotool mousemove --window "$window" 505 405
    sleep 1
    before=$(sed -n 's/.*GIZMO-RING figure:usage.chart //p' "$log" | tail -1)
    DISPLAY=:95 xdotool click 5
    sleep 1
    after=$(sed -n 's/.*GIZMO-RING figure:usage.chart //p' "$log" | tail -1)
    [ -n "$before" ] || { tail -20 "$log" >&2; fail "explain scroll: the chart wasn't explained"; }
    [ "$before" != "$after" ] || { tail -20 "$log" >&2; fail "explain scroll: the ring stayed put when the page scrolled"; }
    DISPLAY=:95 xdotool click --repeat 40 5
    sleep 1.5
    DISPLAY=:95 xdotool mousemove --window "$window" 510 410
    sleep 1
    grep -q "GIZMO-EXPLAIN usage.spend" "$log" || { tail -20 "$log" >&2; fail "explain scroll: nothing explained at the bottom of the page"; }
    echo "explain scroll: ring $before -> $after, then $(sed -n 's/.*GIZMO-EXPLAIN usage\./usage./p' "$log" | sort -u | tr '\n' ';')"
else
    echo "explain: skipped (no xdotool)"
fi
