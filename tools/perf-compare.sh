#!/usr/bin/env bash
set -euo pipefail
budgets=${1:?Usage: tools/perf-compare.sh budgets.yaml [summary.json ...]}
shift
if (($# == 0)); then
    shopt -s nullglob
    set -- "$(dirname "$budgets")"/out/*/summary.json
fi
(($#)) || { echo 'No performance summaries' >&2; exit 1; }
bun - "$budgets" "$@" <<'JS'
const [budget, ...files] = Bun.argv.slice(2);
const {hard_p99_ms: hard, high_1440p_goal_ms: goal} = Bun.YAML.parse(await Bun.file(budget).text());
const valid = value => Number.isFinite(value) && value > 0;
if (!valid(hard) || !valid(goal)) throw Error('Invalid budgets');
for (const file of files) {
    const {preset, resolution, p95_ms, p99_ms} = await Bun.file(file).json();
    if (!valid(p95_ms) || !valid(p99_ms) || p99_ms < p95_ms || !preset || !resolution)
        throw Error(`Invalid timing summary: ${file}`);
    console.log(`${file} ${preset} ${resolution}: p99 ${p99_ms} ms / ${hard} ms ${p99_ms > hard ? 'FAIL' : 'PASS'}`);
    if (p99_ms > hard) process.exitCode = 1;
    if (preset === 'high' && resolution === '2560x1440')
        console.log(`High goal: p95 ${p95_ms} ms / ${goal} ms ${p95_ms > goal ? 'MISS' : 'PASS'}`);
}
if (process.exitCode === 1)
    console.error('If the GPU was shared, compare base and change under similar load. Rerun on the otherwise idle reference desktop for absolute p99.');
JS
