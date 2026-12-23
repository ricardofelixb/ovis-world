"""Cut the footstep stems from CC0 recordings on Freesound.

sturmankin's sneakers supply wood and glazed tile, Alpaca_Audio the carpet.

    python -B art/audio/footsteps/cut.py SOURCES OUTPUT

SOURCES holds each recording named by its Freesound id, such as 273407.ogg.
Every step keeps its own heel strike and push-off. The cutter removes the steady
background, picks the most typical steps for each foot, evens out their level
and adds the short reflections of the room they play in.
"""
import subprocess
import sys
import wave
from pathlib import Path

import numpy as np

RATE = 48000
PER_FOOT = 4
LEAD = 0.004
# Surface: gait: Freesound id, seconds kept. Longer than the push-off, shorter than the next heel.
SOURCES = {
    'oak': {'run': (273407, 0.31), 'walk': (273374, 0.40)},
    'travertine': {'run': (272159, 0.31), 'walk': (272157, 0.40)},
    'rug': {'run': (804975, 0.30), 'walk': (804979, 0.40)},
}
# Reflection level, seconds to fall 60 dB, highest reflected frequency.
ROOMS = {'oak': (0.16, 0.30, 4200), 'travertine': (0.26, 0.42, 6500), 'rug': (0.07, 0.22, 2200)}
TAIL = 0.12
LEVEL = {'oak': 0.115, 'travertine': 0.090, 'rug': 0.080}
PEAK = 0.90
HIGH_PASS = {'oak': 45, 'travertine': 45, 'rug': 60}
# The pocket recorder lost the weight below 160 Hz. A thick wool rug muffles more than office carpet.
WEIGHT = {'oak': 2.0, 'travertine': 1.5, 'rug': 1.0}
MUFFLE = {'oak': None, 'travertine': None, 'rug': 900}


def load(path: Path) -> np.ndarray:
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', path, '-f', 'f32le', '-ar', str(RATE), '-ac', '1', '-'],
                         check=True, capture_output=True).stdout
    return np.frombuffer(raw, np.float32).astype(float)


def denoise(x: np.ndarray, high_pass: float) -> np.ndarray:
    """Turn down each band where it sits near its own quietest moments."""
    size, hop = 1024, 256
    window = np.hanning(size + 1)[:-1]
    x = np.pad(x, size)
    starts = np.arange(0, len(x) - size, hop)
    spectra = np.fft.rfft(x[starts[:, None] + np.arange(size)] * window)
    power = np.abs(spectra) ** 2
    noise = np.percentile(power, 20, axis=0) * 2.2
    gain = np.clip(1 - 1.6 * noise / (power + 1e-15), 0.03, 1) ** 0.5
    # Average neighbours so isolated bins do not chirp.
    for axis, width in ((0, 3), (1, 5)):
        gain = np.apply_along_axis(np.convolve, axis, gain, np.ones(width) / width, 'same')
    freqs = np.fft.rfftfreq(size, 1 / RATE)
    gain = gain * (freqs ** 4 / (freqs ** 4 + high_pass ** 4))
    out = np.zeros(len(x))
    frames = np.fft.irfft(spectra * gain) * window
    for start, frame in zip(starts, frames):
        out[start:start + size] += frame
    return out[size:-size] / 1.5


def envelope(x: np.ndarray, width: float) -> np.ndarray:
    n = int(width * RATE)
    return 10 * np.log10(np.convolve(x * x, np.ones(n) / n, 'same')[::48] + 1e-12)


def onsets(x: np.ndarray, running: bool) -> list[int]:
    """Heel strikes in samples. A push-off never follows closer than a new step."""
    level = envelope(x, 0.008)
    loud = np.percentile(level, 99) - 15
    gap = 290 if running else 520
    found, i = [], 20
    while i < len(level) - 600:
        if level[i] > loud and level[i] > level[i - 12] + 8:
            fine = np.abs(x[(i - 14) * 48:(i + 14) * 48])
            found.append((i - 14) * 48 + int(np.argmax(fine > 0.18 * fine.max())))
            i += gap
        else:
            i += 1
    return found


def pick(x: np.ndarray, strikes: list[int], seconds: float, running: bool) -> list[list[np.ndarray]]:
    """The most typical steps of each foot, judged by loudness over time and tone."""
    period = np.median(np.diff(strikes))
    length = int(seconds * RATE)
    clips, shapes, feet = [], [], []
    foot = 0
    for i, at in enumerate(strikes):
        if i:
            foot = (foot + round((at - strikes[i - 1]) / period)) % 2
        begin = at - int(LEAD * RATE)
        if begin < 0 or begin + length > len(x):
            continue
        # A missed or early neighbour means a stumble, a turn or a stray knock.
        near = [abs(abs(strikes[j] - at) / period - 1) < 0.15 for j in (i - 1, i + 1) if 0 <= j < len(strikes)]
        if not all(near):
            continue
        clip = x[begin:begin + length].copy()
        tone = np.log10(np.abs(np.fft.rfft(clip)) + 1e-6)
        bands = [tone[int(a * seconds):int(b * seconds)].mean() * 20
                 for a, b in zip((50, 120, 250, 500, 1000, 2000, 4000), (120, 250, 500, 1000, 2000, 4000, 9000))]
        clips.append(clip)
        shapes.append(np.concatenate([envelope(clip, 0.02)[::20], bands]))
        feet.append(foot)
    shape = np.array(shapes)
    odd = np.abs(shape - np.median(shape, axis=0)).mean(axis=1)
    return [[clips[i] for i in np.argsort(odd) if feet[i] == side][:PER_FOOT] for side in (0, 1)]


def room(surface: str, rng: np.random.Generator) -> np.ndarray:
    gain, decay, top = ROOMS[surface]
    n = int(TAIL * RATE)
    t = np.arange(n) / RATE
    tail = rng.standard_normal((2, n)) * np.exp(-6.9 * t / decay) * (t > 0.011) * 0.035
    for at in (0.0068, 0.0113, 0.0171, 0.0242, 0.0337):
        for side in (0, 1):
            tail[side, int((at + rng.uniform(-0.0012, 0.0012)) * RATE)] += rng.choice([-1, 1]) * np.exp(-6.9 * at / decay)
    freqs = np.fft.rfftfreq(n, 1 / RATE)
    return gain * np.fft.irfft(np.fft.rfft(tail) / (1 + (freqs / top) ** 2), n)


def tone(clip: np.ndarray, surface: str) -> np.ndarray:
    freqs = np.fft.rfftfreq(2 * len(clip), 1 / RATE)
    gain = 1 + (WEIGHT[surface] - 1) / (1 + (freqs / 160) ** 4)
    if MUFFLE[surface]:
        gain /= np.sqrt(1 + (freqs / MUFFLE[surface]) ** 2)
    return np.fft.irfft(np.fft.rfft(clip, 2 * len(clip)) * gain)[:len(clip)]


def finish(clip: np.ndarray, surface: str, foot: int, rng: np.random.Generator) -> np.ndarray:
    clip = tone(clip, surface)
    fade_in, fade_out = int(0.002 * RATE), int(0.07 * RATE)
    clip[:fade_in] *= np.linspace(0, 1, fade_in)
    clip[-fade_out:] *= np.cos(np.linspace(0, np.pi / 2, fade_out)) ** 2
    impulse = room(surface, rng)
    total = len(clip) + impulse.shape[1]
    pan = (-1 if foot == 0 else 1) * rng.uniform(0.10, 0.14)
    out = np.array([np.fft.irfft(np.fft.rfft(clip, total) * np.fft.rfft(impulse[side], total), total) for side in (0, 1)])
    out[0, :len(clip)] += clip * np.sqrt(1 - pan)
    out[1, :len(clip)] += clip * np.sqrt(1 + pan)
    out[:, -fade_out:] *= np.linspace(1, 0, fade_out)
    return out


def main(sources: Path, output: Path) -> None:
    output.mkdir(parents=True, exist_ok=True)
    for surface, gaits in SOURCES.items():
        for gait, (sound, seconds) in gaits.items():
            rng = np.random.Generator(np.random.PCG64(sound))
            x = denoise(load(sources / f'{sound}.ogg'), HIGH_PASS[surface])
            strikes = onsets(x, gait == 'run')
            chosen = pick(x, strikes, seconds, gait == 'run')
            print(f'{surface} {gait}: {len(strikes)} steps, {np.median(np.diff(strikes)) / 48:.0f} ms apart, '
                  f'kept {[len(side) for side in chosen]}')
            for foot, clips in enumerate(chosen):
                assert len(clips) == PER_FOOT
                for i, clip in enumerate(clips):
                    step = finish(clip, surface, foot, rng)
                    level = np.sqrt((step[:, :int(0.15 * RATE)] ** 2).mean())
                    step *= LEVEL[surface] / level * 10 ** (rng.uniform(-0.6, 0.6) / 20)
                    # Round off the strike instead of clipping it.
                    step = np.where(np.abs(step) > 0.6, np.sign(step) * (0.6 + (PEAK - 0.6) * np.tanh(
                        (np.abs(step) - 0.6) / (PEAK - 0.6))), step)
                    pcm = np.round(step.T * 32767).astype('<i2')
                    with wave.open(str(output / f'step_{surface}_{gait}_{"lr"[foot]}{i + 1}.wav'), 'wb') as f:
                        f.setparams((2, 2, RATE, 0, 'NONE', ''))
                        f.writeframes(pcm.tobytes())


if __name__ == '__main__':
    main(Path(sys.argv[1]), Path(sys.argv[2]))
