"""Run with a scratch directory and the Liberation 2 font directory (type only).
Then tools/godot.sh --headless --path game --script ../art/finishes/pack.gd -- DIR meridian
and repack studio with pack.gd. No fonts or source PNGs ship with the room.
"""
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'finishes'))
from bake import Field, Layers, noise, normals, unit

out, fonts = map(Path, sys.argv[1:])
titles = '''A Quiet Meridian|The Salt Stair|Low Tide Almanac|The Willow Mile
Houses of Rain|Summer in Ochre|A Field of Hours|Nocturne Atlas
Shadow Orchards|The Near Shore|A History of Dusk|Fern & Flint
Winter at Noon|The Copper Wind|Feather Cities|Gardens of Glass
Sky in Transit|West of Amber|The Last Arcade|A Slower Sea
Rooms of Light|An Inland Moon|The Tidal Court|Letters to Arbor
Under Sorrel|The Winding Year|Plum & Thistle|Stone & Silk
Parallel Rivers|The Night Index|The Long Veranda|Eight Lanterns
The Indigo Key|The Third Coast|Clocks of Clay|Orchard Weather
Maps for Iona|A Violet Harbour|Wintering Birds|The Sun Room
Music in Ash|The Water Clock|Harbour Studies|Pale Equinox
Chapters of Sand|Under Copper|The Quiet Pier|A Cedar Atlas'''.replace('\n', '|').split('|')
colors = '233d39 702e28 9f7641 263746 844029 bda682 505934 52202a 324f50 382622 733728 887452 4b343a c3b597 374844 42261c'.split()


def save(name: str, rgb: Field, height: Field, rough: Field, mm: float) -> None:
    rgba = np.dstack((rgb, rough * 255))
    for suffix, data in [('color', rgba), ('normal', normals(height, mm))]:
        Image.fromarray(data.clip(0, 255).astype('uint8')).save(out / f'{name}_{suffix}.png')


def weave() -> None:
    shape = (512, 512)
    y, x = np.indices(shape) * np.pi / 4
    warp = np.cos(x + .26 * noise(shape, 2, 17))
    weft = np.cos(y + .26 * noise(shape, 17, 2))
    twill = np.sin((x - y) / 4 + .36 * warp) * .5 + .5
    yarn = warp * twill + weft * (1 - twill)
    slubs = noise(shape, 1, 11) + noise(shape, 8, 1)
    nap = noise(shape)
    tone = 193 + 24*yarn + 12*slubs + 12*nap + 5*noise(shape, 15)
    save('twill', np.dstack([tone]*3), .098*yarn + .022*nap + .018*slubs, .87-.04*yarn, .35)


def typeset(draw: ImageDraw.ImageDraw, text: str, center: tuple[int, int], size: int,
            face: str = 'Serif-Bold') -> None:
    font = ImageFont.truetype(str(fonts / f'Liberation{face}.ttf'), size)
    if font.getlength(text) > 321:
        font = font.font_variant(size=int(size*321/font.getlength(text)))
    draw.text(center, text, 255, font, anchor='mm')


def binding(i: int, cover: bool) -> Layers:
    w, h = (256, 352) if cover else (512, 96)
    shape = (h, w)
    y, x = np.indices(shape)
    edge = np.minimum.reduce([x-9, w-10-x, y-9, h-10-y])
    foil = Image.new('L', (w, h))
    d = ImageDraw.Draw(foil)
    color = np.array(list(bytes.fromhex(colors[i % 16])))
    style = (i + i//16) % 4
    label = np.zeros(shape)
    if cover:
        for r in [20, 24]:
            d.rectangle((r, r, w-r, h-r), outline=255, width=1)
        for r in range(14, 54, 6):
            d.ellipse((128-r, 172-r, 128+r, 172+r), outline=255)
        d.line((128, 80, 128, 264), 255, 2)
        typeset(d, 'M  E  R  I  D  I  A  N', (128, 295), 13)
    else:
        if style == 0:
            label[14:82, 79:433] = 1
            d.rectangle((81, 16, 431, 80), outline=255, width=2)
        if style == 2:
            d.rectangle((28, 20, 484, 76), outline=255, width=1)
        for s in [1, -1]:
            for t in [[34, 42, 67], [43], [38, 45], []][style]:
                a = t if s == 1 else w-t
                d.line((a, 10, a, 85), 255, 3 if t in (42, 45) else 1)
        typeset(d, titles[i], (243 if style == 3 else 256, 46), [36, 39, 34, 37][style],
                ['Serif-Bold', 'Serif-Italic', 'Serif-Bold', 'Sans-Bold'][style])
        if style in [1, 3]:
            d.polygon([(451, 48), (462, 34), (473, 48), (462, 62)], fill=255)
    grain = noise(shape) + .7*noise(shape, 1.3)
    if style == 1:
        grain += .65*(np.cos(x*2) + np.cos(y*2))
    fray = unit(.85 - abs(edge)/4 + grain*.18)
    ink = np.asarray(foil)/255 * unit(1.26 + .18*grain)
    gold = [55, 39, 29] if color.mean() > 135 else [226, 190, 122]
    dye = color * (1 - .48*label[..., None])
    patina = 5*grain + 5*noise(shape, 8) + 30*fray - 26*np.exp(-abs(edge)/3)
    rgb = dye + (gold-dye)*ink[..., None] + patina[..., None]
    relief = .024*grain + .16*ink - .16*label + .08*fray
    return rgb, relief, [.53, .83, .56, .74][style] - ink*.29 + grain*.02


def library() -> None:
    rgb = np.zeros((2048, 2048, 3))
    height, rough = np.zeros((2, 2048, 2048))
    for cover, count in [(False, 48), (True, 16)]:
        for i in range(count):
            dye, relief, polish = binding(i, cover)
            h, w = relief.shape
            x, y = i*w % 2048, (1152 if cover else 0) + i*w//2048*h
            tile = np.s_[y:y+h, x:x+w]
            rgb[tile], height[tile], rough[tile] = dye, relief, polish
    sheets = noise((192, 2048), 55, .5) + .6*noise((192, 2048), 5, .5)
    falloff = np.exp(-np.abs(np.arange(192)[:, None]-10)/13)
    tone = sheets*11 - 73*(falloff+falloff[::-1])
    rgb[1856:] = [201, 177, 139] + tone[..., None]
    height[1856:], rough[1856:] = sheets*.09, .85
    save('bindings', rgb, height, rough, .58)


library()
weave()
