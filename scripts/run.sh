#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

product=Delight
name=Delight
lab_marker=""
build_only=0
for arg in "$@"; do
    case "$arg" in
    --focus-lab)
        name="Focus Lab"
        lab_marker="<key>DelightFocusLab</key><true/>"
        ;;
    --build-only) build_only=1 ;;
    *)
        echo "usage: $0 [--focus-lab] [--build-only]" >&2
        exit 2
        ;;
    esac
done

swift build --configuration release --product "$product"
bundle="$PWD/.local/$name.app"
mkdir -p "$bundle/Contents/MacOS"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.jkufa.${name// /}.development</string>
    <key>CFBundleExecutable</key><string>$product</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    $lab_marker
</dict>
</plist>
PLIST
revision="$(git rev-parse --short HEAD 2>/dev/null || echo local)"
if ! git diff --quiet HEAD -- Sources Package.swift; then revision="$revision + local edits"; fi
plutil -insert DelightRevision -string "$revision" "$bundle/Contents/Info.plist"
install -m 755 "$(swift build --configuration release --show-bin-path)/$product" "$bundle/Contents/MacOS/$product"
# A stable identity lets Keychain's "Always Allow" survive rebuilds. Ad hoc signatures change with every build.
identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2; exit }')"
if [[ -z "$identity" ]]; then echo "No Apple Development certificate; Keychain will ask again after each build." >&2; fi
codesign --force --timestamp=none --sign "${identity:--}" "$bundle"
if (( ! build_only )); then open "$bundle"; fi
