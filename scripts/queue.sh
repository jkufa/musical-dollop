#!/bin/bash
# Take turns on this Mac. Every worktree shares one queue, so agents working in parallel
# run one heavy build or test at a time instead of competing for the CPU.
#
#   scripts/queue.sh swift build -c release    Run a command when its turn comes.
#   source scripts/queue.sh; take_turn         Hold the turn until release_turn or this script exits.

take_turn() {
    if [[ -n "${DELIGHT_HAS_TURN:-}" ]]; then return; fi
    # Agents can have different TMPDIRs. This folder is the same for every process of one user.
    local queue
    queue="$(getconf DARWIN_USER_TEMP_DIR)delight-checks.lock"
    # Child processes inherit the descriptor, so the turn lasts until the last one exits.
    exec 9>>"$queue"
    if ! lockf -s -t 0 9; then
        echo "wait  Another build or test is running: $(cat "$queue")" >&2
        lockf -s 9
    fi
    echo "pid $$ in $PWD since $(date +%H:%M:%S)" >"$queue"
    export DELIGHT_HAS_TURN=1
}

release_turn() {
    exec 9>&-
    unset DELIGHT_HAS_TURN
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    if ((!$#)); then
        echo "usage: $0 command [arguments]" >&2
        exit 2
    fi
    take_turn
    exec "$@"
fi
