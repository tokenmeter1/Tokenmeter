#!/bin/zsh
# Builds every file in App/ together with the checks in Tests/ (which stand in for the app's entry point) and
# runs them. Needs Xcode 26, like the app itself.
set -euo pipefail
project_dir=${0:A:h:h}
mkdir -p "$project_dir/build"
/usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -Onone -D TESTING \
  -target arm64-apple-macosx14.0 \
  -framework SwiftUI -framework AppKit -framework Charts -framework IOKit -framework Network -framework WebKit \
  "$project_dir"/App/*.swift "$project_dir"/Tests/*.swift -o "$project_dir/build/TokenmeterTests"
"$project_dir/build/TokenmeterTests"
