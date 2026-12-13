#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
(
    cd "$root"
    CDPATH=$root
    source shell/r.sh
    [[ $_run_sh_shell_dir == "$root/shell" ]]
)
source "$root/shell/r.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
r gen
if grep -Eq '^(run_.*_handler\(\)|add_path_route |run_pytest\(\))' run.sh; then exit 1; fi
awk '/^# --- Launcher internals ---$/ {
    print "run_test_handler() { echo \"$@\"; }"
    print "run_pytest() { echo run_pytest \"$@\"; }"
    print "add_path_route tests/ run_pytest"
    print "cmd_build_app() { # ba -> Build app"
    print "    printf \"<%s>\\n\" \"$@\""
    print "}"
    print "cmd_show_env() { # Show\tenvironment"
    print "    echo \"$target\""
    print "}"
    print "cmd_build_all() { echo all; }"
    print "cmd_test_demo_extra() { echo wrong; }"
    print "cmd_fail_once() { echo ran >> calls; return 17; }"
} { print }' run.sh > fixture
mv fixture run.sh
chmod +x run.sh
cp run.sh before
if r update extra; then exit 1; fi
cmp before run.sh
r update

if ./run.sh bap >out 2>err; then exit 1; fi
[[ ! -s out ]]
grep -q 'not found' err
# An inherited function alone must never opt a direct invocation into shortcuts.
(
    _run_sh_resolve_shortcut() { echo build_app; }
    export -f _run_sh_resolve_shortcut
    if ./run.sh unknown >out 2>err; then exit 1; fi
    [[ ! -s out ]]
    grep -q 'not found' err
)
[[ $(./run.sh ba -p pause) == $'<-p>\n<pause>' ]]
[[ $(./run.sh test_x pause a) == 'x pause a' ]]
[[ $(./run.sh tests/foo -p plug pause) == 'run_pytest tests/foo -p plug pause' ]]
./run.sh --list --tsv | cut -f2,3,6 > commands
grep -Fx $'build_app\tba\tBuild app' commands
grep -Fx $'show_env\t\tShow environment' commands
grep -Fx $'build_all\t\t' commands
[[ $(r --target=prod she) == prod ]]
[[ $(r) == "$(./run.sh help)" ]]
[[ $(r bap 'a b' '' '*') == $'<a b>\n<>\n<*>' ]]
[[ $(r ba exact) == '<exact>' ]]
[[ $(r test_demo arg) == 'demo arg' ]]
[[ $(r tests/foo --headed) == 'run_pytest tests/foo --headed' ]]
if r bu >out 2>err; then exit 1; fi
[[ ! -s out ]]
grep -q 'multiple potential commands' err
grep -q 'build_app' err
[[ $(cat err) != *$'\033'* ]]
for name in fail_once fo; do
    : > calls
    rc=0
    r "$name" || rc=$?
    [[ $rc == 17 && $(cat calls) == ran ]]
done
if command -v zsh >/dev/null; then
    [[ $(zsh -fc 'source "$1"; r bap ok' zsh "$root/shell/r.sh") == '<ok>' ]]
fi
cat > run.sh <<'EOF'
#!/usr/bin/env bash
: <<'EXAMPLE'
# run-sh: shortcut-v1
EXAMPLE
echo "${_RUN_SH_SHORTCUT_V1:-legacy} $*"
EOF
[[ $(r bap) == 'legacy bap' ]]
echo 'Shortcut checks passed.'
