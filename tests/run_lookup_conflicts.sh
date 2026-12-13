#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SH="${ROOT_DIR}/run.sh"

if [[ ! -f "$RUN_SH" ]]; then
    echo "run.sh not found at $RUN_SH" >&2
    exit 1
fi

run_conflict_case() {
    local name="$1"
    local expected="$2"
    local body="$3"
    local tmp_run_copy output

    tmp_run_copy="$(mktemp)"
    {
        awk '$0 != "run_entrypoint \"$@\"" && $0 != "run_main \"$@\""' "$RUN_SH"
        printf '\n%s\n' "$body"
    } > "$tmp_run_copy"

    if output="$(
        {
            # shellcheck disable=SC1090
            source "$tmp_run_copy"
            _internal_load_scan_data
        } 2>&1
    )"; then
        echo "FAIL $name: conflict was accepted" >&2
        rm -f "$tmp_run_copy"
        return 1
    fi

    rm -f "$tmp_run_copy"

    if [[ "$output" == *"$expected"* ]]; then
        echo "PASS $name"
        return 0
    fi

    echo "FAIL $name: expected '$expected', got '$output'" >&2
    return 1
}

failed=0

run_conflict_case \
    "duplicate command name" \
    "duplicate command name 'conflict_dup'" \
    $'cmd_conflict_dup() {\n    echo one\n}\ncmd_conflict_dup() {\n    echo two\n}' || failed=1

run_conflict_case \
    "duplicate alias" \
    "duplicate alias 'same_alias'" \
    $'cmd_conflict_one() { # same_alias -> first\n    echo one\n}\ncmd_conflict_two() { # same_alias -> second\n    echo two\n}' || failed=1

run_conflict_case \
    "alias command-name conflict" \
    "alias 'conflict_target' for cmd_conflict_alias conflicts with command name cmd_conflict_target" \
    $'cmd_conflict_target() {\n    echo target\n}\ncmd_conflict_alias() { # conflict_target -> alias conflicts\n    echo alias\n}' || failed=1

run_conflict_case "forward alias conflict" "conflicts with command name cmd_later" \
    $'cmd_first() { # later -> alias\n    :\n}\ncmd_later() { :; }' || failed=1

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All lookup conflict checks passed."
