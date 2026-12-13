#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" ZDOTDIR="$tmp/zsh config"
repo="$tmp/tools & scripts"
mkdir -p "$HOME" "$ZDOTDIR" "$repo" "$tmp/project"
cp -R "$root"/{shell,install.sh,run.sh} "$repo/"
install="$repo/install.sh"
cd "$tmp/project"

export SHELL=/bin/bash
printf "alias r='trash'\nrun_sh() { echo existing; }\n" > "$tmp/original"
cp "$tmp/original" "$tmp/profile"
ln -s "$tmp/profile" "$HOME/.bashrc"
"$install"
cp "$tmp/profile" "$tmp/once"
"$install"
cmp "$tmp/once" "$tmp/profile"
bash --norc -c 'source "$HOME/.bashrc"; alias r | grep -q trash && [[ $(run_sh) == existing ]] && ! typeset -f r >/dev/null'
"$install" --uninstall
"$install" --uninstall
[[ -L $HOME/.bashrc ]]
cmp "$tmp/original" "$tmp/profile"

# A clean user needs no pre-existing run_sh executable.
: > "$tmp/profile"
"$install" --shell bash
PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" bash --norc -c '
    source "$HOME/.bashrc"
    set -e
    if typeset -f run_sh || typeset -f run_shortcut; then exit 1; fi
    r gen
    r update
    r hel > help.txt
'
grep -q 'Commands:' help.txt
"$install" --uninstall
[[ ! -s $tmp/profile ]]

"$install" --shell zsh
if command -v zsh >/dev/null; then
    zsh -fc 'source "$ZDOTDIR/.zshrc"; r update >/dev/null && r hel' > help.txt
    grep -q 'Commands:' help.txt
fi
printf '# keep me\n' >> "$ZDOTDIR/.zshrc"
"$install" --shell zsh --uninstall
[[ $(cat "$ZDOTDIR/.zshrc") == '# keep me' ]]
printf '# agent-run-sh interactive shortcuts\n# custom\n' > "$tmp/profile"
if "$install" --uninstall; then exit 1; fi
grep -qx '# custom' "$tmp/profile"
if "$install" --shell fish; then exit 1; fi
echo 'Installer checks passed.'
