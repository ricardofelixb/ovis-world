"""Exercise the public gates without editing the working tree."""
import hashlib
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]


class AssetGate(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for directory in ['art', 'assets', 'tools', 'game']:
            (self.root / directory).mkdir()
        for pattern in ('tools/assets*', 'art/budgets.yaml', 'assets/*.yaml', 'assets/*.md', '.gitattributes'):
            for path in ROOT.glob(pattern):
                shutil.copy(path, self.root / path.relative_to(ROOT))
        for directory in ['art/samples', 'assets/samples']:
            shutil.copytree(ROOT / directory, self.root / directory)
        # Only the sample assets were copied into this isolated repository.
        manifest = self.root / 'assets/PROVENANCE.yaml'
        entries = yaml.safe_load(manifest.read_text())
        manifest.write_text(yaml.safe_dump({p: e for p, e in entries.items() if (self.root / p).is_file()}))
        self.desk = self.root / 'assets/samples/sample_desk.json'
        subprocess.run(['git', 'init', '-q'], cwd=self.root, check=True)

    def check(self, mode, *errors):
        run = subprocess.run(['tools/assets-check.sh', mode], cwd=self.root, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(run.returncode, int(bool(errors)), run.stdout)
        for error in errors:
            self.assertIn(error, run.stdout)

    def test_provenance(self):
        path = self.root / 'assets/wind.wav'
        path.write_bytes(b'example')
        self.check('--provenance', 'wind.wav', 'unlisted')
        manifest = self.root / 'assets/PROVENANCE.yaml'
        entries = yaml.safe_load(manifest.read_text())
        entry = entries['assets/wind.wav'] = dict(source='https://example.org/wind', author='Studio',
            retrieved='2026-12-01', sha256=hashlib.sha256(path.read_bytes()).hexdigest(), licence='CC0')
        manifest.write_text(yaml.safe_dump(entries))
        self.check('--provenance')
        for key in ['source', 'author', 'retrieved', 'sha256']:
            value = entry.pop(key)
            manifest.write_text(yaml.safe_dump(entries))
            self.check('--provenance', 'wind.wav', key)
            entry[key] = value
        for licence in ['CC-BY-NC', 'CC-BY-SA', 'unknown']:
            entry['licence'] = licence
            manifest.write_text(yaml.safe_dump(entries))
            self.check('--provenance', 'wind.wav', licence)
        entry.update(licence='CC-BY-4.0', attribution='Wind by Studio, CC-BY-4.0')
        manifest.write_text(yaml.safe_dump(entries))
        self.check('--provenance', 'wind.wav', 'attribution')
        (self.root / 'assets/ATTRIBUTION.md').write_text(entry['attribution'])
        self.check('--provenance')
        path.write_bytes(b'changed')
        self.check('--provenance', 'wind.wav', 'sha256')

    def test_third_party_packed_texture(self):
        path = self.root / 'assets/boards.res'
        path.write_bytes(b'example')
        (self.root / '.gitattributes').write_text('*.res filter=lfs\n*.glb filter=lfs\n*.blend filter=lfs\n')
        manifest = self.root / 'assets/PROVENANCE.yaml'
        entries = yaml.safe_load(manifest.read_text())
        entry = entries['assets/boards.res'] = dict(source='https://example.org/boards', author='Studio',
            retrieved='2026-12-01', sha256=hashlib.sha256(path.read_bytes()).hexdigest(), licence='CC0')
        manifest.write_text(yaml.safe_dump(entries))
        self.check('--provenance', 'boards.res', 'only textures')
        entry['size'] = [2048, 2048]
        manifest.write_text(yaml.safe_dump(entries))
        self.check('--provenance')

    def test_unlisted_art(self):
        (self.root / 'art/unknown.dat').touch()
        self.check('--provenance', 'unknown.dat', 'unlisted')

    def test_kit_metadata_and_unlisted_binaries(self):
        metadata = ['art/audio/meridian/README.md', 'art/cast/check.sh', 'art/district/README.md']
        for name in metadata:
            (self.root / name).parent.mkdir(parents=True)
            shutil.copy(ROOT / name, self.root / name)
        self.check('--provenance')
        for name in metadata:
            binary = Path(name).with_name('model.glb')
            (self.root / binary).write_bytes(b'\x00')
            self.check('--provenance', str(binary), 'unlisted')
            (self.root / binary).unlink()

    def test_referenced_kits(self):
        self.check('--provenance')
        kit = self.root / 'game/decor/plant'
        kit.mkdir(parents=True)
        (self.root / 'game/characters').mkdir()
        (kit / 'plant.tscn').write_text('[ext_resource path="res://characters/coat.tres"]')
        (self.root / 'game/characters/coat.tres').write_text('[ext_resource path="coat.png"]')
        Image.new('RGB', (2049, 1)).save(self.root / 'game/characters/coat.png')
        self.check('--provenance')
        (self.root / 'game/main.gd').write_text('const Plant = preload("res://decor/plant/plant.tscn")')
        self.check('--provenance', 'coat.png', 'unlisted')
        self.check('--budgets', 'coat.png', '2049')

    def test_lfs(self):
        (self.root / '.gitattributes').write_text('')
        self.check('--provenance', 'sample_desk.blend', 'LFS')

    def test_lfs_filter_added_after_binary_was_staged(self):
        attrs = self.root / '.gitattributes'
        rules = attrs.read_text()
        attrs.write_text('')
        subprocess.run(['git', 'add', 'art/samples/sample_desk.blend'], cwd=self.root, check=True)
        attrs.write_text(rules)
        self.check('--provenance', 'sample_desk.blend', 'LFS pointer')

    def test_budgets(self):
        stats = json.loads(self.desk.read_text())
        for metric, value in [('tris', 120001), ('materials', 1000), ('bones', 1), ('shape_keys', 1),
                              ('textures', [{'name': 'grain', 'size': [4097, 16]}])]:
            self.desk.write_text(json.dumps({**stats, metric: value}))
            self.check('--budgets', 'sample_desk', metric, '4097' if metric == 'textures' else str(value))
        self.desk.unlink()
        self.check('--budgets', 'sample_desk.json')

    def test_slice_totals(self):
        stats = json.loads(self.desk.read_text())
        for name in ['floor', 'ceiling']:
            (self.root / f'assets/{name}.glb').touch()
            (self.root / f'assets/{name}.json').write_text(json.dumps({**stats, 'asset_class': 'architecture', 'tris': 200000}))
        self.check('--budgets')
        path = self.root / 'assets/ceiling.json'
        path.write_text(path.read_text().replace('200000', '200001'))
        self.check('--budgets', 'architecture', 'tris', '400001')

    def test_loose_texture(self):
        Image.new('RGB', (1, 2049)).save(self.root / 'assets/stone.png')
        self.check('--budgets', 'stone.png', '2049')


if __name__ == '__main__':
    unittest.main()
