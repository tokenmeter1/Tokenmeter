#!/bin/zsh
# Builds "Tokenmeter.app", ad-hoc signed for this Mac. It monitors the Kapitsa servers already on this
# Mac and bundles no engine.
# For a signed, notarized DMG to share, run scripts/package.sh afterwards.
#
#   ./build-library-app.sh          the app as it is used and released: optimised, every file compiled together
#   ./build-library-app.sh --fast   for checking a change: not optimised, and only the files that changed since
#                                   the last --fast build are compiled again (their objects are kept in
#                                   build/fast). The first one compiles everything, on every core. The app it
#                                   makes runs, but slower than the real one: build without --fast for daily use.
set -euo pipefail
project_dir=${0:A:h}
fast=no
for word in "$@"; do
  case "$word" in
    --fast) fast=yes ;;
    *) print -u2 "build-library-app.sh takes --fast or nothing."; exit 2 ;;
  esac
done
app="$project_dir/Tokenmeter.app"
version=${APP_VERSION:-0.9.18}
build=${APP_BUILD:-1}

# SwiftUI's @State is a compiler macro in the macOS 26 SDK. The Command Line Tools ship that SDK without
# the SwiftUIMacros plugin, so compiling needs Xcode's toolchain. Use Xcode when it is installed, even if
# xcode-select points at the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" && "$(/usr/bin/xcode-select -p 2>/dev/null)" == */CommandLineTools ]]; then
  xcode=$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null | head -1)
  [[ -d "$xcode" ]] || xcode=/Applications/Xcode.app
  if [[ -d "$xcode/Contents/Developer" ]]; then
    export DEVELOPER_DIR="$xcode/Contents/Developer"
  else
    print -u2 "Building needs Xcode 26 or later (the Command Line Tools lack SwiftUI's macro plugin). Install Xcode from the App Store, then run this again."
    exit 1
  fi
fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ $fast == yes ]]; then
  # One object per file, and the compiler's own record of what depends on what, kept between builds: a changed
  # file and the files that use what changed in it are compiled again, the rest are linked as they are.
  kept="$project_dir/build/fast"
  mkdir -p "$kept"
  map="$kept/files.json"
  {
    print -n '{\n  "": {"swift-dependencies": "'"$kept"'/Tokenmeter.swiftdeps"}'
    for file in "$project_dir"/App/*.swift; do
      name=${file:t:r}
      print -n ',\n  "'"$file"'": {"object": "'"$kept/$name"'.o", "swift-dependencies": "'"$kept/$name"'.swiftdeps", "dependencies": "'"$kept/$name"'.d", "diagnostics": "'"$kept/$name"'.dia"}'
    done
    print '\n}'
  } > "$map"
  # Objects of files that are gone would still be linked in.
  for object in "$kept"/*.o(N); do
    [[ -f "$project_dir/App/${object:t:r}.swift" ]] || rm -f "$object" "${object:r}.swiftdeps" "${object:r}.d" "${object:r}.dia"
  done
  started=$SECONDS
  /usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -Onone -incremental -enable-batch-mode \
    -j "$(/usr/sbin/sysctl -n hw.ncpu)" -module-name Tokenmeter -output-file-map "$map" \
    -target arm64-apple-macosx14.0 \
    -framework SwiftUI -framework AppKit -framework Charts -framework IOKit -framework Network -framework WebKit \
    "$project_dir"/App/*.swift -o "$app/Contents/MacOS/Tokenmeter"
  print "The app's files compiled in $((SECONDS - started)) s (not optimised)."
else
  /usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -O \
    -target arm64-apple-macosx14.0 \
    -framework SwiftUI -framework AppKit -framework Charts -framework IOKit -framework Network -framework WebKit \
    "$project_dir"/App/*.swift -o "$app/Contents/MacOS/Tokenmeter"
fi
# The background service (Package.swift's `tokenmeter serve`, as on Linux). The app carries a copy and installs
# it outside itself, in ~/Library/Application Support/Tokenmeter/service, where launchd runs it from (see
# App/MacService.swift): counting, the proxies, agent reports and MCP keep going while the window is closed.
# (The Swift package compiles only what changed by itself; --fast also leaves its optimising out.)
service_build=release
[[ $fast == yes ]] && service_build=debug
(cd "$project_dir" && /usr/bin/xcrun swift build -c $service_build --product tokenmeter)
cp "$project_dir/.build/$service_build/tokenmeter" "$app/Contents/MacOS/tokenmeter-service"
# Icon source: icon/make-icon.swift renders the PNGs that iconutil packs into AppIcon.icns.
cp "$project_dir/icon/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Tokenmeter</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID:-io.github.tokenmeter1.tokenmeter}</string>
<key>CFBundleName</key><string>Tokenmeter</string>
<key>CFBundleDisplayName</key><string>Tokenmeter</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$app/Contents/MacOS/tokenmeter-service"
/usr/bin/codesign --force --sign - "$app"
if [[ $fast == yes ]]; then
  print "Built $app for checking (not optimised). Build without --fast for the app you use."
else
  print "Built $app"
fi
