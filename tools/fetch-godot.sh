#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source pins/godot.lock
if [[ $# -gt 1 || ( $# == 1 && $1 != --verify ) ]]; then
    echo 'Usage: tools/fetch-godot.sh [--verify]' >&2
    exit 2
fi
mkdir -p bin
cd bin
stage=$(mktemp -d .fetch.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

verify() {
    printf '%s  %s\n' "$1" "$2" | sha256sum --check
}

fetch() {
    local url=$1 digest=$2 file=${1##*/}
    if [[ -f $file ]]; then
        verify "$digest" "$file"
    else
        curl -fsSL --retry 3 "$url" -o "$stage/$file"
        verify "$digest" "$stage/$file"
        mv "$stage/$file" "$file"
    fi
}

fetch "$editor_url" "$editor_sha256"
fetch "$templates_url" "$templates_sha256"
if [[ -f $binary && ${1:-} == --verify ]]; then
    verify "$binary_sha256" "$binary"
else
    archive=${editor_url##*/}
    unzip -p "$archive" "${archive%.zip}" > "$stage/$binary"
    verify "$binary_sha256" "$stage/$binary"
    chmod +x "$stage/$binary"
    mv "$stage/$binary" "$binary"
fi
