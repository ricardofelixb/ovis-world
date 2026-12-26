"""Turn Poly Haven CC0 scans into the PNGs that pack_costa.gd compresses.

python art/finishes/scan_costa.py SCANS OUT [name ...], where SCANS holds the
downloaded Poly Haven PNGs named `<scan>_{diff,nor_gl,rough,ao}_{2k,4k}.png`.
Without names it builds all six Costa finishes.
"""
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image

Field = np.ndarray

# Poly Haven CC0 scans -> Costa finishes. Hero architectural/terrain materials
# pack at 2048 px from 4K scans; the chunky woven coastal rug packs at 1024 px
# from a 2K scan. All maps are 2x supersampled in linear light.
FINISHES: dict[str, dict[str, object]] = {
    'limestone_tile': {'scan': 'patio_tiles', 'res': '4k', 'size': 2048, 'rotate90': False},
    'lime_plaster': {'scan': 'plastered_wall_03', 'res': '4k', 'size': 2048, 'rotate90': False},
    'coastal_cedar': {'scan': 'oak_wood_planks', 'res': '4k', 'size': 2048, 'rotate90': False},
    'terracotta_tile': {'scan': 'terracotta_floor_tiles', 'res': '4k', 'size': 2048, 'rotate90': False},
    'cliff_limestone': {'scan': 'marble_cliff_04', 'res': '4k', 'size': 2048, 'rotate90': False},
    'coastal_rug': {'scan': 'waffle_pique_cotton', 'res': '2k', 'size': 1024, 'rotate90': False},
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

    if finish == 'limestone_tile':
        # Bleach & gently desaturate patio_tiles into warm honed cream Mediterranean
        # limestone flagstones (lin_rgb ~ 0.58, 0.52, 0.43) with soft recessed seams
        # and honed satin roughness (0.50-0.58) so grazing sun stays silky smooth.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.14
        mean_y = float(lum.mean())
        lifted = 0.520 + (diff - mean_y) * (0.520 / max(mean_y, 1e-4) * 0.60)
        seam = np.clip((0.905 - ao) / 0.22, 0.0, 1.0)
        tint = np.array([1.060, 0.998, 0.878], dtype='f')
        stone = np.clip(lifted * tint, 0.22, 0.84)
        grout = np.array([0.45, 0.40, 0.33], dtype='f')
        diff = np.clip(stone * (1.0 - 0.55 * seam[:, :, None]) + grout * (0.55 * seam[:, :, None]), 0.16, 0.84)
        ao_hi = float(np.percentile(ao, 98))
        if ao_hi > 1e-4:
            ao = np.clip(0.58 + 0.42 * (ao / ao_hi), 0.54, 1.0)
        rough = np.clip(0.525 + (rough - 0.637) * 1.15 + 0.22 * seam, 0.44, 0.82)

    elif finish == 'lime_plaster':
        # Lift plastered_wall_03 into clean silky matte warm whitewashed Mediterranean
        # lime plaster (lin_rgb ~ 0.76, 0.72, 0.65) with gentle hand-troweled clouding
        # and zero dark blotches. Material disables AO texture cleanly.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.24
        mean_y = float(lum.mean())
        lifted = 0.720 + (diff - mean_y) * (0.720 / max(mean_y, 1e-4) * 0.34)
        tint = np.array([1.036, 1.000, 0.922], dtype='f')
        diff = np.clip(lifted * tint, 0.48, 0.90)
        ao = np.ones_like(ao)
        rough = np.clip(0.89 + (rough - 0.911) * 0.85, 0.84, 0.95)

    elif finish == 'coastal_cedar':
        # Desaturate & lift oak_wood_planks into sun-bleached honey Mediterranean cedar
        # (lin_rgb ~ 0.36, 0.25, 0.16, warm honey rather than saturated orange) for ceiling
        # pergola beams and rafters.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.28
        mean_y = float(lum.mean())
        lifted = 0.256 + (diff - mean_y) * (0.256 / max(mean_y, 1e-4) * 0.78)
        tint = np.array([1.255, 0.970, 0.680], dtype='f')
        diff = np.clip(lifted * tint, 0.05, 0.64)
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(0.42 + 0.58 * (ao / ao_hi), 0.38, 1.0)
        rough = np.clip(0.62 + (rough - 0.442) * 0.68, 0.50, 0.84)

    elif finish == 'terracotta_tile':
        # Lift dark terracotta_floor_tiles (16-bit source) into muted sun-baked
        # Mediterranean clay flagstones (lin_rgb ~ 0.36, 0.21, 0.14) with subtle pale
        # sandy mortar seams (never neon orange or pink).
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.28
        mean_y = float(lum.mean())
        lifted = 0.216 + (diff - mean_y) * (0.216 / max(mean_y, 1e-4) * 0.58)
        clay_tint = np.array([1.310, 0.935, 0.650], dtype='f')
        clay = np.clip(lifted * clay_tint, 0.08, 0.56)
        # Softly isolate recessed mortar joints via AO and blend in pale lime-sand grout.
        seam = np.clip((0.905 - ao) / 0.24, 0.0, 1.0)
        grout = np.array([0.48, 0.42, 0.34], dtype='f')
        diff = np.clip(clay * (1.0 - 0.72 * seam[:, :, None]) + grout * (0.72 * seam[:, :, None]), 0.08, 0.62)
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(0.50 + 0.50 * (ao / ao_hi), 0.45, 1.0)
        rough = np.clip(0.625 + (rough - 0.751) * 0.75 + 0.16 * seam, 0.50, 0.88)

    elif finish == 'cliff_limestone':
        # Desaturate & balance marble_cliff_04 into pale stratified honey-grey coastal
        # karst cliff limestone (lin_rgb ~ 0.48, 0.44, 0.38) while taming extreme chalk
        # peaks and harsh dark facets so cliffs read like sunlit Mediterranean karst rock.
        lum = luminance(diff)
        diff = lum + (diff - lum) * 0.30
        mean_y = float(lum.mean())
        lifted = 0.442 + (diff - mean_y) * (0.442 / max(mean_y, 1e-4) * 0.62)
        tint = np.array([1.038, 1.000, 0.895], dtype='f')
        diff = np.clip(lifted * tint, 0.14, 0.72)
        ao_hi = float(np.percentile(ao, 99))
        if ao_hi > 1e-4:
            ao = np.clip(0.32 + 0.68 * (ao / ao_hi), 0.28, 1.0)
        rough = np.clip(0.86 + (rough - 0.786) * 0.58, 0.74, 0.97)

    elif finish == 'coastal_rug':
        # Derive high-contrast chunky woven sandy-ivory Mediterranean linen/boucle
        # from waffle_pique_cotton's clean red/green fiber channels, deepening weave
        # pockets so chunky cords stay crisp at 3-6 m.
        fiber = 0.62 * diff[..., 0] + 0.38 * diff[..., 1]
        mean_f = float(fiber.mean())
        val = 0.70 + (fiber - mean_f) * (0.70 / max(mean_f, 1e-4) * 2.15)
        ao_lo = float(np.percentile(ao, 3))
        ao_hi = float(np.percentile(ao, 98))
        ao_norm = np.clip((ao - ao_lo) / max(ao_hi - ao_lo, 1e-4), 0.0, 1.0)
        pocket = 0.28 + 0.72 * (ao_norm ** 1.38)
        val = np.clip(val * pocket, 0.16, 0.90)
        tint = np.array([1.115, 1.005, 0.805], dtype='f')
        diff = np.clip(val[:, :, None] * tint, 0.0, 0.90)
        ao = np.clip(0.18 + 0.82 * ao_norm, 0.16, 1.0)
        rough = np.clip(0.86 + (rough - 0.696) * 0.42, 0.78, 0.98)

    color = np.dstack([srgb(diff), rough[:, :, None]])
    save(out_dir, finish, 'color', color)
    save(out_dir, finish, 'normal', nor * 0.5 + 0.5)
    save(out_dir, finish, 'ao', ao)
    print(
        f'{finish:16s} {size}x{size} '
        f'lin_rgb=({diff[...,0].mean():.3f},{diff[...,1].mean():.3f},{diff[...,2].mean():.3f}) '
        f'rough={rough.mean():.3f} ao={ao.mean():.3f}'
    )


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit('Usage: python art/finishes/scan_costa.py SCANS OUT [name ...]')
    scans_dir = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    targets = sys.argv[3:] or list(FINISHES)
    for target in targets:
        if target not in FINISHES:
            sys.exit(f'Unknown Costa finish: {target}')
        build(scans_dir, out_dir, target)
