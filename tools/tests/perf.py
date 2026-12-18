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
            report = subprocess.check_output(command, text=True)
            self.assertIn('MISS', report)
            self.assertIn('8.33', report)
            for preset in ['low', 'medium', 'high', 'ultra']:
                summary.write_text(json.dumps(dict(data, preset=preset, p99_ms=16.701)))
                self.assertEqual(subprocess.run(command, capture_output=True).returncode, 1)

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
