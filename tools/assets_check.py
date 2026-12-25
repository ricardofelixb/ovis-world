"""Gate source assets and exported stats with Python 3.11+, PyYAML, Git LFS and ImageMagick 7."""
import hashlib
import json
import os
import re
import subprocess
import sys
from collections import Counter, defaultdict
from collections.abc import Iterable, Iterator
from datetime import date
from pathlib import Path
from urllib.parse import urlsplit

import yaml

IMAGES = {'.png', '.jpg', '.jpeg', '.webp', '.exr', '.hdr', '.tga', '.bmp', '.tif', '.tiff'}
MEDIA = IMAGES | {'.wav', '.ogg', '.flac', '.mp3', '.ttf', '.otf', '.woff', '.woff2'}
GODOT_TEXT = {'.gd', '.gdshader', '.tscn', '.tres', '.godot', '.gdshaderinc'}
KITS = ('game/decor/', 'game/characters/')
# Code and documentation are not assets. Do not exempt entire kit directories.
METADATA = {'assets/PROVENANCE.yaml', 'assets/ATTRIBUTION.md', 'art/budgets.yaml',
            'art/pipeline/blender.version', 'art/finishes/SHA256SUMS', 'art/finishes/MANIFEST.md',
            'art/audio/meridian/README.md', 'art/botany/README.md', 'art/cast/README.md',
            'art/cast/check.sh', 'art/district/README.md'}


def referenced_assets() -> Iterator[Path]:
    # Follow literal res:// and relative paths through scenes, scripts and materials.
    sources = [p for p in Path('game').rglob('*') if p.suffix in GODOT_TEXT
               and not str(p).startswith((*KITS, 'game/tests/', 'game/test_fixtures/', 'game/.godot/'))]
    seen = set()
    while sources:
        source = sources.pop()
        if source in seen:
            continue
        seen.add(source)
        for ref in re.findall(r'''["']([^"'\n]+\.[\w]+)["']''', source.read_text()):
            path = Path('game') / ref[6:] if ref.startswith('res://') else source.parent / ref
            path = Path(os.path.normpath(path))
            if not str(path).startswith(KITS) or not path.is_file():
                continue
            if path.suffix in GODOT_TEXT:
                sources.append(path)
            else:
                yield path


def asset_files() -> Iterator[Path]:
    yield from referenced_assets()
    for path in Path('game/core/audio').rglob('*'):
        if path.suffix.lower() in MEDIA:
            yield path
    for root in (Path('art'), Path('assets')):
        for path in root.rglob('*'):
            if not path.is_file() or str(path) in METADATA:
                continue
            if root.name == 'art' and path.suffix in {'.gd', '.py'}:
                continue
            yield path


def check_size(name: str, size: Iterable[int], limit: int) -> None:
    width, height = size
    if any(type(n) is not int or not 0 < n <= limit for n in (width, height)):
        raise ValueError(f'textures: {name} is {width}x{height}, limit {limit}')


def model_stats(path: Path, entry: dict, budgets: dict) -> dict | None:
    if path.suffix.lower() == '.glb':
        stats = json.loads(path.with_suffix('.json').read_text())
        if not isinstance(stats, dict):
            raise ValueError('expected a JSON object in the stats sidecar')
        return stats
    kind = entry.get('asset_class', 'architecture')
    if path.suffix.lower() in IMAGES:
        dimensions = subprocess.check_output(['magick', 'identify', '-ping', '-format', '%w %h', path])
        check_size(path.name, map(int, dimensions.split()), budgets[kind]['textures'])
    elif path.suffix == '.res':
        if 'size' in entry:
            check_size(path.name, entry['size'], budgets[kind]['textures'])
        else:
            # Procedural plants are single-surface static meshes.
            return dict(asset_class=kind, tris=entry['tris'], materials=1, bones=0, shape_keys=0, textures=[])
    return None


def check_model(stats: dict, limits: dict) -> None:
    for key in ('tris', 'materials', 'bones', 'shape_keys'):
        value = stats[key]
        if type(value) is not int or not 0 <= value <= limits[key]:
            raise ValueError(f'{key}: {value}, limit {limits[key]}')
    if not isinstance(stats['textures'], list):
        raise ValueError('textures must be a list')
    for texture in stats['textures']:
        check_size(texture['name'], texture['size'], limits['textures'])


def _asset_world(path: Path, worlds_dir: Path = Path('game/worlds')) -> str | None:
    if (
        len(path.parts) >= 3
        and path.parts[0] == 'assets'
        and path.parts[1] != 'shared'
        and (worlds_dir / path.parts[1]).is_dir()
    ):
        return path.parts[1]
    return None


def check_budgets(paths: list[Path], entries: dict, worlds_dir: Path = Path('game/worlds')) -> None:
    budgets = yaml.safe_load(Path('art/budgets.yaml').read_text())
    shared_totals: Counter[str] = Counter()
    world_totals: dict[str, Counter[str]] = defaultdict(Counter)
    limit_by_kind: dict[str, int] = {}
    for path in paths:
        try:
            stats = model_stats(path, entries.get(str(path), {}), budgets)
            if stats is None:
                continue
            kind = stats['asset_class']
            limits = budgets[kind]
            check_model(stats, limits)
            if 'total' in limits and path != Path('assets/samples/sample_desk.glb'):
                limit_by_kind[kind] = limits['total']
                world = _asset_world(path, worlds_dir)
                if world is None:
                    shared_totals[kind] += stats['tris']
                else:
                    world_totals[kind][world] += stats['tris']
        except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
            raise ValueError(f'{path}: {error}') from error
    for kind, limit in limit_by_kind.items():
        if shared_totals[kind] > limit:
            raise ValueError(f'{kind} shared total tris: {shared_totals[kind]}, limit {limit}')
        for world, tris in sorted(world_totals[kind].items()):
            combined = tris + shared_totals[kind]
            if combined > limit:
                raise ValueError(f'{kind} ({world}) total tris: {combined}, limit {limit}')


def check_credit(path: Path, entry: dict) -> None:
    if entry.get('original') is True and 'licence' not in entry:
        return
    licence = entry.get('licence')
    if path.suffix.lower() in {'.ogg', '.wav'} and licence != 'CC0':
        raise ValueError('audio must be original or CC0')
    if licence not in ('CC0', 'OFL-1.1', 'MIT', 'CC-BY-4.0'):
        raise ValueError(f'licence {licence} not allowed')
    # A .res that declares its pixel size is a packed texture.
    if path.suffix.lower() not in MEDIA and not (path.suffix == '.res' and 'size' in entry):
        raise ValueError('only textures, HDRIs, sounds and fonts may be third-party')
    for key in ('source', 'author'):
        if not isinstance(entry.get(key), str) or not entry[key].strip():
            raise ValueError(f'missing {key}')
    url = urlsplit(entry['source'])
    if url.scheme not in ('http', 'https') or not url.hostname:
        raise ValueError('invalid source URL')
    try:
        date.fromisoformat(str(entry['retrieved']))
    except ValueError as error:
        raise ValueError('invalid retrieved date') from error
    if licence == 'CC-BY-4.0':
        credit = entry.get('attribution', '').strip()
        if not credit or credit not in Path('assets/ATTRIBUTION.md').read_text():
            raise ValueError('missing attribution in assets/ATTRIBUTION.md')


def check_lfs(paths: list[Path]) -> None:
    # A matching attribute alone doesn't convert a binary already in the index.
    roots = ['art', 'assets', 'game/decor', 'game/characters', 'game/core/audio']
    tracked = subprocess.check_output(['git', 'ls-files', '-z', '--', *roots], text=True)
    indexed = set(tracked.split('\0'))
    include = ','.join(f'{root}/**' for root in roots)
    files = subprocess.check_output(['git', 'lfs', 'ls-files', '--json', '--include', include])
    pointers = {item['name'] for item in json.loads(files)['files'] or []}
    for path in paths:
        attr = subprocess.check_output(['git', 'check-attr', 'filter', '--', path])
        if not attr.endswith(b': lfs\n'):
            raise ValueError(f'{path}: missing Git LFS filter')
        if str(path) in indexed and str(path) not in pointers:
            raise ValueError(f'{path}: missing Git LFS pointer, run git add --renormalize')


def check_provenance(paths: list[Path], entries: dict) -> None:
    binaries = []
    for path in paths:
        try:
            entry = entries.get(str(path))
            if not isinstance(entry, dict):
                raise ValueError('unlisted in assets/PROVENANCE.yaml')
            check_credit(path, entry)
            with path.open('rb') as file:
                if hashlib.file_digest(file, 'sha256').hexdigest() != entry.get('sha256'):
                    raise ValueError('sha256 mismatch')
            if path.suffix.lower() in MEDIA | {'.glb', '.blend', '.lmbake'} or (
                    path.suffix == '.res' and not str(path).startswith(KITS)):
                binaries.append(path)
        except (ValueError, KeyError, TypeError, OSError) as error:
            raise ValueError(f'{path}: {error}') from error
    check_lfs(binaries)
    for name in entries:
        if not name.startswith(KITS) and not Path(name).is_file():
            raise ValueError(f'{name}: missing asset')


if __name__ == '__main__':
    try:
        if sys.argv[1:] not in ([], ['--budgets'], ['--provenance']):
            raise ValueError('Usage: tools/assets-check.sh [--budgets|--provenance]')
        entries = yaml.safe_load(Path('assets/PROVENANCE.yaml').read_text())
        paths = sorted(set(asset_files()))
        if '--budgets' not in sys.argv:
            check_provenance(paths, entries)
        if '--provenance' not in sys.argv:
            check_budgets(paths, entries)
    except (OSError, ValueError, TypeError, AttributeError, yaml.YAMLError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
