# Meridian after hours

Original procedural sound design for the Ovis World office. [studio.py](studio.py) is the source of every sound, including the cue timings and voicings. No recordings, sample packs, presets, external media or model outputs enter the render. These are private project assets. Story e01s17 owns placement, Godot import settings and provenance records for the files it ships.

## Render outside the checkout

Run from the repository root with Python, NumPy and FFmpeg with `libvorbis`, `ebur128` and `ffprobe`. The reference run used Linux x86-64, Python 3.14.10, NumPy 2.5.5 and FFmpeg n9.1. Fixed PCG64 seeds and bitexact encoding make repeated runs deterministic on this toolchain. Math and codec versions can change the bytes.

```sh
out=$(mktemp -d)
python -B art/audio/meridian/render.py "$out"
python -B art/audio/meridian/test_render.py > "$out/qa.txt" 2>&1
printf '%s\n' "$out"
```

Pass any fresh scratch directory in place of `"$out"`. [render.py](render.py) writes `stems/` and a 40-second `demo.wav` mixed from the decoded stems. It never opens a playback device. The demo includes every sound and crosses every loop boundary. Only the stems are intended for placement, about 1.94 MB total.

## Sound map

All files are mono at 48 kHz. Loop the entire Ogg Vorbis streams, with no extra fades or silence. The different periods keep the beds from restarting together.

| File | Seconds | Detail |
| --- | ---: | --- |
| `room_hvac.ogg` | 24 | Slow vent damper over duct turbulence and a transformer hum |
| `distant_city.ogg` | 31 | Low street wash with engines and tyres passing gaps in the skyline |
| `server_fans.ogg` | 25 | Three drifting seven-blade rotors behind a grille |
| `rain_glass.ogg` | 32 | Fine spray, pane resonances and smaller secondary drops |
| `passing_train.wav` | 8.4 | Six cars, paired axle impacts and a falling motor pitch |
| `split_flap.wav` | 0.98 | Pawl and leaf impacts accelerate, slow and settle against a latch |
| `key_1.wav` to `key_4.wav` | 0.21 each | Complete strokes with releases at 81, 94, 74 and 106 ms |
| `lift_chime.wav` | 2.4 | Descending pair of felt-struck tines |
| `attention_bell.wav` | 1.85 | Single sustained strike with beating partials |
| `completion_chirp.wav` | 0.66 | Two short ascending notes with a soft pitch scoop |

The loops use whole cycles and wrapped impacts. The encoder rotates each bed to a low-slope crossing and rejects cuts where Vorbis introduces a step larger than a typical sample change. The 16-bit PCM shots include short room reflections and tapered tails.

## QA

[test_render.py](test_render.py) renders twice in temporary directories, compares SHA-256 hashes, probes formats and durations, checks key releases and shot endpoints, and measures the decoded files. For loops it checks the seam step against the standard deviation of sample differences, checks energy on both sides and meters two turns including the join.

Static gain targets integrated mono levels of -30 LUFS per bed, -20 per cue and -26 for the demo. QA allows 0.6 LU either side and requires at most -1 dBTP. Only the meter pads short strokes to one 400 ms EBU R128 block. Use the mix as a reference for relative gains, not as a runtime layer.
