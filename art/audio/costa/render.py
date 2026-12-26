"""Render the Costa stems and a mono listening copy. No audio device I/O."""
import argparse
from pathlib import Path
import re
import subprocess

import numpy as np

from studio import RATE, Sound, library, place


INPUT = ["ffmpeg", "-hide_banner", "-nostats", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-"]
SHOTS = {"costa_chime.ogg"}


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
    # Static trim keeps cove swells, olive-wood pops and bronze-chime decays intact.
    x = x - float(np.mean(x))
    x = x * (.7 / np.max(np.abs(x)))
    loud, peak = measure(x)
    gain = min(target - loud, -1.3 - peak)
    return (x * 10 ** (gain / 20)).astype("<f4")


def soften(x: Sound, seconds: float) -> None:
    ramp = np.sin(np.linspace(0, np.pi / 2, round(seconds * RATE))) ** 2
    x[:len(ramp)] *= ramp
    x[-len(ramp):] *= ramp[::-1]


def reflect(x: Sound) -> Sound:
    # Sun-baked Mediterranean limestone loggia early reflections.
    wet = x.copy()
    for delay, gain in ((.0062, .14), (.0165, -.085), (.0310, .062), (.0495, .036)):
        n = round(delay * RATE)
        wet[n:] += gain * x[:-n]
    wet -= float(np.mean(wet))
    soften(wet, .001)
    wet[-5760:] *= np.linspace(1, 0, 5760) ** 2
    return wet


def decode(path: Path) -> Sound:
    pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"])
    return np.frombuffer(pcm, "<f4")


def encode(path: Path, x: Sound, loop: bool = True) -> None:
    if path.suffix == ".wav":
        subprocess.run([*INPUT, "-v", "error", "-bitexact", "-c:a", "pcm_s16le", path],
                       input=x.tobytes(), check=True)
        return
    if not loop:
        subprocess.run([*INPUT, "-v", "error", "-bitexact", "-c:a", "libvorbis", "-q:a", "4", "-y", path],
                       input=x.tobytes(), check=True)
        return
    # Vorbis encodes the end blocks separately. Rotate the periodic signal
    # to a gentle crossing and check the actual decoded join before keeping it.
    crossings = np.flatnonzero((x[:-1] < 0) & (x[1:] >= 0))
    slope = x[crossings + 1] - x[crossings]
    best_step = float("inf")
    best_bytes = b""
    for cut in crossings[np.argsort(slope)[:16]]:
        subprocess.run([*INPUT, "-v", "error", "-bitexact", "-c:a", "libvorbis", "-q:a", "4", "-y", path],
                       input=np.roll(x, -1 - cut).tobytes(), check=True)
        decoded = decode(path)
        step = float(abs(decoded[0] - decoded[-1]) / np.diff(decoded).std())
        if step < best_step:
            best_step = step
            best_bytes = path.read_bytes()
        if best_step < .35:
            return
    if best_step < 1.0:
        path.write_bytes(best_bytes)
        return
    raise ValueError(f"No clean Vorbis join for {path}")


def demo(stems: Path) -> Sound:
    mix = np.zeros(40 * RATE)
    t = np.arange(len(mix)) / RATE
    night = np.clip((t - 12) / 6, 0, 1)
    squall = np.clip((t - 22) / 6, 0, 1)
    for name, gain in (
        ("costa_surf", .44 * (1 - .45 * squall)),
        ("costa_breeze", .32 * (1 - .65 * squall)),
        ("costa_hearth", .36 * (.40 + .60 * night)),
        ("costa_night", .34 * night * (1 - .55 * squall)),
        ("costa_squall", .50 * squall),
    ):
        mix += gain * np.resize(decode(stems / f"{name}.ogg"), len(mix))
    place(mix, 3.5, .42 * decode(stems / "costa_chime.ogg"))
    mix -= float(np.mean(mix))
    soften(mix, 1.2)
    return master(mix, -26)


def render(out: Path) -> None:
    out = out.resolve()
    stems = out / "stems"
    stems.mkdir(parents=True)
    for file, x in library():
        is_shot = file in SHOTS
        audio = master(reflect(x), -20) if is_shot else master(x, -30)
        encode(stems / file, audio, loop=not is_shot)
    encode(out / "demo.wav", demo(stems), loop=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="fresh scratch directory outside the checkout")
    render(parser.parse_args().output)
