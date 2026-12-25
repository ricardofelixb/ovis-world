#!/usr/bin/env python3
"""Run world FPS benchmarks and compare before/after snapshots."""

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
import statistics
import subprocess
import sys
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[4]
VALID_WORLDS = ("meridian", "selva")
VALID_PRESETS = ("low", "medium", "high", "ultra")
MEDIAN_METRICS = (
    "p50_ms",
    "p95_ms",
    "p99_ms",
    "p99_9_ms",
    "max_ms",
    "median_fps",
    "low_1_fps",
    "low_0_1_fps",
)


def parse_tail_breakdown(csv_path: Path) -> tuple[float, float | None]:
    """Return mean CPU and GPU ms across the slowest 1% of frames."""
    rows: list[tuple[float, float, float | None]] = []
    with csv_path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            total = float(row["total_ms"])
            cpu = float(row["cpu_ms"])
            gpu_raw = (row.get("gpu_ms") or "").strip()
            gpu = float(gpu_raw) if gpu_raw else None
            rows.append((total, cpu, gpu))
    if not rows:
        return 0.0, None
    rows.sort(key=lambda item: item[0])
    tail_count = max(1, (len(rows) + 99) // 100)
    tail = rows[-tail_count:]
    cpu_avg = sum(item[1] for item in tail) / len(tail)
    gpu_values = [item[2] for item in tail if item[2] is not None and item[2] > 0.0]
    gpu_avg = sum(gpu_values) / len(gpu_values) if gpu_values else None
    return cpu_avg, gpu_avg


def run_once(
    perf_bin: str,
    world: str,
    preset: str,
    res: str,
    frames: int,
    paths: str = "all",
) -> dict[str, dict[str, Any]]:
    runner = Path(perf_bin)
    cwd = REPO_ROOT if not runner.is_absolute() else None
    cmd = [
        str(REPO_ROOT / runner) if cwd is not None else perf_bin,
        "--world", world,
        "--preset", preset,
        "--res", res,
        "--live",
        "--path", paths,
        "--frames", str(frames),
        "--no-gate",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"Benchmark command failed ({proc.returncode}): {' '.join(cmd)}")

    results: dict[str, dict[str, Any]] = {}
    for line in proc.stdout.splitlines():
        candidate = line.strip()
        if not candidate.endswith("/summary.json"):
            continue
        summary_path = Path(candidate)
        if not summary_path.is_absolute() and cwd is not None:
            summary_path = cwd / summary_path
        if not summary_path.is_file():
            continue
        data = json.loads(summary_path.read_text())
        csv_path = summary_path.with_name("frames.csv")
        tail_cpu, tail_gpu = parse_tail_breakdown(csv_path) if csv_path.is_file() else (0.0, None)
        data["tail_cpu_ms"] = tail_cpu
        data["tail_gpu_ms"] = tail_gpu
        data["summary_path"] = str(summary_path)
        results[data["path"]] = data

    if not results:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"No summary.json paths produced by: {' '.join(cmd)}")
    return results


def aggregate_runs(run_results: list[dict[str, dict[str, Any]]]) -> dict[str, dict[str, Any]]:
    paths = list(run_results[0].keys())
    expected = set(paths)
    for idx, run in enumerate(run_results[1:], start=2):
        if set(run.keys()) != expected:
            raise SystemExit(
                f"Run {idx} produced paths {sorted(run.keys())}, expected {sorted(expected)}"
            )
    aggregated: dict[str, dict[str, Any]] = {}
    for path in paths:
        samples = [run[path] for run in run_results]
        entry: dict[str, Any] = {}
        for key in MEDIAN_METRICS:
            values = [float(sample[key]) for sample in samples if key in sample]
            entry[key] = round(statistics.median(values), 3) if values else 0.0

        tail_cpus = [float(sample["tail_cpu_ms"]) for sample in samples]
        tail_gpus = [float(sample["tail_gpu_ms"]) for sample in samples if sample.get("tail_gpu_ms") is not None]
        entry["tail_cpu_ms"] = round(statistics.median(tail_cpus), 3) if tail_cpus else 0.0
        entry["tail_gpu_ms"] = round(statistics.median(tail_gpus), 3) if tail_gpus else None

        warnings: list[str] = []
        for sample in samples:
            for warning in sample.get("warnings", []):
                if warning not in warnings:
                    warnings.append(warning)
        entry["warnings"] = warnings
        entry["summaries"] = [sample["summary_path"] for sample in samples]
        aggregated[path] = entry
    return aggregated


def format_tail_viewport(metrics: dict[str, Any]) -> str:
    cpu = metrics.get("tail_cpu_ms")
    gpu = metrics.get("tail_gpu_ms")
    cpu_str = f"{float(cpu):.2f}" if cpu is not None else "unavailable"
    gpu_str = f"{float(gpu):.2f}" if gpu is not None else "unavailable"
    return f"{cpu_str} / {gpu_str}"


def table_heading(report: dict[str, Any]) -> str:
    runs = report.get("runs")

    def describe(count: Any) -> str:
        return "1 run" if count == 1 else f"median of {count} runs"

    label = ", ".join(f"{preset} {describe(count)}" for preset, count in runs.items()) if isinstance(runs, dict) else describe(runs)
    world = str(report.get("world", "meridian")).capitalize()
    return f"{world} {report.get('resolution')}, {report.get('frames')} frames/path, {label}:"


def format_run_table(report: dict[str, Any]) -> str:
    lines = [
        table_heading(report),
        "",
        "| Preset | Path | 0.1% Low FPS | 1% Low FPS | Median FPS | p99.9 ms | p99 ms | p50 ms | Max ms | Viewport CPU / GPU ms (slowest 1%) |",
        "|---|---|---:|---:|---:|---:|---:|---:|---:|---|",
    ]
    for preset, paths in report["presets"].items():
        for path, m in paths.items():
            lines.append(
                f"| {preset} | {path} | {m['low_0_1_fps']:.1f} | {m['low_1_fps']:.1f} | "
                f"{m['median_fps']:.1f} | {m['p99_9_ms']:.2f} | {m['p99_ms']:.2f} | "
                f"{m['p50_ms']:.2f} | {m['max_ms']:.2f} | {format_tail_viewport(m)} |"
            )
    return "\n".join(lines)


def fmt_delta(before: float, after: float, precision: int) -> str:
    delta = after - before
    sign = "+" if delta >= 0 else ""
    return f"{before:.{precision}f} -> {after:.{precision}f} ({sign}{delta:.{precision}f})"


def snapshot_keys(snapshot: dict[str, Any]) -> set[tuple[str, str]]:
    keys: set[tuple[str, str]] = set()
    for preset, paths in snapshot.get("presets", {}).items():
        for path in paths:
            keys.add((preset, path))
    return keys


def format_compare(before: dict[str, Any], after: dict[str, Any]) -> str:
    before_keys = snapshot_keys(before)
    after_keys = snapshot_keys(after)
    if not before_keys or not after_keys:
        raise SystemExit("Snapshots must contain at least one preset/path entry.")
    missing_in_after = sorted(before_keys - after_keys)
    missing_in_before = sorted(after_keys - before_keys)
    if missing_in_after or missing_in_before:
        parts: list[str] = []
        if missing_in_after:
            parts.append("missing in after: " + ", ".join(f"{p}/{path}" for p, path in missing_in_after))
        if missing_in_before:
            parts.append("missing in before: " + ", ".join(f"{p}/{path}" for p, path in missing_in_before))
        raise SystemExit("Mismatched preset/path sets between snapshots (" + "; ".join(parts) + ").")

    lines: list[str] = []
    differences = [
        f"{key}: {before.get(key, 'unknown')} -> {after.get(key, 'unknown')}"
        for key in ("world", "resolution", "frames", "runs", "display_driver")
        if before.get(key) != after.get(key)
    ]
    if differences:
        lines.append("WARNING: Snapshot settings differ: " + ", ".join(differences))
        lines.append("")

    lines.extend([
        table_heading(after),
        "",
        "| Preset | Path | 0.1% Low FPS | 1% Low FPS | Median FPS | p99.9 ms | p99 ms | p50 ms | Viewport CPU / GPU ms (after, slowest 1%) |",
        "|---|---|---|---|---|---|---|---|---|",
    ])

    regressions: list[str] = []
    for preset, after_paths in after.get("presets", {}).items():
        before_paths = before["presets"][preset]
        for path, a in after_paths.items():
            b = before_paths[path]
            lines.append(
                f"| {preset} | {path} "
                f"| {fmt_delta(b['low_0_1_fps'], a['low_0_1_fps'], 1)} "
                f"| {fmt_delta(b['low_1_fps'], a['low_1_fps'], 1)} "
                f"| {fmt_delta(b['median_fps'], a['median_fps'], 1)} "
                f"| {fmt_delta(b['p99_9_ms'], a['p99_9_ms'], 2)} "
                f"| {fmt_delta(b['p99_ms'], a['p99_ms'], 2)} "
                f"| {fmt_delta(b['p50_ms'], a['p50_ms'], 2)} "
                f"| {format_tail_viewport(a)} |"
            )
            for label, key in (("0.1% low FPS", "low_0_1_fps"), ("1% low FPS", "low_1_fps"), ("median FPS", "median_fps")):
                if b[key] > 0 and (a[key] - b[key]) / b[key] < -0.05:
                    pct = ((a[key] - b[key]) / b[key]) * 100.0
                    regressions.append(f"{preset}/{path} {label} {pct:.1f}%")

    if regressions:
        lines.append("")
        lines.append("Regressions (>5% FPS drop): " + ", ".join(regressions))
    return "\n".join(lines)


def cmd_run(args: argparse.Namespace) -> int:
    if args.world not in VALID_WORLDS:
        raise SystemExit(f"Invalid world: {args.world}. Choose from {', '.join(VALID_WORLDS)}")
    presets = [item.strip() for item in args.presets.split(",") if item.strip()]
    if not presets or any(p not in VALID_PRESETS for p in presets):
        raise SystemExit(f"Invalid presets: {args.presets}. Choose from {', '.join(VALID_PRESETS)}")
    counts = [int(item) if item.strip().isdecimal() else 0 for item in args.runs.split(",")]
    if args.frames <= 0 or min(counts) <= 0:
        raise SystemExit("--frames and --runs must be positive integers")
    if len(counts) not in (1, len(presets)):
        raise SystemExit("--runs takes one count, or one for each preset")
    runs = dict(zip(presets, counts if len(counts) > 1 else counts * len(presets)))

    report: dict[str, Any] = {
        "world": args.world,
        "resolution": args.res,
        "frames": args.frames,
        "runs": counts[0] if len(set(counts)) == 1 else runs,
        "presets": {},
    }

    meta_captured = False
    for preset in presets:
        run_results: list[dict[str, dict[str, Any]]] = []
        for index in range(1, runs[preset] + 1):
            print(f"[{args.world}/{preset}] run {index}/{runs[preset]} ({args.frames} frames @ {args.res})...", file=sys.stderr)
            result = run_once(args.perf_bin, args.world, preset, args.res, args.frames, args.paths)
            if not meta_captured:
                sample = next(iter(result.values()))
                for key in ("commit", "cpu", "gpu", "driver", "kernel", "backend", "display_driver"):
                    if key in sample:
                        report[key] = sample[key]
                meta_captured = True
            run_results.append(result)
        report["presets"][preset] = aggregate_runs(run_results)

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, indent=2) + "\n")
    print(format_run_table(report))
    print(f"\nSaved snapshot: {out_path}", file=sys.stderr)
    return 0


def cmd_compare(args: argparse.Namespace) -> int:
    before = json.loads(Path(args.before).read_text())
    after = json.loads(Path(args.after).read_text())
    print(format_compare(before, after))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Measure and compare world FPS snapshots.")
    subparsers = parser.add_subparsers(dest="command", required=True)

    run_parser = subparsers.add_parser("run", help="Benchmark a playable world and save an FPS snapshot.")
    run_parser.add_argument("--world", default="meridian", help="Playable world to benchmark (default: meridian)")
    run_parser.add_argument("--presets", default="ultra,high", help="Comma-separated presets (default: ultra,high)")
    run_parser.add_argument("--paths", default="all", help="Comma-separated paths, including pan-mouse and pan-no-blur (default: all)")
    run_parser.add_argument("--res", default="2560x1440", help="Resolution (default: 2560x1440)")
    run_parser.add_argument("--frames", type=int, default=2000, help="Frames per path (default: 2000)")
    run_parser.add_argument("--runs", default="1", help="Runs per preset, or one count for each preset like 3,1. Takes the median if repeated (default: 1)")
    run_parser.add_argument("--out", required=True, help="Output JSON snapshot path")
    run_parser.add_argument("--perf-bin", default="tools/perf.sh", help="Benchmark runner path (default: tools/perf.sh)")
    run_parser.set_defaults(func=cmd_run)

    cmp_parser = subparsers.add_parser("compare", help="Compare before and after snapshots.")
    cmp_parser.add_argument("before", help="Baseline JSON snapshot")
    cmp_parser.add_argument("after", help="After-optimization JSON snapshot")
    cmp_parser.set_defaults(func=cmd_compare)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
