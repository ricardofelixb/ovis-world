#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p review/out
exec bun companion/test/acceptance/privacy.ts
