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

# Simulate an extremely old generated run.sh that only retains user-defined commands.
# This is the earliest boundary case: no # --- OS-specific setup ---, no path routes,
# no prefix handlers, and no user default params.
cat > "$target_run_sh" <<'EOF'
# --- User-defined Commands ---
cmd_legacy() { # l -> legacy command
    printf 'target=%s\n' "$target"
    printf 'target_dir=%s\n' "$target_dir"
}

# --- Script Entrypoint ---
run_main "$@"
EOF

chmod +x "$target_run_sh"

# Sanity: the fixture should only contain the User-defined marker and lower sections.
if ! awk '$0 == "# --- User-defined Commands ---" { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL legacy fixture must contain # --- User-defined Commands ---" >&2
    exit 1
fi
if awk '$0 == "# --- OS-specific setup ---" || $0 == "# --- Path Routes ---" || $0 == "# --- Prefix Handlers ---" || $0 == "# --- User Default Params ---" { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL legacy fixture unexpectedly contains higher-level markers" >&2
    exit 1
fi

(
    cd "$tmp_dir"
    bash "$ROOT_DIR/shell/manage.sh" update >/dev/null
)

for marker in \
    "# --- OS-specific setup ---" \
    "# --- Path Routes ---" \
    "# --- Prefix Handlers ---" \
    "# --- User Default Params ---" \
    "# --- User-defined Commands ---"; do
    if ! awk -v m="$marker" '$0 == m { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
        echo "FAIL update lost marker after splice: $marker" >&2
        exit 1
    fi
done

if ! awk '$0 ~ /^OPEN=.xdg-open.$/ { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore OS-specific setup body (OPEN= line)" >&2
    exit 1
fi

if ! awk '$0 ~ /^_internal_init_default_params\(\) \{$/ { found = 1 } END { exit found ? 0 : 1 }' "$target_run_sh"; then
    echo "FAIL update did not restore _internal_init_default_params()" >&2
    exit 1
fi

actual="$(cd "$tmp_dir" && "$target_run_sh" legacy)"
expected=$'target=demo\ntarget_dir='"${tmp_dir}"$'/demo'

if [[ "$actual" != "$expected" ]]; then
    echo "FAIL updated minimal legacy run.sh does not execute with restored defaults" >&2
    printf 'got:\n%s\nexpected:\n%s\n' "$actual" "$expected" >&2
    exit 1
fi

echo "PASS update restores full setup for minimal legacy run.sh"
