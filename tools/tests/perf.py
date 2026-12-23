import csv
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class HeadlessWayland(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.env = dict(os.environ, TMPDIR=tmp.name, XDG_RUNTIME_DIR='/desktop',
                        WAYLAND_DISPLAY='host', DISPLAY=':9', SWAYSOCK='host-ipc',
                        OVIS_HEADLESS_WAYLAND='1', PATH=tmp.name + os.pathsep + os.environ['PATH'])

    def run_helper(self, script):
        return subprocess.run(['tools/headless-wayland.sh', sys.executable, '-c', script],
                              env=self.env, text=True, capture_output=True, timeout=10)

    def assert_desktop_unchanged(self):
        run = self.run_helper('import os; print(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"])')
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(run.stdout.strip(), '/desktop host')
        self.assertEqual(list(self.root.glob('tmp.*')), [])
        return run.stderr

    def test_disabled_skips_sway(self):
        self.env['OVIS_HEADLESS_WAYLAND'] = '0'
        sway = self.root / 'sway'
        sway.write_text('#!/bin/sh\ntouch "$TMPDIR/started"\n')
        sway.chmod(0o755)
        self.assertEqual(self.assert_desktop_unchanged(), '')
        self.assertFalse((self.root / 'started').exists())

    def test_missing_sway_uses_desktop(self):
        (self.root / 'bash').symlink_to(shutil.which('bash'))
        self.env['PATH'] = str(self.root)
        self.assertEqual(self.assert_desktop_unchanged(), '')

    def test_failed_startup_warns_and_uses_desktop(self):
        sway = self.root / 'sway'
        sway.write_text('#!/bin/sh\ntouch "$XDG_RUNTIME_DIR/wayland-1.lock"\nexit 1\n')
        sway.chmod(0o755)
        self.assertIn('sway', self.assert_desktop_unchanged())

    def fake_sway(self):
        sway = self.root / 'sway'
        sway.write_text(f'#!{sys.executable}\n' + '''
import os, signal, socket
from pathlib import Path
assert not {'DISPLAY', 'WAYLAND_DISPLAY', 'SWAYSOCK'} & os.environ.keys()
assert os.environ['WLR_BACKENDS'] == 'headless'
assert os.environ['WLR_RENDERER'] == 'gles2'
assert os.environ['WLR_LIBINPUT_NO_DEVICES'] == '1'
os.chdir(os.environ['XDG_RUNTIME_DIR'])
Path('wayland-0.lock').touch()
Path('pid').write_text(str(os.getpid()))
sock = socket.socket(socket.AF_UNIX)
sock.bind('wayland-7')
signal.pause()
''')
        sway.chmod(0o755)

    def test_review_display_selection(self):
        self.fake_sway()
        tools = self.root / 'tools'
        tools.mkdir()
        for name in ('godot.sh', 'render-godot.sh', 'headless-wayland.sh'):
            shutil.copy(Path('tools') / name, tools)
        godot = tools / 'godot.sh'
        godot.write_text('#!/bin/sh\nprintf "%s\\n" "$WAYLAND_DISPLAY" "$@"\n')
        uname = self.root / 'uname'
        uname.write_text('#!/bin/sh\necho "$OS_NAME"\n')
        uname.chmod(0o755)
        for system, display, override, expected in [
            ('Linux', 'host', '', 'wayland'), ('Linux', '', 'wayland', 'wayland'),
            ('Linux', '', '', 'x11'), ('Linux', 'host', 'x11', 'x11'),
            ('Darwin', 'host', 'wayland', None), ('MINGW64_NT', '', 'x11', None),
        ]:
            with self.subTest(system=system, display=display, override=override):
                env = dict(self.env, OS_NAME=system, WAYLAND_DISPLAY=display, OVIS_DISPLAY_DRIVER=override)
                run = subprocess.run(['bash', Path('tools/review/render.sh').resolve(), '--', 'two words'],
                                     cwd=self.root, env=env, text=True, capture_output=True, timeout=10)
                self.assertEqual(run.returncode, 0, run.stderr)
                socket, *args = run.stdout.splitlines()
                self.assertEqual(socket, 'wayland-7' if expected == 'wayland' else display)
                self.assertEqual(args[-2:], ['--', 'two words'])
                self.assertEqual('--display-driver' in args, bool(expected))
                if expected:
                    self.assertEqual(args[args.index('--display-driver') + 1], expected)
                self.assertEqual('--position' in args, expected == 'x11')
                if expected == 'x11':
                    self.assertEqual(args[args.index('--position') + 1], '5000,5000')

        # A failed compositor must not send an automated render to the desktop.
        (self.root / 'sway').write_text('#!/bin/sh\nexit 1\n')
        env = dict(self.env, OS_NAME='Linux', OVIS_DISPLAY_DRIVER='wayland')
        run = subprocess.run(['bash', Path('tools/review/render.sh').resolve()], cwd=self.root,
                             env=env, text=True, capture_output=True, timeout=10)
        self.assertNotEqual(run.returncode, 0)
        self.assertEqual(run.stdout, '')
        self.assertIn('sway', run.stderr)

    def test_private_display_and_cleanup_on_child_failure(self):
        self.fake_sway()
        self.env['WAYLAND_SOCKET'] = '42'
        run = self.run_helper('''
import os, sys
from pathlib import Path
runtime = Path(os.environ['XDG_RUNTIME_DIR'])
assert runtime.parent == Path(os.environ['TMPDIR'])
assert runtime.stat().st_mode & 0o777 == 0o700
assert os.environ['WAYLAND_DISPLAY'] == 'wayland-7'
assert 'WAYLAND_SOCKET' not in os.environ
assert 'DISPLAY' not in os.environ
assert (runtime / 'wayland-7').is_socket()
print(runtime, (runtime / 'pid').read_text(), sep='\\n')
sys.exit(23)
''')
        self.assertEqual(run.returncode, 23, run.stderr)
        runtime, pid = run.stdout.splitlines()
        self.assertFalse(Path(runtime).exists())
        with self.assertRaises(ProcessLookupError):
            os.kill(int(pid), 0)


def run_with_profile(command, *, env=os.environ, **kwargs):
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(env, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp, HOME=tmp, APPDATA=tmp)
        return subprocess.run(command, env=env, **kwargs)


class Performance(unittest.TestCase):
    def test_budget_gate(self):
        with tempfile.TemporaryDirectory() as tmp:
            summary = Path(tmp) / 'summary.json'
            command = ['tools/perf-compare.sh', 'review/perf/budgets.yaml', str(summary)]
            data = dict(preset='high', resolution='2560x1440', p95_ms=9, p99_ms=16.7)
            summary.write_text(json.dumps(data))
            report = subprocess.run(command, check=True, capture_output=True, text=True)
            self.assertIn('MISS', report.stdout)
            self.assertIn('8.33', report.stdout)
            self.assertEqual(report.stderr, '')
            for preset in ['low', 'medium', 'high', 'ultra']:
                summary.write_text(json.dumps(dict(data, preset=preset, p99_ms=16.701)))
                report = subprocess.run(command, capture_output=True, text=True)
                self.assertEqual(report.returncode, 1)
                self.assertIn('16.7 ms FAIL', report.stdout)
                self.assert_p99_hint(report)

    def assert_p99_hint(self, report):
        self.assertIn('If the GPU was shared', report.stderr)
        self.assertIn('compare base and change', report.stderr)
        self.assertIn('otherwise idle reference desktop', report.stderr)
        self.assertNotIn('If the GPU was shared', report.stdout)

    def test_bench_diagnostics(self):
        with tempfile.TemporaryDirectory() as tmp:
            command = ['tools/godot.sh', '--headless', '--path', 'game', '--script',
                       'res://tests/acceptance/bench_samples.gd', '--', tmp]
            rain = run_with_profile(command + ['reading-rain', '16.7'], capture_output=True, text=True, check=True)
            self.assertNotIn('If the GPU was shared', rain.stderr)
            dusk = run_with_profile(command + ['dusk-transition', '34'], capture_output=True, text=True)
            self.assertEqual(dusk.returncode, 1)
            self.assertIn('Dusk frame exceeded 33 ms', dusk.stderr)
            self.assertNotIn('If the GPU was shared', dusk.stderr)
            rain = run_with_profile(command + ['reading-rain', '16.701'], capture_output=True, text=True)
            self.assertEqual(rain.returncode, 1)
            self.assertIn('Reading Room rain p99 exceeded 16.7 ms', rain.stderr)
            self.assert_p99_hint(rain)

    def test_bench_tail_metrics_and_no_gate(self):
        with tempfile.TemporaryDirectory() as tmp:
            command = ['tools/godot.sh', '--headless', '--path', 'game', '--script',
                       'res://tests/acceptance/bench_samples.gd', '--', tmp]
            # 2000 frames: 1979 frames at 10 ms, 19 frames at 20 ms, 2 frames at 50 ms.
            run = run_with_profile(
                command + ['reading-rain', '10:1979,20:19,50:2', '2000', 'no-gate'],
                capture_output=True, text=True, check=True,
            )
            self.assertIn('Reading Room rain p99 exceeded 16.7 ms', run.stderr)
            summary = json.loads((Path(tmp) / 'summary.json').read_text())
            self.assertEqual(summary['display_driver'], 'headless')
            self.assertEqual(summary['frames'], 2000)
            self.assertAlmostEqual(summary['p50_ms'], 10.0)
            self.assertAlmostEqual(summary['p95_ms'], 10.0)
            self.assertAlmostEqual(summary['p99_ms'], 20.0)
            self.assertAlmostEqual(summary['p99_9_ms'], 20.0)
            self.assertAlmostEqual(summary['max_ms'], 50.0)
            self.assertAlmostEqual(summary['median_fps'], 100.0, places=3)
            # Slowest 1% (20 frames): 18 * 20 ms + 2 * 50 ms = 460 ms -> avg 23 ms -> 43.478 FPS
            self.assertAlmostEqual(summary['low_1_fps'], 1000.0 / 23.0, places=3)
            # Slowest 0.1% (2 frames): 2 * 50 ms -> avg 50 ms -> 20.0 FPS
            self.assertAlmostEqual(summary['low_0_1_fps'], 20.0, places=3)
            with (Path(tmp) / 'frames.csv').open() as file:
                rows = list(csv.DictReader(file))
            self.assertEqual(len(rows), 2000)

    def test_perf_cli_rejects_invalid_frames(self):
        for bad in ('0', '-5', 'abc'):
            run = run_with_profile(
                ['tools/perf.sh', '--world', 'testbench', '--preset', 'high',
                 '--res', '1920x1080', '--path', 'orbit', '--frames', bad],
                capture_output=True, text=True,
            )
            self.assertEqual(run.returncode, 2)

    def assert_desktop_driver(self, summary):
        driver = summary['display_driver']
        self.assertTrue(driver)
        if sys.platform == 'linux':
            default = 'wayland' if os.environ.get('WAYLAND_DISPLAY') else 'x11'
            self.assertEqual(driver.lower(), os.environ.get('OVIS_DISPLAY_DRIVER') or default)

    def test_full_slice_paths(self):
        # Resolve Bun before changing HOME, since version manager shims need their config.
        bun = Path(subprocess.check_output(['bun', '-p', 'process.execPath'], text=True).strip())
        env = dict(os.environ, PATH=str(bun.parent) + os.pathsep + os.environ['PATH'])
        run = run_with_profile(['tools/perf.sh', '--world', 'meridian', '--preset', 'high',
                                '--res', '2560x1440', '--path', 'all'], check=True,
                               env=env, text=True, stdout=subprocess.PIPE)
        paths = set()
        for line in run.stdout.splitlines():
            if not line.endswith('/summary.json'):
                continue
            path = Path(line)
            summary = json.loads(path.read_text())
            self.assert_desktop_driver(summary)
            self.assertEqual(summary['world'], 'meridian')
            self.assertEqual(summary['resolution'], '2560x1440')
            self.assertEqual(summary['preset'], 'high')
            with path.with_name('frames.csv').open() as file:
                totals = sorted(float(row['total_ms']) for row in csv.DictReader(file))
            self.assertEqual(len(totals), 600)
            for p in (95, 99):
                self.assertEqual(summary[f'p{p}_ms'], totals[6 * p - 1])
            paths.add(summary['path'])
        self.assertEqual(paths, {'arrival', 'walk-to-desk', 'orbit', 'reading-rain', 'dusk-transition', 'desk-focus', 'pan', 'floor-tour'})

    def test_summary_matches_measured_frames(self):
        run = run_with_profile(['tools/perf.sh', '--world', 'testbench', '--preset', 'high',
                                '--res', '1920x1080', '--path', 'orbit'], check=True,
                               stdout=subprocess.PIPE, text=True)
        path = Path(run.stdout.splitlines()[-1])
        summary = json.loads(path.read_text())
        self.assert_desktop_driver(summary)
        for key in ['machine', 'cpu', 'gpu', 'driver', 'kernel', 'commit']:
            self.assertTrue(summary[key])
        self.assertEqual(summary['resolution'], '1920x1080')
        self.assertEqual(summary['world'], 'testbench')
        with path.with_name('frames.csv').open() as file:
            rows = list(csv.DictReader(file))
        self.assertGreaterEqual(len(rows), 100)
        self.assertTrue(all(float(row['cpu_ms']) > 0 for row in rows))
        self.assertTrue(summary['warnings'] or all(float(row['gpu_ms']) > 0 for row in rows))
        frames = sorted(float(row['total_ms']) for row in rows)
        for p in [50, 95, 99]:
            self.assertEqual(summary[f'p{p}_ms'], frames[math.ceil(len(rows) * p / 100) - 1])
        self.assertEqual(summary['p99_9_ms'], frames[(len(rows) * 999 + 999) // 1000 - 1])
        self.assertGreater(summary['median_fps'], 0)
        self.assertGreater(summary['low_1_fps'], 0)
        self.assertGreater(summary['low_0_1_fps'], 0)

    def test_custom_frames_and_no_gate(self):
        run = run_with_profile(
            ['tools/perf.sh', '--world', 'testbench', '--preset', 'high',
             '--res', '1920x1080', '--path', 'orbit', '--frames', '120', '--no-gate'],
            check=True, stdout=subprocess.PIPE, text=True,
        )
        path = Path(run.stdout.splitlines()[-1])
        summary = json.loads(path.read_text())
        self.assertEqual(summary['frames'], 120)
        with path.with_name('frames.csv').open() as file:
            rows = list(csv.DictReader(file))
        self.assertEqual(len(rows), 120)
        self.assertIn('p99_9_ms', summary)
        self.assertIn('low_0_1_fps', summary)


if __name__ == '__main__':
    unittest.main()
