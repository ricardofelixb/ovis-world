#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [[ ${1:-} == --snapshot && $# == 1 ]]; then
    snapshot=$tmp/source
    mkdir "$snapshot"
    # Copy tracked and nonignored new inputs, not generated imports or the real index.
    inputs=(.gitattributes game assets companion packaging/linux
        tools/{package-common.sh,package-linux.sh,godot.sh,pins/godot.lock,tests/package-linux.sh})
    {
        git ls-files -z --cached -- "${inputs[@]}"
        git ls-files -z --others --exclude-standard --exclude='*.import' --exclude='*.uid' -- "${inputs[@]}"
    } | while IFS= read -r -d '' path; do
            if [[ -f $path || -L $path ]]; then cp -pP --parents -- "$path" "$snapshot"; fi
        done
    media=$(git lfs env | awk -F= '$1 == "LocalMediaDir" {print substr($0, index($0, "=")+1)}')
    editor=${GODOT_BIN:-$PWD/tools/bin/godot-4.8-stable}
    (
        cd "$snapshot"
        git init -q
        git lfs install --local --skip-repo
        git add .
        # Staging materialized assets creates their objects. Seed remaining pointers locally.
        git lfs ls-files -l | while read -r hash _ _; do
            object=${hash:0:2}/${hash:2:2}/$hash
            if [[ ! -f .git/lfs/objects/$object && -f $media/$object ]]; then
                mkdir -p ".git/lfs/objects/${object%/*}"
                cp --reflink=auto -- "$media/$object" ".git/lfs/objects/$object"
            fi
        done
        git -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Packaging snapshot'
        GODOT_BIN="$editor" bash tools/tests/package-linux.sh
    )
    exit
fi
[[ $# == 0 ]] || { echo 'Usage: tools/tests/package-linux.sh [--snapshot]' >&2; exit 2; }

# Never let a fixture inherit the desktop's config, tokens or install paths.
install_release() {
    env -i PATH=/usr/bin HOME="$home" XDG_DATA_HOME="$data" "${1:-$bundle}/install.sh"
}

home="$tmp/player home"
data="$home/app data"
root=$data/ovis-world
command=$home/.local/bin/ovis-world
desktop=$data/applications/ovis-world.desktop
icon=$data/icons/hicolor/scalable/apps/ovis-world.svg
bundle=$tmp/bundle
mkdir -p "$bundle" "$root/"{local-stt,voice} "$home/.config/ovis-world" "${command%/*}"
printf 'model' > "$root/local-stt/model"
printf 'voice' > "$root/voice/engine"
printf '{}' > "$home/.config/ovis-world/config.json"
cp packaging/linux/{install.sh,ovis-world,ovis-world.svg} "$bundle/"
printf '#!/bin/sh\nprintf "%%s\\n" "$@"\n' > "$bundle/ovis-world.x86_64"
chmod +x "$bundle/ovis-world.x86_64"
# A real binary, so a running copy shows its release in /proc/<pid>/exe.
cp "$(command -v bash)" "$bundle/ovis-world-companion"
touch "$bundle/ovis-world.pck"

fixture() {
    printf 'game %s\ncompanion %s\nIPC v1\n' "$1" "$1" > "$bundle/VERSION"
    printf 'Synthetic licence notice\n' > "$bundle/THIRD_PARTY_NOTICES.txt"
}
first=$(git rev-parse HEAD)
second=$(printf '%040d' 1)
fixture "$first"
printf 'unrelated' > "$command"
if install_release; then echo 'Overwrote an existing command' >&2; exit 1; fi
[[ $(<"$command") == unrelated && ! -L $root/current ]]
rm "$command"
ln -s elsewhere "$root/current"
if install_release; then echo 'Replaced an unrelated symlink' >&2; exit 1; fi
[[ $(readlink "$root/current") == elsewhere ]]
rm "$root/current"
rm "$bundle/THIRD_PARTY_NOTICES.txt"
if install_release; then echo 'Accepted a bundle without notices' >&2; exit 1; fi
[[ ! -L $root/current ]]
fixture "$first"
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

sha() { printf '%040d' "$1"; }
releases() { LC_ALL=C ls -A "$root/releases" | xargs; }
fixture "$(sha 2)"
install_release
[[ $(releases) == "$(sha 1) $(sha 2)" ]]
install_release
[[ $(releases) == "$(sha 1) $(sha 2)" ]] || { echo 'Reinstalling dropped the rollback' >&2; exit 1; }
install_release "$root/releases/$(sha 1)"
[[ $root/releases/$(sha 1) -ef $root/current && $(releases) == "$(sha 1) $(sha 2)" ]]
cmp "$bundle/THIRD_PARTY_NOTICES.txt" "$root/current/THIRD_PARTY_NOTICES.txt"

# A running release and anything that isn't a release folder stay.
upper=$(printf 'A%.0s' {1..40})
mkdir "$root/releases/"{.install.other,notes,"$upper"}
ln -s "$root/voice" "$root/releases/$(sha 9)"
kept="$(sha 9) $upper notes"
coproc "$root/releases/$(sha 2)/ovis-world-companion" -c 'echo up; read -r _'
running=$COPROC_PID
read -r _ <&"${COPROC[0]}"
for n in 3 4; do fixture "$(sha "$n")"; install_release; done
[[ $(releases) == ".install.other $(sha 2) $(sha 3) $(sha 4) $kept" ]]
echo >&"${COPROC[1]}"
wait "$running"

# The switch already happened, so a folder that can't be deleted is only a warning.
chmod 500 "$root/releases/$(sha 3)"
fixture "$(sha 5)"
warning=$(install_release 2>&1 >/dev/null)
[[ $warning == *"ovis-world: Couldn't delete $root/releases/$(sha 3)"* ]]
[[ $(releases) == ".install.other $(sha 3) $(sha 4) $(sha 5) $kept" ]]
chmod 700 "$root/releases/$(sha 3)"

# Parallel installs take turns: each succeeds and the last two stay.
pids=()
for n in 6 7 8; do
    cp -r "$bundle" "$tmp/bundle$n"
    bundle=$tmp/bundle$n fixture "$(sha "$n")"
    install_release "$tmp/bundle$n" & pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
[[ $(releases | tr ' ' '\n' | grep -c '^0*[678]$') == 2 && -x $root/current/install.sh ]]
[[ $(releases) != *"$(sha 5)"* && $(<"$root/voice/engine") == voice ]]
[[ $(<"$root/local-stt/model") == model && $(<"$home/.config/ovis-world/config.json") == '{}' ]]
[[ ! -e $home/.config/autostart ]]

# Only HEAD's own release may stand in for a build, not a link to an older one or a linked installer.
for n in 4 5; do fixture "$(sha "$n")"; install_release; done
refuse_reuse() {
    if env -i PATH=/usr/bin HOME="$home" XDG_DATA_HOME="$data" GODOT_BIN=/usr/bin/false \
        tools/package-linux.sh --install; then echo "Reused $1" >&2; exit 1; fi
    [[ $root/releases/$(sha 5) -ef $root/current ]]
}
ln -s "$(sha 4)" "$root/releases/$first"
refuse_reuse 'a linked release'
rm "$root/releases/$first"
mkdir "$root/releases/$first"
printf 'game %s\n' "$first" > "$root/releases/$first/VERSION"
ln -s /usr/bin/true "$root/releases/$first/install.sh"
refuse_reuse 'a linked installer'
echo 'Install, upgrade, pruning, collision and launcher checks passed'

# Build from committed sources, then run from an empty directory without Bun.
home=$tmp/player
data=$home/.local/share
mkdir -p "$home" "$tmp/path"
for tool in readlink cat; do ln -s "$(command -v "$tool")" "$tmp/path/"; done
bun=$(bun -e 'console.log(process.execPath)')
templates=${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates
bun_cache=$(bun pm --cwd companion cache)
package() {
    mkdir -p "$1/.local/share/godot"
    ln -sfn "$templates" "$1/.local/share/godot/export_templates"
    env -i HOME="$1" PATH="${bun%/*}:/usr/bin" \
        GODOT_BIN="${GODOT_BIN:-$PWD/tools/bin/godot-4.8-stable}" BUN_INSTALL_CACHE_DIR="$bun_cache" \
        PACKAGING_CANARY=synthetic-packaging-canary tools/package-linux.sh --install "${@:2}"
}
package "$home" "$tmp/dist" & building=$!
trap 'wait "$building" || true; rm -rf "$tmp"' EXIT

# Without an output directory, ignore a cached archive, leave none and reuse an installed commit.
packages=$tmp/cached/.cache/ovis-world/packages
installed=$tmp/cached/.local/share/ovis-world/releases/$first
mkdir -p "$packages"
printf 'old' > "$packages/ovis-world-$first-linux-x86_64.tar.gz"
package "$tmp/cached"
built=$(stat -c %i "$installed")
package "$tmp/cached"
[[ $(stat -c %i "$installed") == "$built" && $installed -ef $tmp/cached/.local/share/ovis-world/current ]]
[[ $(find "$tmp/cached/.cache/ovis-world" -type f -printf '%f:%s ') == "ovis-world-$first-linux-x86_64.tar.gz:3 " ]]
wait "$building"
archive=$tmp/dist/ovis-world-$first-linux-x86_64.tar.gz
notices=$tmp/expected-notices
{
    printf 'Ghostty VT\n\n'
    git show "$first:companion/vendor/ghostty-wasm/LICENSE.ghostty"
    printf '\nGhostty WASM wrapper\n\n'
    git show "$first:companion/vendor/ghostty-wasm/LICENSE.ovis"
} > "$notices"
cd "$tmp"
mkdir unpacked
tar -xzf "$archive" -C unpacked
bundle=$tmp/unpacked/ovis-world-$first
[[ $(ls -A "$bundle" | LC_ALL=C sort | xargs) == 'THIRD_PARTY_NOTICES.txt VERSION install.sh ovis-world ovis-world-companion ovis-world.pck ovis-world.svg ovis-world.x86_64' ]]
if grep -aFq synthetic-packaging-canary "$bundle"/*; then echo 'Leaked build environment' >&2; exit 1; fi
command=$home/.local/bin/ovis-world
cmp "$notices" "$bundle/THIRD_PARTY_NOTICES.txt"
cmp "$notices" "$data/ovis-world/current/THIRD_PARTY_NOTICES.txt"
expected=$(printf 'game %s\ncompanion %s\nIPC v1' "$first" "$first")
[[ $(env -i HOME="$home" PATH="$tmp/path" "$command" --version) == "$expected" ]]
printf '%s\n' "$expected"
python3 - "$home" "$tmp/path" "$command" <<'PY'
import subprocess, sys, time
from pathlib import Path
home, path, command = sys.argv[1:]
companion = Path(command).resolve().with_name('ovis-world-companion')
with subprocess.Popen([command, '--headless', '--max-fps', '30', '--quit-after', '210'],
                      env={'HOME': home, 'PATH': path, 'HC_SOCKET': str(Path(home, 'missing-hc.sock'))},
                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as game:
    try:
        children = Path(f'/proc/{game.pid}/task/{game.pid}/children')
        deadline = time.monotonic() + 5
        while game.poll() is None and time.monotonic() < deadline:
            child = next((Path('/proc', pid, 'exe') for pid in children.read_text().split()
                          if Path('/proc', pid, 'exe').resolve() == companion), None)
            if child: break
            time.sleep(.05)
        else: raise AssertionError('No packaged companion')
        # An unclaimed IPC server expires in five seconds. Require the same process past that deadline.
        time.sleep(5.5)
        assert child.resolve() == companion, 'Companion did not sustain the IPC link'
        output, _ = game.communicate(timeout=10)
        assert game.returncode == 0 and b'ERROR:' not in output, 'Headless game failed'
        assert b'OVIS_WORLD_IPC' not in output, 'Private bootstrap appeared in logs'
        deadline = time.monotonic() + 1.5
        while child.exists() and time.monotonic() < deadline: time.sleep(.02)
        assert not child.exists(), 'Companion outlived the game'
    finally:
        if game.poll() is None: game.kill()
print('Headless game and companion IPC lifecycle passed without Bun on PATH')
PY
