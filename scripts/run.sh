#!/bin/bash
set -euo pipefail
invocation="$PWD"
cd -P "$(dirname "$0")/.."

product=Delight
name=Delight
lab_marker=""
mode=""
relay=""
build=(--configuration release)
build_only=0
usage() {
    echo "usage: $0 [--lab | --focus-lab | --privacy [--relay FILE]] [--build-only]" >&2
    exit 2
}
while (($#)); do
    arg="$1"
    shift
    case "$arg" in
    --lab|--focus-lab|--privacy)
        [[ -z "$mode" || "$mode" == "$arg" ]] || usage
        mode="$arg"
        ;;
    --relay)
        [[ -z "$relay" && $# -gt 0 && -n "$1" && "$1" != --* ]] || usage
        relay="$1"
        if [[ "$relay" != /* ]]; then relay="$invocation/$relay"; fi
        shift
        ;;
    --build-only) build_only=1 ;;
    *) usage ;;
    esac
done
[[ -z "$relay" || "$mode" == --privacy ]] || usage
case "$mode" in
--lab) product=SwiftUILab; name="SwiftUI Lab" ;;
--focus-lab)
    name="Focus Lab"
    lab_marker="<key>DelightFocusLab</key><true/>"
    ;;
--privacy)
    product=PrivacyLab
    name="Delight Privacy Preview"
    lab_marker="<key>DelightPrivacyPreview</key><true/>"
    build+=(--package-path "$PWD/Labs/PrivateReading" --scratch-path "$PWD/.build/privacy-preview")
    ;;
esac

identifier="com.jkufa.${name// /}.development"
if [[ "$mode" == --privacy ]]; then identifier=com.jkufa.Delight.privacy-preview; fi
scripts/queue.sh swift build -j 4 "${build[@]}" --product "$product"
executable="$(swift build "${build[@]}" --show-bin-path)/$product"
if [[ -n "$relay" ]]; then "$executable" validate-relay "$relay"; fi
destination="$PWD/.local/$name.app"
# Delight installs from the main checkout. Worktrees and labs stay in .local, so a branch can't replace the daily app.
if [[ -z "$mode" && "$(git rev-parse --absolute-git-dir 2>/dev/null)" == "$PWD/.git" ]]; then
    destination="/Applications/$name.app"
    if [[ -e "$destination" ]]; then
        installed="$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$installed" != "$identifier" ]]; then
            echo "$destination belongs to another app (${installed:-unknown}). Move it before installing." >&2
            exit 1
        fi
    fi
fi
mkdir -p "$PWD/.local"
staging="$(mktemp -d "$PWD/.local/app.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/$name.app"
mkdir -p "$bundle/Contents/MacOS"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$identifier</string>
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
plutil -insert DelightLocalRoot -string "$PWD/.local" "$bundle/Contents/Info.plist"
if [[ -z "$mode" ]]; then
    icons="$PWD/Sources/MailApp/Icons"
    resources="$bundle/Contents/Resources"
    mkdir -p "$resources"
    xcrun actool "$icons/AppIcon.icon" --platform macosx --target-device mac --minimum-deployment-target 15.0 \
        --output-format human-readable-text --warnings --app-icon AppIcon --compile "$staging" \
        --output-partial-info-plist "$staging/icons.plist"
    /usr/libexec/PlistBuddy -c "Merge '$staging/icons.plist'" "$bundle/Contents/Info.plist"
    # Keep all ten Dock icon sizes for macOS 15 alongside the native appearance variants.
    install -m 644 "$staging/Assets.car" "$icons/AppIcon.icns" "$icons/AppIconInk.icns" "$resources/"
fi
if [[ "$mode" == --privacy ]]; then
    plutil -insert DelightPreviewRoot -string "$PWD/.local/private-reading/preview" "$bundle/Contents/Info.plist"
    if [[ -n "$relay" ]]; then
        plutil -insert DelightPreviewRelay -string "$relay" "$bundle/Contents/Info.plist"
    fi
fi
install -m 755 "$executable" "$bundle/Contents/MacOS/$product"
# A stable identity lets Keychain's "Always Allow" survive rebuilds. Ad hoc signatures change with every build.
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2; exit }')"
fi
if [[ -z "$identity" ]]; then echo "No Apple Development certificate; Keychain will ask again after each build." >&2; fi
codesign --force --timestamp=none --sign "${identity:--}" "$bundle"
# Swap in the finished bundle. A running copy keeps its old files until it quits.
if [[ -e "$destination" ]]; then mv "$destination" "$staging/previous.app"; fi
if ! mv "$bundle" "$destination"; then
    if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "$destination"; fi
    exit 1
fi
echo "Updated $destination"
if pgrep -f "/$name\.app/Contents/MacOS/$product" >/dev/null; then
    echo "$name is still running the previous build. Quit and reopen it to use this one."
elif (( ! build_only )); then
    open "$destination"
fi
