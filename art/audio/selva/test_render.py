"""Render twice, then measure the delivered audio, not the synthesis buffers."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

import numpy as np


LOOPS = {
    "selva_waterfall",
    "selva_river",
    "selva_birds",
    "selva_wind",
    "selva_jungle_day",
    "selva_jungle_night",
    "selva_rain_roof",
}
SHOTS = {
    "selva_thunder": (8, 18),
    "selva_chime": (1.5, 3.5),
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


class Library(unittest.TestCase):
    def check_format(self, path: Path, loop: bool) -> np.ndarray:
        meta = subprocess.check_output([
            "ffprobe", "-v", "error", "-show_entries", "stream=codec_name,channels,sample_rate,duration_ts",
            "-of", "json", path,
        ])
        stream, = json.loads(meta)["streams"]
        pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"])
        x = np.frombuffer(pcm, "<f4")
        self.assertEqual(stream["codec_name"], "vorbis" if loop else "pcm_s16le")
        self.assertEqual((stream["sample_rate"], stream["channels"], stream["duration_ts"]), ("48000", 1, len(x)))
        low, high = (20, 40) if loop else SHOTS.get(path.stem, (30, 60))
        if path.stem in {"selva_jungle_day", "selva_jungle_night", "selva_birds"}:
            low, high = 50, 110
        self.assertTrue(low <= len(x) / 48000 <= high, path.name)
        return x

    def check_audio(self, path: Path, digest: str) -> None:
        loop = path.stem in LOOPS
        x = self.check_format(path, loop)
        loud, peak = measure(path, loop)
        step = abs(x[0] - x[-1]) / np.diff(x).std()
        print(f"{path.name:24} {len(x)/48000:7.3f} {loud:6.1f} {peak:6.1f} {step:6.2f} "
              f"{path.stat().st_size:8}  {digest}")
        self.assertLessEqual(peak, -1, path.name)
        target = -30 if loop or path.stem == "selva_thunder" else -26 if path.name == "demo.wav" else -20
        self.assertAlmostEqual(loud, target, delta=.6, msg=path.name)
        if loop:
            self.assertLess(step, 1, path.name)
            for edge in (x[:2400], x[-2400:]):
                self.assertGreater(edge.std(), .3 * x.std(), path.name)
            if path.stem == "selva_waterfall":
                # Distant tropical waterfall stays warm and never hissy.
                self.assertGreater(band_energy(x, 60, 1500), 20 * band_energy(x, 4000, 16000), path.name)
            elif path.stem == "selva_rain_roof":
                # Timber/palm roof rain stays warmer than glass spray.
                self.assertGreater(band_energy(x, 80, 1400), 8 * band_energy(x, 4000, 16000), path.name)
        else:
            self.assertEqual((x[0], x[-1]), (0, 0), path.name)
            if path.stem == "selva_chime":
                # Peaceful decay into silence over the tail.
                self.assertGreater(x[:48000].std(), 4 * x[-24000:].std(), path.name)

    def test_delivery(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "first"
            hashes = render(root)
            self.assertEqual(hashes, render(Path(tmp) / "second"))
            expected = {f"stems/{name}.ogg" for name in LOOPS} | {f"stems/{name}.wav" for name in SHOTS}
            self.assertEqual(hashes.keys(), expected | {"demo.wav"})
            self.assertEqual(len(set(hashes.values())), len(hashes))
            print("Two byte-identical renders. 48000 Hz mono. Seam step in RMS slopes.")
            print("file                      seconds   LUFS   dBTP   step    bytes  sha256")
            for file, digest in sorted(hashes.items()):
                self.check_audio(root / file, digest)
            print("Stem bytes:", sum((root / file).stat().st_size for file in expected))


if __name__ == "__main__":
    unittest.main()
