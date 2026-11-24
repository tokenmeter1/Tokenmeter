#!/bin/sh
# Installs Tokenmeter's service on a Mac that has no Tokenmeter.app, or updates the one that is there. It is
# install.sh of the Mac service package (scripts/package-service.sh); run it from the unpacked package:
#
#   ./install.sh               asks whether someone logs in to this Mac, then installs
#   ./install.sh --login       the service starts when you log in (a launch agent of yours)
#   ./install.sh --system      the service starts when the Mac does, logged in or not (a launch daemon that
#                              runs as you; asks for an administrator password). For a Mac nobody logs in to.
#   ./install.sh --local-only  with either: other machines can't read this one
#   ./install.sh --uninstall   removes the service; your usage history is kept
#
# The service goes to ~/Library/Application Support/Tokenmeter/service, where Tokenmeter.app also keeps it, so
# installing the app later changes nothing. It answers on port 7733.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
label=io.github.tokenmeter1.tokenmeter.service
folder="${HOME:?}/Library/Application Support/Tokenmeter/service"
program="$folder/tokenmeter"
held="$folder/$label.plist"
agent="${HOME:?}/Library/LaunchAgents/$label.plist"
daemon="/Library/LaunchDaemons/$label.plist"
user=$(id -un)
uid=$(id -u)

[ "$(uname -s)" = Darwin ] || { echo "This installs Tokenmeter's service on a Mac. On Linux, use the Linux package's install.sh." >&2; exit 1; }

mode=""
let_others_read=yes
uninstall=""
for argument in "$@"; do
  case "$argument" in
    --login) mode=login ;;
    --system) mode=system ;;
    --local-only) let_others_read="" ;;
    --uninstall) uninstall=yes ;;
    *) echo "Unknown option $argument. Use --login, --system, --local-only or --uninstall." >&2; exit 2 ;;
  esac
done

stop_all() {
  launchctl bootout "gui/$uid/$label" 2>/dev/null || true
  if [ -f "$daemon" ]; then sudo launchctl bootout "system/$label" 2>/dev/null || true; fi
}

if [ -n "$uninstall" ]; then
  stop_all
  rm -f "${agent:?}"
  if [ -f "$daemon" ]; then sudo rm -f "${daemon:?}"; fi
  rm -f "${program:?}" "${held:?}" "${folder:?}/version"
  rmdir "$folder" 2>/dev/null || true
  echo "Tokenmeter's service is removed. Your usage history is kept in ~/Library/Application Support/Tokenmeter."
  exit 0
fi

[ -x "$here/tokenmeter" ] || { echo "There is no tokenmeter program next to this script. Run it from the unpacked service package." >&2; exit 1; }

# A Mac that nobody logs in to starts no launch agents, so there the service has to be the Mac's own.
if [ -z "$mode" ]; then
  if [ -f "$daemon" ]; then
    mode=system
  elif [ -t 0 ]; then
    echo "Tokenmeter's service has to be started by this Mac. Does someone log in to it?"
    echo "  1) Yes, at its screen or by automatic login: start the service when $user logs in."
    echo "  2) No, it runs without anyone logged in: start the service when the Mac starts."
    echo "     (Asks for an administrator password. The service still runs as $user.)"
    printf "1 or 2 [1]: "
    read -r answer || answer=""
    case "$answer" in 2) mode=system ;; *) mode=login ;; esac
  else
    mode=login
  fi
fi

# The launchd job, the same as App/MacService.swift writes. With a user and their home, for a launch daemon.
plist() {
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>$program</string><string>serve</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
PLIST
  if [ $# -gt 0 ]; then
    echo "<key>UserName</key><string>$1</string>"
    echo "<key>EnvironmentVariables</key><dict><key>HOME</key><string>$2</string></dict>"
  fi
  echo "</dict></plist>"
}

stop_all
mkdir -p "$folder"
cp "$here/tokenmeter" "$program.new"
chmod 755 "$program.new"
# A downloaded file carries the quarantine mark, which would keep launchd from running it.
xattr -d com.apple.quarantine "$program.new" 2>/dev/null || true
mv -f "$program.new" "$program"
if [ -f "$here/version" ]; then cp "$here/version" "$folder/version"; else rm -f "${folder:?}/version"; fi

started=""
if [ "$mode" = system ]; then
  rm -f "${agent:?}" "${held:?}"
  plist "$user" "$HOME" > "$folder/daemon.plist"
  echo "Setting the service up for the whole Mac (an administrator password may be asked for)…"
  sudo install -m 644 -o root -g wheel "$folder/daemon.plist" "$daemon"
  rm -f "${folder:?}/daemon.plist"
  if sudo launchctl bootstrap system "$daemon"; then started=yes; fi
  when="It starts when the Mac does, whether or not anyone is logged in, and runs as $user."
else
  if [ -f "$daemon" ]; then sudo rm -f "${daemon:?}"; fi
  mkdir -p "$HOME/Library/LaunchAgents"
  rm -f "${held:?}"
  plist > "$agent"
  # Over SSH with nobody logged in at the Mac there is no login session to start it in.
  if launchctl bootstrap "gui/$uid" "$agent" 2>/dev/null; then
    started=yes
    when="It starts when $user logs in."
  else
    when="Nobody is logged in at this Mac as $user now, so it starts at the next login.
  To have it start with the Mac instead, without a login, run this again with --system."
  fi
fi

# The service answers other machines unless it is told to keep to itself.
shared=""
if [ -n "$started" ]; then
  answered=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if curl -sf -m 2 http://127.0.0.1:7733/status >/dev/null 2>&1; then answered=yes; break; fi
    sleep 1
  done
  if [ -z "$answered" ]; then
    shared="It hasn't answered on port 7733 yet. Its log is in ~/Library/Logs/Tokenmeter/service.log.
  macOS may be asking at the Mac's screen whether tokenmeter may accept incoming connections: allow it."
  elif [ -z "$let_others_read" ]; then
    if curl -sf -X POST http://127.0.0.1:7733/settings -H 'Content-Type: application/json' -d '{"shareStatus": false}' >/dev/null 2>&1; then
      shared="Only this Mac can read it (--local-only)."
    else
      shared="It couldn't be told to keep to this Mac (--local-only)."
    fi
  else
    shared="Other machines can read it. To put it in a mesh with your others, run here:
    \"$program\" join <address of one of them>
  or add $(hostname -s) on the Mesh page of Tokenmeter on one of them."
  fi
fi

echo
echo "Tokenmeter's service is installed in ~/Library/Application Support/Tokenmeter/service."
echo "  $when"
[ -z "$shared" ] || echo "  $shared"
echo "  Its command: \"$program\" status"
