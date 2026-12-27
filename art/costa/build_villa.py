"""Build art/costa/villa.blend for Costa (Blender 5.3.0).

Run via:
  blender --background --threads 1 --factory-startup --python-exit-code 1 \
      --python art/costa/build_villa.py

All geometry is authored in Godot world coordinates (X=East, Y=Up, Z=South,
North=-Z facing the turquoise Mediterranean cove, cliffs, yacht & sailboat) and
rotated +90 deg around X into Blender Z-up so export_glb.py (export_yup=True)
restores exact Godot axes.

Wave 2 Integration Anchors (exact Godot world coordinates):
  POT_PLANTINGS = [
      # (x, z, pot_scale, olive_scale, yaw_deg) — 12 terracotta & charcoal stoneware planters
      (-2.45, -5.35, 1.02, 0.86,   34.0),
      ( 2.45, -5.35, 1.00, 0.84, -142.0),
      ( 2.45,  1.85, 0.95, 0.80, -110.0),
      (-2.45,  1.85, 0.95, 0.80,   52.0),
      (13.85, -5.45, 1.05, 0.88,  114.0),
      (15.95,  1.85, 0.95, 0.80,  -76.0),
      (-4.35,  4.75, 1.00, 0.84,   18.0),
      (-11.45, 4.75, 0.95, 0.80,  -54.0),
      (-13.25,-5.35, 1.10, 0.92,   42.0),
      (-18.05,-4.75, 0.95, 0.80,  128.0),
      (-28.15,-5.45, 1.05, 0.88,  -22.0),
      (-28.15, 5.25, 0.95, 0.80,   86.0),
  ]
  NEON_POSITIONS = [
      (  7.50, 2.52, -5.97),  # Sea Terrace (East)
      ( -7.50, 2.52, -5.97),  # Arch Gallery (Center-West)
      (-23.60, 2.52, -5.97),  # Cliff Study (Far West)
  ]
  HEARTH_CENTER = (-15.50, 0.0, 5.95)          # Facing North (-Z)
  HEARTH_FLAME_CENTER = (-15.50, 0.78, 5.74)   # Firebox flame center inside Cycladic arch
  HEARTH_FIREBACK_POS = (-15.50, 0.86, 6.04)   # Soot-dark refractory back liner face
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
OUT_BLEND = REPO_ROOT / "art" / "costa" / "villa.blend"

# Right-handed rotation mapping Godot (x, y, z) -> Blender (x, -z, y).
G2B = Matrix.Rotation(math.pi / 2.0, 4, "X")

# ---------------------------------------------------------------------------
# Architectural Layout Constants (Godot metres)
# ---------------------------------------------------------------------------
FLOOR_X0, FLOOR_X1 = -29.50, 17.20
FLOOR_Z0, FLOOR_Z1 = -6.50, 6.30  # Strictly inside south exterior plaster wall/apron (Z = 6.36)

# Exterior infinity limestone terrace overlooking the Mediterranean cliff bay
# Leave a metre of continuous stone beyond the loungers' foot rails.
TERRACE_Z0, TERRACE_Z1 = -10.80, -6.50
TERRACE_Y = -0.024

# Primary structural pier X bays (identical 3-room layout, clear of all 12 desks)
COL_XS = [-29.0, -23.6, -18.6, -12.2, -7.5, -2.85, 2.85, 7.5, 12.2, 16.8]
COL_Z_N = -6.20
COL_Z_S = 6.20
NAVE_X = 2.85

# Ceiling & roof elevation planes (flat Mediterranean timber-beamed pergola ceilings)
WING_CEIL_Y = 4.58       # Honey cedar plank soffit in East/West wings
WING_BEAM_Y = 4.38       # Bottom of wing main beams at 4.24m (> 3.74m bookcases!)
NAVE_CEIL_Y = 5.42       # Raised central arrival nave plank soffit
NAVE_BEAM_Y = 5.20       # Raised nave cedar beams
ROOF_WING_TOP = 4.86     # Exterior wing roof deck
ROOF_WING_PARAPET = 5.24 # Whitewashed Cycladic wing roof parapet
ROOF_NAVE_TOP = 5.68     # Exterior raised nave roof deck
ROOF_NAVE_PARAPET = 6.02 # Raised nave parapet coping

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

# Hero Cycladic Fireplace anchor
HEARTH_X, HEARTH_Z = -15.50, 5.95

# 12 matte terracotta & charcoal stoneware indoor planters (X, Z, scale, mat)
POT_SPECS = [
    (-2.45, -5.35, 1.02, "terracotta_pot"),
    (2.45, -5.35, 1.00, "terracotta_pot"),
    (2.45, 1.85, 0.95, "terracotta_pot"),
    (-2.45, 1.85, 0.95, "stoneware"),
    (13.85, -5.45, 1.05, "terracotta_pot"),
    (15.95, 1.85, 0.95, "stoneware"),
    (-4.35, 4.75, 1.00, "terracotta_pot"),
    (-11.45, 4.75, 0.95, "stoneware"),
    (-13.25, -5.35, 1.10, "terracotta_pot"),
    (-18.05, -4.75, 0.95, "terracotta_pot"),
    (-28.15, -5.45, 1.05, "terracotta_pot"),
    (-28.15, 5.25, 0.95, "stoneware"),
]


def ceil_y_at(x: float) -> float:
    return NAVE_CEIL_Y if abs(x) < NAVE_X + 0.05 else WING_CEIL_Y


# ---------------------------------------------------------------------------
# Material Definitions (22 materials <= 22 budget, textures=[])
# ---------------------------------------------------------------------------
MATERIAL_SPECS = {
    "limestone_tile": ((0.86, 0.82, 0.74, 1.0), 0.56, 0.0),
    "lime_plaster": ((0.93, 0.90, 0.85, 1.0), 0.88, 0.0),
    "coastal_cedar": ((0.76, 0.62, 0.45, 1.0), 0.60, 0.0),
    "cedar_beam": ((0.62, 0.47, 0.32, 1.0), 0.62, 0.0),
    "terracotta_tile": ((0.64, 0.38, 0.27, 1.0), 0.68, 0.0),
    "cliff_limestone": ((0.76, 0.70, 0.60, 1.0), 0.88, 0.0),
    "coastal_rug": ((0.84, 0.78, 0.69, 1.0), 0.92, 0.0),
    "linen_fabric": ((0.95, 0.91, 0.84, 1.0), 0.88, 0.0),
    "walnut": ((0.27, 0.16, 0.09, 1.0), 0.46, 0.0),
    "brass": ((0.82, 0.65, 0.36, 1.0), 0.32, 0.88),
    "bronze_frame": ((0.11, 0.095, 0.082, 1.0), 0.38, 0.78),
    "glass": ((0.80, 0.90, 0.96, 1.0), 0.05, 0.06),
    "infinity_water": ((0.14, 0.56, 0.62, 1.0), 0.04, 0.05),
    "terracotta_pot": ((0.62, 0.38, 0.26, 1.0), 0.78, 0.0),
    "stoneware": ((0.21, 0.20, 0.195, 1.0), 0.74, 0.0),
    "alabaster_glass": ((1.00, 0.93, 0.80, 1.0), 0.34, 0.0),
    "halo": ((0.98, 0.79, 0.48, 1.0), 0.34, 0.0),
    "ember": ((0.96, 0.26, 0.04, 1.0), 0.38, 0.0),
    "olive_bark": ((0.50, 0.46, 0.40, 1.0), 0.90, 0.0),
    "split_wood": ((0.68, 0.56, 0.42, 1.0), 0.86, 0.0),
    "hearth_ash": ((0.045, 0.042, 0.040, 1.0), 0.96, 0.0),
    "ink": ((0.065, 0.072, 0.082, 1.0), 0.56, 0.05),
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
                if name in ("halo", "alabaster_glass", "ember"):
                    bsdf.inputs["Emission Color"].default_value = rgba
                    strength = {
                        "ember": 4.4,
                        "alabaster_glass": 2.2,
                        "halo": 1.85,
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
        bevel: float = 0.0,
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

    def add_arch_spandrel(
        self,
        center_spring: tuple[float, float, float] | Vector,
        axis_horiz: Vector,
        axis_depth: Vector,
        half_span: float,
        arch_rise: float,
        y_top: float,
        depth: float,
        mat: str,
        segments: int = 16,
        uv_origin: Vector = Vector((0.0, 0.0, 0.0)),
    ) -> list[bmesh.types.BMFace]:
        """Sculpted watertight Mediterranean arch spandrel with smooth curved intrados."""
        cs = Vector(center_spring)
        ah = axis_horiz.normalized()
        ad = axis_depth.normalized()
        up = Vector((0.0, 1.0, 0.0))
        top_rel = y_top - cs.y
        if top_rel <= arch_rise + 0.04:
            top_rel = arch_rise + 0.08
        hd = depth * 0.5

        front_in = []
        front_top = []
        back_in = []
        back_top = []
        for i in range(segments + 1):
            ang = math.pi * i / segments
            u = -math.cos(ang) * half_span
            v = math.sin(ang) * arch_rise
            p_in = cs + ah * u + up * v
            p_tp = cs + ah * u + up * top_rel
            front_in.append(self.bm.verts.new(p_in + ad * hd))
            front_top.append(self.bm.verts.new(p_tp + ad * hd))
            back_in.append(self.bm.verts.new(p_in - ad * hd))
            back_top.append(self.bm.verts.new(p_tp - ad * hd))

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        intrados_faces: list[bmesh.types.BMFace] = []

        for i in range(segments):
            # Front spandrel quad
            f_fr = self.bm.faces.new([front_in[i], front_in[i + 1], front_top[i + 1], front_top[i]])
            # Back spandrel quad
            f_bk = self.bm.faces.new([back_in[i + 1], back_in[i], back_top[i], back_top[i + 1]])
            # Smooth curved underside (intrados)
            f_un = self.bm.faces.new([front_in[i + 1], front_in[i], back_in[i], back_in[i + 1]])
            # Flat top edge
            f_tp = self.bm.faces.new([front_top[i], front_top[i + 1], back_top[i + 1], back_top[i]])
            faces.extend([f_fr, f_bk, f_un, f_tp])
            intrados_faces.append(f_un)

        # Left & right vertical spandrel end caps
        f_l = self.bm.faces.new([back_in[0], front_in[0], front_top[0], back_top[0]])
        f_r = self.bm.faces.new([front_in[-1], back_in[-1], back_top[-1], front_top[-1]])
        faces.extend([f_l, f_r])

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        self.bm.normal_update()
        intrados_set = set(intrados_faces)
        for f in faces:
            f.material_index = mi
            f.smooth = f in intrados_set
            fn = f.normal
            u_dir = ah - fn * ah.dot(fn)
            if u_dir.length < 0.25:
                u_dir = ad - fn * ad.dot(fn)
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                p = loop.vert.co - uv_origin
                loop[self.uv_layer].uv = (p.dot(u_dir), p.dot(v_dir))
        return faces

    def add_arch_surround(
        self,
        center_spring: tuple[float, float, float] | Vector,
        axis_horiz: Vector,
        axis_depth: Vector,
        rx_in: float,
        ry_in: float,
        rx_out: float,
        ry_out: float,
        depth: float,
        mat: str,
        segments: int = 16,
        uv_origin: Vector = Vector((0.0, 0.0, 0.0)),
    ) -> list[bmesh.types.BMFace]:
        """Carved watertight stone arch surround molding (archivolt) ring."""
        cs = Vector(center_spring)
        ah = axis_horiz.normalized()
        ad = axis_depth.normalized()
        up = Vector((0.0, 1.0, 0.0))
        hd = depth * 0.5

        f_in, f_out, b_in, b_out = [], [], [], []
        for i in range(segments + 1):
            ang = math.pi * i / segments
            ca, sa = -math.cos(ang), math.sin(ang)
            p_in = cs + ah * (ca * rx_in) + up * (sa * ry_in)
            p_out = cs + ah * (ca * rx_out) + up * (sa * ry_out)
            f_in.append(self.bm.verts.new(p_in + ad * hd))
            f_out.append(self.bm.verts.new(p_out + ad * hd))
            b_in.append(self.bm.verts.new(p_in - ad * hd))
            b_out.append(self.bm.verts.new(p_out - ad * hd))

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        smooth_set: set[bmesh.types.BMFace] = set()
        for i in range(segments):
            ff = self.bm.faces.new([f_in[i], f_in[i + 1], f_out[i + 1], f_out[i]])
            fb = self.bm.faces.new([b_in[i + 1], b_in[i], b_out[i], b_out[i + 1]])
            fi = self.bm.faces.new([f_in[i + 1], f_in[i], b_in[i], b_in[i + 1]])
            fo = self.bm.faces.new([f_out[i], f_out[i + 1], b_out[i + 1], b_out[i]])
            faces.extend([ff, fb, fi, fo])
            smooth_set.add(fi)
            smooth_set.add(fo)
        faces.append(self.bm.faces.new([b_in[0], f_in[0], f_out[0], b_out[0]]))
        faces.append(self.bm.faces.new([f_in[-1], b_in[-1], b_out[-1], f_out[-1]]))

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        self.bm.normal_update()
        for f in faces:
            f.material_index = mi
            f.smooth = f in smooth_set
            fn = f.normal
            u_dir = ah - fn * ah.dot(fn)
            if u_dir.length < 0.25:
                u_dir = ad - fn * ad.dot(fn)
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                p = loop.vert.co - uv_origin
                loop[self.uv_layer].uv = (p.dot(u_dir), p.dot(v_dir))
        return faces

    def add_water_plane(
        self,
        x0: float,
        x1: float,
        z0: float,
        z1: float,
        y: float,
        mat: str,
        nx: int = 8,
        nz: int = 2,
    ) -> list[bmesh.types.BMFace]:
        """Subdivided upward-facing water sheet with world-metre UV1 and uniform UV2 area."""
        grid = []
        for iz in range(nz + 1):
            tz = iz / nz
            z = z0 + (z1 - z0) * tz
            row = []
            for ix in range(nx + 1):
                tx = ix / nx
                x = x0 + (x1 - x0) * tx
                row.append(self.bm.verts.new(Vector((x, y, z))))
            grid.append(row)

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        for iz in range(nz):
            for ix in range(nx):
                # Counter-clockwise looking from +Y -> normal points +Y (up)
                f = self.bm.faces.new([
                    grid[iz][ix],
                    grid[iz + 1][ix],
                    grid[iz + 1][ix + 1],
                    grid[iz][ix + 1],
                ])
                f.material_index = mi
                f.smooth = False
                for loop in f.loops:
                    p = loop.vert.co
                    loop[self.uv_layer].uv = (p.x, p.z)
                faces.append(f)
        self.bm.normal_update()
        return faces

    def add_arched_pane(
        self,
        center_spring: Vector,
        axis_horiz: Vector,
        axis_depth: Vector,
        half_span: float,
        arch_rise: float,
        y_bot: float,
        thickness: float,
        mat: str,
        segments: int = 16,
    ) -> list[bmesh.types.BMFace]:
        """Watertight glass pane bounded below by y_bot and above by an elliptical arch."""
        ah = axis_horiz.normalized()
        ad = axis_depth.normalized()
        up = Vector((0.0, 1.0, 0.0))
        ht = thickness * 0.5
        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []

        front_bot = []
        front_arc = []
        back_bot = []
        back_arc = []
        for i in range(segments + 1):
            ang = math.pi * i / segments
            u = -math.cos(ang) * half_span
            v_arc = center_spring.y + math.sin(ang) * arch_rise
            p_b = Vector((center_spring.x, y_bot, center_spring.z)) + ah * u
            p_a = Vector((center_spring.x, v_arc, center_spring.z)) + ah * u
            front_bot.append(self.bm.verts.new(p_b + ad * ht))
            front_arc.append(self.bm.verts.new(p_a + ad * ht))
            back_bot.append(self.bm.verts.new(p_b - ad * ht))
            back_arc.append(self.bm.verts.new(p_a - ad * ht))

        for i in range(segments):
            f1 = self.bm.faces.new([front_bot[i], front_bot[i + 1], front_arc[i + 1], front_arc[i]])
            f2 = self.bm.faces.new([back_bot[i + 1], back_bot[i], back_arc[i], back_arc[i + 1]])
            f3 = self.bm.faces.new([front_arc[i], front_arc[i + 1], back_arc[i + 1], back_arc[i]])
            f4 = self.bm.faces.new([front_bot[i + 1], front_bot[i], back_bot[i], back_bot[i + 1]])
            faces.extend([f1, f2, f3, f4])
        faces.append(self.bm.faces.new([back_bot[0], front_bot[0], front_arc[0], back_arc[0]]))
        faces.append(self.bm.faces.new([front_bot[-1], back_bot[-1], back_arc[-1], front_arc[-1]]))

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        self.bm.normal_update()
        for f in faces:
            f.material_index = mi
            f.smooth = False
            fn = f.normal
            u_dir = ah - fn * ah.dot(fn)
            if u_dir.length < 0.25:
                u_dir = up - fn * up.dot(fn)
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                p = loop.vert.co
                loop[self.uv_layer].uv = (p.dot(u_dir), p.dot(v_dir))
        return faces

    def add_cycladic_hood(
        self,
        hx: float,
        back_z: float,
        y0: float,
        y1: float,
        w0: float,
        d0: float,
        w1: float,
        d1: float,
        corner_r: float,
        mat: str,
        y_steps: int = 6,
        corner_segs: int = 4,
        uv_origin: Vector = Vector((0.0, 0.0, 0.0)),
    ) -> list[bmesh.types.BMFace]:
        """Smooth continuous lofted Cycladic tapered plaster chimney hood with rounded front corners."""
        rings = []
        for s in range(y_steps + 1):
            t = s / y_steps
            # Gentle graceful Cycladic S-curve taper (smooth concave-to-straight sweep)
            ease = 1.0 - (1.0 - t) ** 1.35
            y = y0 + (y1 - y0) * t
            w = w0 + (w1 - w0) * ease
            d = d0 + (d1 - d0) * ease
            hw = w * 0.5
            r = min(corner_r, hw * 0.35, d * 0.35)
            z_front = back_z - d

            # Perimeter loop CCW in XZ (viewed from +Y): back-left -> back-right -> rounded front-right -> rounded front-left
            pts_xz: list[tuple[float, float]] = [
                (hx - hw, back_z),
                (hx + hw, back_z),
            ]
            # Front-right rounded corner (angle 0 -> -pi/2 in (x, z_front+r) -> +X to -Z)
            cx_r = hx + hw - r
            cz_f = z_front + r
            for k in range(corner_segs + 1):
                ang = -0.5 * math.pi * (k / corner_segs)
                pts_xz.append((cx_r + math.cos(ang) * r, cz_f + math.sin(ang) * r))
            # Front-left rounded corner (angle -pi/2 -> -pi)
            cx_l = hx - hw + r
            for k in range(corner_segs + 1):
                ang = -0.5 * math.pi - 0.5 * math.pi * (k / corner_segs)
                pts_xz.append((cx_l + math.cos(ang) * r, cz_f + math.sin(ang) * r))

            ring = [self.bm.verts.new(Vector((px, y, pz))) for px, pz in pts_xz]
            rings.append(ring)

        mi = self.mid(mat)
        faces: list[bmesh.types.BMFace] = []
        n_pts = len(rings[0])
        for s in range(y_steps):
            r_lo = rings[s]
            r_hi = rings[s + 1]
            for i in range(n_pts):
                j = (i + 1) % n_pts
                f = self.bm.faces.new([r_lo[i], r_lo[j], r_hi[j], r_hi[i]])
                f.material_index = mi
                # Smooth front & rounded corners; crisp flat back against south wall
                f.smooth = (i != 0)
                faces.append(f)

        # Top & bottom caps
        ft = self.bm.faces.new(list(rings[-1]))
        ft.material_index = mi
        ft.smooth = False
        fb = self.bm.faces.new(list(reversed(rings[0])))
        fb.material_index = mi
        fb.smooth = False
        faces.extend([ft, fb])

        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        self.bm.normal_update()
        for f in faces:
            fn = f.normal
            u_dir = Vector((1, 0, 0)) - fn * fn.x
            if u_dir.length < 0.25:
                u_dir = Vector((0, 0, 1)) - fn * fn.z
            u_dir.normalize()
            v_dir = fn.cross(u_dir).normalized()
            for loop in f.loops:
                p = loop.vert.co - uv_origin
                loop[self.uv_layer].uv = (p.dot(u_dir), p.dot(v_dir))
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
        bark_mat: str = "olive_bark",
        wood_mat: str = "split_wood",
    ) -> list[bmesh.types.BMFace]:
        if not half_split:
            axis_rot = rot @ Matrix.Rotation(math.pi / 2.0, 3, "X")
            p0 = center - (rot @ Vector((0, 0, length * 0.5)))
            return self.add_frustum(
                p0, radius, radius * 0.96, length, max(6, segments),
                bark_mat, smooth=True, cap_bottom=True, cap_top=True,
                axis_rot=axis_rot, cap_mat=wood_mat,
            )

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

        f_flat = self.bm.faces.new([ring_a[segments], ring_a[0], ring_b[0], ring_b[segments]])
        f_flat.material_index = mi_wood
        f_flat.smooth = False
        for loop, uv in zip(f_flat.loops, [(0.0, 0.0), (2 * radius, 0.0), (2 * radius, length), (0.0, length)]):
            loop[self.uv_layer].uv = uv
        faces.append(f_flat)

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
# 1. SM_Floor — Seamless flush cream limestone wings + brass inlay trim + limestone baseboards
# ---------------------------------------------------------------------------
def build_floor(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Floor", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))
    fl_d = FLOOR_Z1 - FLOOR_Z0
    fl_zc = (FLOOR_Z0 + FLOOR_Z1) * 0.5

    # West & East limestone floor wings: EXACT flush pw abutment (ZERO 2mm slits!), top at Y = 0.0
    for x0, x1 in ((FLOOR_X0, -NAVE_X), (NAVE_X, FLOOR_X1)):
        span = x1 - x0
        n_panels = max(1, int(round(span / 2.6)))
        pw = span / n_panels
        for i in range(n_panels):
            px0 = x0 + i * pw
            px1 = px0 + pw
            b.add_box(
                ((px0 + px1) * 0.5, -0.09, fl_zc),
                (pw, 0.18, fl_d),
                "limestone_tile",
                grain="x",
                bevel=0.0,
                uv_origin=world_uv0,
            )

    # Continuous limestone sub-floor beneath the terracotta arrival runner (Y = -0.18..-0.022)
    b.add_box((0.0, -0.101, fl_zc), (2.0 * NAVE_X + 0.04, 0.158, fl_d), "limestone_tile", grain="x", uv_origin=world_uv0)

    # Slim brushed-brass floor inlay strips flush at Y = 0.004
    for sx in (-1, 1):
        b.add_box((sx * (NAVE_X + 0.008), -0.004, fl_zc), (0.024, 0.016, fl_d - 0.06), "brass", grain="z")
    # North glazing threshold brass inlay (Z = -6.06) & South wall threshold (Z = 6.04)
    for z_in in (-6.06, 6.04):
        b.add_box(((-29.0 - NAVE_X) * 0.5, -0.004, z_in), (26.15, 0.014, 0.022), "brass", grain="x")
        b.add_box(((NAVE_X + 16.8) * 0.5, -0.004, z_in), (13.95, 0.014, 0.022), "brass", grain="x")
    # Zone-divider brass threshold inlays at X = -18.6 and X = -12.2
    for x_in in (-18.6, -12.2):
        b.add_box((x_in, -0.004, 0.0), (0.022, 0.014, 12.10), "brass", grain="z")

    # Continuous stepped warm honed limestone base plinth relief along all solid plaster wall runs
    # Splits cleanly around RackConsole (X in [4.32, 6.88]) and Hearth bench (X in [-18.18, -13.92]).
    for x0, x1 in ((-28.88, -18.52), (-13.92, -12.42), (-12.00, -3.08), (3.08, 4.30), (6.90, 16.58)):
        xc = (x0 + x1) * 0.5
        w = x1 - x0
        b.add_box((xc, 0.056, 6.135), (w, 0.112, 0.052), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
        b.add_box((xc, 0.122, 6.146), (w, 0.024, 0.032), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)

    # Far West wall & outer bookcase alcove jamb limestone base plinth relief (center pier plinth lives in SM_Columns)
    b.add_box((-28.97, 0.056, 0.0), (0.052, 0.112, 8.92), "limestone_tile", grain="z", bevel=0.008, uv_origin=world_uv0)
    for z_jamb in (-4.46, 4.46):
        b.add_box((-28.65, 0.056, z_jamb), (0.70, 0.112, 0.25), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)

    return b.finalize()


# ---------------------------------------------------------------------------
# 2. SM_Runner — Muted terracotta arrival runner (zero slits!) & limestone hearth apron
# ---------------------------------------------------------------------------
def build_runner(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Runner", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    # Central Arrival Terracotta Tile Runner: X in [-2.846, +2.846], Z in [-6.50, +6.36]
    # Exact flush seg_l abutment (ZERO gaps!) + continuous world-origin UV!
    n_seg = 4
    seg_l = (FLOOR_Z1 - FLOOR_Z0) / n_seg
    for i in range(n_seg):
        zc = FLOOR_Z0 + (i + 0.5) * seg_l
        b.add_box(
            (0.0, -0.009, zc),
            (2.0 * NAVE_X - 0.008, 0.024, seg_l),
            "terracotta_tile",
            grain="x",
            bevel=0.0,
            uv_origin=world_uv0,
        )

    # Fireside Lounge Flush Honed Limestone Hearth Apron Slab centered symmetrically under the 4.26m bench (X=-16.05)
    b.add_box((-16.05, 0.008, 5.375), (4.66, 0.018, 1.15), "limestone_tile", grain="x", bevel=0.004, uv_origin=world_uv0)
    b.add_box((-16.05, 0.009, 4.795), (4.68, 0.016, 0.022), "brass", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 3. SM_Terrace — Sunlit Exterior Limestone Infinity Terrace, Recessed Plunge Basins & Karst Cheek Walls
# ---------------------------------------------------------------------------
# Three shallow infinity plunge/reflection basins inset along the seaward edge,
# splitting cleanly around the arrival stone cheek piers & return benches while
# preserving a dramatic central mirror water edge right across the arrival vista.
POOL_BASINS = [
    (-28.75, -5.25),  # West resort plunge/reflection basin
    (-2.94, 2.94),    # Central arrival infinity mirror trough
    (5.25, 16.45),    # East resort plunge/reflection basin
]
POOL_Z0, POOL_Z1 = -10.62, -9.72  # Also in infinity_pool.gdshader
POOL_FLOOR_Y = TERRACE_Y - 0.120  # -0.144m (12cm recessed basin depth)
POOL_WATER_Y = TERRACE_Y - 0.020  # -0.044m (2cm below limestone deck)


def build_terrace(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Terrace", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    ter_w = FLOOR_X1 - FLOOR_X0
    ter_d = TERRACE_Z1 - TERRACE_Z0
    ter_zc = (TERRACE_Z0 + TERRACE_Z1) * 0.5

    # 1) Main south walkable honed limestone terrace deck
    walk_d = TERRACE_Z1 - POOL_Z1
    walk_zc = (POOL_Z1 + TERRACE_Z1) * 0.5
    n_panels = 12
    pw = ter_w / n_panels
    for i in range(n_panels):
        px = FLOOR_X0 + (i + 0.5) * pw
        b.add_box(
            (px, TERRACE_Y - 0.11, walk_zc),
            (pw, 0.22, walk_d),
            "limestone_tile",
            grain="x",
            bevel=0.0,
            uv_origin=world_uv0,
        )

    # 2) Narrow north limestone curb strip carrying the frameless glass balustrade
    curb_d = POOL_Z0 - TERRACE_Z0
    curb_zc = (TERRACE_Z0 + POOL_Z0) * 0.5
    for i in range(n_panels):
        px = FLOOR_X0 + (i + 0.5) * pw
        b.add_box(
            (px, TERRACE_Y - 0.11, curb_zc),
            (pw, 0.22, curb_d),
            "limestone_tile",
            grain="x",
            bevel=0.0,
            uv_origin=world_uv0,
        )

    # 3) Solid limestone deck islands between the 3 recessed water basins (under flank & arrival cheek walls/benches)
    pool_d = POOL_Z1 - POOL_Z0
    pool_zc = (POOL_Z0 + POOL_Z1) * 0.5
    solid_islands = [
        (FLOOR_X0, POOL_BASINS[0][0]),
        (POOL_BASINS[0][1], POOL_BASINS[1][0]),
        (POOL_BASINS[1][1], POOL_BASINS[2][0]),
        (POOL_BASINS[2][1], FLOOR_X1),
    ]
    for ix0, ix1 in solid_islands:
        b.add_box(
            ((ix0 + ix1) * 0.5, TERRACE_Y - 0.11, pool_zc),
            (ix1 - ix0, 0.22, pool_d),
            "limestone_tile",
            grain="x",
            bevel=0.0,
            uv_origin=world_uv0,
        )

    # 4) Recessed honed limestone infinity plunge/reflection basins & crisp bullnose coping rims
    for bx0, bx1 in POOL_BASINS:
        bw = bx1 - bx0
        bxc = (bx0 + bx1) * 0.5
        # Recessed basin floor slab (top at POOL_FLOOR_Y = -0.144m, thickness 0.12m)
        n_seg = max(1, int(round(bw / 4.2)))
        sw = bw / n_seg
        for i in range(n_seg):
            sx = bx0 + (i + 0.5) * sw
            b.add_box(
                (sx, POOL_FLOOR_Y - 0.06, pool_zc),
                (sw + 0.02, 0.12, pool_d + 0.02),
                "limestone_tile",
                grain="x",
                bevel=0.0,
                uv_origin=world_uv0,
            )
        # Raised honed limestone bullnose coping rim along south, north, west & east edges of each basin
        cop_h = 0.022
        cop_y = TERRACE_Y + cop_h * 0.5
        cop_w = 0.095
        b.add_box((bxc, cop_y, POOL_Z1 + cop_w * 0.5 - 0.015), (bw + cop_w * 2.0 - 0.02, cop_h, cop_w), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
        b.add_box((bxc, cop_y, POOL_Z0 - 0.025), (bw + cop_w * 2.0 - 0.02, cop_h, 0.068), "limestone_tile", grain="x", bevel=0.005, uv_origin=world_uv0)
        for ex in (bx0 - cop_w * 0.5 + 0.015, bx1 + cop_w * 0.5 - 0.015):
            b.add_box((ex, cop_y, pool_zc), (cop_w, cop_h, pool_d - 0.02), "limestone_tile", grain="z", bevel=0.006, uv_origin=world_uv0)

    # Crisp honed limestone infinity edge coping lip along North drop
    b.add_box(((FLOOR_X0 + FLOOR_X1) * 0.5, TERRACE_Y - 0.015, TERRACE_Z0 - 0.04), (ter_w + 0.24, 0.09, 0.18), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
    # Slim dark-bronze glass-railing base shoe channel terminating flush at inner stone cheek wall faces (X in [-28.92, +16.62])
    rail_x0, rail_x1 = -28.92, 16.62
    rail_xc = (rail_x0 + rail_x1) * 0.5
    rail_w = rail_x1 - rail_x0
    b.add_box((rail_xc, TERRACE_Y + 0.045, TERRACE_Z0 + 0.10), (rail_w, 0.09, 0.075), "bronze_frame", grain="x", bevel=0.004)
    # Subtle bronze handrail posts terminating flush inside stone cheek walls
    for px in (-28.90, -23.6, -18.6, -12.2, -7.5, -3.25, 3.25, 7.5, 12.2, 16.60):
        b.add_box((px, TERRACE_Y + 0.52, TERRACE_Z0 + 0.10), (0.042, 0.96, 0.055), "bronze_frame", grain="y")
    # Razor-thin bronze top cap rail on the infinity glass balustrade (Y = 1.00m)
    b.add_box((rail_xc, TERRACE_Y + 1.00, TERRACE_Z0 + 0.10), (rail_w, 0.026, 0.042), "bronze_frame", grain="x")

    # Low rough-dressed honey karst stone flank cheek walls & built-in limestone coping (matching day & night targets!)
    # Far West & Far East terrace cheek walls (H = 0.84m)
    for x_wall in (FLOOR_X0 + 0.28, FLOOR_X1 - 0.28):
        b.add_box((x_wall, TERRACE_Y + 0.40, ter_zc), (0.52, 0.80, ter_d - 0.04), "cliff_limestone", grain="z", bevel=0.012, uv_origin=world_uv0)
        b.add_box((x_wall, TERRACE_Y + 0.835, ter_zc), (0.60, 0.075, ter_d + 0.04), "limestone_tile", grain="z", bevel=0.008, uv_origin=world_uv0)

    # Low Mediterranean honey karst stone arrival terrace piers & bench cheeks flanking the central vista
    # Mirrors the iconic low stone terrace walls with warm lanterns in both concept images!
    for sx in (-1, 1):
        cx = sx * 3.30
        b.add_box((cx, TERRACE_Y + 0.34, POOL_Z1 + 0.5), (0.50, 0.68, 2.56), "cliff_limestone", grain="z", bevel=0.012, uv_origin=world_uv0)
        b.add_box((cx, TERRACE_Y + 0.715, POOL_Z1 + 0.5), (0.58, 0.072, 2.64), "limestone_tile", grain="z", bevel=0.008, uv_origin=world_uv0)
        # Short return stone bench wing facing the sea bay (X = +-3.55..+-5.05)
        b.add_box((sx * 4.30, TERRACE_Y + 0.24, POOL_Z1 - 0.60), (1.50, 0.48, 0.48), "cliff_limestone", grain="x", bevel=0.010, uv_origin=world_uv0)
        b.add_box((sx * 4.30, TERRACE_Y + 0.51, POOL_Z1 - 0.60), (1.56, 0.065, 0.54), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)

    return b.finalize()


# ---------------------------------------------------------------------------
# 3b. SM_InfinityWater — Shallow Reflective Infinity Plunge/Reflection Water Surface
# ---------------------------------------------------------------------------
def build_infinity_water(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_InfinityWater", matlib)
    for bx0, bx1 in POOL_BASINS:
        span = bx1 - bx0
        nx = max(4, int(round(span / 1.4)))
        # Slight 4mm overlap into the vertical basin stone walls prevents edge gaps
        b.add_water_plane(
            bx0 - 0.004,
            bx1 + 0.004,
            POOL_Z0 - 0.004,
            POOL_Z1 + 0.004,
            POOL_WATER_Y,
            "infinity_water",
            nx=nx,
            nz=2,
        )
    return b.finalize()


# ---------------------------------------------------------------------------
# 4. SM_Foundation — Cliffside Karst Limestone Retaining Plinth & Villa Apron (down to Y=-5.60)
# ---------------------------------------------------------------------------
def build_foundation(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Foundation", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))
    cx = (FLOOR_X0 + FLOOR_X1) * 0.5
    tot_w = FLOOR_X1 - FLOOR_X0
    z_n = TERRACE_Z0
    z_s = 6.36        # Aligns flush with south exterior lime-plaster wall (Z = 6.36)
    tot_d = z_s - z_n  # 16.16m
    zc = (z_n + z_s) * 0.5

    # Upper crisp whitewashed lime-plaster terrace apron fascia band (Y = -0.68..0.00, south face flush at Z = 6.36)
    apron_h = 0.68
    apron_y = -0.34
    b.add_box((cx, apron_y, z_n + 0.14), (tot_w + 0.12, apron_h, 0.30), "lime_plaster", grain="x", uv_origin=world_uv0)
    b.add_box((cx, apron_y, z_s - 0.15), (tot_w + 0.12, apron_h, 0.30), "lime_plaster", grain="x", uv_origin=world_uv0)
    for x_edge in (FLOOR_X0 + 0.14, FLOOR_X1 - 0.14):
        b.add_box((x_edge, apron_y, zc), (0.30, apron_h, tot_d + 0.10), "lime_plaster", grain="z", uv_origin=world_uv0)

    # Massive honey karst cliff limestone retaining walls descending cleanly down to Y = -5.65m!
    wall_h = 4.98
    wall_y = -0.66 - wall_h * 0.5  # -3.15
    n_x_seg = 6
    seg_w = tot_w / n_x_seg
    for i in range(n_x_seg):
        sx = FLOOR_X0 + (i + 0.5) * seg_w
        for z_edge in (z_n + 0.24, z_s - 0.24):
            b.add_box((sx, wall_y, z_edge), (seg_w, wall_h, 0.54), "cliff_limestone", grain="x", uv_origin=world_uv0)
    for x_edge in (FLOOR_X0 + 0.24, FLOOR_X1 - 0.24):
        b.add_box((x_edge, wall_y, zc), (0.54, wall_h, tot_d - 0.50), "cliff_limestone", grain="z", uv_origin=world_uv0)

    # Bold cliffside stone buttress pilasters along the north infinity drop & south cliff flank
    for x in COL_XS:
        for z_butt, sz in ((z_n - 0.08, -1), (z_s + 0.08, 1)):
            b.add_box((x, wall_y - 0.05, z_butt), (0.76, wall_h - 0.06, 0.44), "cliff_limestone", grain="y", bevel=0.018, uv_origin=world_uv0)
            b.add_box((x, -0.68, z_butt + sz * 0.03), (0.84, 0.12, 0.50), "limestone_tile", grain="x", bevel=0.010, uv_origin=world_uv0)

    return b.finalize()


# ---------------------------------------------------------------------------
# 5. SM_Columns — Sculpted Whitewashed Lime-Plaster Piers, Carved Limestone Imposts & Sweeping Arches
# ---------------------------------------------------------------------------
def _clamped_z_box(z: float, depth: float, max_z: float | None) -> tuple[float, float]:
    """Clamp a box's +Z face to max_z while keeping its -Z face anchored."""
    if max_z is None:
        return z, depth
    z0 = z - depth * 0.5
    z1 = min(z + depth * 0.5, max_z)
    return (z0 + z1) * 0.5, max(0.02, z1 - z0)


def _add_plaster_pier(
    b: PartBuilder,
    x: float,
    z: float,
    top_y: float,
    width: float = 0.44,
    depth: float = 0.44,
    max_z: float | None = None,
) -> None:
    world_uv0 = Vector((0.0, 0.0, 0.0))
    # Stepped 2-tier carved pale limestone base plinth relief (Y = 0..0.155), clamped flush on south exterior wall
    z_p1, d_p1 = _clamped_z_box(z, depth + 0.08, max_z)
    z_p2, d_p2 = _clamped_z_box(z, depth + 0.04, max_z)
    b.add_box((x, 0.054, z_p1), (width + 0.08, 0.108, d_p1), "limestone_tile", grain="x", bevel=0.009, uv_origin=world_uv0)
    b.add_box((x, 0.130, z_p2), (width + 0.04, 0.048, d_p2), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
    # Sculpted chamfered whitewashed lime-plaster shaft (extend down to Y = 0.0 on south exterior piers to avoid undercut notch)
    y0 = 0.0 if max_z is not None else 0.152
    shaft_h = top_y - y0
    b.add_box((x, y0 + shaft_h * 0.5, z), (width, shaft_h, depth), "lime_plaster", grain="y", bevel=0.018, uv_origin=world_uv0)


def _add_impost_capital(
    b: PartBuilder,
    x: float,
    y_spring: float,
    z: float,
    width: float = 0.44,
    depth: float = 0.44,
    max_z: float | None = None,
) -> None:
    """Carved stepped/beveled pale limestone arch impost capital molding wrapping a pier at its arch spring."""
    world_uv0 = Vector((0.0, 0.0, 0.0))
    # Lower astragal necking band
    z1, d1 = _clamped_z_box(z, depth + 0.044, max_z)
    b.add_box((x, y_spring - 0.094, z1), (width + 0.044, 0.032, d1), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
    # Stepped beveled echinus capital course
    z2, d2 = _clamped_z_box(z, depth + 0.084, max_z)
    b.add_box((x, y_spring - 0.052, z2), (width + 0.084, 0.052, d2), "limestone_tile", grain="x", bevel=0.010, uv_origin=world_uv0)
    # Crisp overhanging pale limestone abacus cap flush with arch spring line
    z3, d3 = _clamped_z_box(z, depth + 0.124, max_z)
    b.add_box((x, y_spring - 0.010, z3), (width + 0.124, 0.034, d3), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)


def build_columns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Columns", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    # 1) Perimeter & Nave Structural Whitewashed Lime-Plaster Piers + Carved Limestone Impost Capitals
    # Extend perimeter piers up to meet SM_RoofOuter cleanly (4.76m wings / 5.58m nave) with zero exterior step gap!
    # South perimeter trim clamps strictly to Z <= 6.34 (2cm inside SM_Walls exterior plaster face at 6.36).
    for x in COL_XS:
        is_nave = abs(abs(x) - NAVE_X) < 0.05
        top_y = 5.58 if is_nave else 4.76
        pw = 0.46 if is_nave else 0.42
        for z in (COL_Z_N, COL_Z_S):
            z_lim = 6.34 if z == COL_Z_S else None
            _add_plaster_pier(b, x, z, top_y, width=pw, depth=pw, max_z=z_lim)
            if is_nave:
                # Unified stepped limestone impost capital serving both side colonnade (2.98) & grand N/S arch (3.12)
                _add_impost_capital(b, x, 3.12, z, width=pw, depth=pw, max_z=z_lim)
            elif z == COL_Z_N:
                # North wing gallery arch impost capital at segmental bay arch spring (3.66m)
                _add_impost_capital(b, x, 3.66, z, width=pw, depth=pw)

    # Foreground Central Arrival Nave Piers at (X = +-2.85, Z = +1.00)
    for sx in (-1, 1):
        nx = sx * NAVE_X
        _add_plaster_pier(b, nx, 1.00, NAVE_CEIL_Y, width=0.46, depth=0.46)
        # Side colonnade arch impost capital at Y = 2.98m
        _add_impost_capital(b, nx, 2.98, 1.00, width=0.46, depth=0.46)
        # Refined inward-facing corbel impost bracket at transversal nave arch spring (Y = 3.55m)
        b.add_box((nx - sx * 0.245, 3.515, 1.00), (0.072, 0.044, 0.50), "limestone_tile", grain="z", bevel=0.008, uv_origin=world_uv0)
        b.add_box((nx - sx * 0.258, 3.548, 1.00), (0.095, 0.030, 0.54), "limestone_tile", grain="z", bevel=0.007, uv_origin=world_uv0)

    # Far West & Far East center gable piers at Z = 0.0
    for x in (-29.0, 16.8):
        _add_plaster_pier(b, x, 0.0, 4.76, width=0.42, depth=0.42)
    _add_impost_capital(b, 16.8, 3.62, 0.0, width=0.42, depth=0.42)

    # Inward Z-facing limestone impost brackets where the broad gallery zone arches (X = -12.2, -18.6) spring at Y = 3.22m
    for x_arch in (-12.2, -18.6):
        for z_pier, sz in ((COL_Z_N, 1), (COL_Z_S, -1)):
            b.add_box((x_arch, 3.185, z_pier + sz * 0.225), (0.46, 0.042, 0.068), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
            b.add_box((x_arch, 3.218, z_pier + sz * 0.238), (0.50, 0.030, 0.092), "limestone_tile", grain="x", bevel=0.007, uv_origin=world_uv0)

    # 2) HERO GRAND ARCHED CENTRAL ARRIVAL WINDOW SPANDREL (North Z = -6.20, X in [-2.62, +2.62])
    # Matches the iconic night concept photo: sweeping semicircular/elliptical Mediterranean arch framing the sea bay!
    b.add_arch_spandrel(
        center_spring=Vector((0.0, 3.12, COL_Z_N)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=NAVE_X - 0.22,  # 2.63m
        arch_rise=1.84,           # Crown at Y = 4.96m!
        y_top=NAVE_CEIL_Y,        # 5.42m
        depth=0.44,
        mat="lime_plaster",
        segments=18,
        uv_origin=world_uv0,
    )

    # Matching Grand Arched Arrival Portal Spandrel on South Wall (Z = +6.20, X in [-2.62, +2.62])
    b.add_arch_spandrel(
        center_spring=Vector((0.0, 3.12, COL_Z_S)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=NAVE_X - 0.22,
        arch_rise=1.84,
        y_top=NAVE_CEIL_Y,
        depth=0.44,
        mat="lime_plaster",
        segments=18,
        uv_origin=world_uv0,
    )

    # 3) HERO FOREGROUND TRANSVERSAL NAVE ARCH at Z = +1.00 (X in [-2.62, +2.62])
    # Sweeping overhead whitewashed plaster arch framing the arrival sightline just like the night target!
    b.add_arch_spandrel(
        center_spring=Vector((0.0, 3.55, 1.00)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=NAVE_X - 0.22,
        arch_rise=1.55,           # Crown at Y = 5.10m!
        y_top=NAVE_CEIL_Y,
        depth=0.42,
        mat="lime_plaster",
        segments=16,
        uv_origin=world_uv0,
    )

    # 4) HERO SIDE NAVE COLONNADE ARCHES along X = -2.85 and X = +2.85 (matching BOTH day & night targets!)
    # Two dramatic sweeping Mediterranean plaster arches along each flank of the arrival nave:
    # North nave side bay: Z in [-5.98, +0.78] (span 6.76m), South nave side bay: Z in [+1.22, +5.98] (span 4.76m)
    for sx in (-1, 1):
        nx = sx * NAVE_X
        # North side colonnade arch (Z = -5.98..+0.78, center Z = -2.60, half_span = 3.38m)
        b.add_arch_spandrel(
            center_spring=Vector((nx, 2.98, -2.60)),
            axis_horiz=Vector((0, 0, 1)),
            axis_depth=Vector((1, 0, 0)),
            half_span=3.38,
            arch_rise=1.36,       # Crown at Y = 4.34m (cleanly clears wing soffit at 4.58m!)
            y_top=NAVE_CEIL_Y,    # Closes the clerestory step cleanly up to raised nave ceiling 5.42m!
            depth=0.44,
            mat="lime_plaster",
            segments=18,
            uv_origin=world_uv0,
        )
        # South side colonnade arch (Z = +1.22..+5.98, center Z = +3.60, half_span = 2.38m)
        b.add_arch_spandrel(
            center_spring=Vector((nx, 2.98, 3.60)),
            axis_horiz=Vector((0, 0, 1)),
            axis_depth=Vector((1, 0, 0)),
            half_span=2.38,
            arch_rise=1.34,       # Crown at Y = 4.32m
            y_top=NAVE_CEIL_Y,
            depth=0.44,
            mat="lime_plaster",
            segments=14,
            uv_origin=world_uv0,
        )
        # Subtle recessed plastered cove cornice ledge & warm architectural uplight along upper nave!
        b.add_box((nx - sx * 0.26, 4.74, 0.0), (0.09, 0.05, 11.86), "lime_plaster", grain="z", uv_origin=world_uv0)
        b.add_box((nx - sx * 0.25, 4.775, 0.0), (0.032, 0.018, 11.76), "halo", grain="z")

    # 5) SCULPTED MEDITERRANEAN PLASTER ARCHES ACROSS WING GALLERY HEADERS (North Z = -6.20, East X = +16.8)
    # Shallow segmental whitewashed plaster lintel-arches framing each panoramic sea-view bay!
    for i in range(len(COL_XS) - 1):
        x0 = COL_XS[i] + 0.21
        x1 = COL_XS[i + 1] - 0.21
        if abs(COL_XS[i] + NAVE_X) < 0.05 and abs(COL_XS[i + 1] - NAVE_X) < 0.05:
            continue
        span = x1 - x0
        xc = (x0 + x1) * 0.5
        b.add_arch_spandrel(
            center_spring=Vector((xc, 3.66, COL_Z_N)),
            axis_horiz=Vector((1, 0, 0)),
            axis_depth=Vector((0, 0, 1)),
            half_span=span * 0.5,
            arch_rise=0.48,       # Gentle sweeping segmental arch, crown at 4.14m!
            y_top=WING_CEIL_Y,
            depth=0.40,
            mat="lime_plaster",
            segments=12,
            uv_origin=world_uv0,
        )

    # East Sea-View Gallery Arched Headers (X = +16.80, North & South bays)
    for z0, z1 in ((COL_Z_N + 0.21, -0.21), (0.21, COL_Z_S - 0.21)):
        zc = (z0 + z1) * 0.5
        b.add_arch_spandrel(
            center_spring=Vector((16.80, 3.62, zc)),
            axis_horiz=Vector((0, 0, 1)),
            axis_depth=Vector((1, 0, 0)),
            half_span=(z1 - z0) * 0.5,
            arch_rise=0.52,
            y_top=WING_CEIL_Y,
            depth=0.40,
            mat="lime_plaster",
            segments=12,
            uv_origin=world_uv0,
        )

    # 6) INTERIOR ARCHED ZONE PORTAL HEADERS at X = -12.2 (Arch Gallery <-> Fireside) & X = -18.6 (Fireside <-> Cliff Study)
    # Wide sweeping whitewashed plaster arches spanning over the central doorway & library!
    for x_arch in (-12.2, -18.6):
        b.add_arch_spandrel(
            center_spring=Vector((x_arch, 3.22, 0.0)),
            axis_horiz=Vector((0, 0, 1)),
            axis_depth=Vector((1, 0, 0)),
            half_span=5.98,
            arch_rise=0.92,       # Graceful low broad Mediterranean gallery arch crowning at 4.14m!
            y_top=WING_CEIL_Y,
            depth=0.38,
            mat="lime_plaster",
            segments=16,
            uv_origin=world_uv0,
        )

    # 7) Twin Recessed Arch Alcoves framing the Far West Study Walnut Bookcases (X = -28.76, Z = +-2.42)
    # Full-height plaster jamb piers (0..4.58m) + unified solid center pier (Z in [-0.48, +0.48], east face flush at X = -28.33)
    # so the Far West Study center pier sconce mounts cleanly on solid plaster with zero air gap!
    for z_jamb in (-4.46, 4.46):
        b.add_box((-28.66, WING_CEIL_Y * 0.5, z_jamb), (0.66, WING_CEIL_Y, 0.20), "lime_plaster", grain="y", uv_origin=world_uv0)
        # Carved pale limestone impost cap molding above bookcase cornice (Y = 3.745..3.815, cleanly clears 3.739m!)
        b.add_box((-28.63, 3.764, z_jamb), (0.72, 0.032, 0.25), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
        b.add_box((-28.61, 3.796, z_jamb), (0.76, 0.032, 0.28), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
    # Solid unified center plaster pier between the twin bookcases (Z = -0.48..+0.48, X = -28.99..-28.33)
    b.add_box((-28.66, WING_CEIL_Y * 0.5, 0.0), (0.66, WING_CEIL_Y, 0.96), "lime_plaster", grain="y", uv_origin=world_uv0)
    b.add_box((-28.65, 0.056, 0.0), (0.70, 0.112, 1.00), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
    b.add_box((-28.63, 3.764, 0.0), (0.72, 0.032, 1.01), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
    b.add_box((-28.61, 3.796, 0.0), (0.76, 0.032, 1.04), "limestone_tile", grain="x", bevel=0.006, uv_origin=world_uv0)
    for zc in (-2.42, 2.42):
        b.add_arch_spandrel(
            center_spring=Vector((-28.66, 3.78, zc)),
            axis_horiz=Vector((0, 0, 1)),
            axis_depth=Vector((1, 0, 0)),
            half_span=1.94,
            arch_rise=0.54,       # Crowns at 4.32m; spring 3.78m cleanly clears 3.739m walnut bookcase corners!
            y_top=WING_CEIL_Y,
            depth=0.66,
            mat="lime_plaster",
            segments=14,
            uv_origin=world_uv0,
        )
        # Tucked plaster cove uplight trough just behind each bookcase cornice washing up the arched lunette!
        b.add_box((-28.34, 3.748, zc), (0.045, 0.022, 3.68), "lime_plaster", grain="z", uv_origin=world_uv0)
        b.add_box((-28.39, 3.758, zc), (0.028, 0.016, 3.62), "halo", grain="z")

    return b.finalize()


# ---------------------------------------------------------------------------
# 6 & 7. SM_Mullions & SM_Glazing — Slim Dark-Bronze Panoramic & Arched Mediterranean Windows
# ---------------------------------------------------------------------------
def _add_bronze_window_bay(
    b_mul: PartBuilder,
    b_gla: PartBuilder,
    p0: Vector,
    p1: Vector,
    y_bot: float,
    y_top: float,
    n_cols: int,
    h_transoms: list[float],
    exterior_dir: Vector,
    arch_rise: float = 0.0,
    add_limestone_sill: bool = True,
    sliding_center: bool = False,
) -> None:
    """Slim dark-bronze architectural window bay (rectangular or segmental-arched head)."""
    delta = p1 - p0
    length = delta.length
    if length < 0.25 or y_top - y_bot < 0.25:
        return
    axis = delta / length
    mid = (p0 + p1) * 0.5
    out_n = exterior_dir.normalized()
    rot = Matrix((axis, Vector((0, 1, 0)), out_n)).transposed()
    half_span = length * 0.5
    h_side = y_top - y_bot
    yc_side = (y_bot + y_top) * 0.5

    # Bottom sill & vertical jambs
    sill_y = y_bot - 0.021 if sliding_center else y_bot + 0.024
    b_mul.add_box(Vector((mid.x, sill_y, mid.z)), (length, 0.048, 0.072), "bronze_frame", grain="x", rot=rot)
    for end_pt in (p0 + axis * 0.024, p1 - axis * 0.024):
        b_mul.add_box(Vector((end_pt.x, yc_side, end_pt.z)), (0.048, h_side, 0.072), "bronze_frame", grain="y", rot=rot)

    if arch_rise > 0.05:
        # Curved segmented bronze arch head frame following plaster intrados
        segs = 14 if length > 4.2 else 10
        prev_pt = None
        for i in range(segs + 1):
            ang = math.pi * i / segs
            u = -math.cos(ang) * half_span
            v = y_top + math.sin(ang) * arch_rise
            pt = Vector((mid.x, v, mid.z)) + axis * u
            if prev_pt is not None:
                b_mul.add_beam(prev_pt, pt, 0.072, 0.052, "bronze_frame")
            prev_pt = pt
    else:
        b_mul.add_box(Vector((mid.x, y_top - 0.024, mid.z)), (length, 0.048, 0.072), "bronze_frame", grain="x", rot=rot)

    # Interior vertical slim bronze mullions rising to exact arch curve
    for i in range(1, n_cols):
        t = i / n_cols
        u = (t - 0.5) * length
        pt = p0.lerp(p1, t)
        y_hi = y_top
        if arch_rise > 0.05:
            ratio = min(1.0, abs(u) / max(half_span, 0.01))
            y_hi = y_top + arch_rise * math.sqrt(max(0.0, 1.0 - ratio * ratio))
        mh = y_hi - y_bot - 0.05
        if mh > 0.15:
            b_mul.add_box(Vector((pt.x, y_bot + 0.025 + mh * 0.5, pt.z)), (0.036, mh, 0.062), "bronze_frame", grain="y", rot=rot)

    # Horizontal slim bronze transoms
    for ty in h_transoms:
        if y_bot + 0.15 < ty < y_top + arch_rise - 0.12:
            if ty <= y_top + 0.02:
                span_t = length - 0.06
            else:
                frac = (ty - y_top) / max(arch_rise, 0.01)
                span_t = 2.0 * half_span * math.sqrt(max(0.0, 1.0 - frac * frac)) - 0.06
            if span_t > 0.30:
                b_mul.add_box(Vector((mid.x, ty, mid.z)), (span_t, 0.032, 0.056), "bronze_frame", grain="x", rot=rot)

    # Honed cream limestone sill ledge (for picture windows)
    if add_limestone_sill and y_bot > 0.15:
        sill_c = Vector((mid.x, y_bot - 0.018, mid.z)) - out_n * 0.04
        b_mul.add_box(sill_c, (length + 0.10, 0.048, 0.36), "limestone_tile", grain="x", bevel=0.006, rot=rot)

    # Leave a real aperture between the two sidelights below the fanlight.
    if sliding_center:
        for side in (-1, 1):
            center = Vector((mid.x, yc_side, mid.z)) + axis * (side * length / 3)
            b_gla.add_box(center, (length / 3 - 0.03, h_side - 0.03, 0.014), "glass", grain="x", rot=rot)
    if arch_rise > 0.05:
        b_gla.add_arched_pane(
            Vector((mid.x, y_top, mid.z)),
            axis,
            out_n,
            half_span - 0.03,
            arch_rise - 0.02,
            y_top - 0.01 if sliding_center else y_bot + 0.03,
            0.014,
            "glass",
            segments=14 if length > 4.2 else 10,
        )
    else:
        b_gla.add_box(Vector((mid.x, yc_side, mid.z)), (length - 0.06, h_side - 0.06, 0.014), "glass", grain="x", rot=rot)


def build_terrace_leaf(matlib: MatLib, side: int) -> bpy.types.Object:
    b = PartBuilder("SM_SliderWest" if side < 0 else "SM_SliderEast", matlib)
    # Exterior track clears the fixed bronze glazing bars. The recessed finger
    # pulls sit on the meeting stiles, leaving the cove visible through both leaves.
    z = COL_Z_N - 0.075
    x = side * 0.44
    b.add_box((x, 1.56, z), (0.84, 3.05, 0.014), "glass", grain="x")
    for y in (0.032, 3.088):
        b.add_box((x, y, z), (0.88, 0.052, 0.054), "bronze_frame", grain="x")
    for edge in (0.016, 0.864):
        b.add_box((side * edge, 1.56, z), (0.032, 3.004, 0.045), "bronze_frame", grain="y")
    for face in (-1, 1):
        b.add_box((side * 0.016, 1.12, z + face * 0.025), (0.024, 0.42, 0.008), "brass", grain="y", bevel=0.002)
    return b.finalize()


def build_mullions_and_glazing(matlib: MatLib) -> tuple[bpy.types.Object, bpy.types.Object]:
    b_mul = PartBuilder("SM_Mullions", matlib)
    b_gla = PartBuilder("SM_Glazing", matlib)

    # 1) HERO NORTH PANORAMIC MEDITERRANEAN GLAZING WALL (Z = -6.20, facing -Z)
    for i in range(len(COL_XS) - 1):
        x0 = COL_XS[i] + 0.21
        x1 = COL_XS[i + 1] - 0.21
        is_nave_bay = abs(COL_XS[i] + NAVE_X) < 0.05 and abs(COL_XS[i + 1] - NAVE_X) < 0.05
        if is_nave_bay:
            # Grand Arched Central Arrival Window (matching Night concept photo!)
            # Wide open center bay (1.76m) with fine side-pane transoms framing the turquoise bay & yacht!
            _add_bronze_window_bay(
                b_mul, b_gla,
                Vector((x0, 0.0, COL_Z_N)), Vector((x1, 0.0, COL_Z_N)),
                -0.004, 3.12, n_cols=3, h_transoms=[3.12],
                exterior_dir=Vector((0, 0, -1)),
                arch_rise=1.84,
                add_limestone_sill=False,
                sliding_center=True,
            )
            # Subtle side-bay horizontal French-door glazing bars spanning cleanly from pier (+-2.63) to vertical mullion (+-0.88)
            for sx_bar in (-1.755, 1.755):
                for ty in (1.05, 2.08):
                    b_mul.add_box((sx_bar, ty, COL_Z_N), (1.75, 0.028, 0.050), "bronze_frame", grain="x")
        else:
            span = x1 - x0
            n_cols = max(2, int(round(span / 1.85)))
            _add_bronze_window_bay(
                b_mul, b_gla,
                Vector((x0, 0.0, COL_Z_N)), Vector((x1, 0.0, COL_Z_N)),
                -0.004, 3.66, n_cols=n_cols, h_transoms=[3.66],
                exterior_dir=Vector((0, 0, -1)),
                arch_rise=0.48,
                add_limestone_sill=False,
            )

    # 2) EXTERIOR INFINITY TERRACE FRAMELESS GLASS PARAPET PANES (terminating cleanly at inner stone faces -28.90..+16.60)
    ter_bays = [(-28.90, -23.6), (-23.6, -18.6), (-18.6, -12.2), (-12.2, -7.5), (-7.5, -3.25), (-3.25, 3.25), (3.25, 7.5), (7.5, 12.2), (12.2, 16.60)]
    for gx0, gx1 in ter_bays:
        b_gla.add_box(((gx0 + gx1) * 0.5, TERRACE_Y + 0.52, TERRACE_Z0 + 0.10), (gx1 - gx0 - 0.06, 0.92, 0.014), "glass", grain="x")

    # 3) EAST SEA-VIEW PANORAMIC WALL (X = +16.80, facing +X)
    for z0, z1 in ((COL_Z_N + 0.21, -0.21), (0.21, COL_Z_S - 0.21)):
        _add_bronze_window_bay(
            b_mul, b_gla,
            Vector((16.80, 0.0, z0)), Vector((16.80, 0.0, z1)),
            -0.004, 3.62, n_cols=3, h_transoms=[3.62],
            exterior_dir=Vector((1, 0, 0)),
            arch_rise=0.52,
            add_limestone_sill=False,
        )

    # 4) WEST CLIFF STUDY FLANK WINDOWS (X = -29.0, flanking twin Far West bookcases)
    for z0, z1 in ((COL_Z_N + 0.21, -4.46), (4.46, COL_Z_S - 0.21)):
        _add_bronze_window_bay(
            b_mul, b_gla,
            Vector((-29.0, 0.0, z0)), Vector((-29.0, 0.0, z1)),
            -0.004, 3.68, n_cols=2, h_transoms=[2.45],
            exterior_dir=Vector((-1, 0, 0)),
            arch_rise=0.0,
            add_limestone_sill=False,
        )

    # 5) SOUTH ARRIVAL ARCHED PORTAL GLAZING (Z = +6.20, X in [-2.63, +2.63])
    _add_bronze_window_bay(
        b_mul, b_gla,
        Vector((-NAVE_X + 0.21, 0.0, COL_Z_S)), Vector((NAVE_X - 0.21, 0.0, COL_Z_S)),
        -0.004, 3.12, n_cols=3, h_transoms=[2.35, 3.12],
        exterior_dir=Vector((0, 0, 1)),
        arch_rise=1.84,
        add_limestone_sill=False,
    )

    # 6) SOUTH HILLSIDE PICTURE WINDOWS (clear of Hearth & Server Rack Console!)
    south_picture_bays = [
        (-28.4, -24.2),
        (-23.0, -19.2),
        (-11.6, -8.1),
        (-6.9, -3.5),
        (8.1, 11.6),
        (12.8, 16.2),
    ]
    for wx0, wx1 in south_picture_bays:
        _add_bronze_window_bay(
            b_mul, b_gla,
            Vector((wx0, 0.0, COL_Z_S)), Vector((wx1, 0.0, COL_Z_S)),
            0.60, 2.98, n_cols=3, h_transoms=[1.82],
            exterior_dir=Vector((0, 0, 1)),
            arch_rise=0.0,
            add_limestone_sill=True,
        )

    return b_mul.finalize(), b_gla.finalize()


# ---------------------------------------------------------------------------
# 8. SM_Walls — Calm Matte Whitewashed Lime-Plaster Walls & Subtle Cycladic Niches
# ---------------------------------------------------------------------------
def build_walls(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Walls", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))
    # Extend solid wall tops to 4.76m so exterior walls overlap SM_RoofOuter deck cleanly (zero daylight sliver!)
    y_top = 4.76

    # South wall thickness sits uniformly in Z = [6.16, 6.36] (interior plaster 6.16, exterior 6.36 flush with foundation apron).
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
        # Lower solid plaster wall under window (Y = 0..0.58)
        b.add_box((xc, 0.29, 6.26), (w + 0.08, 0.58, 0.20), "lime_plaster", grain="x", uv_origin=world_uv0)
        # Upper solid plaster header above window (Y = 2.98..4.76)
        b.add_box((xc, (2.98 + y_top) * 0.5, 6.26), (w + 0.08, y_top - 2.98, 0.20), "lime_plaster", grain="x", uv_origin=world_uv0)

    # Full-height solid matte whitewashed lime-plaster piers between south windows & behind Rack Console
    solid_south_runs = [
        (-28.80, -28.40),
        (-24.20, -23.00),
        (-19.20, -18.55),
        (-12.45, -11.60),
        (-8.10, -6.90),
        (-3.50, -3.02),
        (3.02, 7.35),    # Calm matte lime-plaster backdrop behind Server Rack Console
        (7.65, 8.10),
        (11.60, 12.80),
        (16.20, 16.65),
    ]
    for x0, x1 in solid_south_runs:
        w = x1 - x0
        xc = (x0 + x1) * 0.5
        b.add_box((xc, y_top * 0.5, 6.26), (w + 0.04, y_top, 0.20), "lime_plaster", grain="x", uv_origin=world_uv0)
        # Subtle Cycladic recessed pilaster frame on wide wall behind Rack Console (calm, no busy stripes!)
        if w > 3.0:
            for px in (x0 + 0.16, x1 - 0.16):
                b.add_box((px, y_top * 0.5, 6.13), (0.18, y_top, 0.06), "lime_plaster", grain="y", uv_origin=world_uv0)

    # Continuous calm whitewashed lime-plaster wall behind Cycladic Hearth & Fireside Lounge (X in [-18.55, -12.45])
    # Exterior face sits flush at Z = 6.36 (Z = 6.16..6.36) so hearth rear masonry (<= 6.22) is 100% enclosed!
    b.add_box((-15.50, y_top * 0.5, 6.26), (6.14, y_top + 0.04, 0.20), "lime_plaster", grain="x", uv_origin=world_uv0)

    # Solid matte whitewashed lime-plaster backing wall behind Far West Study Bookcases (X = -29.0, Z in [-4.48, +4.48])
    b.add_box((-29.10, y_top * 0.5, 0.0), (0.22, y_top + 0.04, 8.98), "lime_plaster", grain="z", uv_origin=world_uv0)
    # West flank solid plaster headers above flank windows
    for z0, z1 in ((COL_Z_N + 0.21, -4.46), (4.46, COL_Z_S - 0.21)):
        b.add_box((-29.04, (3.68 + y_top) * 0.5, (z0 + z1) * 0.5), (0.28, y_top - 3.68, z1 - z0), "lime_plaster", grain="z", uv_origin=world_uv0)

    return b.finalize()


# ---------------------------------------------------------------------------
# 9. SM_Screens — Sculpted Mediterranean Lime-Plaster & Honey-Cedar Zone Screens
# ---------------------------------------------------------------------------
def _add_mediterranean_screen(b: PartBuilder, x: float, z0: float, z1: float, height: float = 3.20) -> None:
    length = abs(z1 - z0)
    zc = (z0 + z1) * 0.5
    # Honed cream limestone threshold base + brushed brass reveal
    b.add_box((x, 0.045, zc), (0.14, 0.09, length), "limestone_tile", grain="z", bevel=0.006)
    b.add_box((x, 0.015, zc), (0.155, 0.022, length + 0.02), "brass", grain="z")
    # Slim dark-bronze architectural frame
    b.add_box((x, height - 0.04, zc), (0.11, 0.08, length), "bronze_frame", grain="z", bevel=0.004)
    b.add_box((x, height * 0.5, z0 + 0.045), (0.11, height, 0.09), "bronze_frame", grain="y", bevel=0.004)
    b.add_box((x, height * 0.5, z1 - 0.045), (0.11, height, 0.09), "bronze_frame", grain="y", bevel=0.004)
    b.add_box((x, 2.38, zc), (0.08, 0.05, length - 0.16), "bronze_frame", grain="z")

    # Warm sun-bleached honey-cedar vertical louver slats inside dark-bronze frame
    n_slats = max(2, int((length - 0.22) / 0.16))
    step = (length - 0.22) / n_slats
    for i in range(n_slats):
        sz = z0 + 0.11 + (i + 0.5) * step
        b.add_box((x, 1.24, sz), (0.056, 2.20, 0.036), "coastal_cedar", grain="y")
        b.add_box((x, 2.77, sz), (0.056, 0.72, 0.036), "coastal_cedar", grain="y")


def build_screens(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Screens", matlib)
    # Between Arch Gallery & Fireside Lounge (X = -12.2): preserves wide 5.1m open doorway (Z in [-2.55, +2.55])!
    _add_mediterranean_screen(b, -12.2, -5.85, -2.55, height=3.20)
    _add_mediterranean_screen(b, -12.2, 2.55, 5.75, height=3.20)
    # South arrival threshold framing screens ONLY (North sea vista corridor X in [-2.85, 2.85] stays 100% OPEN!)
    _add_mediterranean_screen(b, -3.75, 3.65, 5.85, height=3.15)
    _add_mediterranean_screen(b, 3.55, 3.65, 5.85, height=3.15)
    return b.finalize()


# ---------------------------------------------------------------------------
# 10. SM_Hearth (HERO FEATURE) — Cycladic Sculpted Rounded Lime-Plaster Fireplace
# ---------------------------------------------------------------------------
def build_hearth(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Hearth", matlib)
    rng = random.Random(7129)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    hx, hz = HEARTH_X, HEARTH_Z  # (-15.50, 5.95)
    # Strict Z bounds (PR #332 lessons!):
    #   SM_Walls interior plaster face behind hearth is at Z = 6.16, exterior at Z = 6.36.
    #   Rear chimney plaster stops strictly at Z = 6.22 (< 6.36 exterior!).
    #   Soot-dark refractory back liner sits at Z = 6.08 (front face 6.05, back 6.11 -> cleanly IN FRONT of 6.16!).
    breast_w = 2.68
    front_z = 5.42
    back_z = 6.22
    breast_d = back_z - front_z  # 0.80m
    breast_zc = (front_z + back_z) * 0.5  # 5.82m

    fb_w = 1.38
    fb_y0 = 0.39
    fb_spring = 0.96
    fb_rise = 0.46  # Arched firebox crown at Y = 1.42m!

    # 1) Sculpted Rounded Cycladic Plaster Hearth Base & Honed Cream Limestone Hearth Bench (Y = 0..0.39)
    # Spans cleanly across fireplace + west olive-wood log niche (X in [-18.18, -13.92], Z in [5.20, 6.20])
    bench_xc = -16.05
    bench_w = 4.26
    b.add_box((bench_xc, 0.165, 5.72), (bench_w - 0.14, 0.33, 0.92), "lime_plaster", grain="x", bevel=0.045, uv_origin=world_uv0)
    b.add_box((bench_xc, 0.358, 5.70), (bench_w, 0.068, 1.00), "limestone_tile", grain="x", bevel=0.012, uv_origin=world_uv0)

    # 2) Lower Sculpted Cycladic Lime-Plaster Surround Cheeks & Split Arched Firebox Header (Y = 0.39..1.86)
    # Thin front lime-plaster arch surround (Z = 5.42..5.54) backed by soot-dark hearth_ash arched liner (Z = 5.54..6.10)
    # so ZERO bright cream crescent shows inside the firebox!
    cheek_w = (breast_w - fb_w) * 0.5  # 0.65m
    for sx in (-1, 1):
        cx_c = hx + sx * (fb_w * 0.5 + cheek_w * 0.5)
        b.add_box((cx_c, (fb_y0 + 1.86) * 0.5, breast_zc), (cheek_w, 1.86 - fb_y0, breast_d), "lime_plaster", grain="y", bevel=0.0, uv_origin=world_uv0)

    # Front lime-plaster arched surround face (Z = 5.42..5.54)
    b.add_arch_spandrel(
        center_spring=Vector((hx, fb_spring, 5.48)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=fb_w * 0.5,
        arch_rise=fb_rise,
        y_top=1.86,
        depth=0.12,
        mat="lime_plaster",
        segments=16,
        uv_origin=world_uv0,
    )
    # Soot-dark refractory arched firebox inner roof/hood liner (Z = 5.54..6.10)
    b.add_arch_spandrel(
        center_spring=Vector((hx, fb_spring, 5.82)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=fb_w * 0.5,
        arch_rise=fb_rise,
        y_top=1.86,
        depth=0.56,
        mat="hearth_ash",
        segments=16,
        uv_origin=world_uv0,
    )
    # Solid rear plaster masonry backing behind firebox strictly inside south wall (Z = 6.10..6.22 < 6.36)
    b.add_box((hx, (fb_y0 + 1.86) * 0.5, 6.16), (fb_w + 0.04, 1.86 - fb_y0, 0.12), "lime_plaster", grain="x", uv_origin=world_uv0)

    # 2b) Refined Carved Beveled Pale Limestone Arch Surround Molding & Slim Mantel Ledge on Cycladic Hearth
    # Vertical beveled pale limestone jamb casings framing the firebox opening (Y = 0.392..0.96)
    for sx in (-1, 1):
        jx = hx + sx * (fb_w * 0.5 + 0.046)
        b.add_box((jx, (fb_y0 + fb_spring) * 0.5, front_z - 0.012), (0.092, fb_spring - fb_y0, 0.064), "limestone_tile", grain="y", bevel=0.008, uv_origin=world_uv0)
        # Stepped limestone impost block at arch spring line (Y = 0.94..0.99)
        b.add_box((jx, fb_spring - 0.002, front_z - 0.018), (0.124, 0.046, 0.078), "limestone_tile", grain="x", bevel=0.007, uv_origin=world_uv0)
    # Continuous carved beveled pale limestone archivolt surround following exact firebox curve
    b.add_arch_surround(
        center_spring=Vector((hx, fb_spring, front_z - 0.012)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        rx_in=fb_w * 0.5 - 0.004,
        ry_in=fb_rise - 0.004,
        rx_out=fb_w * 0.5 + 0.094,
        ry_out=fb_rise + 0.094,
        depth=0.056,
        mat="limestone_tile",
        segments=16,
        uv_origin=world_uv0,
    )
    # Subtle carved pale limestone keystone crowning the firebox arch
    b.add_box((hx, fb_spring + fb_rise + 0.052, front_z - 0.022), (0.125, 0.125, 0.068), "limestone_tile", grain="y", bevel=0.009, uv_origin=world_uv0)

    # Slim refined stepped & beveled honed pale limestone mantel ledge (Y = 1.84..1.93, strictly Z <= 6.22!)
    mantel_front = front_z - 0.075
    mantel_d = back_z - mantel_front
    mantel_zc = (mantel_front + back_z) * 0.5
    b.add_box((hx, 1.858, mantel_zc + 0.018), (breast_w + 0.08, 0.036, mantel_d - 0.036), "limestone_tile", grain="x", bevel=0.007, uv_origin=world_uv0)
    b.add_box((hx, 1.902, mantel_zc), (breast_w + 0.16, 0.052, mantel_d), "limestone_tile", grain="x", bevel=0.009, uv_origin=world_uv0)

    # 3) Organic Continuous Sweeping Tapered Cycladic Sculpted Lime-Plaster Chimney Hood (Y = 1.90..4.66m!)
    # ONE continuous smoothly lofted rounded-corner plaster hood matching the Night concept photo!
    b.add_cycladic_hood(
        hx=hx,
        back_z=back_z,
        y0=1.90,
        y1=4.66,
        w0=2.66,
        d0=0.80,
        w1=1.40,
        d1=0.62,
        corner_r=0.14,
        mat="lime_plaster",
        y_steps=6,
        corner_segs=4,
        uv_origin=world_uv0,
    )

    # Exterior Cycladic Whitewashed Chimney Stack & Sculpted Cowl rising above the roof (Y = 4.62..6.12, strictly Z <= 6.22!)
    b.add_box((hx, 5.24, back_z - 0.34), (1.36, 1.24, 0.66), "lime_plaster", grain="y", bevel=0.035, uv_origin=world_uv0)
    # Four corner plaster cowl piers + Cycladic capped crown
    for sx in (-0.50, 0.50):
        for sz in (-0.20, 0.20):
            b.add_box((hx + sx, 6.00, back_z - 0.34 + sz), (0.20, 0.32, 0.18), "lime_plaster", grain="y")
    b.add_box((hx, 6.20, back_z - 0.34), (1.46, 0.12, 0.76), "lime_plaster", grain="x", bevel=0.025, uv_origin=world_uv0)
    b.add_box((hx, 6.27, back_z - 0.34), (1.28, 0.05, 0.58), "terracotta_tile", grain="x", bevel=0.008)

    # 4) Deep Soot-Dark Refractory Firebox Liner (CLEANLY IN FRONT OF SM_Walls Z = 6.16!)
    # Floor (Y = 0.39..0.43), Back liner (Z = 6.05..6.11), Side cheeks (Z = 5.54..6.10, rising to arch spring Y = 0.98)
    b.add_box((hx, fb_y0 + 0.022, 5.82), (fb_w - 0.02, 0.044, 0.58), "hearth_ash", grain="x")
    b.add_box((hx, 0.92, 6.08), (fb_w - 0.02, 1.06, 0.06), "hearth_ash", grain="x")
    for sx in (-1, 1):
        b.add_box((hx + sx * (fb_w * 0.5 - 0.024), 0.69, 5.82), (0.048, 0.60, 0.56), "hearth_ash", grain="z")

    # Minimalist dark-bronze fire grate + low dark ash mound + glowing embers + charred olive logs
    for gx in (-0.38, -0.19, 0.0, 0.19, 0.38):
        b.add_box((hx + gx, 0.51, 5.78), (0.024, 0.024, 0.42), "bronze_frame", grain="z")
        b.add_box((hx + gx, 0.56, 5.58), (0.024, 0.12, 0.024), "bronze_frame", grain="y")
    for gz in (5.62, 5.92):
        b.add_box((hx, 0.49, gz), (0.86, 0.024, 0.024), "bronze_frame", grain="x")
    for sx in (-0.40, 0.40):
        for sz in (5.62, 5.92):
            b.add_box((hx + sx, 0.45, sz), (0.028, 0.09, 0.028), "bronze_frame", grain="y")

    b.add_box((hx, 0.45, 5.78), (0.90, 0.042, 0.42), "hearth_ash", grain="x", bevel=0.014)
    for _ in range(8):
        ex = hx + rng.uniform(-0.30, 0.30)
        ez = 5.76 + rng.uniform(-0.10, 0.10)
        er = rng.uniform(0.052, 0.095)
        eh = rng.uniform(0.022, 0.042)
        b.add_box((ex, 0.47 + eh * 0.35, ez), (er * 1.2, eh, er), "ember", grain="x", bevel=0.008, rot=Euler((0, rng.uniform(0, 3.14), 0), "XYZ"))

    fire_logs = [
        (Vector((hx - 0.15, 0.56, 5.78)), 0.060, 0.64, Euler((0.08, 1.44, 0.14), "XYZ"), True),
        (Vector((hx + 0.16, 0.56, 5.74)), 0.058, 0.62, Euler((-0.07, 1.70, -0.10), "XYZ"), True),
        (Vector((hx + 0.01, 0.63, 5.75)), 0.054, 0.60, Euler((0.16, 1.24, 0.24), "XYZ"), True),
        (Vector((hx - 0.08, 0.68, 5.80)), 0.050, 0.52, Euler((-0.22, 1.92, 0.30), "XYZ"), False),
        (Vector((hx + 0.10, 0.70, 5.76)), 0.052, 0.54, Euler((0.26, 1.08, -0.24), "XYZ"), True),
    ]
    for lpos, lrad, llen, leul, lsplit in fire_logs:
        b.add_split_log(lpos, lrad, llen, leul.to_matrix(), segments=5, half_split=lsplit, bark_mat="hearth_ash", wood_mat="olive_bark")

    # 5) Sculpted Arched Cycladic Plaster Olive-Wood Log Niche on West Flank (X in [-18.12, -16.84], Y = 0.39..1.92)
    alc_x0, alc_x1 = -18.08, -16.84
    alc_xc = (alc_x0 + alc_x1) * 0.5
    # Flush plaster cheek pier + arched niche crown aligning cleanly with the fireplace mantel at Y = 1.92!
    b.add_box((alc_x0 - 0.14, 1.155, breast_zc + 0.04), (0.28, 1.53, breast_d - 0.08), "lime_plaster", grain="y", bevel=0.0, uv_origin=world_uv0)
    b.add_arch_spandrel(
        center_spring=Vector((alc_xc, 1.38, breast_zc + 0.04)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        half_span=(alc_x1 - alc_x0) * 0.5,
        arch_rise=0.40,
        y_top=1.92,
        depth=breast_d - 0.08,
        mat="lime_plaster",
        segments=14,
        uv_origin=world_uv0,
    )
    # Matching slim pale limestone arch trim & mantel cap tying log niche to fireplace surround
    niche_front_z = (breast_zc + 0.04) - (breast_d - 0.08) * 0.5
    b.add_arch_surround(
        center_spring=Vector((alc_xc, 1.38, niche_front_z - 0.008)),
        axis_horiz=Vector((1, 0, 0)),
        axis_depth=Vector((0, 0, 1)),
        rx_in=(alc_x1 - alc_x0) * 0.5 - 0.004,
        ry_in=0.396,
        rx_out=(alc_x1 - alc_x0) * 0.5 + 0.056,
        ry_out=0.456,
        depth=0.040,
        mat="limestone_tile",
        segments=14,
        uv_origin=world_uv0,
    )
    b.add_box((alc_xc - 0.14, 1.902, breast_zc + 0.03), ((alc_x1 - alc_x0) + 0.34, 0.044, breast_d - 0.02), "limestone_tile", grain="x", bevel=0.008, uv_origin=world_uv0)
    # Recessed matte plaster back liner cleanly in front of SM_Walls (Z = 6.10)
    b.add_box((alc_xc, 1.12, 6.10), (alc_x1 - alc_x0 + 0.02, 1.48, 0.04), "lime_plaster", grain="x", uv_origin=world_uv0)

    # Tightly stacked seasoned silvery-tan Mediterranean olive-wood split logs resting flush on the 0.392m limestone bench
    # and clipped cleanly inside the arched plaster niche curve!
    alc_half = (alc_x1 - alc_x0) * 0.5
    row_y = 0.392
    row_idx = 0
    while row_y < 1.66:
        log_r = rng.uniform(0.062, 0.074)
        # Compute horizontal chord available inside niche arch at top of this log row
        if row_y + log_r * 1.6 <= 1.38:
            span_half = alc_half - 0.02
        else:
            dy = (row_y + log_r * 1.45) - 1.38
            if dy >= 0.38:
                break
            span_half = (alc_half - 0.02) * math.sqrt(max(0.0, 1.0 - (dy / 0.39) ** 2))
        if span_half < 0.14:
            break
        x_lo = alc_xc - span_half
        x_hi = alc_xc + span_half
        lx = x_lo + (0.028 if row_idx % 2 == 1 else 0.0)
        while lx + 0.055 < x_hi:
            r_cur = rng.uniform(0.058, 0.072)
            if lx + r_cur * 1.72 > x_hi:
                r_cur = (x_hi - lx) * 0.55
                if r_cur < 0.042:
                    break
            half_s = rng.random() < 0.64
            # Keep bottom row flat-down or snugly tangent on bench top 0.392m (zero floating air gap!)
            if row_idx == 0:
                roll = 0.0 if half_s else rng.uniform(0.0, math.pi)
                cy_log = 0.392 + (0.002 if half_s else r_cur * 0.92)
            else:
                roll = rng.uniform(-0.35, 0.35) if half_s else rng.uniform(0.0, math.pi)
                cy_log = row_y + (0.004 if half_s else r_cur * 0.72)
            rot_log = Euler((rng.uniform(-0.03, 0.03), rng.uniform(-0.04, 0.04), roll), "XYZ").to_matrix()
            b.add_split_log(
                Vector((lx + r_cur * 0.88, cy_log, 5.82 + rng.uniform(-0.02, 0.02))),
                r_cur,
                0.50 + rng.uniform(-0.03, 0.03),
                rot_log,
                segments=4,
                half_split=half_s,
                bark_mat="olive_bark",
                wood_mat="split_wood",
            )
            lx += r_cur * 1.76
        row_y += log_r * (1.28 if row_idx == 0 else 1.46)
        row_idx += 1

    return b.finalize()


# ---------------------------------------------------------------------------
# 11. SM_RoofSoffit — Sun-Bleached Honey Cedar Plank Ceiling Soffit & Cove Lights
# ---------------------------------------------------------------------------
def build_roof_soffit(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofSoffit", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    # Central Raised Nave Honey-Cedar Plank Soffit constrained strictly inside exterior walls (Z in [-6.24, +6.20])
    z0_n, z1_n = -6.24, 6.20
    seg_z = (z1_n - z0_n) / 4.0
    for i in range(4):
        zc = z0_n + (i + 0.5) * seg_z
        b.add_box((0.0, NAVE_CEIL_Y + 0.05, zc), (2.0 * NAVE_X + 0.16, 0.10, seg_z), "coastal_cedar", grain="z", uv_origin=world_uv0)

    # East & West Wing Honey-Cedar Plank Ceiling Soffits constrained inside exterior walls (Z in [-6.24, +6.20])
    for x0, x1 in ((FLOOR_X0 + 0.45, -NAVE_X), (NAVE_X, FLOOR_X1 - 0.35)):
        span = x1 - x0
        n_seg = max(2, int(round(span / 4.5)))
        pw = span / n_seg
        for i in range(n_seg):
            xc = x0 + (i + 0.5) * pw
            b.add_box((xc, WING_CEIL_Y + 0.05, -0.02), (pw, 0.10, 12.44), "coastal_cedar", grain="z", uv_origin=world_uv0)

    # Subtle recessed warm linear cove lighting along North & South wing ceiling edges
    # South west-wing cove splits cleanly around the Cycladic chimney hood (X in [-16.4, -14.6])!
    b.add_box(((-28.8 - NAVE_X - 0.3) * 0.5, WING_CEIL_Y - 0.015, -5.94), (25.5, 0.022, 0.042), "halo", grain="x")
    b.add_box(((NAVE_X + 0.3 + 16.6) * 0.5, WING_CEIL_Y - 0.015, -5.94), (13.3, 0.022, 0.042), "halo", grain="x")
    b.add_box(((-28.8 - 16.4) * 0.5, WING_CEIL_Y - 0.015, 5.94), (12.4, 0.022, 0.042), "halo", grain="x")
    b.add_box(((-14.6 - NAVE_X - 0.3) * 0.5, WING_CEIL_Y - 0.015, 5.94), (11.45, 0.022, 0.042), "halo", grain="x")
    b.add_box(((NAVE_X + 0.3 + 16.6) * 0.5, WING_CEIL_Y - 0.015, 5.94), (13.3, 0.022, 0.042), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 12. SM_RoofTrusses — Honey-Cedar Pergola Beams, Cross-Joists & Exterior Terrace Pergola Eaves!
# ---------------------------------------------------------------------------
def build_roof_trusses(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofTrusses", matlib)

    # 1) HERO CENTRAL ARRIVAL NAVE HONEY-CEDAR BEAMS & CROSS-JOISTS (matching Day & Night targets!)
    # 5 main longitudinal N-S honey cedar beams across the nave (X = -2.10, -1.05, 0.0, +1.05, +2.10)
    # extending smoothly out over the north terrace eaves to Z = -8.25!
    for bx in (-2.10, -1.05, 0.0, 1.05, 2.10):
        b.add_box((bx, NAVE_BEAM_Y + 0.04, -1.08), (0.16, 0.24, 14.34), "cedar_beam", grain="z", bevel=0.008)
    # Transverse E-W cedar cross-joists inside the nave ceiling (tucked neatly between main beams!)
    for bz in (-5.35, -3.95, -2.55, -1.15, 0.25, 2.35, 3.75, 5.15):
        b.add_box((0.0, NAVE_CEIL_Y - 0.075, bz), (2.0 * NAVE_X - 0.16, 0.14, 0.11), "coastal_cedar", grain="x", bevel=0.005)
    # Exterior North Nave Cantilevered Pergola Slats (Z = -6.55..-8.15) casting diagonal Mediterranean sun stripes!
    for pz in (-6.65, -7.00, -7.35, -7.70, -8.05):
        b.add_box((0.0, NAVE_BEAM_Y + 0.14, pz), (2.0 * NAVE_X + 0.20, 0.075, 0.095), "coastal_cedar", grain="x", bevel=0.004)
    # Exterior pergola front fascia beam
    b.add_box((0.0, NAVE_BEAM_Y + 0.04, -8.28), (2.0 * NAVE_X + 0.36, 0.22, 0.12), "cedar_beam", grain="x", bevel=0.008)

    # 2) EAST & WEST WING EXPOSED HONEY-CEDAR PERGOLA BEAMS & CROSS-JOISTS (Y = 4.24..4.58m!)
    # Placed cleanly clear of Far West bookcase plaster arches (X=-28.33), interior gallery arches (X=-18.6, -12.2),
    # and symmetrically framing the Cycladic chimney hood (X in [-16.25, -14.75]) at -17.0 and -14.0!
    wing_beam_xs = [
        -27.6, -25.8, -24.0, -22.2, -20.4,
        -17.0, -14.0, -10.8, -9.0, -7.2, -5.4, -3.6,
        3.6, 5.4, 7.2, 9.0, 10.8, 12.8, 14.8, 16.4,
    ]
    for bx in wing_beam_xs:
        b.add_box((bx, WING_BEAM_Y + 0.02, -1.04), (0.14, 0.24, 14.24), "cedar_beam", grain="z", bevel=0.006)

    # E-W secondary cedar cross-joists spanning West & East wing ceilings (tactile coffered pergola rhythm!)
    for bz in (-4.80, -3.20, -1.60, 0.0, 1.60, 3.20, 4.80):
        b.add_box(((-29.0 - NAVE_X) * 0.5, WING_CEIL_Y - 0.075, bz), (26.05, 0.13, 0.095), "coastal_cedar", grain="x")
        b.add_box(((NAVE_X + 16.8) * 0.5, WING_CEIL_Y - 0.075, bz), (13.85, 0.13, 0.095), "coastal_cedar", grain="x")

    # Exterior North Wing Cantilevered Sun-Pergola Louvers (Z = -6.55..-8.05) + front cedar tie beam!
    for pz in (-6.68, -7.04, -7.40, -7.76):
        b.add_box(((-29.3 - NAVE_X - 0.15) * 0.5, WING_BEAM_Y + 0.13, pz), (26.20, 0.068, 0.088), "coastal_cedar", grain="x")
        b.add_box(((NAVE_X + 0.15 + 17.0) * 0.5, WING_BEAM_Y + 0.13, pz), (14.00, 0.068, 0.088), "coastal_cedar", grain="x")
    b.add_box(((-29.3 - NAVE_X - 0.15) * 0.5, WING_BEAM_Y + 0.02, -8.18), (26.35, 0.20, 0.12), "cedar_beam", grain="x", bevel=0.008)
    b.add_box(((NAVE_X + 0.15 + 17.0) * 0.5, WING_BEAM_Y + 0.02, -8.18), (14.15, 0.20, 0.12), "cedar_beam", grain="x", bevel=0.008)

    return b.finalize()


# ---------------------------------------------------------------------------
# 13. SM_RoofOuter — Flat Cycladic Whitewashed Lime-Plaster Roof & Terracotta-Capped Parapets
# ---------------------------------------------------------------------------
def build_roof_outer(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RoofOuter", matlib)
    world_uv0 = Vector((0.0, 0.0, 0.0))

    # 1) Raised Central Nave Flat Cycladic Roof Deck & Parapet (X in [-3.15, +3.15], Z in [-6.55, +6.45])
    b.add_box((0.0, NAVE_CEIL_Y + 0.19, -0.05), (6.30, 0.18, 13.00), "lime_plaster", grain="x", uv_origin=world_uv0)
    # Parapet perimeter walls around raised nave roof
    for sz_pos in (-6.42, 6.32):
        b.add_box((0.0, (ROOF_NAVE_TOP + ROOF_NAVE_PARAPET) * 0.5, sz_pos), (6.34, ROOF_NAVE_PARAPET - ROOF_NAVE_TOP, 0.26), "lime_plaster", grain="x", uv_origin=world_uv0)
        b.add_box((0.0, ROOF_NAVE_PARAPET + 0.03, sz_pos), (6.42, 0.06, 0.34), "terracotta_tile", grain="x", bevel=0.008)
    for sx in (-1, 1):
        # Extend raised nave side clerestory parapet wall cleanly down to WING_CEIL_Y (4.58) for watertight step!
        nave_side_h = ROOF_NAVE_PARAPET - WING_CEIL_Y
        b.add_box((sx * 3.02, WING_CEIL_Y + nave_side_h * 0.5, -0.05), (0.26, nave_side_h, 12.80), "lime_plaster", grain="z", uv_origin=world_uv0)
        b.add_box((sx * 3.02, ROOF_NAVE_PARAPET + 0.03, -0.05), (0.34, 0.06, 12.74), "terracotta_tile", grain="z", bevel=0.008)

    # 2) East & West Wing Flat Cycladic Roof Decks & Whitewashed Parapets
    for x0, x1 in ((FLOOR_X0 - 0.15, -NAVE_X - 0.12), (NAVE_X + 0.12, FLOOR_X1 + 0.15)):
        span = x1 - x0
        xc = (x0 + x1) * 0.5
        n_seg = max(2, int(round(span / 6.5)))
        pw = span / n_seg
        for i in range(n_seg):
            px = x0 + (i + 0.5) * pw
            b.add_box((px, WING_CEIL_Y + 0.19, -0.05), (pw, 0.18, 13.00), "lime_plaster", grain="x", uv_origin=world_uv0)
        # North & South wing roof parapets + warm terracotta coping caps
        for sz_pos in (-6.42, 6.32):
            b.add_box((xc, (ROOF_WING_TOP + ROOF_WING_PARAPET) * 0.5, sz_pos), (span, ROOF_WING_PARAPET - ROOF_WING_TOP, 0.26), "lime_plaster", grain="x", uv_origin=world_uv0)
            b.add_box((xc, ROOF_WING_PARAPET + 0.03, sz_pos), (span + 0.08, 0.06, 0.34), "terracotta_tile", grain="x", bevel=0.008)

    # Far West & Far East end parapets
    for x_end in (FLOOR_X0 - 0.02, FLOOR_X1 + 0.02):
        b.add_box((x_end, (ROOF_WING_TOP + ROOF_WING_PARAPET) * 0.5, -0.05), (0.26, ROOF_WING_PARAPET - ROOF_WING_TOP, 12.60), "lime_plaster", grain="z", uv_origin=world_uv0)
        b.add_box((x_end, ROOF_WING_PARAPET + 0.03, -0.05), (0.34, 0.06, 12.74), "terracotta_tile", grain="z", bevel=0.008)

    return b.finalize()


# ---------------------------------------------------------------------------
# 14. SM_Lanterns — Alabaster Globe Pendants, Sculpted Pier Sconces & Resort Terrace Lanterns
# ---------------------------------------------------------------------------
def _add_alabaster_globe_pendant(
    b: PartBuilder,
    x: float,
    z: float,
    y_bot: float,
    radius: float,
) -> None:
    """Spherical frosted alabaster globe pendant on slim bronze drop rod (exact Night concept target!)."""
    y_center = y_bot + radius
    y_top = y_bot + 2.0 * radius
    y_ceil = ceil_y_at(x) - 0.02

    # Slim dark-bronze ceiling canopy rose + slender drop rod
    rod_h = max(0.22, y_ceil - (y_top + 0.03))
    b.add_frustum((x, y_top + 0.03, z), 0.008, 0.008, rod_h, 6, "bronze_frame", smooth=True)
    b.add_frustum((x, y_ceil - 0.04, z), 0.052, 0.062, 0.042, 8, "bronze_frame", smooth=True)

    # Brushed-brass & dark-bronze crown socket collar hugging the top of the alabaster sphere
    b.add_frustum((x, y_top - 0.015, z), radius * 0.30, radius * 0.22, 0.038, 10, "bronze_frame", smooth=True)
    b.add_frustum((x, y_top - 0.024, z), radius * 0.34, radius * 0.32, 0.014, 10, "brass", smooth=True)

    # Smooth spherical frosted alabaster globe diffuser (9-ring lathe)
    n_rings = 8
    globe_prof = []
    for k in range(n_rings + 1):
        # Latitude from -82 deg to +82 deg so pole caps stay non-degenerate for UV2!
        lat = -0.45 * math.pi + 0.90 * math.pi * (k / n_rings)
        r = max(0.018, math.cos(lat) * radius)
        y = y_center + math.sin(lat) * radius
        globe_prof.append((r, y))
    b.add_lathe((x, 0.0, z), globe_prof, 12, "alabaster_glass", smooth=True, cap_bottom=True, cap_top=True)


def _add_pier_sconce(
    b: PartBuilder,
    pos: tuple[float, float, float],
    normal_dir: tuple[float, float, float],
) -> None:
    """Sculpted honed limestone/travertine & frosted alabaster architectural wall-washer sconce."""
    n = Vector(normal_dir).normalized()
    up = Vector((0.0, 1.0, 0.0))
    right = up.cross(n).normalized()
    rot = Matrix((right, up, n)).transposed()
    base = Vector(pos)

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    # Recessed dark-bronze wall mounting backplate flush against the lime-plaster pier
    b.add_box(lp(0.0, 0.0, 0.010), (0.122, 0.35, 0.020), "bronze_frame", grain="y", bevel=0.004, rot=rot)
    # Brushed-brass architectural collar rings top & bottom + warm brass side reveal trim
    for sy in (-0.160, 0.160):
        b.add_box(lp(0.0, sy, 0.058), (0.146, 0.020, 0.096), "brass", grain="x", bevel=0.004, rot=rot)
    # Sculpted honed travertine/limestone outer architectural cradle flanks (casting warm indirect up/down wash!)
    for sx in (-0.058, 0.058):
        b.add_box(lp(sx, 0.0, 0.058), (0.034, 0.36, 0.098), "limestone_tile", grain="y", bevel=0.006, rot=rot)
    # Chamfered front limestone baffle rib framing a generous warm frosted alabaster light reveal
    b.add_box(lp(0.0, 0.0, 0.100), (0.056, 0.31, 0.022), "limestone_tile", grain="y", bevel=0.006, rot=rot)
    # Warm glowing frosted alabaster inner wall-washer diffuser (visible at top, bottom & vertical side reveals)
    b.add_box(lp(0.0, 0.0, 0.060), (0.092, 0.382, 0.068), "alabaster_glass", grain="y", bevel=0.006, rot=rot)


def _add_terrace_lantern(b: PartBuilder, x: float, y_base: float, z: float) -> None:
    """Architectural dark-bronze & warm frosted glass Mediterranean terrace lantern (Night target!)."""
    b.add_box((x, y_base + 0.018, z), (0.24, 0.036, 0.24), "bronze_frame", grain="x", bevel=0.004)
    b.add_box((x, y_base + 0.39, z), (0.24, 0.034, 0.24), "bronze_frame", grain="x", bevel=0.004)
    b.add_box((x, y_base + 0.43, z), (0.14, 0.045, 0.14), "bronze_frame", grain="x", bevel=0.004)
    for sx in (-0.10, 0.10):
        for sz in (-0.10, 0.10):
            b.add_box((x + sx, y_base + 0.205, z + sz), (0.020, 0.34, 0.020), "bronze_frame", grain="y")
    # Warm glowing candle-lantern diffuser core
    b.add_frustum((x, y_base + 0.05, z), 0.068, 0.064, 0.28, 8, "alabaster_glass", smooth=True)


def _add_resort_floor_lantern(b: PartBuilder, x: float, y_base: float, z: float, height: float = 0.58) -> None:
    """Sculpted tapered bronze & woven honey-cedar resort floor lantern with open hurricane crown & candle."""
    r_bot = 0.145 * (height / 0.58)
    r_mid = 0.185 * (height / 0.58)
    r_top = 0.128 * (height / 0.58)
    # Dark-bronze footing base & open-top hollow crown collar (never a closed lid!)
    b.add_frustum((x, y_base, z), r_bot, r_bot * 1.03, 0.036, 10, "bronze_frame", smooth=True)
    ring_prof = [
        (r_top * 1.04, height - 0.042),
        (r_top * 1.02, height - 0.006),
        (r_top * 0.80, height - 0.006),
        (r_top * 0.82, height - 0.042),
    ]
    b.add_lathe((x, y_base, z), ring_prof, 10, "bronze_frame", smooth=True, cap_bottom=False, cap_top=False)
    # 8 tapered curved woven-rib cedar/bronze cage staves bulging gracefully at waist
    n_ribs = 8
    y_mid = y_base + height * 0.46
    for i in range(n_ribs):
        ang = 2.0 * math.pi * i / n_ribs
        ca, sa = math.cos(ang), math.sin(ang)
        p0 = Vector((x + ca * r_bot * 0.94, y_base + 0.028, z + sa * r_bot * 0.94))
        p1 = Vector((x + ca * r_mid, y_mid, z + sa * r_mid))
        p2 = Vector((x + ca * r_top * 0.95, y_base + height - 0.026, z + sa * r_top * 0.95))
        mat_rib = "coastal_cedar" if i % 2 == 0 else "bronze_frame"
        b.add_beam(p0, p1, 0.016, 0.016, mat_rib)
        b.add_beam(p1, p2, 0.016, 0.016, mat_rib)
    # Warm glowing frosted alabaster inner hurricane pillar candle
    b.add_frustum((x, y_base + 0.055, z), r_bot * 0.50, r_bot * 0.46, height * 0.62, 10, "alabaster_glass", smooth=True)


def build_lanterns(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Lanterns", matlib)
    # 12 desk station alabaster globe pendants
    for x, z in DESK_SLOTS:
        _add_alabaster_globe_pendant(b, x, z, y_bot=2.96, radius=0.145)
    # 4 hero cathedral arrival nave alabaster globes (matching the Night concept photo!)
    for x, z in ((-1.82, -3.55), (1.82, -3.55), (-1.82, 2.35), (1.82, 2.35)):
        _add_alabaster_globe_pendant(b, x, z, y_bot=3.48, radius=0.195)
    # 2 focal lounge alabaster globes over Fireside & East Sea-View coffee tables
    _add_alabaster_globe_pendant(b, -15.50, -0.35, y_bot=3.12, radius=0.185)
    _add_alabaster_globe_pendant(b, 14.05, -1.85, y_bot=3.08, radius=0.165)

    # 15 sculpted travertine/frosted alabaster architectural pier wall-washer sconces (Y = 2.18m)
    # Every sconce mounts flush on solid plaster with clear open room frontage (no screen posts, signs, or neons!).
    # 6 nave piers facing inward toward central arrival hall
    for z_pier in (COL_Z_N, 1.00, COL_Z_S):
        _add_pier_sconce(b, (-NAVE_X + 0.23, 2.18, z_pier), (1.0, 0.0, 0.0))
        _add_pier_sconce(b, (NAVE_X - 0.23, 2.18, z_pier), (-1.0, 0.0, 0.0))
    # 2 open north wing piers (clear of NEON_POSITIONS at 7.5/-7.5/-23.6 and SM_Screens at -12.2) facing inward (+Z)
    for x_pier in (-18.6, 12.2):
        _add_pier_sconce(b, (x_pier, 2.18, COL_Z_N + 0.21), (0.0, 0.0, 1.0))
    # 5 open south wing piers (clear of SM_Screens at -12.2) facing inward (-Z) across Cliff Study, Fireside & East Gallery
    for x_pier in (-23.6, -18.6, -7.5, 7.5, 12.2):
        _add_pier_sconce(b, (x_pier, 2.18, COL_Z_S - 0.21), (0.0, 0.0, -1.0))
    # Far West Study unified center pier (X = -28.33) & East Sea-View center pier (X = 16.59) facing inward
    _add_pier_sconce(b, (-28.33, 2.18, 0.0), (1.0, 0.0, 0.0))
    _add_pier_sconce(b, (16.59, 2.18, 0.0), (-1.0, 0.0, 0.0))

    # 4 architectural bronze Mediterranean lanterns standing on the exterior infinity terrace stone cheek walls!
    for sx in (-1, 1):
        _add_terrace_lantern(b, sx * 3.30, TERRACE_Y + 0.752, -9.35)
    _add_terrace_lantern(b, FLOOR_X0 + 0.28, TERRACE_Y + 0.872, -8.85)
    _add_terrace_lantern(b, FLOOR_X1 - 0.28, TERRACE_Y + 0.872, -8.85)

    # 7 sculpted warm bronze/woven resort floor lanterns tastefully grouped along terrace edges & flanks
    resort_lanterns = [
        (-3.82, -8.25, 0.58),
        (3.82, -8.25, 0.58),
        (6.15, -8.22, 0.50),
        (10.95, -8.22, 0.64),
        (-6.15, -8.22, 0.50),
        (-10.95, -8.22, 0.64),
        (-13.50, -7.35, 0.56),
    ]
    for lx, lz, lh in resort_lanterns:
        _add_resort_floor_lantern(b, lx, TERRACE_Y, lz, height=lh)

    return b.finalize()


# ---------------------------------------------------------------------------
# 15. SM_BoardFrame — Mediterranean Limestone, Walnut & Brass Operations Board at (0.0, 0, -3.50)
# ---------------------------------------------------------------------------
def build_board_frame(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_BoardFrame", matlib)
    cx, cz = 0.0, -3.50
    w_tot, d_tot = 2.52, 0.42

    # Honed limestone footing pad + warm illuminated plinth reveal + bronze trim
    b.add_box((cx, 0.06, cz), (w_tot + 0.18, 0.12, d_tot + 0.16), "limestone_tile", grain="x", bevel=0.012)
    b.add_box((cx, 0.165, cz), (w_tot - 0.06, 0.09, d_tot - 0.08), "halo", grain="x")
    b.add_box((cx, 0.225, cz), (w_tot + 0.06, 0.032, d_tot + 0.06), "bronze_frame", grain="x", bevel=0.005)

    # Lower sculpted lime-plaster dado plinth + honed cream limestone shelf
    b.add_box((cx, 0.48, cz), (w_tot + 0.02, 0.48, d_tot), "lime_plaster", grain="x", bevel=0.014)
    b.add_box((cx, 0.735, cz), (w_tot + 0.08, 0.038, d_tot + 0.06), "limestone_tile", grain="x", bevel=0.006)

    # Warm walnut monolith surround + slim dark-bronze corner trim
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.19, 1.48, cz), (0.14, 1.46, d_tot - 0.04), "walnut", grain="y", bevel=0.012)
        b.add_box((cx + sx * 1.24, 2.20, cz), (0.055, 0.16, d_tot + 0.06), "bronze_frame", grain="y")
    b.add_box((cx, 2.20, cz), (w_tot + 0.12, 0.16, d_tot + 0.06), "walnut", grain="x", bevel=0.012)

    # Crisp brushed-brass inner bezel framing the 2.24m x 1.36m board face + top grazing halo
    b.add_box((cx, 2.11, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    b.add_box((cx, 0.765, cz + 0.155), (2.28, 0.026, 0.045), "brass", grain="x", bevel=0.003)
    for sx in (-1, 1):
        b.add_box((cx + sx * 1.125, 1.44, cz + 0.155), (0.026, 1.35, 0.045), "brass", grain="y", bevel=0.003)
    b.add_box((cx, 2.085, cz + 0.135), (2.18, 0.016, 0.026), "halo", grain="x")
    b.add_box((cx, 1.44, cz + 0.02), (2.24, 1.36, 0.18), "ink", grain="x")

    # Refined vertical honey-cedar slatted back facing the turquoise bay window
    for i in range(15):
        sx = cx - 1.05 + i * 0.15
        b.add_box((sx, 1.44, cz - 0.145), (0.058, 1.34, 0.048), "coastal_cedar", grain="y", bevel=0.004)

    return b.finalize()


# ---------------------------------------------------------------------------
# 16. SM_RackConsole — Mediterranean Walnut, Limestone & Bronze Server Console at (5.60, 0, 5.85)
# ---------------------------------------------------------------------------
def build_rack_console(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_RackConsole", matlib)
    cx, cz = 5.60, 5.85
    w, h, d = 2.46, 2.18, 0.72

    b.add_box((cx, 0.06, cz), (w + 0.10, 0.12, d + 0.08), "limestone_tile", grain="x", bevel=0.010)
    b.add_box((cx, 0.14, cz), (w + 0.02, 0.04, d + 0.02), "bronze_frame", grain="x", bevel=0.004)
    for sx in (-1, 1):
        b.add_box((cx + sx * (w * 0.5 - 0.05), h * 0.5 + 0.06, cz), (0.10, h - 0.16, d), "walnut", grain="y", bevel=0.010)
    b.add_box((cx, h, cz), (w + 0.12, 0.09, d + 0.08), "walnut", grain="x", bevel=0.010)
    b.add_box((cx, h + 0.052, cz), (w - 0.06, 0.026, d - 0.06), "limestone_tile", grain="x", bevel=0.005)
    b.add_box((cx, h * 0.5 + 0.06, cz + d * 0.5 - 0.04), (w - 0.16, h - 0.20, 0.06), "walnut", grain="x")
    b.add_box((cx, h * 0.5 + 0.06, cz + 0.04), (w - 0.22, h - 0.26, d - 0.18), "ink", grain="x")

    for bay in (-1, 0, 1):
        bx = cx + bay * 0.72
        for sx in (-1, 1):
            b.add_box((bx + sx * 0.33, h * 0.5 + 0.06, cz - d * 0.5 + 0.05), (0.024, h - 0.30, 0.04), "brass", grain="y")
        for u in range(7):
            uy = 0.34 + u * 0.25
            b.add_box((bx, uy, cz - d * 0.5 + 0.07), (0.62, 0.18, 0.06), "bronze_frame", grain="x", bevel=0.005)
            b.add_box((bx - 0.22, uy + 0.04, cz - d * 0.5 + 0.036), (0.09, 0.014, 0.012), "halo", grain="x")
            b.add_box((bx + 0.08, uy - 0.03, cz - d * 0.5 + 0.036), (0.34, 0.022, 0.014), "coastal_cedar", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 17. SM_LiftTotem — Limestone, Walnut & Brass Lift Directory Totem at (2.35, 0, 5.25)
# ---------------------------------------------------------------------------
def build_lift_totem(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_LiftTotem", matlib)
    cx, cz = 2.35, 5.25

    b.add_box((cx, 0.08, cz), (0.76, 0.16, 0.48), "limestone_tile", grain="x", bevel=0.012)
    b.add_box((cx, 0.24, cz), (0.66, 0.18, 0.40), "limestone_tile", grain="x", bevel=0.010)
    b.add_box((cx, 0.35, cz), (0.62, 0.036, 0.36), "bronze_frame", grain="x", bevel=0.004)
    b.add_box((cx, 1.24, cz), (0.58, 1.75, 0.30), "walnut", grain="y", bevel=0.014)
    for sx in (-1, 1):
        for rz in (-0.07, 0.0, 0.07):
            b.add_box((cx + sx * 0.30, 1.24, cz + rz), (0.026, 1.62, 0.030), "coastal_cedar", grain="y", bevel=0.004)
    b.add_box((cx, 2.135, cz), (0.62, 0.035, 0.34), "bronze_frame", grain="x", bevel=0.005)
    b.add_box((cx, 2.18, cz), (0.54, 0.06, 0.28), "limestone_tile", grain="x", bevel=0.010)
    b.add_box((cx, 1.53, cz - 0.148), (0.38, 0.62, 0.03), "brass", grain="x", bevel=0.004)
    b.add_box((cx, 1.53, cz - 0.158), (0.33, 0.56, 0.018), "ink", grain="x")
    b.add_box((cx, 1.12, cz - 0.152), (0.34, 0.022, 0.016), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 18. SM_SettingsTotem — Matching Mediterranean Settings Totem at (-1.75, 0, 6.20)
# ---------------------------------------------------------------------------
def build_settings_totem(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_SettingsTotem", matlib)
    cx, cz = -1.75, 6.20

    b.add_box((cx, 0.08, cz), (0.86, 0.16, 0.38), "limestone_tile", grain="x", bevel=0.012)
    b.add_box((cx, 0.19, cz), (0.80, 0.06, 0.30), "bronze_frame", grain="x", bevel=0.006)
    b.add_box((cx, 1.08, cz), (0.76, 1.72, 0.20), "walnut", grain="y", bevel=0.014)
    for sx in (-1, 1):
        b.add_box((cx + sx * 0.39, 1.08, cz), (0.024, 1.66, 0.12), "bronze_frame", grain="y")
    b.add_box((cx, 1.955, cz), (0.80, 0.036, 0.24), "brass", grain="x", bevel=0.005)
    b.add_box((cx, 1.995, cz), (0.72, 0.045, 0.20), "limestone_tile", grain="x", bevel=0.008)
    b.add_box((cx, 1.38, cz - 0.098), (0.52, 0.68, 0.028), "brass", grain="x", bevel=0.004)
    b.add_box((cx, 1.38, cz - 0.108), (0.46, 0.62, 0.018), "ink", grain="x")
    b.add_box((cx, 0.94, cz - 0.102), (0.48, 0.022, 0.016), "halo", grain="x")

    return b.finalize()


# ---------------------------------------------------------------------------
# 19. SM_Rugs — Woven Sun-Washed Mediterranean Coastal Rugs
# ---------------------------------------------------------------------------
def build_rugs(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Rugs", matlib)
    rug_specs = [
        # Fireside Lounge woven coastal rug (cleanly under sofa, armchairs & coffee table, clear of hearth apron!)
        (-15.50, -0.15, 4.85, 5.45),
        # East Sea-View Lounge Nook rug
        (14.55, -1.75, 2.45, 3.60),
        # Cliff Study woven accent rug
        (-23.60, -1.00, 3.20, 2.20),
    ]
    for cx, cz, w, d in rug_specs:
        b.add_box((cx, 0.008, cz), (w, 0.016, d), "terracotta_pot", grain="x", bevel=0.006)
        b.add_box((cx, 0.011, cz), (w - 0.14, 0.022, d - 0.14), "coastal_rug", grain="x", bevel=0.008)
    return b.finalize()


# ---------------------------------------------------------------------------
# 20. SM_PlanterPots — Hand-Thrown Terracotta & Charcoal Stoneware Olive Planters
# ---------------------------------------------------------------------------
def build_planter_pots(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_PlanterPots", matlib)
    # Mediterranean amphora-belly terracotta urn silhouette matching the Day & Night concept photos!
    base_prof = [
        (0.165, 0.00),
        (0.240, 0.10),
        (0.290, 0.24),
        (0.295, 0.36),
        (0.270, 0.46),
        (0.258, 0.51),
        (0.278, 0.545),
        (0.246, 0.555),
        (0.218, 0.49),
    ]
    for x, z, sc, mat_name in POT_SPECS:
        prof = [(r * sc, y * sc) for r, y in base_prof]
        b.add_lathe((x, 0.0, z), prof, 14, mat_name, smooth=True, cap_bottom=True, cap_top=False)
        # Dead-matte dark soil bed recessed inside rim for res://decor/botany/olive.tscn
        b.add_frustum((x, 0.465 * sc, z), 0.218 * sc, 0.218 * sc, 0.028 * sc, 10, "hearth_ash", smooth=False)

    # Small decorative charcoal stoneware companion amphora beside the East arrival olive planter (exact Day target echo!)
    accent_prof = [
        (0.10, 0.00),
        (0.17, 0.09),
        (0.19, 0.19),
        (0.16, 0.28),
        (0.115, 0.33),
        (0.132, 0.355),
        (0.105, 0.355),
    ]
    b.add_lathe((2.96, 0.0, -5.05), accent_prof, 12, "stoneware", smooth=True, cap_bottom=True, cap_top=True)

    # Oversized ribbed Mediterranean terracotta amphora urns tastefully grouped along exterior terrace flanks
    # (Strictly outside central arrival sightline X in [-2.85, +2.85]!)
    amphora_prof = [
        (0.175, 0.00),
        (0.245, 0.11),
        (0.325, 0.26),
        (0.345, 0.33),  # Ribbed belly ridge 1
        (0.332, 0.37),
        (0.358, 0.45),  # Ribbed belly ridge 2
        (0.340, 0.51),
        (0.312, 0.59),  # Ribbed shoulder ridge 3
        (0.220, 0.70),  # Tapered amphora neck
        (0.205, 0.78),
        (0.258, 0.84),  # Flared rolled terracotta lip
        (0.232, 0.865),
        (0.185, 0.815),
        (0.165, 0.680), # Deep recessed inner amphora throat
    ]
    terrace_amphorae = [
        (5.45, -7.02, 0.96, 0.25, "terracotta_pot"),
        (14.85, -7.05, 1.10, -0.40, "terracotta_pot"),
        (15.58, -7.48, 0.80, 0.85, "stoneware"),
        (-5.45, -7.02, 0.98, -0.20, "terracotta_pot"),
        (-14.20, -7.05, 1.12, 0.35, "terracotta_pot"),
        (-14.95, -7.48, 0.78, -0.75, "stoneware"),
        (-27.80, -7.25, 1.04, 0.50, "terracotta_pot"),
    ]
    for ax, az, sc, yaw, mat_name in terrace_amphorae:
        prof = [(r * sc, y * sc) for r, y in amphora_prof]
        b.add_lathe((ax, TERRACE_Y, az), prof, 14, mat_name, smooth=True, cap_bottom=True, cap_top=False, rot_y=yaw)
        # Matte dark shadow plug deep inside the hollow amphora throat
        b.add_frustum((ax, TERRACE_Y + 0.665 * sc, az), 0.165 * sc, 0.165 * sc, 0.020 * sc, 10, "hearth_ash", smooth=False)
        # Sculpted twin Mediterranean amphora shoulder loop handles
        for sx in (-1, 1):
            ang = yaw + (0.0 if sx > 0 else math.pi)
            ca, sa = math.cos(ang), math.sin(ang)
            p_sh = Vector((ax + ca * 0.295 * sc, TERRACE_Y + 0.56 * sc, az + sa * 0.295 * sc))
            p_el = Vector((ax + ca * 0.365 * sc, TERRACE_Y + 0.69 * sc, az + sa * 0.365 * sc))
            p_nk = Vector((ax + ca * 0.215 * sc, TERRACE_Y + 0.76 * sc, az + sa * 0.215 * sc))
            b.add_beam(p_sh, p_el, 0.036 * sc, 0.028 * sc, mat_name, bevel=0.004)
            b.add_beam(p_el, p_nk, 0.036 * sc, 0.028 * sc, mat_name, bevel=0.004)

    return b.finalize()


# ---------------------------------------------------------------------------
# 21. SM_Salon — Honey-Cedar Open-Frame Coastal Lounge Frames & Fluted Limestone/Oak Coffee Tables
# ---------------------------------------------------------------------------
def _add_coastal_chair_frame(
    b: PartBuilder,
    x: float,
    z: float,
    yaw: float,
    seats: int = 1,
) -> None:
    """Mediterranean honey-cedar open-frame lounge armchair or 2-seat sofa.
    Matches art/furniture/upholstery.gd build_open_frame_cushions() with 0.0mm clipping.
    """
    rot = Euler((0.0, yaw, 0.0), "XYZ").to_matrix()
    base = Vector((x, 0.0, z))

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    seat_w = 0.66 * seats
    half_w = seat_w * 0.5
    arm_x = half_w + 0.058

    for sx in (-1, 1):
        ax = sx * arm_x
        b.add_beam(lp(ax, 0.0, 0.35), lp(ax, 0.575, 0.295), 0.050, 0.056, "coastal_cedar", bevel=0.007)
        b.add_box(lp(ax, 0.024, 0.348), (0.054, 0.048, 0.058), "brass", grain="y", rot=rot)
        b.add_beam(lp(ax, 0.0, -0.40), lp(ax, 0.555, -0.265), 0.052, 0.058, "coastal_cedar", bevel=0.007)
        b.add_box(lp(ax, 0.024, -0.396), (0.054, 0.048, 0.058), "brass", grain="y", rot=rot)
        b.add_beam(lp(ax, 0.588, 0.365), lp(ax, 0.552, -0.335), 0.070, 0.038, "coastal_cedar", bevel=0.008)
        b.add_box(lp(ax + sx * 0.034, 0.580, 0.295), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)
        b.add_box(lp(ax + sx * 0.034, 0.555, -0.265), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)
        b.add_beam(lp(ax, 0.278, 0.32), lp(ax, 0.238, -0.32), 0.046, 0.056, "coastal_cedar")
        b.add_beam(lp(ax, 0.140, 0.335), lp(ax, 0.140, -0.365), 0.030, 0.034, "coastal_cedar")
        b.add_beam(lp(ax, 0.145, 0.330), lp(ax, 0.545, -0.265), 0.028, 0.032, "coastal_cedar")

        stile_x = sx * (half_w + 0.030)
        b.add_beam(lp(stile_x, 0.245, -0.320), lp(stile_x, 0.775, -0.448), 0.040, 0.044, "coastal_cedar")
        b.add_box(lp(stile_x + sx * 0.020, 0.768, -0.446), (0.010, 0.016, 0.016), "brass", grain="x", rot=rot)

    b.add_beam(lp(-arm_x, 0.276, 0.315), lp(arm_x, 0.276, 0.315), 0.046, 0.056, "coastal_cedar")
    b.add_beam(lp(-arm_x, 0.238, -0.318), lp(arm_x, 0.238, -0.318), 0.046, 0.056, "coastal_cedar")

    deck_rot = rot @ Euler((-0.065, 0.0, 0.0), "XYZ").to_matrix()
    for s in range(6):
        sz = -0.24 + s * 0.096
        sy = 0.270 + 0.065 * (sz - 0.020)
        b.add_box(lp(0.0, sy, sz), (seat_w + 0.08, 0.020, 0.056), "coastal_cedar", grain="x", rot=deck_rot)

    b.add_beam(lp(-(half_w + 0.044), 0.775, -0.448), lp(half_w + 0.044, 0.775, -0.448), 0.038, 0.056, "coastal_cedar", bevel=0.007)
    b.add_beam(lp(-(half_w + 0.030), 0.510, -0.384), lp(half_w + 0.030, 0.510, -0.384), 0.030, 0.038, "coastal_cedar")
    n_slats = 5 * seats
    for k in range(n_slats):
        tx = -half_w + (k + 0.5) * (seat_w / n_slats)
        b.add_beam(lp(tx, 0.252, -0.322), lp(tx, 0.764, -0.445), 0.032, 0.020, "coastal_cedar")


def _add_fluted_limestone_table(
    b: PartBuilder,
    x: float,
    z: float,
    radius: float,
    height: float,
    fluted: bool = True,
) -> None:
    """Pale honed limestone circular tabletop over dark fluted walnut drum or bronze-shod tripod base."""
    top_prof = [
        (radius * 0.92, height - 0.046),
        (radius * 0.990, height - 0.030),
        (radius, height - 0.014),
        (radius * 0.994, height - 0.004),
        (radius * 0.972, height),
    ]
    b.add_lathe((x, 0.0, z), top_prof, 28, "limestone_tile", smooth=True, cap_bottom=True, cap_top=True)
    # Brushed-brass under-top shadow collar
    b.add_frustum((x, height - 0.064, z), radius * 0.66, radius * 0.66, 0.020, 24, "brass", smooth=True)

    if fluted:
        b.add_frustum((x, 0.0, z), radius * 0.59, radius * 0.58, 0.032, 24, "bronze_frame", smooth=True)
        b.add_frustum((x, 0.030, z), radius * 0.525, radius * 0.525, height - 0.092, 20, "walnut", smooth=True)
        stave_h = height - 0.094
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
                "walnut",
                grain="y",
                rot=Euler((0.0, -ang, 0.0), "XYZ"),
            )
    else:
        b.add_frustum((x, height - 0.086, z), radius * 0.42, radius * 0.42, 0.024, 16, "walnut", smooth=True)
        leg_pts = []
        for i in range(3):
            ang = 2.0 * math.pi * i / 3.0 + 0.35
            p0 = Vector((x + math.cos(ang) * radius * 0.72, 0.0, z + math.sin(ang) * radius * 0.72))
            p1 = Vector((x + math.cos(ang) * radius * 0.35, height - 0.055, z + math.sin(ang) * radius * 0.35))
            b.add_beam(p0, p1, 0.034, 0.034, "walnut")
            b.add_frustum(p0, 0.019, 0.021, 0.048, 8, "brass", smooth=True)
            leg_pts.append(p0.lerp(p1, 0.34))
        for i in range(3):
            b.add_beam(leg_pts[i], leg_pts[(i + 1) % 3], 0.020, 0.022, "walnut")


def _add_resort_sun_lounger(
    b: PartBuilder,
    x: float,
    z: float,
    yaw_deg: float,
    draped_towel: bool = False,
    towel_side: int = 1,
) -> None:
    """Sculpted slatted teak Mediterranean resort sun lounger with plush ivory linen cushions & draped towel.
    Local -Z points toward the footrest/infinity sea; local +Z is the reclined backrest/headrest.
    """
    rot = Euler((0.0, math.radians(yaw_deg), 0.0), "XYZ").to_matrix()
    base = Vector((x, TERRACE_Y, z))

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    w = 0.74
    hw = w * 0.5
    deck_y = 0.295
    # 4 tapered slatted teak legs with brushed-brass resort foot ferrules
    for sx in (-1, 1):
        for sz in (-0.72, 0.70):
            lx = sx * (hw - 0.048)
            b.add_beam(lp(lx, 0.0, sz), lp(lx, deck_y, sz * 0.94), 0.048, 0.048, "cedar_beam", bevel=0.006)
            b.add_box(lp(lx, 0.022, sz), (0.052, 0.044, 0.052), "brass", grain="y", rot=rot)
        # Sculpted teak perimeter side rails (Z in [-0.90, +0.86])
        b.add_box(lp(sx * (hw - 0.032), deck_y, -0.02), (0.048, 0.068, 1.78), "cedar_beam", grain="z", bevel=0.008, rot=rot)
    # Front & rear cross rails
    b.add_box(lp(0.0, deck_y, -0.89), (w - 0.08, 0.062, 0.048), "cedar_beam", grain="x", bevel=0.007, rot=rot)
    b.add_box(lp(0.0, deck_y, 0.85), (w - 0.08, 0.062, 0.048), "cedar_beam", grain="x", bevel=0.007, rot=rot)

    # Slatted teak flat seat/leg deck (Z in [-0.84, +0.20])
    for i in range(9):
        sz = -0.82 + i * 0.124
        b.add_box(lp(0.0, deck_y + 0.018, sz), (w - 0.10, 0.022, 0.072), "coastal_cedar", grain="x", bevel=0.004, rot=rot)

    # Reclined teak backrest frame (hinged at Z = +0.24, pitched 34 deg upward toward +Z)
    pitch = math.radians(34.0)
    cp, sp = math.cos(pitch), math.sin(pitch)
    back_len = 0.68
    hinge_z = 0.24
    back_rot = rot @ Euler((-pitch, 0.0, 0.0), "XYZ").to_matrix()
    for sx in (-1, 1):
        rx = sx * (hw - 0.066)
        p0 = lp(rx, deck_y + 0.02, hinge_z)
        p1 = lp(rx, deck_y + 0.02 + sp * back_len, hinge_z + cp * back_len)
        b.add_beam(p0, p1, 0.036, 0.042, "cedar_beam", bevel=0.005)
        # Discreet dark-bronze ratchet backrest support strut
        p_mid = lp(rx, deck_y + 0.02 + sp * 0.44, hinge_z + cp * 0.44)
        p_rat = lp(rx, deck_y + 0.02, hinge_z + 0.48)
        b.add_beam(p_mid, p_rat, 0.016, 0.016, "bronze_frame")
    for k in range(5):
        t = 0.12 + k * 0.135
        b.add_box(
            lp(0.0, deck_y + 0.025 + sp * t, hinge_z + cp * t),
            (w - 0.15, 0.020, 0.068),
            "coastal_cedar",
            grain="x",
            bevel=0.004,
            rot=back_rot,
        )

    # Plush ivory woven-linen resort mattress cushion (beveled lower flat pad + reclined backrest pad)
    b.add_box(lp(0.0, deck_y + 0.076, -0.32), (w - 0.09, 0.095, 1.12), "linen_fabric", grain="z", bevel=0.026, rot=rot)
    b.add_box(
        lp(0.0, deck_y + 0.078 + sp * 0.34, hinge_z + cp * 0.34 + 0.015),
        (w - 0.09, 0.092, 0.66),
        "linen_fabric",
        grain="z",
        bevel=0.025,
        rot=back_rot,
    )
    # Plush cylindrical headrest bolster pillow resting near top of backrest
    bol_c = lp(0.0, deck_y + 0.135 + sp * 0.56, hinge_z + cp * 0.56 - 0.03)
    b.add_box(bol_c, (w - 0.18, 0.105, 0.145), "linen_fabric", grain="x", bevel=0.032, rot=back_rot)

    # Softly draped folded resort linen towel across lower third & gently over visible side rail
    if draped_towel:
        # Folded towel body across footrest cushion
        b.add_box(lp(towel_side * 0.02, deck_y + 0.138, -0.58), (w - 0.06, 0.032, 0.42), "coastal_rug", grain="x", bevel=0.012, rot=rot)
        # Gently draped folded tail hanging over the outer teak side rail
        drape_rot = rot @ Euler((0.0, 0.0, math.radians(-14.0 * towel_side)), "XYZ").to_matrix()
        b.add_box(lp(towel_side * (hw - 0.012), deck_y + 0.032, -0.58), (0.030, 0.21, 0.38), "coastal_rug", grain="y", bevel=0.010, rot=drape_rot)


def _add_resort_side_table(
    b: PartBuilder,
    x: float,
    z: float,
    yaw_deg: float,
) -> None:
    """Low slatted teak Mediterranean terrace side table topped with a limestone tray & stoneware carafe."""
    rot = Euler((0.0, math.radians(yaw_deg), 0.0), "XYZ").to_matrix()
    base = Vector((x, TERRACE_Y, z))

    def lp(lx: float, ly: float, lz: float) -> Vector:
        return base + rot @ Vector((lx, ly, lz))

    w, h = 0.54, 0.34
    hw = w * 0.5
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.add_beam(lp(sx * (hw - 0.04), 0.0, sz * (hw - 0.04)), lp(sx * (hw - 0.04), h - 0.02, sz * (hw - 0.04)), 0.038, 0.038, "cedar_beam", bevel=0.005)
            b.add_box(lp(sx * (hw - 0.04), 0.018, sz * (hw - 0.04)), (0.042, 0.036, 0.042), "brass", grain="y", rot=rot)
    # Recessed bronze under-frame apron
    for sz in (-1, 1):
        b.add_box(lp(0.0, h - 0.048, sz * (hw - 0.04)), (w - 0.08, 0.032, 0.024), "bronze_frame", grain="x", rot=rot)
    for sx in (-1, 1):
        b.add_box(lp(sx * (hw - 0.04), h - 0.048, 0.0), (0.024, 0.032, w - 0.08), "bronze_frame", grain="z", rot=rot)
    # 7 crisp honey-cedar tabletop slats
    for i in range(7):
        sz = -hw + 0.042 + i * ((w - 0.084) / 6.0)
        b.add_box(lp(0.0, h - 0.012, sz), (w, 0.024, 0.056), "coastal_cedar", grain="x", bevel=0.004, rot=rot)

    # Honed limestone resort coaster tray + turned charcoal stoneware water carafe & cup
    b.add_frustum(lp(0.02, h, -0.02), 0.135, 0.138, 0.016, 14, "limestone_tile", smooth=True)
    carafe_prof = [
        (0.042, 0.00),
        (0.056, 0.055),
        (0.054, 0.115),
        (0.032, 0.165),
        (0.036, 0.210),
        (0.028, 0.212),
    ]
    b.add_lathe(lp(-0.02, h + 0.016, -0.04), carafe_prof, 10, "stoneware", smooth=True, cap_bottom=True, cap_top=True)
    b.add_frustum(lp(0.075, h + 0.016, 0.03), 0.028, 0.033, 0.072, 10, "terracotta_pot", smooth=True)


def build_salon(matlib: MatLib) -> bpy.types.Object:
    b = PartBuilder("SM_Salon", matlib)

    # Fireside Lounge (facing Cycladic lime-plaster fireplace at (-15.50, 5.95))
    _add_coastal_chair_frame(b, -15.50, -2.00, 0.0, seats=2)
    _add_coastal_chair_frame(b, -17.00, -0.35, 1.42, seats=1)
    _add_coastal_chair_frame(b, -13.85, -0.35, -1.42, seats=1)
    _add_coastal_chair_frame(b, -16.85, 1.45, 2.45, seats=1)
    _add_fluted_limestone_table(b, -15.50, -0.35, radius=0.58, height=0.39, fluted=True)
    _add_fluted_limestone_table(b, -16.95, -1.75, radius=0.27, height=0.49, fluted=False)
    _add_fluted_limestone_table(b, -13.95, 1.25, radius=0.27, height=0.49, fluted=False)

    # East Sea-View Lounge Nook centered at (14.05, -1.85)
    _add_coastal_chair_frame(b, 14.25, -3.30, -0.22, seats=1)
    _add_coastal_chair_frame(b, 15.20, -0.65, -2.35, seats=1)
    _add_fluted_limestone_table(b, 14.05, -1.85, radius=0.46, height=0.38, fluted=True)
    _add_fluted_limestone_table(b, 15.55, -1.95, radius=0.25, height=0.49, fluted=False)

    # Furnished Infinity Terrace Resort Decks (2 pairs of slatted teak sun loungers + low side tables)
    # Strictly outside central X in [-2.85, +2.85] arrival sightline!
    # East Terrace Resort Pair (X in [5.5, 12.5])
    _add_resort_sun_lounger(b, 7.35, -7.62, yaw_deg=-10.0, draped_towel=True, towel_side=-1)
    _add_resort_side_table(b, 8.55, -7.42, yaw_deg=-4.0)
    _add_resort_sun_lounger(b, 9.75, -7.62, yaw_deg=-14.0, draped_towel=False)

    # West Terrace Resort Pair (X in [-11.5, -5.5])
    _add_resort_sun_lounger(b, -7.25, -7.62, yaw_deg=12.0, draped_towel=False)
    _add_resort_side_table(b, -8.45, -7.42, yaw_deg=5.0)
    _add_resort_sun_lounger(b, -9.65, -7.62, yaw_deg=8.0, draped_towel=True, towel_side=1)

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
    print("Building Costa Mediterranean Cliffside Villa meshes...")

    objs = [
        build_floor(matlib),
        build_runner(matlib),
        build_terrace(matlib),
        build_infinity_water(matlib),
        build_foundation(matlib),
        build_columns(matlib),
        *build_mullions_and_glazing(matlib),
        build_terrace_leaf(matlib, -1),
        build_terrace_leaf(matlib, 1),
        build_walls(matlib),
        build_screens(matlib),
        build_hearth(matlib),
        build_roof_soffit(matlib),
        build_roof_trusses(matlib),
        build_roof_outer(matlib),
        build_lanterns(matlib),
        build_board_frame(matlib),
        build_rack_console(matlib),
        build_lift_totem(matlib),
        build_settings_totem(matlib),
        build_rugs(matlib),
        build_planter_pots(matlib),
        build_salon(matlib),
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
