# Meridian interior finishes

Travertine and felt are original procedural materials for Ovis World. Their maps come entirely from local numerical fields. [Oak](#scanned-oak), [walnut](#scanned-walnut) and [concrete](#scanned-concrete) are scans. The procedural materials are licensed under the repository MIT license (see LICENSE). The palette follows the Meridian vision brief.

## Use in Godot 4.8

Load `res://decor/finishes/<name>.tres` as a `StandardMaterial3D`, or as a `ShaderMaterial` for oak and concrete. Supply normals, tangents and UV1 in metres **after** mesh scaling. Use one UV unit per metre in both axes. The resources apply the reciprocal tile size and anisotropic mip filtering. For a 3 m by 2 m floor, span UV `[0,0]` to `[3,2]`, not `[1,1]`. Align U with the long grain, form boards or stone beds. Rotate UV islands for vertical veneer. Keep UVs continuous across adjoining floor meshes.

| Name | One repeat U × V in metres | Pixels | Mean roughness | Detail |
|---|---:|---:|---:|---|
| oak | 1.70 × 1.70 | 2048 × 2048 | 0.26 | Scanned satin smoked oak, nine 189 mm courses |
| walnut | 1.80 × 0.93 | 2048 × 2048 | 0.425 | Scanned satin veneer, five book-matched 186 mm strips |
| concrete | 1.80 × 1.80 | 1024 × 1024 | 0.857 | Scanned board-formed concrete, twelve 122 mm form boards |
| travertine | 1.20 × 0.60 | 1536 × 768 | 0.429 | Honed pale stone, vein cut, recessed pores |
| felt | 0.24 × 0.24 | 1024 × 1024 | 0.909 | Charcoal nonwoven wool, low specular, tinted grazing rim |

The `.res` files are self-contained `PortableCompressedTexture2D` resources for desktop GPUs supporting BC7, BC5 and BC4. No import presets, plugins, scripts or PNGs are required at runtime.

- `_color.res` uses BC7. RGB is sRGB albedo. Alpha is **linear roughness**, not opacity. Leave transparency off.
- `_normal.res` uses BC5. RG encodes tangent X+ and Y+ with positive Z reconstructed by Godot. Do not invert green.
- `_ao.res` uses BC4 red for local cavity occlusion on stone. No directional lighting is baked into RGB.

## Scanned oak

The oak maps come from [Wood Floor](https://polyhaven.com/a/wood_floor) by Dimitrios Savva at Poly Haven, licensed CC0. [scan.py](scan.py) turns the grain along U, halves the 4K maps and matches the average color of the procedural oak the lightmaps were baked with, so NightGI and the day bake stay valid.

`oak.gdshader` lays one of the nine scanned boards in every 1.7 m slot, either way round and with a slight tone change, so the floor has no repeating tile. It scales the scanned roughness to a satin finish and varies it across the room to suggest foot traffic. Set `metres` when a mesh's UV is not in metres.

The three 4K PNGs are not in Git. Download them from `https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/wood_floor/` and check their SHA-256:

```
c949cb64cd03ff4a63a9dd4d15fb2aaaa0fa39ea0146836df8d3f2d40e309567  wood_floor_diff_4k.png
e9b56638e26b437450427e3004d178dcc1045d90123382406fcb53b0d8cf1089  wood_floor_nor_gl_4k.png
25e47db25da65d1c600f992d42e355f7263f133fda56a810eae8ab97ac86954b  wood_floor_rough_4k.png
```

Rebuild with NumPy, Pillow and ImageMagick 7, where SCANS holds the PNGs:

```sh
maps=$(mktemp -d)
python art/finishes/scan.py SCANS "$maps"
tools/godot.sh --headless --path game --script ../art/finishes/pack.gd -- "$maps" oak
```

## Scanned walnut

The walnut maps come from [Walnut Veneer](https://polyhaven.com/a/walnut_veneer) by Jenelle van Heerden at Poly Haven, licensed CC0. `scan.py` turns the grain along U and keeps five whole veneer strips, cut where the first and last rows meet like any other strip joint. The raw sheet is pale and even, so the script deepens its contrast to match oiled walnut and halves its relief to match a satin finish. The average color and roughness stay those of the procedural walnut, which keeps the bakes valid. The normal map is 2048 × 1024.

`walnut.tres` stays a `StandardMaterial3D`. The bookcase shader, `game/worlds/meridian/joinery.gdshader`, samples the same maps at the same metric scale and gives every board its own part of the sheet. `gallery.gd` lays the grain along the gallery's box-built framing at load.

Download the three 4K PNGs from `https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/walnut_veneer/` and check their SHA-256:

```
90692ed343dd86f42baaef170673a7426e8160531d71a1b549d9f5e3105067e1  walnut_veneer_diff_4k.png
7e927f038526b64ec73edf9ff0c6b03911e6d2f3b89574fc23c8033cc369c278  walnut_veneer_nor_gl_4k.png
45fe215d351f948ae6c9916c560e9af25d81410240b76755cad0640e154b8f92  walnut_veneer_rough_4k.png
```

Rebuild as for oak, adding `walnut` to both commands:

```sh
python art/finishes/scan.py SCANS "$maps" walnut
tools/godot.sh --headless --path game --script ../art/finishes/pack.gd -- "$maps" walnut
```

## Scanned concrete

The concrete maps come from [Wood Textured Concrete](https://polyhaven.com/a/wood_textured_concrete) by Dimitrios Savva at Poly Haven, licensed CC0. `scan.py` turns the board marks along U and reduces the 4K maps to 1024 pixels. It mutes the paint flakes and rust of the scanned wall and uses its cavity map to darken seams and air holes. The average color matches the procedural concrete the lightmaps were baked with.

`concrete.gdshader` lays one of twelve scanned form boards in every 1.8 m slot, the same way as the oak, so the ceiling has no repeating tile. It leaves out the scanned boards that are too narrow or too marked to repeat.

Download the four 4K PNGs from `https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/wood_textured_concrete/` and check their SHA-256:

```
bae6784685e8605170d6881b789790bb99d1a3ba711c9cceeb02c9cff65a59fb  wood_textured_concrete_diff_4k.png
dea883c58121f6aa28fc035acdb1163fccc1d5e1b07622093c2614ee61b0d8a4  wood_textured_concrete_nor_gl_4k.png
f018ebbf859a47b8bb5fbb3c1511dfa94cb14bb641db6e6657376e4fbd61349c  wood_textured_concrete_rough_4k.png
3117702c53adecae1b5ad2850395331c18ebf39e4816531371bbe48294f6b11e  wood_textured_concrete_ao_4k.png
```

Rebuild as for the oak, passing `concrete` to both scripts:

```sh
maps=$(mktemp -d)
python art/finishes/scan.py SCANS "$maps" concrete
tools/godot.sh --headless --path game --script ../art/finishes/pack.gd -- "$maps" concrete
```

## Sources and processing

The exact local sources are [bake.py](bake.py) and [pack.gd](pack.gd). [SHA256SUMS](SHA256SUMS) covers the sources, validation script and all runtime files, relative to the repository root. Check with `sha256sum -c art/finishes/SHA256SUMS`.

1. Seed NumPy PCG64 with `41012`. Filter Gaussian fields in periodic frequency space. Warp timber growth shells, vessels and rays, then cut and stagger boards. Invert the timber relief for cast concrete and cut pits into it. Warp limestone beds and dissolve pockets along the strata. Layer twelve curled fibre directions for felt.
2. Derive albedo, roughness and height from those same features. Take wrapped central differences of height in millimetres divided by pixel pitch in millimetres. Normalize `[-dH/dcolumn, +dH/drow, 1]` for top-down image rows.
3. Write temporary 8-bit PNGs. Generate mip chains in Godot, renormalizing normals before discarding Z. Encode the channels above and save with Zstandard compression.

Rebuild outside the checkout from its root. The recorded build used Python 3.14.10, NumPy 2.5.5, Pillow 13.0.0 and Godot 4.8 stable `6b1d9928d` on Linux x86-64. Other encoder or math library versions may produce different bytes.

```sh
out=$(mktemp -d)
mkdir -p "$out/maps" "$out/proof/decor/finishes"
printf 'config_version=5\n' > "$out/proof/project.godot"
cp game/decor/finishes/*.tres "$out/proof/decor/finishes/"
python art/finishes/bake.py "$out/maps"
godot --headless --path "$out/proof" --script "$PWD/art/finishes/pack.gd" -- "$out/maps"
godot --headless --path "$out/proof" --script "$PWD/art/finishes/validate.gd"
diff -qr -x 'oak*' -x 'walnut*' -x 'concrete*' game/decor/finishes "$out/proof/decor/finishes"
```

`bake.py` still draws the old procedural oak, walnut and concrete, because the other finishes continue their random sequence. `pack.gd` ignores those maps.

## Selva finishes

Six scanned CC0 Poly Haven materials live alongside the Meridian finishes in `game/decor/finishes/` using the same BC7 (`_color.res`), BC5 (`_normal.res`) and BC4 (`_ao.res`) layout and one-UV-unit-per-metre convention.

| Name | Poly Haven scan | Author | One repeat U × V in metres | Pixels | Mean roughness |
|---|---|---|---:|---:|---:|
| mossy_rock | [Mossy Rock](https://polyhaven.com/a/mossy_rock) | Rob Tuytel | 3.00 × 3.00 | 2048 × 2048 | 0.805 |
| jungle_ground | [Brown Mud Leaves 01](https://polyhaven.com/a/brown_mud_leaves_01) | Rob Tuytel | 1.30 × 1.30 | 2048 × 2048 | 0.920 |
| teak | [Plank Flooring 04](https://polyhaven.com/a/plank_flooring_04) | Dimitrios Savva | 2.00 × 2.00 | 2048 × 2048 | 0.401 |
| bark | [Bark Brown 02](https://polyhaven.com/a/bark_brown_02) | Rob Tuytel | 1.00 × 1.00 | 1024 × 1024 | 0.902 |
| rattan | [Bamboo Wall 03](https://polyhaven.com/a/bamboo_wall_03) | Amal Kumar | 1.85 × 1.85 | 1024 × 1024 | 0.838 |
| jute_rug | [Hessian 230](https://polyhaven.com/a/hessian_230) | colormass, Rico Cilliers | 0.269 × 0.267 | 1024 × 1024 | 0.860 |

`teak` rotates the scan a quarter turn CCW so plank grain runs along U, matching `oak` and `walnut`. `jute_rug` resamples the slightly non-square scan to 1024 × 1024 while keeping its exact physical dimensions in `uv1_scale`, and lifts roughness into natural matte fiber range to match a low specular floor rug.

The source PNGs are not in Git. Download them from Poly Haven and check their SHA-256:

- `mossy_rock` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/mossy_rock/`):
  ```
  bbd0401e580fc23c7e9defde18123a41cbce8a133646dbbf76ed887cda4c6814  mossy_rock_diff_4k.png
  d9b98748bf2c3bc9ed8a3d896c51454c869ca56fb34fa3924789c68149b15eb3  mossy_rock_nor_gl_4k.png
  d00662894ee668fd1f51e52a2e3b4b48d55371aa7ba2c3134630a1294f76c0e1  mossy_rock_rough_4k.png
  fee8ab350ef1cfc8b2be661eeec034a1cfa205a3564da08ebb517c9e5d706146  mossy_rock_ao_4k.png
  ```
- `jungle_ground` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/brown_mud_leaves_01/`):
  ```
  d4ff9caa342e3ba8272ddb4fe6ea7c69bc1908de68ae6cf767d2e4d2c8edadc3  brown_mud_leaves_01_diff_4k.png
  6e8fb31e5e37a4e6c62532c5b186088fe799cfe26bb68a7d2b9b8d8b92136d18  brown_mud_leaves_01_nor_gl_4k.png
  5ad692aa8c864ae8d2587a1dfe8061f4572c4cde24bf8d2ea76b555632d17b32  brown_mud_leaves_01_rough_4k.png
  b223443a0f0ddda5742fdee50003c34aa7e321e16caa9c80d4291f4c5fee6ff4  brown_mud_leaves_01_ao_4k.png
  ```
- `teak` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/4k/plank_flooring_04/`):
  ```
  374d5df715e22bdc6086d733d5300400e86cc9140d8104b58b96423092de8bf7  plank_flooring_04_diff_4k.png
  2f532c1451007f3eb49290b5a20823deb4f448002789a7400a5a34dc33d726bf  plank_flooring_04_nor_gl_4k.png
  7c008aae0fb8185be3d3655c0180083fab43d94b1a1d952ecad9d42022c54377  plank_flooring_04_rough_4k.png
  08bfeb7b8f57294c784c0cd787e1eecca432291d72f373b9dbe5099532b56de9  plank_flooring_04_ao_4k.png
  ```
- `bark` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/2k/bark_brown_02/`):
  ```
  e2c2563e4149bf06386f8e8db590d5c2d7e8f2459e3e08132fe616acb2d07085  bark_brown_02_diff_2k.png
  d37078fc9b058f60b9445e53f8fef7c74caf8065b325a07521152b6033229456  bark_brown_02_nor_gl_2k.png
  e36caff0fcb15dc78998d83fae32b83c5afe711a086e342af34b417d8104ac76  bark_brown_02_rough_2k.png
  ec1bb5a63f0aa9866e7ccf7a29b2c15b8e8ca780ad5d3327bd060dbf4b5df9b0  bark_brown_02_ao_2k.png
  ```
- `rattan` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/2k/bamboo_wall_03/`):
  ```
  e534daed9b9f0c0eaee8147a4c9a56453c3ca4c50d5f2df4e2b6eb57463d2515  bamboo_wall_03_diff_2k.png
  e66e566fdb30d1d67d996c60fa592d95ab3c5e31255b55d445c382e522575ac6  bamboo_wall_03_nor_gl_2k.png
  c5ad1f11bec3270f8039ba28f2f8aa33546971782fbfd1a78e236c40061f9630  bamboo_wall_03_rough_2k.png
  febcd9a36881fb57e4711941763355342c223d4521e33165aad430787c03f53b  bamboo_wall_03_ao_2k.png
  ```
- `jute_rug` (`https://dl.polyhaven.org/file/ph-assets/Textures/png/2k/hessian_230/`):
  ```
  edda26fe2be84c156c1e17f158c3c3cd1c5078a51602eef78c3c2a1355eca4fe  hessian_230_diff_2k.png
  a15dc22dfdc3a57715afca999ae417266096146f63a1f6219066a91d58d65b9d  hessian_230_nor_gl_2k.png
  afc2e8370dabf92fbe584e5da35a84f70ede96b4d9e1b682609fe4f5c6ac2b57  hessian_230_rough_2k.png
  aa5a8fa93ade6e88f5a5c0a5dcd2dccff7c701dd70f460e32f2778b2052e6cbe  hessian_230_ao_2k.png
  ```

Rebuild with [scan_selva.py](scan_selva.py) and [pack_selva.gd](pack_selva.gd), where `SCANS` holds the downloaded 4K (`mossy_rock`, `brown_mud_leaves_01`, `plank_flooring_04`) and 2K (`bark_brown_02`, `bamboo_wall_03`, `hessian_230`) PNGs:

```sh
maps=$(mktemp -d)
python art/finishes/scan_selva.py SCANS "$maps"
tools/godot.sh --headless --path game --script ../art/finishes/pack_selva.gd -- "$maps"
```
