#!/usr/bin/env bash
set -euo pipefail
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath -m "$OVIS_SRC"); fi
cd "$(dirname "$0")"
source pins/ovis.lock
if [[ $# -gt 1 || ( $# == 1 && $1 != --verify ) ]]; then
    echo 'Usage: [OVIS_SRC=<local clone>] tools/fetch-ovis.sh [--verify]' >&2
    exit 2
fi
vendor=${OVIS_VENDOR_STAGE:-../companion/vendor}
verify() {
    # Hash names, types and bytes independently of extraction time and umask.
    local digest
    digest=$(LC_ALL=C tar -C "$1" --sort=name --mtime=@0 --owner=0 --group=0 \
        --mode=0644 --format=gnu -cf - . | sha256sum)
    if [[ ${digest%% *} != "$tree_sha256" ]]; then
        echo "Ovis $commit tree mismatch. Refetch with tools/fetch-ovis.sh" >&2
        exit 1
    fi
}
if [[ ${1:-} == --verify ]]; then
    if [[ ! -e $vendor/ovis ]]; then
        echo "Missing Ovis ($commit). Fetch with tools/fetch-ovis.sh" >&2
        exit 1
    fi
    verify "$vendor/ovis"
    exit 0
fi
mkdir -p "$vendor"
stage=$(mktemp -d "$vendor/.fetch.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/tree"
src=${OVIS_SRC:-$stage/repo}
unavailable() {
    echo "Cannot fetch Ovis $commit. Try OVIS_SRC=<local clone> tools/fetch-ovis.sh" >&2
    exit 1
}
if [[ -z ${OVIS_SRC:-} ]]; then
    git init -q --bare "$src"
    git -C "$src" remote add origin "$repo"
    git -C "$src" fetch -q --depth=1 --filter=blob:none origin "$commit" || unavailable
fi
git -C "$src" archive "$commit" "${paths[@]}" | tar -x -C "$stage/tree" || unavailable
verify "$stage/tree"
if [[ -e $vendor/ovis ]]; then mv "$vendor/ovis" "$stage/old"; fi
mv "$stage/tree" "$vendor/ovis"
