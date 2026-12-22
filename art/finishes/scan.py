"""Turn the Poly Haven oak scan into the oak PNGs that pack.gd compresses.

python art/finishes/scan.py SCANS OUT, where SCANS holds the 4K wood_floor PNGs named in MANIFEST.md.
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


def load(name: str) -> Field:
    """Read a 16-bit map with ImageMagick, since Pillow truncates 16-bit RGB. Grain runs along U."""
    path = Path(sys.argv[1]) / f'wood_floor_{name}_4k.png'
    raw = subprocess.check_output(['magick', path, '-depth', '16', '-endian', 'LSB', 'rgb:-'])
    pixels = np.frombuffer(raw, '<u2').reshape(4096, 4096, 3).astype('f') / 65535
    return np.rot90(pixels)


def halve(a: Field) -> Field:
    return a.reshape(SIZE, 2, SIZE, 2, -1).mean((1, 3))


def linear(a: Field) -> Field:
    return np.where(a <= .04045, a/12.92, ((a+.055)/1.055)**2.4)


def srgb(a: Field) -> Field:
    return np.where(a <= .0031308, a*12.92, 1.055*np.clip(a, 0, None)**(1/2.4) - .055)


def save(name: str, pixels: Field) -> None:
    out = np.clip((pixels*255).round(), 0, 255).astype('uint8')
    Image.fromarray(out).save(Path(sys.argv[2]) / f'oak_{name}.png')


if __name__ == '__main__':
    color = halve(linear(load('diff')))
    color *= MEAN / color.mean((0, 1))
    rough = halve(load('rough'))[:, :, :1]
    save('color', np.dstack([srgb(color), rough]))
    x, y, z = np.moveaxis(halve(load('nor_gl')*2 - 1), 2, 0)
    # The quarter turn that lays the grain along U turns the slopes with it.
    normal = np.stack([-y, x, z], axis=2)
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    save('normal', normal*.5 + .5)
