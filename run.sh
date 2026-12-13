#!/usr/bin/env bash

# run-sh: shortcut-v1
# Shared with shell/r.sh and shell/fuzzy.sh. Bump this marker on incompatible
# changes to CMD_NAMES, CMD_ALIAS_BY_NAME, CMD_COMMENT_BY_NAME or resolver semantics.
# Bash 4+ | ./run.sh help | ./run.sh --list --tsv
# Add cmd_<name>() below the AI insert marker near EOF. Example:
#   cmd_build() { # b -> Build the app.
#       make "$@"
#   }
# Aliases are optional and must not reuse a command name.
# Use --flag=value for defaults and -- before options for the command.
# Routes take the full path and raw arguments. Longest handler prefix wins.
# Keep project changes below the OS-specific setup marker for updates.

RUN_SH_MIN_BASH_MAJOR=4
if [[ -z "${BASH_VERSINFO[0]:-}" || "${BASH_VERSINFO[0]}" -lt "$RUN_SH_MIN_BASH_MAJOR" ]]; then
    # macOS may still resolve /usr/bin/env bash to Bash 3.2.
    for run_sh_bash in /opt/homebrew/bin/bash /usr/local/bin/bash /opt/local/bin/bash; do
        if [[ -x "$run_sh_bash" ]] && "$run_sh_bash" -c '(( BASH_VERSINFO[0] >= 4 ))' 2>/dev/null; then
            exec "$run_sh_bash" "$0" "$@"
        fi
    done
    echo "Error: run.sh requires Bash ${RUN_SH_MIN_BASH_MAJOR}.0 or newer; current version is ${BASH_VERSION:-unknown}." >&2
    exit 2
fi

cur_dir=$PWD
cur_path="${BASH_SOURCE[0]}"
if [[ "$cur_path" != */* && ! -f "$cur_path" ]]; then
    cur_path="$(command -v "$cur_path")"
fi
cur_workdir=$(CDPATH= cd -- "$(dirname "$cur_path")" && pwd -L)
cur_filename=$(basename "$cur_path")
cur_path="${cur_workdir}/${cur_filename}"

# Cached command index shared with the optional shortcut-v1 wrapper.
RUN_SH_FIELD_SEP=$'\034'
declare -a CMD_NAMES=() HANDLER_PREFIXES=()
declare -A CMD_LOOKUP=() CMD_ALIAS_BY_NAME=() CMD_COMMENT_BY_NAME=()
declare -A HANDLER_COMMENT_BY_NAME=()
declare -a RUN_PATH_ROUTE_PREFIXES=() RUN_PATH_ROUTE_FUNCS=()
_run_index_ready=no

add_path_route() {
    local prefix="$1"
    local func="$2"

    if [[ -z "$prefix" || -z "$func" ]]; then
        echo "add_path_route requires a path prefix and function name." >&2
        return 1
    fi
    if [[ "$prefix" != */ ]]; then
        echo "add_path_route prefix must end with '/': $prefix" >&2
        return 1
    fi

    RUN_PATH_ROUTE_PREFIXES+=("$prefix")
    RUN_PATH_ROUTE_FUNCS+=("$func")
}

_internal_resolve_real_path() {
    # Follow symlink chains to return the canonical path of the file.
    local file="$1"
    local dir link
    while [[ -L "$file" ]]; do
        dir="$(cd "$(dirname "$file")" && pwd -P)"
        link="$(readlink "$file")"
        if [[ "$link" == /* ]]; then
            file="$link"
        else
            file="$dir/$link"
        fi
    done
    printf '%s\n' "$file"
}

select_yes_or_no() {
    local tip="$*"
    # if tip is not empty, add space
    if [[ -n "$tip" ]]; then
        tip="$tip "
    fi
    echo "${tip}Are you sure you want to continue? [Y/n]" >&2
    read -r input
    case "$input" in
    [yY][eE][sS] | [yY])
        echo "yes"
        ;;
    [nN][oO] | [nN])
        echo "no"
        ;;
    *)
        echo "Invalid input: $input" >&2
        echo "no"
        ;;
    esac
}

# --- Source Scan ---
_internal_scan_script_index() {
    # Keep empty fields distinct. Prefer inline comments, then next, then previous.
    awk -v OFS="$RUN_SH_FIELD_SEP" '
        { lines[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                name = lines[i]
                if (name !~ /^[[:space:]]*(cmd_[A-Za-z0-9_]+|run_[A-Za-z0-9_]+_handler)[[:space:]]*\(\)/) continue
                sub(/^[[:space:]]*/, "", name)
                sub(/[[:space:]]*\(.*/, "", name)
                kind = (name ~ /^cmd_/) ? "cmd" : "handler"
                sub(/^(cmd_|run_)/, "", name)
                if (kind == "handler") sub(/_handler$/, "", name)

                text = lines[i]
                if (text ~ /#/) sub(/.*#/, "", text)
                else {
                    text = lines[i+1] ~ /^[[:space:]]*#/ ? lines[i+1] : lines[i-1]
                    if (!sub(/^[[:space:]]*#/, "", text)) text = ""
                }
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", text)
                alias = ""
                if (match(text, / *-> */)) {
                    if (kind == "cmd") alias = substr(text, 1, RSTART-1)
                    text = substr(text, RSTART+RLENGTH)
                }
                print kind, name, alias, text
            }
        }
    ' "$cur_path"
}

_internal_load_scan_data() {
    [[ $_run_index_ready == yes ]] && return 0
    local data kind name alias comment owner
    data=$(_internal_scan_script_index) || return 1
    CMD_NAMES=()
    CMD_LOOKUP=()
    HANDLER_PREFIXES=()
    while IFS="$RUN_SH_FIELD_SEP" read -r kind name alias comment; do
        [[ -n $name ]] || continue
        if [[ $kind == handler ]]; then
            HANDLER_PREFIXES+=("$name")
            HANDLER_COMMENT_BY_NAME["${name}_…"]=$comment
            continue
        fi
        if [[ -n ${CMD_LOOKUP[$name]:-} ]]; then
            echo "Error: duplicate command name '$name'." >&2
            return 1
        fi
        CMD_NAMES+=("$name")
        CMD_LOOKUP["$name"]=$name
        CMD_ALIAS_BY_NAME["$name"]=$alias
        CMD_COMMENT_BY_NAME["$name"]=$comment
    done <<< "$data"

    # Resolve aliases only after every canonical name is known.
    for name in "${CMD_NAMES[@]}"; do
        alias=${CMD_ALIAS_BY_NAME[$name]}
        [[ -n $alias ]] || continue
        owner=${CMD_LOOKUP[$alias]:-}
        if [[ $owner == "$alias" ]]; then
            echo "Error: alias '$alias' for cmd_$name conflicts with command name cmd_$alias." >&2
            return 1
        elif [[ -n $owner ]]; then
            echo "Error: duplicate alias '$alias': cmd_$owner and cmd_$name." >&2
            return 1
        fi
        CMD_LOOKUP["$alias"]=$name
    done
    _run_index_ready=yes
}

find_exact_cmd() {
    local cmd="$1"
    local resolved

    _internal_load_scan_data || return 1
    resolved="${CMD_LOOKUP[$cmd]:-}"
    if [[ -n "$resolved" ]]; then
        echo "$resolved"
        return 0
    fi

    return 2 # No command found
}

_internal_find_handler_prefix() {
    local cmd_name="$1"
    local prefix
    local best_prefix=""

    _internal_load_scan_data || return 1
    for prefix in "${HANDLER_PREFIXES[@]}"; do
        if [[ "$cmd_name" == "$prefix" || "$cmd_name" == "${prefix}_"* ]]; then
            if (( ${#prefix} > ${#best_prefix} )); then
                best_prefix="$prefix"
            fi
        fi
    done

    [[ -n "$best_prefix" ]] || return 1
    printf '%s\n' "$best_prefix"
}

_internal_has_function() {
    declare -F "$1" >/dev/null
}

_internal_run_cmd_by_name() {
    local cmd_name="$1"
    local need_wait="$2"
    shift 2

    echo "Running cmd_${cmd_name}..." >&2
    if [[ "$need_wait" == 'yes' ]]; then
        local ret
        ret=$(select_yes_or_no)
        if [[ "$ret" != 'yes' ]]; then
            echo "Execution cancelled by user." >&2
            return 1
        fi
    fi

    if ! _internal_has_function "cmd_$cmd_name"; then
        echo "Error: Command function cmd_$cmd_name not found." >&2
        return 1
    fi
    "cmd_$cmd_name" "$@"
}

cmd_help() { # Show commands, handlers, path routes, and usage notes.
    _internal_load_scan_data || return 1
    local name alias prefix i
    printf 'Commands:\n'
    for name in "${CMD_NAMES[@]}"; do
        alias=${CMD_ALIAS_BY_NAME[$name]}
        printf '  %-24s - %s\n' "$name${alias:+ ($alias)}" "${CMD_COMMENT_BY_NAME[$name]}"
    done
    if (( ${#HANDLER_PREFIXES[@]} )); then
        printf '\nPrefix handlers:\n'
        for prefix in "${HANDLER_PREFIXES[@]}"; do
            name="${prefix}_…"
            printf '  %-24s - %s\n' "$name" "${HANDLER_COMMENT_BY_NAME[$name]}"
        done
    fi
    if (( ${#RUN_PATH_ROUTE_PREFIXES[@]} )); then
        printf '\nPath routes:\n'
        for i in "${!RUN_PATH_ROUTE_PREFIXES[@]}"; do
            printf '  %-24s - %s\n' "${RUN_PATH_ROUTE_PREFIXES[i]}…" "${RUN_PATH_ROUTE_FUNCS[i]}"
        done
    fi
    cat <<USAGE

Usage notes:
  Commands:  ./${cur_filename} --list --tsv    # name, alias, description
  Defaults:  ./${cur_filename} --target=prod <cmd>  # --flag=true or --no-flag
  End flags: ./${cur_filename} <cmd> -- <args...>
  Pause:     ./${cur_filename} -p <cmd>          # confirm cmd_* only
  Symlink:   ln -s $cur_filename <command>
USAGE
}

_run_handler_func() {
    local cmd_name="$1"
    shift
    local cmd_arg1="$1"
    local func="run_${cmd_name}_handler"

    echo "run $cmd_name handler:" >&2
    if [[ "$cmd_name" == "$cmd_arg1" ]]; then
        "$func" "${@:2}"
    else
        local cmd_body="${cmd_arg1#${cmd_name}_}"
        "$func" "$cmd_body" "${@:2}"
    fi
}

_internal_find_path_route_func() {
    local path="$1"
    local i prefix func
    local best_prefix=""
    local best_func=""

    for ((i = 0; i < ${#RUN_PATH_ROUTE_PREFIXES[@]}; i++)); do
        prefix="${RUN_PATH_ROUTE_PREFIXES[i]}"
        func="${RUN_PATH_ROUTE_FUNCS[i]}"

        if [[ "$path" == "$prefix"* && ${#prefix} -gt ${#best_prefix} ]]; then
            best_prefix="$prefix"
            best_func="$func"
        fi
    done

    [[ -n "$best_func" ]] || return 1
    printf '%s\n' "$best_func"
}

run_main() {
    _internal_load_scan_data || return 1
    if [[ $# == 2 && $1 == --list && $2 == --tsv ]]; then
        local item description
        for item in "${CMD_NAMES[@]}"; do
            description=${CMD_COMMENT_BY_NAME[$item]}
            printf '%s\t%s\t%s\n' "$item" "${CMD_ALIAS_BY_NAME[$item]}" "${description//$'\t'/ }"
        done
        return 0
    fi
    if (( $# == 0 )); then cmd_help; return; fi

    # Parse defaults once. A routed path owns every subsequent argument.
    local -a _rs_args=() _rs_names=() _rs_values=()
    local _rs_arg _rs_name _rs_value _rs_i _rs_prefix _rs_route='' _rs_pause=no
    while (( $# )); do
        _rs_arg=$1
        shift
        case $_rs_arg in
            -p|pause) _rs_pause=yes; continue ;;
            --) _rs_args+=("$@"); break ;;
            --*=*)
                _rs_name=${_rs_arg%%=*}
                _rs_name=${_rs_name#--}
                _rs_value=${_rs_arg#*=}
                ;;
            --no-*) _rs_name=${_rs_arg#--no-}; _rs_value=false ;;
            --*)
                _rs_name=${_rs_arg#--}
                _rs_value=true
                while (( $# )) && [[ $1 == -p || $1 == pause ]]; do
                    _rs_pause=yes
                    shift
                done
                if (( $# )) && [[ $1 != --* ]]; then
                    _rs_value=$1
                    shift
                fi
                ;;
            *)
                if (( ! ${#_rs_args[@]} )) && [[ $_rs_arg == */* ]] &&
                   _rs_route=$(_internal_find_path_route_func "$_rs_arg"); then
                    _rs_args=("$_rs_arg" "$@")
                    break
                fi
                _rs_args+=("$_rs_arg")
                continue
                ;;
        esac
        _rs_name=${_rs_name//-/_}
        if [[ ! $_rs_name =~ ^[A-Za-z_][A-Za-z0-9_]*$ || $_rs_name == _rs_* ]]; then
            echo "Error: invalid default arg name: $_rs_name" >&2
            return 1
        fi
        _rs_names+=("$_rs_name")
        _rs_values+=("$_rs_value")
    done

    for _rs_i in "${!_rs_names[@]}"; do
        _rs_name=${_rs_names[_rs_i]}
        _rs_value=${_rs_values[_rs_i]}
        if [[ -z $_rs_route ]]; then
            if [[ $_rs_name == cmd_* ]] || _internal_find_handler_prefix "$_rs_name" >/dev/null; then
                echo "Error: reserved default arg name: $_rs_name" >&2
                return 1
            fi
            echo "set: $_rs_name = $_rs_value" >&2
        fi
        printf -v "$_rs_name" '%s' "$_rs_value" || return 1
    done
    _internal_init_default_params
    set -- "${_rs_args[@]}"
    if [[ -n $_rs_route ]]; then
        if ! _internal_has_function "$_rs_route"; then
            echo "Error: Path route function '$_rs_route' not found." >&2
            return 1
        fi
        "$_rs_route" "$@"
        return $?
    fi
    if (( $# == 0 )); then cmd_help; return; fi

    local _rs_cmd=${1#cmd_} _rs_match _rs_status
    _rs_cmd=${_rs_cmd:-help}
    shift
    if [[ -n ${CMD_LOOKUP[$_rs_cmd]:-} ]]; then
        _internal_run_cmd_by_name "${CMD_LOOKUP[$_rs_cmd]}" "$_rs_pause" "$@"
        return $?
    fi
    if _rs_prefix=$(_internal_find_handler_prefix "$_rs_cmd") &&
       _internal_has_function "run_${_rs_prefix}_handler"; then
        _run_handler_func "$_rs_prefix" "$_rs_cmd" "$@"
        return $?
    fi

    # shortcut-v1: 0 prints a canonical name, 1 means ambiguity, 2 means no match.
    if [[ ${_RUN_SH_SHORTCUT_V1:-} == 1 ]] && _internal_has_function _run_sh_resolve_shortcut; then
        if _rs_match=$(_run_sh_resolve_shortcut "$_rs_cmd"); then
            _internal_run_cmd_by_name "$_rs_match" "$_rs_pause" "$@"
            return $?
        else
            _rs_status=$?
            (( _rs_status == 2 )) || return "$_rs_status"
        fi
    fi
    echo "Error: Command or handler '$_rs_cmd' not found." >&2
    return 1
}

run_entrypoint() {
    local real_name
    real_name="$(basename "$(_internal_resolve_real_path "$cur_path")")"
    if [[ "$cur_filename" != "$real_name" ]]; then
        if find_exact_cmd "$cur_filename" >/dev/null 2>&1 \
           || _internal_find_handler_prefix "$cur_filename" >/dev/null 2>&1; then
            run_main "$cur_filename" "$@"
        else
            run_main "$@"
        fi
    else
        run_main "$@"
    fi
}

# --- OS-specific setup ---
is_mac=false
if [ "$(uname)" == "Darwin" ];then
    # Mac OS X OS
    is_mac=true
fi
OPEN='xdg-open'
if $is_mac;then
    OPEN=open
fi

# --- Path Routes ---
# Route path-like commands before command lookup.
# Example: ./run.sh tests/cc -k smoke → run_pytest tests/cc -k smoke
add_path_route "tests/" run_pytest

run_pytest() {
    echo "run_pytest $@"
    # pytest "$@"
}

# --- Prefix Handlers ---
# A handler receives commands that share one prefix:
# - `run_test_handler` handles `test_…`
# - `./run.sh test_demo a b` calls `run_test_handler demo a b`
# - `./run.sh test a b` calls `run_test_handler a b`
# Do not define run_cmd_handler — cmd_ is reserved for cmd_<name>() commands.
run_test_handler() { # Demo prefix: test_… → remaining args.
    echo "$@"
}

run_py_handler() { # Demo prefix: py_… → remaining args.
    echo "$@"
}

run_dc_handler() { # Forward dc_… to docker.
    docker "$@"
}

# --- User Default Params ---
# Initialize shared params here so cmd_* functions can use them directly.
# CLI values like `--target foo` are assigned before this runs and therefore
# override these defaults.
_internal_init_default_params() {
    : "${target:=demo}"
    : "${target_dir:=${cur_workdir}/${target}}"
}

# --- User-defined Commands ---
# Add new commands as `cmd_<name>()`.
# AI: do not scan the whole file — jump to the insert marker near Entrypoint:
#   # --- AI insert: new cmd_* functions below this line ---
# Comment forms (see file header for full rules):
#   cmd_foo() { # Help text only.              # default: no alias
#   cmd_foo() { # f -> Help text.              # optional: short alias "f"
# Never use the command name as the alias:
#   cmd_foo() { # foo -> Help.                 # WRONG: conflicts with name
cmd_gen() { # Generate a fresh run.sh template in the current directory.
    local target="${PWD}/run.sh"

    if [[ -e "$target" ]]; then
        echo "run.sh already exists: $target" >&2
        return 0
    fi

    # Keep section boundaries but leave project routes and handlers opt-in.
    awk '
        /^# --- Path Routes ---$/ { skip=1; print; print ""; next }
        /^# --- Prefix Handlers ---$/ { print; print ""; next }
        /^# --- User Default Params ---$/ { skip=0 }
        /^# --- User-defined Commands ---$/ { skip=1; print; next }
        /^# --- AI insert:/ { skip=0 }
        !skip { print }
    ' "$cur_path" > "$target" || return 1
    chmod +x "$target" || return 1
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

    chmod --reference="$target" "$tmp" 2>/dev/null || chmod +x "$tmp"
    mv "$tmp" "$target" || return 1
    echo "Updated: $target"
    if [[ "$migrating_fuzzy" == yes ]]; then
        echo "Migration: ./run.sh no longer matches fuzzy shortcuts. Use full command names in scripts and source shell/r.sh for interactive r." >&2
    fi
}

# Demo commands: comment layouts, shared defaults, and symlink fixture.
cmd_show_target() { # Print shared target defaults (demo for --target).
    printf 'target=%s\n' "$target"
    printf 'target_dir=%s\n' "$target_dir"
}

cmd_hello()  # hi -> Say hello.
{
    echo "hello"
}

# st -> Show status.
cmd_status()
{
    echo 'status'
}

cmd_deploy()
# d -> Deploy.
{
    echo 'deploy'
}

cmd_doc()
{
    echo 'doc'
}

# --- AI insert: new cmd_* functions below this line ---
# Grep this exact line; insert new cmd_*() blocks immediately below.
# Leave `# --- Script Entrypoint ---` as the section end.

# --- Script Entrypoint ---
# Must stay last so every cmd_* / handler is defined before dispatch runs.
# Logic lives in run_entrypoint() (launcher internals above).
run_entrypoint "$@"
