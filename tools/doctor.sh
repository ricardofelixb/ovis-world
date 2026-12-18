#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

version() {
    local label=$1 output
    shift
    if output=$("$@" 2>/dev/null); then
        printf '%s: %s\n' "$label" "${output%%$'\n'*}"
    else
        printf '%s: unavailable\n' "$label"
    fi
}

version Godot tools/godot.sh --version
version Blender blender --version
version git-lfs git lfs version
version Bun bun --version

if devices=$(vulkaninfo --summary 2>/dev/null | awk -F ' = ' '/deviceName/ {print $2}') && [[ -n $devices ]]; then
    printf 'Vulkan: %s\n' "$devices"
else
    echo 'Vulkan: unavailable'
fi
if pactl list short sources 2>/dev/null | awk '$2 && $2 !~ /\.monitor$/ {found=1} END {exit !found}'; then
    echo 'Microphone: present'
else
    echo 'Microphone: absent or unavailable'
fi
