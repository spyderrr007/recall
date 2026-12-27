#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache="${SWIFT_MODULE_CACHE:-$PWD/build/cache}"
mkdir -p "$cache" build
swiftc -swift-version 5 -module-cache-path "$cache" -parse-as-library Sources/Recall/{Reader,Search,Import}.swift Tests/Smoke.swift -o build/smoke
./build/smoke
