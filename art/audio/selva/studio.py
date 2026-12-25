"""Selva rainforest pavilion. Frequencies in Hz, time in seconds, mono throughout."""
from collections.abc import Iterator, Sequence
from pathlib import Path
import subprocess

import numpy as np
from numpy.random import Generator


Sound = np.ndarray
Triple = tuple[float, float, float]
RATE = 48000
TAU = 2 * np.pi


def clock(seconds: float) -> Sound:
    return np.arange(round(seconds * RATE)) / RATE


def band(rng: Generator, t: Sound, center: float, width: float) -> Sound:
    """Unit RMS air or friction, drawn only on whole cycles of this buffer."""
    spectrum = np.zeros(len(t) // 2 + 1, complex)
    bins = min(len(spectrum), 1 + int((center + 4 * width) * len(t) / RATE))
    f = np.arange(1, bins) * RATE / len(t)
    phase = rng.standard_normal(len(f)) + 1j * rng.standard_normal(len(f))
    spectrum[1:bins] = phase * np.exp(-.5 * ((f - center) / width) ** 2)
    x = np.fft.irfft(spectrum, n=len(t))
    return x / x.std()


def place(track: Sound, at: float, sound: Sound) -> None:
    """Wrap tails across the join, even for events near the last sample."""
    i = round(at * RATE) % len(track)
    n = min(len(sound), len(track) - i)
    track[i:i+n] += sound[:n]
    track[:len(sound)-n] += sound[n:]


def modes(t: Sound, hz: float, decay: float, partials: Sequence[Triple], attack: float = .0006) -> Sound:
    """Impact response: each mode has its own tuning, strength and damping."""
    x = sum(gain * np.sin(TAU * hz * ratio * t) * np.exp(-t / (decay * sustain))
            for ratio, gain, sustain in partials)
    return x * (1 - np.exp(-t / attack))


def chime() -> Sound:
    # Warm wooden/bamboo marimba arrival phrase: D4 -> F#4 -> A4 with soft yarn mallet.
    rng = np.random.default_rng(5106)
    duration = 2.5
    t = clock(duration)
    x = np.zeros_like(t)
    notes = [(0.0, 293.66, .82), (.26, 369.99, .88), (.55, 440.00, 1.0)]
    for at, hz, gain in notes:
        u = t[:len(t) - round(at * RATE)]
        bar = modes(u, hz, .44, [
            (1.0, 1.0, 1.0),
            (1.0025, .22, .84),
            (2.0, .30, .48),
            (2.76, .11, .16),
            (3.98, .25, .26),
        ], .007)
        mallet = modes(u, hz * .82, .016, [(1, .20, 1), (1.72, .10, .55)], .0012)
        mallet += .07 * band(rng, u, 820, 320) * np.exp(-u / .006) * (1 - np.exp(-u / .0012))
        place(x, at, gain * (bar + mallet))
    return x


def field(name: str, start: int, duration: int, filters: str) -> Sound:
    path = Path(__file__).with_name("field") / f"{name}.mp3"
    raw = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", path, "-ss", str(start), "-t", str(duration),
        "-af", filters, "-ar", str(RATE), "-ac", "1", "-f", "f32le", "-",
    ])
    return np.frombuffer(raw, "<f4")


def loop(name: str, start: int, duration: int, filters: str) -> Sound:
    # Overlap two seconds at equal power. Keep calls at their recorded pitch.
    take = field(name, start, duration + 2, filters)
    if len(take) != (duration + 2) * RATE:
        raise ValueError(f"Short field recording: {name}")
    angle = np.linspace(0, np.pi / 2, 2 * RATE)
    x = take[:-len(angle)].copy()
    x[:len(angle)] = take[-len(angle):] * np.cos(angle) + x[:len(angle)] * np.sin(angle)
    return x


def library() -> Iterator[tuple[str, Sound]]:
    # Stagger the loop periods so water, wind and bird phrases drift apart.
    yield "selva_waterfall.ogg", loop("waterfall", 7, 37, "highpass=f=50,lowpass=f=2800")
    yield "selva_river.ogg", loop("river", 15, 29, "highpass=f=110,lowpass=f=5800")
    yield "selva_wind.ogg", loop("wind", 36, 39, "highpass=f=120,lowpass=f=9000")
    # Remove recorder rumble from the dawn chorus and soften the insect band at night.
    yield "selva_jungle_day.ogg", loop("jungle_day", 2, 57, "highpass=f=700,highpass=f=350,lowpass=f=7600")
    yield "selva_birds.ogg", loop("birds", 55, 73, "highpass=f=900,lowpass=f=8000")
    yield "selva_jungle_night.ogg", loop("jungle_night", 14, 97, "highpass=f=260,lowpass=f=3300")
    yield "selva_rain_roof.ogg", loop("rain_roof", 18, 31, "highpass=f=70,lowpass=f=3900")
    yield "selva_thunder.wav", field("thunder", 0, 16, "highpass=f=34,afade=t=in:d=1.5,afade=t=out:st=12:d=4")
    yield "selva_chime.wav", chime()
