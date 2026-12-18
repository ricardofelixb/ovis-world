#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    lifecycle) exec bun companion/test/lifecycle/run.ts ;;
    world-switch) exec bun companion/test/worlds/run.ts ;;
    desk-binding) exec bun companion/test/desk/run.ts ;;
    terminal-focus) exec bun companion/test/terminal/focus.ts ;;
    *) echo 'Usage: tools/integration.sh lifecycle|world-switch|desk-binding|terminal-focus' >&2; exit 2 ;;
esac
