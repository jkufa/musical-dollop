#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
source scripts/queue.sh

# Every build uses the same flags. Changing them makes SwiftPM rebuild nearly everything.
# Four jobs leave room for other work on a Mac with more cores.
swift_flags=(-j 4 -Xswiftc -warnings-as-errors -Xcc -Werror)
logs=.local/logs
groups=()
filters=()
no_build=0
if [[ "${1:-}" == test ]]; then
    shift
    if ((!$#)) || [[ "$*" == -* ]]; then
        echo "usage: $0 test <filter>..." >&2
        exit 2
    fi
    groups=(test)
    for filter in "$@"; do filters+=(--filter "$filter"); done
    set --
fi
for arg in "$@"; do
    case "$arg" in
    swift | build | hotkeys | analyze | privacy | gateway) groups+=("$arg") ;;
    --no-build | --lint-only) no_build=1 ;;
    *)
        echo "usage: $0 [--no-build | --lint-only] [swift] [build] [hotkeys] [analyze] [privacy] [gateway]" >&2
        echo "       $0 test <filter>..." >&2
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

# Show the failed tests, which can be far from the end of the log. For anything else, show the end.
fail_with_log() {
    grep -E ' (recorded an issue|failed after) ' "$1" >&2 || tail -60 "$1" >&2
    echo "Full log: $1" >&2
    return 1
}

compile() {
    local start=$SECONDS
    swift build --build-tests "${swift_flags[@]}" >"$logs/build.log" 2>&1 || fail_with_log "$logs/build.log"
    printf 'ok    swift build (%ss)\n' $((SECONDS - start))
}

# Run one process of already built tests: a name for its log, then swift test arguments.
# A stuck test would keep the turn and block every worktree, so stop it after ten minutes.
test_limit="${DELIGHT_TEST_LIMIT:-600}"
run_tests() {
    local name="$1" start=$SECONDS log="$logs/test-$1.log" summary tests helper
    shift
    # The caller has the turn and has finished building, so these processes can share .build.
    swift test --skip-build --ignore-lock "${swift_flags[@]}" "$@" >"$log" 2>&1 &
    tests=$!
    while kill -0 "$tests" 2>/dev/null; do
        if ((SECONDS - start >= test_limit)); then
            helper="$(pgrep -P "$tests" || true)"
            sample "${helper:-$tests}" 2 -file "$logs/test-$name-stuck.txt" >/dev/null 2>&1 || true
            # shellcheck disable=SC2086
            kill -KILL $helper "$tests" 2>/dev/null || true
            wait "$tests" 2>/dev/null || true
            # The log can end early, because the stopped process never wrote its last lines.
            echo "$name tests were still running after ${test_limit}s, so they were stopped at:" >&2
            grep -oE '[^ /]+\.swift:[0-9]+' "$logs/test-$name-stuck.txt" | uniq | tail -8 >&2 || true
            echo "Full stack: $logs/test-$name-stuck.txt" >&2
            return 1
        fi
        sleep 1
    done
    wait "$tests" || {
        fail_with_log "$log"
        return 1
    }
    # An AppKit test can terminate the process with status zero before the other suites finish.
    if ! summary="$(grep -Eo 'Test run with [1-9][0-9]* tests?( in [1-9][0-9]* suites?)? passed' "$log")"; then
        echo "Swift Testing didn’t report a complete test run. See $log" >&2
        return 1
    fi
    printf 'ok    %s: %s (%ss)\n' "$name" "$summary" $((SECONDS - start))
}

# A healthy run of the keyboard tests can exceed ten minutes. Run smaller batches in sequence
# with the same timeout and a fresh AppKit run loop for each. The last filter covers the whole
# group, skipping only tests already assigned to a batch. New tests are included automatically.
run_batches() {
    local group="$1" batch=0 filter name result=0
    local skip=()
    shift
    while [[ "$1" == --skip ]]; do
        skip+=(--skip "$2")
        shift 2
    done
    rm -f "$logs/test-$group-"[0-9]*.log
    : >"$logs/test-$group.log"
    for filter in "$@"; do
        # Background groups can outlive a cancelled check. Don’t start more work with its lock.
        ps -p "$$" -o state= | grep -q '^[^Z]' || return 1
        batch=$((batch + 1))
        name="$group-$batch"
        run_tests "$name" --no-parallel --filter "$filter" "${skip[@]+"${skip[@]}"}" || result=1
        cat "$logs/test-$name.log" >>"$logs/test-$group.log" || return 1
        skip+=(--skip "$filter")
    done
    return "$result"
}

hotkeys='^MailAppTests\.HotkeyTests/'
run_hotkeys() {
    run_batches hotkeys "${hotkeys}[a-f]" "${hotkeys}([g-s]|ta)" "$hotkeys"
}

# Keep at most seven test processes running at once. AppKit windows and WebKit views in one
# process share the main run loop, so keep their tests serial. The final batch of “rest”
# catches every suite or target not assigned to another group.
run_all_tests() {
    local core='^MailCoreTests\.' lab='^SwiftUILabTests\.'
    local privacy='^MailAppTests\.PrivacyTests/' rows='^MailAppTests\.RowMoveTests/'
    local reading='^MailAppTests\.ReadingPlaceTests/'
    local pids=() pid status=0
    run_tests core --no-parallel --filter "$core" & pids+=($!)
    run_tests lab --no-parallel --filter "$lab" & pids+=($!)
    run_hotkeys & pids+=($!)
    run_tests privacy --no-parallel --filter "$privacy" & pids+=($!)
    run_tests rows --no-parallel --filter "$rows" & pids+=($!)
    run_batches reading "${reading}a" "$reading" & pids+=($!)
    run_batches rest --skip "$core" --skip "$lab" --skip "$hotkeys" --skip "$privacy" --skip "$rows" --skip "$reading" \
        '^MailAppTests\.RuleViewTests/' '^MailAppTests\.[A-J]' '^MailAppTests\.[K-R]' '.*' & pids+=($!)
    for pid in "${pids[@]}"; do wait "$pid" || status=1; done
    return "$status"
}

if want build || want hotkeys || want test; then
    mkdir -p "$logs"
    take_turn
    rm -f "$logs"/test-*-stuck.txt
    if [[ ! -d Tests ]]; then
        step "swift build" swift build "${swift_flags[@]}"
    else
        compile
        if want build; then
            run_all_tests
        elif want hotkeys; then
            run_hotkeys
        else
            run_tests filtered --no-parallel "${filters[@]}"
        fi
    fi
    release_turn
fi

if want analyze; then
    step "swift analyze" scripts/swift-style.sh analyze
fi

if want privacy; then
    step "privacy lab" scripts/privacy-lab.sh check
fi

if want gateway; then
    step "image gateway" scripts/queue.sh scripts/image-gateway.sh check
fi
