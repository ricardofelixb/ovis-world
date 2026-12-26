#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."

for ext in blend glb png jpg exr hdr wav ogg ttf otf lmbake; do
    git check-attr filter -- "game/asset.$ext" | grep -q ': filter: lfs$' || {
        echo "Missing Git LFS filter for .$ext" >&2
        exit 1
    }
done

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

cp tools/godot.sh "$sandbox/"
printf '#!/bin/sh\necho 4.7.2.stable\n' > "$sandbox/bin/godot-4.8-stable"
chmod +x "$sandbox/bin/godot-4.8-stable"
status=0
"$sandbox/godot.sh" --version > "$sandbox/log" 2>&1 || status=$?
[[ $status == 3 ]]
grep -Fq '4.8.stable' "$sandbox/log"

export XDG_DATA_HOME="$sandbox/data" XDG_CONFIG_HOME="$sandbox/config"
status=0
tools/godot-test.sh game/test_fixtures/failure > "$sandbox/log" 2>&1 || status=$?
# The delayed test must finish before the synchronous test runs.
if [[ $status != 1 || $(grep '^FAIL:' "$sandbox/log") != $'FAIL: Deliberate delayed self-test failure\nFAIL: Deliberate self-test failure' ]] ||
    ! grep -Fxq '2 tests, 2 failures' "$sandbox/log"; then
    cat "$sandbox/log" >&2
    exit 1
fi

save="$XDG_DATA_HOME/godot/app_userdata/Ovis World"
mkdir -p "$save"
printf '[comfort]\ncaptions=false\n' > "$sandbox/settings.cfg"
cp "$sandbox/settings.cfg" "$save/"
tools/godot-test.sh game/tests/interaction > "$sandbox/log" 2>&1 || { cat "$sandbox/log"; exit 1; }
cmp "$sandbox/settings.cfg" "$save/settings.cfg"
