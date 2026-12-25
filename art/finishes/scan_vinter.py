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
# pack at 2048 px from 4K scans; charred timber accents and woven wool rug pack
# at 1024 px from 2K scans. All maps are 2x supersampled in linear light.
FINISHES: dict[str, dict[str, object]] = {
    'nordic_cedar': {'scan': 'laminate_floor_02', 'res': '4k', 'size': 2048, 'rotate90': False},
    'alpine_stone': {'scan': 'castle_wall_slates', 'res': '4k', 'size': 2048, 'rotate90': False},
    'fresh_snow': {'scan': 'snow_02', 'res': '4k', 'size': 2048, 'rotate90': False},
    'slate_tile': {'scan': 'granite_tile', 'res': '4k', 'size': 2048, 'rotate90': False},
    'charred_wood': {'scan': 'black_painted_planks', 'res': '2k', 'size': 1024, 'rotate90': True},
    'wool_rug': {'scan': 'waffle_pique_cotton', 'res': '2k', 'size': 1024, 'rotate90': False},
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


def luminance(rgb: Field) -> Field:
    return rgb[..., 0:1] * 0.2126 + rgb[..., 1:2] * 0.7152 + rgb[..., 2:3] * 0.0722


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
        # Bleach & gently desaturate laminate_floor_02 into warm pale Scandinavian white-oak:
        # creamy blonde wood (not saturated orange, not cold silver-grey under winter skylight).
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.56
        mean_y = float(lum.mean())
        scale = 0.48 / max(mean_y, 1e-4)
        diff = np.clip(0.48 + (diff - mean_y) * (scale * 0.70), 0.16, 0.78)
        tint = np.array([1.10, 1.00, 0.80], dtype='f')
        diff = np.clip(diff * tint, 0.0, 0.84)
        rough = np.clip(0.58 + (rough - 0.377) * 0.55, 0.52, 0.84)
    elif finish == 'alpine_stone':
        # Desaturate castle_wall_slates into cool alpine grey-taupe dry-stacked fieldstone
        # (no rusty brown/orange cast) while preserving natural stone-to-stone value variation.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.26
        tint = np.array([0.97, 0.99, 1.03], dtype='f')
        diff = np.clip(diff * tint * 1.08, 0.03, 0.62)
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(0.16 + 0.84 * (ao / ao_hi), 0.14, 1.0)
        rough = np.clip(0.64 + rough * 0.32, 0.62, 0.96)
    elif finish == 'slate_tile':
        # Lift pitch-black granite_tile (lin ~0.077) to honed Nordic blue-grey slate
        # flagstones (~0.17..0.22) with crisp darker mortar seams and honed satin sheen.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.35
        mean_y = float(lum.mean())
        lifted = 0.185 + (diff - mean_y) * (0.185 / max(mean_y, 1e-4) * 1.10)
        # Keep recessed mortar lines crisp and darker than stone faces.
        seam = np.clip((ao[:, :, None] - 0.68) / 0.28, 0.0, 1.0)
        lifted = lifted * (0.55 + 0.45 * seam)
        tint = np.array([0.89, 0.99, 1.16], dtype='f')
        diff = np.clip(lifted * tint, 0.04, 0.36)
        rough = np.clip(0.48 + (rough - 0.543) * 0.85, 0.43, 0.86)
    elif finish == 'charred_wood':
        # Lift near-void black_painted_planks (lin ~0.013) into rich matte architectural
        # charcoal-timber via soft power curve so wood grain reads cleanly without chalky scuffs.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.25
        # Soft-compress white paint scuffs before lifting dark charcoal timber.
        soft = np.clip(diff / 0.08, 0.0, 1.0) ** 0.55 * 0.072
        lifted = 0.020 + soft * 0.85
        tint = np.array([1.02, 0.99, 0.97], dtype='f')
        diff = np.clip(lifted * tint, 0.018, 0.095)
        rough = np.clip(0.70 + (rough - 0.936) * 0.95, 0.58, 0.88)
    elif finish == 'fresh_snow':
        # Lift overcast mid-grey snow scan to crisp alpine snow reflectance, suppress dark
        # organic debris specks, normalize AO to soft drift shading, and boost sparkle micro-roughness.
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
        rough = np.clip(0.54 + (rough - 0.80) * 2.6, 0.40, 0.78)
    elif finish == 'wool_rug':
        # Derive high-contrast chunky woven oatmeal wool from waffle_pique_cotton's clean
        # red/green fiber channels, deepening woven pockets so pattern stays crisp at 3-6 m.
        fiber = 0.62 * diff[..., 0] + 0.38 * diff[..., 1]
        mean_f = float(fiber.mean())
        val = 0.60 + (fiber - mean_f) * (0.60 / max(mean_f, 1e-4) * 2.05)
        ao_lo = float(np.percentile(ao, 3))
        ao_hi = float(np.percentile(ao, 98))
        ao_norm = np.clip((ao - ao_lo) / max(ao_hi - ao_lo, 1e-4), 0.0, 1.0)
        pocket = 0.30 + 0.70 * (ao_norm ** 1.35)
        val = np.clip(val * pocket, 0.14, 0.82)
        tint = np.array([1.10, 1.00, 0.83], dtype='f')
        diff = np.clip(val[:, :, None] * tint, 0.0, 0.86)
        ao = np.clip(0.18 + 0.82 * ao_norm, 0.16, 1.0)
        rough = np.clip(0.84 + (rough - 0.696) * 0.45, 0.78, 0.98)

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
