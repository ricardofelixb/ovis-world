"""Render twice, then measure both rendered and delivered Costa audio stems."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

import numpy as np


REPO_ROOT = Path(__file__).resolve().parents[3]
STEMS_DIR = REPO_ROOT / "game" / "core" / "audio" / "stems"

LOOPS = {
    "costa_surf",
    "costa_breeze",
    "costa_squall",
    "costa_night",
    "costa_hearth",
}
SHOTS = {
    "costa_chime": (1.8, 2.6),
}


def render(out: Path) -> dict[str, str]:
    subprocess.run([sys.executable, "-B", Path(__file__).with_name("render.py"), out], check=True)
    return {p.relative_to(out).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in out.rglob("*") if p.is_file()}


def measure(path: Path, loop: bool) -> tuple[float, float]:
    # Include the wrap in the true-peak measurement. Pad short cues to 400 ms.
    log = subprocess.run([
        "ffmpeg", "-hide_banner", "-nostats", "-stream_loop", "1" if loop else "0", "-i", path,
        "-af", "apad=whole_len=19200,ebur128=peak=true:framelog=verbose", "-f", "null", "-",
    ], stderr=subprocess.PIPE, check=True).stderr.decode()
    loud = float(re.search(r"I:\s+(-?[\d.]+) LUFS", log)[1])
    peak = float(re.search(r"Peak:\s+(-?[\d.]+)", log)[1])
    return loud, peak


def band_energy(x: np.ndarray, low: float, high: float) -> float:
    spec = np.abs(np.fft.rfft(x)) ** 2
    freqs = np.fft.rfftfreq(len(x), 1 / 48000)
    mask = (freqs >= low) & (freqs <= high)
    return float(spec[mask].sum())


def high_band_prominence(x: np.ndarray, cutoff: float = 1000.0) -> float:
    """Ratio of peak 20 ms RMS to median 20 ms RMS above cutoff Hz."""
    spec = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(len(x), 1 / 48000)
    hi = np.fft.irfft(spec * (freqs >= cutoff), n=len(x))
    w = 960
    frames = hi[:len(hi) // w * w].reshape(-1, w)
    rms = np.sqrt(np.mean(frames ** 2, axis=1))
    return float(rms.max() / (np.median(rms) + 1e-12))


def spectral_peakiness(x: np.ndarray, low: float, high: float, nfft: int = 4096) -> float:
    """Welch PSD local tonal prominence in [low, high] Hz (1.0 is smooth broadband air)."""
    hop = nfft // 2
    win = np.hanning(nfft)
    psd = np.zeros(nfft // 2 + 1)
    frames = 0
    for i in range(0, len(x) - nfft + 1, hop):
        psd += np.abs(np.fft.rfft(x[i:i+nfft] * win)) ** 2
        frames += 1
    psd /= max(frames, 1)
    freqs = np.fft.rfftfreq(nfft, 1 / 48000)
    idx = np.flatnonzero((freqs >= low) & (freqs <= high))
    return float(max(psd[k] / (np.median(psd[max(1, k - 8):min(len(psd), k + 9)]) + 1e-18) for k in idx))


class Library(unittest.TestCase):
    def check_format(self, path: Path, loop: bool) -> np.ndarray:
        meta = subprocess.check_output([
            "ffprobe", "-v", "error", "-show_entries", "stream=codec_name,channels,sample_rate,duration_ts",
            "-of", "json", path,
        ])
        stream, = json.loads(meta)["streams"]
        pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"])
        x = np.frombuffer(pcm, "<f4")
        expected_codec = "vorbis" if path.suffix == ".ogg" else "pcm_s16le"
        self.assertEqual(stream["codec_name"], expected_codec, path.name)
        # All world stems are 48 kHz mono so Godot AudioStreamPlayer3D spatializes them cleanly.
        self.assertEqual((stream["sample_rate"], stream["channels"], stream["duration_ts"]), ("48000", 1, len(x)))
        self.assertTrue(np.isfinite(x).all(), f"{path.name} contains NaN or Inf")
        self.assertLess(float(np.max(np.abs(x))), 1.0, f"{path.name} clips")
        self.assertLess(abs(float(np.mean(x))), 1e-4, f"{path.name} has DC offset {float(np.mean(x)):.6f}")
        low, high = (24, 32) if loop else SHOTS.get(path.stem, (30, 60))
        self.assertTrue(low <= len(x) / 48000 <= high, f"{path.name}: {len(x)/48000:.2f}s not in [{low}, {high}]")
        return x

    def check_audio(self, path: Path, digest: str) -> np.ndarray:
        loop = path.stem in LOOPS
        x = self.check_format(path, loop)
        loud, peak = measure(path, loop)
        rms = float(np.sqrt(np.mean(x ** 2)))
        crest = 20 * np.log10((float(np.max(np.abs(x))) + 1e-12) / (rms + 1e-12))
        step = abs(float(x[0] - x[-1])) / float(np.diff(x).std())
        dc = abs(float(np.mean(x)))
        print(f"{path.name:24} {len(x)/48000:7.3f} {loud:6.1f} {peak:6.1f} {crest:6.1f} {step:6.2f} "
              f"{dc:8.1e} {path.stat().st_size:8}  {digest}")
        self.assertLessEqual(peak, -1.0, path.name)
        target = -30 if loop else -26 if path.name == "demo.wav" else -20
        self.assertAlmostEqual(loud, target, delta=.6, msg=path.name)
        self.assertTrue(8.0 <= crest <= 26.0, f"{path.name}: crest {crest:.1f} dB out of range")
        if loop:
            self.assertLess(step, 1.0, path.name)
            for edge in (x[:2400], x[-2400:]):
                self.assertGreater(edge.std(), .3 * x.std(), path.name)
            if path.stem == "costa_surf":
                # Peaceful cliffside cove swell: deep sea warmth without harsh hiss.
                self.assertGreater(band_energy(x, 30, 1500), 14 * band_energy(x, 3500, 16000), path.name)
                self.assertGreater(band_energy(x, 30, 220), .25 * band_energy(x, 220, 2000), path.name)
            elif path.stem == "costa_breeze":
                # Silky cypress & olive foliage breeze with zero harsh whistling resonance.
                self.assertGreater(band_energy(x, 45, 1800), 12 * band_energy(x, 3800, 16000), path.name)
                self.assertLess(spectral_peakiness(x, 400, 4000), 2.5, path.name)
            elif path.stem == "costa_squall":
                # Rolling cliff surf foundation paired with gentle stone-terrace raindrop shower.
                self.assertGreater(band_energy(x, 30, 1000), 7 * band_energy(x, 4000, 16000), path.name)
                self.assertGreater(band_energy(x, 1500, 5000), .02 * band_energy(x, 30, 1500), path.name)
            elif path.stem == "costa_night":
                # Hushed Mediterranean night cove bed with distant soft rosemary crickets.
                self.assertGreater(band_energy(x, 40, 2000), 12 * band_energy(x, 4500, 16000), path.name)
                self.assertGreater(high_band_prominence(x, 2800.0), 1.6, path.name)
            elif path.stem == "costa_hearth":
                # Warm olive-wood ember bed with sparse organic dry-wood snaps.
                self.assertGreater(band_energy(x, 40, 1500), 12 * band_energy(x, 4000, 16000), path.name)
                self.assertGreater(high_band_prominence(x, 1000.0), 2.5, path.name)
        else:
            if path.suffix == ".wav":
                self.assertEqual((x[0], x[-1]), (0, 0), path.name)
            else:
                self.assertLess(abs(float(x[0])), 1e-3, path.name)
                self.assertLess(abs(float(x[-1])), 1e-3, path.name)
            if path.stem == "costa_chime":
                # Resonant decay into silence with warm ceramic fundamental and bronze shimmer.
                self.assertGreater(x[:48000].std(), 4 * x[-24000:].std(), path.name)
                self.assertGreater(band_energy(x, 1200, 4500), .08 * band_energy(x, 250, 1200), path.name)
        return x

    def test_delivery(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "first"
            hashes = render(root)
            self.assertEqual(hashes, render(Path(tmp) / "second"))
            expected = {f"stems/{name}.ogg" for name in LOOPS | SHOTS.keys()}
            self.assertEqual(hashes.keys(), expected | {"demo.wav"})
            self.assertEqual(len(set(hashes.values())), len(hashes))
            print("Two byte-identical renders. 48000 Hz mono. Seam step in RMS slopes.")
            print("file                      seconds   LUFS   dBTP  crest   step       dc    bytes  sha256")
            buffers: dict[str, np.ndarray] = {}
            for file, digest in sorted(hashes.items()):
                p = root / file
                buffers[p.stem] = self.check_audio(p, digest)
            # Coastal squall carries fuller surf+rain energy in the high rain band than calm cove surf.
            squall_rain = band_energy(buffers["costa_squall"], 1500, 5000) / band_energy(buffers["costa_squall"], 30, 16000)
            surf_rain = band_energy(buffers["costa_surf"], 1500, 5000) / band_energy(buffers["costa_surf"], 30, 16000)
            self.assertGreater(squall_rain, surf_rain)
            print("Stem bytes:", sum((root / file).stat().st_size for file in expected))

    def test_committed_stems(self) -> None:
        for name in sorted(LOOPS | SHOTS.keys()):
            path = STEMS_DIR / f"{name}.ogg"
            self.assertTrue(path.is_file(), f"Missing delivered stem: {path}")
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            self.check_audio(path, digest)


if __name__ == "__main__":
    unittest.main()
