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

# Drop the entrypoint line so sourcing does not execute dispatch.
awk '$0 != "run_entrypoint \"$@\"" && $0 != "run_main \"$@\""' "$RUN_SH" > "$tmp_run_copy"

# shellcheck disable=SC1090
source "$tmp_run_copy"

if ! type -t add_path_route >/dev/null 2>&1; then
    echo "add_path_route is not available after sourcing run.sh" >&2
    exit 1
fi

run_pytest() {
    printf 'pytest path=%s args=%s target=%s\n' "$1" "${*:2}" "${target:-}"
}

run_e2e() {
    printf 'e2e path=%s args=%s\n' "$1" "${*:2}"
}

add_path_route "tests/" run_pytest
add_path_route "tests/e2e/" run_e2e

failed=0

actual="$(run_main tests/cc -k smoke)"
expected="pytest path=tests/cc args=-k smoke target=demo"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS path route forwards full path and args"
else
    echo "FAIL path route forwards full path and args: got '$actual'" >&2
    failed=1
fi

actual="$(run_main tests/e2e/login --headed)"
expected="e2e path=tests/e2e/login args=--headed"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS path route uses longest prefix"
else
    echo "FAIL path route uses longest prefix: got '$actual'" >&2
    failed=1
fi

if add_path_route "bad" run_bad 2>/dev/null; then
    echo "FAIL path route accepted prefix without trailing slash" >&2
    failed=1
else
    echo "PASS path route rejects prefix without trailing slash"
fi

# Path routes bypass launcher default-arg parsing for args AFTER the path token,
# but leading --flags before the path token are still parsed as launcher defaults.
actual="$(run_main tests/demo --target prod)"
expected="pytest path=tests/demo args=--target prod target=demo"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS path route forwards trailing --flags verbatim"
else
    echo "FAIL path route forwards trailing --flags verbatim: got '$actual'" >&2
    failed=1
fi

actual="$(run_main --target prod tests/demo --headed)"
expected="pytest path=tests/demo args=--headed target=prod"
if [[ "$actual" == "$expected" ]]; then
    echo "PASS path route parses leading --flags as launcher defaults"
else
    echo "FAIL path route parses leading --flags as launcher defaults: got '$actual'" >&2
    failed=1
fi

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All path route checks passed."
