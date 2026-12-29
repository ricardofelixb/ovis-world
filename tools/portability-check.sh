#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 || ( $# == 1 && $1 == --exports ) ]] || { echo 'Usage: tools/portability-check.sh [--exports]' >&2; exit 1; }
python3 - "$@" <<'PY'
import configparser
from pathlib import Path
import re
import sys

errors = []
exports = configparser.ConfigParser(interpolation=None)
exports.read('game/export_presets.cfg')
platforms = set()
for index in range(len(exports)):
    section = f'preset.{index}'
    if section not in exports:
        break
    preset = exports[section]
    if all(preset.get(key, '').strip('"') for key in ('name', 'export_path')):
        platforms.add(preset.get('platform', '').strip('"'))
for platform in ['Linux', 'Windows Desktop', 'macOS']:
    if platform not in platforms:
        errors.append(f'export preset: {platform}')
project = configparser.ConfigParser(interpolation=None)
project.read_string('[header]\n' + Path('game/project.godot').read_text())
for family in ['s3tc_bptc', 'etc2_astc']:
    key = 'textures/vram_compression/import_' + family
    if project.get('rendering', key, fallback='') != 'true':
        errors.append(f'texture import: {key}')

native = re.compile(r'''\b(?:
    (?:process|os|Bun)\.platform | node:os |
    OS\.(?:get_name|get_distribution_name|get_executable_path|execute|execute_with_pipe|create_process) |
    OS\.has_feature\(\s*["'](?:linux|windows|macos|bsd|x11|wayland) |
    (?:env\.|get_environment\(["'])(?:XDG_\w+|APPDATA|LOCALAPPDATA)
)\b''', re.I | re.X)
# /root/... in a node lookup is a Godot scene path, not a host filename.
bad_resource = re.compile(r'''res://(?:/|[A-Za-z]:|[^"'\n]*\\)''')
host_path = re.compile(r'''["'](?:[A-Za-z]:[/\\]|\\\\|/(?!root/))''')
# In scripts, other absolute paths are remote terminal paths or UI text, not game files.
file_api = re.compile(r'\b(?:preload|load\w*|save\w*|ResourceLoader|ResourceSaver|FileAccess|DirAccess)\b')
sources = {'.ts', '.tsx', '.js', '.mjs', '.cjs', '.gd', '.tscn', '.tres', '.godot',
           '.gdshader', '.import', '.gdextension'}
if '--exports' not in sys.argv:
    for base in [Path('game'), Path('companion/src')]:
        for file in base.rglob('*'):
            if '.godot' in file.parts or file.suffix not in sources:
                continue
            platform = base / 'platform' in file.parents
            for number, line in enumerate(file.read_text().splitlines(), 1):
                if line.lstrip().startswith(('#', '//', ';')):
                    continue
                if not platform and native.search(line):
                    errors.append(f'OS-specific code outside platform: {file}:{number}')
                if base.name == 'game' and (bad_resource.search(line) or host_path.search(line) and (
                        file.suffix != '.gd' or file_api.search(line))):
                    errors.append(f'nonportable resource path: {file}:{number}')
for error in errors:
    print(error, file=sys.stderr)
sys.exit(int(bool(errors)))
PY
[[ $# == 0 ]] || exit 0

status=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ $(uname -s) == Linux ]]; then
    result=0
    tools/godot.sh --headless --path game --rendering-driver d3d12 --quit >"$tmp/driver" 2>&1 || result=$?
    if [[ $result != 1 ]] || ! grep -Fq "Unknown rendering driver 'd3d12'" "$tmp/driver"; then
        echo 'Linux: expected graceful d3d12 rejection' >&2
        status=1
    fi
fi
for target in linux-x64 windows-x64 darwin-arm64; do
    if ! bun build --compile --target="bun-$target" companion/src/main.ts --outfile "$tmp/$target"; then
        echo "companion cross build: $target" >&2
        status=1
    fi
done
exit "$status"
