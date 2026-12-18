#!/usr/bin/env bash
set -euo pipefail
install=false
if [[ ${1:-} == --install ]]; then install=true; shift; fi
if (( $# > 1 )) || [[ ${1:-} == -* ]]; then
    echo 'Usage: tools/package-linux.sh [--install] [OUTPUT_DIRECTORY]' >&2
    exit 2
fi
out=$(realpath -m "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/ovis-world/packages}")
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath "$OVIS_SRC"); fi
if [[ -n ${GODOT_BIN:-} ]]; then GODOT_BIN=$(realpath "$GODOT_BIN"); fi
cd "$(dirname "$0")/.."
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Build on Linux x86_64' >&2; exit 1; }
revision=$(git rev-parse HEAD)
name=ovis-world-$revision
archive=$out/$name-linux-x86_64.tar.gz
if [[ -e $archive || -L $archive ]]; then
    echo 'Archive already exists. Use its install.sh or choose a new output directory.' >&2
    exit 1
fi
mkdir -p "$out"
tmp=$(mktemp -d "$out/.build.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
src=$tmp/src
app=$tmp/$name
mkdir -p "$src" "$app"

# Use the same commit for both binaries, the pins and the release metadata.
git -c filter.lfs.process='git-lfs filter-process' -c filter.lfs.required=true archive "$revision" \
    game assets companion tools/{godot.sh,fetch-ovis.sh,pins} packaging/linux | tar -xf - -C "$src"
# A skipped smudge would otherwise quietly export pointer text instead of art.
git lfs ls-files -l -I 'game/**,assets/**,companion/**' "$revision" |
    while read -r hash _ file; do
        printf '%s  %s\n' "$hash" "$src/$file" | sha256sum --check --status || {
            echo "Missing or damaged LFS object: $file. Run git lfs pull." >&2; exit 1;
        }
    done

source "$src/tools/pins/godot.lock"
mkdir -p "$src/tools/bin" "$tmp/home/.local/share/godot"
ln -s "${GODOT_BIN:-$PWD/tools/bin/$binary}" "$src/tools/bin/$binary"
ln -s "${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates" "$tmp/home/.local/share/godot/"
env -i PATH="$PATH" HOME="$tmp/home" "$src/tools/godot.sh" --headless --quiet --path "$src/game" \
    --export-release Linux "$app/ovis-world.x86_64"
test -s "$app/ovis-world.pck"

"$src/tools/fetch-ovis.sh"
(
    cd "$src/companion"
    bun install --production --frozen-lockfile --ignore-scripts
    bun build --compile --env=disable --no-compile-autoload-dotenv --no-compile-autoload-bunfig \
        src/main.ts --outfile "$app/ovis-world-companion"
)
source "$src/tools/pins/ovis.lock"
printf 'game %s\ncompanion %s\nIPC v1\nOvis %s\n' "$revision" "$revision" "$commit" > "$app/VERSION"
install -m755 "$src/packaging/linux/"{install.sh,ovis-world} "$app/"
install -m644 "$src/packaging/linux/ovis-world.svg" "$app/"
tar -C "$tmp" --owner=0 --group=0 --mtime=@0 -czf "$tmp/release.tar.gz" \
    "$name"/{VERSION,install.sh,ovis-world,ovis-world-companion,ovis-world.pck,ovis-world.svg,ovis-world.x86_64}
ln -T "$tmp/release.tar.gz" "$archive"
echo "$archive"
if $install; then "$app/install.sh"; fi
