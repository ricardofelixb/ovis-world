"""Turn Poly Haven CC0 scans into the PNGs that pack_vinter.gd compresses.

python art/finishes/scan_vinter.py SCANS OUT [name ...], where SCANS holds the
downloaded Poly Haven PNGs named `<scan>_{diff,nor_gl,rough,ao}_{2k,4k}.png`.
Without names it builds all six Vinter finishes.
"""
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image

Field = np.ndarray

# Poly Haven CC0 scans -> Vinter finishes. Hero architectural/terrain materials
# pack at 2048 px from 4K scans; exterior charred siding and woven wool rug pack
# at 1024 px from 2K scans. All maps are 2x supersampled in linear light.
FINISHES: dict[str, dict[str, object]] = {
    'nordic_cedar': {'scan': 'hinoki_planks', 'res': '4k', 'size': 2048, 'rotate90': False},
    'alpine_stone': {'scan': 'castle_wall_slates', 'res': '4k', 'size': 2048, 'rotate90': False},
    'fresh_snow': {'scan': 'snow_02', 'res': '4k', 'size': 2048, 'rotate90': False},
    'slate_tile': {'scan': 'granite_tile', 'res': '4k', 'size': 2048, 'rotate90': False},
    'charred_wood': {'scan': 'black_painted_planks', 'res': '2k', 'size': 1024, 'rotate90': True},
    'wool_rug': {'scan': 'curly_teddy_natural', 'res': '2k', 'size': 1024, 'rotate90': False},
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

    if finish == 'nordic_cedar':
        # Raw hinoki scan sits at unfinished ~0.915; bring into lightly oiled satin-matte
        # Scandinavian timber range while preserving plank seam and knot contrast.
        rough = np.clip(0.58 + (rough - 0.90) * 3.0, 0.54, 0.84)
    elif finish == 'alpine_stone':
        # Older Poly Haven AO bake caps exposed faces around 0.69; normalize highlights
        # to 1.0 while keeping deep mortar crevice occlusion and lift stone roughness to matte.
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(ao / ao_hi, 0.0, 1.0)
        rough = np.clip(0.58 + rough * 0.36, 0.60, 0.96)
    elif finish == 'fresh_snow':
        # Lift overcast mid-grey snow scan to crisp alpine snow reflectance, suppress dark
        # organic debris specks, normalize AO to soft drift shading, and expand micro-roughness.
        lo = np.percentile(diff, 10, axis=(0, 1), keepdims=True)
        diff = np.maximum(diff, lo)
        mean_l = float(diff.mean())
        scale = 0.82 / max(mean_l, 1e-4)
        diff = np.clip(0.82 + (diff - mean_l) * (scale * 0.45), 0.70, 0.94)
        tint = np.array([0.985, 1.000, 1.020], dtype='f')
        diff = np.clip(diff * tint, 0.0, 0.96)
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(0.78 + 0.22 * (ao / ao_hi), 0.76, 1.0)
        rough = np.clip(0.56 + (rough - 0.80) * 2.2, 0.46, 0.78)
    elif finish == 'wool_rug':
        # Colormass textile scans calibrate roughness against a separate low spec_ior map;
        # lift roughness into matte natural wool range while preserving tufted loop contrast.
        rough = np.clip(0.68 + rough * 0.30, 0.78, 0.98)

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
        sys.exit('Usage: python art/finishes/scan_vinter.py SCANS OUT [name ...]')
    scans_dir = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    targets = sys.argv[3:] or list(FINISHES)
    for target in targets:
        if target not in FINISHES:
            sys.exit(f'Unknown Vinter finish: {target}')
        build(scans_dir, out_dir, target)
