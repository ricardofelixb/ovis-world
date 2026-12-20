#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == --label && $# -ge 2 ]]; then RELEASE_LABEL=$2; shift 2; fi
if (( $# > 1 )) || [[ ${1:-} == -* ]]; then
    echo 'Usage: tools/package-windows.sh [--label TAG] [OUTPUT_DIRECTORY]' >&2
    exit 2
fi
out=$(realpath -m "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/ovis-world/packages}")
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath "$OVIS_SRC"); fi
if [[ -n ${OVIS_FORK_SRC:-} ]]; then OVIS_FORK_SRC=$(realpath "$OVIS_FORK_SRC"); fi
if [[ -n ${GODOT_BIN:-} ]]; then GODOT_BIN=$(realpath "$GODOT_BIN"); fi
cd "$(dirname "$0")/.."
source tools/package-common.sh
package_start "$out" windows-x86_64.zip packaging/windows

package_export Windows "$app/ovis-world.exe"
test -s "$app/ovis-world.pck"
package_companion "$app/ovis-world-companion.exe" bun-windows-x64
package_version "$app/VERSION"
install -m644 "$src/packaging/windows/README.md" "$app/README.txt"
(cd "$tmp" && zip -qr "$tmp/release.zip" "$name")
ln -T "$tmp/release.zip" "$archive"
echo "$archive"
