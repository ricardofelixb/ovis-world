#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && $1 =~ ^[1-9][0-9]*m$ ]] || { echo 'Usage: tools/soak.sh 30m' >&2; exit 2; }
exec bun companion/test/acceptance/soak.ts "$((${1%m} * 60))"
