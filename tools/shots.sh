#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bun tools/review/shots.ts "$@"
exec tools/shot-diff.sh "$@"
