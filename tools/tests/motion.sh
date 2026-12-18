#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
clip=review/out/motion/harness-orbit.mp4
tools/motion-clip.sh harness-orbit --world testbench
first=$(sha256sum "$clip")
tools/motion-clip.sh harness-orbit --world testbench
sha256sum --check <<< "$first"
[[ $(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate,nb_frames \
    -of csv=p=0 "$clip") == 30/1,60 ]]
# A repeated still isn't a camera path.
frames=$(ffmpeg -v error -i "$clip" -vf 'select=not(mod(n\,15))' -fps_mode passthrough -f framemd5 -)
[[ $(grep -v '^#' <<< "$frames" | awk '{print $NF}' | sort -u | wc -l) == 4 ]]
