#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/Recall.app"
cache="${SWIFT_MODULE_CACHE:-$PWD/build/cache}"
mkdir -p "$cache" "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$cache" Sources/Recall/*.swift -o "$app/Contents/MacOS/Recall"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
