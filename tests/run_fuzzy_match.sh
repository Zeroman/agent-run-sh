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

if ! type -t _internal_fuzzy_match >/dev/null 2>&1; then
    echo "_internal_fuzzy_match is not available after sourcing run.sh" >&2
    exit 1
fi

if ! type -t _internal_fuzzy_match_path >/dev/null 2>&1; then
    echo "_internal_fuzzy_match_path is not available after sourcing run.sh" >&2
    exit 1
fi

if ! type -t _internal_fuzzy_highlight_path >/dev/null 2>&1; then
    echo "_internal_fuzzy_highlight_path is not available after sourcing run.sh" >&2
    exit 1
fi

pass_cases=(
    "p|parse_parameter_schema"
    "pp|parse_parameter_schema"
    "ps|parse_parameter_schema"
    "pps|parse_parameter_schema"
    "parps|parse_parameter_schema"
    "parsch|parse_parameter_schema"
    "parse_s|parse_parameter_schema"
    "p|pzzse_xx_ar"
    "xx|pzzse_xx_ar"
    "ar|pzzse_xx_ar"
    "par|pzzse_xx_ar"
    "pse|parse_se_ar"
    "sch|parse_schema"
    "aa|pref_aa_bb"
    "pa|pref_aa_bb"
    "pb|pref_aa_bb"
    "pr|pref_aa_bb"
    "pre|pref_aa_bb"
    "pref|pref_aa_bb"
    "ab|pref_aa_bb"
)
fail_cases=(
    "pse|parse_xx_ar"
    "psm|parse_schema"
    "pse|pzzse_xx_ar"
    "ra|pref_aa_bb"
    "rb|pref_aa_bb"
    "pe|pref_aa_bb"
)

failed=0

path_cases=(
    "parsch|parse_parameter_schema|0:3 2:3"
    "par|pzzse_xx_ar|0:1 2:2"
    "parps|parse_parameter_schema|0:3 1:1 2:1"
)

for case_item in "${path_cases[@]}"; do
    pattern="${case_item%%|*}"
    rest="${case_item#*|}"
    target="${rest%%|*}"
    expected_path="${rest#*|}"
    actual_path="$(_internal_fuzzy_match_path "$pattern" "$target")"

    if [[ "$actual_path" == "$expected_path" ]]; then
        echo "PASS expected path: $pattern -> $target = $expected_path"
    else
        echo "FAIL expected path: $pattern -> $target = $expected_path, got $actual_path" >&2
        failed=1
    fi
done

expected_highlight=$'\033[1;31mp\033[0mzzse_xx_\033[1;31mar\033[0m'
actual_highlight="$(_internal_fuzzy_highlight_path "pzzse_xx_ar" "0:1 2:2")"
if [[ "$actual_highlight" == "$expected_highlight" ]]; then
    echo "PASS expected path highlight"
else
    echo "FAIL expected path highlight" >&2
    failed=1
fi

for case_item in "${pass_cases[@]}"; do
    pattern="${case_item%%|*}"
    target="${case_item#*|}"
    if _internal_fuzzy_match "$pattern" "$target"; then
        echo "PASS expected match: $pattern -> $target"
    else
        echo "FAIL expected match: $pattern -> $target" >&2
        failed=1
    fi
done

for case_item in "${fail_cases[@]}"; do
    pattern="${case_item%%|*}"
    target="${case_item#*|}"
    if _internal_fuzzy_match "$pattern" "$target"; then
        echo "FAIL expected no match: $pattern -> $target" >&2
        failed=1
    else
        echo "PASS expected no match: $pattern -> $target"
    fi
done

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All fuzzy match checks passed."
