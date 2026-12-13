#!/usr/bin/env bash
# Project maintenance lives outside the standalone launcher.
set -eu
cur_path=$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/run.sh

cmd_gen() {
    local target="$PWD/run.sh"
    if [[ -e "$target" || -L "$target" ]]; then
        echo "run.sh already exists: $target" >&2
        return 0
    fi
    cp -n "$cur_path" "$target"
    echo "Generated: $target"
}

cmd_update() { # up -> Update run.sh internals before OS-specific setup.
    local target="${PWD}/run.sh"
    local os_marker="# --- OS-specific setup ---"
    local path_routes_marker="# --- Path Routes ---"
    local prefix_handlers_marker="# --- Prefix Handlers ---"
    local user_default_params_marker="# --- User Default Params ---"
    local user_defined_commands_marker="# --- User-defined Commands ---"
    local entrypoint_marker="# --- Script Entrypoint ---"
    # Structural markers in source order. The first one present in the target
    # is used as the splice boundary; everything before it in target is
    # replaced with everything before it in source, and everything from it
    # onward in target is preserved.
    local marker_chain=(
        "$os_marker"
        "$path_routes_marker"
        "$prefix_handlers_marker"
        "$user_default_params_marker"
        "$user_defined_commands_marker"
    )
    local marker
    local boundary_idx=-1
    local insert_path_routes="no"
    local insert_user_default_params="no"
    local tmp m i

    if [[ ! -f "$target" ]]; then
        echo "run.sh not found: $target" >&2
        return 1
    fi

    local migrating_fuzzy=no
    if grep -q '^find_fuzzy_cmd()' "$target"; then
        migrating_fuzzy=yes
    fi

    # Source must contain every structural marker.
    for m in "${marker_chain[@]}"; do
        if ! awk -v marker="$m" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$cur_path"; then
            echo "Marker not found in source: $m" >&2
            return 1
        fi
    done

    # Source must also contain the entrypoint marker (it lives after the
    # splice boundary and is updated separately).
    if ! awk -v marker="$entrypoint_marker" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$cur_path"; then
        echo "Marker not found in source: $entrypoint_marker" >&2
        return 1
    fi

    # Pick the earliest structural marker that exists in target as the splice
    # boundary. Falling back through the chain lets us upgrade legacy run.sh
    # files that predate later markers (e.g. missing # --- OS-specific setup ---).
    for i in "${!marker_chain[@]}"; do
        m="${marker_chain[$i]}"
        if awk -v marker="$m" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$target"; then
            marker="$m"
            boundary_idx=$i
            break
        fi
    done

    if (( boundary_idx < 0 )); then
        echo "Marker not found in target: $os_marker" >&2
        echo "(also tried: $path_routes_marker, $prefix_handlers_marker, $user_default_params_marker, $user_defined_commands_marker)" >&2
        return 1
    fi

    if (( boundary_idx > 0 )); then
        echo "Notice: target missing '$os_marker'; using '$marker' as splice boundary." >&2
    fi

    # Path Routes lives at chain index 1; only need to insert it if the
    # boundary is before it AND target lacks it.
    if (( boundary_idx < 1 )); then
        if ! awk -v marker="$path_routes_marker" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$target"; then
            insert_path_routes="yes"
            if ! awk -v marker="$prefix_handlers_marker" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$target"; then
                echo "Marker not found in target: $prefix_handlers_marker" >&2
                return 1
            fi
        fi
    fi

    # User Default Params lives at chain index 3; only need to insert it if
    # the boundary is before it AND target lacks it.
    if (( boundary_idx < 3 )); then
        if ! awk -v marker="$user_default_params_marker" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$target"; then
            insert_user_default_params="yes"
            if ! awk -v marker="$user_defined_commands_marker" '$0 == marker { found = 1 } END { exit found ? 0 : 1 }' "$target"; then
                echo "Marker not found in target: $user_defined_commands_marker" >&2
                return 1
            fi
        fi
    fi

    tmp="$(mktemp "${target}.tmp.XXXXXX")" || return 1

    awk \
        -v marker="$marker" \
        -v path_routes_marker="$path_routes_marker" \
        -v prefix_handlers_marker="$prefix_handlers_marker" \
        -v user_default_params_marker="$user_default_params_marker" \
        -v user_defined_commands_marker="$user_defined_commands_marker" \
        -v entrypoint_marker="$entrypoint_marker" \
        -v insert_path_routes="$insert_path_routes" \
        -v insert_user_default_params="$insert_user_default_params" '
        FNR == NR {
            if ($0 == marker) {
                source_done = 1
            }
            if (!source_done) {
                source_prefix = source_prefix $0 ORS
            }

            if ($0 == path_routes_marker) {
                in_source_path_routes = 1
            }
            if (in_source_path_routes && $0 == prefix_handlers_marker) {
                in_source_path_routes = 0
            }
            if (in_source_path_routes) {
                source_path_routes = source_path_routes $0 ORS
            }

            if ($0 == user_default_params_marker) {
                in_source_user_default_params = 1
            }
            if (in_source_user_default_params && $0 == user_defined_commands_marker) {
                in_source_user_default_params = 0
            }
            if (in_source_user_default_params) {
                source_user_default_params = source_user_default_params $0 ORS
            }

            # Collect the entrypoint block (marker to EOF) so it can replace
            # a stale entrypoint in the target file.
            if ($0 == entrypoint_marker) {
                in_source_entrypoint = 1
            }
            if (in_source_entrypoint) {
                source_entrypoint = source_entrypoint $0 ORS
            }

            next
        }
        !target_done {
            if ($0 == marker) {
                printf "%s", source_prefix
                target_done = 1
            }
        }
        target_done && insert_path_routes == "yes" && $0 == prefix_handlers_marker {
            printf "%s", source_path_routes
        }
        target_done && insert_user_default_params == "yes" && $0 == user_defined_commands_marker {
            printf "%s", source_user_default_params
        }
        target_done && !entrypoint_replaced {
            if ($0 == entrypoint_marker) {
                printf "%s", source_entrypoint
                entrypoint_replaced = 1
            } else {
                print
            }
        }
    ' "$cur_path" "$target" > "$tmp" || {
        rm -f "$tmp"
        return 1
    }

    if ! bash -n "$tmp"; then
        echo "Invalid generated script. Original left unchanged." >&2
        rm -f "$tmp"
        return 1
    fi
    chmod --reference="$target" "$tmp" 2>/dev/null || chmod "$(stat -f '%Lp' "$target")" "$tmp"
    mv "$tmp" "$target" || return 1
    echo "Updated: $target"
    if [[ "$migrating_fuzzy" == yes ]]; then
        echo "Migration: ./run.sh no longer matches fuzzy shortcuts. Use full command names in scripts and source shell/r.sh for interactive r." >&2
    fi
}

case ${1:-} in
    gen|update) [[ $# == 1 ]] || exit 2; "cmd_$1" ;;
    *) echo 'Usage: bash shell/manage.sh gen|update' >&2; exit 2 ;;
esac
