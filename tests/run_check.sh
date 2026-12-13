#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cp "$root/run.sh" .
fixture() {
    awk '/^# --- Launcher internals ---$/ {exit} {print}' "$root/run.sh" > run.sh
    cat >> run.sh <<'PROJECT'
cmd_build_app() { # ba -> Compile the app
    echo "$target" > ran
}
run_check_handler() { echo handler > ran; }
add_path_route "src/" cmd_build_app
PROJECT
    printf '%s\n' "$@" >> run.sh
    sed -n '/^# --- Launcher internals ---$/,$p' "$root/run.sh" >> run.sh
}
fixture
./run.sh --check > report
grep -q 'OK' report
[[ ! -e ran ]]
[[ $(./run.sh --list --tsv build | tail -n +2 | cut -f2,3,6) == $'build_app\tba\tCompile the app' ]]
[[ $(./run.sh --list --tsv ba | tail -n +2 | cut -f2,3,6) == $'build_app\tba\tCompile the app' ]]
[[ ! -e ran ]]
./run.sh --target=private-test-value ba >out 2>err
[[ $(cat ran) == private-test-value ]]
[[ ! -s out && ! -s err ]]
./run.sh check_one >out 2>err
[[ ! -s out && ! -s err && $(cat ran) == handler ]]
fixture 'add_path_route "missing/" nowhere'
if ./run.sh --check >out 2>err; then exit 1; fi
grep -q nowhere err
fixture 'cmd_ba() { :; }'
if ./run.sh --check >out 2>err; then exit 1; fi
grep -q 'conflicts' err
# A broken candidate must never overwrite the existing project file.
fixture 'cmd_broken() {'
cp run.sh before
if bash "$root/shell/manage.sh" update >out 2>err; then exit 1; fi
cmp before run.sh
grep -q 'Original left unchanged' err
echo 'Check, discovery and update checks passed.'
