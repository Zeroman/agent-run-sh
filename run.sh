#!/usr/bin/env bash

# run-sh: shortcut-v1
# run-sh: project-first
# run-sh: argv-v2
# Agents: ./run.sh --list --tsv [filter] lists commands, handlers and routes.
# Columns: type, name, alias, line, invocation, description. Replace NAME or PATH.
# ./run.sh --target=prod --flag --no-cache build --force
# Leading --key=value sets a default, --flag sets true and --no-flag sets false.
# After the command every argument is literal, including --, -p and pause. No separator needed.
# Add cmd_<name>() at the AI insert marker. Use # description or # alias -> description.
# Validate with ./run.sh --check. From a trusted copy, ./run.sh --inspect FILE reads FILE as text.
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

# Discovery skips project setup. Sourcing as a library still loads project functions.
_rs_discover=no
if [[ ${BASH_SOURCE[0]} == "$0" && ( ! -L $cur_path || $cur_filename == run.sh ) ]]; then
    case ${1:-help} in
        -p|pause|help|--help|--list|--check|--inspect) _rs_discover=yes ;;
    esac
fi
if [[ $_rs_discover == no ]]; then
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
fi
_internal_resolve_real_path() {
    local file=$1 link
    while [[ -L $file ]]; do
        link=$(readlink "$file") || return 1
        [[ $link == /* ]] || link="${file%/*}/$link"
        file=$link
    done
    printf '%s\n' "$file"
}

# --- Source Scan ---
# Use only literal declarations. Never evaluate text taken from the inspected file.
_internal_scan_script_index() {
    local mode=${1:-index} file=${2:-$cur_path}
    [[ -f $file && -r $file ]] || { echo "Cannot read: $file" >&2; return 1; }
    RUN_FILTER=${3:-} awk -v mode="$mode" -v sep="$RUN_SH_FIELD_SEP" -v discover="$_rs_discover" '
        function error(msg) { print "Error: " msg > "/dev/stderr"; failed=1 }
        function literal(word,    quote) {
            quote=substr(word,1,1)
            if ((quote=="\"" || quote=="\047") && substr(word,length(word))==quote)
                return substr(word,2,length(word)-2)
            return word
        }
        function emit(kind,name,alias,line,call,text) {
            if (mode=="index") {
                print kind,name,alias,text
                return
            }
            if (kind=="cmd" && name=="help") return
            if (kind=="handler") name=name "_"
            if (kind=="route") alias=""
            if (!index(name,filter) && !index(alias,filter)) return
            gsub(/[[:cntrl:]]/, " ", text)
            gsub(/[[:cntrl:]]/, " ", alias)
            if (mode=="list") {
                print (kind=="cmd" ? "command" : kind),name,alias,line,"./run.sh " call,text
            }
        }
        BEGIN {
            filter=ENVIRON["RUN_FILTER"]
            OFS=(mode=="index" ? sep : "\t")
            if (mode=="list") print "type","name","alias","line","invocation","description"
        }
        { lines[NR]=$0 }
        /^[[:space:]]*[a-zA-Z_][a-zA-Z_0-9]*[[:space:]]*\(\)/ {
            fn=$0
            sub(/^[[:space:]]*/, "", fn)
            sub(/[[:space:]]*\(.*/, "", fn)
            defined[fn]=1
            if (fn ~ /^(cmd_[A-Za-z0-9_]+|run_[A-Za-z0-9_]+_handler)$/) functions[NR]=fn
        }
        END {
            for (i=1; i<=NR; i++) {
                if (discover=="yes" && lines[i] ~ /^[[:space:]]*add_path_route[[:space:]]+/) {
                    split(lines[i],fields," ")
                    path=literal(fields[2]); target=literal(fields[3])
                    if (path !~ /^[A-Za-z0-9_.\/+@-]+$/ || target !~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
                        print "Warning: unresolved route at line " i > "/dev/stderr"
                        continue
                    }
                    if (mode=="check" && (path !~ /\/$/ || !(target in defined)))
                        error("invalid route " path " -> " target " at line " i)
                    text=lines[i]
                    if (!sub(/^[^#]*#[[:space:]]*/, "", text)) text=target
                    emit("route",path,target,i,path "PATH",text)
                    routes++
                    continue
                }
                if (!(i in functions)) continue
                name=functions[i]
                kind=(name ~ /^cmd_/ ? "cmd" : "handler")
                sub(/^(cmd_|run_)/, "", name)
                if (kind=="handler") sub(/_handler$/, "", name)
                text=lines[i]
                if (text ~ /#/) sub(/.*#/, "", text)
                else {
                    text=lines[i+1] ~ /^[[:space:]]*#/ ? lines[i+1] : lines[i-1]
                    if (text ~ /^# --- .* ---$/ || !sub(/^[[:space:]]*#/, "", text)) text=""
                }
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", text)
                alias=""
                if (match(text, / *-> */)) {
                    if (kind=="cmd") alias=substr(text,1,RSTART-1)
                    text=substr(text,RSTART+RLENGTH)
                }
                if (kind=="cmd") {
                    if (names[name]++) error("duplicate command name \047" name "\047")
                    if (alias!="") {
                        if ("cmd_" alias in defined) error("alias \047" alias "\047 for cmd_" name " conflicts with command name cmd_" alias)
                        if (aliases[alias]++) error("duplicate alias \047" alias "\047")
                    }
                    if (name!="help") commands++
                } else handlers++
                emit(kind,name,alias,i,name (kind=="handler" ? "_NAME" : ""),text)
            }
            if (failed) exit 1
            if (mode=="check") printf "OK: %d commands, %d handlers, %d routes\n",commands,handlers,routes
        }
    ' < "$file"
}

_internal_load_scan_data() {
    [[ $_run_index_ready == yes ]] && return 0
    local data kind name alias comment
    data=$(_internal_scan_script_index) || return 1
    CMD_NAMES=()
    CMD_LOOKUP=()
    HANDLER_PREFIXES=()
    while IFS="$RUN_SH_FIELD_SEP" read -r kind name alias comment; do
        [[ -n $name ]] || continue
        if [[ $kind == route ]]; then
            RUN_PATH_ROUTE_PREFIXES+=("$name")
            RUN_PATH_ROUTE_FUNCS+=("$alias")
            continue
        fi
        if [[ $kind == handler ]]; then
            HANDLER_PREFIXES+=("$name")
            HANDLER_COMMENT_BY_NAME["${name}_…"]=$comment
            continue
        fi
        CMD_NAMES+=("$name")
        CMD_LOOKUP["$name"]=$name
        CMD_ALIAS_BY_NAME["$name"]=$alias
        CMD_COMMENT_BY_NAME["$name"]=$comment
        if [[ -n $alias ]]; then CMD_LOOKUP["$alias"]=$name; fi
    done <<< "$data"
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
    if ! _internal_has_function "cmd_$cmd_name"; then
        echo "Error: Command function cmd_$cmd_name not found." >&2
        return 1
    fi
    "cmd_$cmd_name" "${@:2}"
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
  Discover: ./${cur_filename} --list --tsv [filter]   # NAME and PATH are placeholders
  Validate: ./${cur_filename} --check
  Defaults: ./${cur_filename} --target=prod --flag --no-cache <command>
  Forward:  ./${cur_filename} <command> --tool-option   # all trailing arguments are literal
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
    case ${1:-help} in
        --inspect)
            [[ $# == 2 ]] || { echo "Usage: ./$cur_filename --inspect FILE" >&2; return 2; }
            _internal_scan_script_index list "$2"; return ;;
        --list)
            shift
            [[ ${1:-} != --tsv ]] || shift
            (( $# <= 1 )) || { echo "Usage: ./$cur_filename --list --tsv [filter]" >&2; return 2; }
            _internal_scan_script_index list "$cur_path" "${1:-}"; return ;;
        --check)
            (( $# == 1 )) || return 2
            bash -n "$cur_path" && _internal_scan_script_index check; return ;;
        --help) cmd_help --help; return ;;
        help) cmd_help; return ;;
    esac
    _internal_load_scan_data || return 1
    local _rs_name _rs_value _rs_prefix _rs_route=''
    while (( $# )); do
        case $1 in
            --) shift; break ;;
            -p|pause) echo "Interactive confirmation is not available in direct calls." >&2; return 2 ;;
            --*=*) _rs_name=${1%%=*}; _rs_name=${_rs_name#--}; _rs_value=${1#*=} ;;
            --no-*) _rs_name=${1#--no-}; _rs_value=false ;;
            --*) _rs_name=${1#--}; _rs_value=true ;;
            *) break ;;
        esac
        _rs_name=${_rs_name//-/_}
        if [[ ! $_rs_name =~ ^[A-Za-z_][A-Za-z0-9_]*$ || $_rs_name == _rs_* || $_rs_name == cmd_* ]] ||
           _internal_find_handler_prefix "$_rs_name" >/dev/null; then
            echo "Error: invalid or reserved default arg name: $_rs_name" >&2
            return 1
        fi
        printf -v "$_rs_name" '%s' "$_rs_value" || return 1
        shift
    done
    _internal_init_default_params
    if (( $# == 0 )); then cmd_help; return; fi
    if [[ $1 == */* ]]; then _rs_route=$(_internal_find_path_route_func "$1") || _rs_route=''; fi
    if [[ -n $_rs_route ]]; then
        if ! _internal_has_function "$_rs_route"; then
            echo "Error: Path route function '$_rs_route' not found." >&2
            return 1
        fi
        "$_rs_route" "$@"
        return $?
    fi
    local _rs_cmd=$1 _rs_match _rs_status
    shift
    if [[ -n ${CMD_LOOKUP[$_rs_cmd]:-} ]]; then
        _internal_run_cmd_by_name "${CMD_LOOKUP[$_rs_cmd]}" "$@"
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
            _internal_run_cmd_by_name "$_rs_match" "$@"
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
