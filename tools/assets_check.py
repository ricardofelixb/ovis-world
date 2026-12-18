"""Gate source assets and exported stats without opening Blender or Godot."""
import json
import subprocess
import sys
from collections import Counter
from pathlib import Path

import yaml

IMAGES = {'.png', '.jpg', '.jpeg', '.webp', '.exr', '.hdr', '.tga', '.bmp', '.tif', '.tiff'}


def asset_files():
    for root in (Path('art'), Path('assets')):
        for path in root.rglob('*'):
            if path.is_file():
                yield path


def check_size(name, size, limit):
    width, height = size
    if any(type(n) is not int or not 0 < n <= limit for n in (width, height)):
        raise ValueError(f'textures: {name} is {width}x{height}, limit {limit}')


def check_budgets(paths):
    budgets = yaml.safe_load(Path('art/budgets.yaml').read_text())
    totals = Counter()
    for path in paths:
        try:
            if path.suffix.lower() in IMAGES:
                dimensions = subprocess.check_output(['magick', 'identify', '-ping', '-format', '%w %h', path])
                check_size(path.name, map(int, dimensions.split()), 2048)
            if path.suffix.lower() != '.glb':
                continue
            stats = json.loads(path.with_suffix('.json').read_text())
            kind = stats['asset_class']
            limits = budgets[kind]
            for key in ('tris', 'materials', 'bones', 'shape_keys'):
                value = stats[key]
                if type(value) is not int or not 0 <= value <= limits[key]:
                    raise ValueError(f'{key}: {value}, limit {limits[key]}')
            if not isinstance(stats['textures'], list):
                raise ValueError('textures must be a list')
            for texture in stats['textures']:
                check_size(texture['name'], texture['size'], limits['textures'])
            if 'total' in limits and path != Path('assets/samples/sample_desk.glb'):
                totals[kind] += stats['tris']
                if totals[kind] > limits['total']:
                    raise ValueError(f"{kind} total tris: {totals[kind]}, limit {limits['total']}")
        except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
            raise ValueError(f'{path}: {error}') from error


if __name__ == '__main__':
    try:
        if sys.argv[1:] not in ([], ['--budgets']):
            raise ValueError('Usage: tools/assets-check.sh [--budgets]')
        check_budgets(sorted(asset_files()))
    except (OSError, ValueError, yaml.YAMLError) as error:
        sys.exit(str(error))
