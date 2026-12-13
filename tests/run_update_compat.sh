#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SH="${ROOT_DIR}/run.sh"

if [[ ! -f "$RUN_SH" ]]; then
    echo "run.sh not found at $RUN_SH" >&2
    exit 1
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

target_run_sh="${tmp_dir}/run.sh"

# Simulate an older generated run.sh that predates the default params block.
awk -v examples="$ROOT_DIR/examples/commands.sh" '
    /^# --- Launcher internals ---$/ {
        while ((getline example < examples) > 0) print example
    }
    $0 == "# --- User Default Params ---" {
        skip = 1
        next
    }
    $0 == "# --- User-defined Commands ---" {
        skip = 0
        print
        next
    }
    !skip { print }
' "$RUN_SH" > "$target_run_sh"

chmod +x "$target_run_sh"

(
    cd "$tmp_dir"
    bash "$ROOT_DIR/shell/manage.sh" update >/dev/null
)

if ! awk '$0 == "# --- User Default Params ---" { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore the user default params marker" >&2
    exit 1
fi

if ! awk '$0 ~ /^_internal_init_default_params\(\) \{$/ { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore _internal_init_default_params()" >&2
    exit 1
fi

actual="$(cd "$tmp_dir" && "$target_run_sh" show_target)"
expected=$'target=demo\ntarget_dir='"${tmp_dir}"$'/demo'

if [[ "$actual" != "$expected" ]]; then
    echo "FAIL updated legacy run.sh does not execute with restored defaults" >&2
    printf 'got:\n%s\nexpected:\n%s\n' "$actual" "$expected" >&2
    exit 1
fi

echo "PASS update restores default params block for legacy run.sh"
