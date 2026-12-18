import csv
import json
import math
from pathlib import Path
import subprocess
import unittest


class Performance(unittest.TestCase):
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
