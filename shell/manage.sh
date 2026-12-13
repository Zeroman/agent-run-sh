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

# New scripts put project code first. Older projects can call launcher
# functions at top level, so keep their original initialization order.
merge_launcher() {
    awk '
        BEGIN {
            marker[1] = "# --- OS-specific setup ---"
            marker[2] = "# --- Path Routes ---"
            marker[3] = "# --- Prefix Handlers ---"
            marker[4] = "# --- User Default Params ---"
            marker[5] = "# --- User-defined Commands ---"
            marker[6] = "# --- Launcher internals ---"
            marker[7] = "# --- Script Entrypoint ---"
            for (i=1; i<=7; i++) section[marker[i]]=i
        }
        function fail(msg) {
            print "Update refused: " msg > "/dev/stderr"
            exit 1
        }
        FNR == NR {
            if ($0 in section) {
                part=section[$0]
                source_count[part]++
            }
            template[part+0]=template[part+0] $0 ORS
            next
        }
        {
            if ($0 in section) {
                block=section[$0]
                if (seen[block]++ || block < last) invalid=$0
                last=block
            }
            if (block == 6 && /^[[:space:]]*cmd_[a-zA-Z0-9_]+[[:space:]]*\(\)/ && !/^cmd_help\(\)/)
                misplaced=1
            if (block >= 1 && block <= 5) project[block]=project[block] $0 ORS
            if ($0 == "# run-sh: project-first") modern=1
        }
        END {
            for (i=1; i<=7; i++)
                if (source_count[i]!=1) fail("invalid template section " marker[i])
            if (misplaced) fail("move project commands above Launcher internals first")
            if (invalid) fail("duplicate or misplaced " invalid)
            if (!seen[5]) fail("missing " marker[5])
            if (!seen[7]) fail("missing " marker[7])
            if (modern && !seen[6]) fail("missing " marker[6])
            header=template[0]
            core=template[6]
            if (!seen[6]) {
                sub(/# run-sh: project-first\n/, "", header)
                # Legacy layout loads helpers first. Move the setup guard around
                # the project block, keeping both ends in managed sections.
                guard="if [[ $_rs_discover == no ]]; then"
                sub(/if \[\[ \$[_]rs_discover == no \]\]; then\n$/, "", header)
                sub(/^[^\n]*\nfi\n/, "", core)
                sub(/---\n/, "---\nfi\n", template[7])
                sub(/OS-specific setup and Launcher internals/, "OS-specific setup and Script Entrypoint", header)
            }
            printf "%s", header
            if (!seen[6]) printf "%s%s\n", core, guard
            for (i=1; i<=5; i++) {
                if (seen[i]) printf "%s", project[i]
                else if (i==4) {
                    # Pre-defaults releases used these values in generated commands.
                    print marker[4]
                    print "_internal_init_default_params() {"
                    print "    : \"${target:=demo}\""
                    print "    : \"${target_dir:=${cur_workdir}/${target}}\""
                    print "}\n"
                } else printf "%s", template[i]
            }
            if (seen[6]) printf "%s", core
            printf "%s", template[7]
        }
    ' "$cur_path" "$1"
}

cmd_update() {
    local target="$PWD/run.sh" tmp migrating_fuzzy=no
    if [[ ! -f $target || -L $target ]]; then
        echo "Expected a regular project script at $target" >&2
        return 1
    fi
    if grep -q '^find_fuzzy_cmd()' "$target"; then
        migrating_fuzzy=yes
    fi
    tmp=$(mktemp "${target}.tmp.XXXXXX") || return 1
    if ! merge_launcher "$target" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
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
