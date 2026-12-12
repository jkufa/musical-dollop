#!/bin/bash
# PreToolUse hook for Bash: before Claude runs `git commit`, run the fast part
# of the gate (format checks and linters) and block the commit if it fails.
set -uo pipefail

payload="$(cat)"
# If the payload cannot be parsed, match against the raw text rather than
# letting every commit through.
command="$(printf '%s' "$payload" | /usr/bin/plutil -extract tool_input.command raw -o - -- - 2>/dev/null)" ||
    command="$payload"

git_options='([[:space:]]+(-[cC][[:space:]]+[^[:space:]]+|--?[[:alnum:]-]+(=[^[:space:]]+)?))*'
commit="(^|[^[:alnum:]_.-])git${git_options}[[:space:]]+commit([[:space:]]|\$)"
[[ "$command" =~ $commit ]] || exit 0

cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/../..}" || exit 0

# The checks read the working tree. A file that is staged and then edited again
# would be committed in a state nothing checked, unless this command stages it.
stages_all="(^|[^[:alnum:]_.-])git${git_options}[[:space:]]+(add|commit[[:space:]]+(-[[:alpha:]]*a[[:alpha:]]*|--all))([[:space:]]|\$)"
if ! [[ "$command" =~ $stages_all ]]; then
    stale="$(comm -12 <(git diff --name-only | sort) <(git diff --cached --name-only | sort))"
    if [[ -n "$stale" ]]; then
        {
            echo "Commit blocked: these files are staged but have later unstaged edits, so the commit would not contain what gets checked."
            echo
            echo "$stale"
            echo
            echo "Stage them again with git add, or restore them, then commit."
        } >&2
        exit 2
    fi
fi

if ! output="$(scripts/check.sh --lint-only 2>&1)"; then
    {
        echo "Commit blocked: scripts/check.sh --lint-only failed on the working tree."
        echo
        echo "$output"
        echo
        echo "Fix formatting with scripts/swift-style.sh format, fix lint findings, then commit again."
    } >&2
    exit 2
fi
