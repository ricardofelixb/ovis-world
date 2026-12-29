#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == speech-interrupt ]]; then
    bun test --cwd companion test/hc/speech.test.ts
fi
case "${1:-}" in
    acceptance)
        bun test --cwd companion test/acceptance test/hc/terminal.test.ts
        exec bun companion/test/acceptance/scenarios.ts ;;
    send-errors|unconfirmed-identity|prompt-card|session-switch)
        exec bun test --cwd companion test/hc/terminal.test.ts test/hc/card.test.ts test/hc/roster.test.ts ;;
    lifecycle) exec bun companion/test/lifecycle/run.ts ;;
    world-switch) exec bun companion/test/worlds/run.ts ;;
    desk-binding) exec bun companion/test/desk/run.ts ;;
    gaze-voice) exec bun companion/test/voice/gaze.ts ;;
    terminal-focus) exec bun test --cwd companion test/hc/terminal.test.ts ;;
    focus|arrival|keyboard-only|gaze|rooms|hire|audio-events|speech-interrupt)
        log=$(mktemp)
        XDG_DATA_HOME=$(mktemp -d)
        export XDG_DATA_HOME
        trap 'rm -f "$log"; rm -rf "$XDG_DATA_HOME"' EXIT
        timeout 30 tools/godot.sh --headless --path game --script "res://tests/interaction/$1.gd" 2>&1 | tee "$log"
        if grep -Eq '^(SCRIPT )?ERROR:|ObjectDB .*leaked at exit' "$log"; then exit 1; fi ;;
    *) echo 'Usage: tools/integration.sh acceptance|speech-interrupt|gaze-voice|lifecycle|world-switch|desk-binding|terminal-focus|focus|arrival|keyboard-only|gaze|rooms|hire|audio-events|send-errors|unconfirmed-identity|prompt-card|session-switch' >&2; exit 2 ;;
esac
