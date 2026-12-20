#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == --label && $# -ge 2 ]]; then RELEASE_LABEL=$2; shift 2; fi
if (( $# > 1 )) || [[ ${1:-} == -* ]]; then
    echo 'Usage: tools/package-macos.sh [--label TAG] [OUTPUT_DIRECTORY]' >&2
    exit 2
fi
out=$(realpath -m "${1:-${XDG_CACHE_HOME:-$HOME/.cache}/ovis-world/packages}")
if [[ -n ${OVIS_SRC:-} ]]; then OVIS_SRC=$(realpath "$OVIS_SRC"); fi
if [[ -n ${OVIS_FORK_SRC:-} ]]; then OVIS_FORK_SRC=$(realpath "$OVIS_FORK_SRC"); fi
if [[ -n ${GODOT_BIN:-} ]]; then GODOT_BIN=$(realpath "$GODOT_BIN"); fi
cd "$(dirname "$0")/.."
source tools/package-common.sh
package_start "$out" macos-arm64.zip packaging/macos

package_export macOS "$tmp/export.zip"
unzip -q "$tmp/export.zip" -d "$app"
bundles=("$app"/*.app)
[[ ${#bundles[@]} == 1 && -d ${bundles[0]}/Contents/MacOS ]] || { echo 'Expected one exported .app' >&2; exit 1; }
# Godot finds the companion beside its own executable in Contents/MacOS.
package_companion "$tmp/ovis-world-companion" bun-darwin-arm64
install -m755 "$tmp/ovis-world-companion" "${bundles[0]}/Contents/MacOS/"
package_version "$app/VERSION"
install -m644 "$src/packaging/macos/README.md" "$app/README.txt"
# Keep the bundle's symlinks and executable bits.
(cd "$tmp" && zip -qry "$tmp/release.zip" "$name")
ln -T "$tmp/release.zip" "$archive"
echo "$archive"
