#!/usr/bin/env bash
# Use this checkout's trusted scanner. The target is opened as data only.
set -eu
if (( $# > 1 )); then echo 'Usage: bash shell/inspect.sh [FILE]' >&2; exit 2; fi
root=$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
exec bash "$root/run.sh" --inspect "${1-./run.sh}"
