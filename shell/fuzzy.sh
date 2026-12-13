# Shared Bash matcher for the interactive wrapper.
# Fuzzy match rules:
# - command names are split on `_`
# - `_` in the input pattern is ignored
# - the pattern may be split into non-empty pieces
# - each piece must match the continuous prefix of a later command segment
# - matching can start at any segment, and can skip segments
# - segment internals are not matched as subsequences
#
_internal_fuzzy_highlight_path() {
    local item="$1"
    local path="$2"
    local highlight_start=$'\033[1;31m'
    local highlight_end=$'\033[0m'
    local entry index len i segment
    local -a segments
    local -A highlight_lens=()

    IFS='_' read -r -a segments <<< "$item"

    local IFS=' '
    for entry in $path; do
        index="${entry%%:*}"
        len="${entry#*:}"
        highlight_lens["$index"]="$len"
    done

    for ((i = 0; i < ${#segments[@]}; i++)); do
        segment="${segments[i]}"
        len="${highlight_lens[$i]:-0}"

        if ((i > 0)); then
            printf '_'
        fi

        if ((len > 0)); then
            printf '%s%s%s%s' \
                "$highlight_start" \
                "${segment:0:len}" \
                "$highlight_end" \
                "${segment:len}"
        else
            printf '%s' "$segment"
        fi
    done
}

_internal_fuzzy_match_path_from() {
    local remaining="$1"
    local start_index="$2"
    local path="$3"
    local i seg max_len len pattern_piece segment_piece next_path

    if [[ -z "$remaining" ]]; then
        echo "${path# }"
        return 0
    fi

    for ((i = start_index; i < ${#_internal_fuzzy_segments[@]}; i++)); do
        seg="${_internal_fuzzy_segments[i]}"
        [[ -z "$seg" ]] && continue

        max_len=${#seg}
        if (( ${#remaining} < max_len )); then
            max_len=${#remaining}
        fi

        for ((len = 1; len <= max_len; len++)); do
            pattern_piece="${remaining:0:len}"
            segment_piece="${seg:0:len}"
            [[ "$pattern_piece" != "$segment_piece" ]] && continue

            next_path="${path} ${i}:${len}"
            if _internal_fuzzy_match_path_from "${remaining:len}" "$((i + 1))" "$next_path"; then
                return 0
            fi
        done
    done

    return 1
}

_internal_fuzzy_match_path() {
    local pattern="$1"
    local item="$2"
    local normalized_pattern
    local -a _internal_fuzzy_segments

    [[ -z "$pattern" || -z "$item" ]] && return 1

    normalized_pattern="${pattern//_/}"
    [[ -z "$normalized_pattern" ]] && return 1

    IFS='_' read -r -a _internal_fuzzy_segments <<< "$item"
    _internal_fuzzy_match_path_from "$normalized_pattern" 0 ""
}

_internal_fuzzy_match() {
    local pattern="$1"
    local item="$2"

    _internal_fuzzy_match_path "$pattern" "$item" >/dev/null
}

_run_sh_resolve_shortcut() {
    local cmd="$1"
    local name alias
    local -a fuzzy_matches=()

    for name in "${CMD_NAMES[@]}"; do
        alias="${CMD_ALIAS_BY_NAME[$name]}"
        if _internal_fuzzy_match "$cmd" "$name" || _internal_fuzzy_match "$cmd" "$alias"; then
            fuzzy_matches+=("$name")
        fi
    done

    if [[ ${#fuzzy_matches[@]} -eq 1 ]]; then
        echo "${fuzzy_matches[0]}"
        return 0
    elif [[ ${#fuzzy_matches[@]} -gt 1 ]]; then
        # Found multiple potential commands
        echo "Found multiple potential commands:" >&2
        _internal_show_fuzzy_matches "$cmd" "${fuzzy_matches[@]}" >&2
        return 1 # Multiple matches
    fi

    return 2 # No command found
}

_internal_show_fuzzy_matches() {
    local cmd_name="$1"
    shift
    local name alias display_name highlighted_name highlighted_alias name_path alias_path
    for name in "$@"; do
        alias="${CMD_ALIAS_BY_NAME[$name]}"
        highlighted_name="$name"
        highlighted_alias="$alias"

        if [[ -t 2 ]] && name_path=$(_internal_fuzzy_match_path "$cmd_name" "$name"); then
            highlighted_name=$(_internal_fuzzy_highlight_path "$name" "$name_path")
        elif [[ -t 2 && -n "$alias" ]] && alias_path=$(_internal_fuzzy_match_path "$cmd_name" "$alias"); then
            highlighted_alias=$(_internal_fuzzy_highlight_path "$alias" "$alias_path")
        fi

        display_name="$highlighted_name"
        if [[ -n "$alias" ]]; then
            display_name="$display_name ($highlighted_alias)"
        fi
        printf "  %s - %s\n" "$display_name" "${CMD_COMMENT_BY_NAME[$name]}"
    done
}
