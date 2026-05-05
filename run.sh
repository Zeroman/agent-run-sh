#!/usr/bin/env bash

# Purpose:
# - This script is a lightweight command launcher for quickly adding personal
#   shell commands without maintaining a separate CLI framework.
# - Add a new function named `cmd_<name>()`, then run it with `./run.sh <name>`.
# - Run `./run.sh help` to see discovered commands and aliases.
# - Run `./run.sh gen` to generate a blank `run.sh` template in the current
#   directory.
#
# How commands are defined:
# - `cmd_<name>()` defines a normal command, for example `cmd_test_1()` becomes
#   `./run.sh test_1`.
# - `run_<prefix>_handler()` defines a prefix handler, for example
#   `run_test_handler()` handles `./run.sh test_xxx`.
# - Nearby comments become help text.
# - `alias -> comment` comments provide both alias and help text.
#
# Supported comment layouts:
# - same line: `cmd_test_1() { # a1 -> test 1`
# - next line: `cmd_test_2()  # a2 -> test 2`
# - previous line:
#   `# z3 -> test 3`
#   `cmd_test_3()`
#
# How input is matched and executed:
# 1. exact command name or alias
# 2. exact handler prefix like `test_*`
# 3. fuzzy command match
#
# Fuzzy match rules:
# - segment prefix: `aa` matches `pref_aa_bb`
# - first-segment prefix: `pre` matches `pref_aa_bb`
# - first-segment initial + later initials: `pa` matches `pref_aa_bb`
# - non-matches by design: `ab`, `ra`, `rb`

cur_dir=$PWD
# Use a more robust way to get the script's directory
cur_path=$(readlink -f "$0")
cur_workdir=$(dirname "$cur_path")
cur_filename=$(basename "$cur_path")

# --- Cached Index Data ---
# These globals are populated once per process. They cache the scanned command
# metadata so the dispatcher does not reparse the script multiple times.
SCAN_DATA=""
CMD_DATA=""
HANDLER_DATA=""
declare -a CMD_NAMES=()
declare -a HANDLER_NAMES=()
declare -A CMD_LOOKUP=()
declare -A CMD_ALIAS_BY_NAME=()
declare -A CMD_COMMENT_BY_NAME=()
declare -A HANDLER_EXISTS=()
declare -A HANDLER_COMMENT_BY_NAME=()

# --- Utility Functions ---
trim() {
    local var="$*"
    var="${var#${var%%[![:space:]]*}}" # remove leading whitespace
    var="${var%${var##*[![:space:]]}}" # remove trailing whitespace
    echo -n "$var"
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

_internal_fuzzy_highlight() {
    local term="$1"
    # Use awk to highlight the characters of the search term within the input lines.
    awk -v term="$term" '
        BEGIN {
            highlight_start = "\033[1;31m"; # Bold Red
            highlight_end = "\033[0m";      # Reset
            split(term, chars, "");
        }
        {
            line = $0;
            last_pos = 1;
            new_line = "";
            
            for (i = 1; i <= length(chars); i++) {
                char = chars[i];
                # Use index() for simple, non-regex character search
                pos = index(substr(line, last_pos), char);
                
                if (pos > 0) {
                    actual_pos = last_pos + pos - 1;
                    new_line = new_line substr(line, last_pos, actual_pos - last_pos);
                    new_line = new_line highlight_start substr(line, actual_pos, 1) highlight_end;
                    last_pos = actual_pos + 1;
                } else {
                    # This case should not be hit if the input line is a true fuzzy match,
                    # but as a fallback, print the rest of the line un-highlighted.
                    new_line = new_line substr(line, last_pos);
                    last_pos = length(line) + 1;
                    break;
                }
            }
            
            # Append any remaining part of the line
            if (last_pos <= length(line)) {
                new_line = new_line substr(line, last_pos);
            }
            
            print new_line;
        }
    '
}

# --- Source Scan ---
_internal_scan_script_index() {
    # Single source scan for both commands and handlers.
    # Output format:
    #   cmd@name@alias@comment
    #   handler@prefix_*@@comment
    awk '
        BEGIN { OFS="@" ; ORS="\n" }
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
                    sub(/_handler.*/, "_*", name)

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

_internal_extract_scan_data() {
    local type="$1"
    local scan_data="$2"

    awk -F@ -v type="$type" '
        $1 == type {
            print $2 "@" $3 "@" $4
        }
    ' <<< "$scan_data"
}

_internal_load_scan_data() {
    local name alias comment prefix

    if [[ -n "$SCAN_DATA" ]]; then
        return
    fi

    SCAN_DATA=$(_internal_scan_script_index)
    CMD_DATA=$(_internal_extract_scan_data "cmd" "$SCAN_DATA")
    HANDLER_DATA=$(_internal_extract_scan_data "handler" "$SCAN_DATA")

    while IFS='@' read -r name alias comment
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

    while IFS='@' read -r name _ comment
    do
        [[ -z "$name" ]] && continue
        HANDLER_NAMES+=("$name")
        HANDLER_COMMENT_BY_NAME["$name"]="$comment"
        prefix="${name%\*}"
        prefix="${prefix%_}"
        [[ -n "$prefix" ]] && HANDLER_EXISTS["$prefix"]=1
    done <<< "$HANDLER_DATA"
}

_internal_scan_script_commands() {
    _internal_load_scan_data
    printf '%s\n' "$CMD_DATA"
}

_internal_scan_script_handlers() {
    _internal_load_scan_data
    printf '%s\n' "$HANDLER_DATA"
}

# --- Matching Rules ---
_internal_is_subsequence() {
    local pattern="$1"
    local target="$2"
    local i=0
    local j=0

    for ((i = 0; i < ${#pattern}; i++)); do
        local ch="${pattern:i:1}"
        while ((j < ${#target})) && [[ "${target:j:1}" != "$ch" ]]; do
            ((j++))
        done
        if ((j >= ${#target})); then
            return 1
        fi
        ((j++))
    done
    return 0
}

_internal_fuzzy_match() {
    local pattern="$1"
    local item="$2"
    local first_segment suffix_initials
    local rest_pattern
    local i
    local -a segments

    [[ -z "$pattern" || -z "$item" ]] && return 1

    IFS='_' read -r -a segments <<< "$item"
    first_segment="${segments[0]}"
    [[ -z "$first_segment" ]] && return 1

    # Rule 1: any `_` segment can be matched by continuous prefix.
    for ((i = 0; i < ${#segments[@]}; i++)); do
        if [[ -n "${segments[i]}" && "${segments[i]}" == "$pattern"* ]]; then
            return 0
        fi
    done

    # Rule 2: anchored initials match.
    # The pattern must start from the first segment's initial, then continue as
    # an ordered subsequence of later segment initials.
    if [[ "${pattern:0:1}" != "${first_segment:0:1}" ]]; then
        return 1
    fi

    rest_pattern="${pattern:1}"
    [[ -z "$rest_pattern" ]] && return 0

    suffix_initials=""
    for ((i = 1; i < ${#segments[@]}; i++)); do
        if [[ -n "${segments[i]}" ]]; then
            suffix_initials+="${segments[i]:0:1}"
        fi
    done

    [[ -z "$suffix_initials" ]] && return 1
    _internal_is_subsequence "$rest_pattern" "$suffix_initials"
}

find_exact_cmd() {
    local cmd="$1"
    local resolved

    _internal_load_scan_data
    resolved="${CMD_LOOKUP[$cmd]:-}"
    if [[ -n "$resolved" ]]; then
        echo "$resolved"
        return 0
    fi

    return 2 # No command found
}


find_fuzzy_cmd() {
    local cmd="$1"
    local name alias
    local -a fuzzy_matches=()

    _internal_load_scan_data
    for name in "${CMD_NAMES[@]}"; do
        alias="${CMD_ALIAS_BY_NAME[$name]}"
        # Check fuzzy rule on name/alias:
        # 1) continuous in command text
        # 2) ordered subsequence in '_' segment initials
        if _internal_fuzzy_match "$cmd" "$name" || _internal_fuzzy_match "$cmd" "$alias"; then
            fuzzy_matches+=("$name")
        fi
    done

    if [[ ${#fuzzy_matches[@]} -eq 1 ]]; then
        echo "${fuzzy_matches[0]}"
        return 0
    elif [[ ${#fuzzy_matches[@]} -gt 1 ]]; then
        # Found multiple potential commands
        echo ${fuzzy_matches[@]}
        return 1 # Multiple matches
    fi

    return 2 # No command found
}

_internal_has_function() {
    [[ "$(type -t "$1" 2>/dev/null)" == "function" ]]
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
    local all_data="${handler_data}"$'\n'"${cmd_data}"
    local max_len=0
    local name alias comment display_name
    local help_line=""
    local other_lines=""

    while IFS='@' read -r name alias _
    do
        [[ -z "$name" ]] && continue
        display_name="$name"
        [[ -n "$alias" ]] && display_name="$name ($alias)"
        (( ${#display_name} > max_len )) && max_len=${#display_name}
    done <<< "$all_data"

    while IFS='@' read -r name alias comment
    do
        [[ -z "$name" ]] && continue
        display_name="$name"
        [[ -n "$alias" ]] && display_name="$name ($alias)"
        printf -v line "  %-*s - %s" "$max_len" "$display_name" "$comment"
        if [[ "$name" == "help" ]]; then
            help_line="$line"
        else
            other_lines+="$line"$'\n'
        fi
    done <<< "$all_data"

    [[ -n "$help_line" ]] && printf '%s\n' "$help_line"
    printf '%s' "$other_lines"
}

_internal_show_output() {
    local output="$1"
    local line_count=0
    local terminal_lines

    while IFS= read -r _
    do
        ((line_count++))
    done <<< "$output"

    if terminal_lines=$(stty size 2>/dev/null); then
        terminal_lines="${terminal_lines%% *}"
    else
        terminal_lines=24
    fi

    if (( line_count > terminal_lines )); then
        printf '%s\n' "$output" | less -r
    else
        printf '%s\n' "$output"
    fi
}

_internal_show_fuzzy_matches() {
    local matches="$1"
    local cmd_name="$2"
    local name display_name
    local -A selected=()

    for name in $matches; do
        selected["$name"]=1
    done

    for name in "${CMD_NAMES[@]}"; do
        [[ -z "${selected[$name]:-}" ]] && continue
        display_name="$name"
        if [[ -n "${CMD_ALIAS_BY_NAME[$name]}" ]]; then
            display_name="$name (${CMD_ALIAS_BY_NAME[$name]})"
        fi
        printf "  %s - %s\n" "$display_name" "${CMD_COMMENT_BY_NAME[$name]}"
    done | _internal_fuzzy_highlight "$cmd_name"
}

_run_handler_func() {
    local cmd_name="$1"
    shift
    local cmd_arg1="$1"
    local func="run_${cmd_name}_handler"

    echo "run $cmd_name handler:"
    if [[ "$cmd_name" == "$cmd_arg1" ]]; then
        "$func" "${@:2}"
    else
        local cmd_body="${cmd_arg1#${cmd_name}_}"
        "$func" "$cmd_body" "${@:2}"
    fi
}

run_main() {
    # Dispatch flow:
    # 1. exact command / alias
    # 2. exact handler prefix
    # 3. fuzzy command match
    # 4. raw handler fallback
    # If no arguments, show help
    if (($# == 0)); then
        cmd_help
        return
    fi

    # Preserve argument boundaries; avoid globbing and word-splitting
    local -a cmd_param=("$@")
    local need_wait='no'

    # More robustly check for and remove -p/pause flags
    local -a filtered_params=()
    for param in "${cmd_param[@]}"; do
        if [[ "$param" == "-p" || "$param" == "pause" ]]; then
            need_wait='yes'
        else
            filtered_params+=("$param")
        fi
    done
    cmd_param=("${filtered_params[@]}")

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

    _internal_load_scan_data

    # 1. Exact match for cmd_*
    local _cmd
    _cmd=$(find_exact_cmd "$cmd_name" "$CMD_DATA")
    local exit_code=$?
    if [[ $exit_code -eq 0 && -n "$_cmd" ]]; then
        _internal_run_cmd_by_name "$_cmd" "$need_wait" "${cmd_args[@]}"
        return $?
    elif [[ $exit_code -eq 1 ]]; then # Multiple matches
        echo "Found multiple exact commands: $_cmd" >&2
        return 1
    fi

    # 2. Exact match for handler
    local prefix="${cmd_name%%_*}"
    local handler_func="run_${prefix}_handler"

    # Check if a handler function for this prefix exists
    if [[ -n "${HANDLER_EXISTS[$prefix]:-}" ]] && _internal_has_function "$handler_func"; then
        _run_handler_func "$prefix" "$@"
        return $?
    fi

    # 3. Fuzzy match for cmd_*
    _cmd=$(find_fuzzy_cmd "$cmd_name" "$CMD_DATA")
    exit_code=$?
    if [[ $exit_code -eq 0 && -n "$_cmd" ]]; then
        _internal_run_cmd_by_name "$_cmd" "$need_wait" "${cmd_args[@]}"
        return $?
    elif [[ $exit_code -eq 1 ]]; then # Multiple matches
        echo "Found multiple potential commands:" >&2
        _internal_show_fuzzy_matches "$_cmd" "$cmd_name"
        return 1
    elif [[ $exit_code -ne 2 ]]; then # Not "no match", so it's a fatal error.
        return $exit_code
    fi

    # --- Handler Dispatch Logic (fallback when no cmd_ function found) ---
    if [[ $# -gt 0 ]]; then
        local arg1="$1"
        local raw_prefix="${arg1%%_*}"
        local raw_handler_func="run_${raw_prefix}_handler"

        if [[ -n "${HANDLER_EXISTS[$raw_prefix]:-}" ]] && _internal_has_function "$raw_handler_func"; then
            _run_handler_func "$raw_prefix" "$@"
            return $?
        fi
    fi
    # --- End of Handler Dispatch Logic ---

    # If neither cmd_ function nor handler was found
    echo "Error: Command or handler '${cmd_name}' not found." >&2
    return 1
}

cmd_help() { # Show all available commands and handler prefixes.
    local output
    _internal_load_scan_data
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

# --- Prefix Handlers ---
# A handler receives commands that share one prefix:
# - `run_test_handler` handles `test_*`
# - `./run.sh test_demo` calls `run_test_handler demo`
# - `./run.sh test` calls `run_test_handler` with the remaining args
run_cmd_handler() { # Handles commands starting with the 'cmd_' prefix.
    echo $@
}

run_test_handler() { # Handles commands starting with the 'test_' prefix.
    echo $@
}

_run_fix_handler() { # Handles commands starting with the 'fix_' prefix.
    echo $@
}

run_dc_handler() { # Handles commands starting with the 'dc_' prefix.
    docker $@
}

# --- User-defined Commands ---
# Add new commands as `cmd_<name>()`.
# Put a nearby comment in one of the supported formats if you want `help` to
# show alias/comment metadata.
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
            drop_user_commands = 1
            next
        }
        /^# --- Script Entrypoint ---$/ {
            if (drop_user_commands) {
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

cmd_test_1() { # a1 -> test 1
    echo "cmd_test_1"
}

cmd_test_2()  # a2 -> test 2
{
    echo "cmd_test_2"
}

# z3 -> test 3
cmd_test_3()
{
    echo 'cmd_test_3'
}

cmd_test_4()
# r4 -> test 3
{
    echo 'cmd_test_4'
}

cmd_test_5()
{
    echo 'cmd_test_5'
}

cmd_pref_aa_bb() {
    echo ''
}
cmd_pref_aa_cc() {
    echo ''
}

cmd_doc()
{
    echo 'doc'
}

# --- Script Entrypoint ---
run_main "$@"
