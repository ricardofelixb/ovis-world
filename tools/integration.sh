#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    lifecycle) exec bun companion/test/lifecycle/run.ts ;;
    *) echo 'Usage: tools/integration.sh lifecycle' >&2; exit 2 ;;
esac
