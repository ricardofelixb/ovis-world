"""Run with the pinned Blender and Pillow. Never save changes to the source.

Set scene['asset_class'] to a key in art/budgets.yaml. Mark meshes that
need collision with obj['interactive'] and provide the matching COL_ mesh.
"""
import argparse
import io
import json
import re
import struct
import sys
from pathlib import Path

import bpy
from PIL import Image


def texture_sizes(gltf: dict, data: bytes, start: int) -> list[dict]:
    textures = []
    for image in gltf.get('images', []):
        view = gltf['bufferViews'][image['bufferView']]
        offset = start + view.get('byteOffset', 0)
        with Image.open(io.BytesIO(data[offset:offset + view['byteLength']])) as texture:
            textures.append(dict(name=image.get('name', 'embedded'), size=texture.size))
    return textures


def stats(path: Path, asset_class: str) -> dict:
    # Count the exported primitives, including instances and evaluated modifiers,
    # rather than guessing from the Blender edit cage. Charge LOD0 only.
    data = path.read_bytes()
    size, = struct.unpack_from('<I', data, 12)
    gltf = json.loads(data[20:20 + size])
    tris = shapes = 0
    visemes = set()
    for node in gltf['nodes']:
        name = node['name']
        if 'mesh' not in node or name.startswith('COL_') or re.search(r'_LOD\d+$', name):
            continue
        mesh = gltf['meshes'][node['mesh']]
        primitives = mesh['primitives']
        if asset_class == 'mascot':
            # The four speech channels have a separate allowance from ARKit 52.
            names = mesh.get('extras', {}).get('targetNames', [])
            visemes.update(set(names) & {'viseme_A', 'viseme_E', 'viseme_O', 'viseme_U'})
        tris += sum(gltf['accessors'][p['indices']]['count'] // 3 for p in primitives)
        shapes += len(primitives[0].get('targets', []))
    textures = texture_sizes(gltf, data, 28 + size)  # GLB header + two chunk headers
    joints = {j for skin in gltf.get('skins', []) for j in skin['joints']}
    return dict(asset_class=asset_class, tris=tris, materials=len(gltf.get('materials', [])),
                textures=textures, bones=len(joints), shape_keys=shapes - len(visemes),
                **({'visemes': sorted(visemes)} if visemes else {}))


def prepare_meshes(scene: bpy.types.Scene) -> None:
    if scene.unit_settings.scale_length != 1:
        raise ValueError('Expected one metre per Blender unit')
    meshes = {obj.name: obj for obj in scene.objects if obj.type == 'MESH'}
    if not meshes:
        raise ValueError('No meshes to export')
    bpy.ops.object.select_all(action='DESELECT')
    for name, obj in meshes.items():
        if not re.fullmatch(r'(SM|SK|COL)_[A-Za-z0-9]+(?:_(?!LOD)[A-Za-z0-9]+)*(?:_LOD[1-9]\d*)?', name):
            raise ValueError(f'{name}: expected SM_, SK_ or COL_ and optional _LOD1 etc.')
        if obj.get('interactive') and 'COL_' + name[3:] not in meshes:
            raise ValueError(f'{name}: missing COL_ collision mesh')
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True, isolate_users=True)


def export(path: Path) -> None:
    pin = Path(__file__).with_name('blender.version').read_text().strip()
    if '.'.join(map(str, bpy.app.version)) != pin:
        raise ValueError(f'Blender {pin} required, got {bpy.app.version_string}')
    scene = bpy.context.scene
    prepare_meshes(scene)
    path.parent.mkdir(parents=True, exist_ok=True)
    result = bpy.ops.export_scene.gltf(filepath=str(path), export_format='GLB',
                                       use_active_scene=True, export_yup=True, export_tangents=True)
    if result != {'FINISHED'}:
        raise ValueError(f'{path}: export failed')
    report = stats(path, scene['asset_class'])
    path.with_suffix('.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True, type=Path)
    try:
        export(parser.parse_args(sys.argv[sys.argv.index('--') + 1:]).out.resolve())
    except Exception as error:
        sys.exit(f'{bpy.data.filepath}: {error}')
