#!/usr/bin/env bash
set -euo pipefail

# Integration tests for symlink dispatch behaviour.
# Use real symlinks to a template with the example commands.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SH="${ROOT_DIR}/run.sh"

if [[ ! -f "$RUN_SH" ]]; then
    echo "run.sh not found at $RUN_SH" >&2
    exit 1
fi

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

awk -v examples="$ROOT_DIR/examples/commands.sh" '
    /^# --- Script Entrypoint ---$/ {
        while ((getline example < examples) > 0) print example
    }
    { print }
' "$RUN_SH" > "$tmpdir/run.sh"
RUN_SH="$tmpdir/run.sh"
chmod +x "$RUN_SH"
failed=0

# --- Test 1: symlink matching a command name dispatches to that command ---
# cmd_doc exists and just prints "doc".
ln -s "$RUN_SH" "${tmpdir}/doc"
actual="$("${tmpdir}/doc" 2>&1)" || true
expected="doc"
if [[ "$actual" == *"$expected"* ]]; then
    echo "PASS symlink matching a command name dispatches to cmd_doc"
else
    echo "FAIL symlink matching command name: got '$actual'" >&2
    failed=1
fi

# --- Test 2: symlink NOT matching any command falls back to direct invocation ---
# With no args, direct invocation shows help — NOT "Command not found".
ln -s "$RUN_SH" "${tmpdir}/run_sh"
actual="$("${tmpdir}/run_sh" 2>&1)" || true
if [[ "$actual" == *"Error: Command or handler"* ]]; then
    echo "FAIL symlink fallback still errors: got '$actual'" >&2
    failed=1
else
    echo "PASS symlink with no matching command falls back to direct invocation"
fi

# --- Test 3: non-matching symlink forwards args to real commands ---
# ./run_sh doc → should run cmd_doc (not error with "run_sh not found")
actual="$("${tmpdir}/run_sh" doc 2>&1)" || true
if [[ "$actual" == *"doc"* && "$actual" != *"Error"* ]]; then
    echo "PASS non-matching symlink forwards args to real commands"
else
    echo "FAIL non-matching symlink with args: got '$actual'" >&2
    failed=1
fi

# --- Test 4: another non-matching symlink name also falls back ---
ln -s "$RUN_SH" "${tmpdir}/my_alias_xyz"
actual="$("${tmpdir}/my_alias_xyz" doc 2>&1)" || true
if [[ "$actual" == *"doc"* && "$actual" != *"Error"* ]]; then
    echo "PASS arbitrary non-matching symlink falls back to direct invocation"
else
    echo "FAIL arbitrary non-matching symlink: got '$actual'" >&2
    failed=1
fi

# --- Test 5: direct invocation still works normally ---
actual="$("$RUN_SH" doc 2>&1)" || true
if [[ "$actual" == *"doc"* ]]; then
    echo "PASS direct invocation still works"
else
    echo "FAIL direct invocation: got '$actual'" >&2
    failed=1
fi

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All symlink dispatch checks passed."
