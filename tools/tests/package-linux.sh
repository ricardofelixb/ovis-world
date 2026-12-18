#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Never let a fixture inherit the desktop's config, tokens or install paths.
install_release() {
    env -i PATH=/usr/bin HOME="$home" XDG_DATA_HOME="$data" "$bundle/install.sh"
}

home="$tmp/player home"
data="$home/app data"
root=$data/ovis-world
command=$home/.local/bin/ovis-world
desktop=$data/applications/ovis-world.desktop
icon=$data/icons/hicolor/scalable/apps/ovis-world.svg
bundle=$tmp/bundle
mkdir -p "$bundle" "$root/local-stt" "$home/.config/ovis-world" "${command%/*}"
printf 'model' > "$root/local-stt/model"
printf '{}' > "$home/.config/ovis-world/config.json"
cp packaging/linux/{install.sh,ovis-world,ovis-world.svg} "$bundle/"
printf '#!/bin/sh\nprintf "%%s\\n" "$@"\n' > "$bundle/ovis-world.x86_64"
chmod +x "$bundle/ovis-world.x86_64"
cp "$bundle/ovis-world.x86_64" "$bundle/ovis-world-companion"
touch "$bundle/ovis-world.pck"

fixture() {
    printf 'game %s\ncompanion %s\nIPC v1\nOvis %s\n' "$1" "$1" "$1" > "$bundle/VERSION"
}
first=$(git rev-parse HEAD)
second=$(git rev-parse HEAD^)
fixture "$first"
printf 'unrelated' > "$command"
if install_release; then echo 'Overwrote an existing command' >&2; exit 1; fi
[[ $(<"$command") == unrelated && ! -L $root/current ]]
rm "$command"
ln -s elsewhere "$root/current"
if install_release; then echo 'Replaced an unrelated symlink' >&2; exit 1; fi
[[ $(readlink "$root/current") == elsewhere ]]
rm "$root/current"
install_release
install_release
[[ $root/releases/$first -ef $root/current && $icon -ef $root/current/ovis-world.svg ]]
desktop-file-validate "$desktop"
grep -Fxq 'Name=Ovis World' "$desktop"
grep -Fxq "Exec=\"$command\"" "$desktop"
grep -Fxq 'Icon=ovis-world' "$desktop"
[[ $("$command" --version) == "$(<"$bundle/VERSION")" ]]
[[ $("$command" --windowed 'two words' '*') == $'--windowed\ntwo words\n*' ]]
fixture "$second"
install_release
[[ $root/releases/$second -ef $root/current && -d $root/releases/$first ]]
[[ $("$command" --version) == "$(<"$bundle/VERSION")" ]]
[[ $(<"$root/local-stt/model") == model && $(<"$home/.config/ovis-world/config.json") == '{}' ]]
[[ ! -e $home/.config/autostart ]]
echo 'Install, upgrade, collision and launcher checks passed'
