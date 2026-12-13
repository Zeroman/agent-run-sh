#!/usr/bin/env bash
# Install the interactive wrapper for the current user, from this checkout.
set -eu

usage() {
    echo 'Usage: ./install.sh [--uninstall] [--shell bash|zsh]'
}

action=install
target=${SHELL:-}
target=${target##*/}
while (($#)); do
    case $1 in
        --uninstall) action=uninstall ;;
        --shell) (($# >= 2)) || { usage >&2; exit 2; }; target=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

case $target in
    bash) rc=$HOME/.bashrc ;;
    zsh) rc=${ZDOTDIR:-$HOME}/.zshrc ;;
    *) usage >&2; exit 2 ;;
esac
root=$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
marker='# agent-run-sh interactive shortcuts'
printf -v wrapper '%q' "$root/shell/r.sh"
line="[[ -r $wrapper ]] && source $wrapper"

if [[ -L $rc && ! -f $rc ]] || [[ -e $rc && ! -f $rc ]]; then
    echo "Expected a regular startup file at $rc" >&2
    exit 1
fi

# Match the exact pair, including installations made by the original manual setup.
state=absent
if [[ -f $rc ]]; then
    state=$(MARKER="$marker" ENTRY="$line" awk '
        pending { if ($0 == ENVIRON["ENTRY"]) matched++; pending=0 }
        $0 == ENVIRON["MARKER"] { seen++; pending=1 }
        END { print !seen ? "absent" : (seen == 1 && matched == 1 ? "installed" : "conflict") }
    ' "$rc")
fi
if [[ $state == conflict ]]; then
    echo "Another checkout or edited installation found in $rc. Left unchanged." >&2
    exit 1
fi

if [[ $action == install ]]; then
    if (( BASH_VERSINFO[0] < 4 )); then
        echo 'Put Bash 4+ on PATH before installing.' >&2
        exit 1
    fi
    if [[ ! -r $root/shell/r.sh || ! -r $root/shell/inspect.sh || ! -r $root/shell/manage.sh || ! -r $root/shell/fuzzy.sh || ! -x $root/run.sh ]]; then
        echo 'Run install.sh from a complete agent-run-sh checkout.' >&2
        exit 1
    fi
    if [[ $state == installed ]]; then
        echo "Already installed in $rc"
        exit 0
    fi
    if [[ -s $rc && -n $(tail -c 1 "$rc") ]]; then printf '\n' >> "$rc"; fi
    printf '%s\n%s\n' "$marker" "$line" >> "$rc"
    echo "Installed in $rc. Open a new $target terminal or run:"
    printf 'source %s\n' "$wrapper"
elif [[ $state == installed ]]; then
    # Write through symlinks and preserve startup file permissions.
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    MARKER="$marker" awk '$0 == ENVIRON["MARKER"] { getline; next } { print }' "$rc" > "$tmp"
    cat "$tmp" > "$rc"
    echo "Removed shortcuts from $rc. Open a new terminal."
else
    echo "No managed installation in $rc"
fi
