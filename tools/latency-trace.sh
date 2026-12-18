#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == speech ]]; then
    exec bun companion/test/voice/latency.ts
fi
exec bun companion/test/terminal/present.ts trace
