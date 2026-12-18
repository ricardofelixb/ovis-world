#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == night-rain ]] || { echo 'usage: tools/audio-check.sh night-rain' >&2; exit 2; }
out=$(mktemp -d)
echo "Night rain: $out"
export XDG_DATA_HOME="$out/profile"
timeout 120 tools/godot.sh --path game --display-driver x11 --position 5000,5000 --audio-driver Dummy \
  --fixed-fps 10 --write-movie "$out/stereo.png" \
  --script res://tests/interaction/night_rain.gd --quit-after 400 2>&1 | tee "$out/render.log"
if grep -q 'ERROR:' "$out/render.log"; then exit 1; fi
# The PNG sequence is incidental; retain the WAV and inspection plots.
rm "$out"/stereo[0-9]*.png
cd "$out"
ffmpeg -v error -i stereo.wav -af bs2b -c:a pcm_s24le binaural.wav
for mode in stereo binaural; do
  ffmpeg -v error -i "$mode.wav" -lavfi 'showspectrumpic=s=1170x360:scale=log:fscale=log:legend=0' "$mode-spectrum.png"
  ffmpeg -v error -i "$mode.wav" -lavfi 'showwavespic=s=1170x160:split_channels=1:scale=sqrt' "$mode-wave.png"
  # Remove the 1 kHz calibration tone for both bed readings; skip filter startup.
  for section in 'lift 0 6' 'board 6 6' 'stool 12 27' 'bed 15 6' 'duck 23 5' 'voice 23 5' 'bell 32.8 3' 'all 0 39'; do
    read -r label start length <<< "$section"
    filter=ebur128=peak=true
    if [[ $label == bed || $label == duck ]]; then filter="bandreject=f=1000:t=h:w=100,atrim=start=0.1,$filter"; fi
    ffmpeg -nostats -ss "$start" -t "$length" -i "$mode.wav" -af "$filter" -f null - 2>&1 |
      awk -v mode="$mode" -v name="$label" '/Integrated loudness:/{s=1} s && $1=="I:"{i=$2} s && $1=="Peak:"{print mode,name,i,$2}'
  done
done | tee meters.txt
awk '
  NF!=4 || $3 !~ /^-?[0-9.]+$/ || $4 !~ /^-?[0-9.]+$/ || $4 > -1 {bad=1}
  {l[$1,$2]=$3}
  END {
    split("stereo binaural",modes)
    for (i in modes) {
      m=modes[i]; bed=l[m,"bed"]; depth=bed-l[m,"duck"]
      print m, "desk LUFS", bed, "duck dB", depth
      if (bed < -33 || bed > -27 || depth < 7 || depth > 9) bad=1
    }
    voice=l["stereo","voice"]
    bell=l["stereo","bell"]
    exit (bad || NR!=16 || voice < -17 || voice > -15 || bell < -23 || bell > -17)
  }' meters.txt
