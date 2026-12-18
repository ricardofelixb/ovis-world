#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
if [[ -f game/project.godot ]]; then
    cp game/project.godot "$project/"
else
    # Until world-foundation lands, use its exact warning settings.
    git show faff9ea664561ce02b665f1800b185c85de2bf9c:game/project.godot > "$project/project.godot"
fi
mkdir "$project/characters"
cp -R game/characters/cast "$project/characters/"

{
    for script in game/characters/cast/*.gd; do
        godot --headless --path "$project" --check-only --script "res://${script#game/}"
    done
    godot --headless --path "$project" --fixed-fps 60 --script res://characters/cast/smoke.gd
} 2>&1 | tee "$project/check.log"
# Godot can log a dependency or runtime error and still exit successfully.
if grep -Eq '^(SCRIPT )?ERROR:' "$project/check.log"; then exit 1; fi
grep -Fxq 'Cast smoke passed' "$project/check.log"
