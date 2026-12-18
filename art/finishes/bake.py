"""Bake the five periodic height fields in millimetres to a scratch directory."""
from pathlib import Path
import sys

import numpy as np
from PIL import Image


Shape = tuple[int, int]
Field = np.ndarray
Layers = tuple[Field, Field, Field]
rng = np.random.default_rng(41012)


def unit(a: Field) -> Field:
    return np.clip(a, 0, 1)


def noise(shape: Shape, x: float = 0, y: float | None = None, angle: float = 0) -> Field:
    """Unit variance Gaussian field on a torus, with radii in pixels."""
    a = rng.standard_normal(shape, dtype=np.float32)
    if not x:
        return a
    v = np.fft.fftfreq(shape[0])[:, None]
    u = np.fft.rfftfreq(shape[1])
    if angle:
        c, s = np.cos(angle), np.sin(angle)
        u, v = c*u+s*v, c*v-s*u
    kernel = np.exp(-2 * np.pi**2 * ((u*x)**2 + (v*(x if y is None else y))**2)).astype('f')
    a = np.fft.irfft2(np.fft.rfft2(a) * kernel, s=shape, axes=(0, 1))
    return (a - a.mean()) / a.std()


def flow(field: Field, v: Field) -> Field:
    """Resample across the grain without breaking either wrap."""
    i = np.floor(v).astype(int)
    t = v - i
    x = np.arange(v.shape[1])
    return (1-t)*field[i % len(field), x] + t*field[(i+1) % len(field), x]


def growth(shape: Shape, mm: float, veneer: bool) -> tuple[Field, Field]:
    # Growth shells in a tangential cut. Bow the pith and vary cutting depth
    # along the log, then resample pores and fibres along the same grain.
    y = np.arange(shape[0], dtype='f')[:, None]
    warp = 4*noise(shape, 105, 48) + 1.1*noise(shape, 35, 18) + .25*noise(shape, 9, 6)
    v = y + warp
    if veneer:
        radius = 62 * np.sin(2*np.pi*(v/shape[0]*2 + .012*noise(shape, 190, 60)))
        depth = 45 + 9*noise(shape, 185, 100)
    else:
        radius = (v - rng.uniform(.12, .88)*len(y)) * mm
        depth = rng.uniform(25, 80) + 6*noise(shape, 140, 90)
    r = np.hypot(radius, depth) + 1.3*noise(shape, 55, 18) + .22*noise(shape, 16, 6)
    return v, r / (5.8 if veneer else 4.4)


def timber(shape: Shape, mm: float, veneer: bool = False) -> Layers:
    v, phase = growth(shape, mm, veneer)
    band = np.sin(2*np.pi*phase)
    early = unit((band-.08)*1.15)
    streak = flow(noise(shape, 90, 5), v)
    fibre = flow(noise(shape, 12, .48), v)
    vessels = unit((flow(noise(shape, 3, .38), v) + early*.78 - 1.14)*1.5)
    ray = unit((noise(shape, 1.4, 3.4) - 1.75)*1.3) * unit(streak+.45)
    shade = (9 if veneer else 5)*streak + 5*fibre + 3*noise(shape, 3, .48)
    shade += (8 if veneer else 5)*np.cos(2*np.pi*phase) - 6*early - 16*vessels
    shade += (6 if veneer else 17)*ray
    height = .009*fibre - .072*vessels + .009*band + .006*noise(shape)
    return shade, height, .024*fibre + .094*vessels + .014*streak


def board(size: Shape, mm: float, cast: bool) -> Field:
    rows, length = size
    shade, height, rough = timber(size, mm)
    y, x = np.indices(size, dtype='f') + .5
    edge = np.minimum(np.minimum(x, length-x), np.minimum(y, rows-y))*mm
    joint = unit(1.25 - edge/(2.3 if cast else 1.55))
    if cast:
        joint *= unit(.76 + .26*noise(size, 3))
    shade += rng.normal(0, 6) - 56*joint
    height -= (.95 if cast else .53)*joint
    return np.stack([shade, height, rough + .14*joint])


def planks(shape: Shape, mm: float, cast: bool) -> Field:
    # Keep adjacent end joints separated, including across the wrap.
    joints = [(.04, .56), (.29, .76), (.13, .64), (.41, .84),
              (.23, .68), (.02, .47), (.34, .81), (.18, .69)]
    rows, w = shape[0]//len(joints), shape[1]
    maps = np.zeros((3, *shape), dtype='f')
    for row, (start, end) in enumerate(joints):
        start, split = int(w*start), int(w*(end-start))
        parts = [board((rows, length), mm, cast) for length in (split, w-split)]
        strip = np.concatenate(parts, axis=2)
        maps[:, row*rows:(row+1)*rows] = np.roll(strip, start, 2)
    return np.roll(maps, rows//3, 1)


def concrete(shape: Shape, mm: float) -> tuple[Field, Field, Field, Field]:
    s, h, rough = planks(shape, mm, True)
    grit = noise(shape)
    wash = 5*noise(shape, 54) + 4*noise(shape, 14) + 3*noise(shape, 4) + 4*grit
    bubbles = unit((noise(shape, 2.2) + .17*grit - 2.26)*1.35)
    holes = np.maximum(bubbles, unit((noise(shape, .74) - 1.98)*1.7))
    # The formwork leaves a positive ridge, the trapped air a depression.
    return (.6*s + wash - 32*holes, -1.85*h + .034*grit - .95*holes,
            .72 + .48*rough + .004*wash + .14*holes, 1 - .55*holes - .13*unit(-h*2))


def stone(shape: Shape) -> tuple[Field, Field, Field, Field]:
    # Vein-cut limestone: interrupted beds and vugs following the same strata.
    g = noise(shape)
    v = np.arange(shape[0], dtype='f')[:, None] + 12*noise(shape, 100, 60)
    v += 3*noise(shape, 27, 14) + 1.6*noise(shape, 7, 5) + .57*g
    bed = flow(noise(shape, 165, 10), v)
    lamina = flow(noise(shape, 60, 1.75), v)
    pores = flow(noise(shape, 6, 1.6), v) + .44*noise(shape, 1) - .4*bed - .3*lamina
    holes = unit((pores - 1.83)*1.45)
    calcite = unit((noise(shape, 11) + .55*lamina - 1.18)*1.6)
    s = 6*bed + 4*lamina + 11*calcite + 3*noise(shape, 3) + 3*g - 49*holes
    return s, .009*g - .37*holes, .425 + .24*holes + .028*g - .046*calcite, 1-.38*holes


def wool(shape: Shape) -> Layers:
    # Curl layers of short, randomly oriented locks into a non-woven nap.
    y = np.arange(shape[0], dtype='f')[:, None]
    locks = np.zeros(shape, dtype='f')
    for i in range(12):
        a = noise(shape, 9, .42, i*np.pi/12)
        v = y + 2.4*noise(shape, 5)
        locks += unit((flow(a, v) - .8)*1.25)
    nap = (locks-locks.mean())/locks.std()
    s = 8*nap + 3*noise(shape, 2) + 1.8*noise(shape, 20)
    return s, .033*nap + .018*noise(shape, 2), .91 - .035*nap


def normals(h: Field, mm: float) -> Field:
    # Rows grow down, tangent +Y points up. Derivatives cross tile borders.
    nx = (np.roll(h, 1, 1)-np.roll(h, -1, 1))/(2*mm)
    ny = (np.roll(h, -1, 0)-np.roll(h, 1, 0))/(2*mm)
    d = np.sqrt(1+nx*nx+ny*ny)
    return np.stack([nx/d, ny/d, 1/d], axis=2)*127.5 + 127.5


def bake(name: str, width: int, metres: float, color: list[int]) -> None:
    shape = (width if name == 'felt' else width//2, width)
    mm = metres*1000/width
    maps = {}
    if name == 'oak':
        s, h, r = planks(shape, mm, False)
        rough = .525+r
    elif name == 'walnut':
        s, h, r = timber(shape, mm, True)
        rough = .415+r
    elif name == 'felt':
        s, h, rough = wool(shape)
    else:
        s, h, rough, ao = concrete(shape, mm) if name == 'concrete' else stone(shape)
        maps['ao'] = ao*255
    rgb = color + (s-s.mean())[:, :, None]*[1.04, 1, .92]
    maps['color'] = np.dstack([rgb, rough*255])
    maps['normal'] = normals(h, mm)
    for suffix, pixels in maps.items():
        path = Path(sys.argv[1]) / f'{name}_{suffix}.png'
        Image.fromarray(np.clip(pixels.round(), 0, 255).astype('uint8')).save(path)


if __name__ == '__main__':
    bake('oak', 2048, 2.88, [138, 106, 74])
    bake('walnut', 2048, 1.6, [105, 68, 47])
    bake('concrete', 1792, 2.4, [156, 154, 148])
    bake('travertine', 1536, 1.2, [215, 202, 180])
    bake('felt', 1024, .24, [46, 47, 51])
