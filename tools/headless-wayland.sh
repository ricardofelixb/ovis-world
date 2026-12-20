#!/usr/bin/env bash
# Keep GPU rendering active even when the desktop switches workspaces.
set -euo pipefail

if [[ ${OVIS_HEADLESS_WAYLAND:-} == 0 ]] || ! command -v sway >/dev/null 2>&1; then
    exec "$@"
fi

tmp=$(mktemp -d)
child= compositor=
cleanup() {
    local pid
    for pid in "$child" "$compositor"; do
        [[ -n $pid ]] || continue
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
chmod 700 "$tmp"

env -u WAYLAND_DISPLAY -u DISPLAY -u SWAYSOCK XDG_RUNTIME_DIR="$tmp" \
    WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_LIBINPUT_NO_DEVICES=1 \
    sway -c /dev/null >/dev/null 2>&1 &
compositor=$!
for ((i=0; i<100; i++)); do
    kill -0 "$compositor" 2>/dev/null || break
    for sock in "$tmp"/wayland-*; do
        [[ -S $sock && $sock != *.lock ]] || continue
        # An asynchronous wait lets a harness timeout interrupt us and stop Godot.
        XDG_RUNTIME_DIR="$tmp" WAYLAND_DISPLAY="${sock##*/}" "$@" <&0 &
        child=$!
        status=0
        wait "$child" || status=$?
        child=
        exit "$status"
    done
    sleep 0.05
done

cleanup
trap - EXIT INT TERM
echo 'Headless sway did not create a socket; using the desktop display.' >&2
exec "$@"
