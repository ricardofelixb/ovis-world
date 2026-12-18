#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    lifecycle) exec bun companion/test/lifecycle/run.ts ;;
    world-switch) exec bun companion/test/worlds/run.ts ;;
    *) echo 'Usage: tools/integration.sh lifecycle|world-switch' >&2; exit 2 ;;
esac
