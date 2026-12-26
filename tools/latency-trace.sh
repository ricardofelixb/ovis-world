#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == speech ]]; then
    exec bun companion/test/voice/latency.ts
fi
if [[ ${1:-} == reply ]]; then
    exec bun companion/test/voice/reply-latency.ts
fi
if [[ ${1:-} == dictation ]]; then
    exec bun companion/test/voice/dictation-latency.ts
fi
exec bun companion/test/terminal/present.ts trace
