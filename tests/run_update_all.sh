#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="${ROOT_DIR}/tests"

if [[ ! -d "$TEST_DIR" ]]; then
    echo "Tests directory not found: $TEST_DIR" >&2
    exit 1
fi

declare -a tests=(
    run_update_compat.sh
    run_update_no_os_marker.sh
    run_update_minimal_markers.sh
)

for test_script in "${tests[@]}"; do
    test_path="${TEST_DIR}/${test_script}"
    if [[ ! -x "$test_path" ]]; then
        if [[ ! -f "$test_path" ]]; then
            echo "Test script not found: $test_path" >&2
            exit 1
        fi
    fi

    echo "===== Running ${test_script} ====="
    bash "$test_path"
    echo
done

echo "All update compatibility tests passed."
