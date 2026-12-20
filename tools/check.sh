#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

check_game() {
    find game -name .godot -prune -o -type f -name '*.gd' -print0 |
        while IFS= read -r -d '' script; do
            tools/godot.sh --headless --quiet --path game --check-only --script "res://${script#game/}"
        done
    tools/godot-test.sh game/tests
}

check_companion() {
    bun test --cwd companion
    bun run --cwd companion typecheck
}

case ${1:-all} in
    foundation|all)
        git lfs version
        bash tools/tests/foundation.sh
        check_game
        check_companion
        if [[ ${1:-all} == all ]]; then tools/assets-check.sh; fi
        ;;
    assets)
        tools/assets-check.sh
        tools/export-all.sh --check
        ;;
    review)
        tools/godot-test.sh game/tests/shots
        bun test --cwd tools/review test
        tools/shots.sh harness --world testbench
        bash tools/tests/motion.sh
        ;;
    perf-portability)
        tools/godot-test.sh game/tests/settings
        tools/portability-check.sh
        summary=$(tools/perf.sh --preset high --res 2560x1440 --path arrival | tail -1)
        tools/perf-compare.sh review/perf/budgets.yaml "$summary"
        ;;
    terminal)
        bun test --cwd companion test/ovis/observe.test.ts
        bun test --cwd companion test/terminal
        tools/godot-test.sh game/tests/terminal
        tools/integration.sh terminal-focus
        tools/legibility.sh fixtures/agents
        tools/latency-trace.sh
        ;;
    speech)
        bun test --cwd companion test/voice/reply.test.ts
        tools/godot-test.sh game/tests/speaker
        tools/integration.sh speech-interrupt
        tools/integration.sh gaze-voice
        tools/latency-trace.sh speech
        ;;
    send)
        tools/godot-test.sh game/tests/voice
        tools/godot-test.sh game/tests/cards
        bun test --cwd companion test/voice test/ovis/send.test.ts test/ipc/schemas.test.ts test/ipc/server.test.ts
        tools/integration.sh send-errors unconfirmed-identity prompt-card session-switch
        ;;
    game) check_game ;;
    companion) check_companion ;;
    *) echo 'Usage: tools/check.sh {foundation|game|companion|assets|review|perf-portability|terminal|send|speech|all}' >&2; exit 2 ;;
esac
