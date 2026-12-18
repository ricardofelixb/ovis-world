"""Render the Meridian stems and a mono listening copy. No audio device I/O."""
import argparse
from pathlib import Path
import re
import subprocess

import numpy as np

from studio import RATE, Sound, library, place


INPUT = ["ffmpeg", "-hide_banner", "-nostats", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-"]


def measure(x: Sound) -> tuple[float, float]:
    # Give short strokes one full 400 ms integration block, without looping them.
    log = subprocess.run(
        [*INPUT, "-af", "apad=whole_len=19200,ebur128=peak=true:framelog=verbose", "-f", "null", "-"],
        input=x.astype("<f4").tobytes(), stderr=subprocess.PIPE, check=True,
    ).stderr.decode()
    loud = float(re.search(r"I:\s+(-?[\d.]+) LUFS", log)[1])
    peak = float(re.search(r"Peak:\s+(-?[\d.]+)", log)[1])
    return loud, peak


def master(x: Sound, target: float) -> Sound:
    # Static trim keeps passing trains, key releases and bell decays intact.
    x = x * (.7 / np.max(np.abs(x)))
    loud, peak = measure(x)
    gain = min(target - loud, -1.3 - peak)
    return (x * 10 ** (gain / 20)).astype("<f4")


def soften(x: Sound, seconds: float) -> None:
    ramp = np.sin(np.linspace(0, np.pi / 2, round(seconds * RATE))) ** 2
    x[:len(ramp)] *= ramp
    x[-len(ramp):] *= ramp[::-1]


def reflect(x: Sound) -> Sound:
    # Close reflections from the desktop, window and rear wall.
    wet = x.copy()
    for delay, gain in ((.0033, .14), (.0117, -.094), (.0192, .068), (.0311, .041)):
        n = round(delay * RATE)
        wet[n:] += gain * x[:-n]
    soften(wet, .001)
    wet[-2400:] *= np.linspace(1, 0, 2400) ** 2
    return wet


def decode(path: Path) -> Sound:
    pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"])
    return np.frombuffer(pcm, "<f4")


def encode(path: Path, x: Sound) -> None:
    if path.suffix == ".wav":
        subprocess.run([*INPUT, "-v", "error", "-bitexact", "-c:a", "pcm_s16le", path],
                       input=x.tobytes(), check=True)
        return
    # Vorbis encodes the end blocks separately. Rotate the periodic signal
    # to a gentle crossing and check the actual decoded join before keeping it.
    crossings = np.flatnonzero((x[:-1] < 0) & (x[1:] >= 0))
    slope = x[crossings + 1] - x[crossings]
    for cut in crossings[np.argsort(slope)[:16]]:
        subprocess.run([*INPUT, "-v", "error", "-bitexact", "-c:a", "libvorbis", "-q:a", "4", "-y", path],
                       input=np.roll(x, -1 - cut).tobytes(), check=True)
        decoded = decode(path)
        if abs(decoded[0] - decoded[-1]) < np.diff(decoded).std():
            return
    raise ValueError(f"No clean Vorbis join for {path}")


def demo(stems: Path) -> Sound:
    mix = np.zeros(40 * RATE)
    for name, gain in (("room_hvac", .62), ("rain_glass", .68), ("distant_city", .39), ("server_fans", .23)):
        mix += gain * np.resize(decode(stems / f"{name}.ogg"), len(mix))
    events = [(5.1, "lift_chime", .46), (9.4, "split_flap", .32), (13, "passing_train", .36),
              (22.8, "attention_bell", .41), (34.2, "completion_chirp", .45)]
    for start, order in ((2.4, "1423"), (10.9, "324"), (26.2, "4132"), (28, "23"), (30.4, "1241")):
        for i, key in enumerate(order):
            events.append((start + (0, .151, .36, .493)[i], f"key_{key}", .22 - .025 * i))
    for at, name, gain in events:
        place(mix, at, gain * decode(stems / f"{name}.wav"))
    soften(mix, 1.2)
    return master(mix, -26)


def render(out: Path) -> None:
    out = out.resolve()
    stems = out / "stems"
    stems.mkdir(parents=True)
    for file, x in library():
        audio = master(x, -30) if file.endswith(".ogg") else master(reflect(x), -20)
        encode(stems / file, audio)
    encode(out / "demo.wav", demo(stems))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="fresh scratch directory outside the checkout")
    render(parser.parse_args().output)
