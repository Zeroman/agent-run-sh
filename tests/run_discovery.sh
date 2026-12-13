#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cp "$root/run.sh" .
awk '/^# --- Launcher internals ---$/ {exit} {print}' "$root/run.sh" > fixture
cat >> fixture <<'PROJECT'
echo setup >> touched
cmd_build() { # b -> Build app
    printf '<%s>\n' "$@"
}
run_test_handler() { # Test suite
    cmd_build "$@"
}
run_files() { cmd_build "$@"; }
add_path_route 'src/' run_files # Source files
PROJECT
sed -n '/^# --- Launcher internals ---$/,$p' "$root/run.sh" >> fixture
cat fixture > run.sh
./run.sh --list --tsv > index
./run.sh --list > list
cmp index list
mkdir linked
ln -s ../run.sh linked/run.sh
./linked/run.sh --list > linked/index
cmp index linked/index
if ./run.sh -p build </dev/null; then exit 1; fi
./run.sh help > help
./run.sh --help > usage
./run.sh > default
cmp help default
./run.sh --check
[[ ! -e touched ]]
grep 'src/' help
grep 'test_' help
awk -F '\t' 'NF!=6 {exit 1} NR>1 {print $4}' index > numbers
[[ $(cat numbers) == "$(grep -nE '^(cmd_build|run_test_handler|add_path_route )' run.sh | cut -d: -f1)" ]]
grep -F $'command\tbuild\tb\t' index
grep -F $'handler\ttest_\t\t' index
grep -F $'route\tsrc/\t\t' index
grep -F $'./run.sh build\tBuild app' index
grep -F $'./run.sh test_NAME\tTest suite' index
grep -F $'./run.sh src/PATH\tSource files' index
[[ $(head -1 index) == $'type\tname\talias\tline\tinvocation\tdescription' ]]
[[ $(./run.sh --list --tsv test | wc -l) -eq 2 ]]
[[ ! -e touched ]]
[[ $(./run.sh b --flag -p pause --) == $'<--flag>\n<-p>\n<pause>\n<-->' ]]
[[ $(./run.sh test_unit -k smoke) == $'<unit>\n<-k>\n<smoke>' ]]
[[ $(./run.sh src/a -p plug) == $'<src/a>\n<-p>\n<plug>' ]]
[[ $(wc -l < touched) -eq 3 ]]
source "$root/shell/r.sh"
if r -p build <<< n; then exit 1; fi
if r pause build </dev/null; then exit 1; fi
[[ $(wc -l < touched) -eq 3 ]]
[[ $(r -p b --force <<< y) == '<--force>' ]]
[[ $(wc -l < touched) -eq 4 ]]
r inspect > static
cmp index static
cat > 'untrusted file.sh' <<'PROJECT'
touch unsafe
exit 9
cmd_safe() { # Literal $(touch unsafe)
    :
}
add_path_route "$prefix/" run_dynamic
PROJECT
bash "$root/shell/inspect.sh" 'untrusted file.sh' > external
r inspect 'untrusted file.sh' > wrapped
cmp external wrapped
grep -F $'command\tsafe\t\t3\t' external
[[ ! -e unsafe ]]
echo 'Discovery checks passed.'
