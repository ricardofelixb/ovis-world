#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import configparser
from pathlib import Path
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
for error in errors:
    print(error, file=sys.stderr)
sys.exit(int(bool(errors)))
PY
