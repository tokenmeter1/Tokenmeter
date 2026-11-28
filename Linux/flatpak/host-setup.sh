#!/bin/sh
# Runs outside the sandbox, started by the Flatpak's tokenmeter-app each time the window opens. It does what
# Linux/install.sh does for a download, but with the service and widget the Flatpak carries:
#
#   - the `tokenmeter` service as a systemd user service that starts at login (or, without systemd, started now);
#   - the Plasma 6 widget, when Plasma is there.
#
# Both are updated when the Flatpak is. A service installed by Linux/install.sh is left alone and used instead.
#
#   host-setup.sh <files> <version>            install or update, and start the service
#   host-setup.sh --remove <files> <version>   stop and remove both (the usage history is kept)
#
# <files> is the Flatpak's files folder as seen from here, ending in …/active/files so that it follows updates.
set -u

remove=""
if [ "${1:-}" = "--remove" ]; then remove=1; shift; fi
files=$1
version=$2

bin="$files/bin/tokenmeter"
config="${XDG_CONFIG_HOME:-$HOME/.config}"
share="${XDG_DATA_HOME:-$HOME/.local/share}"
unit="$config/systemd/user/tokenmeter.service"
state="$share/tokenmeter-flatpak"
applet=io.github.tokenmeter1.tokenmeter
marker="# Installed by the Tokenmeter Flatpak"

have() { command -v "$1" >/dev/null 2>&1; }
answers() { "$bin" status >/dev/null 2>&1; }
systemd() { have systemctl && systemctl --user show-environment >/dev/null 2>&1; }
ours() { [ -f "$unit" ] && grep -qF "$marker" "$unit"; }

if [ -n "$remove" ]; then
    if ours; then
        systemctl --user disable --now tokenmeter.service 2>/dev/null || true
        rm -f "$unit"
        systemctl --user daemon-reload 2>/dev/null || true
    elif [ -f "$state/pid" ]; then
        kill "$(cat "$state/pid")" 2>/dev/null || true
    fi
    if [ -f "$state/widget" ] && have kpackagetool6; then
        kpackagetool6 -t Plasma/Applet -r "$applet" >/dev/null 2>&1 || true
    fi
    rm -rf "$state"
    echo "Tokenmeter's service and widget are removed. Your usage history is kept in $share/Tokenmeter."
    exit 0
fi

[ -x "$bin" ] || { echo "No tokenmeter service at $bin" >&2; exit 1; }
mkdir -p "$state"
updated=""
[ "$(cat "$state/version" 2>/dev/null)" = "$version" ] || updated=1

# The service.
if [ -f "$unit" ] && ! ours; then
    # Linux/install.sh put a service here; that one is used.
    systemctl --user start tokenmeter.service 2>/dev/null || true
elif systemd; then
    wanted=$(cat <<UNIT
$marker. Removed with: flatpak run io.github.tokenmeter1.tokenmeter --remove-host
[Unit]
Description=Tokenmeter: watches the local inference servers and answers the status endpoint
Documentation=https://github.com/tokenmeter1/Tokenmeter
# Skipped once the Flatpak is uninstalled.
ConditionPathExists=$bin

[Service]
ExecStart="$bin" serve
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT
)
    if [ "$(cat "$unit" 2>/dev/null)" != "$wanted" ]; then
        mkdir -p "$(dirname "$unit")"
        printf '%s\n' "$wanted" > "$unit"
        systemctl --user daemon-reload
        systemctl --user enable tokenmeter.service >/dev/null 2>&1
    fi
    if [ -n "$updated" ]; then
        systemctl --user restart tokenmeter.service
    else
        systemctl --user start tokenmeter.service
    fi
else
    # No systemd user session: started now, and again each time the window opens.
    if [ -n "$updated" ] && [ -f "$state/pid" ]; then kill "$(cat "$state/pid")" 2>/dev/null; sleep 1; fi
    if ! answers; then
        nohup "$bin" serve > "$state/service.log" 2>&1 &
        echo $! > "$state/pid"
    fi
fi

# The Plasma widget, with its own copy of the shared pages (packed that way in the Flatpak).
if have kpackagetool6 && { [ -n "$updated" ] || [ ! -f "$state/widget" ]; }; then
    package="$files/share/tokenmeter/plasmoid"
    if kpackagetool6 -t Plasma/Applet -u "$package" >/dev/null 2>&1 || kpackagetool6 -t Plasma/Applet -i "$package" >/dev/null 2>&1; then
        touch "$state/widget"
    fi
fi

# Builds before 0.8.96 installed the widget under the old repository's name, so its About box still pointed there.
# That copy is removed, and a tray or panel that showed it shows this one instead.
legacy=io.github.jacquesman.tokenmeter
if have kpackagetool6 && [ -d "$share/plasma/plasmoids/$legacy" ]; then
    kpackagetool6 -t Plasma/Applet -r "$legacy" >/dev/null 2>&1 || rm -rf "$share/plasma/plasmoids/$legacy"
    layout="$config/plasma-org.kde.plasma.desktop-appletsrc"
    if [ -f "$layout" ] && grep -qF "$legacy" "$layout"; then
        cp "$layout" "$layout.before-tokenmeter-0.8.96"
        sed -i "s/io\.github\.jacquesman\.tokenmeter/$applet/g" "$layout"
    fi
fi

echo "$version" > "$state/version"

# The window opens straight after; give a service that just started a moment to answer.
for _ in 1 2 3 4 5 6 7 8 9 10; do answers && exit 0; sleep 0.5; done
echo "The tokenmeter service has not answered yet." >&2
exit 0
