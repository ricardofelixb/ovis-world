#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

# The smoke test measures gaze and reach against the real Meridian desk.
log=$(mktemp)
trap 'rm -f "$log"' EXIT
{
    for script in game/characters/cast/*.gd; do
        godot --headless --path game --check-only --script "res://${script#game/}"
    done
    godot --headless --path game --fixed-fps 60 --script res://characters/cast/smoke.gd
} 2>&1 | tee "$log"
# Godot can log a dependency or runtime error and still exit successfully.
if grep -Eq '^(SCRIPT )?ERROR:' "$log"; then exit 1; fi
grep -Fxq 'Cast smoke passed' "$log"
