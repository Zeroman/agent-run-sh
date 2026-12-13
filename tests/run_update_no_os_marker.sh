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

# Simulate a legacy generated run.sh that predates the OS-specific setup
# marker (and the body it gates). The next existing structural marker is
# # --- Path Routes ---, which should become the splice boundary.
awk -v examples="$ROOT_DIR/examples/commands.sh" '
    /^# --- Launcher internals ---$/ {
        while ((getline example < examples) > 0) print example
    }
    $0 == "# --- OS-specific setup ---" {
        skip = 1
        next
    }
    $0 == "# --- Path Routes ---" {
        skip = 0
        print
        next
    }
    /^_internal_init_default_params\(\) / {
        print
        print "    : \"${target:=demo}\""
        print "    : \"${target_dir:=${cur_workdir}/${target}}\""
        next
    }
    !skip { print }
' "$RUN_SH" > "$target_run_sh"

chmod +x "$target_run_sh"

# Sanity: the legacy fixture truly lacks the OS-specific setup marker.
if awk '$0 == "# --- OS-specific setup ---" { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL legacy fixture unexpectedly contains the OS-specific setup marker" >&2
    exit 1
fi

(
    cd "$tmp_dir"
    bash "$ROOT_DIR/shell/manage.sh" update >/dev/null
)

if ! awk '$0 == "# --- OS-specific setup ---" { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore the OS-specific setup marker" >&2
    exit 1
fi

if ! awk '$0 ~ /^OPEN=.xdg-open.$/ { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore the OS-specific setup body (OPEN= line)" >&2
    exit 1
fi

# Path routes, prefix handlers and user-defined commands sections must all
# remain present after the splice.
for marker in \
    "# --- Path Routes ---" \
    "# --- Prefix Handlers ---" \
    "# --- User Default Params ---" \
    "# --- User-defined Commands ---"; do
    if ! awk -v m="$marker" '$0 == m { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
        echo "FAIL update lost marker after splice: $marker" >&2
        exit 1
    fi
done

# User-defined commands must still execute and pick up restored defaults.
actual="$(cd "$tmp_dir" && "$target_run_sh" show_target)"
expected=$'target=demo\ntarget_dir='"${tmp_dir}"$'/demo'

if [[ "$actual" != "$expected" ]]; then
    echo "FAIL updated legacy run.sh does not execute correctly after restoring OS marker" >&2
    printf 'got:\n%s\nexpected:\n%s\n' "$actual" "$expected" >&2
    exit 1
fi

echo "PASS update restores OS-specific setup section for legacy run.sh"
