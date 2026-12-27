#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache="${SWIFT_MODULE_CACHE:-$PWD/build/cache}"
mkdir -p "$cache" build
# Everything except the views and the app entry point.
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$cache" -parse-as-library \
  Sources/Recall/{Reader,Search,Import,Watcher,Assistant,Shortcut,Highlighter,Library}.swift Tests/*.swift -o build/smoke
./build/smoke "$@"
