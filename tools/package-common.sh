# Release steps shared by tools/package-{linux,macos,windows}.sh. Source from the repository root.
# Sets revision, name, archive, tmp, src and app. RELEASE_LABEL names a tagged build instead of the commit.

# package_start OUTPUT_DIRECTORY ARCHIVE_SUFFIX PACKAGING_DIRECTORY
package_start() {
    [[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Build on Linux x86_64' >&2; exit 1; }
    if [[ -n ${RELEASE_LABEL:-} && ! $RELEASE_LABEL =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        echo 'RELEASE_LABEL may use only letters, digits, dot, dash and underscore' >&2
        exit 2
    fi
    revision=$(git rev-parse HEAD)
    name=ovis-world-${RELEASE_LABEL:-$revision}
    archive=$1/$name-$2
    if [[ -e $archive || -L $archive ]]; then
        echo 'Archive already exists. Choose a new output directory.' >&2
        exit 1
    fi
    mkdir -p "$1"
    tmp=$(mktemp -d "$1/.build.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    src=$tmp/src
    app=$tmp/$name
    mkdir -p "$src" "$app"

    # Use the same commit for both binaries, the pins and the release metadata.
    git -c filter.lfs.process='git-lfs filter-process' -c filter.lfs.required=true archive "$revision" \
        game assets companion tools/{godot.sh,pins/godot.lock} "$3" | tar -xf - -C "$src"
    if [[ ${RELEASE_LABEL:-} =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
        expected=${BASH_REMATCH[1]}
        embedded=$(sed -nE 's/^const VERSION := "([^"]+)".*$/\1/p' "$src/game/core/settings/updates.gd" | head -n1)
        if [[ $embedded != "$expected" ]]; then
            echo "Embedded game version ($embedded) does not match RELEASE_LABEL ($RELEASE_LABEL)." >&2
            exit 1
        fi
    fi
    # A skipped smudge would otherwise quietly export pointer text instead of art.
    git lfs ls-files -l -I 'game/**,assets/**,companion/**' "$revision" |
        while read -r hash _ file; do
            printf '%s  %s\n' "$hash" "$src/$file" | sha256sum --check --status || {
                echo "Missing or damaged LFS object: $file. Run git lfs pull." >&2; exit 1;
            }
        done
}

# package_export PRESET OUTPUT_FILE
package_export() {
    (
        source "$src/tools/pins/godot.lock"
        mkdir -p "$src/tools/bin" "$tmp/home/.local/share/godot"
        ln -s "${GODOT_BIN:-$PWD/tools/bin/$binary}" "$src/tools/bin/$binary"
        ln -s "${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates" "$tmp/home/.local/share/godot/"
    )
    env -i PATH="$PATH" HOME="$tmp/home" "$src/tools/godot.sh" --headless --quiet --path "$src/game" \
        --export-release "$1" "$2"
}

# package_companion OUTPUT_FILE [BUN_TARGET]
package_companion() {
    (
        cd "$src/companion"
        bun install --production --frozen-lockfile --ignore-scripts
        bun build --compile ${2:+--target="$2"} --env=disable --no-compile-autoload-dotenv \
            --no-compile-autoload-bunfig src/main.ts --outfile "$1"
    )
}

# package_version OUTPUT_FILE
package_version() {
    printf 'game %s\ncompanion %s\nIPC v1\n' "$revision" "$revision" > "$1"
    local notices=${1%/*}/THIRD_PARTY_NOTICES.txt
    local engine=$src/companion/vendor/ghostty-wasm
    test -s "$engine/LICENSE.ghostty" && test -s "$engine/LICENSE.ovis" || {
        echo 'Missing Ghostty or wrapper MIT notice' >&2
        return 1
    }
    {
        printf 'Ghostty VT\n\n'
        cat "$engine/LICENSE.ghostty"
        printf '\nGhostty WASM wrapper\n\n'
        cat "$engine/LICENSE.ovis"
    } > "$notices"
}
