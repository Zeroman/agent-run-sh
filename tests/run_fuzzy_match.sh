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

# Drop the entrypoint line so sourcing does not execute run_main.
awk '$0 != "run_main \"$@\""' "$RUN_SH" > "$tmp_run_copy"

# shellcheck disable=SC1090
source "$tmp_run_copy"

if ! type -t _internal_fuzzy_match >/dev/null 2>&1; then
    echo "_internal_fuzzy_match is not available after sourcing run.sh" >&2
    exit 1
fi

target="pref_aa_bb"
pass_cases=(aa pa pb pr pre pref)
fail_cases=(ra rb pe ab)

failed=0

for case_item in "${pass_cases[@]}"; do
    if _internal_fuzzy_match "$case_item" "$target"; then
        echo "PASS expected match: $case_item"
    else
        echo "FAIL expected match: $case_item" >&2
        failed=1
    fi
done

for case_item in "${fail_cases[@]}"; do
    if _internal_fuzzy_match "$case_item" "$target"; then
        echo "FAIL expected no match: $case_item" >&2
        failed=1
    else
        echo "PASS expected no match: $case_item"
    fi
done

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All fuzzy match checks passed."
