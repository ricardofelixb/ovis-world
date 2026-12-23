#!/usr/bin/env bash
set -euo pipefail
install=false
if [[ ${1:-} == --install ]]; then install=true; shift; fi
if (( $# > 1 )) || [[ ${1:-} == -* ]]; then
    echo 'Usage: [RELEASE_LABEL=<tag>] tools/package-linux.sh [--install] [OUTPUT_DIRECTORY]' >&2
    exit 2
fi
cache=${XDG_CACHE_HOME:-$HOME/.cache}/ovis-world
archived=true
if $install && [[ -z ${1:-} ]]; then archived=false; fi
# Without an archive, build beside the packages folder so a cached one doesn't stop the build.
if $archived; then out=${1:-$cache/packages}; else out=$cache/build; fi
out=$(realpath -m "$out")
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath "$OVIS_SRC"); fi
if [[ -n ${GODOT_BIN:-} ]]; then GODOT_BIN=$(realpath "$GODOT_BIN"); fi
cd "$(dirname "$0")/.."
if ! $archived; then
    # Builds aren't byte reproducible, and install.sh refuses different content for an installed commit.
    data=${XDG_DATA_HOME:-}
    [[ $data == /* ]] || data=$HOME/.local/share
    root=$data/ovis-world
    head=$(git rev-parse HEAD)
    installed=$root/releases/$head
    # Anything but HEAD's own release goes on to the build, which install.sh then refuses.
    if [[ ! -L $root && ! -L $root/releases && ! -L $installed && ! -L $installed/install.sh &&
        -f $installed/install.sh && -x $installed/install.sh ]] &&
        grep -Fxq "game $head" "$installed/VERSION"; then
        exec "$installed/install.sh"
    fi
fi
source tools/package-common.sh
package_start "$out" linux-x86_64.tar.gz packaging/linux

package_export Linux "$app/ovis-world.x86_64"
test -s "$app/ovis-world.pck"
package_companion "$app/ovis-world-companion"
package_version "$app/VERSION"
install -m755 "$src/packaging/linux/"{install.sh,ovis-world} "$app/"
install -m644 "$src/packaging/linux/ovis-world.svg" "$app/"
if $archived; then
    tar -C "$tmp" --owner=0 --group=0 --mtime=@0 -czf "$tmp/release.tar.gz" \
        "$name"/{VERSION,install.sh,ovis-world,ovis-world-companion,ovis-world.pck,ovis-world.svg,ovis-world.x86_64}
    ln -T "$tmp/release.tar.gz" "$archive"
    echo "$archive"
fi
if $install; then "$app/install.sh"; fi
