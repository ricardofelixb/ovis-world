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


LOOPS = {"room_hvac", "distant_city", "server_fans", "rain_glass"}
SHOTS = {
    "passing_train": (6, 12), "split_flap": (.5, 1.5), "lift_chime": (1, 3),
    "attention_bell": (.7, 2.5), "completion_chirp": (.3, 1),
    **{f"key_{i}": (.14, .3) for i in range(1, 5)},
}


def render(out):
    subprocess.run([sys.executable, "-B", Path(__file__).with_name("render.py"), out], check=True)
    return {p.relative_to(out).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in out.rglob("*") if p.is_file()}


def decode(path):
    meta = subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries", "stream=codec_name,channels,sample_rate,duration_ts",
        "-of", "json", path,
    ])
    stream, = json.loads(meta)["streams"]
    pcm = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"])
    return stream, np.frombuffer(pcm, "<f4")


def measure(x):
    # Give short strokes one full 400 ms integration block, without looping them.
    log = subprocess.run([
        "ffmpeg", "-hide_banner", "-nostats", "-f", "f32le", "-ar", "48000", "-ac", "1",
        "-i", "-", "-af", "apad=whole_len=19200,ebur128=peak=true:framelog=verbose", "-f", "null", "-",
    ], input=x.tobytes(), stderr=subprocess.PIPE, check=True).stderr.decode()
    return float(re.search(r"I:\s+(-?[\d.]+) LUFS", log)[1]), float(re.search(r"Peak:\s+(-?[\d.]+)", log)[1])


class Library(unittest.TestCase):
    def test_delivery(self):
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
                path = root / file
                loop = path.stem in LOOPS
                info, x = decode(path)
                self.assertEqual(info["codec_name"], "vorbis" if loop else "pcm_s16le")
                self.assertEqual((info["sample_rate"], info["channels"], info["duration_ts"]), ("48000", 1, len(x)))
                low, high = (20, 40) if loop else SHOTS.get(path.stem, (30, 60))
                self.assertTrue(low <= len(x) / 48000 <= high, file)
                loud, peak = measure(np.tile(x, 2) if loop else x)
                step = abs(x[0] - x[-1]) / np.diff(x).std()
                print(f"{path.name:24} {len(x)/48000:7.3f} {loud:6.1f} {peak:6.1f} {step:6.2f} {path.stat().st_size:8}  {digest}")
                self.assertLessEqual(peak, -1, file)
                self.assertAlmostEqual(loud, -30 if loop else -26 if file == "demo.wav" else -20, delta=.6, msg=file)
                if loop:
                    self.assertLess(step, 3, file)
                    for edge in (x[:2400], x[-2400:]):
                        self.assertGreater(edge.std(), .3 * x.std(), file)
                else:
                    self.assertEqual((x[0], x[-1]), (0, 0), file)
                    if path.stem.startswith("key_"):
                        # A second impact after the finger lifts, not just a ringing tail.
                        self.assertGreater(x[3300:6000].std(), 2 * x[2100:3000].std(), file)
            print("Stem bytes:", sum((root / file).stat().st_size for file in expected))


if __name__ == "__main__":
    unittest.main()
