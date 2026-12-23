"""Turn a Poly Haven scan into the PNGs that pack.gd compresses.

python art/finishes/scan.py SCANS OUT [walnut|concrete], where SCANS holds the 4K PNGs named in MANIFEST.md.
Without a name it builds the oak.
"""
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image

Field = np.ndarray
SIZE = 2048
# Linear mean of the procedural oak this replaced. day.lmbake and night.lmbake
# hold its bounce light, so the scan keeps the same average color.
MEAN = np.array([.2579, .1470, .0706])


def load(name: str, scan: str = 'wood_floor') -> Field:
    """Read a 16-bit map with ImageMagick, since Pillow truncates 16-bit RGB. Grain runs along U."""
    path = Path(sys.argv[1]) / f'{scan}_{name}_4k.png'
    raw = subprocess.check_output(['magick', path, '-depth', '16', '-endian', 'LSB', 'rgb:-'])
    pixels = np.frombuffer(raw, '<u2').reshape(4096, 4096, 3).astype('f') / 65535
    return np.rot90(pixels)


def halve(a: Field) -> Field:
    return a.reshape(SIZE, 2, SIZE, 2, -1).mean((1, 3))


def concrete() -> None:
    """Build 1024 px maps. The ceiling is never close enough to show more."""
    def quarter(name: str) -> Field:
        pixels = load(name, 'wood_textured_concrete')
        pixels = linear(pixels) if name == 'diff' else pixels
        return halve(pixels).reshape(1024, 2, 1024, 2, -1).mean((1, 3))

    color = quarter('diff')
    color /= color.mean((0, 1))
    tone = color.mean(2, keepdims=True)
    # Clip the paint flakes, fade the rust and moss, and darken seams and air holes.
    color = np.minimum(tone, 1.1) * (.7 + .3*color/tone) * quarter('ao')**1.5
    # Average of the procedural concrete this replaced, for the same reason as MEAN.
    color *= np.array([.3351, .3255, .2982]) / color.mean((0, 1))
    save('color', np.dstack([srgb(color), quarter('rough')[:, :, :1]]), 'concrete')
    x, y, z = np.moveaxis(quarter('nor_gl')*2 - 1, 2, 0)
    normal = np.stack([-y, x, z], axis=2)
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    save('normal', normal*.5 + .5, 'concrete')


def linear(a: Field) -> Field:
    return np.where(a <= .04045, a/12.92, ((a+.055)/1.055)**2.4)


def srgb(a: Field) -> Field:
    return np.where(a <= .0031308, a*12.92, 1.055*np.clip(a, 0, None)**(1/2.4) - .055)


def save(name: str, pixels: Field, finish: str = 'oak') -> None:
    out = np.clip((pixels*255).round(), 0, 255).astype('uint8')
    Image.fromarray(out).save(Path(sys.argv[2]) / f'{finish}_{name}.png')


def walnut() -> None:
    """Keep five whole veneer strips, 1.8 x 0.9316 m, whose first and last rows meet at a strip joint."""
    def strips(name: str) -> Field:
        # Keep full detail across the grain and half along it, where the scan is smoothest.
        rows = load(name, 'walnut_veneer')[430:2550].reshape(-1, SIZE, 2, 3).mean(2)
        return np.dstack([Image.fromarray(np.ascontiguousarray(c)).resize((SIZE, SIZE), Image.Resampling.LANCZOS)
                          for c in np.moveaxis(rows, 2, 0)])

    color = linear(strips('diff'))
    # Dark, oiled walnut shows its figure more than this pale raw sheet, so deepen the contrast.
    luma = color @ np.array([.2126, .7152, .0722], 'f')
    color *= luma[:, :, None]**1.2
    # Averages of the procedural walnut this replaced, for the same reason as MEAN.
    color *= np.array([.1441, .0602, .0298]) / color.mean((0, 1), dtype='d')
    rough = strips('rough')[:, :, :1]
    save('color', np.dstack([srgb(color), rough * .425 / rough.mean(dtype='d')]), 'walnut')
    # The finish fills half the relief, which leaves too little detail to need the full size.
    x, y, z = np.moveaxis((strips('nor_gl')*2 - 1).reshape(1024, 2, SIZE, 3).mean(1), 2, 0)
    normal = np.stack([-y, x, z*2], axis=2)
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    save('normal', normal*.5 + .5, 'walnut')


if __name__ == '__main__':
    if sys.argv[3:] == ['walnut']:
        walnut()
        sys.exit()
    if sys.argv[3:] == ['concrete']:
        concrete()
        sys.exit()
    color = halve(linear(load('diff')))
    color *= MEAN / color.mean((0, 1))
    rough = halve(load('rough'))[:, :, :1]
    save('color', np.dstack([srgb(color), rough]))
    x, y, z = np.moveaxis(halve(load('nor_gl')*2 - 1), 2, 0)
    # The quarter turn that lays the grain along U turns the slopes with it.
    normal = np.stack([-y, x, z], axis=2)
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    save('normal', normal*.5 + .5)
