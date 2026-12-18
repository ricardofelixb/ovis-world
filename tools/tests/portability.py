from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class Portability(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / 'game').mkdir()
        (self.root / 'tools').mkdir()
        for file in ['tools/portability-check.sh', 'game/project.godot', 'game/export_presets.cfg']:
            shutil.copy(file, self.root / file)

    def test_exports_require_both_imports_and_all_platforms(self):
        project = self.root / 'game/project.godot'
        project.write_text(project.read_text().replace('import_etc2_astc=true', 'import_etc2_astc=false'))
        presets = self.root / 'game/export_presets.cfg'
        presets.write_text(presets.read_text().replace('platform="macOS"', 'platform="unknown"'))
        check = subprocess.run(['tools/portability-check.sh', '--exports'], cwd=self.root,
                               capture_output=True, text=True)
        self.assertEqual(check.returncode, 1)
        self.assertIn('macOS', check.stderr)
        self.assertIn('import_etc2_astc', check.stderr)


if __name__ == '__main__':
    unittest.main()
