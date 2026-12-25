"""Build art/selva/pavilion.blend for Selva (Blender 5.3.0).

Run via:
  blender --background --threads 1 --factory-startup --python-exit-code 1 \
      --python art/selva/build_pavilion.py

All geometry is authored in Godot world coordinates (X=East, Y=Up, Z=South,
North=-Z facing the river & waterfall) and rotated +90 deg around X into
Blender Z-up so export_glb.py (export_yup=True) restores exact Godot axes.
"""

from __future__ import annotations

import math
import random
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector
from mathutils.geometry import area_tri

REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_BLEND = REPO_ROOT / "art" / "selva" / "pavilion.blend"

# Right-handed rotation mapping Godot (x, y, z) -> Blender (x, -z, y).
G2B = Matrix.Rotation(math.pi / 2.0, 4, "X")

# ---------------------------------------------------------------------------
# Architectural Layout Constants (Godot metres)
# ---------------------------------------------------------------------------
DECK_X0, DECK_X1 = -29.5, 17.2
DECK_Z0, DECK_Z1 = -6.8, 6.8

# Primary structural column X bays (all clear of the 12 desk footprints).
COL_XS = [-29.0, -23.6, -18.6, -12.2, -7.5, -2.85, 2.85, 7.5, 12.2, 16.8]
COL_Z_N = -6.2
COL_Z_S = 6.2
NAVE_X = 2.85

# Exact 12 desk station centers (X, Z) + 2 hero arrival lanterns.
DESK_SLOTS = [
    (5.2, -3.65),
    (9.4, -3.65),
    (5.6, 1.25),
    (9.8, 1.25),
    (-5.4, -3.65),
    (-9.6, -3.65),
    (-5.4, 1.25),
    (-9.6, 1.25),
    (-21.2, -3.65),
    (-26.0, -3.65),
    (-21.2, 1.65),
    (-26.0, 1.65),
]
ARRIVAL_LANTERNS = [(-3.65, -0.8), (3.65, -0.8)]

# Roof analytic parameters (cross-gable + raised wing clerestory):
# East/West wings: Y_wing(z) = 6.412 - 0.36 * |z| for |z| in [1.40, 7.95]
#   |z|=7.95 -> 3.550m, |z|=6.20 -> 4.180m, |z|=1.40 -> 5.908m
# Central North-South cathedral gable: Y_nave(x) = 7.150 - 0.56 * |x|
#   |x|=0.00 -> 7.150m, |x|=2.85 -> 5.554m, meets Y_wing along |x|=(0.738+0.36|z|)/0.56
ROOF_X0, ROOF_X1 = -29.85, 17.75
ROOF_Z_EAVE = 7.95
CLER_Z = 1.40
CLER_CAP_Z = 1.95
WING_SLOPE = 0.36
NAVE_SLOPE = 0.56
RIDGE_Y = 7.150
WING_RIDGE_VIRTUAL = 6.412  # 3.550 + 7.95 * 0.36
NAVE_Z_EAVE = 8.05


def y_wing(abs_z: float) -> float:
    return WING_RIDGE_VIRTUAL - WING_SLOPE * abs_z


def y_nave(abs_x: float) -> float:
    return RIDGE_Y - NAVE_SLOPE * abs_x


def x_valley(abs_z: float) -> float:
    return (RIDGE_Y - WING_RIDGE_VIRTUAL + WING_SLOPE * abs_z) / NAVE_SLOPE


def y_cap(abs_z: float) -> float:
    return RIDGE_Y - WING_SLOPE * abs_z


def x_cap_valley(abs_z: float) -> float:
    return (WING_SLOPE / NAVE_SLOPE) * abs_z


def roof_soffit_y(x: float, z: float) -> float:
    az = abs(z)
    ax = abs(x)
    if ax <= x_valley(max(az, CLER_Z)):
        return y_nave(ax)
    if az >= CLER_Z:
        return y_wing(az)
    return y_cap(az)


# ---------------------------------------------------------------------------
# Material Definitions (21 materials <= 22 budget, textures=[])
# ---------------------------------------------------------------------------
MATERIAL_SPECS = {
    "teak": ((0.16, 0.085, 0.045, 1.0), 0.52, 0.0),
    "walnut": ((0.24, 0.135, 0.072, 1.0), 0.46, 0.0),
    "oak": ((0.38, 0.245, 0.135, 1.0), 0.50, 0.0),
    "travertine": ((0.76, 0.71, 0.62, 1.0), 0.62, 0.0),
    "mossy_rock": ((0.16, 0.165, 0.155, 1.0), 0.84, 0.0),
    "brass": ((0.82, 0.63, 0.34, 1.0), 0.36, 0.88),
    "dark_metal": ((0.09, 0.085, 0.08, 1.0), 0.42, 0.78),
    "rattan": ((0.56, 0.38, 0.20, 1.0), 0.72, 0.0),
    "jute_rug": ((0.62, 0.51, 0.37, 1.0), 0.90, 0.0),
    "shingle": ((0.11, 0.075, 0.052, 1.0), 0.78, 0.0),
    "linen": ((0.82, 0.77, 0.69, 1.0), 0.86, 0.0),
    "rust": ((0.58, 0.22, 0.12, 1.0), 0.84, 0.0),
    "sage": ((0.27, 0.38, 0.31, 1.0), 0.84, 0.0),
    "cream": ((0.88, 0.83, 0.74, 1.0), 0.78, 0.0),
    "ink": ((0.06, 0.075, 0.085, 1.0), 0.58, 0.05),
    "wine": ((0.30, 0.09, 0.10, 1.0), 0.72, 0.0),
    "ceramic": ((0.44, 0.23, 0.15, 1.0), 0.76, 0.0),
    "silk": ((0.98, 0.84, 0.58, 1.0), 0.55, 0.0),
    "lamp": ((1.0, 0.85, 0.56, 1.0), 0.25, 0.0),
    "halo": ((0.96, 0.74, 0.42, 1.0), 0.35, 0.0),
    "water": ((0.04, 0.085, 0.08, 1.0), 0.06, 0.08),
}


class MatLib:
    def __init__(self) -> None:
        self.mats: dict[str, bpy.types.Material] = {}
        for name, (rgba, rough, metal) in MATERIAL_SPECS.items():
            mat = bpy.data.materials.new(name=name)
            bsdf = mat.node_tree.nodes.get("Principled BSDF") if mat.node_tree else None
            if bsdf is not None:
                bsdf.inputs["Base Color"].default_value = rgba
                bsdf.inputs["Roughness"].default_value = rough
                bsdf.inputs["Metallic"].default_value = metal
                if name in ("lamp", "halo", "silk"):
                    bsdf.inputs["Emission Color"].default_value = rgba
                    bsdf.inputs["Emission Strength"].default_value = (
                        3.5 if name == "lamp" else (2.0 if name == "halo" else 1.4)
                    )
            self.mats[name] = mat


class PartBuilder:
    """Collects geometry in Godot coords for one SM_* object with metre UV1."""

    def __init__(self, name: str, matlib: MatLib) -> None:
        self.name = name
        self.matlib = matlib
        self.bm = bmesh.new()
        self.uv_layer = self.bm.loops.layers.uv.new("UVMap")
        self.mat_order: list[str] = []
        self.mat_idx: dict[str, int] = {}

    def mid(self, mat_name: str) -> int:
        if mat_name not in self.mat_idx:
            self.mat_idx[mat_name] = len(self.mat_order)
            self.mat_order.append(mat_name)
        return self.mat_idx[mat_name]

    def _apply_box_uv(
        self,
        faces: list[bmesh.types.BMFace],
        origin: Vector,
        basis: Matrix,
        grain_local: Vector,
        uv_scale: float = 1.0,
    ) -> None:
        inv_b = basis.inverted()
        grain_w = (basis @ grain_local).normalized()
        for f in faces:
            n = f.normal
            if n.length < 1e-6:
                continue
            # Project grain onto face plane; if parallel to normal, pick fallback tangent.
            u_dir = grain_w - n * grain_w.dot(n)
            if u_dir.length < 0.2:
                # Pick local axis least parallel to normal
                for cand in (Vector((1, 0, 0)), Vector((0, 0, 1)), Vector((0, 1, 0))):
                    cw = (basis @ cand).normalized()
                    u_dir = cw - n * cw.dot(n)
                    if u_dir.length > 0.3:
                        break
            u_dir.normalize()
            v_dir = n.cross(u_dir).normalized()
            for loop in f.loops:
                p = loop.vert.co - origin
                loop[self.uv_layer].uv = (p.dot(u_dir) * uv_scale, p.dot(v_dir) * uv_scale)

    def add_box(
        self,
        center: tuple[float, float, float] | Vector,
        size: tuple[float, float, float] | Vector,
        mat: str,
        grain: str = "auto",
        bevel: float = 0.0,
        rot: Euler | Matrix | None = None,
        smooth: bool = False,
        uv_scale: float = 1.0,
    ) -> list[bmesh.types.BMFace]:
        c = Vector(center)
        s = Vector(size)
        if s.x <= 1e-4 or s.y <= 1e-4 or s.z <= 1e-4:
            return []
        if grain == "auto":
            if s.y >= s.x and s.y >= s.z:
                grain_local = Vector((0, 1, 0))
            elif s.x >= s.z:
                grain_local = Vector((1, 0, 0))
            else:
                grain_local = Vector((0, 0, 1))
        elif grain == "x":
            grain_local = Vector((1, 0, 0))
        elif grain == "y":
            grain_local = Vector((0, 1, 0))
        else:
            grain_local = Vector((0, 0, 1))

        scale_m = Matrix.Diagonal((s.x, s.y, s.z, 1.0))
        ret = bmesh.ops.create_cube(self.bm, size=1.0, matrix=scale_m)
        verts = ret["verts"]
        vset = set(verts)
        edges = [e for e in self.bm.edges if e.verts[0] in vset and e.verts[1] in vset]
        faces = [f for f in self.bm.faces if all(v in vset for v in f.verts)]

        if bevel > 0.0:
            max_bev = min(s.x, s.y, s.z) * 0.32
            b_off = min(bevel, max_bev)
            if b_off > 0.0015:
                bev = bmesh.ops.bevel(
                    self.bm,
                    geom=edges,
                    offset=b_off,
                    segments=1,
                    affect="EDGES",
                    clamp_overlap=True,
                )
                verts = [v for v in (set(verts) | set(bev["verts"])) if v.is_valid]
                faces = list({f for v in verts for f in v.link_faces})

        if rot is None:
            basis = Matrix.Identity(3)
            xform = Matrix.Translation(c)
        elif isinstance(rot, Euler):
            basis = rot.to_matrix()
            xform = Matrix.Translation(c) @ basis.to_4x4()
        else:
            basis = rot.to_3x3()
            xform = Matrix.Translation(c) @ basis.to_4x4()

        bmesh.ops.transform(self.bm, matrix=xform, verts=verts)
        self.bm.normal_update()
        mi = self.mid(mat)
        for f in faces:
            f.material_index = mi
            f.smooth = smooth
        self._apply_box_uv(faces, c, basis, grain_local, uv_scale)
        return faces

    def add_beam(
        self,
        p0: tuple[float, float, float] | Vector,
        p1: tuple[float, float, float] | Vector,
        width: float,
        height: float,
        mat: str,
        bevel: float = 0.012,
        up_hint: Vector = Vector((0, 1, 0)),
        smooth: bool = False,
    ) -> list[bmesh.types.BMFace]:
        a = Vector(p0)
        b = Vector(p1)
        delta = b - a
        length = delta.length
        if length < 1e-4:
            return []
        axis = delta / length
        up = up_hint - axis * up_hint.dot(axis)
        if up.length < 1e-4:
            up = Vector((1, 0, 0)) - axis * axis.x
        up.normalize()
        side = up.cross(axis).normalized()
        up = axis.cross(side).normalized()
        # Local X = axis (length), Y = up (height), Z = side (width)
        rot = Matrix((axis, up, side)).transposed()
        center = (a + b) * 0.5
        return self.add_box(center, (length, height, width), mat, grain="x", bevel=bevel, rot=rot, smooth=smooth)

    def add_quad_slab(
        self,
        p00: Vector,
        p10: Vector,
        p11: Vector,
        p01: Vector,
        thickness: float,
        mat: str,
        grain_dir: Vector | None = None,
        uv_origin: Vector = Vector((0, 0, 0)),
    ) -> list[bmesh.types.BMFace]:
        """Create a closed 3D slab extruded downward along face normal by thickness."""
        e1 = p10 - p00
        e2 = p01 - p00
        n = e1.cross(e2)
        if n.length < 1e-6:
            return []
        n.normalize()
        # Ensure normal points generally +Y (upward) so top is p* and bottom is p* - n*t
        if n.y < 0:
            p10, p01 = p01, p10
            e1 = p10 - p00
            e2 = p01 - p00
            n = e1.cross(e2).normalized()

        top = [self.bm.verts.new(p) for p in (p00, p10, p11, p01)]
        bot = [self.bm.verts.new(p - n * thickness) for p in (p00, p10, p11, p01)]
        faces: list[bmesh.types.BMFace] = []
        try:
            faces.append(self.bm.faces.new(top))
            faces.append(self.bm.faces.new(list(reversed(bot))))
            for i in range(4):
                j = (i + 1) % 4
                faces.append(self.bm.faces.new([top[j], top[i], bot[i], bot[j]]))
        except ValueError:
            return faces

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        mi = self.mid(mat)
        g = grain_dir.normalized() if grain_dir is not None else e1.normalized()
        for f in faces:
            f.material_index = mi
            f.smooth = False
            fn = f.normal
            u_dir = g - fn * g.dot(fn)
            if u_dir.length < 0.2:
                u_dir = (e2 - fn * e2.dot(fn))
                if u_dir.length < 0.2:
                    u_dir = Vector((1, 0, 0)) - fn * fn.x
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                q = loop.vert.co - uv_origin
                loop[self.uv_layer].uv = (q.dot(u_dir), q.dot(v_dir))
        return faces

    def add_frustum(
        self,
        center_bottom: tuple[float, float, float] | Vector,
        r_bottom: float,
        r_top: float,
        height: float,
        segments: int,
        mat: str,
        smooth: bool = True,
        cap_bottom: bool = True,
        cap_top: bool = True,
        rot_y: float = 0.0,
        axis_rot: Matrix | None = None,
    ) -> list[bmesh.types.BMFace]:
        """Vertical (or rotated) cylinder/frustum with metre UV1 and clean caps."""
        cb = Vector(center_bottom)
        rb = max(r_bottom, 0.005)
        rt = max(r_top, 0.005)
        rings = []
        for y_val, rad in ((0.0, rb), (height, rt)):
            ring = []
            for i in range(segments):
                ang = rot_y + 2.0 * math.pi * i / segments
                p = Vector((math.cos(ang) * rad, y_val, math.sin(ang) * rad))
                if axis_rot is not None:
                    p = axis_rot @ p
                ring.append(self.bm.verts.new(cb + p))
            rings.append(ring)

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        circ = math.pi * (rb + rt)
        for i in range(segments):
            j = (i + 1) % segments
            # Winding for outward normal when x=cos, z=sin, y=up:
            # cross((j-i), up) -> outward when order is [b_j, b_i, t_i, t_j]
            f = self.bm.faces.new([rings[0][j], rings[0][i], rings[1][i], rings[1][j]])
            f.material_index = mi
            f.smooth = smooth
            u0 = circ * i / segments
            u1 = circ * (i + 1) / segments
            uvs = [(u1, 0.0), (u0, 0.0), (u0, height), (u1, height)]
            for loop, uv in zip(f.loops, uvs):
                loop[self.uv_layer].uv = uv
            faces.append(f)

        if cap_top:
            ft = self.bm.faces.new(list(reversed(rings[1])))
            ft.material_index = mi
            ft.smooth = False
            for i, loop in enumerate(ft.loops):
                ang = rot_y + 2.0 * math.pi * (segments - 1 - i) / segments
                loop[self.uv_layer].uv = (math.cos(ang) * rt, math.sin(ang) * rt)
            faces.append(ft)

        if cap_bottom:
            fb = self.bm.faces.new(list(rings[0]))
            fb.material_index = mi
            fb.smooth = False
            for i, loop in enumerate(fb.loops):
                ang = rot_y + 2.0 * math.pi * i / segments
                loop[self.uv_layer].uv = (math.cos(ang) * rb, math.sin(ang) * rb)
            faces.append(fb)

        return faces

    def add_lathe(
        self,
        center: tuple[float, float, float] | Vector,
        profile: list[tuple[float, float]],
        segments: int,
        mat: str,
        smooth: bool = True,
        cap_bottom: bool = True,
        cap_top: bool = True,
        rot_y: float = 0.0,
        scale_xz: tuple[float, float] = (1.0, 1.0),
    ) -> list[bmesh.types.BMFace]:
        """Revolve (radius, y) profile around Y axis. Keep radius >= 0.008."""
        c = Vector(center)
        sx, sz = scale_xz
        rings = []
        v_cum = [0.0]
        for k in range(1, len(profile)):
            dr = profile[k][0] - profile[k - 1][0]
            dy = profile[k][1] - profile[k - 1][1]
            v_cum.append(v_cum[-1] + math.hypot(dr, dy))

        for r, y in profile:
            rad = max(r, 0.008)
            ring = []
            for i in range(segments):
                ang = rot_y + 2.0 * math.pi * i / segments
                ring.append(self.bm.verts.new(c + Vector((math.cos(ang) * rad * sx, y, math.sin(ang) * rad * sz))))
            rings.append(ring)

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        avg_r = sum(p[0] for p in profile) / len(profile) * 0.5 * (sx + sz)
        circ = 2.0 * math.pi * max(avg_r, 0.04)

        for k in range(len(profile) - 1):
            r0, r1 = rings[k], rings[k + 1]
            v0, v1 = v_cum[k], v_cum[k + 1]
            for i in range(segments):
                j = (i + 1) % segments
                f = self.bm.faces.new([r0[j], r0[i], r1[i], r1[j]])
                f.material_index = mi
                f.smooth = smooth
                u0 = circ * i / segments
                u1 = circ * (i + 1) / segments
                for loop, uv in zip(f.loops, [(u1, v0), (u0, v0), (u0, v1), (u1, v1)]):
                    loop[self.uv_layer].uv = uv
                faces.append(f)

        if cap_top and profile[-1][0] >= 0.008:
            ft = self.bm.faces.new(list(reversed(rings[-1])))
            ft.material_index = mi
            ft.smooth = False
            r_top = profile[-1][0]
            for i, loop in enumerate(ft.loops):
                ang = rot_y + 2.0 * math.pi * (segments - 1 - i) / segments
                loop[self.uv_layer].uv = (math.cos(ang) * r_top, math.sin(ang) * r_top)
            faces.append(ft)

        if cap_bottom and profile[0][0] >= 0.008:
            fb = self.bm.faces.new(list(rings[0]))
            fb.material_index = mi
            fb.smooth = False
            r_bot = profile[0][0]
            for i, loop in enumerate(fb.loops):
                ang = rot_y + 2.0 * math.pi * i / segments
                loop[self.uv_layer].uv = (math.cos(ang) * r_bot, math.sin(ang) * r_bot)
            faces.append(fb)

        return faces

    def add_plush_cushion(
        self,
        center: tuple[float, float, float] | Vector,
        size: tuple[float, float, float],
        mat: str,
        rot: Euler | Matrix | None = None,
        bevel_frac: float = 0.24,
        segments: int = 2,
    ) -> list[bmesh.types.BMFace]:
        """Soft sculpted upholstery cushion with puffed crown and beveled welt."""
        c = Vector(center)
        sx, sy, sz = size
        scale_m = Matrix.Diagonal((sx, sy, sz, 1.0))
        ret = bmesh.ops.create_cube(self.bm, size=1.0, matrix=scale_m)
        verts = ret["verts"]
        vset = set(verts)
        edges = [e for e in self.bm.edges if e.verts[0] in vset and e.verts[1] in vset]
        faces = [f for f in self.bm.faces if all(v in vset for v in f.verts)]

        b_off = min(sx, sy, sz) * bevel_frac
        bev = bmesh.ops.bevel(
            self.bm,
            geom=edges,
            offset=b_off,
            segments=segments,
            profile=0.62,
            affect="EDGES",
            clamp_overlap=True,
        )
        verts = [v for v in (set(verts) | set(bev["verts"])) if v.is_valid]
        faces = list({f for v in verts for f in v.link_faces})

        # Gentle organic pillow puff on top/bottom center
        for v in verts:
            nx = v.co.x / max(sx * 0.5, 1e-4)
            nz = v.co.z / max(sz * 0.5, 1e-4)
            puff = max(0.0, 1.0 - 0.5 * (nx * nx + nz * nz))
            v.co.y += math.copysign(sy * 0.08 * puff, v.co.y)

        if rot is None:
            basis = Matrix.Identity(3)
            xform = Matrix.Translation(c)
        elif isinstance(rot, Euler):
            basis = rot.to_matrix()
            xform = Matrix.Translation(c) @ basis.to_4x4()
        else:
            basis = rot.to_3x3()
            xform = Matrix.Translation(c) @ basis.to_4x4()

        bmesh.ops.transform(self.bm, matrix=xform, verts=verts)
        self.bm.normal_update()
        mi = self.mid(mat)
        for f in faces:
            f.material_index = mi
            f.smooth = True
        self._apply_box_uv(faces, c, basis, Vector((1, 0, 0)))
        return faces

    def finalize(self) -> bpy.types.Object:
        # Clean any tiny degenerate faces and triangulate N-gons so glTF generates full tangents
        bmesh.ops.dissolve_degenerate(self.bm, dist=1e-4, edges=list(self.bm.edges))
        ngons = [f for f in self.bm.faces if len(f.verts) > 4]
        if ngons:
            bmesh.ops.triangulate(self.bm, faces=ngons)
        bmesh.ops.transform(self.bm, matrix=G2B, verts=list(self.bm.verts))
        self.bm.normal_update()

        mesh = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(mesh)
        self.bm.free()

        for mname in self.mat_order:
            mesh.materials.append(self.matlib.mats[mname])

        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.scene.collection.objects.link(obj)
        generate_and_verify_uv2(obj)
        return obj


# ---------------------------------------------------------------------------
# Bulletproof UV2 Lightmap Unwrap & Density Sizing
# ---------------------------------------------------------------------------
LIGHTMAP_SIZES = [256, 384, 512, 640, 768, 896, 1024, 1152, 1280, 1536, 1792, 2048]


def _uv2_unit_densities(obj: bpy.types.Object) -> tuple[float, float, int]:
    mesh = obj.data
    mesh.calc_loop_triangles()
    uv = mesh.uv_layers[1].uv
    min_d = float("inf")
    max_d = 0.0
    zero_count = 0
    for tri in mesh.loop_triangles:
        a, b, c = (uv[i].vector for i in tri.loops)
        area = area_tri(*(obj.matrix_world @ mesh.vertices[i].co for i in tri.vertices))
        if area <= 1e-10:
            zero_count += 1
            continue
        uv_area = abs((b - a).cross(c - a)) * 0.5
        d = math.sqrt(uv_area / area)
        if d < min_d:
            min_d = d
        if d > max_d:
            max_d = d
    return min_d, max_d, zero_count


def _pack_uv2(obj: bpy.types.Object, angle_deg: float, margin: float) -> tuple[float, float, bool]:
    mesh = obj.data
    if len(mesh.uv_layers) < 2:
        mesh.uv_layers.new(name="Lightmap")
    mesh.uv_layers.active_index = 1

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.context.tool_settings.use_uv_select_sync = True
    bpy.context.tool_settings.mesh_select_mode = (False, False, True)

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.reveal()
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(
        angle_limit=math.radians(angle_deg),
        island_margin=margin,
        area_weight=0.0,
        correct_aspect=True,
        scale_to_bounds=False,
    )
    bpy.ops.uv.average_islands_scale()
    bpy.ops.uv.pack_islands(margin=margin * 0.4, rotate=True, scale=True)

    # Check overlap
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.uv.select_overlap()
    bpy.ops.object.mode_set(mode="OBJECT")
    has_overlap = any(p.select for p in obj.data.polygons)

    min_d, max_d, _ = _uv2_unit_densities(obj)
    return min_d, max_d, has_overlap


def generate_and_verify_uv2(obj: bpy.types.Object) -> None:
    best = None
    # Smaller margins prevent many-island meshes (trusses, books, lanterns) from losing UV area.
    for angle_deg, margin in ((52.0, 0.0018), (45.0, 0.0012), (45.0, 0.003), (36.0, 0.0015), (28.0, 0.001)):
        min_d, max_d, has_overlap = _pack_uv2(obj, angle_deg, margin)
        if has_overlap:
            continue
        # Clamp tiny floating-point overshoot to [0, 1]
        uv = obj.data.uv_layers[1].uv
        for corner in uv:
            corner.vector.x = min(1.0, max(0.0, corner.vector.x))
            corner.vector.y = min(1.0, max(0.0, corner.vector.y))
        # Find a clean lightmap_size <= 2048 where 32 <= res*min_d and res*max_d <= 512
        for res in LIGHTMAP_SIZES:
            if res * min_d >= 34.0 and res * max_d <= 500.0:
                obj["lightmap_size"] = res
                print(
                    f"  {obj.name:16s} tris={len(obj.data.loop_triangles):5d} "
                    f"lm={res:4d} density=[{res*min_d:5.1f}, {res*max_d:5.1f}]"
                )
                return
        best = (min_d, max_d, angle_deg)

    if best is None:
        raise RuntimeError(f"{obj.name}: could not produce non-overlapping UV2")
    min_d, max_d, _ = best
    res_low = math.ceil(33.0 / max(min_d, 1e-6))
    res_high = math.floor(508.0 / max(max_d, 1e-6))
    if res_low <= res_high and res_low <= 2560:
        res = min(2560, max(256, ((res_low + 63) // 64) * 64))
        if res > res_high:
            res = res_high
        obj["lightmap_size"] = int(res)
        print(
            f"  {obj.name:16s} tris={len(obj.data.loop_triangles):5d} "
            f"lm={res:4d} density=[{res*min_d:5.1f}, {res*max_d:5.1f}] (fit)"
        )
        return
    raise RuntimeError(
        f"{obj.name}: UV2 density out of range: min_d={min_d:.5f} max_d={max_d:.5f} need_res={res_low}..{res_high}"
    )


# ---------------------------------------------------------------------------
# 1. SM_Deck — Oiled dark teak plank boardwalk + brass inlays + rim fascia
# ---------------------------------------------------------------------------
def build_deck(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Deck", matlib)
    # West flank deck (X in [-29.5, -2.25]) and East flank deck (X in [2.25, 17.2])
    # Top sits at Y = 0.0; grain runs North-South (along Z) toward the waterfall!
    for x0, x1 in ((DECK_X0, -2.25), (2.25, DECK_X1)):
        # Split into 2.4m wide plank-bay panels with micro-bevel edges for subtle light catch
        span = x1 - x0
        n_panels = max(1, int(round(span / 2.4)))
        pw = span / n_panels
        for i in range(n_panels):
            px0 = x0 + i * pw
            px1 = px0 + pw
            b.add_box(((px0 + px1) * 0.5, -0.09, 0.0), (pw - 0.004, 0.18, DECK_Z1 - DECK_Z0), "teak", grain="z", bevel=0.004)

    # Sub-deck continuous dark teak base beneath runner (Y = -0.18..-0.025)
    b.add_box((0.0, -0.105, 0.0), (4.60, 0.16, 15.10), "teak", grain="z", bevel=0.0)

    # North & South teak shoulder projections flanking the central travertine runner
    for sx in (-1, 1):
        # North viewing terrace flanks: X in [2.25, 3.25], Z in [-7.55, -6.8]
        b.add_box((sx * 2.75, -0.09, -7.175), (1.00, 0.18, 0.75), "teak", grain="z", bevel=0.006)
        # South arrival terrace flanks: X in [2.25, 3.55], Z in [6.8, 7.55]
        b.add_box((sx * 2.90, -0.09, 7.175), (1.30, 0.18, 0.75), "teak", grain="z", bevel=0.006)

    # Heavy beveled perimeter rim fascia beams wrapping the deck skirt (Y = -0.30..0.005)
    # North rim (west & east of center terrace)
    b.add_box(((-29.5 - 3.25) * 0.5, -0.15, DECK_Z0 - 0.07), (26.25, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    b.add_box(((3.25 + 17.2) * 0.5, -0.15, DECK_Z0 - 0.07), (13.95, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    # North projection rim
    b.add_box((0.0, -0.15, -7.62), (6.64, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    for sx in (-1, 1):
        b.add_box((sx * 3.32, -0.15, -7.18), (0.14, 0.30, 0.88), "teak", grain="z", bevel=0.012)
    # South rim
    b.add_box(((-29.5 - 3.55) * 0.5, -0.15, DECK_Z1 + 0.07), (25.95, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    b.add_box(((3.55 + 17.2) * 0.5, -0.15, DECK_Z1 + 0.07), (13.65, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    b.add_box((0.0, -0.15, 7.62), (7.24, 0.30, 0.14), "teak", grain="x", bevel=0.012)
    for sx in (-1, 1):
        b.add_box((sx * 3.62, -0.15, 7.18), (0.14, 0.30, 0.88), "teak", grain="z", bevel=0.012)
    # West & East end rims
    b.add_box((DECK_X0 - 0.07, -0.15, 0.0), (0.14, 0.30, 13.88), "teak", grain="z", bevel=0.012)
    b.add_box((DECK_X1 + 0.07, -0.15, 0.0), (0.14, 0.30, 13.88), "teak", grain="z", bevel=0.012)

    # Recessed brushed brass perimeter inlay strips flush with deck (Y = 0.002)
    for z_in in (-6.55, 6.55):
        b.add_box(((-29.2 - 2.35) * 0.5, -0.005, z_in), (26.85, 0.014, 0.032), "brass", grain="x")
        b.add_box(((2.35 + 16.9) * 0.5, -0.005, z_in), (14.55, 0.014, 0.032), "brass", grain="x")
    # Transverse zone-threshold brass inlay strips at X = -12.2 and X = -18.6
    for x_in in (-18.6, -12.2):
        b.add_box((x_in, -0.005, 0.0), (0.032, 0.014, 13.06), "brass", grain="z")

    # Wide north arrival stone-and-teak step lip at riverfront edge
    b.add_box((0.0, -0.14, -7.82), (4.60, 0.18, 0.36), "teak", grain="x", bevel=0.010)
    b.add_box((0.0, -0.046, -7.65), (4.58, 0.014, 0.035), "brass", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 2. SM_Runner — Central honed travertine stone runner + brass border strips
# ---------------------------------------------------------------------------
def build_runner(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Runner", matlib)
    # Central honed travertine runner: X in [-2.20, +2.20], Z in [-7.55, +7.55]
    # Laid in staggered coursed stone slabs with micro-bevel joints!
    z_start, z_end = -7.55, 7.55
    slab_l = 1.0785  # 14 courses cleanly covering 15.10m
    n_rows = 14
    for row in range(n_rows):
        zr0 = z_start + row * slab_l
        zr1 = zr0 + slab_l
        zc = (zr0 + zr1) * 0.5
        # Alternate 4-slab and 5-slab running bond (staggered like target image!)
        if row % 2 == 0:
            xs = [-2.18, -1.09, 0.0, 1.09, 2.18]
        else:
            xs = [-2.18, -1.635, -0.545, 0.545, 1.635, 2.18]
        for i in range(len(xs) - 1):
            w = xs[i + 1] - xs[i] - 0.006
            xc = (xs[i] + xs[i + 1]) * 0.5
            b.add_box((xc, -0.010, zc), (w, 0.030, slab_l - 0.006), "travertine", grain="x", bevel=0.004)

    # Crisp continuous brushed brass border strips flanking the runner at X = +-2.215
    for sx in (-1, 1):
        b.add_box((sx * 2.215, -0.006, 0.0), (0.042, 0.022, 15.14), "brass", grain="z", bevel=0.002)
    # Brass end caps at north & south runner ends
    for sz in (-7.565, 7.565):
        b.add_box((0.0, -0.006, sz), (4.47, 0.022, 0.040), "brass", grain="x", bevel=0.002)

    return b.finalize()


# ---------------------------------------------------------------------------
# 3. SM_Pilings — Teak stilt pilings, volcanic basalt footings (<-4.2m), knee-braces
# ---------------------------------------------------------------------------
def build_pilings(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Pilings", matlib)
    piling_zs = [-6.2, 0.0, 6.2]

    # Heavy longitudinal under-deck teak bearer beams along Z = -6.2, 0.0, 6.2
    for z in piling_zs:
        b.add_box(((-29.4 + 17.1) * 0.5, -0.40, z), (46.5, 0.34, 0.28), "teak", grain="x", bevel=0.0)

    # Transverse cross-girders at every column X bay
    for x in COL_XS:
        b.add_box((x, -0.36, 0.0), (0.26, 0.30, 13.4), "teak", grain="z", bevel=0.0)

    # Stilt pilings descending cleanly below Y = -4.2m (to Y = -4.65m!)
    for ix, x in enumerate(COL_XS):
        for iz, z in enumerate(piling_zs):
            # Rounded dark teak stilt piling (Y = -2.65..-0.22)
            b.add_frustum((x, -2.70, z), 0.22, 0.21, 2.48, 10, "teak", smooth=True, cap_bottom=False, cap_top=True)
            # Tapered carved volcanic basalt pier footing descending below -4.2m (Y = -4.65..-2.45)
            b.add_frustum((x, -4.65, z), 0.44, 0.29, 2.20, 8, "mossy_rock", smooth=False, rot_y=math.pi / 8.0)
            # Dark bronze collar ring where timber meets basalt footing
            b.add_frustum((x, -2.47, z), 0.255, 0.255, 0.07, 10, "dark_metal", smooth=True)

            # Diagonal timber knee-braces angled UP from piling into bearer beams!
            if ix > 0:
                b.add_beam((x - 0.14, -1.35, z), (x - 1.15, -0.35, z), 0.15, 0.16, "teak", bevel=0.0)
            if ix < len(COL_XS) - 1:
                b.add_beam((x + 0.14, -1.35, z), (x + 1.15, -0.35, z), 0.15, 0.16, "teak", bevel=0.0)
            if iz == 0:
                b.add_beam((x, -1.35, z + 0.14), (x, -0.35, z + 1.10), 0.14, 0.15, "teak", bevel=0.0)
            elif iz == 2:
                b.add_beam((x, -1.35, z - 0.14), (x, -0.35, z - 1.10), 0.14, 0.15, "teak", bevel=0.0)

    # Extra north/south central terrace support pilings at (X = +-2.85, Z = +-7.3)
    for sx in (-1, 1):
        for sz in (-7.25, 7.25):
            b.add_frustum((sx * NAVE_X, -2.70, sz), 0.19, 0.18, 2.48, 12, "teak", smooth=True, cap_bottom=False)
            b.add_frustum((sx * NAVE_X, -4.65, sz), 0.38, 0.25, 2.20, 8, "mossy_rock", smooth=False, rot_y=math.pi / 8.0)

    return b.finalize()


# ---------------------------------------------------------------------------
# 4. SM_Columns — Heavy beveled teak columns on tapered basalt plinths + brass collars
# ---------------------------------------------------------------------------
def _add_column(
    b: PartBuilder,
    x: float,
    z: float,
    top_y: float,
    braces: list[tuple[float, float]],
    post_w: float = 0.34,
) -> None:
    # Stepped tapered volcanic basalt plinth (matching target image!)
    # Base pad (Y = 0.0..0.06)
    b.add_box((x, 0.03, z), (post_w + 0.28, 0.06, post_w + 0.28), "mossy_rock", grain="x", bevel=0.012)
    # Tapered square basalt pedestal (4-sided frustum rotated 45 deg, Y = 0.05..0.58)
    r_bot = (post_w + 0.24) * 0.5 * math.sqrt(2.0)
    r_top = (post_w + 0.08) * 0.5 * math.sqrt(2.0)
    b.add_frustum((x, 0.05, z), r_bot, r_top, 0.53, 4, "mossy_rock", smooth=False, rot_y=math.pi / 4.0)

    # Crisp brushed brass collar band + subtle recessed shadow reveal (Y = 0.58..0.645)
    b.add_box((x, 0.592, z), (post_w + 0.055, 0.024, post_w + 0.055), "dark_metal", grain="x", bevel=0.0)
    b.add_box((x, 0.625, z), (post_w + 0.045, 0.044, post_w + 0.045), "brass", grain="x", bevel=0.005)

    # Heavy beveled dark oiled teak structural post (Y = 0.64..top_y)
    shaft_h = top_y - 0.64
    b.add_box((x, 0.64 + shaft_h * 0.5, z), (post_w, shaft_h, post_w), "teak", grain="y", bevel=0.016)

    # Top timber capital corbel block + dark bronze mortise pin plate
    cap_y = top_y - 0.14
    b.add_box((x, cap_y, z), (post_w + 0.09, 0.16, post_w + 0.09), "teak", grain="x", bevel=0.0)
    b.add_box((x, cap_y - 0.10, z), (post_w + 0.03, 0.025, post_w + 0.03), "brass", grain="x", bevel=0.0)

    # 45 deg Balinese mortise-and-tenon timber knee-braces angled UP into overhead beams
    for dx, dz, by_top in braces:
        brace_y0 = by_top - 0.86
        brace_y1 = by_top - 0.08
        p0 = Vector((x + dx * (post_w * 0.45), brace_y0, z + dz * (post_w * 0.45)))
        p1 = Vector((x + dx * 0.86, brace_y1, z + dz * 0.86))
        b.add_beam(p0, p1, 0.13, 0.15, "teak", bevel=0.0)


def build_columns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Columns", matlib)
    y_plate = y_wing(abs(COL_Z_N)) - 0.08  # ~4.10m

    for ix, x in enumerate(COL_XS):
        is_nave = abs(abs(x) - NAVE_X) < 0.05
        for z in (COL_Z_N, COL_Z_S):
            if is_nave:
                top_y = y_nave(NAVE_X) - 0.04  # ~5.51m (tall cathedral nave columns!)
                braces = [
                    # Brace along Z inward into high nave longitudinal beam
                    (0.0, 1.0 if z < 0 else -1.0, top_y - 0.12),
                    # Brace outward into lower wing perimeter wall-plate beam at y_plate!
                    (1.0 if x > 0 else -1.0, 0.0, y_plate),
                ]
                _add_column(b, x, z, top_y, braces, post_w=0.38)
            else:
                top_y = y_wing(abs(z)) - 0.04  # ~4.14m
                braces = []
                if ix > 0:
                    braces.append((-1.0, 0.0, y_plate))
                if ix < len(COL_XS) - 1:
                    braces.append((1.0, 0.0, y_plate))
                braces.append((0.0, 1.0 if z < 0 else -1.0, y_plate))
                _add_column(b, x, z, top_y, braces, post_w=0.33)

    # Foreground central arrival nave columns at (X = +-2.85, Z = +1.0) — frames arrival vista!
    for sx in (-1, 1):
        top_y = y_nave(NAVE_X) - 0.04
        _add_column(
            b,
            sx * NAVE_X,
            1.0,
            top_y,
            [(0.0, -1.0, top_y - 0.12), (0.0, 1.0, top_y - 0.12)],
            post_w=0.38,
        )

    # West & East gable-end center columns at Z = 0.0 (supporting ridge gable trusses)
    for x in (-29.0, 16.8):
        _add_column(b, x, 0.0, 5.95, [(0.0, -1.0, 5.76), (0.0, 1.0, 5.76)], post_w=0.34)

    return b.finalize()


# ---------------------------------------------------------------------------
# 5. SM_Balustrade — Low minimalist teak handrail & bronze tension cables
# ---------------------------------------------------------------------------
def _add_railing_run(
    b: PartBuilder,
    p0: tuple[float, float],
    p1: tuple[float, float],
    height: float = 0.88,
    end_posts: tuple[bool, bool] = (True, True),
) -> None:
    a = Vector((p0[0], 0.0, p0[1]))
    c = Vector((p1[0], 0.0, p1[1]))
    delta = c - a
    length = delta.length
    if length < 0.2:
        return
    # Top beveled dark teak handrail (Y = height)
    b.add_beam(a + Vector((0, height, 0)), c + Vector((0, height, 0)), 0.088, 0.052, "teak", bevel=0.008)
    # Lower timber foot rail / curb (Y = 0.07)
    b.add_beam(a + Vector((0, 0.08, 0)), c + Vector((0, 0.08, 0)), 0.056, 0.042, "teak", bevel=0.005)
    # 4 taut dark bronze horizontal tension cables
    for cy in (0.24, 0.42, 0.60, 0.76):
        b.add_beam(a + Vector((0, cy, 0)), c + Vector((0, cy, 0)), 0.012, 0.012, "dark_metal", bevel=0.0)

    # Intermediate chamfered timber posts every ~1.9m
    n_seg = max(1, int(round(length / 1.95)))
    for i in range(n_seg + 1):
        if i == 0 and not end_posts[0]:
            continue
        if i == n_seg and not end_posts[1]:
            continue
        t = i / n_seg
        pos = a.lerp(c, t)
        b.add_box((pos.x, height * 0.5, pos.z), (0.082, height - 0.02, 0.082), "teak", grain="y", bevel=0.0)
        b.add_box((pos.x, 0.025, pos.z), (0.102, 0.05, 0.102), "brass", grain="x", bevel=0.0)


def build_balustrade(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Balustrade", matlib)
    zn = -6.58
    zs = 6.58
    xw = -29.22
    xe = 16.92

    # North riverfront flank railings — STOPS cleanly at X = +-2.55 so center waterfall vista is 100% OPEN!
    _add_railing_run(b, (xw, zn), (-2.55, zn), end_posts=(True, True))
    _add_railing_run(b, (2.55, zn), (xe, zn), end_posts=(True, True))

    # Graceful angled return handrails framing the central river terrace projection (like target image!)
    for sx in (-1, 1):
        # Short down-sloped cheek handrail at X = +-2.55 from Z = -6.58 to -7.45
        p_top = Vector((sx * 2.55, 0.88, -6.58))
        p_end = Vector((sx * 2.55, 0.62, -7.42))
        b.add_beam(p_top, p_end, 0.088, 0.052, "teak", bevel=0.008)
        b.add_box((sx * 2.55, 0.31, -7.42), (0.082, 0.62, 0.082), "teak", grain="y", bevel=0.008)
        b.add_box((sx * 2.55, 0.025, -7.42), (0.102, 0.05, 0.102), "brass", grain="x", bevel=0.004)
        for dy in (0.18, 0.36, 0.52):
            b.add_beam(Vector((sx * 2.55, dy + 0.16, -6.58)), Vector((sx * 2.55, dy, -7.42)), 0.012, 0.012, "dark_metal", bevel=0.0)

    # South railings (open across central arrival X in [-2.6, 2.6] and clear of Rack Console/Library)
    _add_railing_run(b, (xw, zs), (-18.6, zs), end_posts=(True, True))
    _add_railing_run(b, (-12.2, zs), (-2.6, zs), end_posts=(True, True))
    _add_railing_run(b, (2.6, zs), (4.1, zs), end_posts=(True, True))
    _add_railing_run(b, (7.1, zs), (xe, zs), end_posts=(True, True))

    # East & West end railings (east open-air river overlook; west flanks the study bookcase)
    _add_railing_run(b, (xe, zn), (xe, zs), end_posts=(False, False))
    _add_railing_run(b, (xw, zn), (xw, -4.65), end_posts=(False, True))
    _add_railing_run(b, (xw, 4.65), (xw, zs), end_posts=(True, False))

    return b.finalize()


# ---------------------------------------------------------------------------
# 6. SM_Screens — Architectural slatted bamboo-and-teak zone privacy screens
# ---------------------------------------------------------------------------
def _add_slat_screen(
    b: PartBuilder,
    x: float,
    z0: float,
    z1: float,
    height: float = 3.15,
    slat_pitch: float = 0.12,
) -> None:
    length = abs(z1 - z0)
    zc = (z0 + z1) * 0.5
    # Heavy dark teak frame (top rail, bottom plinth rail, end stiles)
    b.add_box((x, 0.06, zc), (0.11, 0.12, length), "teak", grain="z", bevel=0.008)
    b.add_box((x, 0.015, zc), (0.125, 0.03, length + 0.02), "brass", grain="z", bevel=0.003)
    b.add_box((x, height - 0.05, zc), (0.11, 0.10, length), "teak", grain="z", bevel=0.008)
    b.add_box((x, height * 0.5, z0 + 0.055), (0.11, height, 0.11), "teak", grain="y", bevel=0.008)
    b.add_box((x, height * 0.5, z1 - 0.055), (0.11, height, 0.11), "teak", grain="y", bevel=0.008)
    # Mid horizontal timber transom rail at Y = 2.35
    b.add_box((x, 2.35, zc), (0.085, 0.065, length - 0.18), "teak", grain="z", bevel=0.005)

    # Vertical woven bamboo/rattan & teak slats letting jungle light breathe through!
    n_slats = max(2, int((length - 0.24) / 0.14))
    step = (length - 0.24) / n_slats
    for i in range(n_slats):
        sz = z0 + 0.12 + (i + 0.5) * step
        mat = "rattan" if i % 2 == 0 else "oak"
        b.add_box((x, 1.24, sz), (0.048, 2.16, 0.032), mat, grain="y", bevel=0.0)
        b.add_box((x, 2.74, sz), (0.048, 0.70, 0.032), "teak", grain="y", bevel=0.0)


def build_screens(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Screens", matlib)
    # Between Canopy Veranda & Bamboo Study Salon (X = -12.2): generous 3.6m central open doorway!
    _add_slat_screen(b, -12.2, -5.85, -2.55, height=3.20)
    _add_slat_screen(b, -12.2, 2.55, 5.75, height=3.20)

    # South arrival threshold framing screens (clear of Water Basin at X=-2.75 & keeping North river vista wide open!)
    _add_slat_screen(b, -3.75, 3.65, 5.85, height=3.15)
    _add_slat_screen(b, 3.55, 3.65, 5.85, height=3.15)

    # Subtle east riverfront flank screen framing River Hall
    _add_slat_screen(b, 3.55, -5.85, -4.55, height=3.15)

    return b.finalize()


# ---------------------------------------------------------------------------
# 7. SM_Library — Floor-to-ceiling teak bookcases with recessed cove backlights
# ---------------------------------------------------------------------------
# Exported shelf geometry descriptors so SM_Books fills the EXACT same shelves!
BOOKCASE_SPECS = [
    # (center_x, center_z, yaw_rad, width, depth, n_bays, double_sided)
    # 1a & 1b) Twin Far West Bamboo Study Wall bookcases flanking the (-29.0, 0.0) gable column
    (-28.88, -2.42, math.pi / 2.0, 3.86, 0.48, 4, False),
    (-28.88, 2.42, math.pi / 2.0, 3.86, 0.48, 4, False),
    # 2) South Salon Feature Bookcase (faces North -Z, yaw = pi)
    (-15.50, 6.02, math.pi, 5.40, 0.48, 5, False),
    # 3) Double-sided Library Divider between Study desks & Salon (X = -18.6)
    (-18.60, -0.30, math.pi / 2.0, 3.60, 0.58, 4, True),
]
SHELF_YS = [0.82, 1.32, 1.82, 2.32, 2.82, 3.32]
CASE_H = 3.78


def _add_bookcase(
    b: PartBuilder,
    cx: float,
    cz: float,
    yaw: float,
    width: float,
    depth: float,
    n_bays: int,
    double_sided: bool,
) -> None:
    rot = Euler((0.0, yaw, 0.0), "XYZ").to_matrix()
    base = Vector((cx, 0.0, cz))

    def lp(x: float, y: float, z: float) -> Vector:
        return base + rot @ Vector((x, y, z))

    # Local frame: +X along bookcase width, +Y up, +Z out toward front face
    # Base plinth & brass kickplate
    b.add_box(lp(0, 0.055, 0), (width + 0.06, 0.11, depth + 0.04), "teak", grain="x", bevel=0.008, rot=rot)
    b.add_box(lp(0, 0.02, depth * 0.5 + 0.015), (width, 0.035, 0.018), "brass", grain="x", rot=rot)
    if double_sided:
        b.add_box(lp(0, 0.02, -depth * 0.5 - 0.015), (width, 0.035, 0.018), "brass", grain="x", rot=rot)

    # Lower closed credenza cabinet (Y = 0.11..0.80)
    b.add_box(lp(0, 0.455, 0), (width, 0.69, depth), "teak", grain="x", bevel=0.010, rot=rot)
    # Recessed lower walnut cabinet doors + brushed brass vertical pulls
    bay_w = (width - 0.12) / n_bays
    sides = (1, -1) if double_sided else (1,)
    for side in sides:
        for i in range(n_bays):
            bx = -width * 0.5 + 0.06 + (i + 0.5) * bay_w
            b.add_box(lp(bx, 0.455, side * (depth * 0.5 + 0.012)), (bay_w - 0.04, 0.58, 0.024), "walnut", grain="y", bevel=0.005, rot=rot)
            # Brass pull handle
            b.add_box(lp(bx + bay_w * 0.34, 0.49, side * (depth * 0.5 + 0.032)), (0.018, 0.14, 0.018), "brass", grain="y", bevel=0.003, rot=rot)

    # Solid dark walnut backing panel (full back if single-sided, central spine if double-sided)
    back_z = 0.0 if double_sided else (-depth * 0.5 + 0.025)
    b.add_box(lp(0, 0.80 + (CASE_H - 0.80) * 0.5, back_z), (width - 0.04, CASE_H - 0.84, 0.04), "walnut", grain="y", rot=rot)

    # Vertical beveled stiles between bays
    for i in range(n_bays + 1):
        sx = -width * 0.5 + 0.03 + i * ((width - 0.06) / n_bays)
        sw = 0.065 if (i == 0 or i == n_bays) else 0.045
        b.add_box(lp(sx, 0.80 + (CASE_H - 0.80) * 0.5, 0.0), (sw, CASE_H - 0.80, depth + 0.02), "teak", grain="y", bevel=0.006, rot=rot)

    # Horizontal thick beveled shelves + recessed warm cove LED backlight strips (halo!)
    for sy in SHELF_YS:
        b.add_box(lp(0, sy - 0.02, 0.0), (width - 0.04, 0.042, depth + 0.01), "teak", grain="x", bevel=0.005, rot=rot)
        # Warm cove LED strip tucked under the shelf above (illuminating books like Meridian!)
        if sy > SHELF_YS[0]:
            for side in sides:
                strip_z = side * (depth * 0.28) if double_sided else (-depth * 0.25)
                b.add_box(lp(0, sy - 0.044, strip_z), (width - 0.16, 0.012, 0.024), "halo", grain="x", rot=rot)

    # Crown top cornice + warm top wash strip
    b.add_box(lp(0, CASE_H + 0.045, 0.0), (width + 0.10, 0.095, depth + 0.08), "teak", grain="x", bevel=0.012, rot=rot)
    b.add_box(lp(0, CASE_H - 0.012, 0.0), (width - 0.12, 0.016, depth * 0.6), "halo", grain="x", rot=rot)


def build_library(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Library", matlib)
    for spec in BOOKCASE_SPECS:
        _add_bookcase(b, *spec)
    return b.finalize()


# ---------------------------------------------------------------------------
# 8. SM_BoardFrame — Carved dark teak & brass Operations Board at (-1.7, 0, -3.5)
# ---------------------------------------------------------------------------
def build_board_frame(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_BoardFrame", matlib)
    # Placed at (-1.7, 0, -3.5) facing South (+Z) toward arrival so dead-center X=0 stays wide open!
    cx, cz = -1.70, -3.50
    w_tot = 2.52
    h_tot = 2.28
    d_tot = 0.42

    # Stepped volcanic basalt footing pad (Y = 0..0.12)
    b.add_box((cx, 0.06, cz), (w_tot + 0.18, 0.12, d_tot + 0.16), "mossy_rock", grain="x", bevel=0.014)
    # Recessed illuminated warm plinth cove reveal (just like Meridian's hero-meridian.jpg!)
    b.add_box((cx, 0.165, cz), (w_tot - 0.06, 0.09, d_tot - 0.08), "halo", grain="x")
    b.add_box((cx, 0.225, cz), (w_tot + 0.06, 0.032, d_tot + 0.06), "brass", grain="x", bevel=0.005)

    # Lower carved teak dado plinth (Y = 0.24..0.72)
    b.add_box((cx, 0.48, cz), (w_tot + 0.02, 0.48, d_tot), "teak", grain="x", bevel=0.014)
    b.add_box((cx, 0.735, cz), (w_tot + 0.08, 0.035, d_tot + 0.06), "travertine", grain="x", bevel=0.006)

    # Main carved teak monolith frame surrounding the directory liner (Y = 0.75..2.22)
    # Left & right thick beveled stiles
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.19, 1.48, cz), (0.14, 1.46, d_tot - 0.04), "teak", grain="y", bevel=0.012)
    # Top carved cornice lintel
    b.add_box((cx, 2.20, cz), (w_tot + 0.12, 0.16, d_tot + 0.06), "teak", grain="x", bevel=0.014)
    # Crisp brushed brass inner bezel reveal framing the 2.24m x 1.32m board face
    b.add_box((cx, 2.11, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    b.add_box((cx, 0.765, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.125, 1.44, cz + 0.155), (0.026, 1.35, 0.045), "brass", grain="y", bevel=0.003)
    # Hidden warm top grazing light bar inside the brass bezel
    b.add_box((cx, 2.085, cz + 0.135), (2.18, 0.016, 0.026), "halo", grain="x")

    # Recessed dark ink back plate where OperationsBoard mounts cleanly
    b.add_box((cx, 1.44, cz + 0.02), (2.24, 1.36, 0.18), "ink", grain="x")

    # Architectural slatted dark teak back face (facing North toward river) so it looks refined from all angles!
    for i in range(15):
        sx = cx - 1.05 + i * 0.15
        b.add_box((sx, 1.44, cz - 0.145), (0.06, 1.34, 0.05), "walnut", grain="y", bevel=0.006)

    return b.finalize()


# ---------------------------------------------------------------------------
# 9. SM_RackConsole — Slatted teak & brass helper/server rack console
# ---------------------------------------------------------------------------
def build_rack_console(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RackConsole", matlib)
    # Placed at (5.6, 0, 5.85) matching Meridian's rack anchor, facing North (-Z)!
    cx, cz = 5.60, 5.85
    w, h, d = 2.46, 2.18, 0.72

    # Base basalt plinth + teak frame
    b.add_box((cx, 0.06, cz), (w + 0.10, 0.12, d + 0.08), "mossy_rock", grain="x", bevel=0.010)
    b.add_box((cx, 0.14, cz), (w + 0.02, 0.04, d + 0.02), "brass", grain="x", bevel=0.004)
    # Side vertical teak cheeks + slatted ventilation ribs
    for sx in (-1, 1):
        b.add_box((cx + sx * (w * 0.5 - 0.05), h * 0.5 + 0.06, cz), (0.10, h - 0.16, d), "teak", grain="y", bevel=0.010)
    # Top cap + travertine counter insert
    b.add_box((cx, h, cz), (w + 0.12, 0.09, d + 0.08), "teak", grain="x", bevel=0.010)
    b.add_box((cx, h + 0.052, cz), (w - 0.06, 0.024, d - 0.06), "travertine", grain="x", bevel=0.005)
    # Back cabinet panel
    b.add_box((cx, h * 0.5 + 0.06, cz + d * 0.5 - 0.04), (w - 0.16, h - 0.20, 0.06), "walnut", grain="x")

    # Recessed dark ink & bronze equipment chassis with 3 bays of server blades + warm status strips
    b.add_box((cx, h * 0.5 + 0.06, cz + 0.04), (w - 0.22, h - 0.26, d - 0.18), "ink", grain="x")
    for bay in (-1, 0, 1):
        bx = cx + bay * 0.72
        # Vertical brass rack rails
        for sx in (-1, 1):
            b.add_box((bx + sx * 0.33, h * 0.5 + 0.06, cz - d * 0.5 + 0.05), (0.024, h - 0.30, 0.04), "brass", grain="y")
        # Horizontal slatted server blades (7 units per bay)
        for u in range(7):
            uy = 0.34 + u * 0.25
            b.add_box((bx, uy, cz - d * 0.5 + 0.07), (0.62, 0.18, 0.06), "dark_metal", grain="x", bevel=0.005)
            # Subtle warm status indicator slit
            mat_led = "lamp" if (u + bay) % 3 == 0 else "halo"
            b.add_box((bx - 0.22, uy + 0.04, cz - d * 0.5 + 0.036), (0.09, 0.014, 0.012), mat_led, grain="x")
            # Timber ventilation trim bar
            b.add_box((bx + 0.08, uy - 0.03, cz - d * 0.5 + 0.036), (0.34, 0.022, 0.014), "teak", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 10. SM_LiftTotem — Carved dark teak & basalt floor-directory totem
# ---------------------------------------------------------------------------
def build_lift_totem(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_LiftTotem", matlib)
    # Near arrival (2.35, 0, 5.25), facing North (-Z) / arrival gallery!
    cx, cz = 2.35, 5.25
    # Stepped volcanic basalt base
    b.add_box((cx, 0.08, cz), (0.76, 0.16, 0.48), "mossy_rock", grain="x", bevel=0.014)
    b.add_box((cx, 0.24, cz), (0.66, 0.18, 0.40), "mossy_rock", grain="x", bevel=0.012)
    b.add_box((cx, 0.35, cz), (0.62, 0.038, 0.36), "brass", grain="x", bevel=0.005)

    # Tall carved dark teak monolith (Y = 0.37..2.12)
    b.add_box((cx, 1.24, cz), (0.58, 1.75, 0.30), "teak", grain="y", bevel=0.016)
    # Decorative vertical fluted teak side ribs
    for sx in (-1, 1):
        for rz in (-0.07, 0.0, 0.07):
            b.add_box((cx + sx * 0.30, 1.24, cz + rz), (0.028, 1.62, 0.032), "walnut", grain="y", bevel=0.004)
    # Top carved brass & basalt finial cap
    b.add_box((cx, 2.135, cz), (0.62, 0.035, 0.34), "brass", grain="x", bevel=0.005)
    b.add_box((cx, 2.18, cz), (0.54, 0.06, 0.28), "mossy_rock", grain="x", bevel=0.010)

    # Recessed brass-trimmed mounting frame at Y = 1.53m for lift_panel.tscn
    b.add_box((cx, 1.53, cz - 0.148), (0.38, 0.62, 0.03), "brass", grain="x", bevel=0.004)
    b.add_box((cx, 1.53, cz - 0.158), (0.33, 0.56, 0.018), "ink", grain="x")
    # Subtle warm welcome light slot below panel
    b.add_box((cx, 1.12, cz - 0.152), (0.34, 0.022, 0.016), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 11. SM_WaterBasin — Carved dark volcanic basalt reflection basin & river pebbles
# ---------------------------------------------------------------------------
def build_water_basin(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_WaterBasin", matlib)
    # Tranquil water feature welcoming visitors on the west edge of South Arrival terrace (clear of screen at X=-3.75!)
    cx, cz = -2.85, 4.85
    w, d, h = 1.38, 0.98, 0.38
    rim = 0.12

    # Carved basalt plinth & 4 thick coping rim walls
    b.add_box((cx, 0.08, cz), (w - 0.08, 0.16, d - 0.08), "mossy_rock", grain="x", bevel=0.014)
    # Floor of basin
    b.add_box((cx, 0.19, cz), (w - 0.02, 0.08, d - 0.02), "mossy_rock", grain="x", bevel=0.008)
    # Coping walls
    for sz in (-1, 1):
        b.add_box((cx, 0.29, cz + sz * (d * 0.5 - rim * 0.5)), (w, 0.20, rim), "mossy_rock", grain="x", bevel=0.014)
    for sx in (-1, 1):
        b.add_box((cx + sx * (w * 0.5 - rim * 0.5), 0.29, cz), (rim, 0.20, d - 2 * rim + 0.02), "mossy_rock", grain="z", bevel=0.014)
    # Recessed brass trim collar around base
    b.add_box((cx, 0.155, cz), (w - 0.04, 0.022, d - 0.04), "brass", grain="x", bevel=0.003)

    # Dark tranquil reflective water plane at Y = 0.335
    b.add_box((cx, 0.325, cz), (w - 2 * rim + 0.02, 0.02, d - 2 * rim + 0.02), "water", grain="x")

    # Sculpted dark teak & brass bamboo-inspired fountain spout on the west end
    b.add_box((cx - w * 0.5 - 0.02, 0.32, cz), (0.14, 0.64, 0.14), "mossy_rock", grain="y", bevel=0.012)
    b.add_beam((cx - w * 0.5, 0.56, cz), (cx - w * 0.5 + 0.34, 0.48, cz), 0.042, 0.042, "brass", bevel=0.006)

    # 16 smooth rounded river pebbles resting inside & emerging slightly through the shallow water
    rng = random.Random(709)
    pebble_prof = [(0.025, 0.0), (0.060, 0.014), (0.068, 0.032), (0.054, 0.050), (0.024, 0.058)]
    for i in range(16):
        px = cx + rng.uniform(-0.48, 0.48)
        pz = cz + rng.uniform(-0.28, 0.28)
        sc = rng.uniform(0.75, 1.55)
        sx = sc * rng.uniform(0.85, 1.30)
        sz = sc * rng.uniform(0.75, 1.15)
        prof = [(r, y * sc) for r, y in pebble_prof]
        mat = "mossy_rock" if i % 3 != 0 else "travertine"
        b.add_lathe((px, 0.23, pz), prof, 10, mat, smooth=True, rot_y=rng.uniform(0, math.pi), scale_xz=(sx, sz))

    return b.finalize()


# ---------------------------------------------------------------------------
# 12. SM_Rugs — Rounded-edge woven natural jute rugs under lounge nooks
# ---------------------------------------------------------------------------
def build_rugs(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Rugs", matlib)
    rug_specs = [
        # Bamboo Study Reading Salon main rug
        (-15.50, -0.35, 4.70, 5.10),
        # East River Hall Lounge Nook rug
        (14.80, -1.80, 2.75, 4.55),
        # Cozy accent rug beside South-West Study desk area
        (-23.60, -1.00, 3.20, 2.20),
    ]
    for cx, cz, w, d in rug_specs:
        # Outer woven linen/walnut binding border (Y = 0..0.015)
        b.add_box((cx, 0.0075, cz), (w, 0.015, d), "walnut", grain="x", bevel=0.005)
        # Main woven natural jute pile body (Y = 0..0.019)
        b.add_box((cx, 0.010, cz), (w - 0.16, 0.018, d - 0.16), "jute_rug", grain="x", bevel=0.006)
    return b.finalize()


# ---------------------------------------------------------------------------
# 13. SM_PlanterPots — Sculptural ribbed terracotta/stone planter pots
# ---------------------------------------------------------------------------
def build_planter_pots(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_PlanterPots", matlib)
    # Placed at arrival vista edges (like target image!), lounge corners, veranda & study!
    pot_specs = [
        # (x, z, scale, mat)
        (-2.48, -5.35, 1.00, "ceramic"),   # Left of north river vista (clear of plinth at -2.85, -6.20)
        (2.48, -5.35, 0.95, "ceramic"),    # Right of north river vista (clear of plinth at 2.85, -6.20)
        (2.55, 1.85, 1.00, "ceramic"),     # East arrival gallery (clear of plinth at 2.85, 1.00)
        (-2.65, -1.55, 0.90, "mossy_rock"),  # West arrival gallery
        (13.95, -5.55, 1.10, "ceramic"),   # East River Hall north corner
        (15.95, 1.85, 0.95, "ceramic"),    # East River Hall lounge flank
        (-4.30, 4.75, 1.00, "ceramic"),    # Canopy Veranda south-east (clear of screen at X=-3.75)
        (-11.45, 4.75, 0.95, "mossy_rock"),  # Canopy Veranda south-west
        (-13.25, -5.35, 1.12, "ceramic"),  # Bamboo Study Salon north-east
        (-18.10, -4.75, 0.95, "ceramic"),  # Bamboo Study Salon north-west
        (-28.20, -5.45, 1.05, "ceramic"),  # Far West Study north corner
        (-28.20, 5.25, 0.95, "mossy_rock"),  # Far West Study south corner
    ]

    # Sculpted ribbed pot profile: rounded belly, crisp horizontal turned ribs, thick flared rim!
    base_prof = [
        (0.18, 0.00),
        (0.24, 0.09),
        (0.28, 0.19),
        (0.27, 0.23),
        (0.30, 0.31),
        (0.28, 0.36),
        (0.27, 0.45),
        (0.29, 0.51),
        (0.25, 0.53),
        (0.22, 0.48),
    ]
    for x, z, sc, mat in pot_specs:
        prof = [(r * sc, y * sc) for r, y in base_prof]
        b.add_lathe((x, 0.0, z), prof, 14, mat, smooth=True, cap_bottom=True, cap_top=False)
        # Dark soil disc recessed inside pot rim
        b.add_frustum((x, 0.45 * sc, z), 0.22 * sc, 0.22 * sc, 0.03 * sc, 10, "ink", smooth=False)

    return b.finalize()


# ---------------------------------------------------------------------------
# 14. SM_RoofSoffit — Tongue-and-groove timber soffit + overhanging gable/eave fascia
# ---------------------------------------------------------------------------
def _add_roof_skin(b: PartBuilder, y_offset: float, thickness: float, mat_main: str, mat_trim: str, is_shingle: bool) -> None:
    """Shared exact cross-gable + clerestory roof surface builder (zero clipping!)."""
    xv_c = x_valley(CLER_Z)      # 2.218
    xv_e = x_valley(ROOF_Z_EAVE)  # 6.429

    # 1) East & West Main Wing Slopes (North and South sides, meeting central gable along valley!)
    for sz in (-1, 1):
        z_c = sz * CLER_Z
        z_e = sz * ROOF_Z_EAVE
        yc = y_wing(CLER_Z) + y_offset
        ye = y_wing(ROOF_Z_EAVE) + y_offset
        # West Wing (X from ROOF_X0 to -valley)
        b.add_quad_slab(
            Vector((ROOF_X0, yc, z_c)),
            Vector((-xv_c, yc, z_c)),
            Vector((-xv_e, ye, z_e)),
            Vector((ROOF_X0, ye, z_e)),
            thickness,
            mat_main,
            grain_dir=Vector((1, 0, 0)),
        )
        # East Wing (X from +valley to ROOF_X1)
        b.add_quad_slab(
            Vector((xv_c, yc, z_c)),
            Vector((ROOF_X1, yc, z_c)),
            Vector((ROOF_X1, ye, z_e)),
            Vector((xv_e, ye, z_e)),
            thickness,
            mat_main,
            grain_dir=Vector((1, 0, 0)),
        )

    # 2) Central North-South Cathedral Gable Slopes (West and East halves, North and South wings)
    # Split cleanly at Z = 0, Z = +-CLER_Z, and Z = +-ROOF_Z_EAVE..+-NAVE_Z_EAVE
    for sx in (-1, 1):
        for sz in (-1, 1):
            # Inner section between Z=0 and Z=sz*CLER_Z (meets clerestory cap along x_cap_valley)
            # Outer section from Z=sz*CLER_Z to Z=sz*ROOF_Z_EAVE (meets wing along x_valley)
            # And short overhang from Z=sz*ROOF_Z_EAVE to Z=sz*NAVE_Z_EAVE (capped cleanly at |x|=xv_e)
            y0 = y_nave(0.0) + y_offset
            yc_v = y_nave(xv_c) + y_offset
            ye_v = y_nave(xv_e) + y_offset

            # Main central cathedral slope from ridge (x=0) down to valley (x=sx*xv_c..sx*xv_e)
            b.add_quad_slab(
                Vector((0.0, y0, sz * CLER_Z)),
                Vector((0.0, y0, sz * NAVE_Z_EAVE)),
                Vector((sx * xv_e, ye_v, sz * ROOF_Z_EAVE)),
                Vector((sx * xv_c, yc_v, sz * CLER_Z)),
                thickness,
                mat_main,
                grain_dir=Vector((0, 0, 1)),
            )
            # Small central crossing triangle/quad from Z=0 to Z=sz*CLER_Z
            b.add_quad_slab(
                Vector((0.0, y0, 0.0)),
                Vector((0.0, y0, sz * CLER_Z)),
                Vector((sx * xv_c, yc_v, sz * CLER_Z)),
                Vector((sx * x_cap_valley(CLER_Z), y_cap(CLER_Z) + y_offset, 0.0)),
                thickness,
                mat_main,
                grain_dir=Vector((0, 0, 1)),
            )

    if not is_shingle:
        # Deep overhanging teak eave fascia boards along North & South eaves
        ye_f = y_wing(ROOF_Z_EAVE) - 0.06
        for sz in (-1, 1):
            b.add_box(((ROOF_X0 - xv_e) * 0.5, ye_f, sz * ROOF_Z_EAVE), (abs(ROOF_X0 + xv_e), 0.22, 0.06), mat_trim, grain="x", bevel=0.008)
            b.add_box(((xv_e + ROOF_X1) * 0.5, ye_f, sz * ROOF_Z_EAVE), (ROOF_X1 - xv_e, 0.22, 0.06), mat_trim, grain="x", bevel=0.008)
            # Central nave gable fascia bargeboards framing the open cathedral gable!
            for sx in (-1, 1):
                b.add_beam(
                    Vector((0.0, y_nave(0.0) + 0.06, sz * NAVE_Z_EAVE)),
                    Vector((sx * xv_e, y_nave(xv_e) + 0.02, sz * ROOF_Z_EAVE)),
                    0.07,
                    0.24,
                    mat_trim,
                    bevel=0.010,
                )
        # West & East gable end bargeboards
        for x_end in (ROOF_X0, ROOF_X1):
            for sz in (-1, 1):
                b.add_beam(
                    Vector((x_end, y_wing(CLER_Z) + 0.04, sz * CLER_Z)),
                    Vector((x_end, y_wing(ROOF_Z_EAVE) + 0.02, sz * ROOF_Z_EAVE)),
                    0.07,
                    0.24,
                    mat_trim,
                    bevel=0.010,
                )
    else:
        # Sculpted dark timber ridge caps & hip/valley trim + stepped horizontal shake courses!
        # Central N-S ridge cap
        b.add_box((0.0, RIDGE_Y + y_offset + 0.07, 0.0), (0.24, 0.16, 2.0 * NAVE_Z_EAVE + 0.12), mat_trim, grain="z", bevel=0.016)
        # Stepped shake shadow courses along wings (reads crisply in exterior & top-down views!)
        for k in range(5):
            z_step = CLER_Z + 0.9 + k * 1.25
            if z_step >= ROOF_Z_EAVE - 0.3:
                break
            ys = y_wing(z_step) + y_offset + 0.025
            xv = x_valley(z_step)
            for sz in (-1, 1):
                b.add_box(((ROOF_X0 - xv) * 0.5, ys, sz * z_step), (abs(ROOF_X0 + xv), 0.032, 0.09), mat_main, grain="x")
                b.add_box(((xv + ROOF_X1) * 0.5, ys, sz * z_step), (ROOF_X1 - xv, 0.032, 0.09), mat_main, grain="x")
        # Crisp valley metal flashings along the 4 diagonal valleys
        for sx in (-1, 1):
            for sz in (-1, 1):
                b.add_beam(
                    Vector((sx * xv_c, y_wing(CLER_Z) + y_offset + 0.04, sz * CLER_Z)),
                    Vector((sx * xv_e, y_wing(ROOF_Z_EAVE) + y_offset + 0.04, sz * ROOF_Z_EAVE)),
                    0.12,
                    0.06,
                    "dark_metal",
                    bevel=0.006,
                )


def build_roof_soffit(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofSoffit", matlib)
    _add_roof_skin(b, y_offset=0.05, thickness=0.07, mat_main="walnut", mat_trim="teak", is_shingle=False)

    # Warm tongue-and-groove plank batten strips on the underside of the soffit
    for k in range(6):
        az = CLER_Z + 0.65 + k * 1.10
        if az > ROOF_Z_EAVE - 0.35:
            break
        yb = y_wing(az) - 0.01
        xv = x_valley(az)
        for sz in (-1, 1):
            b.add_box(((ROOF_X0 - xv) * 0.5, yb, sz * az), (abs(ROOF_X0 + xv) - 0.1, 0.035, 0.045), "rattan", grain="x")
            b.add_box(((xv + ROOF_X1) * 0.5, yb, sz * az), (ROOF_X1 - xv - 0.1, 0.035, 0.045), "rattan", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 15. SM_RoofShingles — Weathered dark timber shake outer roof skin
# ---------------------------------------------------------------------------
def build_roof_shingles(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofShingles", matlib)
    _add_roof_skin(b, y_offset=0.17, thickness=0.11, mat_main="shingle", mat_trim="teak", is_shingle=True)
    return b.finalize()


# ---------------------------------------------------------------------------
# 16. SM_RoofTrusses — Exposed trusses, king posts, rafters & warm LED channels
# ---------------------------------------------------------------------------
def build_roof_trusses(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofTrusses", matlib)
    xv_c = x_valley(CLER_Z)
    xv_e = x_valley(ROOF_Z_EAVE)

    # 1) Perimeter wall-plate beams along Z = +-6.2 (connecting all wing columns)
    y_plate = y_wing(abs(COL_Z_N)) - 0.08  # ~4.10m
    for sz in (-1, 1):
        z = sz * abs(COL_Z_N)
        b.add_box(((-29.3 - NAVE_X) * 0.5, y_plate, z), (26.45, 0.24, 0.24), "teak", grain="x", bevel=0.012)
        b.add_box(((NAVE_X + 17.1) * 0.5, y_plate, z), (14.25, 0.24, 0.24), "teak", grain="x", bevel=0.012)

    # 2) Central Nave Heavy Longitudinal Beams along X = +-2.85 (Z = -7.6..+7.6)
    y_nave_beam = y_nave(NAVE_X) - 0.12  # ~5.43m
    for sx in (-1, 1):
        b.add_box((sx * NAVE_X, y_nave_beam, 0.0), (0.28, 0.30, 15.4), "teak", grain="z", bevel=0.014)
        # Subtle recessed architectural warm LED line running along the underside of the nave beams!
        b.add_box((sx * NAVE_X, y_nave_beam - 0.155, 0.0), (0.065, 0.022, 13.8), "dark_metal", grain="z")
        b.add_box((sx * NAVE_X, y_nave_beam - 0.168, 0.0), (0.032, 0.014, 13.6), "lamp", grain="z")

    # 3) Central Nave Cathedral King-Post Gable Trusses (matching target image!)
    # Placed at Z = -6.2 (river portal), -2.4, +1.0, +6.2 (arrival portal)
    y_tie_nave = 4.92
    for zt in (-6.2, -2.4, 1.0, 6.2):
        # Heavy horizontal tie beam spanning across central gallery
        b.add_box((0.0, y_tie_nave, zt), (2.0 * NAVE_X + 0.10, 0.26, 0.24), "teak", grain="x", bevel=0.014)
        # Lower collar tie beam at north/south portals (frames waterfall vista like target image!)
        if abs(zt) > 5.0:
            b.add_box((0.0, 4.18, zt), (2.0 * NAVE_X - 0.30, 0.18, 0.18), "teak", grain="x", bevel=0.010)
        # Recessed warm architectural cove LED along underside of nave tie beam
        b.add_box((0.0, y_tie_nave - 0.138, zt), (5.20, 0.016, 0.032), "halo", grain="x")
        # Vertical king post from tie beam up to cathedral ridge
        kp_h = RIDGE_Y - 0.08 - y_tie_nave
        b.add_box((0.0, y_tie_nave + kp_h * 0.5, zt), (0.22, kp_h, 0.22), "teak", grain="y", bevel=0.012)
        # Principal rafters + 45 deg diagonal king-post struts!
        for sx in (-1, 1):
            b.add_beam(
                Vector((0.0, RIDGE_Y - 0.08, zt)),
                Vector((sx * (NAVE_X + 0.25), y_nave(NAVE_X + 0.25) - 0.08, zt)),
                0.20,
                0.24,
                "teak",
                bevel=0.012,
            )
            b.add_beam(
                Vector((0.0, y_tie_nave + 0.10, zt)),
                Vector((sx * 1.55, y_nave(1.55) - 0.12, zt)),
                0.15,
                0.17,
                "teak",
                bevel=0.010,
            )
    # Central Nave continuous ridge beam (Z = -8.0..+8.0)
    b.add_box((0.0, RIDGE_Y - 0.12, 0.0), (0.22, 0.28, 16.0), "teak", grain="z", bevel=0.012)

    # 4) Exposed Nave Secondary Rafters along Z outside the clerestory crossing (|z| >= CLER_Z)
    z_rafters = [-7.2, -5.25, -4.3, -3.35, -1.45, 2.0, 3.0, 4.0, 5.1, 7.2]
    for zr in z_rafters:
        az = abs(zr)
        xr_end = x_valley(az) - 0.14
        for sx in (-1, 1):
            b.add_beam(
                Vector((0.0, RIDGE_Y - 0.08, zr)),
                Vector((sx * xr_end, y_nave(xr_end) - 0.08, zr)),
                0.10,
                0.15,
                "teak",
                bevel=0.0,
            )

    # 5) Four Heavy Diagonal Valley Beams where wings meet central nave
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.add_beam(
                Vector((sx * xv_c, y_wing(CLER_Z) - 0.10, sz * CLER_Z)),
                Vector((sx * xv_e, y_wing(ROOF_Z_EAVE) - 0.10, sz * ROOF_Z_EAVE)),
                0.22,
                0.26,
                "teak",
                bevel=0.012,
            )

    # 6) Transverse A-Frame Wing Trusses at every wing column bay!
    for x in COL_XS:
        if abs(x) < 4.0:
            continue
        # Horizontal tie beam spanning North-South across wing at Y = 4.10m
        b.add_box((x, y_plate, 0.0), (0.24, 0.26, 12.6), "teak", grain="z", bevel=0.012)
        # Warm architectural ceiling LED line tucked cleanly along tie beam underside (Meridian craft!)
        b.add_box((x, y_plate - 0.136, 0.0), (0.052, 0.018, 11.4), "dark_metal", grain="z")
        b.add_box((x, y_plate - 0.148, 0.0), (0.026, 0.012, 11.2), "lamp", grain="z")
        # Upper collar tie at clerestory base (Y = 5.76m)
        b.add_box((x, 5.76, 0.0), (0.18, 0.20, 2.95), "teak", grain="z", bevel=0.0)
        # Queen posts at Z = +-1.40 supporting clerestory sill + angled struts
        for sz in (-1, 1):
            b.add_box((x, (y_plate + 5.78) * 0.5, sz * CLER_Z), (0.18, 5.78 - y_plate, 0.18), "teak", grain="y", bevel=0.0)
            # Principal sloped wing rafters
            b.add_beam(
                Vector((x, y_wing(CLER_Z) - 0.08, sz * CLER_Z)),
                Vector((x, y_wing(ROOF_Z_EAVE) - 0.08, sz * ROOF_Z_EAVE)),
                0.20,
                0.24,
                "teak",
                bevel=0.0,
            )
            # Diagonal strut from tie beam up to mid-rafter
            b.add_beam(
                Vector((x, y_plate + 0.10, sz * CLER_Z)),
                Vector((x, y_wing(3.9) - 0.12, sz * 3.9)),
                0.13,
                0.15,
                "teak",
                bevel=0.0,
            )

    # 7) Longitudinal wing purlins + exposed secondary rafters every ~1.25m along wings!
    for sz in (-1, 1):
        # Mid-slope purlin at |z| = 3.8
        yp = y_wing(3.8) - 0.16
        xv_p = x_valley(3.8)
        b.add_box(((ROOF_X0 - xv_p) * 0.5, yp, sz * 3.8), (abs(ROOF_X0 + xv_p), 0.18, 0.16), "teak", grain="x", bevel=0.0)
        b.add_box(((xv_p + ROOF_X1) * 0.5, yp, sz * 3.8), (ROOF_X1 - xv_p, 0.18, 0.16), "teak", grain="x", bevel=0.0)
        # Clerestory sill beam at |z| = 1.40
        ys = y_wing(CLER_Z) - 0.12
        b.add_box(((ROOF_X0 - xv_c) * 0.5, ys, sz * CLER_Z), (abs(ROOF_X0 + xv_c), 0.22, 0.20), "teak", grain="x", bevel=0.0)
        b.add_box(((xv_c + ROOF_X1) * 0.5, ys, sz * CLER_Z), (ROOF_X1 - xv_c, 0.22, 0.20), "teak", grain="x", bevel=0.0)

    # Secondary exposed rafters along West & East wings (clipped cleanly inside diagonal valleys!)
    wing_rafter_xs = [x for x in [round(-28.4 + i * 1.35, 2) for i in range(35)] if x <= 17.3]
    for rx in wing_rafter_xs:
        if any(abs(rx - cx) < 0.35 for cx in COL_XS):
            continue
        ax = abs(rx)
        if ax < xv_c + 0.15:
            continue
        # Wing soffit spans |z| from CLER_Z outward until meeting the diagonal valley (or ROOF_Z_EAVE)
        if ax < xv_e:
            z_end = min(ROOF_Z_EAVE, (NAVE_SLOPE * ax - (RIDGE_Y - WING_RIDGE_VIRTUAL)) / WING_SLOPE - 0.14)
        else:
            z_end = ROOF_Z_EAVE
        if z_end - CLER_Z < 0.45:
            continue
        for sz in (-1, 1):
            b.add_beam(
                Vector((rx, y_wing(CLER_Z) - 0.06, sz * CLER_Z)),
                Vector((rx, y_wing(z_end) - 0.06, sz * z_end)),
                0.085,
                0.145,
                "teak",
                bevel=0.0,
            )

    return b.finalize()


# ---------------------------------------------------------------------------
# 17. SM_Clerestory — Raised open-air louvered clerestory lantern ridge
# ---------------------------------------------------------------------------
def build_clerestory(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Clerestory", matlib)
    y_base = y_wing(CLER_Z)  # 5.908
    y_top = y_cap(CLER_Z)    # 6.646
    x_v_cler = x_valley(CLER_Z)  # 2.218
    x_v_cap_eave = x_cap_valley(CLER_CAP_Z)  # 1.254

    wings = [(-29.2, -x_v_cler), (x_v_cler, 17.0)]
    for x0, x1 in wings:
        w = x1 - x0
        xc = (x0 + x1) * 0.5
        for sz in (-1, 1):
            z = sz * CLER_Z
            # Sill & head header beams
            b.add_box((xc, y_base + 0.05, z), (w, 0.10, 0.14), "teak", grain="x", bevel=0.008)
            b.add_box((xc, y_top - 0.04, z), (w, 0.10, 0.14), "teak", grain="x", bevel=0.008)
            # Open vertical mullions every ~1.8m
            n_m = max(2, int(round(w / 1.85)))
            for i in range(n_m + 1):
                mx = x0 + i * (w / n_m)
                b.add_box((mx, (y_base + y_top) * 0.5, z), (0.09, y_top - y_base, 0.11), "teak", grain="y", bevel=0.0)
            # 3 angled open-air horizontal teak louver blades (tilted to shed rain & admit tropical sky light!)
            rot_l = Euler((sz * 0.48, 0.0, 0.0), "XYZ")
            for k in range(3):
                ly = y_base + 0.21 + k * 0.18
                b.add_box((xc, ly, z), (w - 0.12, 0.028, 0.16), "teak", grain="x", bevel=0.0, rot=rot_l)

            # Clerestory overhanging lantern roof cap (soffit + outer shingle skin!)
            # Meets central cathedral gable cleanly along x_cap_valley!
            xc0 = x0 - 0.55 if x0 < 0 else x_v_cap_eave
            xc1 = -x_v_cap_eave if x0 < 0 else x1 + 0.55
            xr0 = x0 - 0.55 if x0 < 0 else 0.0
            xr1 = 0.0 if x0 < 0 else x1 + 0.55
            # Warm walnut soffit underside
            b.add_quad_slab(
                Vector((xr0, RIDGE_Y + 0.02, 0.0)),
                Vector((xr1, RIDGE_Y + 0.02, 0.0)),
                Vector((xc1, y_cap(CLER_CAP_Z) + 0.02, sz * CLER_CAP_Z)),
                Vector((xc0, y_cap(CLER_CAP_Z) + 0.02, sz * CLER_CAP_Z)),
                0.06,
                "walnut",
                grain_dir=Vector((1, 0, 0)),
            )
            # Dark weathered shake outer cap
            b.add_quad_slab(
                Vector((xr0, RIDGE_Y + 0.14, 0.0)),
                Vector((xr1, RIDGE_Y + 0.14, 0.0)),
                Vector((xc1, y_cap(CLER_CAP_Z) + 0.14, sz * CLER_CAP_Z)),
                Vector((xc0, y_cap(CLER_CAP_Z) + 0.14, sz * CLER_CAP_Z)),
                0.09,
                "shingle",
                grain_dir=Vector((1, 0, 0)),
            )

        # Clerestory ridge beam & outer cap ridge trim
        rx0 = x0 - 0.55 if x0 < 0 else 0.0
        rx1 = 0.0 if x0 < 0 else x1 + 0.55
        b.add_box(((rx0 + rx1) * 0.5, RIDGE_Y + 0.19, 0.0), (rx1 - rx0, 0.14, 0.22), "teak", grain="x", bevel=0.012)
        b.add_box(((rx0 + rx1) * 0.5, RIDGE_Y - 0.10, 0.0), (rx1 - rx0, 0.18, 0.16), "teak", grain="x", bevel=0.010)

    # Open gable louvers at the West (-29.2) and East (+17.0) clerestory ends
    for x_end in (-29.2, 17.0):
        b.add_box((x_end, (y_base + y_top) * 0.5, 0.0), (0.10, y_top - y_base, 2.0 * CLER_Z), "teak", grain="z", bevel=0.008)

    return b.finalize()


# ---------------------------------------------------------------------------
# 18. SM_Lanterns — Woven rattan drum pendant cages + silk diffusers + cords
# ---------------------------------------------------------------------------
def _add_rattan_lantern(
    b: PartBuilder,
    x: float,
    z: float,
    y_bot: float,
    radius: float,
    height: float,
    n_seg: int = 8,
) -> None:
    y_top = y_bot + height
    y_ceil = roof_soffit_y(x, z) - 0.03

    # Slender dark bronze suspension cord + brass ceiling canopy rose
    cord_h = max(0.25, y_ceil - (y_top + 0.04))
    b.add_frustum((x, y_top + 0.04, z), 0.010, 0.010, cord_h, 6, "dark_metal", smooth=True)
    b.add_frustum((x, y_ceil - 0.04, z), 0.065, 0.075, 0.045, 8, "brass", smooth=True)

    # Brushed brass top collar cap
    b.add_frustum((x, y_top - 0.01, z), radius * 0.42, radius * 0.28, 0.055, 10, "brass", smooth=True)

    # Barrel-curved woven rattan drum cage:
    # 4 horizontal woven rattan hoops at barrel profile radii
    hoop_levels = [
        (0.03, 0.84),
        (0.34, 1.00),
        (0.66, 1.00),
        (0.95, 0.82),
    ]
    for frac, r_mul in hoop_levels:
        hy = y_bot + frac * height
        rh = radius * r_mul
        for i in range(n_seg):
            a0 = 2.0 * math.pi * i / n_seg
            a1 = 2.0 * math.pi * (i + 1) / n_seg
            p0 = Vector((x + math.cos(a0) * rh, hy, z + math.sin(a0) * rh))
            p1 = Vector((x + math.cos(a1) * rh, hy, z + math.sin(a1) * rh))
            b.add_beam(p0, p1, 0.017, 0.022, "rattan", bevel=0.0)

    # Barrel-curved vertical rattan ribs (2-segment bowed staves per rib!)
    for i in range(n_seg):
        ang = 2.0 * math.pi * i / n_seg
        ca, sa = math.cos(ang), math.sin(ang)
        pts = [
            Vector((x + ca * radius * 0.84, y_bot + 0.01, z + sa * radius * 0.84)),
            Vector((x + ca * radius * 1.02, y_bot + height * 0.50, z + sa * radius * 1.02)),
            Vector((x + ca * radius * 0.82, y_top - 0.01, z + sa * radius * 0.82)),
        ]
        for k in range(2):
            b.add_beam(pts[k], pts[k + 1], 0.016, 0.016, "rattan", bevel=0.0)
        if i % 2 == 0:
            b.add_beam(pts[-1], Vector((x + ca * radius * 0.30, y_top + 0.01, z + sa * radius * 0.30)), 0.012, 0.012, "rattan", bevel=0.0)

    # Glowing warm translucent silk/linen inner diffuser cylinder + warm bulb core!
    diff_prof = [
        (radius * 0.44, y_bot + height * 0.14),
        (radius * 0.50, y_bot + height * 0.50),
        (radius * 0.42, y_bot + height * 0.86),
    ]
    b.add_lathe((x, 0.0, z), diff_prof, 10, "silk", smooth=True, cap_bottom=True, cap_top=True)
    # Warm glowing bulb core visible from underneath
    b.add_frustum((x, y_bot + height * 0.36, z), 0.042, 0.036, 0.095, 8, "lamp", smooth=True)


def build_lanterns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Lanterns", matlib)
    for x, z in DESK_SLOTS:
        _add_rattan_lantern(b, x, z, y_bot=2.82, radius=0.22, height=0.38, n_seg=8)
    for x, z in ARRIVAL_LANTERNS:
        _add_rattan_lantern(b, x, z, y_bot=2.66, radius=0.27, height=0.44, n_seg=10)
    return b.finalize()


# ---------------------------------------------------------------------------
# 19. SM_Salon — Sculpted mid-century teak-and-linen armchairs, settee, tables
# ---------------------------------------------------------------------------
def _add_teak_armchair(
    b: PartBuilder,
    x: float,
    z: float,
    yaw: float,
    cushion_mat: str,
    pillow_mat: str | None = None,
    seats: int = 1,
) -> None:
    """Mid-century tropical teak-and-linen armchair or 2-seat settee (like target image!)."""
    rot = Euler((0.0, yaw, 0.0), "XYZ").to_matrix()
    base = Vector((x, 0.0, z))

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    # Local coords: +X width, +Y up, +Z front (facing direction)
    seat_w = 0.64 * seats
    half_w = seat_w * 0.5
    arm_x = half_w + 0.045

    # Sculpted splayed mid-century teak side frames (left & right)
    for sx in (-1, 1):
        ax = sx * arm_x
        # Splayed front leg with brushed brass ferrule
        b.add_beam(lp(ax, 0.0, 0.34), lp(ax, 0.56, 0.28), 0.046, 0.052, "teak", bevel=0.007)
        b.add_frustum(lp(ax, 0.0, 0.34), 0.026, 0.028, 0.055, 8, "brass", smooth=True)
        # Swept angled rear leg (signature Danish/Bali mid-century silhouette!)
        b.add_beam(lp(ax, 0.0, -0.36), lp(ax, 0.56, -0.24), 0.048, 0.054, "teak", bevel=0.007)
        b.add_frustum(lp(ax, 0.0, -0.36), 0.026, 0.028, 0.055, 8, "brass", smooth=True)
        # Tapered sculpted teak armrest sweeping gracefully front to back
        b.add_beam(lp(ax, 0.57, 0.31), lp(ax, 0.53, -0.27), 0.068, 0.036, "teak", bevel=0.008)
        # Side seat rail connecting front & rear legs
        b.add_beam(lp(ax, 0.28, 0.31), lp(ax, 0.24, -0.29), 0.042, 0.055, "teak", bevel=0.006)

    # Front & rear timber stretchers + slatted under-seat deck
    b.add_beam(lp(-arm_x, 0.28, 0.30), lp(arm_x, 0.28, 0.30), 0.042, 0.058, "teak", bevel=0.0)
    b.add_beam(lp(-arm_x, 0.24, -0.32), lp(arm_x, 0.24, -0.32), 0.042, 0.058, "teak", bevel=0.0)
    # Angled backrest teak support slats (set cleanly behind cushion!)
    b.add_beam(lp(-arm_x, 0.72, -0.40), lp(arm_x, 0.72, -0.40), 0.044, 0.052, "teak", bevel=0.0)
    for k in range(seats + 2):
        tx = -half_w + k * (seat_w / (seats + 1))
        b.add_beam(lp(tx, 0.24, -0.32), lp(tx, 0.72, -0.40), 0.036, 0.032, "teak", bevel=0.0)

    # Plush beveled seat & angled backrest cushions (separate per seat on settee!)
    tilt_seat = rot @ Euler((0.06, 0.0, 0.0), "XYZ").to_matrix()
    tilt_back = rot @ Euler((-1.32, 0.0, 0.0), "XYZ").to_matrix()
    for i in range(seats):
        ox = (i - (seats - 1) * 0.5) * 0.64
        b.add_plush_cushion(lp(ox, 0.365, 0.03), (0.61, 0.145, 0.62), cushion_mat, rot=tilt_seat, bevel_frac=0.25, segments=2)
        b.add_plush_cushion(lp(ox, 0.60, -0.215), (0.60, 0.130, 0.44), cushion_mat, rot=tilt_back, bevel_frac=0.26, segments=2)

    # Optional cozy angled throw pillow
    if pillow_mat is not None:
        pil_rot = rot @ Euler((-1.15, 0.24, 0.12), "XYZ").to_matrix()
        px = -half_w + 0.22 if seats > 1 else 0.12
        b.add_plush_cushion(lp(px, 0.56, -0.09), (0.34, 0.11, 0.32), pillow_mat, rot=pil_rot, bevel_frac=0.34, segments=2)
        if seats > 1:
            pil_rot2 = rot @ Euler((-1.18, -0.22, -0.10), "XYZ").to_matrix()
            b.add_plush_cushion(lp(half_w - 0.22, 0.56, -0.09), (0.34, 0.11, 0.32), "cream", rot=pil_rot2, bevel_frac=0.34, segments=2)


def _add_round_teak_table(
    b: PartBuilder,
    x: float,
    z: float,
    radius: float,
    height: float,
    fluted: bool = True,
) -> None:
    # Low round fluted/slatted teak drum coffee table (like target image!)
    # Beveled walnut/teak tabletop disc
    top_prof = [
        (radius * 0.94, height - 0.042),
        (radius, height - 0.020),
        (radius, height - 0.006),
        (radius * 0.97, height),
    ]
    b.add_lathe((x, 0.0, z), top_prof, 20, "walnut", smooth=True, cap_bottom=True, cap_top=True)
    # Recessed brass reveal under tabletop
    b.add_frustum((x, height - 0.062, z), radius * 0.66, radius * 0.66, 0.022, 16, "brass", smooth=True)
    # Central drum pedestal or slatted teak staves
    if fluted:
        b.add_frustum((x, 0.02, z), radius * 0.56, radius * 0.56, height - 0.08, 16, "teak", smooth=True)
        for i in range(12):
            ang = 2.0 * math.pi * i / 12
            sx = x + math.cos(ang) * radius * 0.58
            sz = z + math.sin(ang) * radius * 0.58
            b.add_box((sx, (height - 0.06) * 0.5, sz), (0.036, height - 0.08, 0.036), "teak", grain="y", bevel=0.005, rot=Euler((0, -ang, 0), "XYZ"))
    else:
        # Three tapered splayed legs for light side tables
        for i in range(3):
            ang = 2.0 * math.pi * i / 3.0 + 0.4
            p0 = Vector((x + math.cos(ang) * radius * 0.72, 0.0, z + math.sin(ang) * radius * 0.72))
            p1 = Vector((x + math.cos(ang) * radius * 0.35, height - 0.04, z + math.sin(ang) * radius * 0.35))
            b.add_beam(p0, p1, 0.036, 0.036, "teak", bevel=0.005)
            b.add_frustum(p0, 0.020, 0.022, 0.045, 8, "brass", smooth=True)


def build_salon(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Salon", matlib)

    # --- Bamboo Study Reading Salon (X in [-17.8, -13.2], Z in [-2.6, 2.4]) ---
    # 2-seat teak & sage settee facing North toward the river & coffee table
    _add_teak_armchair(b, -15.50, 1.55, math.pi, "sage", "rust", seats=2)
    # Armchair 1 (warm cream linen) facing East
    _add_teak_armchair(b, -17.15, -0.35, math.pi * 0.5, "linen", "rust", seats=1)
    # Armchair 2 (warm terracotta/rust) facing West
    _add_teak_armchair(b, -13.85, -0.35, -math.pi * 0.5, "rust", "cream", seats=1)
    # Armchair 3 (warm cream linen) angled SE enjoying both lounge & river
    _add_teak_armchair(b, -15.50, -2.05, 0.18, "linen", "sage", seats=1)
    # Low round fluted teak coffee table + two light side tables
    _add_round_teak_table(b, -15.50, -0.35, radius=0.58, height=0.39, fluted=True)
    _add_round_teak_table(b, -17.05, 1.15, radius=0.28, height=0.50, fluted=False)
    _add_round_teak_table(b, -13.95, -1.65, radius=0.28, height=0.50, fluted=False)

    # --- East River Hall Cozy Lounge Nook (X in [13.5, 16.2], Z in [-4.0, 0.6]) ---
    _add_teak_armchair(b, 15.20, -3.15, -1.05, "linen", "rust", seats=1)
    _add_teak_armchair(b, 15.20, -0.55, -2.10, "sage", "cream", seats=1)
    _add_round_teak_table(b, 14.05, -1.85, radius=0.48, height=0.38, fluted=True)
    _add_round_teak_table(b, 15.55, -1.85, radius=0.26, height=0.49, fluted=False)

    return b.finalize()


# ---------------------------------------------------------------------------
# 20. SM_Books — Varied beveled hardcover books & sculptural matte ceramic vases
# ---------------------------------------------------------------------------
def _add_ceramic_vessel(b: PartBuilder, pos: Vector, variant: int, mat: str) -> None:
    if variant == 0:
        # Amphora vase
        prof = [(0.048, 0.0), (0.088, 0.09), (0.095, 0.17), (0.062, 0.25), (0.040, 0.30), (0.052, 0.33)]
    elif variant == 1:
        # Wide shallow sculptural bowl
        prof = [(0.055, 0.0), (0.115, 0.04), (0.128, 0.095), (0.112, 0.115)]
    else:
        # Tall ribbed bottle vessel
        prof = [(0.046, 0.0), (0.072, 0.08), (0.076, 0.21), (0.036, 0.29), (0.042, 0.35)]
    b.add_lathe(pos, prof, 12, mat, smooth=True, cap_bottom=True, cap_top=True)


def build_books(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Books", matlib)
    rng = random.Random(4129)
    spine_mats = ["ink", "wine", "sage", "rust", "cream", "linen"]
    vase_mats = ["ceramic", "cream", "ink", "sage"]

    for idx_case, (cx, cz, yaw, width, depth, n_bays, double_sided) in enumerate(BOOKCASE_SPECS):
        rot = Euler((0.0, yaw, 0.0), "XYZ").to_matrix()
        base = Vector((cx, 0.0, cz))
        bay_w = (width - 0.12) / n_bays
        sides = (1, -1) if double_sided else (1,)
        shelf_depth = depth * 0.44 if double_sided else depth * 0.80

        def lp(lx: float, ly: float, lz: float) -> Vector:
            return base + rot @ Vector((lx, ly, lz))

        for side in sides:
            front_z = side * (depth * 0.5 - 0.04)
            mid_z = side * (depth * 0.24) if double_sided else 0.02
            for row, sy in enumerate(SHELF_YS):
                for col in range(n_bays):
                    bay_cx = -width * 0.5 + 0.06 + (col + 0.5) * bay_w
                    # Decide bay dressing: pottery feature, horizontal folio stack, or upright book row
                    code = (row * 5 + col * 3 + idx_case + (2 if side < 0 else 0)) % 7
                    if code == 1:
                        # Sculptural ceramic vase + small horizontal book accent
                        v_mat = vase_mats[(row + col) % len(vase_mats)]
                        _add_ceramic_vessel(b, lp(bay_cx + 0.06, sy + 0.002, mid_z), (row + col) % 3, v_mat)
                        if bay_w > 0.72:
                            b.add_box(lp(bay_cx - 0.20, sy + 0.024, mid_z), (0.24, 0.044, 0.19), rng.choice(spine_mats), grain="x", bevel=0.0, rot=rot)
                    elif code == 4:
                        # Horizontal stack of 3-4 art folios
                        y_cur = sy + 0.002
                        n_st = rng.randint(3, 4)
                        for k in range(n_st):
                            bh = rng.uniform(0.032, 0.046)
                            bw = 0.28 - k * 0.022 + rng.uniform(-0.01, 0.01)
                            bd = bw * 0.78
                            dyaw = rng.uniform(-0.14, 0.14)
                            r_b = rot @ Euler((0.0, dyaw, 0.0), "XYZ").to_matrix()
                            b.add_box(lp(bay_cx + rng.uniform(-0.06, 0.06), y_cur + bh * 0.5, mid_z), (bw, bh, bd), rng.choice(spine_mats), grain="x", bevel=0.0, rot=r_b)
                            y_cur += bh + 0.001
                        if bay_w > 0.75 and (row + col) % 2 == 0:
                            _add_ceramic_vessel(b, lp(bay_cx + 0.22, sy + 0.002, mid_z), 1, "cream")
                    else:
                        # Row of varied upright hardcover books + occasional leaning end book!
                        x_left = bay_cx - bay_w * 0.43
                        x_limit = bay_cx + bay_w * (0.20 if code == 0 else 0.38)
                        x_cur = x_left
                        last_h = 0.28
                        while x_cur < x_limit:
                            bw = rng.uniform(0.052, 0.090)
                            if x_cur + bw > x_limit + 0.02:
                                break
                            bh = rng.uniform(0.22, 0.35)
                            bd = min(shelf_depth - 0.04, bh * 0.68)
                            bz = front_z - side * (bd * 0.5 + rng.uniform(0.01, 0.055))
                            b.add_box(lp(x_cur + bw * 0.5, sy + bh * 0.5 + 0.001, bz), (bw - 0.002, bh, bd), rng.choice(spine_mats), grain="y", bevel=0.0, rot=rot)
                            last_h = bh
                            x_cur += bw + 0.002
                        # Leaning book resting against the row!
                        if code == 0 and x_cur + 0.12 < bay_cx + bay_w * 0.44:
                            tilt = rng.uniform(0.20, 0.32)
                            lh = last_h * 0.90
                            bd = min(shelf_depth - 0.05, lh * 0.68)
                            r_lean = rot @ Euler((0.0, 0.0, -tilt), "XYZ").to_matrix()
                            lx = x_cur + lh * 0.5 * math.sin(tilt) + 0.022
                            ly = sy + lh * 0.5 * math.cos(tilt) + 0.005
                            bz = front_z - side * (bd * 0.5 + 0.03)
                            b.add_box(lp(lx, ly, bz), (0.042, lh, bd), rng.choice(spine_mats), grain="y", bevel=0.0, rot=r_lean)

    # Coffee-table curated art books & ceramic vessels in Salon & East Lounge!
    # Main Salon coffee table at (-15.50, 0.39, -0.35)
    _add_ceramic_vessel(b, Vector((-15.32, 0.391, -0.45)), 0, "ceramic")
    b.add_box((-15.66, 0.412, -0.24), (0.30, 0.038, 0.23), "ink", grain="x", bevel=0.004, rot=Euler((0, 0.28, 0), "XYZ"))
    b.add_box((-15.64, 0.446, -0.25), (0.25, 0.030, 0.19), "cream", grain="x", bevel=0.004, rot=Euler((0, 0.14, 0), "XYZ"))

    # East Lounge coffee table at (14.05, 0.38, -1.85)
    _add_ceramic_vessel(b, Vector((14.18, 0.381, -1.75)), 1, "sage")
    b.add_box((13.92, 0.400, -1.96), (0.28, 0.036, 0.21), "wine", grain="x", bevel=0.004, rot=Euler((0, -0.34, 0), "XYZ"))
    b.add_box((13.94, 0.432, -1.95), (0.23, 0.028, 0.17), "linen", grain="x", bevel=0.004, rot=Euler((0, -0.18, 0), "XYZ"))

    return b.finalize()


# ---------------------------------------------------------------------------
# 21. SM_Bollards — Carved basalt & teak riverfront pathway bollards
# ---------------------------------------------------------------------------
def build_bollards(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Bollards", matlib)
    bollard_spots = [
        # Arrival south portal flanks
        (-2.38, 7.18),
        (2.38, 7.18),
        # North riverfront viewing terrace corners
        (-2.38, -7.20),
        (2.38, -7.20),
        # Riverfront flank edge markers
        (-9.8, -6.32),
        (-16.5, -6.32),
        (-24.8, -6.32),
        (8.6, -6.32),
        (14.8, -6.32),
        # South promenade marker
        (-9.8, 6.32),
    ]
    for x, z in bollard_spots:
        # Carved dark volcanic basalt base body (Y = 0..0.38)
        b.add_box((x, 0.19, z), (0.19, 0.38, 0.19), "mossy_rock", grain="y", bevel=0.012)
        # Recessed glowing warm louver light slot (Y = 0.38..0.52)
        b.add_box((x, 0.45, z), (0.125, 0.14, 0.125), "lamp", grain="y")
        # 4 corner dark bronze louver posts & horizontal louver blades around the warm glow
        for sx in (-1, 1):
            for sz in (-1, 1):
                b.add_box((x + sx * 0.075, 0.45, z + sz * 0.075), (0.026, 0.15, 0.026), "dark_metal", grain="y")
        b.add_box((x, 0.45, z), (0.18, 0.018, 0.18), "teak", grain="x", bevel=0.0)
        # Carved dark teak + brushed brass overhang cap (Y = 0.52..0.62)
        b.add_box((x, 0.535, z), (0.20, 0.024, 0.20), "brass", grain="x", bevel=0.0)
        b.add_box((x, 0.585, z), (0.22, 0.075, 0.22), "teak", grain="x", bevel=0.008)

    return b.finalize()


# ---------------------------------------------------------------------------
# Main Build Entrypoint
# ---------------------------------------------------------------------------
def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene["asset_class"] = "architecture"

    matlib = MatLib()
    print("Building Selva Pavilion meshes...")

    builders = [
        build_deck,
        build_runner,
        build_pilings,
        build_columns,
        build_balustrade,
        build_screens,
        build_library,
        build_board_frame,
        build_rack_console,
        build_lift_totem,
        build_water_basin,
        build_rugs,
        build_planter_pots,
        build_roof_soffit,
        build_roof_shingles,
        build_roof_trusses,
        build_clerestory,
        build_lanterns,
        build_salon,
        build_books,
        build_bollards,
    ]
    objs = [fn(matlib) for fn in builders]

    total_tris = sum(len(o.data.loop_triangles) for o in objs)
    used_mats = {m.name for o in objs for m in o.data.materials if m}
    print(f"Total objects: {len(objs)}, Total tris: {total_tris}, Materials: {len(used_mats)}")
    if total_tris > 85000:
        raise RuntimeError(f"Triangle budget exceeded: {total_tris} > 85000")
    if len(used_mats) > 22:
        raise RuntimeError(f"Material budget exceeded: {len(used_mats)} > 22")

    # Purge any unused materials
    for mat in list(bpy.data.materials):
        if mat.users == 0:
            bpy.data.materials.remove(mat)

    OUT_BLEND.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT_BLEND), compress=True)
    print(f"Saved {OUT_BLEND}")


if __name__ == "__main__":
    main()
