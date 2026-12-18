#!/usr/bin/env bash
set -euo pipefail
tools=$(cd "$(dirname "$0")" && pwd)
source "$tools/pins/godot.lock"
editor="$tools/bin/$binary"
if [[ ! -x $editor ]] || ! actual=$("$editor" --version) || [[ $actual != "$version" ]]; then
    echo "Expected Godot $version at $editor. Run tools/fetch-godot.sh." >&2
    exit 3
fi
exec "$editor" "$@"
