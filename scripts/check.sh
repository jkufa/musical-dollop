#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

groups=()
no_build=0
for arg in "$@"; do
    case "$arg" in
    swift | build | hotkeys | analyze | privacy | gateway) groups+=("$arg") ;;
    --no-build | --lint-only) no_build=1 ;;
    *)
        echo "usage: $0 [--no-build | --lint-only] [swift] [build] [hotkeys] [analyze] [privacy] [gateway]" >&2
        exit 2
        ;;
    esac
done
((${#groups[@]})) || groups=(swift build)
shipping_stands_alone() {
    if grep -n '\.package(' Package.swift; then
        echo "Delight ships without package dependencies. Keep relay networking in Labs/PrivateReading." >&2
        return 1
    fi
}
want() { [[ " ${groups[*]} " == *" $1 "* ]]; }

step() {
    local name="$1" start=$SECONDS output
    shift
    if output="$("$@" 2>&1)"; then
        printf 'ok    %s (%ss)\n' "$name" $((SECONDS - start))
    else
        printf 'FAIL  %s\n\n%s\n' "$name" "$output" >&2
        exit 1
    fi
}

if want swift; then
    for script in scripts/*.sh .githooks/*; do
        step "$script syntax" /bin/bash -n "$script"
    done
    step "Git hook is executable" test -x .githooks/pre-commit
    step "no package dependencies" shipping_stands_alone
    step "swift format" scripts/swift-style.sh format-check
    step "swift lint" scripts/swift-style.sh lint
elif ((no_build)); then
    echo "No checks selected." >&2
    exit 2
fi

if ((no_build)); then exit 0; fi
if [[ ! -f Package.swift ]]; then
    if [[ -d Sources || -d Tests ]]; then
        echo "Missing Package.swift for Sources or Tests." >&2
        exit 1
    fi
    echo "skip  No Swift package yet. Build, tests and analysis require Package.swift."
    exit 0
fi

if want build || want hotkeys; then
    mkdir -p .local/logs
    if want hotkeys && ! want build; then
        command=(swift test --filter HotkeyTests)
    elif [[ -d Tests ]]; then
        # Offscreen AppKit and WebKit tests share one main run loop. Competing
        # windows can steal focus or delay layout past another suite’s deadline.
        command=(swift test --no-parallel)
    else
        command=(swift build)
    fi
    if ! "${command[@]}" -Xswiftc -warnings-as-errors -Xcc -Werror >.local/logs/build.log 2>&1; then
        tail -60 .local/logs/build.log >&2
        echo "Full log: .local/logs/build.log" >&2
        exit 1
    fi
    if want hotkeys && ! grep -q "Suite HotkeyTests passed" .local/logs/build.log; then
        echo "Expected shortcut tests to run. See .local/logs/build.log" >&2
        exit 1
    fi
    # An AppKit test can terminate the process with status zero before the other suites finish.
    if [[ "${command[1]}" == test ]] && ! grep -Eq 'Test run with [1-9][0-9]* tests?( in [1-9][0-9]* suites?)? passed' .local/logs/build.log; then
        echo "Swift Testing didn’t report a complete test run. See .local/logs/build.log" >&2
        exit 1
    fi
    echo "ok    ${command[*]}"
fi

if want analyze; then
    step "swift analyze" scripts/swift-style.sh analyze
fi

if want privacy; then
    step "privacy lab" scripts/privacy-lab.sh check
fi

if want gateway; then
    step "image gateway" scripts/image-gateway.sh check
fi
