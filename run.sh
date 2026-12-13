#!/usr/bin/env bash

# run-sh: shortcut-v1
# Shared with shell/r.sh and shell/fuzzy.sh. Bump this marker on incompatible
# changes to CMD_NAMES, CMD_ALIAS_BY_NAME, CMD_COMMENT_BY_NAME or resolver semantics.
# Purpose:
# - This script is a lightweight command launcher for quickly adding personal
#   shell commands without maintaining a separate CLI framework.
# - Add a new function named `cmd_<name>()`, then run it with `./run.sh <name>`.
# - Run `./run.sh help` to see discovered commands and aliases.
# - Requires Bash 4.0 or newer.
#
# How commands are defined:
# - `cmd_<name>()` defines a normal command, for example `cmd_hello()` becomes
#   `./run.sh hello`.
# - `run_<prefix>_handler()` defines a prefix handler, for example
#   `run_test_handler()` handles `./run.sh test_xxx`.
# - Command and handler names may contain letters, numbers, and underscores.
# - Command names must be unique; aliases must be unique; aliases must not
#   conflict with any command name (including the command's own name).
# - Do not define `run_cmd_handler`: `cmd_` is reserved for command functions.
#
# Nearby comments (help text / optional short alias):
# - Default: write help text only. `./run.sh <name>` already works without an
#   alias comment.
#     cmd_env() { # Print environment variables.
# - Optional short alias: ONLY when you want a second, shorter invoke name.
#   Grammar:  # <short_alias> -> <help text>
#     Left of  `->` = short alias (must be DIFFERENT from <name>)
#     Right of `->` = help text shown by `./run.sh help`
#     cmd_update() { # up -> Update run.sh internals.
#     => invoke as `./run.sh update` OR `./run.sh up`
# - WRONG (conflicts, breaks the whole script):
#     cmd_env() { # env -> Print env.     # "env" is already the command name
#     cmd_foo() { # bar -> ...            # if cmd_bar already exists
# - Prefer no alias unless the short form is clearly useful (e.g. up, h, b).
#
# Supported comment layouts (position of the # comment):
# - same line: `cmd_hello() { # hi -> Say hello.`
# - next line: `cmd_build()  # b -> Build the project.`
# - previous line:
#   `# st -> Show status.`
#   `cmd_status()`
#
# Dispatch: path route, exact command or alias, then longest handler prefix.
# Only the optional interactive wrapper supplies a shortcut resolver.
# Use ./run.sh --list --tsv for command names, aliases and descriptions.
#
# Symlink dispatch:
# - If the script is invoked through a symlink whose name differs from the real
#   file name (e.g., `ln -s run.sh grok` then `./grok arg`), the symlink name
#   is automatically prepended as the command: `grok arg` runs as
#   `./run.sh grok arg`.
# - This lets you create short aliases: `ln -s run.sh gp` lets you run
#   `cmd_gp` via `./gp` instead of `./run.sh gp`.
# - If the symlink name doesn't match any command, alias, or handler prefix,
#   it is treated as a direct alias for the script itself: `run_sh` → `run.sh`
#   behaves identically to `./run.sh`.
#
# Handler argument rules:
# - `./run.sh test_demo a b` calls `run_test_handler demo a b`.
# - `./run.sh test a b` calls `run_test_handler a b`.
#
# Path routes:
# - Register path routes with `add_path_route "tests/" run_pytest`.
# - Route prefixes must end with `/`.
# - A path route function receives the full matched path as `$1`, followed by
#   remaining command arguments.
# - Example: `./run.sh tests/cc -k smoke` → `run_pytest tests/cc -k smoke`.
# - Path routes bypass launcher --flag default-arg parsing for arguments
#   after the path token; leading --flags before the path token are still
#   parsed as launcher defaults.
#
# Default args / flags (see also `./run.sh help` Usage notes):
# - `./run.sh --target prod show_target` sets shell var `target=prod` before the cmd.
# - `--name=value` is explicit. `--name` consumes the next non-option value
#   (even a command name) unless absent or starting with --, when it sets true.
# - Use `--name=true` before a command or `--no-name` for false.
# - `--` stops launcher parsing. Before it, -p and pause are reserved and
#   request confirmation for cmd_* only. Route arguments are always forwarded.
#
# Notes for AI/code agents:
# - Keep reusable launcher internals above `# --- OS-specific setup ---`.
# - Keep project-specific commands below `# --- User-defined Commands ---`.
# - Preserve dispatch order and argument forwarding semantics unless explicitly
#   changing the launcher contract.
# - Launcher status messages should go to stderr; command output should remain
#   on stdout for piping.
# - Do not introduce Bash features newer than Bash 4 without updating the
#   version guard.
# - Adding a new command (do NOT read the whole file):
#   1. Grep/search the exact marker:
#        # --- AI insert: new cmd_* functions below this line ---
#   2. Insert the new `cmd_<name>()` block immediately BELOW that line
#      (above `# --- Script Entrypoint ---`).
#   3. Default to help-only comments (`# help text`).
#      Do not write `# <name> -> ...` — that reuses the command name as an
#      alias and fails with: alias 'X' for cmd_X conflicts with command name
#      cmd_X. Only add `# <short> -> help` when short is a real shorter shortcut.
#   4. Smoke-check: `./run.sh help` or `./run.sh <name>`.

RUN_SH_MIN_BASH_MAJOR=4
if [[ -z "${BASH_VERSINFO[0]:-}" || "${BASH_VERSINFO[0]}" -lt "$RUN_SH_MIN_BASH_MAJOR" ]]; then
    echo "Error: run.sh requires Bash ${RUN_SH_MIN_BASH_MAJOR}.0 or newer; current version is ${BASH_VERSION:-unknown}." >&2
    exit 2
fi

cur_dir=$PWD
cur_path="${BASH_SOURCE[0]}"
if [[ "$cur_path" != */* ]]; then
    cur_path="$(command -v "$cur_path")"
fi
cur_workdir=$(cd "$(dirname "$cur_path")" && pwd -L)
cur_filename=$(basename "$cur_path")
cur_path="${cur_workdir}/${cur_filename}"

# --- Cached Index Data ---
# These globals are populated once per process. They cache the scanned command
# metadata so the dispatcher does not reparse the script multiple times.
SCAN_DATA=""
CMD_DATA=""
HANDLER_DATA=""
RUN_SH_FIELD_SEP=$'\034'
declare -a CMD_NAMES=()
declare -a HANDLER_NAMES=()
declare -A CMD_LOOKUP=()
declare -A CMD_ALIAS_BY_NAME=()
declare -A CMD_COMMENT_BY_NAME=()
declare -A HANDLER_EXISTS=()
declare -A HANDLER_COMMENT_BY_NAME=()
declare -a HANDLER_PREFIXES=()
declare -a RUN_PATH_ROUTE_PREFIXES=()
declare -a RUN_PATH_ROUTE_FUNCS=()

# --- Utility Functions ---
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

trim() {
    local var="$*"
    var="${var#${var%%[![:space:]]*}}" # remove leading whitespace
    var="${var%${var##*[![:space:]]}}" # remove trailing whitespace
    echo -n "$var"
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
    # Single source scan for both commands and handlers.
    # Output format:
    #   cmd<sep>name<sep>alias<sep>comment
    #   handler<sep>prefix_…<sep><sep>comment
    # (… = placeholder for remaining args; avoid * which looks like a glob)
    awk -v sep="$RUN_SH_FIELD_SEP" '
        BEGIN { OFS=sep ; ORS="\n" }
        { lines[NR] = $0 }

        function extract_comment(idx, rest_of_line,    comment_part) {
            comment_part = ""
            if (rest_of_line ~ /#/) {
                comment_part = rest_of_line
                sub(/.*#/, "", comment_part)
            } else if (idx + 1 <= NR && lines[idx + 1] ~ /^[[:space:]]*#/) {
                comment_part = lines[idx + 1]
                sub(/^[[:space:]]*#/, "", comment_part)
            } else if (idx > 1 && lines[idx - 1] ~ /^[[:space:]]*#/) {
                comment_part = lines[idx - 1]
                sub(/^[[:space:]]*#/, "", comment_part)
            }
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", comment_part)
            return comment_part
        }

        END {
            for (i = 1; i <= NR; i++) {
                line = lines[i]

                if (line ~ /^[[:space:]]*cmd_([A-Za-z0-9_]+)[[:space:]]*\(\)/) {
                    name = line
                    sub(/^[[:space:]]*cmd_/, "", name)
                    sub(/[[:space:]]*\(.*/, "", name)

                    rest_of_line = line
                    sub(/^[[:space:]]*cmd_[A-Za-z0-9_]+[[:space:]]*\(\)[[:space:]]*/, "", rest_of_line)

                    comment_part = extract_comment(i, rest_of_line)
                    alias = ""
                    comment = ""
                    if (comment_part != "") {
                        if (match(comment_part, / *-> */)) {
                            alias = substr(comment_part, 1, RSTART - 1)
                            comment = substr(comment_part, RSTART + RLENGTH)
                        } else {
                            comment = comment_part
                        }
                    }
                    print "cmd", name, alias, comment
                    continue
                }

                if (line ~ /^[[:space:]]*run_([A-Za-z0-9_]+)_handler[[:space:]]*\(\)/) {
                    name = line
                    sub(/^[[:space:]]*run_/, "", name)
                    sub(/_handler.*/, "_…", name)

                    rest_of_line = line
                    sub(/^[[:space:]]*run_[A-Za-z0-9_]+_handler[[:space:]]*\(\)[[:space:]]*/, "", rest_of_line)

                    comment_part = extract_comment(i, rest_of_line)
                    comment = ""
                    if (comment_part != "") {
                        if (match(comment_part, / *-> */)) {
                            comment = substr(comment_part, RSTART + RLENGTH)
                        } else {
                            comment = comment_part
                        }
                    }
                    print "handler", name, "", comment
                }
            }
        }
    ' "$cur_path"
}

_internal_load_scan_data() {
    local name alias comment prefix scan_data cmd_data handler_data entry_type
    local has_conflict=0
    local -A cmd_name_seen=()
    local -A alias_seen=()

    if [[ -n "$SCAN_DATA" ]]; then
        return
    fi

    scan_data=$(_internal_scan_script_index)

    # Split the single source scan into cmd/handler buckets in pure bash to
    # avoid spawning extra awk processes. Each scan line is:
    #   type<sep>name<sep>alias<sep>comment
    cmd_data=""
    handler_data=""
    while IFS="$RUN_SH_FIELD_SEP" read -r entry_type name alias comment
    do
        [[ -z "$entry_type" ]] && continue
        case "$entry_type" in
            cmd)
                cmd_data+="${name}${RUN_SH_FIELD_SEP}${alias}${RUN_SH_FIELD_SEP}${comment}"$'\n'
                ;;
            handler)
                handler_data+="${name}${RUN_SH_FIELD_SEP}${alias}${RUN_SH_FIELD_SEP}${comment}"$'\n'
                ;;
        esac
    done <<< "$scan_data"
    cmd_data="${cmd_data%$'\n'}"
    handler_data="${handler_data%$'\n'}"

    while IFS="$RUN_SH_FIELD_SEP" read -r name alias _
    do
        [[ -z "$name" ]] && continue
        if [[ -n "${cmd_name_seen[$name]:-}" ]]; then
            echo "Error: duplicate command name '$name': cmd_$name is defined more than once." >&2
            has_conflict=1
        else
            cmd_name_seen["$name"]=1
        fi
        [[ -z "$alias" ]] && continue
        if [[ -n "${cmd_name_seen[$alias]:-}" ]]; then
            echo "Error: alias '$alias' for cmd_$name conflicts with command name cmd_$alias." >&2
            has_conflict=1
        fi
        if [[ -n "${alias_seen[$alias]:-}" ]]; then
            echo "Error: duplicate alias '$alias': cmd_${alias_seen[$alias]} and cmd_$name." >&2
            has_conflict=1
        else
            alias_seen["$alias"]="$name"
        fi
    done <<< "$cmd_data"

    if [[ $has_conflict -ne 0 ]]; then
        return 1
    fi

    SCAN_DATA="$scan_data"
    CMD_DATA="$cmd_data"
    HANDLER_DATA="$handler_data"

    CMD_NAMES=()
    HANDLER_NAMES=()
    CMD_LOOKUP=()
    CMD_ALIAS_BY_NAME=()
    CMD_COMMENT_BY_NAME=()
    HANDLER_EXISTS=()
    HANDLER_COMMENT_BY_NAME=()
    HANDLER_PREFIXES=()

    while IFS="$RUN_SH_FIELD_SEP" read -r name alias comment
    do
        [[ -z "$name" ]] && continue
        CMD_NAMES+=("$name")
        CMD_LOOKUP["$name"]="$name"
        CMD_ALIAS_BY_NAME["$name"]="$alias"
        CMD_COMMENT_BY_NAME["$name"]="$comment"
        if [[ -n "$alias" ]]; then
            CMD_LOOKUP["$alias"]="$name"
        fi
    done <<< "$CMD_DATA"

    while IFS="$RUN_SH_FIELD_SEP" read -r name _ comment
    do
        [[ -z "$name" ]] && continue
        HANDLER_NAMES+=("$name")
        HANDLER_COMMENT_BY_NAME["$name"]="$comment"
        # Display form is "prefix_…"; strip placeholder to recover the prefix.
        prefix="${name%…}"
        prefix="${prefix%_}"
        if [[ -n "$prefix" ]]; then
            HANDLER_EXISTS["$prefix"]=1
            HANDLER_PREFIXES+=("$prefix")
        fi
    done <<< "$HANDLER_DATA"
}

_internal_scan_script_commands() {
    _internal_load_scan_data || return $?
    printf '%s\n' "$CMD_DATA"
}

_internal_scan_script_handlers() {
    _internal_load_scan_data || return $?
    printf '%s\n' "$HANDLER_DATA"
}

# --- Matching Rules ---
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
    [[ "$(type -t "$1" 2>/dev/null)" == "function" ]]
}

_internal_is_valid_default_arg_name() {
    [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]
}

_internal_run_cmd_by_name() {
    local cmd_name="$1"
    local need_wait="$2"
    shift 2
    local -a cmd_args=("$@")

    echo "Running cmd_${cmd_name}..." >&2
    if [[ "$need_wait" == 'yes' ]]; then
        local ret
        ret=$(select_yes_or_no)
        if [[ "$ret" != 'yes' ]]; then
            echo "Execution cancelled by user." >&2
            return 1
        fi
    fi

    if _internal_has_function "cmd_${cmd_name}"; then
        if ((${#cmd_args[@]} > 0)); then
            "cmd_${cmd_name}" "${cmd_args[@]}"
        else
            "cmd_${cmd_name}"
        fi
        return $?
    fi

    echo "Error: Command function 'cmd_${cmd_name}' not found!" >&2
    return 1
}

_internal_format_help() {
    local cmd_data="$1"
    local handler_data="$2"
    local max_len=0
    local name alias comment display_name line
    local help_line=""
    local cmd_lines=""
    local handler_lines=""
    local path_lines=""
    local has_handlers=0
    local has_path_routes=0
    local i prefix func

    while IFS="$RUN_SH_FIELD_SEP" read -r name alias _
    do
        [[ -z "$name" ]] && continue
        display_name="$name"
        [[ -n "$alias" ]] && display_name="$name ($alias)"
        (( ${#display_name} > max_len )) && max_len=${#display_name}
    done <<< "${cmd_data}"$'\n'"${handler_data}"

    for prefix in "${RUN_PATH_ROUTE_PREFIXES[@]}"; do
        display_name="${prefix}…"
        (( ${#display_name} > max_len )) && max_len=${#display_name}
    done

    while IFS="$RUN_SH_FIELD_SEP" read -r name alias comment
    do
        [[ -z "$name" ]] && continue
        display_name="$name"
        [[ -n "$alias" ]] && display_name="$name ($alias)"
        printf -v line "  %-*s - %s" "$max_len" "$display_name" "$comment"
        if [[ "$name" == "help" ]]; then
            help_line="$line"
        else
            cmd_lines+="$line"$'\n'
        fi
    done <<< "$cmd_data"

    while IFS="$RUN_SH_FIELD_SEP" read -r name alias comment
    do
        [[ -z "$name" ]] && continue
        has_handlers=1
        display_name="$name"
        [[ -n "$alias" ]] && display_name="$name ($alias)"
        printf -v line "  %-*s - %s" "$max_len" "$display_name" "$comment"
        handler_lines+="$line"$'\n'
    done <<< "$handler_data"

    for ((i = 0; i < ${#RUN_PATH_ROUTE_PREFIXES[@]}; i++)); do
        has_path_routes=1
        prefix="${RUN_PATH_ROUTE_PREFIXES[i]}"
        func="${RUN_PATH_ROUTE_FUNCS[i]}"
        display_name="${prefix}…"
        comment="Path route → ${func} (e.g. ./${cur_filename} ${prefix}cc …)"
        printf -v line "  %-*s - %s" "$max_len" "$display_name" "$comment"
        path_lines+="$line"$'\n'
    done

    printf 'Commands:\n'
    [[ -n "$help_line" ]] && printf '%s\n' "$help_line"
    printf '%s' "$cmd_lines"
    if ((has_handlers)); then
        printf '\nPrefix handlers:\n'
        printf '%s' "$handler_lines"
    fi
    if ((has_path_routes)); then
        printf '\nPath routes:\n'
        printf '%s' "$path_lines"
    fi

    # Fixed usage notes (launcher features not discoverable from cmd_*/handlers).
    printf '\nUsage notes:\n'
    printf '  Commands:  ./%s --list --tsv             # name, alias, description\n' "$cur_filename"
    printf '  Defaults:  ./%s --target prod show_target\n' "$cur_filename"
    printf '             ./%s --flag=value <cmd> …\n' "$cur_filename"
    printf '             ./%s --no-flag <cmd>          # sets flag=false\n' "$cur_filename"
    printf '             ./%s --flag=true <cmd>        # sets flag=true\n' "$cur_filename"
    printf '  End flags: ./%s -- <cmd> …               # stop launcher parsing\n' "$cur_filename"
    printf '  Pause:     ./%s -p <cmd> …  or  pause     # confirm cmd_* only\n' "$cur_filename"
    printf '  Symlink:   ln -s %s doc && ./doc         # same as ./%s doc\n' "$cur_filename" "$cur_filename"
    printf '             ln -s %s myrun && ./myrun hello\n' "$cur_filename"
    printf '             # link name not a cmd/alias/handler → plain script alias\n'
}

_internal_show_output() {
    local output="$1"
    local line_count
    local terminal_lines

    if [[ -z "$output" ]]; then
        line_count=0
    else
        line_count=$(grep -c '' <<< "$output")
    fi

    if terminal_lines=$(stty size 2>/dev/null); then
        terminal_lines="${terminal_lines%% *}"
    else
        terminal_lines=24
    fi

    if [[ -t 1 ]] && (( line_count > terminal_lines )); then
        printf '%s\n' "$output" | less -r
    else
        printf '%s\n' "$output"
    fi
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

_internal_run_path_route() {
    local path="$1"
    shift
    local func

    func=$(_internal_find_path_route_func "$path") || return 2
    if ! _internal_has_function "$func"; then
        echo "Error: Path route function '$func' not found for '$path'." >&2
        return 1
    fi

    "$func" "$path" "$@"
}

run_main() {
    # Dispatch flow:
    # 0. path route (leading --flags parsed as defaults; path token and
    #    everything after it forwarded verbatim to route function)
    # 1. exact command / alias
    # 2. exact handler prefix
    # 3. optional interactive shortcut resolver
    if [[ $# == 2 && $1 == --list && $2 == --tsv ]]; then
        _internal_load_scan_data || return $?
        local item description
        for item in "${CMD_NAMES[@]}"; do
            description=${CMD_COMMENT_BY_NAME[$item]}
            printf '%s\t%s\t%s\n' "$item" "${CMD_ALIAS_BY_NAME[$item]}" "${description//$'\t'/ }"
        done
        return 0
    fi

    # If no arguments, show help
    if (($# == 0)); then
        cmd_help
        return
    fi

    # Preserve argument boundaries; avoid globbing and word-splitting
    local -a cmd_param=("$@")
    local need_wait='no'

    _internal_load_scan_data || return $?

    # Path routes: parse leading --flags as launcher defaults, then once we hit
    # the path token (contains '/'), forward it and everything after it verbatim
    # to the route function. Flags after the path token belong to the external
    # tool and are NOT consumed by the launcher.
    local -a _pre_route_default_names=()
    local -a _pre_route_default_values=()
    local _pr_arg _pr_raw _pr_name _pr_value
    local -a _remaining_for_route=("${cmd_param[@]}")
    while ((${#_remaining_for_route[@]} > 0)); do
        _pr_arg="${_remaining_for_route[0]}"

        # Ignore launcher pause tokens only before the route.
        if [[ "$_pr_arg" == -p || "$_pr_arg" == pause ]]; then
            _remaining_for_route=("${_remaining_for_route[@]:1}")
            continue
        fi

        # Non-flag token: check for path route
        if [[ "$_pr_arg" != --* ]]; then
            if _internal_find_path_route_func "$_pr_arg" >/dev/null 2>&1; then
                # Apply collected defaults
                local _pr_i
                for ((_pr_i = 0; _pr_i < ${#_pre_route_default_names[@]}; _pr_i++)); do
                    printf -v "${_pre_route_default_names[_pr_i]}" '%s' "${_pre_route_default_values[_pr_i]}"
                done
                _internal_init_default_params
                _internal_run_path_route "$_pr_arg" "${_remaining_for_route[@]:1}"
                return $?
            fi
            break
        fi

        # Consume leading --flags the same way run_main does
        _remaining_for_route=("${_remaining_for_route[@]:1}")
        if [[ "$_pr_arg" == "--" ]]; then
            break
        fi
        if [[ "$_pr_arg" == --no-* && "$_pr_arg" != *=* ]]; then
            _pr_raw="${_pr_arg#--no-}"; _pr_name="${_pr_raw//-/_}"; _pr_value="false"
        elif [[ "$_pr_arg" == --*=* ]]; then
            _pr_raw="${_pr_arg%%=*}"; _pr_raw="${_pr_raw#--}"; _pr_name="${_pr_raw//-/_}"; _pr_value="${_pr_arg#*=}"
        elif [[ "$_pr_arg" == --?* ]]; then
            _pr_raw="${_pr_arg#--}"; _pr_name="${_pr_raw//-/_}"
            if ((${#_remaining_for_route[@]} > 0)) && [[ "${_remaining_for_route[0]}" != --* ]]; then
                _pr_value="${_remaining_for_route[0]}"
                _remaining_for_route=("${_remaining_for_route[@]:1}")
            else
                _pr_value="true"
            fi
        else
            break
        fi
        _pre_route_default_names+=("$_pr_name")
        _pre_route_default_values+=("$_pr_value")
    done

    # Preserve the legacy pause syntax only up to the end of launcher options.
    local param passthrough=no
    local -a filtered_params=()
    for param in "${cmd_param[@]}"; do
        if [[ "$param" == -- ]]; then
            passthrough=yes
        elif [[ "$passthrough" == no && ( "$param" == -p || "$param" == pause ) ]]; then
            need_wait=yes
            continue
        fi
        filtered_params+=("$param")
    done
    cmd_param=("${filtered_params[@]}")

    local -a default_arg_names=()
    local -a default_arg_values=()
    local -a filtered_cmd_params=()
    local arg raw_name default_arg_name default_arg_value default_arg_i handler_prefix
    while ((${#cmd_param[@]} > 0)); do
        arg="${cmd_param[0]}"
        cmd_param=("${cmd_param[@]:1}")

        if [[ "$arg" == "--" ]]; then
            filtered_cmd_params+=("${cmd_param[@]}")
            break
        fi

        if [[ "$arg" != --* ]]; then
            filtered_cmd_params+=("$arg")
            continue
        fi

        if [[ "$arg" == --no-* && "$arg" != *=* ]]; then
            raw_name="${arg#--no-}"
            default_arg_name="${raw_name//-/_}"
            default_arg_value="false"
        elif [[ "$arg" == --*=* ]]; then
            raw_name="${arg%%=*}"
            raw_name="${raw_name#--}"
            default_arg_name="${raw_name//-/_}"
            default_arg_value="${arg#*=}"
        elif [[ "$arg" == --?* ]]; then
            raw_name="${arg#--}"
            default_arg_name="${raw_name//-/_}"
            if ! _internal_is_valid_default_arg_name "$default_arg_name"; then
                echo "Error: invalid default arg name: --${raw_name}" >&2
                return 1
            fi
            if ((${#cmd_param[@]} > 0)) && [[ "${cmd_param[0]}" != --* ]]; then
                default_arg_value="${cmd_param[0]}"
                cmd_param=("${cmd_param[@]:1}")
            else
                default_arg_value="true"
            fi
        else
            echo "Error: invalid default arg name: ${arg}" >&2
            return 1
        fi

        if ! _internal_is_valid_default_arg_name "$default_arg_name"; then
            echo "Error: invalid default arg name: --${raw_name}" >&2
            return 1
        fi
        if [[ "$default_arg_name" == cmd_* ]]; then
            echo "Error: default arg name is reserved: --${raw_name}" >&2
            return 1
        fi
        for handler_prefix in "${HANDLER_PREFIXES[@]}"; do
            if [[ "$default_arg_name" == "$handler_prefix" || "$default_arg_name" == "${handler_prefix}_"* ]]; then
                echo "Error: default arg name uses handler prefix '${handler_prefix}': --${raw_name}" >&2
                return 1
            fi
        done

        echo "set: ${default_arg_name} = ${default_arg_value}" >&2
        default_arg_names+=("$default_arg_name")
        default_arg_values+=("$default_arg_value")
    done
    cmd_param=("${filtered_cmd_params[@]}")

    for ((default_arg_i = 0; default_arg_i < ${#default_arg_names[@]}; default_arg_i++)); do
        default_arg_name="${default_arg_names[default_arg_i]}"
        default_arg_value="${default_arg_values[default_arg_i]}"
        printf -v "$default_arg_name" '%s' "$default_arg_value"
    done

    _internal_init_default_params

    if ((${#cmd_param[@]} == 0)); then
        cmd_help
        return
    fi

    local cmd_name="${cmd_param[0]}"
    # Remove cmd_ prefix if present
    if [[ "$cmd_name" == cmd_* ]]; then
        cmd_name="${cmd_name#cmd_}"
    fi
    # Default to help if empty
    if [[ -z "$cmd_name" ]]; then
        cmd_name="help"
    fi
    # Initialize as empty array to keep it defined under set -u
    local -a cmd_args=()
    # Fill only if there are extra arguments
    if ((${#cmd_param[@]} > 1)); then
        cmd_args=("${cmd_param[@]:1}")
    fi
    set -- "$cmd_name" "${cmd_args[@]}"

    # 1. Exact match for cmd_*
    local _cmd
    _cmd=$(find_exact_cmd "$cmd_name")
    local exit_code=$?
    if [[ $exit_code -eq 0 && -n "$_cmd" ]]; then
        _internal_run_cmd_by_name "$_cmd" "$need_wait" "${cmd_args[@]}"
        return $?
    elif [[ $exit_code -eq 1 ]]; then # Multiple matches
        echo "Found multiple exact commands: $_cmd" >&2
        return 1
    fi

    # 2. Exact match for handler
    local prefix handler_func

    # Check if a handler function for this prefix exists
    if prefix=$(_internal_find_handler_prefix "$cmd_name"); then
        handler_func="run_${prefix}_handler"
    fi
    if [[ -n "${prefix:-}" ]] && _internal_has_function "$handler_func"; then
        _run_handler_func "$prefix" "$@"
        return $?
    fi

    # shortcut-v1 reads the loaded index. 0 prints one canonical name,
    # 1 reports ambiguity on stderr, 2 means no match. Ignore inherited
    # functions unless the wrapper explicitly opted in.
    if [[ ${_RUN_SH_SHORTCUT_V1:-} == 1 ]] && declare -F _run_sh_resolve_shortcut >/dev/null; then
        _cmd=$(_run_sh_resolve_shortcut "$cmd_name") || {
            exit_code=$?
            (( exit_code == 2 )) || return "$exit_code"
            _cmd=""
        }
        if [[ -n "$_cmd" ]]; then
            _internal_run_cmd_by_name "$_cmd" "$need_wait" "${cmd_args[@]}"
            return $?
        fi
    fi

    # If neither cmd_ function nor handler was found
    echo "Error: Command or handler '${cmd_name}' not found." >&2
    return 1
}

# Script entrypoint body. Invoked once at EOF so all cmd_* / handlers are defined.
# Symlink dispatch: if invoked via a symlink whose name differs from the real
# file name (e.g. `grok` → `run.sh`), prepend the symlink name as the command
# so `grok arg` behaves as `./run.sh grok arg`. If the symlink name matches no
# command, alias, or handler prefix, treat it as a direct alias for the script
# itself (`run_sh` → `run.sh` behaves like `./run.sh`).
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

cmd_help() { # Show commands, handlers, path routes, and usage notes.
    local output
    _internal_load_scan_data || return $?
    output=$(_internal_format_help "$CMD_DATA" "$HANDLER_DATA")
    _internal_show_output "$output"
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

    awk '
        BEGIN { drop_user_commands = 0 }
        /^# --- User-defined Commands ---$/ {
            print
            print "# Example:"
            print "# cmd_hello() { # Say hello.              # help only (default)"
            print "#     echo \"hello $@\""
            print "# }"
            print "# cmd_update() { # up -> Update stuff.    # optional short alias"
            print "#     ..."
            print "# }"
            print "# Do NOT write: cmd_env() { # env -> ...  # alias must != command name"
            drop_user_commands = 1
            next
        }
        /^# --- Script Entrypoint ---$/ {
            if (drop_user_commands) {
                print ""
                print "# --- AI insert: new cmd_* functions below this line ---"
                print ""
            }
            drop_user_commands = 0
            print
            next
        }
        !drop_user_commands { print }
    ' "$cur_path" > "$target"

    chmod +x "$target"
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
