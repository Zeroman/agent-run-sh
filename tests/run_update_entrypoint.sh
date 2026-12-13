#!/usr/bin/env bash
set -euo pipefail

# Test that cmd_update replaces the target's stale entrypoint with the
# source's current entrypoint (including symlink dispatch logic).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SH="${ROOT_DIR}/run.sh"

if [[ ! -f "$RUN_SH" ]]; then
    echo "run.sh not found at $RUN_SH" >&2
    exit 1
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

target_run_sh="${tmp_dir}/run.sh"

# Simulate a legacy run.sh whose entrypoint is the old single-line form.
# Replace everything from "# --- Script Entrypoint ---" onward with the
# old entrypoint. Also strip run_entrypoint() so update must re-inject it
# via the launcher prefix splice (not only the EOF call site).
{
    awk -v examples="$ROOT_DIR/examples/commands.sh" '
        $0 == "# --- Launcher internals ---" {
            while ((getline example < examples) > 0) print example
        }
        $0 == "# --- Script Entrypoint ---" { exit }
        /^run_entrypoint\(\) \{/ { skip_ep = 1; next }
        skip_ep {
            if ($0 == "}") { skip_ep = 0 }
            next
        }
        $0 == "# run-sh: shortcut-v1" { next }
        /^# --- OS-specific setup ---$/ { print "find_fuzzy_cmd() { :; }" }
        { print }
    ' "$RUN_SH"
    printf '# --- Script Entrypoint ---\nrun_main "$@"\n'
} > "$target_run_sh"

chmod +x "$target_run_sh"

# Confirm the target has the old entrypoint before update.
if grep -q 'run_main "$@"' <(tail -3 "$target_run_sh"); then
    : # good, old entrypoint present
else
    echo "FAIL: pre-condition — target does not have old entrypoint" >&2
    exit 1
fi
if grep -q '^run_entrypoint()' "$target_run_sh"; then
    echo "FAIL: pre-condition — target still defines run_entrypoint" >&2
    exit 1
fi

# Run update.
(
    cd "$tmp_dir"
    bash "$ROOT_DIR/shell/manage.sh" update >/dev/null 2>first.log
    grep -q '^Migration:' first.log
    grep -Fxq '# run-sh: shortcut-v1' run.sh
    source "$ROOT_DIR/shell/r.sh"
    if ./run.sh hell >/dev/null 2>&1; then exit 1; fi
    [[ $(r hell) == hello ]]
    bash "$ROOT_DIR/shell/manage.sh" update >/dev/null 2>second.log
    if grep -q '^Migration:' second.log; then exit 1; fi
)

failed=0

# After update, symlink dispatch lives in run_entrypoint(); the EOF call site
# must invoke it (not the legacy run_main "$@").
if ! grep -q '^run_entrypoint()' "$target_run_sh" 2>/dev/null; then
    echo "FAIL: entrypoint was not updated — missing run_entrypoint function" >&2
    failed=1
fi

if ! grep -q '_internal_resolve_real_path' "$target_run_sh" 2>/dev/null; then
    echo "FAIL: entrypoint was not updated — missing _internal_resolve_real_path" >&2
    failed=1
fi

if ! grep -q 'find_exact_cmd.*cur_filename' "$target_run_sh" 2>/dev/null; then
    echo "FAIL: entrypoint was not updated — missing symlink dispatch check" >&2
    failed=1
fi

if ! tail -3 "$target_run_sh" | grep -qx 'run_entrypoint "$@"'; then
    echo "FAIL: EOF call site is not 'run_entrypoint \"$@\"'" >&2
    failed=1
fi

if tail -3 "$target_run_sh" | grep -qx 'run_main "$@"'; then
    echo "FAIL: old entrypoint 'run_main \"$@\"' still present at end of file" >&2
    failed=1
fi

# Functional test: symlink dispatch works after update.
ln -s "$target_run_sh" "${tmp_dir}/doc"
actual="$("${tmp_dir}/doc" 2>&1)" || true
if [[ "$actual" == *"doc"* && "$actual" != *"Error"* ]]; then
    echo "PASS update syncs entrypoint — symlink dispatch works after update"
else
    echo "FAIL symlink dispatch after update: got '$actual'" >&2
    failed=1
fi

if [[ $failed -ne 0 ]]; then
    exit 1
fi

echo "All entrypoint update checks passed."
