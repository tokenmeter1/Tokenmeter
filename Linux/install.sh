#!/bin/sh
# Installs Tokenmeter for this user on Linux: the `tokenmeter` service (started at login), the app, its icon in
# the notification area (started at login), and the Plasma widget. Nothing is installed system-wide and no root is needed.
#
#   Linux/install.sh                 install or update
#   Linux/install.sh --service-only  only the service, for a machine without a desktop (a DGX Spark, a server):
#                                    it keeps running after you log out, and other machines' Tokenmeter can read it
#   Linux/install.sh --uninstall     remove everything but the usage history
#   Linux/install.sh --check         install nothing: say what this desktop has for the window, the notification
#                                    area icon, the widget and alerts, and which packages bring what is missing
#
# With --service-only, --local-only keeps the service to this machine (other machines can't read it).
#
# The service is taken from a `tokenmeter` binary next to this script (as in a release download), else built
# from source with `swift build`, which needs the Swift toolchain (https://www.swift.org/install/linux).
# SWIFT=/path/to/swift picks a toolchain when the `swift` in your PATH is something else.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
bin="$HOME/.local/bin"
share="${XDG_DATA_HOME:-$HOME/.local/share}"
config="${XDG_CONFIG_HOME:-$HOME/.config}"
applet=io.github.tokenmeter1.tokenmeter

have() { command -v "$1" >/dev/null 2>&1; }

# Sets $swift to a Swift toolchain that can build packages. A command named `swift` is not always one: the
# OpenStack Swift client (python-swiftclient) installs the same name, so every candidate is asked for its
# package manager. $SWIFT names a toolchain to use; $impostor is a `swift` that turned out to be something else.
swift=""
impostor=""
find_swift() {
  candidates="${SWIFT:-}"
  old_ifs=$IFS; IFS=:
  for dir in $PATH; do candidates="$candidates:${dir:-.}/swift"; done
  candidates="$candidates:${SWIFTLY_BIN_DIR:-$share/swiftly/bin}/swift:$HOME/.swiftly/bin/swift:/usr/libexec/swift/bin/swift:/opt/swift/usr/bin/swift:/usr/local/swift/usr/bin/swift"
  for candidate in $candidates; do
    [ -n "$candidate" ] && [ -x "$candidate" ] && [ ! -d "$candidate" ] || continue
    if "$candidate" build --version 2>/dev/null | grep -q "Swift Package Manager"; then
      swift=$candidate; IFS=$old_ifs; return 0
    fi
    [ -n "$impostor" ] || impostor=$candidate
  done
  IFS=$old_ifs
  return 1
}

service_only=""
# Not $share, which is the data folder above: --service-only lets other machines read the service unless --local-only.
let_others_read=yes
uninstall=""
check=""
for argument in "$@"; do
  case "$argument" in
    --uninstall) uninstall=yes ;;
    --check) check=yes ;;
    --service-only|--headless) service_only=yes ;;
    --local-only) let_others_read="" ;;
    *) echo "Unknown option $argument. Use --service-only, --local-only, --check or --uninstall." >&2; exit 2 ;;
  esac
done

# What the window needs of Qt 6, whatever the desktop (Plasma brings all of it; GNOME, Xfce and others bring little
# or none). Debian and Ubuntu split Qt's QML modules into a package each, so a missing one is named by its package.
# Sets $qml_tool (Qt's `qml` program, empty when there is none), $qml_folder (where Qt keeps its QML modules, empty
# when it can't be found) and $qt_missing (the modules that aren't there, by their import names).
# TOKENMETER_QML_FOLDER names the folder when Qt is somewhere this script does not look.
qt_modules="QtQuick QtQuick.Controls QtQuick.Layouts QtQuick.Templates QtQuick.Window QtQml.WorkerScript QtCore"
look_at_qt() {
  qml_tool=""
  for candidate in qml6 qml-qt6 /usr/lib/qt6/bin/qml /usr/lib64/qt6/bin/qml; do
    if have "$candidate"; then qml_tool=$candidate; break; fi
  done
  qml_folder=""
  asked=""
  for tool in qtpaths6 qtpaths-qt6 /usr/lib/qt6/bin/qtpaths /usr/lib64/qt6/bin/qtpaths; do
    if have "$tool"; then asked=$("$tool" --query QT_INSTALL_QML 2>/dev/null || true); break; fi
  done
  for folder in "${TOKENMETER_QML_FOLDER:-}" "$asked" /usr/lib/*/qt6/qml /usr/lib64/qt6/qml /usr/lib/qt6/qml; do
    if [ -n "$folder" ] && [ -d "$folder" ]; then qml_folder=$folder; break; fi
  done
  qt_missing=""
  if [ -z "$qml_folder" ]; then
    # No folder of modules anywhere: with no `qml` tool either, Qt's QML isn't installed at all.
    [ -n "$qml_tool" ] || qt_missing=$qt_modules
    return 0
  fi
  for module in $qt_modules; do
    [ -f "$qml_folder/$(echo "$module" | tr . /)/qmldir" ] || qt_missing="$qt_missing $module"
  done
  # Settings moved into QtCore with Qt 6.5; an older Qt has them in Qt.labs.settings.
  if [ -f "$qml_folder/QtCore/plugins.qmltypes" ] && ! grep -qs Settings "$qml_folder/QtCore/plugins.qmltypes" \
     && [ ! -f "$qml_folder/Qt/labs/settings/qmldir" ]; then
    qt_missing="$qt_missing Qt.labs.settings"
  fi
  qt_missing=${qt_missing# }
}

# The command that installs what `look_at_qt` found missing, for this distribution's package manager; empty when
# nothing is missing or the package manager is one this script does not know.
qt_install_line() {
  [ -n "$qt_missing" ] || [ -z "$qml_tool" ] || return 0
  if have apt-get; then
    packages=""
    [ -n "$qml_tool" ] || packages="qml-qt6"
    for module in $qt_missing; do
      case "$module" in
        Qt.labs.settings) packages="$packages qml6-module-qt-labs-settings" ;;
        *) packages="$packages qml6-module-$(echo "$module" | tr 'A-Z' 'a-z' | sed 's/\./-/')" ;;
      esac
    done
    echo "sudo apt install${packages:+ }${packages# }"
  elif have dnf; then echo "sudo dnf install qt6-qtdeclarative-devel"
  elif have pacman; then echo "sudo pacman -S --needed qt6-declarative"
  elif have zypper; then echo "sudo zypper install qt6-declarative-tools qt6-declarative-imports"
  fi
}

# Whether this session has a notification area that shows app icons (a StatusNotifierItem host): "yes", "no", or
# "unknown" when there is no session to ask (an install over SSH). Plasma, Xfce, Cinnamon, MATE, LXQt and COSMIC
# have one; GNOME has one only with the AppIndicator extension, which Ubuntu switches on and Fedora does not.
tray_host() {
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ ! -S "${XDG_RUNTIME_DIR:-/nonexistent}/bus" ]; then echo unknown; return 0; fi
  if have gdbus; then
    answer=$(gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
               --method org.freedesktop.DBus.NameHasOwner org.kde.StatusNotifierWatcher 2>/dev/null || true)
  elif have dbus-send; then
    answer=$(dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
               org.freedesktop.DBus.NameHasOwner string:org.kde.StatusNotifierWatcher 2>/dev/null || true)
  else
    echo unknown; return 0
  fi
  case "$answer" in *true*) echo yes ;; *false*) echo no ;; *) echo unknown ;; esac
}

# What to do about a desktop with no notification area for app icons, by the desktop's own name.
tray_advice() {
  case "${XDG_CURRENT_DESKTOP:-}" in
    *GNOME*|*gnome*)
      echo "GNOME shows app icons in its top bar only with the \"AppIndicator and KStatusNotifierItem Support\" extension."
      if have dnf; then echo "  Install it with: sudo dnf install gnome-shell-extension-appindicator"
      elif have pacman; then echo "  Install it with: sudo pacman -S --needed gnome-shell-extension-appindicator"
      elif have apt-get; then echo "  Install it with: sudo apt install gnome-shell-extension-appindicator"
      elif have zypper; then echo "  Install it from https://extensions.gnome.org/extension/615/appindicator-support/"
      fi
      echo "  Then log out and in, switch it on in the Extensions app, and run: tokenmeter-app --tray" ;;
    *)
      echo "This desktop has no notification area that shows app icons (a StatusNotifierItem tray). Add one to a panel,"
      echo "  then run: tokenmeter-app --tray" ;;
  esac
}

if [ -n "$check" ]; then
  look_at_qt
  wrong=0
  echo "Tokenmeter on this desktop (${XDG_CURRENT_DESKTOP:-no desktop named}):"
  if [ -z "$qt_missing" ] && [ -n "$qml_folder" ]; then
    echo "  The window: Qt 6 has what it needs ($qml_folder)."
  elif [ -z "$qt_missing" ]; then
    echo "  The window: Qt's qml tool is here ($qml_tool), but not where Qt keeps its modules, so they weren't checked."
  else
    wrong=1
    echo "  The window: these parts of Qt 6 are missing: $(echo "$qt_missing" | sed 's/ /, /g')."
    line=$(qt_install_line); [ -z "$line" ] || echo "    $line"
  fi
  if [ -z "$qml_tool" ] && [ -z "$qt_missing" ]; then
    echo "  Qt's qml tool is not here; the window then has to be compiled (CMake, a C++ compiler, Qt 6's development files)."
  fi
  if have cmake && { have c++ || have g++ || have clang++; }; then
    echo "  The notification area icon: CMake and a C++ compiler are here, so install.sh compiles it."
  else
    echo "  The notification area icon: needs CMake, a C++ compiler and Qt 6's development files to be compiled."
  fi
  case "$(tray_host)" in
    yes) echo "  This desktop shows app icons in its notification area." ;;
    no) wrong=1; echo "  $(tray_advice)" ;;
    *) echo "  No desktop session to ask whether it shows app icons (run this from a terminal on the desktop)." ;;
  esac
  if have kpackagetool6; then echo "  The widget: Plasma 6 is here."
  else echo "  The widget: is for Plasma 6 only; on other desktops the notification area icon takes its place."; fi
  if have notify-send; then echo "  Alerts: notify-send is here."
  else echo "  Alerts: need notify-send (libnotify on Fedora and Arch, libnotify-bin on Debian and Ubuntu)."; fi
  exit $wrong
fi

# The service package (scripts/package-service.sh) carries no app, so from there only the service is installed.
if [ -x "$here/tokenmeter" ] && [ ! -d "$here/kde" ]; then service_only=yes; fi

if [ -n "$uninstall" ]; then
  if have systemctl; then systemctl --user disable --now tokenmeter.service 2>/dev/null || true; fi
  pkill -f "tokenmeter-window --tray" 2>/dev/null || true
  if have kpackagetool6; then
    kpackagetool6 -t Plasma/Applet -r "$applet" 2>/dev/null || true
    kpackagetool6 -t Plasma/Applet -r io.github.jacquesman.tokenmeter >/dev/null 2>&1 || true
  fi
  rm -f "$bin/tokenmeter" "$bin/tokenmeter-app" "$bin/tokenmeter-window" "$config/systemd/user/tokenmeter.service" \
        "$share/applications/tokenmeter.desktop" "$share/icons/hicolor/scalable/apps/tokenmeter.svg" \
        "$config/autostart/tokenmeter-tray.desktop"
  rm -rf "$share/tokenmeter-kde" "${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter-window"
  echo "Tokenmeter is removed. Your usage history is kept in $share/Tokenmeter."
  exit 0
fi

# The service.
mkdir -p "$bin"
if [ -x "$here/tokenmeter" ]; then
  built="$here/tokenmeter"
elif find_swift; then
  echo "Building the tokenmeter service with $swift…"
  (cd "$here/.." && "$swift" build -c release --static-swift-stdlib)
  built="$here/../.build/release/tokenmeter"
else
  echo "There is no tokenmeter binary next to this script and no Swift toolchain to build one." >&2
  if [ -n "$impostor" ]; then
    if "$impostor" --version 2>&1 | grep -qi swiftclient; then
      echo "$impostor is not the Swift compiler: it is the OpenStack Swift client (python-swiftclient), which has the same name." >&2
    else
      echo "$impostor is not a Swift toolchain that can build packages (it has no \`swift build\`)." >&2
    fi
  fi
  echo "Download a Linux release from https://github.com/tokenmeter1/Tokenmeter/releases, or install Swift and run this again:" >&2
  if have dnf; then
    echo "  Fedora: sudo dnf install swift-lang, or swiftly from https://www.swift.org/install/linux" >&2
  else
    echo "  https://www.swift.org/install/linux" >&2
  fi
  echo "If Swift is installed somewhere this script did not look, name it: SWIFT=/path/to/swift Linux/install.sh" >&2
  exit 1
fi
if have systemctl; then systemctl --user stop tokenmeter.service 2>/dev/null || true; fi
install -m 755 "$built" "$bin/tokenmeter"

if [ -n "$service_only" ]; then
  # Only the service: no app, menu entry or widget.
  if ! have systemctl || ! systemctl --user show-environment >/dev/null 2>&1; then
    echo "Tokenmeter's service is installed in $bin/tokenmeter, but this system has no systemd user session, so start it yourself:"
    echo "  $bin/tokenmeter serve --network"
    exit 0
  fi
  mkdir -p "$config/systemd/user"
  cp "$here/tokenmeter.service" "$config/systemd/user/tokenmeter.service"
  systemctl --user daemon-reload
  systemctl --user enable --now tokenmeter.service
  # A user's services stop when they log out unless systemd keeps their session (lingering).
  if loginctl show-user "$(id -un)" -p Linger 2>/dev/null | grep -q "=yes" || loginctl enable-linger "$(id -un)" 2>/dev/null; then
    lingering="It keeps running after you log out and starts when the machine does."
  else
    lingering="It stops when you log out. To keep it running, run: sudo loginctl enable-linger $(id -un)"
  fi
  # The service answers other machines unless it is told to keep to itself, so both ways are said to it.
  post_settings() {
    have curl || return 1
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if curl -sf -X POST http://127.0.0.1:7733/settings -H 'Content-Type: application/json' -d "$1" >/dev/null 2>&1; then return 0; fi
      sleep 1
    done
    return 1
  }
  if [ -n "$let_others_read" ]; then
    if post_settings '{"shareStatus": true, "shareHistory": true}'; then
      shared="Other machines can read it. To put it in a mesh with your others, run on this machine: tokenmeter join <address of one of them>
    or add $(hostname) on the Mesh page of Tokenmeter on one of them."
    else
      shared="Other machines can read it once it runs. To put it in a mesh with your others: tokenmeter join <address of one of them>"
    fi
  elif post_settings '{"shareStatus": false}'; then
    shared="Only this machine can read it (--local-only)."
  else
    shared="It couldn't be told to keep to this machine (--local-only). Do it with
    curl -X POST http://127.0.0.1:7733/settings -d '{\"shareStatus\": false}'"
  fi
  echo
  echo "Tokenmeter's service is installed and running (systemctl --user status tokenmeter)."
  echo "  $lingering"
  echo "  $shared"
  case ":$PATH:" in *":$bin:"*) ;; *) echo "  $bin is not in your PATH; add it to use the tokenmeter command by name." ;; esac
  exit 0
fi

# The app: its pages, a launcher, a menu entry and the icon.
rm -rf "$share/tokenmeter-kde"
mkdir -p "$share/tokenmeter-kde" "$share/applications" "$share/icons/hicolor/scalable/apps"
cp -R "$here/kde/ui" "$here/kde/app" "$share/tokenmeter-kde/"
cp "$here/kde/tokenmeter.svg" "$share/icons/hicolor/scalable/apps/tokenmeter.svg"
# The menu entry names the launcher by its full path, since ~/.local/bin is not in every session's PATH.
sed "s|^Exec=.*|Exec=$bin/tokenmeter-app|" "$here/kde/tokenmeter.desktop" > "$share/applications/tokenmeter.desktop"
# The window: a small Qt program (Linux/flatpak/window) when this computer can compile it, because it names its
# window after tokenmeter.desktop and Plasma then shows Tokenmeter's icon in the task bar. Otherwise Qt's `qml` tool
# opens the pages, which works the same but calls its window "org.qt-project.qml", so the task bar icon is generic.
window=""
rm -f "$bin/tokenmeter-window"
for dir in "$here/window" "$here/flatpak/window"; do
  if [ -f "$dir/main.cpp" ]; then window_src=$dir; break; fi
done
if [ -n "${window_src:-}" ] && have cmake && { have c++ || have g++ || have clang++; }; then
  build="${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter-window"
  rm -rf "$build"
  mkdir -p "$build"
  echo "Building the Tokenmeter window…"
  if cmake -S "$window_src" -B "$build" -DCMAKE_BUILD_TYPE=Release -DTOKENMETER_ID=tokenmeter \
       -DTOKENMETER_QML_PATH="$share/tokenmeter-kde/app/main.qml" >"$build/log.txt" 2>&1 \
     && cmake --build "$build" >>"$build/log.txt" 2>&1; then
    install -m 755 "$build/tokenmeter-window" "$bin/tokenmeter-window"
    window=built
  else
    window_failed=yes
  fi
fi
cat > "$bin/tokenmeter-app" <<LAUNCHER
#!/bin/sh
# Opens the Tokenmeter window: the compiled one if install.sh built it, else with Qt's QML runtime.
# \`tokenmeter-app --tray\` shows Tokenmeter's icon in the notification area instead, which needs the compiled one.
# The controls wear the Machine Room's colours (ui/RoomStyle), whatever the desktop's theme.
export QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$share/tokenmeter-kde/ui\${QML_IMPORT_PATH:+:\$QML_IMPORT_PATH}"
if [ -x "$bin/tokenmeter-window" ]; then
  exec "$bin/tokenmeter-window" "\$@"
fi
if [ "\${1:-}" = "--tray" ]; then
  echo "Tokenmeter's notification area icon needs the compiled window: run Linux/install.sh again with CMake, a C++ compiler and Qt 6's development files installed." >&2
  exit 1
fi
for qml in qml6 qml-qt6 /usr/lib/qt6/bin/qml /usr/lib64/qt6/bin/qml; do
  if command -v "\$qml" >/dev/null 2>&1; then
    exec "\$qml" "$share/tokenmeter-kde/app/main.qml" -- "\$@"
  fi
done
message="Tokenmeter needs Qt 6's QML runtime. Linux/install.sh --check says which packages bring it on this system."
echo "\$message" >&2
if command -v kdialog >/dev/null 2>&1; then kdialog --title Tokenmeter --error "\$message"
elif command -v zenity >/dev/null 2>&1; then zenity --error --title Tokenmeter --text "\$message"
elif command -v notify-send >/dev/null 2>&1; then notify-send Tokenmeter "\$message"
fi
exit 1
LAUNCHER
chmod 755 "$bin/tokenmeter-app"
# Plasma reads the new menu entry and icon now rather than at the next login.
if have kbuildsycoca6; then kbuildsycoca6 >/dev/null 2>&1 || true; fi

# The service starts at login and now.
if have systemctl && systemctl --user show-environment >/dev/null 2>&1; then
  mkdir -p "$config/systemd/user"
  cp "$here/tokenmeter.service" "$config/systemd/user/tokenmeter.service"
  systemctl --user daemon-reload
  systemctl --user enable --now tokenmeter.service
  started="The service is running and starts at login (systemctl --user status tokenmeter)."
else
  started="This system has no systemd user session, so start the service yourself: tokenmeter serve"
fi

# The Plasma widget, with its own copy of the shared pages.
widget="The widget is for Plasma 6, which is not here (no kpackagetool6); the notification area icon takes its place."
if have kpackagetool6; then
  package=$(mktemp -d)
  cp -R "$here/kde/plasmoid/." "$package/"
  cp -R "$here/kde/ui" "$package/contents/ui/shared"
  if kpackagetool6 -t Plasma/Applet -u "$package" >/dev/null 2>&1 || kpackagetool6 -t Plasma/Applet -i "$package" >/dev/null 2>&1; then
    # Builds before 0.8.96 installed the widget under the old repository's name, so its About box still pointed
    # there. That copy is removed, and a tray or panel that showed it shows this one instead.
    legacy=io.github.jacquesman.tokenmeter
    if [ -d "$share/plasma/plasmoids/$legacy" ]; then
      kpackagetool6 -t Plasma/Applet -r "$legacy" >/dev/null 2>&1 || rm -rf "$share/plasma/plasmoids/$legacy"
      layout="$config/plasma-org.kde.plasma.desktop-appletsrc"
      if [ -f "$layout" ] && grep -qF "$legacy" "$layout"; then
        cp "$layout" "$layout.before-tokenmeter-0.8.96"
        sed -i "s/io\.github\.jacquesman\.tokenmeter/$applet/g" "$layout"
      fi
    fi
    widget="The widget is installed: right-click the system tray › Configure System Tray › Entries, or add \"Tokenmeter\" to a panel. After an update, log out and in (or run: systemctl --user restart plasma-plasmashell)."
  else
    widget="The tray widget could not be installed with kpackagetool6."
  fi
  rm -rf "$package"
fi

# The icon in the notification area, from the compiled window: started at login (unless it was turned off from
# its menu, which leaves the entry with Hidden=true) and now.
tray="The notification area icon needs the compiled window (see above)."
pkill -f "tokenmeter-window --tray" 2>/dev/null || true
if [ -n "$window" ]; then
  autostart="$config/autostart/tokenmeter-tray.desktop"
  if [ ! -f "$autostart" ]; then
    mkdir -p "$config/autostart"
    cat > "$autostart" <<AUTOSTART
[Desktop Entry]
Type=Application
Name=Tokenmeter
Comment=Tokenmeter's icon in the notification area
Exec="$bin/tokenmeter-app" --tray
Icon=tokenmeter
Terminal=false
X-KDE-autostart-phase=2
AUTOSTART
  fi
  if grep -q '^Hidden=true' "$autostart"; then
    tray="The notification area icon is turned off; start it with: tokenmeter-app --tray (then tick Show Icon at Login in its menu)."
  else
    tray="Tokenmeter's icon is in the notification area and comes back at login (untick Show Icon at Login in its menu to stop that)."
    # A desktop that shows no app icons (GNOME without its extension) is told so, rather than promised an icon.
    if [ "$(tray_host)" = no ]; then tray="Tokenmeter's icon is set to start at login, but nothing shows it yet. $(tray_advice)"; fi
    if [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
      nohup "$bin/tokenmeter-app" --tray >/dev/null 2>&1 &
    fi
  fi
fi

echo
echo "Tokenmeter is installed."
echo "  $started"
look_at_qt
if [ -n "$qt_missing" ]; then
  echo "  The window will NOT open yet: these parts of Qt 6 are missing: $(echo "$qt_missing" | sed 's/ /, /g')."
  line=$(qt_install_line); [ -z "$line" ] || echo "    $line"
  echo "  After that, open the app from the menu, or run: tokenmeter-app"
else
  echo "  Open the app from the menu, or run: tokenmeter-app"
fi
if [ -n "${window_failed:-}" ]; then
  # The tools are there but the window didn't compile: said loudly, since the app still opens (with Qt's qml tool)
  # and only its icon in the task bar and title bar is missing.
  log="${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter-window/log.txt"
  echo "  The Tokenmeter window did not compile, so it opens with Qt's qml tool: the task bar and the window show a"
  echo "  generic icon and there is no notification area icon. Please send the errors below (the whole log is $log):"
  grep -E "error|Error" "$log" 2>/dev/null | head -n 15 | sed 's/^/    /'
elif [ -z "$window" ]; then
  echo "  The window opens with Qt's qml tool, so the task bar shows a generic icon for it and there is no notification"
  echo "  area icon. To get both,"
  echo "  install CMake, a C++ compiler and Qt 6's development files, then run this script again:"
  if have dnf; then echo "    sudo dnf install cmake gcc-c++ qt6-qtdeclarative-devel"
  elif have pacman; then echo "    sudo pacman -S --needed cmake gcc qt6-declarative"
  elif have apt-get; then echo "    sudo apt install cmake g++ qt6-declarative-dev qt6-base-dev"
  elif have zypper; then echo "    sudo zypper install cmake gcc-c++ qt6-declarative-devel"
  fi
  if [ -f "${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter-window/log.txt" ]; then
    echo "    (why the last attempt failed: ${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter-window/log.txt)"
  fi
fi
echo "  $tray"
echo "  $widget"
case ":$PATH:" in *":$bin:"*) ;; *) echo "  $bin is not in your PATH; add it to use the tokenmeter command by name." ;; esac
