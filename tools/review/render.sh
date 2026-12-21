#!/usr/bin/env bash
set -euo pipefail
# no_focus must be set before X11 creates the window. Don't change the playable project.
project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
for file in "$PWD"/game/{*,.godot}; do
    if [[ -e $file && ${file##*/} != override.cfg ]]; then ln -s "$file" "$project/"; fi
done
printf '[display]\nwindow/size/no_focus=true\n' > "$project/override.cfg"
tools/render-godot.sh --path "$project" --resolution 2x2 \
    --audio-driver Dummy --disable-vsync --script res://core/shots/shot_runner.gd "$@"
