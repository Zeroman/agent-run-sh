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

# Drop the entrypoint line so sourcing does not execute dispatch, then add
# overlapping handlers to verify longest-prefix dispatch.
{
    awk '$0 != "run_entrypoint \"$@\"" && $0 != "run_main \"$@\""' "$RUN_SH"
    printf '\nrun_foo_handler() {\n'
    printf '    printf "foo:%%s\\n" "$*"\n'
    printf '}\n'
    printf '\nrun_foo_bar_handler() {\n'
    printf '    printf "foo_bar:%%s\\n" "$*"\n'
    printf '}\n'
} > "$tmp_run_copy"

# shellcheck disable=SC1090
source "$tmp_run_copy"

failed=0

actual="$(run_main foo_bar_baz alpha beta)"
expected="foo_bar:baz alpha beta"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS handler dispatch uses longest prefix"
else
    echo "FAIL handler dispatch uses longest prefix: got '$actual'" >&2
    failed=1
fi

actual="$(run_main foo_baz alpha)"
expected="foo:baz alpha"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS handler dispatch falls back to shorter prefix"
else
    echo "FAIL handler dispatch falls back to shorter prefix: got '$actual'" >&2
    failed=1
fi

actual="$(run_main foo_bar alpha)"
expected="foo_bar:alpha"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS exact handler prefix keeps trailing args"
else
    echo "FAIL exact handler prefix keeps trailing args: got '$actual'" >&2
    failed=1
fi

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All handler prefix checks passed."
