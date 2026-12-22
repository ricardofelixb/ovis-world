#!/usr/bin/env bash
set -euo pipefail
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath -m "$OVIS_SRC"); fi
if [[ -n ${OVIS_FORK_SRC:-} ]]; then OVIS_FORK_SRC=$(realpath -m "$OVIS_FORK_SRC"); fi
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# == 1 && $1 != --verify ) ]]; then
    echo 'Usage: [OVIS_SRC=<local clone>] [OVIS_FORK_SRC=<local fork clone>] tools/fetch-ovis.sh [--verify]' >&2
    exit 2
fi
mode=${1:-}
vendor=${OVIS_VENDOR_STAGE:-../companion/vendor}
stages=()
cleanup() { (( ${#stages[@]} )) && rm -rf "${stages[@]}" || true; }
trap cleanup EXIT

verify_tree() {
    local dir=$1 expected=$2 label=$3 commit=$4
    # Hash names, types and bytes independently of extraction time and umask.
    local digest
    digest=$(LC_ALL=C tar -C "$dir" --sort=name --mtime=@0 --owner=0 --group=0 \
        --mode=0644 --format=gnu -cf - . | sha256sum)
    if [[ ${digest%% *} != "$expected" ]]; then
        echo "$label $commit tree mismatch. Refetch with tools/fetch-ovis.sh" >&2
        exit 1
    fi
}

fetch_pin() {
    local lock=$1 dest=$2 env_name=$3 label=$4
    local repo= commit= tree_sha256=
    local -a paths=()
    # shellcheck disable=SC1090
    source "$lock"
    if [[ $mode == --verify ]]; then
        if [[ ! -e $dest ]]; then
            echo "Missing $label ($commit). Fetch with tools/fetch-ovis.sh" >&2
            exit 1
        fi
        verify_tree "$dest" "$tree_sha256" "$label" "$commit"
        return 0
    fi
    mkdir -p "$vendor"
    local stage
    stage=$(mktemp -d "$vendor/.fetch.XXXXXXXX")
    stages+=("$stage")
    mkdir "$stage/tree"
    local local_src=${!env_name:-}
    local src=${local_src:-$stage/repo}
    if [[ -z $local_src ]]; then
        git init -q --bare "$src"
        git -C "$src" remote add origin "$repo"
        if ! git -C "$src" fetch -q --depth=1 --filter=blob:none origin "$commit"; then
            echo "Cannot fetch $label $commit. Try $env_name=<local clone> tools/fetch-ovis.sh" >&2
            exit 1
        fi
    fi
    if ! git -C "$src" archive "$commit" "${paths[@]}" | tar -x -C "$stage/tree"; then
        echo "Cannot archive $label $commit. Try $env_name=<local clone> tools/fetch-ovis.sh" >&2
        exit 1
    fi
    verify_tree "$stage/tree" "$tree_sha256" "$label" "$commit"
    if [[ -e $dest ]]; then mv "$dest" "$stage/old"; fi
    mv "$stage/tree" "$dest"
}

fetch_pin pins/ovis.lock "$vendor/ovis" OVIS_SRC "Ovis"
fetch_pin pins/ovis-fork.lock "$vendor/ovis-fork" OVIS_FORK_SRC "Ovis fork"
