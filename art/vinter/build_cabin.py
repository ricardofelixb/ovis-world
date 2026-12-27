"""Build art/vinter/cabin.blend for Vinter (Blender 5.3.0).

Run via:
  blender --background --threads 1 --factory-startup --python-exit-code 1 \
      --python art/vinter/build_cabin.py

All geometry is authored in Godot world coordinates (X=East, Y=Up, Z=South,
North=-Z facing the frozen alpine lake & mountain peaks) and rotated +90 deg
around X into Blender Z-up so export_glb.py (export_yup=True) restores exact
Godot axes.

Wave 2 Integration Anchors (exact Godot world coordinates):
  POT_PLANTINGS = [
      # (x, z, pot_scale) — 12 ribbed matte-charcoal stoneware indoor planters
      (-2.45, -5.35, 1.00),
      ( 2.45, -5.35, 0.95),
      ( 2.45,  1.85, 0.95),
      (-2.45,  1.85, 0.95),
      (13.85, -5.45, 1.05),
      (15.95,  1.85, 0.95),
      (-4.35,  4.75, 1.00),
      (-11.45, 4.75, 0.95),
      (-13.25,-5.35, 1.10),
      (-18.05,-4.75, 0.95),
      (-28.15,-5.45, 1.05),
      (-28.15, 5.25, 0.95),
  ]
  HEARTH_CENTER = (-15.50, 0.0, 5.95)          # Facing North (-Z), firebox flame center (-15.50, 0.72, 5.72)
  WOOD_STOVE_CENTER = (16.05, 0.0, -4.15)      # Facing SW (yaw=-0.72 rad), ember/flame center (16.05, 0.56, -4.15)
  BOARD_ANCHOR = (0.0, 0.0, -3.50)             # Facing South (+Z)
  RACK_ANCHOR = (5.60, 0.0, 5.85)              # Facing North (-Z)
  LIFT_TOTEM_ANCHOR = (2.35, 0.0, 5.25)        # Facing North (-Z), panel mount Y=1.53, Z=5.075
  SETTINGS_TOTEM_ANCHOR = (-1.75, 0.0, 6.20)   # Facing North (-Z), mount Y=1.38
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
OUT_BLEND = REPO_ROOT / "art" / "vinter" / "cabin.blend"

# Right-handed rotation mapping Godot (x, y, z) -> Blender (x, -z, y).
G2B = Matrix.Rotation(math.pi / 2.0, 4, "X")

# ---------------------------------------------------------------------------
# Architectural Layout Constants (Godot metres)
# ---------------------------------------------------------------------------
FLOOR_X0, FLOOR_X1 = -29.5, 17.2
FLOOR_Z0, FLOOR_Z1 = -6.8, 6.8

# Primary structural column X bays (identical to Selva/Meridian, clear of all 12 desks).
COL_XS = [-29.0, -23.6, -18.6, -12.2, -7.5, -2.85, 2.85, 7.5, 12.2, 16.8]
COL_Z_N = -6.2
COL_Z_S = 6.2
NAVE_X = 2.85

# Exact 12 desk station centers (X, Z)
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

# Hero anchors
HEARTH_X, HEARTH_Z = -15.50, 5.95
STOVE_X, STOVE_Z, STOVE_YAW = 16.05, -4.15, -0.72

# 12 matte charcoal stoneware indoor planters (X, Z, scale)
POT_SPECS = [
    (-2.45, -5.35, 1.00),
    (2.45, -5.35, 0.95),
    (2.45, 1.85, 0.95),
    (-2.45, 1.85, 0.95),
    (13.85, -5.45, 1.05),
    (15.95, 1.85, 0.95),
    (-4.35, 4.75, 1.00),
    (-11.45, 4.75, 0.95),
    (-13.25, -5.35, 1.10),
    (-18.05, -4.75, 0.95),
    (-28.15, -5.45, 1.05),
    (-28.15, 5.25, 0.95),
]

# Pure Steep Nordic Cross-Gable Roof Analytic Surface:
#   East/West main wing slopes: Y_wing(z) = RIDGE_Y - WING_SLOPE * |z|
#     |z| = 0.00 -> 7.150m, |z| = 6.20 -> 4.422m, |z| = 7.95 -> 3.652m
#   Central N-S cathedral gable: Y_nave(x) = RIDGE_Y - NAVE_SLOPE * |x|
#     |x| = 0.00 -> 7.150m, |x| = 2.85 -> 5.554m
#   Exact clean valley intersection: |x| = (WING_SLOPE / NAVE_SLOPE) * |z|
ROOF_X0, ROOF_X1 = -29.85, 17.75
ROOF_Z_EAVE = 7.95
NAVE_Z_EAVE = 8.05
RIDGE_Y = 7.150
WING_SLOPE = 0.44
NAVE_SLOPE = 0.56
Y_WALL_PLATE = 4.240  # Bottom at 4.11m, well clear of 3.74m bookcases & 3.95m spec


def y_wing(abs_z: float) -> float:
    return RIDGE_Y - WING_SLOPE * abs_z


def y_nave(abs_x: float) -> float:
    return RIDGE_Y - NAVE_SLOPE * abs_x


def x_valley(abs_z: float) -> float:
    return (WING_SLOPE / NAVE_SLOPE) * abs_z


def z_valley(abs_x: float) -> float:
    return (NAVE_SLOPE / WING_SLOPE) * abs_x


def roof_soffit_y(x: float, z: float) -> float:
    az = abs(z)
    ax = abs(x)
    if ax <= x_valley(az):
        return y_nave(ax)
    return y_wing(az)


# ---------------------------------------------------------------------------
# Material Definitions (21 materials <= 22 budget, textures=[])
# ---------------------------------------------------------------------------
MATERIAL_SPECS = {
    "nordic_cedar": ((0.72, 0.68, 0.61, 1.0), 0.58, 0.0),
    "timber_beam": ((0.56, 0.47, 0.37, 1.0), 0.60, 0.0),
    "alpine_stone": ((0.44, 0.44, 0.43, 1.0), 0.82, 0.0),
    "slate_tile": ((0.22, 0.25, 0.29, 1.0), 0.48, 0.04),
    "fresh_snow": ((0.94, 0.96, 1.00, 1.0), 0.60, 0.0),
    "charred_wood": ((0.14, 0.135, 0.13, 1.0), 0.70, 0.0),
    "wool_rug": ((0.76, 0.72, 0.65, 1.0), 0.88, 0.0),
    "walnut": ((0.27, 0.16, 0.09, 1.0), 0.46, 0.0),
    "brass": ((0.82, 0.63, 0.34, 1.0), 0.34, 0.88),
    "black_iron": ((0.065, 0.068, 0.075, 1.0), 0.44, 0.82),
    "glass": ((0.76, 0.86, 0.94, 1.0), 0.06, 0.08),
    "birch_bark": ((0.78, 0.74, 0.68, 1.0), 0.84, 0.0),
    "split_wood": ((0.62, 0.50, 0.36, 1.0), 0.80, 0.0),
    "ember": ((0.95, 0.26, 0.04, 1.0), 0.38, 0.0),
    "opal_glass": ((1.00, 0.90, 0.74, 1.0), 0.36, 0.0),
    "lamp": ((1.00, 0.85, 0.56, 1.0), 0.25, 0.0),
    "halo": ((0.96, 0.74, 0.42, 1.0), 0.35, 0.0),
    "ink": ((0.06, 0.068, 0.078, 1.0), 0.58, 0.05),
    "stoneware": ((0.16, 0.17, 0.185, 1.0), 0.74, 0.0),
    "plaster": ((0.88, 0.86, 0.82, 1.0), 0.86, 0.0),
    "hearth_ash": ((0.08, 0.075, 0.072, 1.0), 0.92, 0.0),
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
                if name in ("lamp", "halo", "opal_glass", "ember"):
                    bsdf.inputs["Emission Color"].default_value = rgba
                    strength = {
                        "ember": 4.8,
                        "lamp": 3.6,
                        "opal_glass": 2.4,
                        "halo": 2.0,
                    }[name]
                    bsdf.inputs["Emission Strength"].default_value = strength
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
        grain_w = (basis @ grain_local).normalized()
        for f in faces:
            n = f.normal
            if n.length < 1e-6:
                continue
            u_dir = grain_w - n * grain_w.dot(n)
            if u_dir.length < 0.2:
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
        uv_origin: Vector | None = None,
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
        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        self.bm.normal_update()
        mi = self.mid(mat)
        for f in faces:
            f.material_index = mi
            f.smooth = smooth
        self._apply_box_uv(faces, uv_origin if uv_origin is not None else c, basis, grain_local, uv_scale)
        return faces

    def add_beam(
        self,
        p0: tuple[float, float, float] | Vector,
        p1: tuple[float, float, float] | Vector,
        width: float,
        height: float,
        mat: str,
        bevel: float = 0.010,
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
        side = axis.cross(up).normalized()
        up = side.cross(axis).normalized()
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
                u_dir = e2 - fn * e2.dot(fn)
                if u_dir.length < 0.2:
                    u_dir = Vector((1, 0, 0)) - fn * fn.x
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                q = loop.vert.co - uv_origin
                loop[self.uv_layer].uv = (q.dot(u_dir), q.dot(v_dir))
        return faces

    def add_tri_slab(
        self,
        p0: Vector,
        p1: Vector,
        p2: Vector,
        thickness: float,
        mat: str,
        grain_dir: Vector | None = None,
        uv_origin: Vector = Vector((0, 0, 0)),
    ) -> list[bmesh.types.BMFace]:
        """Closed 3D triangular slab extruded along face normal (for gable glazing/roof caps)."""
        e1 = p1 - p0
        e2 = p2 - p0
        n = e1.cross(e2)
        if n.length < 1e-6:
            return []
        n.normalize()
        half = n * (thickness * 0.5)
        front = [self.bm.verts.new(p + half) for p in (p0, p1, p2)]
        back = [self.bm.verts.new(p - half) for p in (p0, p1, p2)]
        faces: list[bmesh.types.BMFace] = []
        try:
            faces.append(self.bm.faces.new(front))
            faces.append(self.bm.faces.new(list(reversed(back))))
            for i in range(3):
                j = (i + 1) % 3
                faces.append(self.bm.faces.new([front[j], front[i], back[i], back[j]]))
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
                u_dir = e2 - fn * e2.dot(fn)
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
        cap_mat: str | None = None,
    ) -> list[bmesh.types.BMFace]:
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
        mi_cap = self.mid(cap_mat) if cap_mat is not None else mi
        faces: list[bmesh.types.BMFace] = []
        circ = math.pi * (rb + rt)
        for i in range(segments):
            j = (i + 1) % segments
            f = self.bm.faces.new([rings[0][j], rings[0][i], rings[1][i], rings[1][j]])
            f.material_index = mi
            f.smooth = smooth
            u0 = circ * i / segments
            u1 = circ * (i + 1) / segments
            for loop, uv in zip(f.loops, [(u1, 0.0), (u0, 0.0), (u0, height), (u1, height)]):
                loop[self.uv_layer].uv = uv
            faces.append(f)

        if cap_top:
            ft = self.bm.faces.new(list(reversed(rings[1])))
            ft.material_index = mi_cap
            ft.smooth = False
            for i, loop in enumerate(ft.loops):
                ang = rot_y + 2.0 * math.pi * (segments - 1 - i) / segments
                loop[self.uv_layer].uv = (math.cos(ang) * rt, math.sin(ang) * rt)
            faces.append(ft)

        if cap_bottom:
            fb = self.bm.faces.new(list(rings[0]))
            fb.material_index = mi_cap
            fb.smooth = False
            for i, loop in enumerate(fb.loops):
                ang = rot_y + 2.0 * math.pi * i / segments
                loop[self.uv_layer].uv = (math.cos(ang) * rb, math.sin(ang) * rb)
            faces.append(fb)

        return faces

    def add_split_log(
        self,
        center: Vector,
        radius: float,
        length: float,
        rot: Matrix,
        segments: int = 5,
        half_split: bool = True,
        bark_mat: str = "birch_bark",
        wood_mat: str = "split_wood",
    ) -> list[bmesh.types.BMFace]:
        """Sculpted split log: bark outer arc + split face & ends."""
        if not half_split:
            # Whole round log oriented along local Z (end faces visible at +-Z)
            axis_rot = rot @ Matrix.Rotation(math.pi / 2.0, 3, "X")
            p0 = center - (rot @ Vector((0, 0, length * 0.5)))
            return self.add_frustum(
                p0, radius, radius * 0.96, length, max(6, segments),
                bark_mat, smooth=True, cap_bottom=True, cap_top=True,
                axis_rot=axis_rot, cap_mat=wood_mat,
            )

        # Half-cylinder (semicircle from angle 0..pi) extruded along local Z in [-L/2, +L/2]
        hz = length * 0.5
        ring_a = []
        ring_b = []
        for i in range(segments + 1):
            ang = math.pi * i / segments
            lx = math.cos(ang) * radius
            ly = math.sin(ang) * radius
            ring_a.append(self.bm.verts.new(center + rot @ Vector((lx, ly, -hz))))
            ring_b.append(self.bm.verts.new(center + rot @ Vector((lx, ly, hz))))

        mi_bark = self.mid(bark_mat)
        mi_wood = self.mid(wood_mat)
        faces: list[bmesh.types.BMFace] = []
        arc = math.pi * radius
        for i in range(segments):
            f = self.bm.faces.new([ring_a[i], ring_a[i + 1], ring_b[i + 1], ring_b[i]])
            f.material_index = mi_bark
            f.smooth = True
            u0 = arc * i / segments
            u1 = arc * (i + 1) / segments
            for loop, uv in zip(f.loops, [(u0, 0.0), (u1, 0.0), (u1, length), (u0, length)]):
                loop[self.uv_layer].uv = uv
            faces.append(f)

        # Flat split bottom face connecting ring[segments] -> ring[0]
        f_flat = self.bm.faces.new([ring_a[segments], ring_a[0], ring_b[0], ring_b[segments]])
        f_flat.material_index = mi_wood
        f_flat.smooth = False
        for loop, uv in zip(f_flat.loops, [(0.0, 0.0), (2 * radius, 0.0), (2 * radius, length), (0.0, length)]):
            loop[self.uv_layer].uv = uv
        faces.append(f_flat)

        # End grain caps (split_wood)
        fa = self.bm.faces.new(list(reversed(ring_a)))
        fa.material_index = mi_wood
        fa.smooth = False
        for i, loop in enumerate(fa.loops):
            ang = math.pi * (segments - i) / segments
            loop[self.uv_layer].uv = (math.cos(ang) * radius, math.sin(ang) * radius)
        faces.append(fa)

        fb = self.bm.faces.new(list(ring_b))
        fb.material_index = mi_wood
        fb.smooth = False
        for i, loop in enumerate(fb.loops):
            ang = math.pi * i / segments
            loop[self.uv_layer].uv = (math.cos(ang) * radius, math.sin(ang) * radius)
        faces.append(fb)

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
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

    def finalize(self) -> bpy.types.Object:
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

    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.uv.select_overlap()
    bpy.ops.object.mode_set(mode="OBJECT")
    has_overlap = any(p.select for p in obj.data.polygons)

    min_d, max_d, _ = _uv2_unit_densities(obj)
    return min_d, max_d, has_overlap


def generate_and_verify_uv2(obj: bpy.types.Object) -> None:
    best = None
    for angle_deg, margin in ((52.0, 0.0018), (45.0, 0.0012), (45.0, 0.003), (36.0, 0.0015), (28.0, 0.001)):
        min_d, max_d, has_overlap = _pack_uv2(obj, angle_deg, margin)
        if has_overlap:
            continue
        uv = obj.data.uv_layers[1].uv
        for corner in uv:
            corner.vector.x = min(1.0, max(0.0, corner.vector.x))
            corner.vector.y = min(1.0, max(0.0, corner.vector.y))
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
# 1. SM_Floor — Warm wide-plank pale Nordic cedar floor + brass inlays + baseboards
# ---------------------------------------------------------------------------
def build_floor(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Floor", matlib)
    # West flank floor (X in [-29.5, -2.85]) and East flank floor (X in [2.85, 17.2])
    # Top sits at exact Y = 0.0; wide-plank grain runs North-South (along Z) toward the alpine lake!
    world_uv0 = Vector((0.0, 0.0, 0.0))
    for x0, x1 in ((FLOOR_X0, -NAVE_X), (NAVE_X, FLOOR_X1)):
        span = x1 - x0
        n_panels = max(1, int(round(span / 2.2)))
        pw = span / n_panels
        for i in range(n_panels):
            px0 = x0 + i * pw
            px1 = px0 + pw
            b.add_box(
                ((px0 + px1) * 0.5, -0.09, 0.0),
                (pw, 0.18, FLOOR_Z1 - FLOOR_Z0),
                "nordic_cedar",
                grain="z",
                bevel=0.0,
                uv_origin=world_uv0,
            )

    # Continuous cedar sub-floor beneath the honed slate arrival runner (Y = -0.18..-0.024)
    b.add_box((0.0, -0.102, 0.0), (5.80, 0.156, 13.70), "nordic_cedar", grain="z", bevel=0.0)

    # Subtle brushed brass floor inlay strips flush at Y = 0.002
    # Flanking arrival slate runner at X = +-2.86
    for sx in (-1, 1):
        b.add_box((sx * 2.86, -0.005, 0.0), (0.028, 0.015, 13.56), "brass", grain="z")
    # Threshold inlays along north & south glazing lines (Z = +-6.06)
    for z_in in (-6.06, 6.06):
        b.add_box(((-29.0 - NAVE_X) * 0.5, -0.005, z_in), (26.15, 0.014, 0.026), "brass", grain="x")
        b.add_box(((NAVE_X + 16.8) * 0.5, -0.005, z_in), (13.95, 0.014, 0.026), "brass", grain="x")
    # Zone-divider brass threshold inlays at X = -18.6 and X = -12.2
    for x_in in (-18.6, -12.2):
        b.add_box((x_in, -0.005, 0.0), (0.026, 0.014, 12.12), "brass", grain="z")

    # Architectural perimeter baseboards (Y = 0..0.11) along solid interior wall runs
    # South wall refined charred-wood baseboards tying into wall battens (clear of portal & hearth)
    for x0, x1 in ((-28.9, -18.55), (-12.45, -2.95), (2.95, 16.75)):
        b.add_box(((x0 + x1) * 0.5, 0.055, COL_Z_S - 0.075), (x1 - x0, 0.11, 0.030), "charred_wood", grain="x", bevel=0.004)
    # West solid wall baseboard behind bookcases
    b.add_box((-28.92, 0.055, 0.0), (0.030, 0.11, 8.90), "charred_wood", grain="z", bevel=0.004)

    return b.finalize()


# ---------------------------------------------------------------------------
# 2. SM_Runner — Honed Nordic blue-grey slate arrival runner, hearth apron & stove pad
# ---------------------------------------------------------------------------
def build_runner(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Runner", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    # 1) Central Arrival Gallery Honed Nordic Blue-Grey Slate Runner: X in [-2.84, +2.84], Z in [-6.80, +6.80]
    # Flush continuous world-UV panels so slate_tile's crisp honed flagstone grid reads cleanly with zero double-seams.
    z_start, z_end = -6.80, 6.80
    n_seg = 4
    seg_l = (z_end - z_start) / n_seg
    for i in range(n_seg):
        zc = z_start + (i + 0.5) * seg_l
        b.add_box((0.0, -0.009, zc), (5.68, 0.028, seg_l - 0.002), "slate_tile", grain="x", bevel=0.0, uv_origin=world_uv0)

    # 2) Fireside Lounge Flush Slate Hearth Apron Slab (in front of SM_Hearth at (-15.50, 5.95))
    # Spans X in [-18.35, -12.65], Z in [4.72, 5.85], top at Y = 0.018
    apron_xs = [-18.35, -15.50, -12.65]
    for i in range(len(apron_xs) - 1):
        xc = (apron_xs[i] + apron_xs[i + 1]) * 0.5
        w = apron_xs[i + 1] - apron_xs[i] - 0.003
        b.add_box((xc, 0.009, 5.28), (w, 0.020, 1.12), "slate_tile", grain="x", bevel=0.004, uv_origin=world_uv0)
    # Crisp brass threshold strip along the north edge of the hearth apron
    b.add_box((HEARTH_X, 0.010, 4.71), (5.72, 0.018, 0.024), "brass", grain="x")

    # 3) East Pine Lounge Nook Honed Slate Wood-Stove Hearth Pad at (16.05, -4.15)
    stove_rot = Euler((0.0, STOVE_YAW, 0.0), "XYZ").to_matrix()
    b.add_box((STOVE_X, 0.014, STOVE_Z), (1.16, 0.028, 1.16), "slate_tile", grain="x", bevel=0.007, rot=stove_rot)
    b.add_box((STOVE_X, 0.008, STOVE_Z), (1.20, 0.014, 1.20), "black_iron", grain="x", bevel=0.003, rot=stove_rot)

    return b.finalize()


# ---------------------------------------------------------------------------
# 3. SM_Foundation — Stacked alpine stone foundation walls (down to Y=-4.25) & snow skirts
# ---------------------------------------------------------------------------
def build_foundation(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Foundation", matlib)
    cx = (FLOOR_X0 + FLOOR_X1) * 0.5
    tot_w = FLOOR_X1 - FLOOR_X0
    tot_d = FLOOR_Z1 - FLOOR_Z0

    # Heavy perimeter charred-wood / cedar deck rim fascia beams (Y = -0.34..0.01)
    for sz in (-1, 1):
        b.add_box((cx, -0.165, sz * (FLOOR_Z1 + 0.07)), (tot_w + 0.28, 0.35, 0.14), "charred_wood", grain="x", bevel=0.010)
    for sx_pos in (FLOOR_X0 - 0.07, FLOOR_X1 + 0.07):
        b.add_box((sx_pos, -0.165, 0.0), (0.14, 0.35, tot_d + 0.28), "charred_wood", grain="z", bevel=0.010)

    # Stacked alpine stone foundation enclosure walls descending cleanly below Y = -4.2m (to -4.30m)
    wall_h = 4.02
    wall_y = -0.28 - wall_h * 0.5  # -2.29
    # North & South foundation walls (split into structural bays for clean UV2 texel density)
    n_x_seg = 6
    seg_w = tot_w / n_x_seg
    for i in range(n_x_seg):
        sx = FLOOR_X0 + (i + 0.5) * seg_w
        for sz in (-1, 1):
            b.add_box((sx, wall_y, sz * (FLOOR_Z1 - 0.24)), (seg_w - 0.01, wall_h, 0.52), "alpine_stone", grain="x", bevel=0.0)
    # West & East foundation walls
    for x_end in (FLOOR_X0 + 0.24, FLOOR_X1 - 0.24):
        b.add_box((x_end, wall_y, 0.0), (0.52, wall_h, tot_d - 0.50), "alpine_stone", grain="z", bevel=0.0)

    # Protruding stacked-stone foundation pilasters aligned under every column X bay
    for x in COL_XS:
        for sz in (-1, 1):
            b.add_box((x, wall_y - 0.04, sz * (FLOOR_Z1 + 0.05)), (0.64, wall_h - 0.06, 0.34), "alpine_stone", grain="y", bevel=0.016)
            # Stone water-table coping cap
            b.add_box((x, -0.34, sz * (FLOOR_Z1 + 0.07)), (0.72, 0.10, 0.40), "slate_tile", grain="x", bevel=0.010)

    # Sculpted exterior snow-skirted perimeter deck plinths & drifted snow ledges around outer perimeter!
    rng = random.Random(2026)
    # North & South outer snow ledges sitting along the deck edge outside the window wall (|z| in [6.36, 6.86])
    for sz in (-1, 1):
        for i in range(12):
            x0 = FLOOR_X0 + i * (tot_w / 12.0)
            x1 = FLOOR_X0 + (i + 1) * (tot_w / 12.0)
            xc = (x0 + x1) * 0.5
            h_drift = 0.12 + 0.07 * math.sin(i * 1.1 + sz * 0.7) + rng.uniform(0.0, 0.04)
            if sz == -1 and x1 > 0 and x0 < 6:
                continue  # Clear the full width of the sheltered threshold.
            b.add_box(
                (xc, h_drift * 0.45, sz * (FLOOR_Z1 - 0.18)),
                (x1 - x0 + 0.06, h_drift, 0.48),
                "fresh_snow",
                grain="x",
                bevel=0.032,
                smooth=True,
            )
    # West & East outer deck snow skirts
    for x_side in (FLOOR_X0 + 0.18, FLOOR_X1 - 0.18):
        for j in range(4):
            z0 = FLOOR_Z0 + j * (tot_d / 4.0)
            z1 = FLOOR_Z0 + (j + 1) * (tot_d / 4.0)
            zc = (z0 + z1) * 0.5
            h_drift = 0.13 + rng.uniform(0.0, 0.05)
            b.add_box(
                (x_side, h_drift * 0.45, zc),
                (0.46, h_drift, z1 - z0 + 0.05),
                "fresh_snow",
                grain="z",
                bevel=0.032,
                smooth=True,
            )

    return b.finalize()


# ---------------------------------------------------------------------------
# 4. SM_Columns — Chamfered pale-cedar posts, stone plinths & blackened-iron brackets
# ---------------------------------------------------------------------------
def _add_column(
    b: PartBuilder,
    x: float,
    z: float,
    top_y: float,
    braces: list[tuple[float, float, float]],
    post_w: float = 0.34,
) -> None:
    # Stepped stacked alpine-stone plinth (Y = 0.0..0.44)
    b.add_box((x, 0.05, z), (post_w + 0.24, 0.10, post_w + 0.24), "alpine_stone", grain="x", bevel=0.0)
    b.add_box((x, 0.25, z), (post_w + 0.16, 0.32, post_w + 0.16), "alpine_stone", grain="x", bevel=0.0)
    # Honed dark slate plinth cap (Y = 0.41..0.46)
    b.add_box((x, 0.435, z), (post_w + 0.19, 0.05, post_w + 0.19), "slate_tile", grain="x", bevel=0.006)

    # Blackened-iron U-saddle post base bracket with proud bolt heads (Y = 0.46..0.64)
    b.add_box((x, 0.48, z), (post_w + 0.06, 0.04, post_w + 0.06), "black_iron", grain="x", bevel=0.0)
    for sx in (-1, 1):
        b.add_box((x + sx * (post_w * 0.5 + 0.014), 0.56, z), (0.018, 0.18, post_w * 0.72), "black_iron", grain="y", bevel=0.0)
        for bz in (-0.07, 0.07):
            b.add_box((x + sx * (post_w * 0.5 + 0.028), 0.56, z + bz), (0.018, 0.026, 0.026), "black_iron", grain="x")

    # Heavy chamfered structural oak post (Y = 0.48..top_y) contrasting with bleached floor planks
    shaft_h = top_y - 0.48
    b.add_box((x, 0.48 + shaft_h * 0.5, z), (post_w, shaft_h, post_w), "timber_beam", grain="y", bevel=0.016)

    # Upper blackened-iron saddle collar bracket right below beam head (Y >= top_y - 0.42, >> 3.05m!)
    cap_y = top_y - 0.22
    for sx in (-1, 1):
        b.add_box((x + sx * (post_w * 0.5 + 0.014), cap_y, z), (0.018, 0.34, post_w * 0.86), "black_iron", grain="y")
    for sz in (-1, 1):
        b.add_box((x, cap_y, z + sz * (post_w * 0.5 + 0.014)), (post_w * 0.86, 0.34, 0.018), "black_iron", grain="y")
    # Proud iron bolt heads on capital collar
    for sx in (-1, 1):
        for dy in (-0.09, 0.09):
            b.add_box((x + sx * (post_w * 0.5 + 0.028), cap_y + dy, z), (0.018, 0.026, 0.026), "black_iron", grain="x")

    # Angled structural oak knee braces + blackened-iron foot gussets (always Y >= 3.24m -> south face Y <= 3.05m CLEAR!)
    for dx, dz, by_top in braces:
        brace_y0 = max(3.26, by_top - 0.86)
        brace_y1 = by_top - 0.08
        p0 = Vector((x + dx * (post_w * 0.44), brace_y0, z + dz * (post_w * 0.44)))
        p1 = Vector((x + dx * 0.86, brace_y1, z + dz * 0.86))
        b.add_beam(p0, p1, 0.13, 0.16, "timber_beam", bevel=0.0)
        # Blackened-iron angle strap at lower knee-brace pocket
        b.add_box(p0 + Vector((dx * 0.04, 0.04, dz * 0.04)), (0.16, 0.12, 0.16), "black_iron", grain="x")


def build_columns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Columns", matlib)

    for ix, x in enumerate(COL_XS):
        is_nave = abs(abs(x) - NAVE_X) < 0.05
        for z in (COL_Z_N, COL_Z_S):
            if is_nave:
                top_y = y_nave(NAVE_X) - 0.04  # 5.514m
                braces = [
                    (0.0, 1.0 if z < 0 else -1.0, top_y - 0.12),
                    (1.0 if x > 0 else -1.0, 0.0, Y_WALL_PLATE),
                ]
                _add_column(b, x, z, top_y, braces, post_w=0.38)
            else:
                top_y = y_wing(abs(z)) - 0.06  # 4.362m
                braces = []
                if ix > 0:
                    braces.append((-1.0, 0.0, Y_WALL_PLATE))
                if ix < len(COL_XS) - 1:
                    braces.append((1.0, 0.0, Y_WALL_PLATE))
                braces.append((0.0, 1.0 if z < 0 else -1.0, Y_WALL_PLATE))
                _add_column(b, x, z, top_y, braces, post_w=0.33)

    # Foreground central arrival nave columns at (X = +-2.85, Z = +1.0)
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

    # West & East gable-end center posts at Z = 0.0 rising to main ridge beam
    for x in (-29.0, 16.8):
        _add_column(b, x, 0.0, RIDGE_Y - 0.18, [(0.0, -1.0, Y_WALL_PLATE), (0.0, 1.0, Y_WALL_PLATE)], post_w=0.34)

    return b.finalize()


# ---------------------------------------------------------------------------
# 5 & 6. SM_Mullions & SM_Glazing — Black-steel panoramic alpine windows + gable glazing
# ---------------------------------------------------------------------------
def _add_window_wall_grid(
    b_mul: PartBuilder,
    b_gla: PartBuilder,
    p0: Vector,
    p1: Vector,
    y_bot: float,
    y_top: float,
    n_cols: int,
    h_transoms: list[float],
    exterior_dir: Vector,
    add_cedar_sill: bool = True,
    add_snow_sill: bool = True,
) -> None:
    """Floor-to-ceiling (or picture) blackened-steel mullion window bay + glass pane + snow sill."""
    delta = p1 - p0
    length = delta.length
    if length < 0.25 or y_top - y_bot < 0.25:
        return
    axis = delta / length
    mid = (p0 + p1) * 0.5
    # Build rotation matrix where local X = along wall, Y = up, Z = exterior_dir
    out_n = exterior_dir.normalized()
    up = Vector((0, 1, 0))
    rot = Matrix((axis, up, out_n)).transposed()
    h = y_top - y_bot
    yc = (y_bot + y_top) * 0.5

    # Perimeter blackened-steel frame (head, sill, end jambs)
    b_mul.add_box(Vector((mid.x, y_bot + 0.032, mid.z)), (length, 0.064, 0.095), "black_iron", grain="x", rot=rot)
    b_mul.add_box(Vector((mid.x, y_top - 0.032, mid.z)), (length, 0.064, 0.095), "black_iron", grain="x", rot=rot)
    for end_pt in (p0 + axis * 0.028, p1 - axis * 0.028):
        b_mul.add_box(Vector((end_pt.x, yc, end_pt.z)), (0.056, h, 0.092), "black_iron", grain="y", rot=rot)

    # Interior vertical steel mullions
    for i in range(1, n_cols):
        t = i / n_cols
        pt = p0.lerp(p1, t)
        b_mul.add_box(Vector((pt.x, yc, pt.z)), (0.044, h - 0.08, 0.078), "black_iron", grain="y", rot=rot)

    # Horizontal steel transoms (clean architectural grid like target images!)
    for ty in h_transoms:
        if y_bot + 0.15 < ty < y_top - 0.15:
            b_mul.add_box(Vector((mid.x, ty, mid.z)), (length - 0.08, 0.038, 0.068), "black_iron", grain="x", rot=rot)

    # Warm pale-cedar interior window sill ledge
    if add_cedar_sill:
        sill_c = Vector((mid.x, max(0.025, y_bot + 0.018), mid.z)) - out_n * 0.075
        b_mul.add_box(sill_c, (length + 0.02, 0.042, 0.14), "nordic_cedar", grain="x", bevel=0.005, rot=rot)

    # Exterior sculpted fresh-snow sill resting outside the window bottom frame!
    if add_snow_sill:
        snow_c = Vector((mid.x, max(0.055, y_bot + 0.055), mid.z)) + out_n * 0.105
        b_mul.add_box(snow_c, (length - 0.04, 0.095, 0.14), "fresh_snow", grain="x", bevel=0.028, rot=rot, smooth=True)

    # Crisp continuous double-glazed glass sheet centered in frame
    b_gla.add_box(Vector((mid.x, yc, mid.z)), (length - 0.09, h - 0.09, 0.016), "glass", grain="x", rot=rot)


def _add_gable_glazing(
    b_mul: PartBuilder,
    b_gla: PartBuilder,
    center_pos: Vector,
    axis_horiz: Vector,
    out_n: Vector,
    half_span: float,
    y_base: float,
    y_peak: float,
    n_v_mullions: int = 3,
) -> None:
    """Triangular cathedral gable steel mullion grid & glazing (like both target images!)."""
    rot = Matrix((axis_horiz.normalized(), Vector((0, 1, 0)), out_n.normalized())).transposed()
    p_left = center_pos - axis_horiz * half_span + Vector((0, y_base, 0))
    p_right = center_pos + axis_horiz * half_span + Vector((0, y_base, 0))
    p_peak = center_pos + Vector((0, y_peak, 0))

    # Sloped top steel perimeter frames + base transom
    b_mul.add_beam(p_left, p_peak, 0.088, 0.065, "black_iron", bevel=0.0)
    b_mul.add_beam(p_right, p_peak, 0.088, 0.065, "black_iron", bevel=0.0)
    b_mul.add_box(center_pos + Vector((0, y_base, 0)), (2.0 * half_span, 0.064, 0.092), "black_iron", grain="x", rot=rot)

    # Vertical steel mullions rising from base transom to sloped gable rafters
    for i in range(1, n_v_mullions + 1):
        frac = -1.0 + 2.0 * i / (n_v_mullions + 1)
        off = frac * half_span
        y_hi = y_peak - (y_peak - y_base) * abs(frac) - 0.03
        if y_hi - y_base > 0.18:
            pt = center_pos + axis_horiz * off + Vector((0, (y_base + y_hi) * 0.5, 0))
            b_mul.add_box(pt, (0.044, y_hi - y_base, 0.076), "black_iron", grain="y", rot=rot)

    # Mid horizontal transom inside the gable triangle
    y_mid = y_base + (y_peak - y_base) * 0.42
    span_mid = half_span * (1.0 - 0.42) * 2.0 - 0.08
    if span_mid > 0.4:
        b_mul.add_box(center_pos + Vector((0, y_mid, 0)), (span_mid, 0.040, 0.070), "black_iron", grain="x", rot=rot)

    # Triangular glass pane (inset slightly inside steel perimeter)
    pl_i = center_pos - axis_horiz * (half_span - 0.06) + Vector((0, y_base + 0.04, 0))
    pr_i = center_pos + axis_horiz * (half_span - 0.06) + Vector((0, y_base + 0.04, 0))
    pp_i = center_pos + Vector((0, y_peak - 0.07, 0))
    b_gla.add_tri_slab(pl_i, pr_i, pp_i, 0.016, "glass", grain_dir=axis_horiz)


def build_mullions_and_glazing(matlib: MatLib) -> tuple[bpy.types.Object, bpy.types.Object]:
    b_mul = PartBuilder("SM_Mullions", matlib)
    b_gla = PartBuilder("SM_Glazing", matlib)

    transoms_full = [1.05, 2.05, 3.05]

    # 1) NORTH LAKEFRONT PANORAMIC WINDOW WALL (Z = -6.20, facing -Z)
    for i in range(len(COL_XS) - 1):
        x0 = COL_XS[i] + 0.17
        x1 = COL_XS[i + 1] - 0.17
        is_nave_bay = abs(COL_XS[i] + NAVE_X) < 0.05 and abs(COL_XS[i + 1] - NAVE_X) < 0.05
        if is_nave_bay:
            # Replace the entire lower bay, including both sills, in build_porch.
            _add_window_wall_grid(
                b_mul, b_gla,
                Vector((x0, 0.0, COL_Z_N)), Vector((x1, 0.0, COL_Z_N)),
                4.80, y_nave(NAVE_X) - 0.08, n_cols=4, h_transoms=[],
                exterior_dir=Vector((0, 0, -1)), add_cedar_sill=False, add_snow_sill=False,
            )
            _add_gable_glazing(
                b_mul, b_gla,
                Vector((0.0, 0.0, COL_Z_N)), Vector((1, 0, 0)), Vector((0, 0, -1)),
                half_span=NAVE_X - 0.14, y_base=y_nave(NAVE_X) - 0.08, y_peak=RIDGE_Y - 0.10,
                n_v_mullions=3,
            )
        else:
            span = x1 - x0
            n_cols = max(2, int(round(span / 1.35)))
            _add_window_wall_grid(
                b_mul, b_gla,
                Vector((x0, 0.0, COL_Z_N)), Vector((x1, 0.0, COL_Z_N)),
                0.02, Y_WALL_PLATE - 0.12, n_cols=n_cols, h_transoms=transoms_full,
                exterior_dir=Vector((0, 0, -1)),
            )

    # Sloped triangular clerestory glazing sealing the cross-gable valley pockets
    # above the wall-plate beam between |x| = 2.85 and |x| = x_valley(6.20) = 4.871 on North & South!
    xv_wall = x_valley(abs(COL_Z_N))  # 4.871m
    y_cl_bot = Y_WALL_PLATE + 0.10
    y_cl_top = y_nave(NAVE_X) - 0.06
    for sz in (-1, 1):
        z_w = sz * abs(COL_Z_N)
        out_n = Vector((0, 0, sz))
        rot_w = Matrix((Vector((1, 0, 0)), Vector((0, 1, 0)), out_n)).transposed()
        for sx in (-1, 1):
            p_inner_bot = Vector((sx * (NAVE_X + 0.18), y_cl_bot, z_w))
            p_outer_bot = Vector((sx * (xv_wall + 0.04), y_cl_bot, z_w))
            p_inner_top = Vector((sx * (NAVE_X + 0.18), y_cl_top, z_w))
            # Sloped steel top frame + vertical steel mullion + base rail
            b_mul.add_beam(p_inner_top, p_outer_bot, 0.084, 0.062, "black_iron", bevel=0.0)
            b_mul.add_beam(p_inner_bot, p_outer_bot, 0.084, 0.056, "black_iron", bevel=0.0)
            b_mul.add_beam(p_inner_bot, p_inner_top, 0.084, 0.056, "black_iron", bevel=0.0)
            # Mid vertical steel mullion
            xm = sx * ((NAVE_X + 0.18 + xv_wall) * 0.5)
            ym_hi = y_nave(abs(xm)) - 0.06
            if ym_hi - y_cl_bot > 0.12:
                b_mul.add_box((xm, (y_cl_bot + ym_hi) * 0.5, z_w), (0.044, ym_hi - y_cl_bot, 0.074), "black_iron", grain="y", rot=rot_w)
            # Triangular glass pane sealing the valley pocket cleanly
            b_gla.add_tri_slab(p_inner_bot, p_outer_bot, p_inner_top, 0.016, "glass", grain_dir=Vector((1, 0, 0)))

    # 2) EAST BAY PANORAMIC WINDOW WALL (X = +16.80, facing +X) + East Cathedral Gable Glazing
    # Split cleanly at center gable column Z = 0.0
    for z0, z1 in ((COL_Z_N + 0.17, -0.17), (0.17, COL_Z_S - 0.17)):
        _add_window_wall_grid(
            b_mul, b_gla,
            Vector((16.8, 0.0, z0)), Vector((16.8, 0.0, z1)),
            0.02, Y_WALL_PLATE - 0.12, n_cols=4, h_transoms=transoms_full,
            exterior_dir=Vector((1, 0, 0)),
        )
    _add_gable_glazing(
        b_mul, b_gla,
        Vector((16.8, 0.0, 0.0)), Vector((0, 0, 1)), Vector((1, 0, 0)),
        half_span=abs(COL_Z_S) - 0.18, y_base=Y_WALL_PLATE + 0.10, y_peak=RIDGE_Y - 0.14,
        n_v_mullions=5,
    )

    # 3) WEST FOREST FLANK WINDOWS (X = -29.0, flanking twin Far West bookcases) + West Gable Glazing
    for z0, z1 in ((COL_Z_N + 0.17, -4.46), (4.46, COL_Z_S - 0.17)):
        _add_window_wall_grid(
            b_mul, b_gla,
            Vector((-29.0, 0.0, z0)), Vector((-29.0, 0.0, z1)),
            0.02, Y_WALL_PLATE - 0.12, n_cols=2, h_transoms=transoms_full,
            exterior_dir=Vector((-1, 0, 0)),
        )
    _add_gable_glazing(
        b_mul, b_gla,
        Vector((-29.0, 0.0, 0.0)), Vector((0, 0, -1)), Vector((-1, 0, 0)),
        half_span=abs(COL_Z_S) - 0.18, y_base=Y_WALL_PLATE + 0.10, y_peak=RIDGE_Y - 0.14,
        n_v_mullions=5,
    )

    # 4) SOUTH WALL ARRIVAL PORTAL GLAZING + SOUTH CATHEDRAL GABLE + PICTURE WINDOWS (Z = +6.20, facing +Z)
    # Central arrival portal (X in [-2.68, +2.68]) with glazed double entry surround & gable peak
    _add_window_wall_grid(
        b_mul, b_gla,
        Vector((-NAVE_X + 0.18, 0.0, COL_Z_S)), Vector((NAVE_X - 0.18, 0.0, COL_Z_S)),
        0.02, 4.80, n_cols=4, h_transoms=[2.35, 3.55],
        exterior_dir=Vector((0, 0, 1)), add_cedar_sill=False, add_snow_sill=True,
    )
    _add_window_wall_grid(
        b_mul, b_gla,
        Vector((-NAVE_X + 0.18, 0.0, COL_Z_S)), Vector((NAVE_X - 0.18, 0.0, COL_Z_S)),
        4.80, y_nave(NAVE_X) - 0.08, n_cols=4, h_transoms=[],
        exterior_dir=Vector((0, 0, 1)), add_cedar_sill=False, add_snow_sill=False,
    )
    _add_gable_glazing(
        b_mul, b_gla,
        Vector((0.0, 0.0, COL_Z_S)), Vector((-1, 0, 0)), Vector((0, 0, 1)),
        half_span=NAVE_X - 0.14, y_base=y_nave(NAVE_X) - 0.08, y_peak=RIDGE_Y - 0.10,
        n_v_mullions=3,
    )

    # Picture windows inset cleanly into the South cozy cedar acoustic wall (clear of Hearth & Rack Console!)
    south_picture_bays = [
        (-28.4, -24.2),
        (-23.0, -19.2),
        (-11.6, -8.1),
        (-6.9, -3.5),
        (8.1, 11.6),
        (12.8, 16.2),
    ]
    for wx0, wx1 in south_picture_bays:
        _add_window_wall_grid(
            b_mul, b_gla,
            Vector((wx0, 0.0, COL_Z_S)), Vector((wx1, 0.0, COL_Z_S)),
            0.56, 3.02, n_cols=3, h_transoms=[1.78],
            exterior_dir=Vector((0, 0, 1)), add_cedar_sill=True, add_snow_sill=True,
        )

    return b_mul.finalize(), b_gla.finalize()


# ---------------------------------------------------------------------------
# 7. SM_Walls — Calm matte warm architectural plaster south wall framed by refined charred-wood battens
# ---------------------------------------------------------------------------
def _add_architectural_wall_panel(
    b: PartBuilder,
    x0: float,
    x1: float,
    y0: float,
    y1: float,
    z_wall: float,
    face_dir: float = -1.0,
    add_mid_batten: bool = False,
    add_rails: bool = True,
) -> None:
    """Exterior charred-wood cladding + calm matte warm interior plaster framed by refined charred-wood battens."""
    w = x1 - x0
    h = y1 - y0
    if w < 0.12 or h < 0.12:
        return
    xc = (x0 + x1) * 0.5
    yc = (y0 + y1) * 0.5
    # Exterior charred-wood wall cladding
    b.add_box((xc, yc, z_wall - face_dir * 0.08), (w, h, 0.12), "charred_wood", grain="x")
    # Calm matte warm architectural lime-plaster interior surface
    b.add_box((xc, yc, z_wall + face_dir * 0.010), (w, h, 0.048), "plaster", grain="x", uv_origin=Vector((0.0, 0.0, 0.0)))

    # Refined matte charred-wood architectural edge framing battens (zero busy stripes!)
    bw = 0.052
    bd = 0.026
    z_bat = z_wall + face_dir * (0.034 + bd * 0.5)
    if w >= 0.36:
        b.add_box((x0 + bw * 0.5 + 0.01, yc, z_bat), (bw, h - 0.02, bd), "charred_wood", grain="y")
        b.add_box((x1 - bw * 0.5 - 0.01, yc, z_bat), (bw, h - 0.02, bd), "charred_wood", grain="y")
    if add_mid_batten and w >= 2.2:
        # Subdivide wide solid spans cleanly into calm architectural plaster bays
        n_div = 2 if w >= 3.8 else 1
        for k in range(1, n_div + 1):
            bx = x0 + w * k / (n_div + 1)
            b.add_box((bx, yc, z_bat), (0.044, h - 0.02, bd), "charred_wood", grain="y")
    if add_rails:
        # Crisp horizontal head & transom reveal battens aligning with window architecture
        b.add_box((xc, y1 - 0.028, z_bat), (w - 0.02, 0.046, bd), "charred_wood", grain="x")
        if y0 < 0.2 and y1 > 3.2:
            b.add_box((xc, 3.04, z_bat), (w - 0.02, 0.042, bd), "charred_wood", grain="x")


def build_walls(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Walls", matlib)
    y_top = Y_WALL_PLATE - 0.10  # 4.14m

    # 1) South Calm Architectural Plaster Wall with Built-In Window Ledges (Z = +6.20, interior faces -Z)
    south_picture_bays = [
        (-28.4, -24.2),
        (-23.0, -19.2),
        (-11.6, -8.1),
        (-6.9, -3.5),
        (8.1, 11.6),
        (12.8, 16.2),
    ]
    for wx0, wx1 in south_picture_bays:
        w = wx1 - wx0
        xc = (wx0 + wx1) * 0.5
        # Lower solid wall under window: exterior charred cladding + warm interior plaster
        b.add_box((xc, 0.28, COL_Z_S + 0.04), (w + 0.08, 0.56, 0.16), "charred_wood", grain="x")
        b.add_box((xc, 0.28, COL_Z_S - 0.03), (w + 0.04, 0.56, 0.048), "plaster", grain="x", uv_origin=Vector((0.0, 0.0, 0.0)))
        # Cozy built-in wide pale-oak south window ledge (projects inward to Z = 5.92)
        b.add_box((xc, 0.545, COL_Z_S - 0.14), (w + 0.16, 0.052, 0.34), "nordic_cedar", grain="x", bevel=0.008)
        # Clean matte warm plaster header frieze above window framed by refined charred-wood edge battens
        _add_architectural_wall_panel(b, wx0, wx1, 3.02, y_top, COL_Z_S, face_dir=-1.0, add_mid_batten=False, add_rails=True)

    # Full-height solid matte plaster piers between south picture windows & behind Rack Console (X in [3.02, 7.35])
    solid_south_runs = [
        (-28.85, -28.4),
        (-24.2, -23.0),
        (-19.2, -18.55),
        (-12.45, -11.6),
        (-8.1, -6.9),
        (-3.5, -3.02),
        (3.02, 7.35),   # Calm architectural plaster wall with charred-wood battens behind Server Rack Console!
        (7.65, 8.1),
        (11.6, 12.8),
        (16.2, 16.65),
    ]
    for x0, x1 in solid_south_runs:
        _add_architectural_wall_panel(b, x0, x1, 0.0, y_top, COL_Z_S, face_dir=-1.0, add_mid_batten=(x1 - x0 > 2.5), add_rails=True)

    # 2) Clean Architectural Plaster Backdrop behind Fireside Hearth, Firewood Alcove & East Flank
    b.add_box((-16.265, y_top * 0.5, COL_Z_S + 0.08), (4.57, y_top + 0.24, 0.14), "charred_wood", grain="x")
    b.add_box((-16.265, y_top * 0.5, COL_Z_S - 0.01), (4.54, y_top + 0.18, 0.08), "plaster", grain="x", uv_origin=Vector((0.0, 0.0, 0.0)))
    # Calm matte warm plaster panel on East flank of stone chimney framed by refined charred-wood battens (no empty shelf bars!)
    _add_architectural_wall_panel(b, -13.98, -12.42, 0.0, y_top, COL_Z_S, face_dir=-1.0, add_mid_batten=False, add_rails=True)

    # 3) Solid Warm Lime-Plaster & Charred-Wood Backing behind Far West Bookcases (X = -29.0, Z in [-4.48, +4.48])
    b.add_box((-29.08, y_top * 0.5, 0.0), (0.14, y_top + 0.20, 8.96), "charred_wood", grain="z")
    b.add_box((-28.99, y_top * 0.5, 0.0), (0.06, y_top + 0.16, 8.92), "plaster", grain="z", uv_origin=Vector((0.0, 0.0, 0.0)))

    return b.finalize()


# ---------------------------------------------------------------------------
# 8. SM_Screens — Slatted Scandinavian oak & blackened-iron zone dividers
# ---------------------------------------------------------------------------
def _add_nordic_screen(b: PartBuilder, x: float, z0: float, z1: float, height: float = 3.20) -> None:
    length = abs(z1 - z0)
    zc = (z0 + z1) * 0.5
    # Crisp blackened-iron perimeter frame + transom
    b.add_box((x, 0.055, zc), (0.10, 0.11, length), "black_iron", grain="z", bevel=0.005)
    b.add_box((x, height - 0.045, zc), (0.10, 0.09, length), "black_iron", grain="z", bevel=0.005)
    b.add_box((x, height * 0.5, z0 + 0.045), (0.10, height, 0.09), "black_iron", grain="y", bevel=0.005)
    b.add_box((x, height * 0.5, z1 - 0.045), (0.10, height, 0.09), "black_iron", grain="y", bevel=0.005)
    b.add_box((x, 2.38, zc), (0.075, 0.055, length - 0.16), "black_iron", grain="z")
    # Subtle brass threshold accent strip along bottom
    b.add_box((x, 0.015, zc), (0.115, 0.025, length + 0.02), "brass", grain="z")

    # Clean uniform natural-oak vertical louvers inside blackened-iron frame
    n_slats = max(2, int((length - 0.22) / 0.15))
    step = (length - 0.22) / n_slats
    for i in range(n_slats):
        sz = z0 + 0.11 + (i + 0.5) * step
        b.add_box((x, 1.24, sz), (0.056, 2.20, 0.036), "timber_beam", grain="y")
        b.add_box((x, 2.77, sz), (0.056, 0.72, 0.036), "timber_beam", grain="y")


def build_screens(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Screens", matlib)
    # Between West Veranda & Fireside Lounge (X = -12.2): preserves wide-open 5.1m central doorway (Z in [-2.55, +2.55])!
    _add_nordic_screen(b, -12.2, -5.85, -2.55, height=3.20)
    _add_nordic_screen(b, -12.2, 2.55, 5.75, height=3.20)
    # South arrival threshold framing screens (North arrival lake vista stays 100% clean and open!)
    _add_nordic_screen(b, -3.75, 3.65, 5.85, height=3.15)
    _add_nordic_screen(b, 3.55, 3.65, 5.85, height=3.15)
    return b.finalize()


# ---------------------------------------------------------------------------
# 9. SM_Hearth (HERO FEATURE) — Stacked Alpine Stone Fireplace + Cast-Iron Wood Stove
# ---------------------------------------------------------------------------
def build_hearth(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Hearth", matlib)
    rng = random.Random(9041)

    # =====================================================================
    # PART A: Soaring Stacked Alpine Stone Fireplace at (-15.50, 0, 5.95)
    # Strictly inside Rect2(-18.5, 5.5, 6.0, 0.85), facing North (-Z)
    # =====================================================================
    hx, hz = HEARTH_X, HEARTH_Z  # (-15.50, 5.95)
    breast_w = 2.94
    breast_d = 0.86
    y_soffit_hearth = y_wing(abs(hz))  # ~4.53m

    # 1) Recessed stone support base piers beneath cantilevered hearth bench (Y = 0..0.28)
    b.add_box((hx, 0.14, hz - 0.04), (breast_w - 0.16, 0.28, breast_d - 0.10), "alpine_stone", grain="x")
    # Firewood alcove plinth support on the west flank (X in [-18.30, -17.02])
    b.add_box((-17.64, 0.14, hz - 0.04), (1.18, 0.28, 0.72), "alpine_stone", grain="x")

    # 2) Cantilevered Honed Dark Nordic Slate Hearth Bench (Y = 0.26..0.39)
    # Spans across both chimney breast AND side firewood alcove! (X in [-18.38, -13.78], Z in [5.22, 6.26])
    b.add_box((-16.08, 0.325, 5.74), (4.62, 0.13, 1.04), "slate_tile", grain="x", bevel=0.012)
    # Subtle warm shadow reveal under bench lip
    b.add_box((-16.08, 0.250, 5.64), (4.48, 0.03, 0.88), "black_iron", grain="x")

    # 3) Main Chimney Breast Core Masonry (Y = 0.39..5.10) — dark recessed mortar core behind 3D stone courses!
    fb_w = 1.44
    fb_y0, fb_y1 = 0.39, 1.36
    cheek_w = (breast_w - fb_w) * 0.5  # 0.75m
    # Left & right core cheeks (dark mortar joint backing so individual stones pop with crisp shadow seams!)
    for sx in (-1, 1):
        b.add_box((hx + sx * (fb_w * 0.5 + cheek_w * 0.5), 0.90, hz - 0.04), (cheek_w, 1.04, breast_d - 0.08), "hearth_ash", grain="x")
    # Solid rear masonry backing tucked cleanly inside the south exterior cladding (Z_max = 6.29 < 6.35)
    b.add_box((hx, 0.90, hz + 0.29), (fb_w + 0.14, 1.04, 0.10), "alpine_stone", grain="x")
    # Upper chimney breast recessed dark mortar core rising smoothly through the roof soffit (Y = 1.36..5.45)
    b.add_box((hx, 3.40, hz - 0.04), (breast_w - 0.06, 4.10, breast_d - 0.08), "hearth_ash", grain="x")

    # Tapered Exterior Stone Chimney Stack rising cleanly above the snow roof (Y = 5.35..7.55)
    b.add_box((hx, 6.45, hz - 0.04), (1.76, 2.20, 0.94), "alpine_stone", grain="x", bevel=0.014)
    # Exterior stone chimney cap + blackened-steel rain hood
    b.add_box((hx, 7.58, hz - 0.04), (1.92, 0.11, 1.08), "slate_tile", grain="x", bevel=0.012)
    for sx in (-0.64, 0.64):
        for sz in (-0.34, 0.34):
            b.add_box((hx + sx, 7.80, hz - 0.04 + sz), (0.05, 0.34, 0.05), "black_iron", grain="y")
    b.add_box((hx, 7.99, hz - 0.04), (1.84, 0.06, 1.00), "black_iron", grain="x", bevel=0.010)

    # 4) Sculpted 3D Stacked Alpine Stone Ashlar Relief Courses on the Front & Side Faces!
    # Continuous hearth-origin UV keeps dry-stacked fieldstone courses cohesive across relief blocks.
    stone_uv0 = Vector((hx, 0.0, hz))
    y_cur = 0.39
    course = 0
    front_z = hz - breast_d * 0.5  # ~5.52
    while y_cur < y_soffit_hearth + 0.35:
        ch = rng.uniform(0.185, 0.255)
        ym = y_cur + ch * 0.5
        if y_cur < fb_y1 - 0.04:
            x_spans = [
                (hx - breast_w * 0.5, hx - fb_w * 0.5 - 0.02),
                (hx + fb_w * 0.5 + 0.02, hx + breast_w * 0.5),
            ]
        else:
            x_spans = [(hx - breast_w * 0.5, hx + breast_w * 0.5)]
        for x0, x1 in x_spans:
            xc = x0
            first_w = rng.uniform(0.32, 0.58) if (course % 2 == 0) else rng.uniform(0.22, 0.38)
            first = True
            while xc < x1 - 0.06:
                bw = first_w if first else rng.uniform(0.32, 0.64)
                first = False
                if xc + bw > x1 - 0.08:
                    bw = x1 - xc
                depth_relief = rng.uniform(0.045, 0.082)
                b.add_box(
                    (xc + bw * 0.5, ym, front_z - depth_relief * 0.32),
                    (bw - 0.008, ch - 0.008, depth_relief),
                    "alpine_stone",
                    grain="x",
                    bevel=0.007 if y_cur < 2.90 else 0.0,
                    uv_origin=stone_uv0,
                )
                xc += bw
        z_side_max = hz + breast_d * 0.5 - 0.12  # 6.26 < 6.35 south exterior cladding
        for sx in (-1, 1):
            x_side = hx + sx * (breast_w * 0.5)
            z_cur = front_z + 0.02
            while z_cur < z_side_max - 0.06:
                sz_w = rng.uniform(0.34, 0.54)
                if z_cur + sz_w > z_side_max:
                    sz_w = z_side_max - z_cur
                d_rel = rng.uniform(0.040, 0.070)
                b.add_box(
                    (x_side + sx * d_rel * 0.25, ym, z_cur + sz_w * 0.5),
                    (d_rel, ch - 0.008, sz_w - 0.008),
                    "alpine_stone",
                    grain="z",
                    bevel=0.0,
                    uv_origin=stone_uv0,
                )
                z_cur += sz_w
        y_cur += ch
        course += 1

    # 5) Heavy Charred-Timber Mantel Beam (Y = 1.62..1.84) with Blackened-Iron Straps
    mantel_w = 2.66
    b.add_box((hx, 1.73, front_z - 0.13), (mantel_w, 0.21, 0.28), "charred_wood", grain="x", bevel=0.016)
    for sx in (-0.98, 0.98):
        b.add_box((hx + sx, 1.56, front_z - 0.10), (0.06, 0.18, 0.22), "black_iron", grain="y")
        b.add_box((hx + sx, 1.73, front_z - 0.275), (0.055, 0.215, 0.020), "black_iron", grain="y")

    # 6) Deepened Blackened-Steel Firebox Surround, Soot-Dark Refractory Liner & Wrought-Iron Grate
    b.add_box((hx, fb_y1 + 0.022, front_z - 0.02), (fb_w + 0.10, 0.055, 0.12), "black_iron", grain="x", bevel=0.004)
    for sx in (-1, 1):
        b.add_box((hx + sx * (fb_w * 0.5 + 0.022), (fb_y0 + fb_y1) * 0.5, front_z - 0.02), (0.055, fb_y1 - fb_y0, 0.12), "black_iron", grain="y", bevel=0.004)
    # Deepened dark soot-blackened refractory firebox floor, back, lintel soffit & side walls (cavity depth ~0.68m)
    b.add_box((hx, fb_y0 + 0.025, hz - 0.04), (fb_w, 0.05, 0.72), "hearth_ash", grain="x")
    b.add_box((hx, (fb_y0 + fb_y1) * 0.5, hz + 0.24), (fb_w - 0.02, fb_y1 - fb_y0 + 0.02, 0.06), "hearth_ash", grain="x")
    b.add_box((hx, fb_y1 - 0.022, hz - 0.04), (fb_w - 0.02, 0.045, 0.70), "hearth_ash", grain="x")
    for sx in (-1, 1):
        b.add_box((hx + sx * (fb_w * 0.5 - 0.025), (fb_y0 + fb_y1) * 0.5, hz - 0.04), (0.05, fb_y1 - fb_y0, 0.68), "hearth_ash", grain="z")

    # Wrought-iron andiron fireplace grate (Y = 0.44..0.58)
    for gx in (-0.42, -0.21, 0.0, 0.21, 0.42):
        b.add_box((hx + gx, 0.52, hz - 0.10), (0.026, 0.026, 0.46), "black_iron", grain="z")
        b.add_box((hx + gx, 0.58, hz - 0.31), (0.026, 0.14, 0.026), "black_iron", grain="y")
    for gz in (hz - 0.27, hz + 0.06):
        b.add_box((hx, 0.50, gz), (0.96, 0.028, 0.028), "black_iron", grain="x")
    for sx in (-0.44, 0.44):
        for sz in (hz - 0.27, hz + 0.06):
            b.add_box((hx + sx, 0.46, sz), (0.032, 0.10, 0.032), "black_iron", grain="y")

    # 7) Subtle Dark Ash Mound + Low Recessed Glowing Embers + Dark Charred Split Logs!
    # Low dark ash bed heaped gently under the grate
    b.add_box((hx, 0.455, hz - 0.10), (0.98, 0.045, 0.46), "hearth_ash", grain="x", bevel=0.014)
    b.add_box((hx - 0.04, 0.475, hz - 0.08), (0.72, 0.040, 0.34), "hearth_ash", grain="x", bevel=0.014)
    # Compact deeply-tucked glowing ember coals nestled under the charred logs
    for i in range(9):
        ex = hx + rng.uniform(-0.34, 0.34)
        ez = hz - 0.10 + rng.uniform(-0.11, 0.11)
        er = rng.uniform(0.055, 0.105)
        eh = rng.uniform(0.024, 0.046)
        b.add_box((ex, 0.475 + eh * 0.35, ez), (er * 1.2, eh, er), "ember", grain="x", bevel=0.010, rot=Euler((0, rng.uniform(0, 3.14), 0), "XYZ"))
    # 7 naturally arranged dark charred birch/oak split logs over the ash & ember bed
    fire_logs = [
        (Vector((hx - 0.16, 0.57, hz - 0.08)), 0.064, 0.68, Euler((0.08, 1.44, 0.14), "XYZ"), True),
        (Vector((hx + 0.18, 0.57, hz - 0.12)), 0.062, 0.66, Euler((-0.07, 1.70, -0.10), "XYZ"), True),
        (Vector((hx + 0.01, 0.64, hz - 0.11)), 0.058, 0.64, Euler((0.16, 1.24, 0.24), "XYZ"), True),
        (Vector((hx - 0.09, 0.69, hz - 0.06)), 0.054, 0.56, Euler((-0.22, 1.92, 0.30), "XYZ"), False),
        (Vector((hx + 0.11, 0.72, hz - 0.10)), 0.055, 0.58, Euler((0.26, 1.08, -0.24), "XYZ"), True),
        (Vector((hx - 0.24, 0.61, hz - 0.16)), 0.050, 0.50, Euler((0.12, 1.56, 0.38), "XYZ"), True),
        (Vector((hx + 0.25, 0.62, hz - 0.05)), 0.052, 0.52, Euler((-0.14, 1.36, -0.32), "XYZ"), False),
    ]
    for lpos, lrad, llen, leul, lsplit in fire_logs:
        b.add_split_log(lpos, lrad, llen, leul.to_matrix(), segments=5, half_split=lsplit, bark_mat="charred_wood", wood_mat="hearth_ash")

    # 8) Tall Side Firewood Alcove (West flank of chimney: X in [-18.22, -17.02], Y = 0.39..2.52)
    # Blackened-steel alcove surround & floating dark slate top shelf (matching day target image!)
    alc_x0, alc_x1 = -18.20, -17.02
    alc_xc = (alc_x0 + alc_x1) * 0.5
    b.add_box((alc_xc, 2.54, hz - 0.06), (1.30, 0.075, 0.78), "slate_tile", grain="x", bevel=0.008)
    b.add_box((alc_x0 - 0.04, 1.46, hz - 0.06), (0.06, 2.15, 0.74), "black_iron", grain="y")
    b.add_box((alc_xc, 1.46, hz + 0.28), (1.22, 2.15, 0.04), "black_iron", grain="x")
    # Packed full of 45+ chunky stacked split birch logs (end-grain & white bark facing into room!)
    row_y = 0.45
    row_idx = 0
    while row_y < 2.38:
        log_r = rng.uniform(0.068, 0.086)
        lx = alc_x0 + 0.07 + (0.04 if row_idx % 2 == 1 else 0.0)
        while lx < alc_x1 - 0.06:
            r_cur = rng.uniform(0.066, 0.084)
            if lx + r_cur > alc_x1 - 0.03:
                break
            half_s = (rng.random() < 0.72)
            roll = rng.uniform(-0.45, 0.45) if half_s else rng.uniform(0.0, math.pi)
            if half_s and rng.random() < 0.35:
                roll += math.pi
            rot_log = Euler((rng.uniform(-0.04, 0.04), rng.uniform(-0.05, 0.05), roll), "XYZ").to_matrix()
            b.add_split_log(
                Vector((lx + r_cur * 0.5, row_y + r_cur * 0.65, hz - 0.05 + rng.uniform(-0.03, 0.03))),
                r_cur,
                0.56 + rng.uniform(-0.04, 0.04),
                rot_log,
                segments=4,
                half_split=half_s,
            )
            lx += r_cur * 1.94
        row_y += log_r * 1.66
        row_idx += 1

    # =====================================================================
    # PART B: Sculpted Freestanding Scandinavian Cast-Iron Wood Stove
    # Placed at (16.05, 0, -4.15) facing SW (yaw = -0.72 rad) on slate pad
    # =====================================================================
    s_base = Vector((STOVE_X, 0.028, STOVE_Z))
    s_rot = Euler((0.0, STOVE_YAW, 0.0), "XYZ").to_matrix()

    def sp(lx: float, ly: float, lz: float) -> Vector:
        return s_base + s_rot @ Vector((lx, ly, lz))

    # 4 tapered splayed cast-iron stove legs (Y = 0..0.24 above hearth pad)
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.add_beam(sp(sx * 0.25, 0.0, sz * 0.20), sp(sx * 0.21, 0.24, sz * 0.16), 0.046, 0.046, "black_iron", bevel=0.006)
            b.add_box(sp(sx * 0.25, 0.012, sz * 0.20), (0.068, 0.024, 0.068), "black_iron", grain="x", rot=s_rot)

    # Lower cast-iron ash-pan skirt & projecting front ash lip (Y = 0.22..0.32)
    b.add_box(sp(0.0, 0.26, 0.0), (0.60, 0.07, 0.50), "black_iron", grain="x", bevel=0.010, rot=s_rot)
    b.add_box(sp(0.0, 0.25, 0.27), (0.52, 0.038, 0.10), "black_iron", grain="x", bevel=0.008, rot=s_rot)

    # Main cast-iron firebox shell (sides, back, top, front frame around viewing window: Y = 0.30..0.94)
    # Left & right heavy cast-iron walls with vertical Nordic thermal fins
    for sx in (-1, 1):
        b.add_box(sp(sx * 0.265, 0.62, 0.0), (0.055, 0.64, 0.46), "black_iron", grain="y", bevel=0.008, rot=s_rot)
        for rz in (-0.14, -0.04, 0.06, 0.15):
            b.add_box(sp(sx * 0.298, 0.62, rz), (0.018, 0.52, 0.024), "black_iron", grain="y", rot=s_rot)
    # Back cast-iron wall + inner refractory floor
    b.add_box(sp(0.0, 0.62, -0.205), (0.56, 0.64, 0.055), "black_iron", grain="x", bevel=0.008, rot=s_rot)
    b.add_box(sp(0.0, 0.32, 0.0), (0.48, 0.05, 0.38), "hearth_ash", grain="x", rot=s_rot)
    # Stepped cast-iron crown cornice top plate (Y = 0.92..1.00)
    b.add_box(sp(0.0, 0.945, 0.0), (0.62, 0.052, 0.52), "black_iron", grain="x", bevel=0.010, rot=s_rot)
    b.add_box(sp(0.0, 0.985, 0.0), (0.52, 0.032, 0.42), "black_iron", grain="x", bevel=0.008, rot=s_rot)

    # Front cast-iron stove door surround + viewing glass + brushed-brass handle & air vent dial
    b.add_box(sp(0.0, 0.34, 0.22), (0.54, 0.08, 0.042), "black_iron", grain="x", bevel=0.006, rot=s_rot)
    b.add_box(sp(0.0, 0.89, 0.22), (0.54, 0.08, 0.042), "black_iron", grain="x", bevel=0.006, rot=s_rot)
    for sx in (-1, 1):
        b.add_box(sp(sx * 0.23, 0.615, 0.22), (0.08, 0.54, 0.042), "black_iron", grain="y", bevel=0.006, rot=s_rot)
    # Subtle glass window pane inside door
    b.add_box(sp(0.0, 0.615, 0.215), (0.38, 0.46, 0.014), "glass", grain="x", rot=s_rot)
    # Brushed-brass door latch handle & rotary draft knob
    b.add_box(sp(0.22, 0.60, 0.255), (0.024, 0.11, 0.032), "brass", grain="y", bevel=0.004, rot=s_rot)
    b.add_frustum(sp(0.0, 0.33, 0.245), 0.022, 0.020, 0.024, 8, "brass", smooth=True, axis_rot=s_rot @ Matrix.Rotation(math.pi / 2.0, 3, "X"))

    # Glowing ember bed & dark charred split logs inside the stove firebox!
    for i in range(4):
        b.add_box(
            sp(rng.uniform(-0.11, 0.11), 0.36, rng.uniform(-0.07, 0.07)),
            (0.10, 0.036, 0.09),
            "ember",
            grain="x",
            bevel=0.010,
            rot=s_rot @ Euler((0, rng.uniform(0, 3.14), 0), "XYZ").to_matrix(),
        )
    stove_logs = [
        (sp(-0.05, 0.43, 0.02), 0.040, 0.30, s_rot @ Euler((0.15, 1.35, 0.2), "XYZ").to_matrix()),
        (sp(0.06, 0.45, -0.02), 0.038, 0.28, s_rot @ Euler((-0.12, 1.85, -0.18), "XYZ").to_matrix()),
        (sp(0.00, 0.50, 0.00), 0.036, 0.27, s_rot @ Euler((0.26, 1.05, 0.30), "XYZ").to_matrix()),
    ]
    for lp, lr, ll, lrot in stove_logs:
        b.add_split_log(lp, lr, ll, lrot, segments=4, half_split=True, bark_mat="charred_wood", wood_mat="hearth_ash")

    # Matte-black vertical stove flue pipe rising cleanly into roof soffit & out through roof snow!
    y_soffit_stove = y_wing(abs(STOVE_Z))  # ~5.32m
    flue_y0 = 0.99
    flue_top = y_soffit_stove + 1.05  # rises cleanly above roof snow!
    # Cast-iron collar at stove top
    b.add_frustum((STOVE_X, flue_y0, STOVE_Z), 0.122, 0.102, 0.09, 14, "black_iron", smooth=True)
    # Main continuous matte-black flue pipe
    b.add_frustum((STOVE_X, flue_y0 + 0.06, STOVE_Z), 0.090, 0.090, flue_top - flue_y0, 14, "black_iron", smooth=True)
    # Heavy ceiling trim collar escutcheon right where flue pierces the sloped cedar soffit
    b.add_frustum((STOVE_X, y_soffit_stove - 0.08, STOVE_Z), 0.175, 0.165, 0.12, 14, "black_iron", smooth=True)
    # Exterior rain-cap hood above the roof snow
    b.add_frustum((STOVE_X, flue_top + 0.10, STOVE_Z), 0.19, 0.04, 0.10, 12, "black_iron", smooth=True)
    for k in range(3):
        ang = 2.0 * math.pi * k / 3.0
        b.add_box((STOVE_X + math.cos(ang) * 0.085, flue_top + 0.05, STOVE_Z + math.sin(ang) * 0.085), (0.018, 0.12, 0.018), "black_iron", grain="y")

    # Small matte-black wrought-iron firewood cradle beside the stove with 6 split birch logs
    cradle_c = sp(-0.48, 0.0, -0.22)
    b.add_box(cradle_c + Vector((0, 0.025, 0)), (0.36, 0.025, 0.34), "black_iron", grain="x", rot=s_rot)
    for sx in (-0.17, 0.17):
        b.add_box(cradle_c + s_rot @ Vector((sx, 0.18, 0.0)), (0.022, 0.34, 0.32), "black_iron", grain="y", rot=s_rot)
    for idx, (ox, oy) in enumerate(((-0.08, 0.07), (0.0, 0.07), (0.08, 0.07), (-0.05, 0.16), (0.05, 0.16), (0.0, 0.24))):
        b.add_split_log(
            cradle_c + s_rot @ Vector((ox, oy, 0.0)),
            0.044,
            0.34,
            s_rot @ Euler((0.0, 0.0, idx * 0.6), "XYZ").to_matrix(),
            segments=4,
            half_split=(idx % 2 == 0),
        )

    return b.finalize()


# ---------------------------------------------------------------------------
# 10, 12, 13. Cross-Gable Roof Skin Builder (Soffit, Charred Outer Shakes, Thick Snow)
# ---------------------------------------------------------------------------
def _add_cross_gable_skin(
    b: PartBuilder,
    y_offset: float,
    thickness: float,
    mat_main: str,
    mat_trim: str,
    mode: str,
) -> None:
    """Exact watertight steep Nordic cross-gable roof (mode: 'soffit', 'outer', 'snow')."""
    xv_e = x_valley(ROOF_Z_EAVE)  # ~6.246m

    # 1) East & West Main Wing Slopes meeting central cathedral gable cleanly along |x| = x_valley(|z|)
    for sz in (-1, 1):
        z_e = sz * ROOF_Z_EAVE
        y0 = RIDGE_Y + y_offset
        ye = y_wing(ROOF_Z_EAVE) + y_offset
        # West Wing (X from ROOF_X0 to valley: x=0 at ridge, x=-xv_e at eave)
        b.add_quad_slab(
            Vector((ROOF_X0, y0, 0.0)),
            Vector((0.0, y0, 0.0)),
            Vector((-xv_e, ye, z_e)),
            Vector((ROOF_X0, ye, z_e)),
            thickness,
            mat_main,
            grain_dir=Vector((1, 0, 0)),
        )
        # East Wing (X from valley to ROOF_X1: x=0 at ridge, x=+xv_e at eave)
        b.add_quad_slab(
            Vector((0.0, y0, 0.0)),
            Vector((ROOF_X1, y0, 0.0)),
            Vector((ROOF_X1, ye, z_e)),
            Vector((xv_e, ye, z_e)),
            thickness,
            mat_main,
            grain_dir=Vector((1, 0, 0)),
        )

    # 2) Central N-S Cathedral Gable Slopes (from ridge x=0 down to diagonal valleys)
    for sx in (-1, 1):
        for sz in (-1, 1):
            y0 = RIDGE_Y + y_offset
            ye = y_nave(xv_e) + y_offset
            # Triangle/quad from (0, y0, 0) -> (0, y0, sz*NAVE_Z_EAVE) -> (sx*xv_e, ye, sz*ROOF_Z_EAVE)
            # Split cleanly with an inner point at (0, y0, sz*0.02) -> wait: use add_quad_slab with slight cap!
            # Better: split into a crisp quad from z=0 to z=sz*NAVE_Z_EAVE using exact triangle slab!
            p_a = Vector((0.0, y0, 0.0))
            p_b = Vector((0.0, y0, sz * NAVE_Z_EAVE))
            p_c = Vector((sx * xv_e, ye, sz * ROOF_Z_EAVE))
            # For soffit/outer/snow, ensure slab extrudes downward (-n):
            e1 = p_b - p_a
            e2 = p_c - p_a
            n = e1.cross(e2).normalized()
            if n.y < 0:
                p_b, p_c = p_c, p_b
            b.add_tri_slab(p_a - Vector((0, thickness * 0.5, 0)), p_b - Vector((0, thickness * 0.5, 0)), p_c - Vector((0, thickness * 0.5, 0)), thickness, mat_main, grain_dir=Vector((0, 0, 1)))

    if mode == "soffit":
        # Deep overhanging charred-wood/cedar eave fascia & gable bargeboards
        ye_f = y_wing(ROOF_Z_EAVE) - 0.06
        for sz in (-1, 1):
            b.add_box(((ROOF_X0 - xv_e) * 0.5, ye_f, sz * ROOF_Z_EAVE), (abs(ROOF_X0 + xv_e), 0.24, 0.07), mat_trim, grain="x", bevel=0.008)
            b.add_box(((xv_e + ROOF_X1) * 0.5, ye_f, sz * ROOF_Z_EAVE), (ROOF_X1 - xv_e, 0.24, 0.07), mat_trim, grain="x", bevel=0.008)
            for sx in (-1, 1):
                b.add_beam(
                    Vector((0.0, RIDGE_Y + 0.06, sz * NAVE_Z_EAVE)),
                    Vector((sx * xv_e, y_nave(xv_e) + 0.02, sz * ROOF_Z_EAVE)),
                    0.08, 0.26, mat_trim, bevel=0.010,
                )
        for x_end in (ROOF_X0, ROOF_X1):
            for sz in (-1, 1):
                b.add_beam(
                    Vector((x_end, RIDGE_Y + 0.06, 0.0)),
                    Vector((x_end, y_wing(ROOF_Z_EAVE) + 0.02, sz * ROOF_Z_EAVE)),
                    0.08, 0.26, mat_trim, bevel=0.010,
                )
    elif mode == "outer":
        # Charred-wood ridge caps (E-W main ridge + N-S cathedral ridge)
        b.add_box(((ROOF_X0 + ROOF_X1) * 0.5, RIDGE_Y + y_offset + 0.06, 0.0), (ROOF_X1 - ROOF_X0 + 0.16, 0.15, 0.24), mat_trim, grain="x", bevel=0.014)
        b.add_box((0.0, RIDGE_Y + y_offset + 0.06, 0.0), (0.24, 0.15, 2.0 * NAVE_Z_EAVE + 0.16), mat_trim, grain="z", bevel=0.014)
        # Blackened-iron valley flashings
        for sx in (-1, 1):
            for sz in (-1, 1):
                b.add_beam(
                    Vector((0.0, RIDGE_Y + y_offset + 0.04, 0.0)),
                    Vector((sx * xv_e, y_wing(ROOF_Z_EAVE) + y_offset + 0.04, sz * ROOF_Z_EAVE)),
                    0.14, 0.06, "black_iron", bevel=0.006,
                )
        # Stepped charred shake shadow courses along wings
        for k in range(5):
            z_step = 1.15 + k * 1.35
            if z_step >= ROOF_Z_EAVE - 0.3:
                break
            ys = y_wing(z_step) + y_offset + 0.02
            xv = x_valley(z_step)
            for sz in (-1, 1):
                b.add_box(((ROOF_X0 - xv) * 0.5, ys, sz * z_step), (abs(ROOF_X0 + xv), 0.032, 0.09), mat_main, grain="x")
                b.add_box(((xv + ROOF_X1) * 0.5, ys, sz * z_step), (ROOF_X1 - xv, 0.032, 0.09), mat_main, grain="x")


def build_roof_soffit(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofSoffit", matlib)
    _add_cross_gable_skin(b, y_offset=0.04, thickness=0.07, mat_main="nordic_cedar", mat_trim="charred_wood", mode="soffit")

    # Tongue-and-groove pale-cedar ceiling batten strips for tactile architectural texture
    for k in range(6):
        az = 1.05 + k * 1.12
        if az > ROOF_Z_EAVE - 0.35:
            break
        yb = y_wing(az) - 0.025
        xv = x_valley(az)
        for sz in (-1, 1):
            b.add_box(((ROOF_X0 - xv) * 0.5, yb, sz * az), (abs(ROOF_X0 + xv) - 0.12, 0.032, 0.048), "nordic_cedar", grain="x")
            b.add_box(((xv + ROOF_X1) * 0.5, yb, sz * az), (ROOF_X1 - xv - 0.12, 0.032, 0.048), "nordic_cedar", grain="x")

    # Warm linear LED ridge coves (halo) along both E-W & N-S ridges + subtle eave wash coves!
    b.add_box(((ROOF_X0 + ROOF_X1) * 0.5, RIDGE_Y - 0.04, 0.0), (ROOF_X1 - ROOF_X0 - 1.2, 0.028, 0.09), "halo", grain="x")
    b.add_box((0.0, RIDGE_Y - 0.04, 0.0), (0.09, 0.028, 2.0 * COL_Z_S - 0.6), "halo", grain="z")
    # Warm perimeter cove LED strips tucked along the north & south eave soffit pockets (matching day target!)
    for sz in (-1, 1):
        z_cove = sz * (abs(COL_Z_N) - 0.14)
        y_cove = y_wing(abs(z_cove)) - 0.05
        b.add_box(((-28.8 - NAVE_X - 0.4) * 0.5, y_cove, z_cove), (25.5, 0.024, 0.045), "halo", grain="x")
        b.add_box(((NAVE_X + 0.4 + 16.6) * 0.5, y_cove, z_cove), (13.3, 0.024, 0.045), "halo", grain="x")

    return b.finalize()


def build_roof_outer(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofOuter", matlib)
    _add_cross_gable_skin(b, y_offset=0.16, thickness=0.11, mat_main="charred_wood", mat_trim="charred_wood", mode="outer")
    return b.finalize()


def build_roof_snow(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofSnow", matlib)
    rng = random.Random(31415)
    xv_e = x_valley(ROOF_Z_EAVE)

    # Thick sculpted snow blanket resting seamlessly on top of the charred-wood roof skin (Y_offset = 0.40, thickness = 0.24)
    _add_cross_gable_skin(b, y_offset=0.40, thickness=0.24, mat_main="fresh_snow", mat_trim="fresh_snow", mode="snow")

    # Sculpted overhanging puffy snow-drift pillows along North & South eaves!
    ye_snow = y_wing(ROOF_Z_EAVE) + 0.24
    for sz in (-1, 1):
        # West wing eave snow cornice
        w_span = abs(ROOF_X0 + xv_e)
        n_w = 10
        for i in range(n_w):
            x0 = ROOF_X0 - 0.06 + i * (w_span / n_w)
            xc = x0 + (w_span / n_w) * 0.5
            h_s = 0.22 + 0.08 * math.sin(i * 0.9 + sz) + rng.uniform(0.0, 0.05)
            b.add_box(
                (xc, ye_snow, sz * (ROOF_Z_EAVE + 0.06)),
                (w_span / n_w + 0.08, h_s, 0.42),
                "fresh_snow",
                grain="x",
                bevel=0.065,
                smooth=True,
            )
        # East wing eave snow cornice
        e_span = ROOF_X1 - xv_e
        n_e = 6
        for i in range(n_e):
            x0 = xv_e + i * (e_span / n_e)
            xc = x0 + (e_span / n_e) * 0.5
            h_s = 0.22 + 0.08 * math.cos(i * 1.1 + sz) + rng.uniform(0.0, 0.05)
            b.add_box(
                (xc, ye_snow, sz * (ROOF_Z_EAVE + 0.06)),
                (e_span / n_e + 0.08, h_s, 0.42),
                "fresh_snow",
                grain="x",
                bevel=0.065,
                smooth=True,
            )
        # Central nave cathedral gable overhanging snow ridges
        for sx in (-1, 1):
            for k in range(5):
                t0 = k / 5.0
                t1 = (k + 1) / 5.0
                p0 = Vector((sx * xv_e * t0, y_nave(xv_e * t0) + 0.30, sz * (NAVE_Z_EAVE - 0.05 * t0)))
                p1 = Vector((sx * xv_e * t1, y_nave(xv_e * t1) + 0.30, sz * (NAVE_Z_EAVE - 0.05 * t1)))
                b.add_beam(p0, p1, 0.38, 0.24 + rng.uniform(0.0, 0.06), "fresh_snow", bevel=0.06, smooth=True)

    # Rounded snow ridge blanket running along the E-W & N-S peaks
    b.add_box(((ROOF_X0 + ROOF_X1) * 0.5, RIDGE_Y + 0.34, 0.0), (ROOF_X1 - ROOF_X0 + 0.24, 0.22, 0.62), "fresh_snow", grain="x", bevel=0.06, smooth=True)
    b.add_box((0.0, RIDGE_Y + 0.34, 0.0), (0.62, 0.22, 2.0 * NAVE_Z_EAVE + 0.24), "fresh_snow", grain="z", bevel=0.06, smooth=True)

    # Gentle snow-drift mounds on the mid-roof slopes for organic Nordic silhouette
    for sx_pos in (-24.5, -17.0, -9.5, 9.5, 14.5):
        for sz in (-1, 1):
            zm = sz * 3.8
            ym = y_wing(3.8) + 0.36
            rot_s = Euler((sz * math.atan(WING_SLOPE), 0.0, 0.0), "XYZ").to_matrix()
            b.add_box((sx_pos, ym, zm), (3.8, 0.16, 2.2), "fresh_snow", grain="x", bevel=0.055, rot=rot_s, smooth=True)

    return b.finalize()


# ---------------------------------------------------------------------------
# 11. SM_RoofTrusses — Heavy pale-cedar A-frame trusses + blackened-iron gusset plates & bolts
# ---------------------------------------------------------------------------
def _add_star_gusset(b: PartBuilder, center: Vector, axis_in_plane: str, width: float = 0.68, height: float = 0.44, thickness: float = 0.29) -> None:
    """Signature Nordic blackened-iron star/fan center gusset plate with proud bolt heads!"""
    if axis_in_plane == "x":
        b.add_box(center, (width, 0.28, thickness), "black_iron", grain="x", bevel=0.0)
        b.add_box(center + Vector((0, 0.16, 0)), (0.28, height, thickness), "black_iron", grain="y", bevel=0.0)
        for sx in (-1, 1):
            b.add_beam(
                center + Vector((sx * 0.08, 0.04, 0)),
                center + Vector((sx * 0.42, 0.34, 0)),
                thickness - 0.01, 0.18, "black_iron", bevel=0.0,
            )
            for sz in (-1, 1):
                for bx, by in ((sx * 0.24, -0.05), (sx * 0.28, 0.20), (0.0, 0.26)):
                    b.add_box(center + Vector((bx, by, sz * (thickness * 0.5 + 0.010))), (0.028, 0.028, 0.018), "black_iron", grain="x")
    else:
        b.add_box(center, (thickness, 0.28, width), "black_iron", grain="z", bevel=0.0)
        b.add_box(center + Vector((0, 0.16, 0)), (thickness, height, 0.28), "black_iron", grain="y", bevel=0.0)
        for sz in (-1, 1):
            b.add_beam(
                center + Vector((0, 0.04, sz * 0.08)),
                center + Vector((0, 0.34, sz * 0.44)),
                thickness - 0.01, 0.18, "black_iron", bevel=0.0,
            )
            for sx in (-1, 1):
                for bz, by in ((sz * 0.24, -0.05), (sz * 0.28, 0.20), (0.0, 0.26)):
                    b.add_box(center + Vector((sx * (thickness * 0.5 + 0.010), by, bz)), (0.018, 0.028, 0.028), "black_iron", grain="z")


def _add_eave_gusset(b: PartBuilder, corner: Vector, dir_inward: Vector, dir_rafter: Vector, thickness: float = 0.28) -> None:
    """Blackened-iron V-gusset collar plate at truss eave corners with bolt heads."""
    p_in = corner + dir_inward.normalized() * 0.48
    p_up = corner + dir_rafter.normalized() * 0.54
    b.add_beam(corner, p_in, thickness, 0.24, "black_iron", bevel=0.0)
    b.add_beam(corner, p_up, thickness, 0.22, "black_iron", bevel=0.0)
    # Bolt heads protruding slightly
    side = dir_inward.cross(dir_rafter)
    if side.length > 1e-4:
        side.normalize()
        for sgn in (-1, 1):
            for pt in (corner.lerp(p_in, 0.65), corner.lerp(p_up, 0.65)):
                b.add_box(pt + side * sgn * (thickness * 0.5 + 0.010), (0.026, 0.026, 0.026), "black_iron", grain="x")


def build_roof_trusses(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofTrusses", matlib)
    xv_e = x_valley(ROOF_Z_EAVE)

    # 1) Perimeter Wall-Plate Beams along Z = +-6.20 (Y = 4.24m)
    for sz in (-1, 1):
        z = sz * abs(COL_Z_N)
        b.add_box(((-29.3 - NAVE_X) * 0.5, Y_WALL_PLATE, z), (26.45, 0.26, 0.24), "timber_beam", grain="x", bevel=0.012)
        b.add_box(((NAVE_X + 17.1) * 0.5, Y_WALL_PLATE, z), (14.25, 0.26, 0.24), "timber_beam", grain="x", bevel=0.012)

    # 2) Central Nave Heavy Longitudinal Beams along X = +-2.85 (Y = 5.42m)
    y_nave_beam = y_nave(NAVE_X) - 0.13  # 5.424m
    for sx in (-1, 1):
        b.add_box((sx * NAVE_X, y_nave_beam, 0.0), (0.28, 0.30, 15.2), "timber_beam", grain="z", bevel=0.014)
        # Subtle recessed warm linear LED channel on nave beam underside
        b.add_box((sx * NAVE_X, y_nave_beam - 0.156, 0.0), (0.056, 0.018, 13.6), "black_iron", grain="z")
        b.add_box((sx * NAVE_X, y_nave_beam - 0.168, 0.0), (0.028, 0.012, 13.4), "lamp", grain="z")

    # 3) Continuous E-W & N-S Ridge Beams
    b.add_box(((ROOF_X0 + ROOF_X1) * 0.5, RIDGE_Y - 0.16, 0.0), (ROOF_X1 - ROOF_X0, 0.28, 0.22), "timber_beam", grain="x", bevel=0.012)
    b.add_box((0.0, RIDGE_Y - 0.16, 0.0), (0.22, 0.28, 2.0 * NAVE_Z_EAVE), "timber_beam", grain="z", bevel=0.012)

    # 4) Four Heavy Diagonal Valley Beams radiating from (0, RIDGE_Y, 0) to (+-xv_e, eave, +-ROOF_Z_EAVE)
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.add_beam(
                Vector((0.0, RIDGE_Y - 0.12, 0.0)),
                Vector((sx * xv_e, y_wing(ROOF_Z_EAVE) - 0.10, sz * ROOF_Z_EAVE)),
                0.22, 0.26, "timber_beam", bevel=0.012,
            )

    # 5) HERO Central Nave Cathedral King-Post Trusses (Z = -6.2, -2.0, 1.0, 6.2)
    y_tie_nave = 4.92
    for zt in (-6.2, -2.0, 1.0, 6.2):
        # Horizontal tie beam spanning between nave beams (X in [-3.0, +3.0])
        b.add_box((0.0, y_tie_nave, zt), (2.0 * NAVE_X + 0.14, 0.26, 0.24), "timber_beam", grain="x", bevel=0.014)
        # Warm indirect halo strip along tie beam underside
        b.add_box((0.0, y_tie_nave - 0.138, zt), (5.10, 0.016, 0.032), "halo", grain="x")
        # Vertical king post
        kp_h = RIDGE_Y - 0.12 - y_tie_nave
        b.add_box((0.0, y_tie_nave + kp_h * 0.5, zt), (0.22, kp_h, 0.22), "timber_beam", grain="y", bevel=0.012)
        # Principal sloped rafters + diagonal struts
        for sx in (-1, 1):
            p_peak = Vector((0.0, RIDGE_Y - 0.10, zt))
            p_eave = Vector((sx * (NAVE_X + 0.15), y_nave(NAVE_X + 0.15) - 0.10, zt))
            b.add_beam(p_peak, p_eave, 0.20, 0.24, "timber_beam", bevel=0.012)
            # Diagonal strut from tie center up to mid-rafter
            p_mid = Vector((sx * 1.55, y_nave(1.55) - 0.14, zt))
            b.add_beam(Vector((0.0, y_tie_nave + 0.08, zt)), p_mid, 0.15, 0.18, "timber_beam", bevel=0.010)
            # Blackened-iron V-gusset at tie/column eave end
            _add_eave_gusset(
                b,
                Vector((sx * NAVE_X, y_tie_nave, zt)),
                Vector((-sx, 0, 0)),
                Vector((-sx * 0.8, 0.6, 0)),
                thickness=0.28,
            )
            # Small iron T-strap where strut meets rafter
            b.add_box(p_mid, (0.24, 0.22, 0.24), "black_iron", grain="x")
        # Signature blackened-iron star gusset plate at king-post base!
        _add_star_gusset(b, Vector((0.0, y_tie_nave, zt)), "x", width=0.72, height=0.46, thickness=0.28)
        # Peak blackened-iron collar plate
        b.add_box((0.0, RIDGE_Y - 0.24, zt), (0.34, 0.34, 0.27), "black_iron", grain="x", bevel=0.005)

    # 6) HERO Transverse Wing A-Frame King-Post Trusses at every wing column bay!
    for x in COL_XS:
        if abs(x) < 4.0:
            continue
        # Horizontal tie beam spanning North-South across wing at Y = 4.24m (bottom = 4.11m > 3.95m!)
        b.add_box((x, Y_WALL_PLATE, 0.0), (0.24, 0.26, 12.6), "timber_beam", grain="z", bevel=0.012)
        # Warm linear LED task/cove channel tucked cleanly under tie beam
        b.add_box((x, Y_WALL_PLATE - 0.136, 0.0), (0.050, 0.018, 11.4), "black_iron", grain="z")
        b.add_box((x, Y_WALL_PLATE - 0.148, 0.0), (0.024, 0.012, 11.2), "lamp", grain="z")
        # Vertical king post from tie beam up to ridge (Y = 4.24..7.03m)
        kp_h = RIDGE_Y - 0.12 - Y_WALL_PLATE
        b.add_box((x, Y_WALL_PLATE + kp_h * 0.5, 0.0), (0.20, kp_h, 0.22), "timber_beam", grain="y", bevel=0.0)
        # Principal sloped rafters + twin diagonal web struts + iron gussets!
        for sz in (-1, 1):
            p_peak = Vector((x, RIDGE_Y - 0.16, 0.0))
            p_eave = Vector((x, y_wing(ROOF_Z_EAVE) - 0.14, sz * ROOF_Z_EAVE))
            b.add_beam(p_peak, p_eave, 0.20, 0.28, "timber_beam", bevel=0.0)
            # Inner web strut (from king post base up to |z| = 2.65)
            p_mid1 = Vector((x, y_wing(2.65) - 0.18, sz * 2.65))
            b.add_beam(Vector((x, Y_WALL_PLATE + 0.08, 0.0)), p_mid1, 0.14, 0.16, "timber_beam", bevel=0.0)
            # Outer web strut (from |z| = 2.65 on tie beam up to |z| = 4.45 on rafter)
            b.add_beam(Vector((x, Y_WALL_PLATE + 0.08, sz * 2.65)), Vector((x, y_wing(4.45) - 0.18, sz * 4.45)), 0.12, 0.14, "timber_beam", bevel=0.0)
            # Blackened-iron V-gusset at eave column head
            _add_eave_gusset(
                b,
                Vector((x, Y_WALL_PLATE, sz * abs(COL_Z_N))),
                Vector((0, 0, -sz)),
                Vector((0, WING_SLOPE, -sz)),
                thickness=0.28,
            )
            # Iron T-plate wrapping cleanly around the rafter/strut joint
            b.add_box(p_mid1, (0.22, 0.22, 0.24), "black_iron", grain="z")
        # Signature blackened-iron star gusset at wing king-post base!
        _add_star_gusset(b, Vector((x, Y_WALL_PLATE, 0.0)), "z", width=0.76, height=0.46, thickness=0.28)
        b.add_box((x, RIDGE_Y - 0.24, 0.0), (0.26, 0.34, 0.34), "black_iron", grain="z")

    # 7) Longitudinal Wing Purlins + Secondary Exposed Rafters
    for sz in (-1, 1):
        yp = y_wing(3.4) - 0.16
        xv_p = x_valley(3.4)
        b.add_box(((ROOF_X0 - xv_p) * 0.5, yp, sz * 3.4), (abs(ROOF_X0 + xv_p), 0.18, 0.16), "timber_beam", grain="x")
        b.add_box(((xv_p + ROOF_X1) * 0.5, yp, sz * 3.4), (ROOF_X1 - xv_p, 0.18, 0.16), "timber_beam", grain="x")

    # Exposed nave secondary rafters
    for zr in (-7.2, -5.0, -3.6, -0.5, 2.5, 4.2, 7.2):
        az = abs(zr)
        xr_end = x_valley(az) - 0.14
        if xr_end < 0.4:
            continue
        for sx in (-1, 1):
            b.add_beam(
                Vector((0.0, RIDGE_Y - 0.08, zr)),
                Vector((sx * xr_end, y_nave(xr_end) - 0.08, zr)),
                0.095, 0.145, "timber_beam", bevel=0.0,
            )

    # Exposed wing secondary rafters (clipped cleanly outside diagonal valleys!)
    wing_rafter_xs = [round(-27.8 + i * 1.55, 2) for i in range(30) if -27.8 + i * 1.55 <= 16.0]
    for rx in wing_rafter_xs:
        if any(abs(rx - cx) < 0.45 for cx in COL_XS):
            continue
        ax = abs(rx)
        if ax < 0.8:
            continue
        z_end = min(ROOF_Z_EAVE, z_valley(ax) - 0.16)
        if z_end < 0.65:
            continue
        for sz in (-1, 1):
            b.add_beam(
                Vector((rx, RIDGE_Y - 0.08, 0.0)),
                Vector((rx, y_wing(z_end) - 0.08, sz * z_end)),
                0.085, 0.140, "timber_beam", bevel=0.0,
            )

    return b.finalize()


# ---------------------------------------------------------------------------
# 14. SM_Lanterns — Matte-black iron & frosted-opal-glass Nordic architectural pendants
# ---------------------------------------------------------------------------
def _add_nordic_pendant(
    b: PartBuilder,
    x: float,
    z: float,
    y_bot: float,
    radius: float,
    height: float,
) -> None:
    y_top = y_bot + height
    y_ceil = roof_soffit_y(x, z) - 0.02

    # Matte-black ceiling canopy rose + slender black suspension rod/cord
    cord_h = max(0.20, y_ceil - (y_top + 0.04))
    b.add_frustum((x, y_top + 0.04, z), 0.009, 0.009, cord_h, 6, "black_iron", smooth=True)
    b.add_frustum((x, y_ceil - 0.045, z), 0.058, 0.068, 0.048, 8, "black_iron", smooth=True)

    # Stepped matte-black iron socket cap + subtle brushed-brass collar ring (matches both target images!)
    cap_prof = [
        (radius * 0.42, y_top - 0.015),
        (radius * 0.36, y_top + 0.025),
        (radius * 0.22, y_top + 0.065),
    ]
    b.add_lathe((x, 0.0, z), cap_prof, 10, "black_iron", smooth=True, cap_bottom=False, cap_top=True)
    b.add_frustum((x, y_top - 0.024, z), radius * 0.44, radius * 0.42, 0.014, 10, "brass", smooth=True)

    # Sculpted bell-shaped frosted-opal-glass shade (smooth glowing diffuser)
    shade_prof = [
        (radius * 0.94, y_bot),
        (radius * 1.00, y_bot + height * 0.16),
        (radius * 0.94, y_bot + height * 0.42),
        (radius * 0.74, y_bot + height * 0.72),
        (radius * 0.42, y_top - 0.012),
    ]
    b.add_lathe((x, 0.0, z), shade_prof, 12, "opal_glass", smooth=True, cap_bottom=True, cap_top=False)
    # Crisp thin matte-black bottom rim accent ring
    b.add_frustum((x, y_bot - 0.004, z), radius * 0.95, radius * 0.96, 0.012, 12, "black_iron", smooth=True, cap_bottom=False, cap_top=False)
    # Warm glowing bulb core visible from underneath
    b.add_frustum((x, y_bot + height * 0.24, z), 0.036, 0.030, 0.078, 8, "lamp", smooth=True)


def build_lanterns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Lanterns", matlib)
    # 12 desk station pendants
    for x, z in DESK_SLOTS:
        _add_nordic_pendant(b, x, z, y_bot=2.96, radius=0.165, height=0.24)
    # 4 cathedral nave pendants flanking the central aisle (100% clear of room_sign_1/2 at (+-3.15, 2.42, -0.5)!)
    for x, z in ((-1.85, -3.60), (1.85, -3.60), (-1.85, 2.40), (1.85, 2.40)):
        _add_nordic_pendant(b, x, z, y_bot=3.36, radius=0.205, height=0.29)
    # 2 warm lounge focal pendants over Fireside Lounge & East Pine Nook coffee tables
    _add_nordic_pendant(b, -15.50, -0.35, y_bot=3.12, radius=0.225, height=0.31)
    _add_nordic_pendant(b, 14.05, -1.85, y_bot=3.08, radius=0.195, height=0.27)
    return b.finalize()


# ---------------------------------------------------------------------------
# 15. SM_BoardFrame — Nordic Cedar, Stone & Iron Operations Board at (0.0, 0, -3.50)
# ---------------------------------------------------------------------------
def build_board_frame(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_BoardFrame", matlib)
    cx, cz = 0.0, -3.50
    w_tot, d_tot = 2.52, 0.42

    # Alpine stone footing pad + illuminated plinth reveal + brass trim
    b.add_box((cx, 0.06, cz), (w_tot + 0.18, 0.12, d_tot + 0.16), "alpine_stone", grain="x", bevel=0.014)
    b.add_box((cx, 0.165, cz), (w_tot - 0.06, 0.09, d_tot - 0.08), "halo", grain="x")
    b.add_box((cx, 0.225, cz), (w_tot + 0.06, 0.032, d_tot + 0.06), "black_iron", grain="x", bevel=0.005)

    # Lower charred-wood dado plinth + honed slate shelf
    b.add_box((cx, 0.48, cz), (w_tot + 0.02, 0.48, d_tot), "charred_wood", grain="x", bevel=0.014)
    b.add_box((cx, 0.735, cz), (w_tot + 0.08, 0.036, d_tot + 0.06), "slate_tile", grain="x", bevel=0.006)

    # Main Nordic structural-oak monolith surround + blackened-iron corner brackets
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.19, 1.48, cz), (0.14, 1.46, d_tot - 0.04), "timber_beam", grain="y", bevel=0.012)
        b.add_box((cx + sx * 1.24, 2.20, cz), (0.06, 0.18, d_tot + 0.08), "black_iron", grain="y")
    b.add_box((cx, 2.20, cz), (w_tot + 0.12, 0.16, d_tot + 0.06), "timber_beam", grain="x", bevel=0.014)

    # Crisp brushed-brass inner bezel framing the 2.24m x 1.36m board face + top grazing light
    b.add_box((cx, 2.11, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    b.add_box((cx, 0.765, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.125, 1.44, cz + 0.155), (0.026, 1.35, 0.045), "brass", grain="y", bevel=0.003)
    b.add_box((cx, 2.085, cz + 0.135), (2.18, 0.016, 0.026), "halo", grain="x")
    b.add_box((cx, 1.44, cz + 0.02), (2.24, 1.36, 0.18), "ink", grain="x")

    # Refined vertical slatted natural-oak back facing the North lake window
    for i in range(15):
        sx = cx - 1.05 + i * 0.15
        b.add_box((sx, 1.44, cz - 0.145), (0.058, 1.34, 0.048), "timber_beam", grain="y", bevel=0.005)

    return b.finalize()


# ---------------------------------------------------------------------------
# 16. SM_RackConsole — Nordic Cedar, Slate & Black-Iron Server Console at (5.6, 0, 5.85)
# ---------------------------------------------------------------------------
def build_rack_console(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RackConsole", matlib)
    cx, cz = 5.60, 5.85
    w, h, d = 2.46, 2.18, 0.72

    b.add_box((cx, 0.06, cz), (w + 0.10, 0.12, d + 0.08), "alpine_stone", grain="x", bevel=0.010)
    b.add_box((cx, 0.14, cz), (w + 0.02, 0.04, d + 0.02), "black_iron", grain="x", bevel=0.004)
    for sx in (-1, 1):
        b.add_box((cx + sx * (w * 0.5 - 0.05), h * 0.5 + 0.06, cz), (0.10, h - 0.16, d), "charred_wood", grain="y", bevel=0.010)
    b.add_box((cx, h, cz), (w + 0.12, 0.09, d + 0.08), "charred_wood", grain="x", bevel=0.010)
    b.add_box((cx, h + 0.052, cz), (w - 0.06, 0.024, d - 0.06), "slate_tile", grain="x", bevel=0.005)
    b.add_box((cx, h * 0.5 + 0.06, cz + d * 0.5 - 0.04), (w - 0.16, h - 0.20, 0.06), "walnut", grain="x")
    b.add_box((cx, h * 0.5 + 0.06, cz + 0.04), (w - 0.22, h - 0.26, d - 0.18), "ink", grain="x")

    for bay in (-1, 0, 1):
        bx = cx + bay * 0.72
        for sx in (-1, 1):
            b.add_box((bx + sx * 0.33, h * 0.5 + 0.06, cz - d * 0.5 + 0.05), (0.024, h - 0.30, 0.04), "brass", grain="y")
        for u in range(7):
            uy = 0.34 + u * 0.25
            b.add_box((bx, uy, cz - d * 0.5 + 0.07), (0.62, 0.18, 0.06), "black_iron", grain="x", bevel=0.005)
            mat_led = "lamp" if (u + bay) % 3 == 0 else "halo"
            b.add_box((bx - 0.22, uy + 0.04, cz - d * 0.5 + 0.036), (0.09, 0.014, 0.012), mat_led, grain="x")
            b.add_box((bx + 0.08, uy - 0.03, cz - d * 0.5 + 0.036), (0.34, 0.022, 0.014), "timber_beam", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 17. SM_LiftTotem — Nordic Stone, Oak & Brass Lift Directory Totem at (2.35, 0, 5.25)
# ---------------------------------------------------------------------------
def build_lift_totem(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_LiftTotem", matlib)
    cx, cz = 2.35, 5.25

    b.add_box((cx, 0.08, cz), (0.76, 0.16, 0.48), "alpine_stone", grain="x", bevel=0.014)
    b.add_box((cx, 0.24, cz), (0.66, 0.18, 0.40), "alpine_stone", grain="x", bevel=0.012)
    b.add_box((cx, 0.35, cz), (0.62, 0.038, 0.36), "black_iron", grain="x", bevel=0.005)
    b.add_box((cx, 1.24, cz), (0.58, 1.75, 0.30), "timber_beam", grain="y", bevel=0.016)
    for sx in (-1, 1):
        for rz in (-0.07, 0.0, 0.07):
            b.add_box((cx + sx * 0.30, 1.24, cz + rz), (0.028, 1.62, 0.032), "charred_wood", grain="y", bevel=0.004)
    b.add_box((cx, 2.135, cz), (0.62, 0.035, 0.34), "black_iron", grain="x", bevel=0.005)
    b.add_box((cx, 2.18, cz), (0.54, 0.06, 0.28), "slate_tile", grain="x", bevel=0.010)
    b.add_box((cx, 1.53, cz - 0.148), (0.38, 0.62, 0.03), "brass", grain="x", bevel=0.004)
    b.add_box((cx, 1.53, cz - 0.158), (0.33, 0.56, 0.018), "ink", grain="x")
    b.add_box((cx, 1.12, cz - 0.152), (0.34, 0.022, 0.016), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 18. SM_SettingsTotem — Matching Nordic Settings Totem at (-1.75, 0, 6.20)
# ---------------------------------------------------------------------------
def build_settings_totem(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_SettingsTotem", matlib)
    cx, cz = -1.75, 6.20

    # Stepped alpine stone footing + blackened-iron collar
    b.add_box((cx, 0.08, cz), (0.86, 0.16, 0.38), "alpine_stone", grain="x", bevel=0.014)
    b.add_box((cx, 0.19, cz), (0.80, 0.06, 0.30), "slate_tile", grain="x", bevel=0.008)
    # Chamfered natural-oak monolith (Y = 0.22..1.94)
    b.add_box((cx, 1.08, cz), (0.76, 1.72, 0.20), "timber_beam", grain="y", bevel=0.014)
    # Side blackened-iron accent bars
    for sx in (-1, 1):
        b.add_box((cx + sx * 0.39, 1.08, cz), (0.024, 1.66, 0.12), "black_iron", grain="y")
    # Top brushed-brass & slate cap
    b.add_box((cx, 1.955, cz), (0.80, 0.036, 0.24), "brass", grain="x", bevel=0.005)
    b.add_box((cx, 1.995, cz), (0.72, 0.045, 0.20), "slate_tile", grain="x", bevel=0.008)
    # Recessed brass-trimmed display face (facing North -Z) + warm halo accent strip
    b.add_box((cx, 1.38, cz - 0.098), (0.52, 0.68, 0.028), "brass", grain="x", bevel=0.004)
    b.add_box((cx, 1.38, cz - 0.108), (0.46, 0.62, 0.018), "ink", grain="x")
    b.add_box((cx, 0.94, cz - 0.102), (0.48, 0.022, 0.016), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 19. SM_Rugs — Chunky rounded-edge woven Nordic wool hearth rugs
# ---------------------------------------------------------------------------
def build_rugs(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Rugs", matlib)
    rug_specs = [
        # Fireside Lounge hearth rug (cleanly under sofa, 3 armchairs & coffee table, clear of slate apron!)
        (-15.50, -0.15, 4.85, 5.45),
        # East Pine Lounge Nook rug (clear of wood stove slate pad at (16.05, -4.15)!)
        (14.55, -1.75, 2.45, 3.60),
        # Cozy Hearth Study desk accent rug
        (-23.60, -1.00, 3.20, 2.20),
    ]
    for cx, cz, w, d in rug_specs:
        # Subtle stitched dark-wool/walnut border binding (Y = 0..0.016)
        b.add_box((cx, 0.008, cz), (w, 0.016, d), "walnut", grain="x", bevel=0.006)
        # Chunky plush woven Nordic oatmeal wool body (Y = 0..0.022)
        b.add_box((cx, 0.011, cz), (w - 0.14, 0.022, d - 0.14), "wool_rug", grain="x", bevel=0.008)
    return b.finalize()


# ---------------------------------------------------------------------------
# 20. SM_PlanterPots — Matte charcoal stoneware ribbed indoor planters
# ---------------------------------------------------------------------------
def build_planter_pots(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_PlanterPots", matlib)
    # Modern Nordic stoneware silhouette: grounded foot, gently tapered belly, subtle horizontal turn-lines, clean rim
    base_prof = [
        (0.17, 0.00),
        (0.23, 0.08),
        (0.27, 0.19),
        (0.285, 0.30),
        (0.275, 0.40),
        (0.265, 0.49),
        (0.28, 0.53),
        (0.245, 0.54),
        (0.215, 0.48),
    ]
    for x, z, sc in POT_SPECS:
        prof = [(r * sc, y * sc) for r, y in base_prof]
        b.add_lathe((x, 0.0, z), prof, 14, "stoneware", smooth=True, cap_bottom=True, cap_top=False)
        # Dark soil bed recessed inside rim
        b.add_frustum((x, 0.455 * sc, z), 0.215 * sc, 0.215 * sc, 0.028 * sc, 10, "ink", smooth=False)
    return b.finalize()


# ---------------------------------------------------------------------------
# 21. SM_Salon — Scandinavian pale-cedar open-frame lounge frames & fluted cedar-slate tables
#     (Nordic woodwork & brass pins ONLY; basket-twill cushions mount via upholstery.gd!)
# ---------------------------------------------------------------------------
def _add_nordic_chair_frame(
    b: PartBuilder,
    x: float,
    z: float,
    yaw: float,
    seats: int = 1,
) -> None:
    """Chunky clean Scandinavian pale-cedar open-frame armchair or 2-seat fireside sofa.
    Matches art/furniture/upholstery.gd build_open_frame_cushions() with 0.0mm clipping:
      - Seat deck slopes +0.065 rad upward toward +Z (slat top at Y = 0.280 + 0.065*(z - 0.020))
      - Backrest rakes -0.238 rad backward (slat front cleanly behind Z = -0.376 - 0.2426*(y - 0.592))
      - Side frames sit at |x| = half_w + 0.058 (29mm clear outside cushion edges!)
    """
    rot = Euler((0.0, yaw, 0.0), "XYZ").to_matrix()
    base = Vector((x, 0.0, z))

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    seat_w = 0.66 * seats
    half_w = seat_w * 0.5
    arm_x = half_w + 0.058  # Generous clearance outside 0.648m/seat cushions!

    # Distinct Scandinavian geometric A-frame side structures (matching target images!)
    for sx in (-1, 1):
        ax = sx * arm_x
        # Chunky chamfered slightly-splayed front leg with matte-brass foot shoe
        b.add_beam(lp(ax, 0.0, 0.35), lp(ax, 0.575, 0.295), 0.050, 0.056, "nordic_cedar", bevel=0.007)
        b.add_box(lp(ax, 0.024, 0.348), (0.054, 0.048, 0.058), "brass", grain="y", bevel=0.0, rot=rot)
        # Clean angular swept rear leg with brass foot shoe
        b.add_beam(lp(ax, 0.0, -0.40), lp(ax, 0.555, -0.265), 0.052, 0.058, "nordic_cedar", bevel=0.007)
        b.add_box(lp(ax, 0.024, -0.396), (0.054, 0.048, 0.058), "brass", grain="y", bevel=0.0, rot=rot)
        # Signature Nordic flat-beveled overhanging paddle armrest + exposed mortised brass joint pins
        b.add_beam(lp(ax, 0.588, 0.365), lp(ax, 0.552, -0.335), 0.070, 0.038, "nordic_cedar", bevel=0.008)
        b.add_box(lp(ax + sx * 0.034, 0.580, 0.295), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)
        b.add_box(lp(ax + sx * 0.034, 0.555, -0.265), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)
        # Side seat rail + crisp horizontal lower rail + signature Scandinavian diagonal side brace!
        b.add_beam(lp(ax, 0.278, 0.32), lp(ax, 0.238, -0.32), 0.046, 0.056, "nordic_cedar", bevel=0.0)
        b.add_beam(lp(ax, 0.140, 0.335), lp(ax, 0.140, -0.365), 0.030, 0.034, "nordic_cedar", bevel=0.0)
        b.add_beam(lp(ax, 0.145, 0.330), lp(ax, 0.545, -0.265), 0.028, 0.032, "nordic_cedar", bevel=0.0)

        # Angled backrest side stile rising from rear rail to crest rail (100% behind cushion!)
        stile_x = sx * (half_w + 0.030)
        b.add_beam(lp(stile_x, 0.245, -0.320), lp(stile_x, 0.775, -0.448), 0.040, 0.044, "nordic_cedar", bevel=0.0)
        b.add_box(lp(stile_x + sx * 0.020, 0.768, -0.446), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)

    # Front & rear chamfered cross stretchers
    b.add_beam(lp(-arm_x, 0.276, 0.315), lp(arm_x, 0.276, 0.315), 0.046, 0.056, "nordic_cedar", bevel=0.0)
    b.add_beam(lp(-arm_x, 0.238, -0.318), lp(arm_x, 0.238, -0.318), 0.046, 0.056, "nordic_cedar", bevel=0.0)

    # Slatted under-seat deck (6 cedar slats sloped +0.065 rad, top at exact cushion underside = 0.0mm clip)
    deck_rot = rot @ Euler((-0.065, 0.0, 0.0), "XYZ").to_matrix()
    for s in range(6):
        sz = -0.24 + s * 0.096
        sy = 0.270 + 0.065 * (sz - 0.020)
        b.add_box(lp(0.0, sy, sz), (seat_w + 0.08, 0.020, 0.056), "nordic_cedar", grain="x", bevel=0.0, rot=deck_rot)

    # Angled backrest crest rail, mid rail & vertical Nordic slats (raked -0.238 rad, flush mortised joinery!)
    # Note: for raked vertical slats, add_beam's (width=X, height=Z_perp), so (0.032, 0.020) stays cleanly
    # inside the 0.036-deep crest rail & 0.030-deep mid rail with ZERO rear poke-through!
    b.add_beam(lp(-(half_w + 0.044), 0.775, -0.448), lp(half_w + 0.044, 0.775, -0.448), 0.038, 0.056, "nordic_cedar", bevel=0.007)
    b.add_beam(lp(-(half_w + 0.030), 0.510, -0.384), lp(half_w + 0.030, 0.510, -0.384), 0.030, 0.038, "nordic_cedar", bevel=0.0)
    n_slats = 5 * seats
    for k in range(n_slats):
        tx = -half_w + (k + 0.5) * (seat_w / n_slats)
        b.add_beam(lp(tx, 0.252, -0.322), lp(tx, 0.764, -0.445), 0.032, 0.020, "nordic_cedar", bevel=0.0)


def _add_nordic_round_table(
    b: PartBuilder,
    x: float,
    z: float,
    radius: float,
    height: float,
    fluted: bool = True,
) -> None:
    """Thick chamfered pale bleached white-oak tabletop over dark fluted charred-wood drum or tripod base."""
    top_prof = [
        (radius * 0.92, height - 0.048),
        (radius * 0.990, height - 0.032),
        (radius, height - 0.016),
        (radius * 0.995, height - 0.004),
        (radius * 0.972, height),
    ]
    b.add_lathe((x, 0.0, z), top_prof, 28, "nordic_cedar", smooth=True, cap_bottom=True, cap_top=True)
    # Brushed-brass under-top shadow reveal collar (clean pale oak top with zero dark inlay so books & vases pop!)
    b.add_frustum((x, height - 0.066, z), radius * 0.66, radius * 0.66, 0.020, 24, "brass", smooth=True)

    if fluted:
        b.add_frustum((x, 0.0, z), radius * 0.59, radius * 0.58, 0.032, 24, "slate_tile", smooth=True)
        b.add_frustum((x, 0.030, z), radius * 0.525, radius * 0.525, height - 0.094, 20, "charred_wood", smooth=True)
        stave_h = height - 0.096
        stave_y = 0.031 + stave_h * 0.5
        stave_r = radius * 0.545
        n_staves = 20
        stave_w = (2.0 * math.pi * stave_r / n_staves) * 0.70
        for i in range(n_staves):
            ang = 2.0 * math.pi * i / n_staves
            sx = x + math.cos(ang) * stave_r
            sz = z + math.sin(ang) * stave_r
            b.add_box(
                (sx, stave_y, sz),
                (0.028, stave_h, stave_w),
                "charred_wood",
                grain="y",
                bevel=0.0,
                rot=Euler((0.0, -ang, 0.0), "XYZ"),
            )
    else:
        b.add_frustum((x, height - 0.088, z), radius * 0.42, radius * 0.42, 0.024, 16, "charred_wood", smooth=True)
        leg_pts = []
        for i in range(3):
            ang = 2.0 * math.pi * i / 3.0 + 0.35
            p0 = Vector((x + math.cos(ang) * radius * 0.72, 0.0, z + math.sin(ang) * radius * 0.72))
            p1 = Vector((x + math.cos(ang) * radius * 0.35, height - 0.055, z + math.sin(ang) * radius * 0.35))
            b.add_beam(p0, p1, 0.034, 0.034, "charred_wood", bevel=0.0)
            b.add_frustum(p0, 0.019, 0.021, 0.048, 8, "brass", smooth=True)
            leg_pts.append(p0.lerp(p1, 0.34))
        for i in range(3):
            b.add_beam(leg_pts[i], leg_pts[(i + 1) % 3], 0.020, 0.022, "charred_wood", bevel=0.0)


def build_salon(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Salon", matlib)

    # --- Fireside Lounge (inside BLOCKS Rect2(-17.75, -2.75, 4.75, 5.25), facing South Hearth!) ---
    _add_nordic_chair_frame(b, -15.50, -2.00, 0.0, seats=2)       # 2-seat fireside sofa facing hearth
    _add_nordic_chair_frame(b, -17.00, -0.35, 1.42, seats=1)      # West armchair
    _add_nordic_chair_frame(b, -13.85, -0.35, -1.42, seats=1)     # East armchair
    _add_nordic_chair_frame(b, -16.85, 1.45, 2.45, seats=1)       # SW fireside armchair (open center sightline!)
    _add_nordic_round_table(b, -15.50, -0.35, radius=0.58, height=0.39, fluted=True)
    _add_nordic_round_table(b, -16.95, -1.75, radius=0.27, height=0.49, fluted=False)
    _add_nordic_round_table(b, -13.95, 1.25, radius=0.27, height=0.49, fluted=False)

    # --- East Pine Lounge Nook (inside BLOCKS Rect2(13.25, -4.25, 3.25, 5.0), unobstructed stove view!) ---
    _add_nordic_chair_frame(b, 14.25, -3.30, -0.22, seats=1)      # North Pine Nook armchair (clears stove sightline!)
    _add_nordic_chair_frame(b, 15.20, -0.65, -2.35, seats=1)      # South Pine Nook armchair (faces table & stove!)
    _add_nordic_round_table(b, 14.05, -1.85, radius=0.46, height=0.38, fluted=True)
    _add_nordic_round_table(b, 15.55, -1.95, radius=0.25, height=0.49, fluted=False)

    return b.finalize()


# ---------------------------------------------------------------------------
# Lake porch. Separate meshes for the moving leaf and the overview cutaway.
# ---------------------------------------------------------------------------
def build_porch(matlib: MatLib) -> list[bpy.types.Object]:
    b = PartBuilder("SM_Porch", matlib)
    roof = PartBuilder("SM_PorchRoof", matlib)
    pane = PartBuilder("SM_Sidelights", matlib)
    door = PartBuilder("SM_LakeDoor", matlib)
    for left, right, bottom, cols in [(-2.68, 0.36, 0.02, 2), (1.91, 2.68, 0.02, 1), (0.36, 1.91, 2.55, 1)]:
        _add_window_wall_grid(
            b, pane, Vector((left, 0, COL_Z_N)), Vector((right, 0, COL_Z_N)),
            bottom, 4.80, n_cols=cols, h_transoms=[1.05, 2.10, 3.15, 4.18],
            exterior_dir=Vector((0, 0, -1)), add_cedar_sill=bottom < 1, add_snow_sill=False,
        )
    # Top-hung on the outside of the return pane. Brass pulls on both faces.
    b.add_box((0.32, 2.56, -6.30), (3.38, 0.14, 0.22), "timber_beam", bevel=0.012)
    for x in (0.31, 1.96):
        b.add_box((x, 1.27, -6.13), (0.11, 2.54, 0.11), "timber_beam", bevel=0.009)
    door.add_box((1.135, 1.26, -6.34), (1.55, 2.41, 0.018), "glass")
    for x in (0.355, 1.915):
        door.add_box((x, 1.26, -6.34), (0.066, 2.46, 0.066), "black_iron")
    for y in (0.06, 2.45):
        door.add_box((1.135, y, -6.34), (1.50, 0.075, 0.062), "timber_beam")
    for side in (-1, 1):
        door.add_box((1.82, 1.12, -6.34 + side * 0.076), (0.035, 0.60, 0.035), "brass", bevel=0.006)
        for y in (0.87, 1.37):
            door.add_box((1.86, y, -6.34 + side * 0.05), (0.12, 0.025, 0.052), "brass")

    # Edge-grain boards over dark joists, stone piers below the lowest ice.
    b.add_box((3, -0.195, -8.60), (6, 0.22, 3.32), "charred_wood")
    for i in range(18):
        b.add_box((3, -0.044, -7.032 - i * 0.184), (6, 0.088, 0.181), "nordic_cedar",
                  grain="x", bevel=0.004, uv_origin=Vector((i * 0.51, 0, 0)))
    for x in (0.12, 5.88):
        b.add_box((x, -1.65, -10.09), (0.45, 2.78, 0.45), "alpine_stone")
        b.add_box((x, 1.47, -10.09), (0.19, 2.94, 0.19), "timber_beam", bevel=0.012)
        for y in (0.12, 2.65):
            b.add_box((x, y, -10.09), (0.205, 0.13, 0.205), "black_iron")
        roof.add_beam((x, 2.16, -10.09), (x, 2.91, -9.34), 0.11, 0.14, "timber_beam")
        b.add_box((x, 0.46, -8.23), (0.115, 0.09, 3.65), "timber_beam")
        b.add_box((x, 0.91, -8.23), (0.155, 0.09, 3.65), "nordic_cedar", bevel=0.01)
        b.add_box((x, 0.46, -8.1), (0.085, 0.92, 0.085), "charred_wood")
        b.add_box((x, 0.46, -6.45), (0.085, 0.92, 0.085), "charred_wood")
        b.add_box((x, 0.995, -9.65), (0.145, 0.085, 0.77), "fresh_snow", bevel=0.032, smooth=True)
    for y in (0.21, 0.43, 0.65, 0.87):
        b.add_box((3, y, -10.10), (5.76, 0.022 if y < 0.8 else 0.044, 0.04), "black_iron")
    for x in (1.92, 4.08):
        b.add_box((x, 0.44, -10.10), (0.044, 0.88, 0.044), "black_iron")
    b.add_box((3, 0.048, -10.18), (5.72, 0.105, 0.15), "fresh_snow", bevel=0.038, smooth=True)
    roof.add_box((3, 2.90, -10.09), (6.32, 0.21, 0.18), "timber_beam", bevel=0.012)
    for i in range(9):
        roof.add_box((0.12 + i * 0.72, 3.06, -8.45), (0.11, 0.16, 4.10), "timber_beam")
    roof.add_box((3, 3.20, -8.45), (6.42, 0.13, 4.14), "nordic_cedar", grain="x")
    roof.add_box((3, 3.30, -8.45), (6.49, 0.08, 4.20), "charred_wood")
    roof.add_box((3, 3.42, -8.45), (6.51, 0.18, 4.22), "fresh_snow", bevel=0.065, smooth=True)

    # Pair of inward-turned reading chairs, hot drinks and a low iron brazier.
    for x, yaw in ((2.85, math.pi - 0.22), (4.65, math.pi + 0.22)):
        _add_nordic_chair_frame(b, x, -7.45, yaw)
    _add_nordic_round_table(b, 3.75, -7.55, 0.30, 0.50, fluted=False)
    for x, z in ((3.62, -7.48), (3.86, -7.62)):
        b.add_frustum((x, 0.50, z), 0.08, 0.08, 0.009, 16, "brass")
        b.add_frustum((x, 0.51, z), 0.047, 0.058, 0.105, 16, "stoneware")
        b.add_frustum((x, 0.612, z), 0.058, 0.058, 0.006, 16, "brass")
        b.add_frustum((x, 0.618, z), 0.052, 0.052, 0.002, 16, "charred_wood")
    x, z = 3.75, -9.49
    b.add_frustum((x, 0, z), 0.58, 0.55, 0.055, 32, "slate_tile")
    b.add_frustum((x, 0.055, z), 0.27, 0.21, 0.13, 24, "black_iron")
    b.add_lathe((x, 0, z), [(0.21, 0.18), (0.38, 0.25), (0.48, 0.40), (0.46, 0.41), (0.39, 0.33)],
                32, "black_iron", smooth=True)
    b.add_frustum((x, 0.367, z), 0.462, 0.474, 0.016, 32, "brass")
    b.add_frustum((x, 0.37, z), 0.42, 0.42, 0.01, 24, "ember")
    for i in range(6):
        rot = Euler((0.09, 1.55 * (i // 3) + 0.13, 0.0)).to_matrix()
        center = Vector((x, 0.38 + 0.087 * (i // 3), z)) + rot @ Vector(((i % 3 - 1) * 0.185, 0, 0))
        b.add_split_log(center, 0.086, 0.60, rot, bark_mat="charred_wood", wood_mat="hearth_ash")
    return [part.finalize() for part in (b, roof, pane, door)]


# Main Build Entrypoint
# ---------------------------------------------------------------------------
def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene["asset_class"] = "architecture"

    matlib = MatLib()
    print("Building Vinter Nordic Alpine Snow Cabin meshes...")

    objs = [
        build_floor(matlib),
        build_runner(matlib),
        build_foundation(matlib),
        build_columns(matlib),
        *build_mullions_and_glazing(matlib),
        build_walls(matlib),
        build_screens(matlib),
        build_hearth(matlib),
        build_roof_soffit(matlib),
        build_roof_trusses(matlib),
        build_roof_outer(matlib),
        build_roof_snow(matlib),
        build_lanterns(matlib),
        build_board_frame(matlib),
        build_rack_console(matlib),
        build_lift_totem(matlib),
        build_settings_totem(matlib),
        build_rugs(matlib),
        build_planter_pots(matlib),
        build_salon(matlib),
        *build_porch(matlib),
    ]

    total_tris = sum(len(o.data.loop_triangles) for o in objs)
    used_mats = {m.name for o in objs for m in o.data.materials if m}
    print(f"Total objects: {len(objs)}, Total tris: {total_tris}, Materials: {len(used_mats)}")
    if total_tris > 75000:
        raise RuntimeError(f"Triangle budget exceeded: {total_tris} > 75000")
    if len(used_mats) > 22:
        raise RuntimeError(f"Material budget exceeded: {len(used_mats)} > 22")

    for mat in list(bpy.data.materials):
        if mat.users == 0:
            bpy.data.materials.remove(mat)

    OUT_BLEND.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT_BLEND), compress=True)
    print(f"Saved {OUT_BLEND}")


if __name__ == "__main__":
    main()
