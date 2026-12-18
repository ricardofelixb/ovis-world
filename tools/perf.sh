#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
    echo 'Usage: tools/perf.sh [--world meridian|testbench] --preset low|medium|high|ultra --res 1920x1080|2560x1440|3840x2160 --path arrival|walk-to-desk|orbit|dusk-transition|reading-rain|all' >&2
    exit 2
}
world=meridian preset=high res=2560x1440 path=arrival
while (($#)); do
    (($# >= 2)) || usage
    case $1 in
        --world) world=$2 ;;
        --preset) preset=$2 ;;
        --res) res=$2 ;;
        --path) path=$2 ;;
        *) usage ;;
    esac
    shift 2
done
case $path in
    all|dusk-transition|reading-rain) [[ $world == meridian ]] || usage ;;
    arrival|walk-to-desk|orbit) [[ $world =~ ^(meridian|testbench)$ ]] || usage ;;
    *) usage ;;
esac
[[ $preset =~ ^(low|medium|high|ultra)$ ]] || usage
[[ $res =~ ^(1920x1080|2560x1440|3840x2160)$ ]] || usage
mkdir -p review/perf/out
out=$(mktemp -d "review/perf/out/$(date -u +%Y%m%dT%H%M%S)-XXXXXX")
if [[ $path == all ]]; then
    bun companion/test/acceptance/bench.ts "$preset" "$res" "$PWD/$out" "$(git rev-parse HEAD)" "$(uname -sr)"
    summaries=("$out"/*/summary.json)
    printf '%s\n' "${summaries[@]}"
    if [[ $res == 2560x1440 ]]; then
        tools/perf-compare.sh review/perf/budgets.yaml "${summaries[@]}"
    fi
    exit 0
fi
# A fixed SubViewport renders the workload regardless of desktop tiling.
timeout 90 tools/godot.sh --path game --display-driver x11 --position 5000,5000 --resolution 2x2 \
    --audio-driver Dummy --disable-vsync --script res://core/perf/bench.gd -- \
    "$preset" "$res" "$path" "$PWD/$out" "$(git rev-parse HEAD)" "desktop" "$(uname -sr)" "$world"
test -s "$out/summary.json" && test -s "$out/frames.csv" || exit 1
echo "$out/summary.json"
