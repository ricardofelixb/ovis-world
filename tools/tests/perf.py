import csv
import json
import math
from pathlib import Path
import subprocess
import tempfile
import unittest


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
            rain = subprocess.run(command + ['reading-rain', '16.7'], capture_output=True, text=True, check=True)
            self.assertNotIn('If the GPU was shared', rain.stderr)
            dusk = subprocess.run(command + ['dusk-transition', '34'], capture_output=True, text=True)
            self.assertEqual(dusk.returncode, 1)
            self.assertIn('Dusk frame exceeded 33 ms', dusk.stderr)
            self.assertNotIn('If the GPU was shared', dusk.stderr)
            rain = subprocess.run(command + ['reading-rain', '16.701'], capture_output=True, text=True)
            self.assertEqual(rain.returncode, 1)
            self.assertIn('Reading Room rain p99 exceeded 16.7 ms', rain.stderr)
            self.assert_p99_hint(rain)

    def test_full_slice_paths(self):
        run = subprocess.run(['tools/perf.sh', '--world', 'meridian', '--preset', 'high',
                              '--res', '2560x1440', '--path', 'all'], check=True,
                             text=True, stdout=subprocess.PIPE)
        paths = set()
        for line in run.stdout.splitlines():
            if not line.endswith('/summary.json'):
                continue
            path = Path(line)
            summary = json.loads(path.read_text())
            self.assertEqual(summary['world'], 'meridian')
            self.assertEqual(summary['resolution'], '2560x1440')
            self.assertEqual(summary['preset'], 'high')
            with path.with_name('frames.csv').open() as file:
                totals = sorted(float(row['total_ms']) for row in csv.DictReader(file))
            self.assertEqual(len(totals), 600)
            for p in (95, 99):
                self.assertEqual(summary[f'p{p}_ms'], totals[6 * p - 1])
            paths.add(summary['path'])
        self.assertEqual(paths, {'arrival', 'walk-to-desk', 'orbit', 'reading-rain', 'dusk-transition', 'desk-focus'})

    def test_summary_matches_measured_frames(self):
        run = subprocess.run(['tools/perf.sh', '--world', 'testbench', '--preset', 'high',
                              '--res', '1920x1080', '--path', 'orbit'], check=True,
                             stdout=subprocess.PIPE, text=True)
        path = Path(run.stdout.splitlines()[-1])
        summary = json.loads(path.read_text())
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


if __name__ == '__main__':
    unittest.main()
