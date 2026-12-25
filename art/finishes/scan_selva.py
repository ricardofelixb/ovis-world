"""Turn Poly Haven CC0 scans into the PNGs that pack_selva.gd compresses.

python art/finishes/scan_selva.py SCANS OUT [name ...], where SCANS holds the
downloaded Poly Haven PNGs named `<scan>_{diff,nor_gl,rough,ao}_{2k,4k}.png`.
Without names it builds all six Selva finishes.
"""
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image

Field = np.ndarray

# Poly Haven CC0 scans -> Selva finishes. Hero architectural/terrain materials
# pack at 2048 px from 4K scans; secondary organic/woven materials at 1024 px
# from 2K scans. All maps are 2x supersampled in linear light.
FINISHES: dict[str, dict[str, object]] = {
    'mossy_rock': {'scan': 'mossy_rock', 'res': '4k', 'size': 2048, 'rotate90': False},
    'jungle_ground': {'scan': 'brown_mud_leaves_01', 'res': '4k', 'size': 2048, 'rotate90': False},
    'teak': {'scan': 'plank_flooring_04', 'res': '4k', 'size': 2048, 'rotate90': True},
    'bark': {'scan': 'bark_brown_02', 'res': '2k', 'size': 1024, 'rotate90': False},
    'rattan': {'scan': 'bamboo_wall_03', 'res': '2k', 'size': 1024, 'rotate90': False},
    'jute_rug': {'scan': 'hessian_230', 'res': '2k', 'size': 1024, 'rotate90': False},
}


def load_rgb(scans: Path, scan: str, map_name: str, res: str) -> Field:
    """Read a 16-bit or 8-bit RGB PNG via ImageMagick so 16-bit channels are not truncated."""
    path = scans / f'{scan}_{map_name}_{res}.png'
    with Image.open(path) as im:
        width, height = im.size
    raw = subprocess.check_output(
        ['magick', path, '-alpha', 'off', '-depth', '16', '-endian', 'LSB', 'rgb:-']
    )
    return np.frombuffer(raw, '<u2').reshape(height, width, 3).astype('f') / 65535.0


def load_gray(scans: Path, scan: str, map_name: str, res: str) -> Field:
    """Read raw numeric linear values from a roughness or AO PNG without ICC/gamma shifts."""
    path = scans / f'{scan}_{map_name}_{res}.png'
    with Image.open(path) as im:
        arr = np.asarray(im)
    ch = arr if arr.ndim == 2 else arr[:, :, 0]
    denom = 65535.0 if ch.dtype.itemsize >= 2 else 255.0
    return ch.astype('f') / denom


def linear(a: Field) -> Field:
    return np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)


def srgb(a: Field) -> Field:
    return np.where(a <= .0031308, a * 12.92, 1.055 * np.clip(a, 0.0, None) ** (1.0 / 2.4) - .055)


def downsample(a: Field, size: int) -> Field:
    """Box-average exact 2x inputs; Lanczos-resample non-square scans to power-of-two."""
    h, w = a.shape[:2]
    if h == size * 2 and w == size * 2:
        if a.ndim == 2:
            return a.reshape(size, 2, size, 2).mean((1, 3))
        return a.reshape(size, 2, size, 2, -1).mean((1, 3))
    if a.ndim == 2:
        return np.asarray(
            Image.fromarray(np.ascontiguousarray(a)).resize((size, size), Image.Resampling.LANCZOS),
            dtype='f',
        )
    return np.dstack([
        np.asarray(
            Image.fromarray(np.ascontiguousarray(c)).resize((size, size), Image.Resampling.LANCZOS),
            dtype='f',
        )
        for c in np.moveaxis(a, 2, 0)
    ])


def save(out_dir: Path, finish: str, suffix: str, pixels: Field) -> None:
    out = np.clip((pixels * 255.0).round(), 0, 255).astype('uint8')
    Image.fromarray(out).save(out_dir / f'{finish}_{suffix}.png')


def build(scans: Path, out_dir: Path, finish: str) -> None:
    spec = FINISHES[finish]
    scan = str(spec['scan'])
    res = str(spec['res'])
    size = int(spec['size'])
    rotate90 = bool(spec['rotate90'])

    diff = linear(load_rgb(scans, scan, 'diff', res))
    nor = load_rgb(scans, scan, 'nor_gl', res) * 2.0 - 1.0
    rough = load_gray(scans, scan, 'rough', res)
    ao = load_gray(scans, scan, 'ao', res)

    if rotate90:
        # Quarter-turn CCW aligns vertical plank grain with U and rotates tangent slopes.
        diff = np.rot90(diff)
        nor = np.rot90(nor)
        x, y, z = np.moveaxis(nor, 2, 0)
        nor = np.stack([-y, x, z], axis=2)
        rough = np.rot90(rough)
        ao = np.rot90(ao)

    diff = downsample(diff, size)
    nor = downsample(nor, size)
    nor /= np.clip(np.linalg.norm(nor, axis=2, keepdims=True), 1e-6, None)
    rough = np.clip(downsample(rough, size), 0.0, 1.0)
    ao = np.clip(downsample(ao, size), 0.0, 1.0)

    if finish == 'jute_rug':
        # Colormass hessian scans calibrate roughness against a separate low spec_ior map;
        # lift roughness into matte natural jute range while preserving weave contrast.
        rough = np.clip(0.55 + rough * 0.53, 0.70, 0.98)

    color = np.dstack([srgb(diff), rough[:, :, None]])
    save(out_dir, finish, 'color', color)
    save(out_dir, finish, 'normal', nor * 0.5 + 0.5)
    save(out_dir, finish, 'ao', ao)
    print(
        f'{finish:14s} {size}x{size} '
        f'lin_rgb=({diff[...,0].mean():.3f},{diff[...,1].mean():.3f},{diff[...,2].mean():.3f}) '
        f'rough={rough.mean():.3f} ao={ao.mean():.3f}'
    )


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit('Usage: python art/finishes/scan_selva.py SCANS OUT [name ...]')
    scans_dir = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    targets = sys.argv[3:] or list(FINISHES)
    for target in targets:
        if target not in FINISHES:
            sys.exit(f'Unknown Selva finish: {target}')
        build(scans_dir, out_dir, target)
