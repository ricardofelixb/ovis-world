import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SKILL_DIR = ROOT / '.agents' / 'skills' / 'optimize-fps'
SKILL_MD = SKILL_DIR / 'SKILL.md'
MEASURE_PY = SKILL_DIR / 'scripts' / 'measure.py'


def parse_frontmatter(text: str) -> dict[str, str]:
    lines = text.splitlines()
    if not lines or lines[0].strip() != '---':
        return {}
    fields: dict[str, str] = {}
    current_key: str | None = None
    for line in lines[1:]:
        if line.strip() == '---':
            break
        if line.startswith((' ', '\t')) and current_key is not None:
            fields[current_key] = (fields[current_key] + ' ' + line.strip()).strip()
            continue
        if ':' in line:
            key, value = line.split(':', 1)
            current_key = key.strip()
            fields[current_key] = value.strip().lstrip('>-').strip()
    return fields


class OptimizeFpsSkill(unittest.TestCase):
    def test_skill_frontmatter_and_claude_link(self):
        self.assertTrue(SKILL_MD.is_file(), f'Missing {SKILL_MD}')
        frontmatter = parse_frontmatter(SKILL_MD.read_text())
        self.assertEqual(frontmatter.get('name'), 'optimize-fps')
        self.assertTrue(frontmatter.get('description'))
        self.assertEqual(frontmatter.get('disable-model-invocation'), 'true')

        claude_skills = ROOT / '.claude' / 'skills'
        self.assertTrue(claude_skills.is_symlink(), f'Expected symlink at {claude_skills}')
        self.assertEqual(os.readlink(claude_skills), '../.agents/skills')
        self.assertEqual((claude_skills / 'optimize-fps' / 'SKILL.md').resolve(), SKILL_MD.resolve())

    def test_measure_run_defaults_to_one_full_run_per_preset(self):
        with tempfile.TemporaryDirectory() as tmp:
            summary = Path(tmp) / 'summary.json'
            summary.write_text(json.dumps({'path': 'arrival'}))
            runner = Path(tmp) / 'perf.sh'
            runner.write_text(f'#!/bin/sh\necho "$@" >> "{tmp}/calls"\necho "{summary}"\n')
            runner.chmod(0o755)
            out = Path(tmp) / 'snapshot.json'
            proc = subprocess.run(
                [sys.executable, MEASURE_PY, 'run', '--perf-bin', runner, '--out', out],
                capture_output=True, text=True, check=True,
            )
            calls = (Path(tmp) / 'calls').read_text().splitlines()
            self.assertEqual(len(calls), 2)
            for preset, call in zip(('ultra', 'high'), calls):
                self.assertIn(f'--preset {preset}', call)
                self.assertIn('--frames 2000', call)
            report = json.loads(out.read_text())
            self.assertEqual(report['runs'], 1)
            self.assertEqual(report['frames'], 2000)
            self.assertIn('2000 frames/path, 1 run:', proc.stdout)
            compare = subprocess.run(
                [sys.executable, MEASURE_PY, 'compare', out, out],
                capture_output=True, text=True, check=True,
            )
            self.assertIn('2000 frames/path, 1 run:', compare.stdout)
            self.assertNotIn('WARNING', compare.stdout)

    def test_measure_run_takes_a_run_count_per_preset(self):
        with tempfile.TemporaryDirectory() as tmp:
            summary = Path(tmp) / 'summary.json'
            summary.write_text(json.dumps({'path': 'arrival'}))
            runner = Path(tmp) / 'perf.sh'
            runner.write_text(f'#!/bin/sh\necho "$@" >> "{tmp}/calls"\necho "{summary}"\n')
            runner.chmod(0o755)

            def measure(runs: str, out: Path) -> subprocess.CompletedProcess[str]:
                return subprocess.run([sys.executable, MEASURE_PY, 'run', '--perf-bin', runner,
                                       '--runs', runs, '--out', out], capture_output=True, text=True)

            mixed, single = Path(tmp) / 'mixed.json', Path(tmp) / 'single.json'
            proc = measure('3,1', mixed)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            calls = (Path(tmp) / 'calls').read_text().splitlines()
            self.assertEqual([call.split('--preset ')[1].split()[0] for call in calls],
                             ['ultra', 'ultra', 'ultra', 'high'])
            self.assertIn('ultra median of 3 runs, high 1 run:', proc.stdout)
            self.assertEqual(measure('1', single).returncode, 0)
            compare = subprocess.run([sys.executable, MEASURE_PY, 'compare', mixed, single],
                                     capture_output=True, text=True, check=True)
            self.assertRegex(compare.stdout, r'WARNING: .*runs:')
            for runs in ('3,1,1', '3,0', 'x'):
                self.assertNotEqual(measure(runs, single).returncode, 0, runs)

    def test_measure_run_limits_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            summary = Path(tmp) / 'summary.json'
            summary.write_text(json.dumps({'path': 'pan'}))
            runner = Path(tmp) / 'perf.sh'
            runner.write_text(f'#!/bin/sh\necho "$@" >> "{tmp}/calls"\necho "{summary}"\n')
            runner.chmod(0o755)
            subprocess.run([sys.executable, MEASURE_PY, 'run', '--perf-bin', runner, '--presets', 'high',
                            '--paths', 'pan,pan-mouse', '--out', Path(tmp) / 'snapshot.json'],
                           capture_output=True, text=True, check=True)
            self.assertIn('--live --path pan,pan-mouse', (Path(tmp) / 'calls').read_text())

    def test_measure_run_aggregates_median_across_runs(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            fake_perf = tmp_path / 'fake_perf.sh'
            log_file = tmp_path / 'invocations.log'
            fake_perf.write_text(
                '#!/usr/bin/env python3\n'
                'import csv, json, os, sys\n'
                'from pathlib import Path\n'
                'args = sys.argv[1:]\n'
                f'log = Path({str(log_file)!r})\n'
                'count = len(log.read_text().splitlines()) if log.exists() else 0\n'
                'with log.open("a") as f:\n'
                '    f.write(" ".join(args) + "\\n")\n'
                'preset = args[args.index("--preset") + 1]\n'
                'frames = int(args[args.index("--frames") + 1])\n'
                'run_idx = count % 3\n'
                '# Three runs with distinct frame times so median selects run_idx == 1.\n'
                'scale = [0.9, 1.0, 1.2][run_idx]\n'
                'base = 8.0 if preset == "high" else 12.0\n'
                f'root = Path({str(tmp_path)!r}) / f"out-{{count}}"\n'
                'for path in ["arrival", "reading-rain"]:\n'
                '    pdir = root / path\n'
                '    pdir.mkdir(parents=True, exist_ok=True)\n'
                '    totals = [base * scale] * (frames - 2) + [base * 2.0 * scale, base * 3.0 * scale]\n'
                '    with (pdir / "frames.csv").open("w", newline="") as f:\n'
                '        w = csv.writer(f)\n'
                '        w.writerow(["frame", "cpu_ms", "gpu_ms", "total_ms"])\n'
                '        for i, total in enumerate(totals):\n'
                '            w.writerow([i, total * 0.3, total * 0.7, total])\n'
                '    s = sorted(totals)\n'
                '    summary = {\n'
                '        "world": "meridian", "path": path, "preset": preset,\n'
                '        "resolution": "2560x1440", "frames": frames, "display_driver": "Wayland",\n'
                '        "p50_ms": s[(frames * 50 + 99) // 100 - 1],\n'
                '        "p95_ms": s[(frames * 95 + 99) // 100 - 1],\n'
                '        "p99_ms": s[(frames * 99 + 99) // 100 - 1],\n'
                '        "p99_9_ms": s[(frames * 999 + 999) // 1000 - 1],\n'
                '        "max_ms": s[-1],\n'
                '        "median_fps": 1000.0 / s[(frames * 50 + 99) // 100 - 1],\n'
                '        "low_1_fps": 1000.0 / (sum(s[-max(1, (frames + 99) // 100):]) / max(1, (frames + 99) // 100)),\n'
                '        "low_0_1_fps": 1000.0 / (sum(s[-max(1, (frames + 999) // 1000):]) / max(1, (frames + 999) // 1000)),\n'
                '        "warnings": [],\n'
                '    }\n'
                '    sfile = pdir / "summary.json"\n'
                '    sfile.write_text(json.dumps(summary))\n'
                '    print(str(sfile))\n'
            )
            fake_perf.chmod(fake_perf.stat().st_mode | stat.S_IXUSR)

            out_json = tmp_path / 'baseline.json'
            proc = subprocess.run(
                [sys.executable, str(MEASURE_PY), 'run',
                 '--perf-bin', str(fake_perf),
                 '--presets', 'high,ultra',
                 '--frames', '1000',
                 '--runs', '3',
                 '--out', str(out_json)],
                capture_output=True, text=True, check=True,
            )
            invocations = log_file.read_text().splitlines()
            self.assertEqual(len(invocations), 6)
            for line in invocations:
                self.assertIn('--frames 1000', line)
                self.assertIn('--no-gate', line)
                self.assertIn('--res 2560x1440', line)
                self.assertIn('--path all', line)

            report = json.loads(out_json.read_text())
            self.assertEqual(report['frames'], 1000)
            self.assertEqual(report['runs'], 3)
            self.assertEqual(report['resolution'], '2560x1440')
            self.assertEqual(report['display_driver'], 'Wayland')
            high_arrival = report['presets']['high']['arrival']
            self.assertAlmostEqual(high_arrival['p50_ms'], 8.0, places=3)
            self.assertAlmostEqual(high_arrival['median_fps'], 125.0, places=3)
            self.assertAlmostEqual(high_arrival['low_0_1_fps'], 1000.0 / 24.0, places=3)
            self.assertNotIn('bottleneck', high_arrival)
            self.assertGreater(high_arrival['tail_cpu_ms'], 0.0)
            self.assertGreater(high_arrival['tail_gpu_ms'], 0.0)
            ultra_arrival = report['presets']['ultra']['arrival']
            self.assertAlmostEqual(ultra_arrival['p50_ms'], 12.0, places=3)
            self.assertIn('median of 3 runs:', proc.stdout)
            self.assertIn('high', proc.stdout)
            self.assertIn('ultra', proc.stdout)
            self.assertIn('Viewport CPU / GPU ms', proc.stdout)
            self.assertNotIn('Bottleneck', proc.stdout)

    def test_measure_run_reports_unavailable_gpu_timestamps(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            fake_perf = tmp_path / 'fake_perf_nogpu.sh'
            fake_perf.write_text(
                '#!/usr/bin/env python3\n'
                'import csv, json, sys\n'
                'from pathlib import Path\n'
                f'pdir = Path({str(tmp_path)!r}) / "arrival"\n'
                'pdir.mkdir(parents=True, exist_ok=True)\n'
                'with (pdir / "frames.csv").open("w", newline="") as f:\n'
                '    w = csv.writer(f)\n'
                '    w.writerow(["frame", "cpu_ms", "gpu_ms", "total_ms"])\n'
                '    w.writerow([0, 1.5, "", 10.0])\n'
                'summary = {\n'
                '    "world": "meridian", "path": "arrival", "preset": "high",\n'
                '    "resolution": "2560x1440", "frames": 1,\n'
                '    "p50_ms": 10.0, "p95_ms": 10.0, "p99_ms": 10.0, "p99_9_ms": 10.0, "max_ms": 10.0,\n'
                '    "median_fps": 100.0, "low_1_fps": 100.0, "low_0_1_fps": 100.0,\n'
                '    "warnings": ["GPU timestamps unavailable; CPU-only for affected frames"],\n'
                '}\n'
                'sfile = pdir / "summary.json"\n'
                'sfile.write_text(json.dumps(summary))\n'
                'print(str(sfile))\n'
            )
            fake_perf.chmod(fake_perf.stat().st_mode | stat.S_IXUSR)

            out_json = tmp_path / 'nogpu.json'
            proc = subprocess.run(
                [sys.executable, str(MEASURE_PY), 'run',
                 '--perf-bin', str(fake_perf),
                 '--presets', 'high', '--frames', '1', '--runs', '1', '--out', str(out_json)],
                capture_output=True, text=True, check=True,
            )
            report = json.loads(out_json.read_text())
            self.assertIsNone(report['presets']['high']['arrival']['tail_gpu_ms'])
            self.assertIn('1.50 / unavailable', proc.stdout)
            self.assertNotIn('cpu-only', proc.stdout)

    def test_measure_compare_reports_deltas(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            before = {
                'resolution': '2560x1440', 'frames': 2000, 'runs': 3, 'display_driver': 'X11',
                'presets': {
                    'high': {
                        'arrival': {
                            'p50_ms': 10.0, 'p99_ms': 15.0, 'p99_9_ms': 25.0, 'max_ms': 30.0,
                            'median_fps': 100.0, 'low_1_fps': 60.0, 'low_0_1_fps': 35.0,
                            'tail_cpu_ms': 1.2, 'tail_gpu_ms': 5.4,
                        },
                    },
                    'ultra': {
                        'arrival': {
                            'p50_ms': 15.0, 'p99_ms': 22.0, 'p99_9_ms': 40.0, 'max_ms': 45.0,
                            'median_fps': 66.7, 'low_1_fps': 42.0, 'low_0_1_fps': 22.0,
                            'tail_cpu_ms': 1.8, 'tail_gpu_ms': 9.1,
                        },
                    },
                },
            }
            after = {
                'resolution': '2560x1440', 'frames': 2000, 'runs': 3, 'display_driver': 'Wayland',
                'presets': {
                    'high': {
                        'arrival': {
                            'p50_ms': 8.0, 'p99_ms': 12.0, 'p99_9_ms': 16.0, 'max_ms': 18.0,
                            'median_fps': 125.0, 'low_1_fps': 75.0, 'low_0_1_fps': 55.0,
                            'tail_cpu_ms': 1.0, 'tail_gpu_ms': 4.2,
                        },
                    },
                    'ultra': {
                        'arrival': {
                            'p50_ms': 12.0, 'p99_ms': 18.0, 'p99_9_ms': 25.0, 'max_ms': 28.0,
                            'median_fps': 83.3, 'low_1_fps': 52.0, 'low_0_1_fps': 36.0,
                            'tail_cpu_ms': 1.4, 'tail_gpu_ms': 7.5,
                        },
                    },
                },
            }
            before_path = tmp_path / 'before.json'
            after_path = tmp_path / 'after.json'
            before_path.write_text(json.dumps(before))
            after_path.write_text(json.dumps(after))

            proc = subprocess.run(
                [sys.executable, str(MEASURE_PY), 'compare', str(before_path), str(after_path)],
                capture_output=True, text=True, check=True,
            )
            self.assertRegex(proc.stdout, r'WARNING: .*X11.*Wayland')
            self.assertIn('| Preset | Path |', proc.stdout)
            self.assertIn('0.1% Low FPS', proc.stdout)
            self.assertIn('1% Low FPS', proc.stdout)
            self.assertIn('Median FPS', proc.stdout)
            self.assertIn('+20.0', proc.stdout)
            self.assertIn('+14.0', proc.stdout)
            self.assertIn('1.00 / 4.20', proc.stdout)

    def test_measure_compare_rejects_mismatched_preset_or_path_sets(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            sample = {
                'p50_ms': 10.0, 'p99_ms': 15.0, 'p99_9_ms': 25.0, 'max_ms': 30.0,
                'median_fps': 100.0, 'low_1_fps': 60.0, 'low_0_1_fps': 35.0,
                'tail_cpu_ms': 1.0, 'tail_gpu_ms': 4.0,
            }
            before_path = tmp_path / 'before.json'
            after_path = tmp_path / 'after.json'
            before_path.write_text(json.dumps({
                'resolution': '2560x1440', 'frames': 2000, 'runs': 3,
                'presets': {'high': {'arrival': sample}, 'ultra': {'arrival': sample}},
            }))
            after_path.write_text(json.dumps({
                'resolution': '2560x1440', 'frames': 2000, 'runs': 3,
                'presets': {'high': {'arrival': sample}},
            }))

            proc = subprocess.run(
                [sys.executable, str(MEASURE_PY), 'compare', str(before_path), str(after_path)],
                capture_output=True, text=True,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn('Mismatched preset/path sets', proc.stderr)
            self.assertIn('ultra/arrival', proc.stderr)


if __name__ == '__main__':
    unittest.main()
