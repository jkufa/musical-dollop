#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--build-only" ) ]]; then
    echo "usage: $0 [--build-only]" >&2
    exit 2
fi

swift build --configuration release --product Delight
bundle="$PWD/.local/Delight.app"
mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$(swift build --configuration release --show-bin-path)/Delight" "$bundle/Contents/MacOS/Delight"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.jkufa.Delight.development</string>
    <key>CFBundleExecutable</key><string>Delight</string>
    <key>CFBundleName</key><string>Delight</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
revision="$(git rev-parse --short HEAD 2>/dev/null || echo local)"
if ! git diff --quiet HEAD -- Sources Package.swift; then revision="$revision + local edits"; fi
plutil -insert DelightRevision -string "$revision" "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
if [[ $# -eq 0 ]]; then open "$bundle"; fi
