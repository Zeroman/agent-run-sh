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

run_shortcut() {
    if [ ! -x ./run.sh ] || ! _run_sh_has_shortcuts < ./run.sh; then
        ./run.sh "$@"
        return $?
    fi
    command bash -c '
        source "$1" || exit 1
        shift
        _RUN_SH_SHORTCUT_V1=1
        source ./run.sh
    ' ./run.sh "$_run_sh_shell_dir/fuzzy.sh" "$@"
}

# In zsh this shadows the history replay builtin (still available as builtin r).
if ! alias r >/dev/null 2>&1 && ! typeset -f r >/dev/null 2>&1; then
    function r() { run_shortcut "$@"; }
fi

# Keep existing system installations and user-defined commands intact.
if ! command -v run_sh >/dev/null 2>&1; then
    function run_sh() { "$_run_sh_shell_dir/../run.sh" "$@"; }
fi
