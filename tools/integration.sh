#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    lifecycle) exec bun companion/test/lifecycle/run.ts ;;
    world-switch) exec bun companion/test/worlds/run.ts ;;
    desk-binding) exec bun companion/test/desk/run.ts ;;
    terminal-focus) exec bun companion/test/terminal/focus.ts ;;
    focus|arrival|keyboard-only|audio-events)
        log=$(mktemp)
        XDG_DATA_HOME=$(mktemp -d)
        export XDG_DATA_HOME
        trap 'rm -f "$log"; rm -rf "$XDG_DATA_HOME"' EXIT
        timeout 30 tools/godot.sh --headless --path game --script "res://tests/interaction/$1.gd" 2>&1 | tee "$log"
        if grep -Eq '^(SCRIPT )?ERROR:' "$log"; then exit 1; fi ;;
    *) echo 'Usage: tools/integration.sh lifecycle|world-switch|desk-binding|terminal-focus|focus|arrival|keyboard-only|audio-events' >&2; exit 2 ;;
esac
