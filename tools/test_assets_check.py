"""Unit tests for per-world asset triangle budget enforcement."""
import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tools import assets_check


class AssetWorldBudgetTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / 'art').mkdir()
        shutil.copy(ROOT / 'art/budgets.yaml', self.root / 'art/budgets.yaml')
        self.worlds_dir = self.root / 'game/worlds'
        for name in ('meridian', 'selva', 'shared'):
            (self.worlds_dir / name).mkdir(parents=True)
        old_cwd = Path.cwd()
        os.chdir(self.root)
        self.addCleanup(os.chdir, old_cwd)

    def _add_glb(self, rel_path: str, asset_class: str, tris: int) -> Path:
        path = Path(rel_path)
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).touch()
        stats = {
            'asset_class': asset_class,
            'tris': tris,
            'materials': 1,
            'bones': 0,
            'shape_keys': 0,
            'textures': [],
        }
        (self.root / path).with_suffix('.json').write_text(json.dumps(stats))
        return path

    def test_asset_world_classification(self):
        self.assertEqual(
            assets_check._asset_world(Path('assets/meridian/studio.glb'), self.worlds_dir),
            'meridian',
        )
        self.assertEqual(
            assets_check._asset_world(Path('assets/meridian/desk/folio.glb'), self.worlds_dir),
            'meridian',
        )
        self.assertEqual(
            assets_check._asset_world(Path('assets/selva/pavilion.glb'), self.worlds_dir),
            'selva',
        )
        self.assertIsNone(
            assets_check._asset_world(Path('assets/characters/sheep/sheep.glb'), self.worlds_dir),
        )
        self.assertIsNone(
            assets_check._asset_world(Path('assets/shared/bench.glb'), self.worlds_dir),
        )
        self.assertIsNone(
            assets_check._asset_world(Path('game/decor/botany/olive.res'), self.worlds_dir),
        )
        self.assertIsNone(
            assets_check._asset_world(Path('assets/floor.glb'), self.worlds_dir),
        )

    def test_multi_world_totals_pass_independently(self):
        paths = [
            self._add_glb('assets/meridian/studio.glb', 'architecture', 200000),
            self._add_glb('assets/selva/pavilion.glb', 'architecture', 200000),
            Path('game/decor/botany/olive.res'),
            Path('game/decor/botany/monstera.res'),
        ]
        entries = {
            'game/decor/botany/olive.res': {'asset_class': 'architecture', 'tris': 60000},
            'game/decor/botany/monstera.res': {'asset_class': 'architecture', 'tris': 60000},
        }
        # Combined across both worlds + shared is 520k > 400k, but each world is 320k <= 400k.
        assets_check.check_budgets(paths, entries, worlds_dir=self.worlds_dir)

    def test_single_world_overflow_names_world(self):
        paths = [
            self._add_glb('assets/meridian/studio.glb', 'architecture', 100000),
            self._add_glb('assets/selva/pavilion.glb', 'architecture', 300000),
            Path('game/decor/botany/olive.res'),
        ]
        entries = {
            'game/decor/botany/olive.res': {'asset_class': 'architecture', 'tris': 120000},
        }
        with self.assertRaises(ValueError) as ctx:
            assets_check.check_budgets(paths, entries, worlds_dir=self.worlds_dir)
        message = str(ctx.exception)
        self.assertIn('selva', message)
        self.assertIn('420000', message)
        self.assertIn('400000', message)

    def test_shared_overflow_mentions_shared(self):
        paths = [
            self._add_glb('assets/shared/prop_a.glb', 'architecture', 210000),
            self._add_glb('assets/shared/prop_b.glb', 'architecture', 210000),
        ]
        with self.assertRaises(ValueError) as ctx:
            assets_check.check_budgets(paths, {}, worlds_dir=self.worlds_dir)
        message = str(ctx.exception)
        self.assertIn('shared', message)
        self.assertIn('420000', message)
        self.assertIn('400000', message)

    def test_sample_desk_excluded_from_totals(self):
        paths = [
            self._add_glb('assets/meridian/desk/folio.glb', 'hero_desk', 120000),
            self._add_glb('assets/samples/sample_desk.glb', 'hero_desk', 60000),
        ]
        assets_check.check_budgets(paths, {}, worlds_dir=self.worlds_dir)


if __name__ == '__main__':
    unittest.main()
