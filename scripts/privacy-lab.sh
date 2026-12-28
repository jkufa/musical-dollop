#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

lab="$PWD/Labs/PrivateReading"
evidence="$PWD/.local/private-reading"
package=(--package-path "$lab" --scratch-path "$PWD/.build/privacy-preview")
usage() {
    echo "usage: $0 [window | demo | app-demo | format | check | analyze]" >&2
    exit 2
}
(($# <= 1)) || usage

files=()
while IFS= read -r -d '' file; do files+=("$file"); done < <(
    find "$lab/Sources" "$lab/Tests" -type f -name '*.swift' -print0
)
if [[ "${1:-}" != analyze ]]; then files+=("$lab/Package.swift"); fi

run_lab() {
    scripts/queue.sh swift build -j 4 "${package[@]}" --product PrivacyLab
    "$(swift build "${package[@]}" --show-bin-path)/PrivacyLab" "$@"
}

case "${1:-window}" in
window) run_lab ;;
demo)
    mkdir -p "$evidence"
    run_lab demo "$evidence/report.json"
    ;;
app-demo)
    mkdir -p "$evidence"
    log="$evidence/app-demo.log"
    if ! PRIVACY_APP_REPORT="$evidence" scripts/queue.sh swift test -j 4 "${package[@]}" --filter PrivacyPreviewTests >"$log" 2>&1 ||
        ! grep -q '^Evidence in ' "$log"; then
        cat "$log" >&2
        exit 1
    fi
    sed -n '/^Delight · /,/^Evidence in /p' "$log"
    ;;
format) xcrun swift-format format --in-place --configuration .swift-format "${files[@]}" ;;
check)
    status=0
    for file in "${files[@]}"; do
        xcrun swift-format format --configuration .swift-format "$file" | diff -u "$file" - || status=1
    done
    if ((status)); then
        echo "Swift formatting differs. Run $0 format." >&2
        exit 1
    fi
    if grep -nE 'swiftlint:|swift-format-ignore' "${files[@]}"; then
        echo "Inline lint and format directives are forbidden." >&2
        exit 1
    fi
    swiftlint lint --strict --quiet --config .swiftlint.yml "${files[@]}"
    scripts/queue.sh swift test -j 4 "${package[@]}"
    ;;
analyze)
    source scripts/queue.sh
    take_turn
    mkdir -p .local/logs
    log="$PWD/.local/logs/privacy-analyze-build.log"
    scratch="$(mktemp -d "$PWD/.local/privacy-analyze.XXXXXX")"
    trap 'rm -rf "$scratch"' EXIT
    if ! swift build --package-path "$lab" --build-tests --scratch-path "$scratch" -j 4 -v >"$log" 2>&1; then
        tail -60 "$log" >&2
        exit 1
    fi
    # SwiftLint analyzes for several minutes on one core. Let other builds go ahead.
    release_turn
    sed 's/ -v / /g' "$log" >"$scratch/compiler.log"
    report="$scratch/analysis.log"
    if ! swiftlint analyze --strict --config .swiftlint.yml --compiler-log-path "$scratch/compiler.log" \
        "${files[@]}" >"$report" 2>&1 ||
        ! grep -Eq "0 violations, 0 serious in ${#files[@]} files?\." "$report"; then
        grep -v "source location isn't inside this buffer" "$report" >&2
        echo "Expected clean analysis of ${#files[@]} Swift files." >&2
        exit 1
    fi
    ;;
*) usage ;;
esac
