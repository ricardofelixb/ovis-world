#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
repo=$PWD
tools/fetch-ovis.sh --verify
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage"/{tools/pins,companion/vendor}
cp tools/fetch-ovis.sh "$stage/tools/"
cp tools/pins/ovis.lock tools/pins/ovis-fork.lock "$stage/tools/pins/"
cp -r companion/vendor/ovis companion/vendor/ovis-fork "$stage/companion/vendor/"
cd "$stage"
tools/fetch-ovis.sh --verify
printf '\n' >> companion/vendor/ovis/packages/sdk/core.ts
if tools/fetch-ovis.sh --verify; then
    echo 'Verified a modified SDK' >&2
    exit 1
fi
cp "$repo/companion/vendor/ovis/packages/sdk/core.ts" companion/vendor/ovis/packages/sdk/core.ts
tools/fetch-ovis.sh --verify
printf '\n' >> companion/vendor/ovis-fork/apps/web/src/fork/voice/speech.ts
if tools/fetch-ovis.sh --verify; then
    echo 'Verified a modified fork speech module' >&2
    exit 1
fi
