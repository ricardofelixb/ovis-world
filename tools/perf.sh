#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
    echo 'Usage: tools/perf.sh [--world meridian|selva|testbench] --preset low|medium|high|ultra --res 1920x1080|2560x1440|3840x2160 --path arrival|walk-to-desk|orbit|dusk-transition|reading-rain|all [--frames N] [--no-gate]
       --live --path NAME[,NAME] runs the paths of all, pan-mouse or pan-no-blur in the full game' >&2
    exit 2
}
world=meridian preset=high res=2560x1440 path=arrival frames=600 gate=gate live=0
while (($#)); do
    case $1 in
        --no-gate)
            gate=no-gate
            shift
            continue
            ;;
        --live)
            live=1
            shift
            continue
            ;;
        --world|--preset|--res|--path|--frames)
            (($# >= 2)) || usage
            ;;
        *) usage ;;
    esac
    case $1 in
        --world) world=$2 ;;
        --preset) preset=$2 ;;
        --res) res=$2 ;;
        --path) path=$2 ;;
        --frames) frames=$2 ;;
    esac
    shift 2
done
name='(arrival|walk-to-desk|orbit|desk-focus|reading-rain|dusk-transition|floor-tour|pan|pan-mouse|pan-no-blur)'
[[ $path != all ]] || live=1
if ((live)); then
    [[ $world =~ ^(meridian|selva)$ && $path =~ ^(all|$name(,$name)*)$ ]] || usage
else case $path in
    dusk-transition|reading-rain) [[ $world =~ ^(meridian|selva)$ ]] || usage ;;
    arrival|walk-to-desk|orbit) [[ $world =~ ^(meridian|selva|testbench)$ ]] || usage ;;
    *) usage ;;
esac; fi
[[ $preset =~ ^(low|medium|high|ultra)$ ]] || usage
[[ $res =~ ^(1920x1080|2560x1440|3840x2160)$ ]] || usage
[[ $frames =~ ^[1-9][0-9]*$ ]] || usage
mkdir -p review/perf/out
out=$(mktemp -d "review/perf/out/$(date -u +%Y%m%dT%H%M%S)-XXXXXX")
if ((live)); then
    bun companion/test/acceptance/bench.ts "$preset" "$res" "$PWD/$out" "$(git rev-parse HEAD)" "$(uname -sr)" "$frames" "$gate" "$path" "$world"
    summaries=("$out"/*/summary.json)
    printf '%s\n' "${summaries[@]}"
    if [[ $res == 2560x1440 ]]; then
        if [[ $gate == no-gate ]]; then
            tools/perf-compare.sh review/perf/budgets.yaml "${summaries[@]}" || true
        else
            tools/perf-compare.sh review/perf/budgets.yaml "${summaries[@]}"
        fi
    fi
    exit 0
fi
# A fixed SubViewport renders the workload regardless of tiling.
timeout_s=$(( frames > 600 ? (frames * 90 + 599) / 600 : 90 ))
timeout "$timeout_s" tools/render-godot.sh --path game --resolution 2x2 --disable-vsync \
    --audio-driver Dummy --script res://core/perf/bench.gd -- \
    "$preset" "$res" "$path" "$PWD/$out" "$(git rev-parse HEAD)" "desktop" "$(uname -sr)" "$world" "$frames" "$gate"
test -s "$out/summary.json" && test -s "$out/frames.csv" || exit 1
echo "$out/summary.json"
