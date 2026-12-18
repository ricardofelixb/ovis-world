"""Validate UV channel 2 on each static mesh in a disposable Blender session."""
import math
import sys

import bpy
from mathutils.geometry import area_tri


def check_overlap(obj: bpy.types.Object) -> None:
    # Sync makes Blender select the mesh faces as well as the UV islands.
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.context.tool_settings.use_uv_select_sync = True
    bpy.context.tool_settings.mesh_select_mode = (False, False, True)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.reveal()
    bpy.ops.mesh.select_all(action='DESELECT')
    if bpy.ops.uv.select_overlap() != {'FINISHED'}:
        raise ValueError('could not check UV2 overlap')
    bpy.ops.object.mode_set(mode='OBJECT')
    if any(face.select for face in obj.data.polygons):
        raise ValueError('overlapping UV2')


def check(obj: bpy.types.Object) -> None:
    mesh = obj.data
    if len(mesh.uv_layers) < 2:
        raise ValueError('missing UV2')
    mesh.uv_layers.active_index = 1
    check_overlap(obj)
    # Switching edit modes invalidates earlier references to mesh data.
    uv = mesh.uv_layers[1].uv
    if any(not 0 <= value <= 1 for corner in uv for value in corner.vector):
        raise ValueError('UV2 outside the unit square')
    resolution = obj.get('lightmap_size', 1024)
    for tri in mesh.loop_triangles:
        a, b, c = (uv[i].vector for i in tri.loops)
        area = area_tri(*(obj.matrix_world @ mesh.vertices[i].co for i in tri.vertices))
        density = resolution * math.sqrt(abs((b - a).cross(c - a)) / (2 * area)) if area else 0
        if not 32 <= density <= 512:
            raise ValueError(f'UV2 density {density:.1f} texels/m on face {tri.polygon_index}, expected 32..512')


if __name__ == '__main__':
    for obj in bpy.context.scene.objects:
        if obj.type == 'MESH' and obj.name.startswith('SM_'):
            try:
                check(obj)
            except Exception as error:
                sys.exit(f'{bpy.data.filepath}: {obj.name}: {error}')
