#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == speech ]]; then
    exec bun companion/test/voice/latency.ts
fi
if [[ $# != 0 ]]; then
    echo 'Usage: tools/latency-trace.sh [speech]' >&2
    exit 2
fi
exec bun companion/test/terminal/present.ts trace
