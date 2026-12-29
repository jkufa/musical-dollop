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
    # Format a copy in one process. Starting swift-format once per file takes twice as long.
    scratch="$(mktemp -d "${TMPDIR:-/tmp}/delight-format.XXXXXX")"
    trap 'rm -rf "$scratch"' EXIT
    names=("${files[@]#"$PWD/"}")
    tar -cf - "${names[@]}" | tar -xf - -C "$scratch"
    xcrun swift-format format --in-place --configuration .swift-format "${names[@]/#/$scratch/}"
    status=0
    for name in "${names[@]}"; do
        diff -u --label "$name" --label "$name (formatted)" "$name" "$scratch/$name" || status=1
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
    source scripts/queue.sh
    take_turn
    mkdir -p .local/logs
    log=.local/logs/analyze-build.log
    scratch="$(mktemp -d .local/analyze.XXXXXX)"
    # Stop SwiftLint too when this script is interrupted.
    trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$scratch"' EXIT
    if ! swift build --build-tests --scratch-path "$scratch" -j 4 -v -Xswiftc -warnings-as-errors -Xcc -Werror >"$log" 2>&1; then
        tail -60 "$log" >&2
        echo "Full log: $log" >&2
        exit 1
    fi
    # SwiftLint analyzes for several minutes. Let other builds go ahead.
    release_turn
    # Keep compiler invocations but suppress version banners during SourceKit replay.
    sed 's/ -v / /g' "$log" >"$scratch/compiler.log"

    # Each SwiftLint process uses one core. unused_import checks one file at a time, so two processes
    # share the files. Every other analyzer rule may need to see all files together, as
    # unused_declaration does, so those stay in one process. GitHub’s standard Mac has three cores.
    whole_app=()
    while IFS= read -r rule; do
        if [[ "$rule" != unused_import ]]; then whole_app+=(--only-rule "$rule"); fi
    done < <(sed -n '/^analyzer_rules:/,/^[^ ]*:$/s/^  - //p' .swiftlint.yml)
    first=()
    second=()
    while IFS= read -r file; do
        if ((${#first[@]} > ${#second[@]})); then second+=("$file"); else first+=("$file"); fi
    done < <(stat -f '%z %N' "${files[@]}" | sort -rn | cut -d ' ' -f 2-)

    start_analysis() {
        local report="$scratch/$1.log"
        shift
        exec swiftlint analyze --strict --config .swiftlint.yml --compiler-log-path "$scratch/compiler.log" \
            "$@" >"$report" 2>&1
    }
    start_analysis whole-app "${whole_app[@]}" "${files[@]}" & whole_app_pid=$!
    start_analysis imports-1 --only-rule unused_import "${first[@]}" & first_pid=$!
    start_analysis imports-2 --only-rule unused_import "${second[@]}" & second_pid=$!

    # SwiftLint can succeed with zero matching compiler invocations, so check its report as well.
    finish_analysis() {
        local pid="$1" report="$scratch/$2.log" count="$3" status=0
        wait "$pid" || status=$?
        if ((status)) || ! grep -Eq "0 violations, 0 serious in $count files?\\." "$report" ||
            grep -qiE 'warning:|error:' "$report"; then
            cat "$report" >&2
            echo "Expected clean analysis of $count Swift file(s)." >&2
            return 1
        fi
    }
    status=0
    finish_analysis "$whole_app_pid" whole-app "${#files[@]}" || status=1
    finish_analysis "$first_pid" imports-1 "${#first[@]}" || status=1
    finish_analysis "$second_pid" imports-2 "${#second[@]}" || status=1
    exit "$status"
    ;;
*)
    echo "usage: $0 format | format-check | lint | analyze" >&2
    exit 2
    ;;
esac
