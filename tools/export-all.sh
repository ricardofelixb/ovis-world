#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case ${1:---check} in
    --check|--write) ;;
    *) echo 'Usage: tools/export-all.sh [--check|--write]' >&2; exit 2 ;;
esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
shopt -s globstar nullglob
sources=(art/**/*.blend)
((${#sources[@]})) || { echo 'No .blend sources in art/' >&2; exit 1; }
for source in "${sources[@]}"; do
    path=${source#art/}
    base=assets/${path%.blend}
    # Parallel tangent generation can round the same skinned vertex differently between runs.
    blender --background --threads 1 --factory-startup --disable-autoexec "$source" --python-exit-code 1 \
        --python art/pipeline/export_glb.py --python art/pipeline/lightmap_uv.py -- --out "$tmp/$base.glb"
    for ext in glb json; do
        if [[ ${1:-} == --write ]]; then
            install -Dm644 "$tmp/$base.$ext" "$base.$ext"
        else
            cmp "$base.$ext" "$tmp/$base.$ext"
            # Git compares the LFS pointer. cmp above compares the actual bytes.
            if ! git cat-file -e "HEAD:$base.$ext" || ! git diff --quiet HEAD -- "$base.$ext"; then
                echo "$base.$ext: export differs from the committed file" >&2
                exit 1
            fi
        fi
    done
done
