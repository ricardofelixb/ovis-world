#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "ovis-world: $1" >&2; exit 1; }
[[ $HOME == /* && $HOME != *[[:cntrl:]]* ]] || fail 'Expected an absolute home directory'
data=${XDG_DATA_HOME:-}
[[ $data == /* ]] || data=$HOME/.local/share
root=$data/ovis-world
bin=$HOME/.local/bin/ovis-world
desktop=$data/applications/ovis-world.desktop
icon=$data/icons/hicolor/scalable/apps/ovis-world.svg
read -r label version < VERSION
[[ $label == game && $version =~ ^[0-9a-f]{40}$ ]] || fail 'Invalid release version'
release=$root/releases/$version

# Public links stay fixed. Only switch current, after the entire release is ready.
for path in "$root" "$root/releases"; do
    [[ ! -L $path ]] || fail "Unexpected link: $path"
done
mkdir -p "$root/releases" "${bin%/*}" "${desktop%/*}" "${icon%/*}"
if [[ -e $root/current || -L $root/current ]]; then
    old=$(readlink "$root/current" || true)
    [[ $old =~ ^releases/[0-9a-f]{40}$ && ! -L $root/$old && -f $root/current/VERSION ]] &&
        grep -Fxq "game ${old#releases/}" "$root/current/VERSION" || fail 'Unrecognized current release'
fi
for path in "$bin" "$desktop" "$icon"; do
    if [[ -e $path || -L $path ]]; then
        [[ -L $path && $(readlink "$path") == "$root/current/${path##*/}" ]] || fail "Already exists: $path"
    fi
done

stage=$(mktemp -d "$root/releases/.install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/app"
install -m755 ovis-world ovis-world.x86_64 ovis-world-companion "$stage/app/"
install -m644 VERSION ovis-world.pck ovis-world.svg "$stage/app/"
# Desktop Exec is not a shell command. Escape quoted arguments, then key-file backslashes.
exe=${bin//\\/\\\\}
exe=${exe//\"/\\\"}
exe=${exe//\$/\\$}
exe=${exe//\`/\\\`}
exe=${exe//\\/\\\\}
exe=${exe//%/%%}
cat > "$stage/app/ovis-world.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Ovis World
Exec="$exe"
Icon=ovis-world
Terminal=false
Categories=Game;
EOF
if [[ -e $release || -L $release ]]; then
    [[ -d $release && ! -L $release ]] && diff -qr --no-dereference "$stage/app" "$release" >/dev/null ||
        fail 'A different installation already occupies this version'
else
    mv -Tn "$stage/app" "$release"
    [[ ! -e $stage/app ]] || fail 'Concurrent installation'
fi
for path in "$bin" "$desktop" "$icon"; do
    if [[ ! -L $path ]]; then ln -sT "$root/current/${path##*/}" "$path"; fi
done
ln -s "releases/$version" "$stage/current"
mv -Tf "$stage/current" "$root/current"
echo "Installed Ovis World $version"
