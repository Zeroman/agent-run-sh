#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
source "$root/shell/r.sh"
r gen
unset target target_dir
[[ -z $(./run.sh --list --tsv) ]]
[[ $(./run.sh --check) == 'OK: 0 commands, 0 handlers, 0 routes' ]]
awk '/^# --- Launcher internals ---$/ {
    print "cmd_probe() { echo \"${target-unset} ${target_dir-unset}\"; }"
    print "cmd_helpful() { echo useful; }"
} { print }' run.sh > fixture
cat fixture > run.sh
[[ $(./run.sh probe) == 'unset unset' ]]
[[ $(./run.sh --target=prod probe) == 'prod unset' ]]
[[ $(./run.sh --list --tsv help) == $'helpful\t\t' ]]
[[ $(./run.sh --check) == 'OK: 2 commands, 0 handlers, 0 routes' ]]
r update
cmp fixture run.sh
for marker in 'Launcher internals' 'Script Entrypoint'; do
    grep -vxF "# --- $marker ---" fixture > run.sh
    cp run.sh before
    if r update; then exit 1; fi
    cmp before run.sh
done
awk '/^# --- Script Entrypoint ---$/ {print "cmd_misplaced() { :; }"} {print}' fixture > run.sh
cp run.sh before
if r update; then exit 1; fi
cmp before run.sh
echo 'Layout checks passed.'
