#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || ! -d $1 ]]; then
    echo 'Usage: tools/godot-test.sh game/tests/<directory>' >&2
    exit 2
fi

# Native assertions and runtime errors can stop a method without failing Godot.
log=$(mktemp)
trap 'rm -f "$log"' EXIT
status=0
tools/godot.sh --headless --path game --quit --script res://tests/runner.gd \
    -- "$(realpath "$1")" 2>&1 | tee "$log" || status=$?
if grep -Eq '^SCRIPT ERROR: (Parse|Compile) Error:' "$log"; then exit 2; fi
if grep -Eq '^(SCRIPT )?ERROR:' "$log"; then exit 1; fi
exit "$status"
