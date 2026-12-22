#!/usr/bin/env bash
# Run from companion/ on postinstall. Only linked worktrees need a copy.
set -euo pipefail
[[ -z ${CI:-} && ! -e vendor && ! -L vendor && -f ../.git ]] || exit 0
IFS= read -r -d '' main < <(git worktree list --porcelain -z)
source_dir=${main#worktree }/companion/vendor
[[ -d $source_dir ]] || exit 0

stage=$(mktemp -d "$PWD/.vendor-XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -RL "$source_dir/." "$stage/"
export OVIS_VENDOR_STAGE=$stage
if ! ../tools/fetch-ovis.sh --verify; then
    rm -rf "$stage"
    ../tools/fetch-ovis.sh
fi
# A manual fetch might have finished while the fallback was running.
if [[ ! -e vendor && ! -L vendor ]]; then mv "$stage" vendor; fi
