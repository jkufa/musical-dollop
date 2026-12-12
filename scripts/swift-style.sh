#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

files=()
for dir in Sources Tests; do
    if [[ -d "$dir" ]]; then
        while IFS= read -r -d '' file; do
            files+=("$file")
        done < <(find "$PWD/$dir" -type f -name '*.swift' -print0)
    fi
done
if [[ "${1:-}" != analyze && -f Package.swift ]]; then
    files+=("$PWD/Package.swift")
fi

require_swiftlint() {
    if ! command -v swiftlint >/dev/null; then
        echo "SwiftLint is missing. Run brew install swiftlint." >&2
        exit 1
    fi
}

case "${1:-}" in
format)
    if ((${#files[@]})); then
        xcrun swift-format format --in-place --configuration .swift-format "${files[@]}"
    fi
    ;;
format-check)
    if ((${#files[@]} == 0)); then
        xcrun swift-format format --configuration .swift-format - </dev/null
        exit 0
    fi
    status=0
    for file in "${files[@]}"; do
        formatted="$(xcrun swift-format format --configuration .swift-format "$file")"
        if ! diff -u --label "$file" --label "$file (formatted)" "$file" - <<<"$formatted"; then status=1; fi
    done
    if ((status)); then echo "Swift formatting differs. Run scripts/swift-style.sh format." >&2; fi
    exit "$status"
    ;;
lint)
    require_swiftlint
    if ((${#files[@]})); then
        if grep -nE 'swiftlint:|swift-format-ignore' "${files[@]}"; then
            echo "Inline lint and format directives are forbidden. Add a narrow rule exclusion in .swiftlint.yml." >&2
            exit 1
        fi
    else
        files=(--use-stdin)
    fi
    # Fail on configuration warnings even when SwiftLint exits successfully.
    status=0
    report="$(swiftlint lint --strict --quiet --config .swiftlint.yml "${files[@]}" </dev/null 2>&1)" || status=$?
    if [[ -n "$report" ]]; then
        printf '%s\n' "$report" >&2
        exit 1
    fi
    exit "$status"
    ;;
analyze)
    require_swiftlint
    if ((${#files[@]} == 0)); then
        echo "No Swift sources to analyze." >&2
        exit 1
    fi
    mkdir -p .local/logs
    log=.local/logs/analyze-build.log
    scratch="$(mktemp -d .local/analyze.XXXXXX)"
    trap 'rm -rf "$scratch"' EXIT
    if ! swift build --build-tests --scratch-path "$scratch" -v -Xswiftc -warnings-as-errors -Xcc -Werror >"$log" 2>&1; then
        tail -60 "$log" >&2
        echo "Full log: $log" >&2
        exit 1
    fi
    # Keep compiler invocations but suppress version banners during SourceKit replay.
    sed 's/ -v / /g' "$log" >"$scratch/compiler.log"
    report="$scratch/analysis.log"
    if ! swiftlint analyze --strict --config .swiftlint.yml --compiler-log-path "$scratch/compiler.log" \
        "${files[@]}" >"$report" 2>&1; then
        cat "$report" >&2
        exit 1
    fi
    # SwiftLint can succeed with zero matching compiler invocations.
    if ! grep -Eq "0 violations, 0 serious in ${#files[@]} files?\\." "$report" || grep -qiE 'warning:|error:' "$report"; then
        cat "$report" >&2
        echo "Expected clean analysis of ${#files[@]} Swift file(s)." >&2
        exit 1
    fi
    ;;
*)
    echo "usage: $0 format | format-check | lint | analyze" >&2
    exit 2
    ;;
esac
