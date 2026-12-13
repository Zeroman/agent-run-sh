#!/usr/bin/env bash

# run-sh: shortcut-v1
# run-sh: project-first
# Bump shortcut-v1 if the command index or shell/fuzzy.sh resolver contract changes.
# Bash 4+ | ./run.sh help | ./run.sh --list --tsv
# Add cmd_<name>() below the AI insert marker. Use # description or # alias -> description.
# Use --flag=value for defaults and -- before options for the command.
# Routes take the full path and raw arguments. Longest handler prefix wins.
# Edit only the project sections between OS-specific setup and Launcher internals.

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
[[ $cur_path == */* ]] || cur_path="./$cur_path"
cur_filename=${cur_path##*/}
cur_workdir=${cur_path%/*}
if [[ $cur_workdir == . ]]; then
    cur_workdir=$PWD
else
    cur_workdir=$(CDPATH= cd -- "${cur_workdir:-/}" && pwd -L) || exit 1
fi
cur_path="${cur_workdir}/${cur_filename}"

# Cached command index shared with the optional shortcut-v1 wrapper.
RUN_SH_FIELD_SEP=$'\034'
declare -a CMD_NAMES=() HANDLER_PREFIXES=()
declare -A CMD_LOOKUP=() CMD_ALIAS_BY_NAME=() CMD_COMMENT_BY_NAME=()
declare -A HANDLER_COMMENT_BY_NAME=()
declare -a RUN_PATH_ROUTE_PREFIXES=() RUN_PATH_ROUTE_FUNCS=()
_run_index_ready=no

add_path_route() {
    if [[ ${1:-} != */ || -z ${2:-} ]]; then
        echo 'add_path_route requires a prefix ending in / and a function name.' >&2
        return 1
    fi
    RUN_PATH_ROUTE_PREFIXES+=("$1")
    RUN_PATH_ROUTE_FUNCS+=("$2")
}

# --- OS-specific setup ---
is_mac=false
OPEN='xdg-open'
if [[ $OSTYPE == darwin* ]]; then
    is_mac=true
    OPEN=open
fi

# --- Path Routes ---

# --- Prefix Handlers ---

# --- User Default Params ---
# CLI values are assigned before these defaults.
_internal_init_default_params() {
    :
}

# --- User-defined Commands ---
# --- AI insert: new cmd_* functions below this line ---

# --- Launcher internals ---
_internal_resolve_real_path() {
    local file=$1 link
    while [[ -L $file ]]; do
        link=$(readlink "$file") || return 1
        [[ $link == /* ]] || link="${file%/*}/$link"
        file=$link
    done
    printf '%s\n' "$file"
}

select_yes_or_no() {
    local tip="$*" input=''
    echo "${tip:+$tip }Are you sure you want to continue? [y/N]" >&2
    read -r input || input=''
    case $input in
        [yY][eE][sS]|[yY]) echo yes ;;
        *) echo no ;;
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
                    if (text ~ /^# --- .* ---$/ || !sub(/^[[:space:]]*#/, "", text)) text = ""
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
    _internal_load_scan_data || return 1
    [[ -n ${CMD_LOOKUP[$1]:-} ]] || return 2
    printf '%s\n' "${CMD_LOOKUP[$1]}"
}

_internal_find_handler_prefix() {
    local prefix best=''
    _internal_load_scan_data || return 1
    for prefix in "${HANDLER_PREFIXES[@]}"; do
        if [[ $1 == "$prefix" || $1 == "${prefix}_"* ]] && (( ${#prefix} > ${#best} )); then
            best=$prefix
        fi
    done
    [[ -n $best ]] || return 1
    printf '%s\n' "$best"
}

_internal_has_function() {
    declare -F "$1" >/dev/null
}

_internal_run_cmd_by_name() {
    local cmd_name=$1
    if [[ $2 == yes && $(select_yes_or_no) != yes ]]; then
        echo 'Execution cancelled by user.' >&2
        return 1
    fi
    if ! _internal_has_function "cmd_$cmd_name"; then
        echo "Error: Command function cmd_$cmd_name not found." >&2
        return 1
    fi
    "cmd_$cmd_name" "${@:3}"
}

cmd_help() { # List project commands, handlers and routes.
    _internal_load_scan_data || return 1
    local name alias prefix i
    printf 'Commands:\n'
    if (( ${#CMD_NAMES[@]} == 1 )); then
        echo '  No project commands yet. Add cmd_<name>() at the AI insert marker.'
    fi
    for name in "${CMD_NAMES[@]}"; do
        [[ $name == help ]] && continue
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
    [[ ${1:-} == --help ]] || return 0
    cat <<USAGE

Usage notes:
  Commands:  ./${cur_filename} --list --tsv [filter]  # name, alias, description
  Validate:  ./${cur_filename} --check
  Defaults:  ./${cur_filename} --target=prod <cmd>  # --flag=true or --no-flag
  End flags: ./${cur_filename} <cmd> -- <args...>
  Pause:     ./${cur_filename} -p <cmd>          # confirm cmd_* only
USAGE
}

_run_handler_func() {
    local prefix=$1 name=$2
    shift 2
    [[ $name == "$prefix" ]] || set -- "${name#${prefix}_}" "$@"
    "run_${prefix}_handler" "$@"
}

_internal_find_path_route_func() {
    local i prefix best='' func=''
    for i in "${!RUN_PATH_ROUTE_PREFIXES[@]}"; do
        prefix=${RUN_PATH_ROUTE_PREFIXES[i]}
        if [[ $1 == "$prefix"* ]] && (( ${#prefix} > ${#best} )); then
            best=$prefix
            func=${RUN_PATH_ROUTE_FUNCS[i]}
        fi
    done
    [[ -n $func ]] || return 1
    printf '%s\n' "$func"
}

run_main() {
    _internal_load_scan_data || return 1
    if [[ $# == 1 && $1 == --help ]]; then cmd_help --help; return; fi
    if [[ $# == 1 && $1 == --check ]]; then
        bash -n "$cur_path" || return 1
        local fn
        for fn in "${CMD_NAMES[@]/#/cmd_}" "${RUN_PATH_ROUTE_FUNCS[@]}"; do
            _internal_has_function "$fn" || { echo "Missing function: $fn" >&2; return 1; }
        done
        for fn in "${HANDLER_PREFIXES[@]}"; do
            _internal_has_function "run_${fn}_handler" || { echo "Missing handler: $fn" >&2; return 1; }
        done
        printf 'OK: %d commands, %d handlers, %d routes\n' "$(( ${#CMD_NAMES[@]} - 1 ))" "${#HANDLER_PREFIXES[@]}" "${#RUN_PATH_ROUTE_FUNCS[@]}"
        return 0
    fi
    if [[ ( $# == 2 || $# == 3 ) && $1 == --list && $2 == --tsv ]]; then
        local item description
        for item in "${CMD_NAMES[@]}"; do
            [[ $item == help ]] && continue
            [[ $item == *"${3:-}"* || ${CMD_ALIAS_BY_NAME[$item]} == *"${3:-}"* ]] || continue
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
        if [[ -z $_rs_route ]] && { [[ $_rs_name == cmd_* ]] || _internal_find_handler_prefix "$_rs_name" >/dev/null; }; then
            echo "Error: reserved default arg name: $_rs_name" >&2
            return 1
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
    local real_path
    if [[ -L $cur_path ]]; then
        real_path=$(_internal_resolve_real_path "$cur_path") || return 1
        if [[ $cur_filename != "${real_path##*/}" ]] &&
           { find_exact_cmd "$cur_filename" || _internal_find_handler_prefix "$cur_filename"; } >/dev/null; then
            set -- "$cur_filename" "$@"
        fi
    fi
    run_main "$@"
}

# --- Script Entrypoint ---
# Keep dispatch last so all functions are defined.
run_entrypoint "$@"
