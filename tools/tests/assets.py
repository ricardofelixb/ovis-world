"""Exercise the public gates without editing the working tree."""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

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
        self.desk = self.root / 'assets/samples/sample_desk.json'

    def check(self, mode, *errors):
        run = subprocess.run(['tools/assets-check.sh', mode], cwd=self.root, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(run.returncode, int(bool(errors)), run.stdout)
        for error in errors:
            self.assertIn(error, run.stdout)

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
