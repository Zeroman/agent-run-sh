#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SH="${ROOT_DIR}/run.sh"

if [[ ! -f "$RUN_SH" ]]; then
    echo "run.sh not found at $RUN_SH" >&2
    exit 1
fi

tmp_run_copy="$(mktemp)"
trap 'rm -f "$tmp_run_copy"' EXIT

# Drop the entrypoint line so sourcing does not execute run_main, then add
# commands whose alias/comment contain '@'.
{
    awk '$0 != "run_main \"$@\""' "$RUN_SH"
    printf '\ncmd_at_fields() { # at@alias -> contact user@example.com\n'
    printf '    echo "cmd_at_fields"\n'
    printf '}\n'
    printf '\nrun_mail_handler() { # route user@example.com\n'
    printf '    echo "$@"\n'
    printf '}\n'
} > "$tmp_run_copy"

# shellcheck disable=SC1090
source "$tmp_run_copy"

failed=0

actual="$(find_exact_cmd "at@alias")"
expected="at_fields"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS alias with @ resolves exactly"
else
    echo "FAIL alias with @ resolves exactly: got '$actual'" >&2
    failed=1
fi

_internal_load_scan_data

actual="${CMD_ALIAS_BY_NAME[at_fields]}"
expected="at@alias"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS alias with @ is stored intact"
else
    echo "FAIL alias with @ is stored intact: got '$actual'" >&2
    failed=1
fi

actual="${CMD_COMMENT_BY_NAME[at_fields]}"
expected="contact user@example.com"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS command comment with @ is stored intact"
else
    echo "FAIL command comment with @ is stored intact: got '$actual'" >&2
    failed=1
fi

actual="${HANDLER_COMMENT_BY_NAME[mail_*]}"
expected="route user@example.com"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS handler comment with @ is stored intact"
else
    echo "FAIL handler comment with @ is stored intact: got '$actual'" >&2
    failed=1
fi

help_output="$(_internal_format_help "$CMD_DATA" "$HANDLER_DATA")"
if [[ "$help_output" == *"at_fields (at@alias)"* && "$help_output" == *"contact user@example.com"* ]]; then
    echo "PASS help output keeps @ fields intact"
else
    echo "FAIL help output keeps @ fields intact" >&2
    failed=1
fi

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All scan field checks passed."
