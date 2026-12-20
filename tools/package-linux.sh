#!/usr/bin/env bash
set -euo pipefail
install=false
if [[ ${1:-} == --install ]]; then install=true; shift; fi
if (( $# > 1 )) || [[ ${1:-} == -* ]]; then
    echo 'Usage: [RELEASE_LABEL=<tag>] tools/package-linux.sh [--install] [OUTPUT_DIRECTORY]' >&2
    exit 2
fi
out=$(realpath -m "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/ovis-world/packages}")
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath "$OVIS_SRC"); fi
if [[ -n ${OVIS_FORK_SRC:-} ]]; then OVIS_FORK_SRC=$(realpath "$OVIS_FORK_SRC"); fi
if [[ -n ${GODOT_BIN:-} ]]; then GODOT_BIN=$(realpath "$GODOT_BIN"); fi
cd "$(dirname "$0")/.."
source tools/package-common.sh
package_start "$out" linux-x86_64.tar.gz packaging/linux

package_export Linux "$app/ovis-world.x86_64"
test -s "$app/ovis-world.pck"
package_companion "$app/ovis-world-companion"
package_version "$app/VERSION"
install -m755 "$src/packaging/linux/"{install.sh,ovis-world} "$app/"
install -m644 "$src/packaging/linux/ovis-world.svg" "$app/"
tar -C "$tmp" --owner=0 --group=0 --mtime=@0 -czf "$tmp/release.tar.gz" \
    "$name"/{VERSION,install.sh,ovis-world,ovis-world-companion,ovis-world.pck,ovis-world.svg,ovis-world.x86_64}
ln -T "$tmp/release.tar.gz" "$archive"
echo "$archive"
if $install; then "$app/install.sh"; fi
