#!/usr/bin/env bash
# Keep GPU rendering active even when the desktop switches workspaces.
set -euo pipefail

fallback() {
    if [[ ${OVIS_HEADLESS_WAYLAND:-} == required ]]; then
        echo 'A working headless sway is required for automated Wayland renders.' >&2
        exit 1
    fi
    exec "$@"
}
if [[ ${OVIS_HEADLESS_WAYLAND:-} == 0 ]] || ! command -v sway >/dev/null 2>&1; then
    fallback "$@"
fi

tmp=$(mktemp -d)
child= compositor=
cleanup() {
    local pid
    for pid in "$child" "$compositor"; do
        [[ -n $pid ]] || continue
        kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
chmod 700 "$tmp"

# Root-viewport captures need their requested client size, not a tiled output.
cat > "$tmp/config" <<'EOF'
output HEADLESS-1 mode 1920x1080
for_window [all] border none, floating enable
EOF

env -u WAYLAND_DISPLAY -u WAYLAND_SOCKET -u DISPLAY -u SWAYSOCK XDG_RUNTIME_DIR="$tmp" \
    WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_LIBINPUT_NO_DEVICES=1 \
    sway -c "$tmp/config" >/dev/null 2>&1 &
compositor=$!
for ((i=0; i<100; i++)); do
    kill -0 "$compositor" 2>/dev/null || break
    for sock in "$tmp"/wayland-*; do
        [[ -S $sock && $sock != *.lock ]] || continue
        # An inherited Wayland FD overrides WAYLAND_DISPLAY. Don't allow X11 fallback either.
        unset WAYLAND_SOCKET DISPLAY SWAYSOCK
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
echo 'Headless sway did not create a socket.' >&2
fallback "$@"
