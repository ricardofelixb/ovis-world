#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
mkdir "$sandbox/bin"
cp -r tools/pins tools/fetch-godot.sh "$sandbox/"
printf 'corrupt' > "$sandbox/bin/Godot_v4.8-stable_linux.x86_64.zip"
if "$sandbox/fetch-godot.sh" --verify > "$sandbox/log" 2>&1; then
    echo 'Accepted a corrupt editor archive' >&2
    exit 1
fi
grep -q 'linux.x86_64.zip: FAILED' "$sandbox/log"
