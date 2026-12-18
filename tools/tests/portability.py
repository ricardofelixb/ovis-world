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

    def test_platform_boundaries_and_resource_paths(self):
        files = {
            'game/core/native.gd': 'var platform := OS.get_name()',
            'companion/src/bad.ts': 'const os = process.platform;',
            'game/worlds/bad.tscn': 'path="res:///home/dev/mesh.glb"',
            'game/core/bad.gd': r'load("res://worlds\\desk.tscn")',
            'game/worlds/bad.tres': 'path="C:/art/file.png"',
            'game/platform/allowed.gd': 'var platform := OS.get_name()',
            'companion/src/platform/allowed.ts': 'const os = process.platform;',
        }
        for filename, text in files.items():
            file = self.root / filename
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text)
        check = subprocess.run(['tools/portability-check.sh'], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(check.returncode, 1)
        for filename in files:
            if '/platform/' in filename:
                self.assertNotIn(filename, check.stderr)
            else:
                self.assertIn(filename, check.stderr)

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
