# Source from Bash or zsh. Keep project code out of the interactive shell.
if [ -n "${ZSH_VERSION:-}" ]; then
    _run_sh_shell_dir=${${(%):-%x}:A:h}
else
    _run_sh_shell_dir=$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd -P)
fi

# Only accept the marker in the first five lines of the comment header.
_run_sh_has_shortcuts() {
    local line i
    for i in 1 2 3 4 5; do
        IFS= read -r line || break
        case "$line" in
            '# run-sh: shortcut-v1') return 0 ;;
            '#'*|'') ;;
            *) break ;;
        esac
    done
    return 1
}

# Leave existing user aliases and functions alone. In zsh, builtin r still
# invokes history replay.
if alias r >/dev/null 2>&1 || typeset -f r >/dev/null 2>&1; then
    if [[ -z ${_agent_run_sh_loaded:-} ]]; then
        echo 'agent-run-sh: r is already defined. Rename it before loading shell/r.sh.' >&2
    fi
    return 0
fi
_agent_run_sh_loaded=1

function r() {
    if [[ ${1:-} == -p || ${1:-} == pause ]]; then
        shift
        (( $# )) || { echo 'Usage: r -p <command> [args...]' >&2; return 2; }
        local answer=''
        printf 'Run %s? [y/N] ' "$1" >&2
        read -r answer || return 1
        case $answer in
            y|Y|[yY][eE][sS]) ;;
            *) echo 'Cancelled.' >&2; return 1 ;;
        esac
    fi
    case ${1:-} in
        inspect)
            shift
            command bash "$_run_sh_shell_dir/inspect.sh" "$@"
            return $?
            ;;
        gen|update)
            if (( $# != 1 )); then
                echo "Usage: r $1 (use ./run.sh $1 for a project command)" >&2
                return 2
            fi
            command bash "$_run_sh_shell_dir/manage.sh" "$1"
            return $?
            ;;
    esac
    if [[ ! -e ./run.sh ]]; then
        echo 'No ./run.sh here. Use r gen to create one or r update to refresh an existing one.' >&2
        return 1
    fi
    if [ ! -x ./run.sh ] || ! _run_sh_has_shortcuts < ./run.sh; then
        ./run.sh "$@"
        return $?
    fi
    command bash -c '
        source "$1" || exit 1
        shift
        # Only interactive help gets a pager. Keep pipelines and TSV untouched.
        if [[ -t 1 && ( $# == 0 || ( $# == 1 && $1 == help ) ) ]] && command -v less >/dev/null; then
            ./run.sh "$@" | less -FRX
            exit "${PIPESTATUS[0]}"
        fi
        _RUN_SH_SHORTCUT_V1=1
        source ./run.sh
    ' ./run.sh "$_run_sh_shell_dir/fuzzy.sh" "$@"
}
