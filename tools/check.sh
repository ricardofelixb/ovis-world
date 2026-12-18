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
    game) check_game ;;
    companion) check_companion ;;
    *) echo 'Usage: tools/check.sh {foundation|game|companion|assets|review|all}' >&2; exit 2 ;;
esac
