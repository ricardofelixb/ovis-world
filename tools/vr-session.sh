#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v bun >/dev/null; then
    echo 'VR sessions require Bun.' >&2
    exit 1
fi
if [[ ${1:-} == --import ]]; then
    shift
    exec bun tools/review/vr-session.ts "$@"
fi
if [[ ${1:-} == --inside ]]; then
    [[ $# == 2 && ( $2 == vr-desk || $2 == vr-arrival ) ]] || exit 1
    bun tools/review/vr-launch.ts --prepare-sockets
    # Keep the isolated XDG_RUNTIME_DIR and replace this shell so the wrapper can stop Godot.
    unset OVIS_VR_HOST_RUNTIME PULSE_SERVER PULSE_RUNTIME_PATH PIPEWIRE_RUNTIME_DIR PIPEWIRE_REMOTE PIPEWIRE_CORE
    if [[ -S $XDG_RUNTIME_DIR/pulse/native ]]; then
        export PULSE_SERVER="unix:$XDG_RUNTIME_DIR/pulse/native"
    fi
    exec tools/godot.sh --display-driver wayland --path game --xr-mode on --rendering-method mobile -- --vr-path "$2"
fi
exec bun tools/review/vr-launch.ts "$@"
