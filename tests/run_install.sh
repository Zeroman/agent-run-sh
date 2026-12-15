#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" ZDOTDIR="$tmp/zsh config"
export TMPDIR="$tmp/scratch"
mkdir "$TMPDIR"
unset XDG_DATA_HOME
installed="$HOME/.local/share/agent-run-sh"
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
[[ -d $installed && ! -L $installed ]]
[[ -f $installed/shell/r.sh && -f $installed/run.sh && -f $installed/install.sh ]]
cp "$tmp/profile" "$tmp/once"
"$install"
cmp "$tmp/once" "$tmp/profile"

# The installed copy must keep working without the checkout.
mv "$repo" "$repo.away"
bash --norc -c 'source "$HOME/.bashrc"; alias r | grep -q trash && [[ $(run_sh) == existing ]] && ! typeset -f r >/dev/null'
mv "$repo.away" "$repo"

"$installed/install.sh" --uninstall
[[ -L $HOME/.bashrc ]]
cmp "$tmp/original" "$tmp/profile"
[[ ! -e $installed ]]
"$install" --uninstall

# A clean user needs no pre-existing run_sh executable or checkout.
: > "$tmp/profile"
"$install" --shell bash
mv "$repo" "$repo.away"
PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" bash --norc -c '
    source "$HOME/.bashrc"
    set -e
    if typeset -f run_sh || typeset -f run_shortcut; then exit 1; fi
    r gen
    r update
    r hel > help.txt
'
grep -q 'Commands:' help.txt
mv "$repo.away" "$repo"
"$install" --uninstall
[[ ! -s $tmp/profile ]]
[[ ! -e $installed ]]

"$install" --shell zsh
if command -v zsh >/dev/null; then
    zsh -fc 'source "$ZDOTDIR/.zshrc"; r update >/dev/null && r hel' > help.txt
    grep -q 'Commands:' help.txt
fi
printf '# keep me\n' >> "$ZDOTDIR/.zshrc"
"$install" --shell zsh --uninstall
[[ $(cat "$ZDOTDIR/.zshrc") == '# keep me' ]]
[[ ! -e $installed ]]

# Absolute XDG_DATA_HOME selects another install location, including spaces.
export XDG_DATA_HOME="$tmp/xdg data"
"$install" --shell bash
xdg_installed="$XDG_DATA_HOME/agent-run-sh"
[[ -f $xdg_installed/shell/r.sh && ! -e $installed ]]
bash --norc -c 'source "$HOME/.bashrc"; r update >/dev/null && r hel' > help.txt
grep -q 'Commands:' help.txt
env -u XDG_DATA_HOME "$xdg_installed/install.sh" --shell bash --uninstall
[[ ! -e $xdg_installed && ! -e $XDG_DATA_HOME/.agent-run-sh.install ]]
"$install" --shell bash --link
XDG_DATA_HOME="$tmp/other" "$xdg_installed/install.sh" --shell bash --uninstall
[[ ! -L $xdg_installed && ! -e $XDG_DATA_HOME/.agent-run-sh.install ]]
[[ ! -s $tmp/profile ]]
unset XDG_DATA_HOME

# Startup entries sourcing the old checkout path are upgraded in place.
legacy_root="$tmp/legacy repo"
mkdir -p "$legacy_root"
cp -R "$root"/{shell,install.sh,run.sh} "$legacy_root/"
printf 'before\n' > "$tmp/profile"
printf -v old_wrapper '%q' "$legacy_root/shell/r.sh"
printf '%s\n%s\n' '# agent-run-sh interactive shortcuts' "[[ -r $old_wrapper ]] && source $old_wrapper" >> "$tmp/profile"
"$legacy_root/install.sh" --shell bash
grep -q "$installed/shell/r.sh" "$tmp/profile"
grep -qx 'before' "$tmp/profile"
[[ $(grep -c 'agent-run-sh interactive shortcuts' "$tmp/profile") == 1 ]]
"$legacy_root/install.sh" --shell bash --uninstall
[[ $(cat "$tmp/profile") == 'before' ]]
[[ ! -e $installed ]]

# --link points the install location at this checkout; default switches back to a copy.
: > "$tmp/profile"
"$install" --shell bash --link
[[ -L $installed ]]
[[ $(cd "$installed" && pwd -P) == "$repo" ]]
grep -q "$installed/shell/r.sh" "$tmp/profile"
"$install" --shell bash
[[ -d $installed && ! -L $installed && -f $installed/shell/r.sh ]]
"$install" --shell bash --link
[[ -L $installed ]]
"$installed/install.sh" --uninstall
[[ ! -e $installed && ! -L $installed ]]
[[ -f $repo/shell/r.sh ]]
[[ ! -s $tmp/profile ]]

# Shared installations survive until the last shell is removed.
for mode in copy link; do
    for shell in bash zsh; do
        if [[ $mode == link ]]; then
            "$install" --shell "$shell" --link
        else
            "$install" --shell "$shell"
        fi
    done
    ZDOTDIR="$HOME" "$install" --shell bash --uninstall
    [[ -f $installed/shell/r.sh ]]
    "$installed/install.sh" --shell zsh --uninstall
    [[ ! -e $installed && ! -L $installed ]]
done
[[ -z $(ls -A "$TMPDIR") ]]

# Fail the final registry rename after the profile and payload have changed.
mkdir "$tmp/bin"
cat > "$tmp/bin/mv" <<'EOF'
#!/usr/bin/env bash
case "$1" in */registry|*/.agent-run-sh.install) exit 1 ;; esac
exec "$REAL_MV" "$@"
EOF
chmod +x "$tmp/bin/mv"
export REAL_MV
REAL_MV=$(command -v mv)
registry=$HOME/.local/share/.agent-run-sh.install
"$install"
cp "$registry" "$tmp/registry-before"
cp "$tmp/profile" "$tmp/profile-before"
cp "$ZDOTDIR/.zshrc" "$tmp/zsh-before"
# Simulate a partial write through the .bashrc symlink.
mkdir "$tmp/partial"
cat > "$tmp/partial/cat" <<'EOF'
#!/usr/bin/env bash
case "$1" in */next) printf 'partial'; exit 1 ;; esac
exec "$REAL_CAT" "$@"
EOF
chmod +x "$tmp/partial/cat"
export REAL_CAT
REAL_CAT=$(command -v cat)
if PATH="$tmp/partial:$PATH" "$install" --uninstall; then exit 1; fi
cmp "$tmp/profile" "$tmp/profile-before"
if PATH="$tmp/bin:$PATH" "$install" --shell zsh --link; then exit 1; fi
cmp "$ZDOTDIR/.zshrc" "$tmp/zsh-before"
if PATH="$tmp/bin:$PATH" "$install" --uninstall; then exit 1; fi
cmp "$tmp/profile" "$tmp/profile-before"
cmp "$registry" "$tmp/registry-before"
[[ ! -L $installed && -f $installed/run.sh && -L $HOME/.bashrc ]]
if ZDOTDIR="$tmp/missing" "$install" --shell zsh --link; then exit 1; fi
cmp "$registry" "$tmp/registry-before"
[[ ! -L $installed ]]
# Retry an interrupted uninstall whose startup entry is already gone.
: > "$tmp/profile"
"$install" --uninstall
[[ ! -e $installed && ! -e $registry && -z $(ls -A "$TMPDIR") ]]

# A stale registration does not authorize deleting a replacement directory.
export XDG_DATA_HOME="$tmp/replaced"
"$install"
replacement="$XDG_DATA_HOME/agent-run-sh"
mv "$replacement" "$tmp/saved-copy"
mkdir "$replacement"
cp -R "$repo/shell" "$replacement/"
if "$install"; then exit 1; fi
"$install" --uninstall
[[ -f $replacement/shell/r.sh && ! -s $tmp/profile ]]
unset XDG_DATA_HOME

# Unmanaged directories and symlinks must never be replaced.
mkdir "$installed"
touch "$installed/user-file"
if "$install"; then exit 1; fi
if "$install" --link; then exit 1; fi
[[ -f $installed/user-file && ! -s $tmp/profile ]]
cp -R "$repo"/{shell,install.sh,run.sh} "$installed/"
printf -v direct '%q' "$installed/shell/r.sh"
printf '%s\n%s\n' '# agent-run-sh interactive shortcuts' "[[ -r $direct ]] && source $direct" > "$tmp/profile"
"$installed/install.sh" --uninstall
[[ -f $installed/user-file && -f $installed/install.sh && ! -s $tmp/profile ]]
mv "$installed" "$tmp/unmanaged"
ln -s "$repo" "$installed"
if "$install"; then exit 1; fi
[[ -L $installed && ! -s $tmp/profile ]]

printf '# agent-run-sh interactive shortcuts\n# custom\n' > "$tmp/profile"
if "$install" --uninstall; then exit 1; fi
grep -qx '# custom' "$tmp/profile"
if "$install" --shell fish; then exit 1; fi
echo 'Installer checks passed.'
