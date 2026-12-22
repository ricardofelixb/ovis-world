#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
repo=$PWD
tools/fetch-ovis.sh --verify
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage"/{tools/pins,companion/vendor}
cp tools/*-ovis.sh "$stage/tools/"
# Exercise the actual lifecycle hook without installing dependencies or using the network.
bun -e 'const {postinstall} = require("./companion/package.json").scripts; console.log(JSON.stringify({scripts:{postinstall}}))' > "$stage/companion/package.json"
cp tools/pins/ovis.lock tools/pins/ovis-fork.lock "$stage/tools/pins/"
cp -r companion/vendor/ovis companion/vendor/ovis-fork "$stage/companion/vendor/"
cd "$stage"
(
    unset CI
    export GIT_ALLOW_PROTOCOL=file OVIS_SRC="$stage" OVIS_FORK_SRC="$stage"
    install_companion() { bun install --cwd companion --no-progress > "$stage/log" 2>&1; }
    mv companion/vendor saved
    install_companion # archive
    [[ ! -e companion/vendor ]]
    git init -q
    git add tools companion/package.json
    git -c user.name=test -c user.email=test@example.org commit -qm fixture
    install_companion # ordinary checkout
    [[ ! -e companion/vendor ]]
    git worktree add -q --detach 'linked tree'
    cd 'linked tree'
    install_companion # no vendor in main
    [[ ! -e companion/vendor ]]
    mv ../saved ../companion/vendor
    CI=1 install_companion
    [[ ! -e companion/vendor ]]
    install_companion
    tools/fetch-ovis.sh --verify
    [[ ! -L companion/vendor ]]
    echo keep > companion/vendor/marker
    install_companion
    [[ -f companion/vendor/marker ]]
    rm -rf companion/vendor
    ../tools/fetch-ovis.sh --verify

    echo tree_sha256=wrong >> tools/pins/ovis-fork.lock
    GIT_TRACE="$stage/trace" install_companion
    grep -q 'git archive' "$stage/trace"
    [[ ! -e companion/vendor && $(grep -c '^Run tools/fetch-ovis.sh' "$stage/log") == 1 ]]
    [[ -z $(find companion -name '.vendor-*') ]]
)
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
