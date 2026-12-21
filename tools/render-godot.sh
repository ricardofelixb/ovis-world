#!/usr/bin/env bash
# Shared by rendered tests and benchmarks. Keep the launcher PID for watchdogs.
set -euo pipefail
tools=$(cd "$(dirname "$0")" && pwd)
if [[ $(uname -s) == Linux ]]; then
    driver=${OVIS_DISPLAY_DRIVER:-${WAYLAND_DISPLAY:+wayland}}
    driver=${driver:-x11}
    if [[ $driver == wayland ]]; then
        # Automated renders must not fall back to the user's desktop.
        export OVIS_HEADLESS_WAYLAND=required
        exec "$tools/headless-wayland.sh" "$tools/godot.sh" --display-driver wayland "$@"
    fi
    if [[ $driver == x11 ]]; then set -- --position 5000,5000 "$@"; fi
    set -- --display-driver "$driver" "$@"
fi
exec "$tools/godot.sh" "$@"
