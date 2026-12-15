#!/usr/bin/env bash
# Install the interactive wrapper for the current user, from this checkout.
set -eu

usage() {
    echo 'Usage: ./install.sh [--link] [--uninstall] [--shell bash|zsh]'
}

action=install
link_mode=no
target=${SHELL:-}
target=${target##*/}
while (($#)); do
    case $1 in
        --link) link_mode=yes ;;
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
root=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
marker='# agent-run-sh interactive shortcuts'

# Installed files live outside the checkout so the wrapper keeps working if
# the repository moves or is removed. Follow XDG_DATA_HOME when absolute.
data_home=${XDG_DATA_HOME:-}
case $data_home in
    /*) ;;
    *) data_home=$HOME/.local/share ;;
esac
# Keep the logical invocation path so --link resolves to the installation.
if [[ $action == uninstall ]]; then
    invoked=$(dirname "${BASH_SOURCE[0]}")
    if [[ $invoked != /* ]]; then invoked=$(CDPATH='' cd -- "$invoked" && pwd -L); fi
    if [[ ${invoked##*/} == agent-run-sh && -f ${invoked%/*}/.agent-run-sh.install ]]; then
        data_home=${invoked%/*}
    fi
fi
install_dir=$data_home/agent-run-sh
wrapper=$install_dir/shell/r.sh
printf -v wrapper_q '%q' "$wrapper"
line="[[ -r $wrapper_q ]] && source $wrapper_q"
# Previously the startup file sourced the checkout directly.
printf -v legacy_wrapper '%q' "$root/shell/r.sh"
legacy_line="[[ -r $legacy_wrapper ]] && source $legacy_wrapper"

if [[ -L $rc && ! -f $rc ]] || [[ -e $rc && ! -f $rc ]]; then
    echo "Expected a regular startup file at $rc" >&2
    exit 1
fi

state=absent
if [[ -f $rc ]]; then
    state=$(MARKER="$marker" ENTRY="$line" LEGACY="$legacy_line" awk '
        pending {
            if ($0 == ENVIRON["ENTRY"]) found = 1
            else if ($0 == ENVIRON["LEGACY"]) found = 2
            pending = 0
        }
        $0 == ENVIRON["MARKER"] { seen++; pending = 1; next }
        END {
            if (!seen) print "absent"
            else if (seen == 1 && found == 1) print "installed"
            else if (seen == 1 && found == 2) print "legacy"
            else print "conflict"
        }
    ' "$rc")
fi
if [[ $state == conflict ]]; then
    echo "Another checkout or edited installation found in $rc. Left unchanged." >&2
    echo "Uninstall from the original checkout or review and remove the old marker and source line before reinstalling." >&2
    exit 1
fi

stage=
tmp=
registry=$data_home/.agent-run-sh.install
stamp=.agent-run-sh-copy
printf -v entry 'rc %q' "$rc"
kind=absent
if [[ -L $install_dir ]]; then
    destination=$(readlink "$install_dir")
    printf -v kind 'link %q' "$destination"
elif [[ -d $install_dir ]]; then
    kind=copy
elif [[ -e $install_dir ]]; then
    kind=unknown
fi

# Keep the registration outside the checkout, including in link mode.
managed=no
if [[ -f $registry && ! -L $registry ]] &&
   IFS= read -r header < "$registry" && [[ $header == "agent-run-sh v1 $kind" ]]; then
    if [[ $kind == link\ * ]] ||
       [[ $kind == copy && -f $install_dir/$stamp && ! -L $install_dir/$stamp &&
          ! -e $install_dir/.git && ! -L $install_dir/.git ]]; then
        managed=yes
    fi
fi

# Commit the registry last. Until then, keep both the old payload and rc.
restore_rc=no
new_payload=no
committed=no
cleanup() {
    local failed=no
    if [[ $committed == no ]]; then
        if [[ $new_payload == yes ]]; then
            mv "$install_dir" "$stage/root" || failed=yes
        fi
        if [[ $failed == no && -n $stage && ( -e $stage/old || -L $stage/old ) ]]; then
            mv "$stage/old" "$install_dir" || failed=yes
        fi
        if [[ $restore_rc == yes ]]; then
            if [[ -f $tmp/original ]]; then
                cat "$tmp/original" > "$rc" || failed=yes
            else
                rm -f -- "$rc" || failed=yes
            fi
        fi
    fi
    if [[ $failed == yes ]]; then
        echo "Rollback incomplete. Recovery files retained in $stage $tmp" >&2
        return
    fi
    if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
}
trap cleanup EXIT

if [[ $action == install ]]; then
    if (( BASH_VERSINFO[0] < 4 )); then
        echo 'Put Bash 4+ on PATH before installing.' >&2
        exit 1
    fi
    for rel in shell/r.sh shell/inspect.sh shell/manage.sh shell/fuzzy.sh run.sh install.sh; do
        if [[ ! -r $root/$rel ]]; then
            echo "Run install.sh from a complete agent-run-sh checkout (missing $rel)." >&2
            exit 1
        fi
    done
    if [[ ! -x $root/run.sh || ! -x $root/shell/inspect.sh ]]; then
        echo 'Run install.sh from a complete agent-run-sh checkout.' >&2
        exit 1
    fi

    if [[ $managed != yes && ( $kind != absent || -e $registry || -L $registry ) ]]; then
        echo "Unmanaged installation or mismatched registration at $install_dir. Left unchanged." >&2
        exit 1
    fi
    mkdir -p "$data_home"
    stage=$(mktemp -d "$data_home/.agent-run-sh.XXXXXX")
    if [[ $link_mode == yes ]]; then
        if [[ $kind == copy && $install_dir -ef $root ]]; then
            echo "Run --link from the checkout, not from the installed copy." >&2
            exit 1
        fi
        printf -v next_kind 'link %q' "$root"
        ln -s "$root" "$stage/root"
    else
        next_kind=copy
        mkdir "$stage/root" "$stage/root/shell"
        chmod 755 "$stage/root" "$stage/root/shell"
        cp -p "$root/install.sh" "$root/run.sh" "$stage/root/"
        cp -p "$root/shell/"*.sh "$stage/root/shell/"
        touch "$stage/root/$stamp"
    fi

    {
        printf 'agent-run-sh v1 %s\n' "$next_kind"
        if [[ $managed == yes ]]; then
            ENTRY="$entry" awk 'NR > 1 && $0 != ENVIRON["ENTRY"]' "$registry"
        fi
        printf '%s\n' "$entry"
    } > "$stage/registry"

elif [[ $state != legacy && $managed == yes ]] && grep -Fxq -- "$entry" "$registry"; then
    # A previous uninstall may have removed the startup entry already.
    stage=$(mktemp -d "$data_home/.agent-run-sh.XXXXXX")
    ENTRY="$entry" awk '$0 != ENVIRON["ENTRY"]' "$registry" > "$stage/registry"
elif [[ $state == absent ]]; then
    echo "No managed installation in $rc"
    exit 0
fi

if [[ ( $action == install && $state != installed ) ||
      ( $action == uninstall && $state != absent ) ]]; then
    tmp=$(mktemp -d)
    if [[ -f $rc ]]; then
        cp "$rc" "$tmp/original"
        MARKER="$marker" awk '$0 == ENVIRON["MARKER"] { getline; next } { print }' "$tmp/original" > "$tmp/next"
    else
        : > "$tmp/next"
    fi
    if [[ $action == install ]]; then
        printf '%s\n%s\n' "$marker" "$line" >> "$tmp/next"
    fi
    # Open before enabling rollback so an unwritable rc stays untouched.
    # Write through symlinks to preserve their targets and permissions.
    exec 3> "$rc"
    restore_rc=yes
    cat "$tmp/next" >&3
    exec 3>&-
fi

if [[ $action == install ]]; then
    if [[ $kind != absent ]]; then mv "$install_dir" "$stage/old"; fi
    mv "$stage/root" "$install_dir"
    new_payload=yes
    mv "$stage/registry" "$registry"
elif [[ -n $stage ]]; then
    if [[ $(wc -l < "$stage/registry") -gt 1 ]]; then
        mv "$stage/registry" "$registry"
    else
        mv "$install_dir" "$stage/old"
        mv "$registry" "$stage/old-registry"
    fi
fi
committed=yes

if [[ $action == install ]]; then
    echo "Installed $next_kind at $install_dir"
    echo "Open a new $target terminal or run:"
    printf 'source %s\n' "$wrapper_q"
else
    echo "Uninstalled shortcuts for $rc. Open a new terminal."
fi
