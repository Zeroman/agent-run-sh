#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
bash "$root/shell/manage.sh" gen
sed '/^# --- Script Entrypoint ---$/,$d' run.sh > fixture
cat >> fixture <<'PROJECT'
cmd_probe() { # pr -> Print defaults and arguments
    printf '%s|%s|%s\n' "$target" "${dry_run:-}" "${verbose:-}"
    for arg in "$@"; do printf '<%s>\n' "$arg"; done
}
run_check_handler() { cmd_probe "$@"; }
add_path_route "spec/" cmd_probe
run_entrypoint "$@"
PROJECT
bash -n fixture
[[ $(bash ./fixture --target prod pr --dry-run --no-verbose -- -p '' 'a b') == $'prod|true|false\n<-p>\n<>\n<a b>' ]]
[[ $(bash ./fixture --target=x --target=y check_unit -- --test) == $'y||\n<unit>\n<--test>' ]]
[[ $(bash ./fixture --dry-run=true spec/file --target prod -p pause --) == $'demo|true|\n<spec/file>\n<--target>\n<prod>\n<-p>\n<pause>\n<-->' ]]
[[ $(bash ./fixture probe --target= --verbose='a=b') == 'demo||a=b' ]]
[[ $(bash ./fixture -- probe --target=x) == $'demo||\n<--target=x>' ]]
[[ $(bash ./fixture -p pr <<< y) == 'demo||' ]]
if bash ./fixture probe pause <<< n; then exit 1; fi
for bad in --cmd-x=1 --check-x=1 --1bad=1; do
    if bash ./fixture "$bad" probe; then exit 1; fi
done
echo 'Dispatch checks passed.'
