#!/bin/bash
# Renders the guide's screenshots from the real views with sample accounts.
#   Tools/screenshots.sh [output-folder]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build.noindex/screenshots"
mkdir -p "$BUILD"
sed -e '/^@main$/d' "$ROOT/Sources/App/ClaudeGraftApp.swift" > "$BUILD/ClaudeGraftApp.swift"
sources=()
for source in "$ROOT"/Sources/App/*.swift; do
    [[ "$source" == */ClaudeGraftApp.swift ]] || sources+=("$source")
done
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -F "$ROOT/vendor" -framework Sparkle \
    "$ROOT"/Sources/Shared/*.swift "${sources[@]}" "$BUILD/ClaudeGraftApp.swift" "$ROOT/Tools/screenshots/main.swift" \
    -Xlinker -rpath -Xlinker "$ROOT/vendor" -o "$BUILD/shots"
"$BUILD/shots" "${1:-$ROOT/build.noindex/shots}"
"$BUILD/shots" "${1:-$ROOT/build.noindex/shots}" setup
