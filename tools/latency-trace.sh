#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
exec bun companion/test/terminal/present.ts trace
