#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || ! -d $1 ]]; then
    echo 'Usage: tools/godot-test.sh game/tests/<directory>' >&2
    exit 2
fi

# Keep user:// in a disposable profile on Linux, macOS and Windows.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
profile=$(realpath "$tmp")

# Native assertions and runtime errors can stop a method without failing Godot.
log="$tmp/log"
status=0
XDG_DATA_HOME="$profile/data" XDG_CONFIG_HOME="$profile/config" HOME="$profile" APPDATA="$profile" \
tools/godot.sh --headless --path game --quit --script res://tests/runner.gd \
    -- "$(realpath "$1")" 2>&1 | tee "$log" || status=$?
if grep -Eq '^SCRIPT ERROR: (Parse|Compile) Error:' "$log"; then exit 2; fi
if grep -Eq '^(SCRIPT )?ERROR:' "$log"; then exit 1; fi
exit "$status"
