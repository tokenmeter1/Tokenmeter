#!/bin/zsh
# Builds "Tokenmeter.app", ad-hoc signed for this Mac. It monitors the Kapitsa servers already on this
# Mac and bundles no engine.
# For a signed, notarized DMG to share, run scripts/package.sh afterwards.
set -euo pipefail
project_dir=${0:A:h}
app="$project_dir/Tokenmeter.app"
version=${APP_VERSION:-0.7.11}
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
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -O \
  -target arm64-apple-macosx14.0 \
  -framework SwiftUI -framework AppKit -framework Charts -framework IOKit -framework Network \
  "$project_dir"/App/*.swift -o "$app/Contents/MacOS/Tokenmeter"
# The background service (Package.swift's `tokenmeter serve`, as on Linux), which launchd runs from inside the
# app: the proxies, agent reports, MCP and the status endpoint keep going while the window is closed.
(cd "$project_dir" && /usr/bin/xcrun swift build -c release --product tokenmeter)
cp "$project_dir/.build/release/tokenmeter" "$app/Contents/MacOS/tokenmeter-service"
mkdir -p "$app/Contents/Library/LaunchAgents"
cat > "$app/Contents/Library/LaunchAgents/io.github.tokenmeter1.tokenmeter.service.plist" <<AGENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>io.github.tokenmeter1.tokenmeter.service</string>
<key>BundleProgram</key><string>Contents/MacOS/tokenmeter-service</string>
<key>ProgramArguments</key><array><string>tokenmeter-service</string><string>serve</string></array>
<key>AssociatedBundleIdentifiers</key><array><string>${BUNDLE_ID:-io.github.tokenmeter1.tokenmeter}</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
AGENT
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
print "Built $app"
