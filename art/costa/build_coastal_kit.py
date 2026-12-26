"""Build art/costa/coastal_kit.blend in Blender 5.3.0.

Procedural hyper-realistic Mediterranean cliffside & marine exterior kit for Costa:
- SM_ItalianCypressTall, SM_ItalianCypressSlim: iconic slender Tuscan/Amalfi flame-shaped
  Italian cypresses with dense multi-layered upward-sweeping feathery scale-plume clusters,
  irregular tufted flame tips (NEVER cone blobs!), ridged trunks, and vertex AO/sway.
- SM_StonePineUmbrella: sculptural Pinus pinea Mediterranean umbrella stone pine with
  sinuous plated-bark trunk, high forked spreading limbs, and broad domed needle canopy.
- SM_CoastalOliveShrub: gnarled multi-stem Mediterranean wild olive maquis scrub.
- SM_IndoorOliveTree: graceful sculpted potted olive tree for villa terracotta planters
  (sway=0.0, paired with non-TIME coastal_static.gdshader).
- SM_KarstCliffOutcrop, SM_LimestoneSeaStack, SM_LimestoneBoulderA, SM_TerraceWallRock:
  high-detail stratified honey-cream/pale-grey karst limestone cliffs, sea-stacks & boulders.
- SM_LuxuryYacht: ~44 m sleek Benetti/Riva-inspired Mediterranean motor superyacht with
  36-station flared hull, bulwark thickness, teak decks & stern beach-club stairs, curved
  aerodynamic deckhouse fins, aft sofas, sundeck loungers, tinted wraparound saloon windows
  (warm glowing at dusk/night), stainless rails, radar arch, VSAT domes & navigation mast.
- SM_Sailboat: ~18.5 m classic Mediterranean cruising sloop with smooth lofted hull, teak
  deck, twin helm wheels, coachroof windows, tall mast, spreaders, stays & furled sails.

Run from repo root:
    blender --background --threads 1 --factory-startup --python-exit-code 1 \
        --python art/costa/build_coastal_kit.py
"""
from __future__ import annotations

import math
import random
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
BLEND_OUT = REPO_ROOT / "art" / "costa" / "coastal_kit.blend"


# ---------------------------------------------------------------------------
# Deterministic 3D value noise, fBM & ridged multifractal for karst limestone
# ---------------------------------------------------------------------------

def _hash3(ix: int, iy: int, iz: int) -> float:
    n = (ix * 374761393 + iy * 668265263 + iz * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFFFF) / 16777216.0


def _fade(t: float) -> float:
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def noise3(x: float, y: float, z: float) -> float:
    ix = math.floor(x)
    iy = math.floor(y)
    iz = math.floor(z)
    fx = _fade(x - ix)
    fy = _fade(y - iy)
    fz = _fade(z - iz)
    c000 = _hash3(ix, iy, iz)
    c100 = _hash3(ix + 1, iy, iz)
    c010 = _hash3(ix, iy + 1, iz)
    c110 = _hash3(ix + 1, iy + 1, iz)
    c001 = _hash3(ix, iy, iz + 1)
    c101 = _hash3(ix + 1, iy, iz + 1)
    c011 = _hash3(ix, iy + 1, iz + 1)
    c111 = _hash3(ix + 1, iy + 1, iz + 1)
    x00 = c000 + (c100 - c000) * fx
    x10 = c010 + (c110 - c010) * fx
    x01 = c001 + (c101 - c001) * fx
    x11 = c011 + (c111 - c011) * fx
    y0 = x00 + (x10 - x00) * fy
    y1 = x01 + (x11 - x01) * fy
    return (y0 + (y1 - y0) * fz) * 2.0 - 1.0


def fbm3(x: float, y: float, z: float, octaves: int = 4) -> float:
    total = 0.0
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for _ in range(octaves):
        total += amp * noise3(x * freq, y * freq, z * freq)
        norm += amp
        freq *= 2.07
        amp *= 0.5
    return total / norm


def ridged3(x: float, y: float, z: float, octaves: int = 3) -> float:
    total = 0.0
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for _ in range(octaves):
        n = 1.0 - abs(noise3(x * freq, y * freq, z * freq))
        total += amp * (n * n)
        norm += amp
        freq *= 2.13
        amp *= 0.48
    return total / norm


def clamp(v: float, lo: float, hi: float) -> float:
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(e0: float, e1: float, x: float) -> float:
    t = clamp((x - e0) / max(1e-6, e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


# ---------------------------------------------------------------------------
# Metric-UV + vertex-color + distortion-free packed UV2 mesh builder
# ---------------------------------------------------------------------------

class ChartMeshBuilder:
    """Builds smooth indexed meshes with metric UV0, vertex colors, and valid UV2."""

    def __init__(self, name: str, material_slots: list[bpy.types.Material]):
        self.name = name
        self.materials = material_slots
        self.verts: list[Vector] = []
        self.vcols: list[tuple[float, float, float, float]] = []
        self.faces: list[tuple[tuple[int, ...], list[tuple[float, float]], list[tuple[float, float]], int, int]] = []
        self._island_counter = 0

    def new_island(self) -> int:
        iid = self._island_counter
        self._island_counter += 1
        return iid

    def add_vert(self, p: Vector, col: tuple[float, float, float, float] = (1.0, 0.5, 0.0, 0.0)) -> int:
        idx = len(self.verts)
        self.verts.append(p.copy())
        self.vcols.append(col)
        return idx

    def add_tri(
        self,
        i0: int, i1: int, i2: int,
        uv0: tuple[tuple[float, float], tuple[float, float], tuple[float, float]],
        uv2: tuple[tuple[float, float], tuple[float, float], tuple[float, float]],
        mat_idx: int,
        island_id: int,
    ) -> None:
        v0, v1, v2 = self.verts[i0], self.verts[i1], self.verts[i2]
        if (v1 - v0).cross(v2 - v0).length < 1e-6:
            return
        self.faces.append(((i0, i1, i2), list(uv0), list(uv2), mat_idx, island_id))

    def add_quad(
        self,
        i0: int, i1: int, i2: int, i3: int,
        uv0: tuple[tuple[float, float], tuple[float, float], tuple[float, float], tuple[float, float]],
        uv2: tuple[tuple[float, float], tuple[float, float], tuple[float, float], tuple[float, float]],
        mat_idx: int,
        island_id: int,
    ) -> None:
        v0, v1, v2, v3 = self.verts[i0], self.verts[i1], self.verts[i2], self.verts[i3]
        a1 = (v1 - v0).cross(v2 - v0).length
        a2 = (v2 - v0).cross(v3 - v0).length
        if a1 < 1e-6 or a2 < 1e-6:
            if a1 >= 1e-6:
                self.faces.append(((i0, i1, i2), [uv0[0], uv0[1], uv0[2]], [uv2[0], uv2[1], uv2[2]], mat_idx, island_id))
            if a2 >= 1e-6:
                self.faces.append(((i0, i2, i3), [uv0[0], uv0[2], uv0[3]], [uv2[0], uv2[2], uv2[3]], mat_idx, island_id))
            return
        self.faces.append(((i0, i1, i2, i3), list(uv0), list(uv2), mat_idx, island_id))

    def add_grid(
        self,
        grid_pts: list[list[Vector]],
        grid_uv0: list[list[tuple[float, float]]],
        mat_idx: int,
        flip: bool = False,
        uv2_grid: list[list[tuple[float, float]]] | None = None,
        shared_indices: list[list[int]] | None = None,
        grid_cols: list[list[tuple[float, float, float, float]]] | None = None,
    ) -> list[list[int]]:
        """Add an (R x C) quad grid as a single metric UV2 island."""
        rows = len(grid_pts)
        cols = len(grid_pts[0])
        if shared_indices is not None:
            idxs = shared_indices
        else:
            idxs = []
            for r in range(rows):
                row_i: list[int] = []
                for c in range(cols):
                    col = grid_cols[r][c] if grid_cols is not None else (1.0, 0.5, 0.0, 0.0)
                    row_i.append(self.add_vert(grid_pts[r][c], col))
                idxs.append(row_i)

        if uv2_grid is None:
            u_arc = [[0.0] * cols for _ in range(rows)]
            v_arc = [[0.0] * cols for _ in range(rows)]
            for r in range(rows):
                for c in range(1, cols):
                    u_arc[r][c] = u_arc[r][c - 1] + (grid_pts[r][c] - grid_pts[r][c - 1]).length
            for c in range(cols):
                for r in range(1, rows):
                    v_arc[r][c] = v_arc[r - 1][c] + (grid_pts[r][c] - grid_pts[r - 1][c]).length
            col_u = [sum(u_arc[r][c] for r in range(rows)) / rows for c in range(cols)]
            row_v = [sum(v_arc[r][c] for c in range(cols)) / cols for r in range(rows)]
            for c in range(1, cols):
                if col_u[c] <= col_u[c - 1] + 1e-4:
                    col_u[c] = col_u[c - 1] + 0.01
            for r in range(1, rows):
                if row_v[r] <= row_v[r - 1] + 1e-4:
                    row_v[r] = row_v[r - 1] + 0.01
            uv2_grid = [[(col_u[c], row_v[r]) for c in range(cols)] for r in range(rows)]

        iid = self.new_island()
        for r in range(rows - 1):
            for c in range(cols - 1):
                i00 = idxs[r][c]
                i10 = idxs[r][c + 1]
                i11 = idxs[r + 1][c + 1]
                i01 = idxs[r + 1][c]
                u00 = grid_uv0[r][c]
                u10 = grid_uv0[r][c + 1]
                u11 = grid_uv0[r + 1][c + 1]
                u01 = grid_uv0[r + 1][c]
                l00 = uv2_grid[r][c]
                l10 = uv2_grid[r][c + 1]
                l11 = uv2_grid[r + 1][c + 1]
                l01 = uv2_grid[r + 1][c]
                if flip:
                    self.add_quad(i00, i01, i11, i10, (u00, u01, u11, u10), (l00, l01, l11, l10), mat_idx, iid)
                else:
                    self.add_quad(i00, i10, i11, i01, (u00, u10, u11, u01), (l00, l10, l11, l01), mat_idx, iid)
        return idxs

    def add_box(
        self,
        center: Vector,
        size: Vector,
        mat_idx: int,
        yaw: float = 0.0,
        pitch: float = 0.0,
        col: tuple[float, float, float, float] = (0.95, 0.5, 0.0, 0.0),
        uv_scale: float = 0.5,
    ) -> None:
        """Add an oriented box with clean metric UV2 per face."""
        hx, hy, hz = size.x * 0.5, size.y * 0.5, size.z * 0.5
        rot = Matrix.Rotation(yaw, 3, "Z") @ Matrix.Rotation(pitch, 3, "Y")

        def xform(v: Vector) -> Vector:
            return center + (rot @ v)

        face_specs = [
            (Vector((hx, -hy, -hz)), Vector((hx, hy, -hz)), Vector((hx, hy, hz)), Vector((hx, -hy, hz)), size.y, size.z),
            (Vector((-hx, hy, -hz)), Vector((-hx, -hy, -hz)), Vector((-hx, -hy, hz)), Vector((-hx, hy, hz)), size.y, size.z),
            (Vector((hx, hy, -hz)), Vector((-hx, hy, -hz)), Vector((-hx, hy, hz)), Vector((hx, hy, hz)), size.x, size.z),
            (Vector((-hx, -hy, -hz)), Vector((hx, -hy, -hz)), Vector((hx, -hy, hz)), Vector((-hx, -hy, hz)), size.x, size.z),
            (Vector((-hx, -hy, hz)), Vector((hx, -hy, hz)), Vector((hx, hy, hz)), Vector((-hx, hy, hz)), size.x, size.y),
            (Vector((-hx, hy, -hz)), Vector((hx, hy, -hz)), Vector((hx, -hy, -hz)), Vector((-hx, -hy, -hz)), size.x, size.y),
        ]
        for p0, p1, p2, p3, fw, fh in face_specs:
            iid = self.new_island()
            i0 = self.add_vert(xform(p0), col)
            i1 = self.add_vert(xform(p1), col)
            i2 = self.add_vert(xform(p2), col)
            i3 = self.add_vert(xform(p3), col)
            uv0 = ((0.0, 0.0), (fw * uv_scale, 0.0), (fw * uv_scale, fh * uv_scale), (0.0, fh * uv_scale))
            uv2 = ((0.0, 0.0), (fw, 0.0), (fw, fh), (0.0, fh))
            self.add_quad(i0, i1, i2, i3, uv0, uv2, mat_idx, iid)

    def add_tube(
        self,
        path: list[Vector],
        radii: list[float],
        sides: int,
        mat_idx: int,
        ridge_amp: float = 0.0,
        ridge_freq: float = 5.0,
        uv_scale_v: float = 1.0,
        cap_top: bool = True,
        cap_bottom: bool = False,
        seed_offset: float = 0.0,
        vcol_fn=None,
    ) -> None:
        """Build a smooth parallel-transported organic trunk/branch/mast tube."""
        n_rings = len(path)
        if n_rings < 2:
            return
        tangents: list[Vector] = []
        for i in range(n_rings):
            p_prev = path[max(0, i - 1)]
            p_next = path[min(n_rings - 1, i + 1)]
            t = p_next - p_prev
            tangents.append(t.normalized() if t.length > 1e-6 else Vector((0, 0, 1)))

        ref = Vector((1, 0, 0)) if abs(tangents[0].x) < 0.85 else Vector((0, 1, 0))
        normal = (ref - tangents[0] * ref.dot(tangents[0])).normalized()

        grid_pts: list[list[Vector]] = []
        grid_uv0: list[list[tuple[float, float]]] = []
        cum_v = 0.0
        avg_r = sum(radii) / len(radii)
        circum = max(0.05, 2.0 * math.pi * avg_r)

        for i in range(n_rings):
            if i > 0:
                cum_v += (path[i] - path[i - 1]).length
                t_prev = tangents[i - 1]
                t_curr = tangents[i]
                axis = t_prev.cross(t_curr)
                if axis.length > 1e-6:
                    angle = math.acos(max(-1.0, min(1.0, t_prev.dot(t_curr))))
                    normal = Matrix.Rotation(angle, 3, axis.normalized()) @ normal
                normal = (normal - t_curr * normal.dot(t_curr)).normalized()
            binormal = tangents[i].cross(normal).normalized()

            t_frac = i / max(1, n_rings - 1)
            r_base = max(0.008, radii[i])
            row_pts: list[Vector] = []
            row_uv0: list[tuple[float, float]] = []
            for j in range(sides + 1):
                u = j / sides
                ang = 2.0 * math.pi * u
                flute = 1.0
                if ridge_amp > 0.0:
                    flute += ridge_amp * math.sin(ridge_freq * ang + cum_v * 1.4 + seed_offset) * (1.0 - 0.50 * t_frac)
                r = r_base * flute
                offset = (normal * math.cos(ang) + binormal * math.sin(ang)) * r
                row_pts.append(path[i] + offset)
                row_uv0.append((u * circum, cum_v * uv_scale_v))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)

        idxs: list[list[int]] = []
        for r in range(n_rings):
            t_frac = r / max(1, n_rings - 1)
            col = vcol_fn(t_frac) if vcol_fn else (0.78, t_frac, 0.0, 0.0)
            row_idx: list[int] = []
            for c in range(sides):
                row_idx.append(self.add_vert(grid_pts[r][c], col))
            row_idx.append(row_idx[0])
            idxs.append(row_idx)

        v_cum = [0.0] * n_rings
        for r in range(1, n_rings):
            v_cum[r] = v_cum[r - 1] + max(0.01, (path[r] - path[r - 1]).length)
        uv2_grid: list[list[tuple[float, float]]] = []
        for r in range(n_rings):
            ring_circ = max(0.05, 2.0 * math.pi * max(0.01, radii[r]))
            uv2_row: list[tuple[float, float]] = []
            for c in range(sides + 1):
                u = (c / sides - 0.5) * ring_circ
                uv2_row.append((u, v_cum[r]))
            uv2_grid.append(uv2_row)

        self.add_grid(grid_pts, grid_uv0, mat_idx, flip=False, uv2_grid=uv2_grid, shared_indices=idxs)

        if cap_top and radii[-1] >= 0.015:
            iid = self.new_island()
            center = path[-1] + tangents[-1] * (radii[-1] * 0.30)
            col_top = vcol_fn(1.0) if vcol_fn else (0.78, 1.0, 0.0, 0.0)
            c_idx = self.add_vert(center, col_top)
            r_cap = max(0.015, radii[-1])
            for j in range(sides):
                a0 = 2.0 * math.pi * j / sides
                a1 = 2.0 * math.pi * (j + 1) / sides
                self.add_tri(
                    c_idx, idxs[-1][j], idxs[-1][j + 1],
                    ((0.0, 0.0), (math.cos(a0) * r_cap, math.sin(a0) * r_cap), (math.cos(a1) * r_cap, math.sin(a1) * r_cap)),
                    ((0.0, 0.0), (math.cos(a0) * r_cap, math.sin(a0) * r_cap), (math.cos(a1) * r_cap, math.sin(a1) * r_cap)),
                    mat_idx, iid,
                )
        if cap_bottom and radii[0] >= 0.018:
            iid = self.new_island()
            col_bot = vcol_fn(0.0) if vcol_fn else (0.68, 0.0, 0.0, 0.0)
            c_idx = self.add_vert(path[0], col_bot)
            r_cap = max(0.018, radii[0])
            for j in range(sides):
                a0 = 2.0 * math.pi * j / sides
                a1 = 2.0 * math.pi * (j + 1) / sides
                self.add_tri(
                    c_idx, idxs[0][j + 1], idxs[0][j],
                    ((0.0, 0.0), (math.cos(a1) * r_cap, math.sin(a1) * r_cap), (math.cos(a0) * r_cap, math.sin(a0) * r_cap)),
                    ((0.0, 0.0), (math.cos(a1) * r_cap, math.sin(a1) * r_cap), (math.cos(a0) * r_cap, math.sin(a0) * r_cap)),
                    mat_idx, iid,
                )

    def add_foliage_plume(
        self,
        origin: Vector,
        forward: Vector,
        right: Vector,
        up: Vector,
        length: float,
        max_width: float,
        arch: float,
        v_camber: float,
        twist: float,
        mat_idx: int,
        segs_len: int = 4,
        ao_base: float = 0.28,
        ao_tip: float = 0.96,
        height_frac: float = 0.5,
        sun_tip: float = 0.72,
        sway_base: float = 0.18,
        sway_tip: float = 0.92,
    ) -> None:
        """Build a sculpted 3D curved Mediterranean foliage spray/plume with V-camber & vertex AO."""
        fwd = forward.normalized()
        rgt = right.normalized()
        upv = up.normalized()
        iid = self.new_island()

        base_col = (ao_base, height_frac, sun_tip * 0.25, sway_base)
        base_idx = self.add_vert(origin, base_col)
        uv0_base = (0.5, 0.0)
        uv2_base = (0.0, 0.0)

        rows_idx: list[tuple[int, int, int]] = []
        rows_uv0: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []
        rows_uv2: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []

        for s in range(1, segs_len):
            v = s / segs_len
            w_factor = math.sin(math.pi * (v ** 0.66)) * (1.06 - 0.24 * v)
            w_factor = max(0.22, w_factor)
            half_w = max(0.018, 0.5 * max_width * w_factor)

            arch_offset = upv * (length * arch * math.sin(math.pi * v))
            center = origin + fwd * (length * v) + arch_offset

            tw = twist * (v - 0.35)
            ct, st = math.cos(tw), math.sin(tw)
            r_tw = rgt * ct + upv * st
            u_tw = -rgt * st + upv * ct

            edge_lift = u_tw * (half_w * v_camber)
            mid_lift = u_tw * (half_w * 0.16)

            p_l = center - r_tw * half_w + edge_lift
            p_m = center + mid_lift
            p_r = center + r_tw * half_w + edge_lift

            ao_v = ao_base + (ao_tip - ao_base) * v
            st_v = sun_tip * (0.25 + 0.75 * v)
            sw_v = sway_base + (sway_tip - sway_base) * v
            col_edge = (clamp(ao_v * 0.90, 0.10, 1.0), height_frac, clamp(st_v * 0.90, 0.0, 1.0), clamp(sw_v, 0.0, 1.0))
            col_mid = (clamp(ao_v * 1.06, 0.10, 1.0), height_frac, clamp(st_v * 1.05, 0.0, 1.0), clamp(sw_v * 0.92, 0.0, 1.0))

            il = self.add_vert(p_l, col_edge)
            im = self.add_vert(p_m, col_mid)
            ir = self.add_vert(p_r, col_edge)
            rows_idx.append((il, im, ir))
            rows_uv0.append(((0.0, v), (0.5, v), (1.0, v)))
            rows_uv2.append(((-half_w, v * length), (0.0, v * length), (half_w, v * length)))

        tip_pos = origin + fwd * length + upv * (length * arch * 0.12)
        tip_col = (clamp(ao_tip, 0.12, 1.0), height_frac, clamp(sun_tip, 0.0, 1.0), clamp(sway_tip, 0.0, 1.0))
        tip_idx = self.add_vert(tip_pos, tip_col)
        uv0_tip = (0.5, 1.0)
        uv2_tip = (0.0, length)

        il0, im0, ir0 = rows_idx[0]
        u0l, u0m, u0r = rows_uv0[0]
        l0l, l0m, l0r = rows_uv2[0]
        self.add_tri(base_idx, im0, il0, (uv0_base, u0m, u0l), (uv2_base, l0m, l0l), mat_idx, iid)
        self.add_tri(base_idx, ir0, im0, (uv0_base, u0r, u0m), (uv2_base, l0r, l0m), mat_idx, iid)

        for k in range(len(rows_idx) - 1):
            a_l, a_m, a_r = rows_idx[k]
            b_l, b_m, b_r = rows_idx[k + 1]
            ua_l, ua_m, ua_r = rows_uv0[k]
            ub_l, ub_m, ub_r = rows_uv0[k + 1]
            la_l, la_m, la_r = rows_uv2[k]
            lb_l, lb_m, lb_r = rows_uv2[k + 1]
            self.add_quad(a_l, a_m, b_m, b_l, (ua_l, ua_m, ub_m, ub_l), (la_l, la_m, lb_m, lb_l), mat_idx, iid)
            self.add_quad(a_m, a_r, b_r, b_m, (ua_m, ua_r, ub_r, ub_m), (la_m, la_r, lb_r, lb_m), mat_idx, iid)

        iln, imn, irn = rows_idx[-1]
        unl, unm, unr = rows_uv0[-1]
        lnl, lnm, lnr = rows_uv2[-1]
        self.add_tri(iln, imn, tip_idx, (unl, unm, uv0_tip), (lnl, lnm, uv2_tip), mat_idx, iid)
        self.add_tri(imn, irn, tip_idx, (unm, unr, uv0_tip), (lnm, lnr, uv2_tip), mat_idx, iid)

    def _pack_uv2(self) -> tuple[dict[int, tuple[float, float, float, float, float]], int]:
        """Shelf-pack all metric UV2 islands into [0.015, 0.985]^2 with uniform texel density."""
        bounds: dict[int, list[float]] = {}
        island_world_area: dict[int, float] = {}
        island_uv_area: dict[int, float] = {}

        for vidxs, _uv0, uv2, _mat, iid in self.faces:
            b = bounds.get(iid)
            if b is None:
                b = [1e9, 1e9, -1e9, -1e9]
                bounds[iid] = b
                island_world_area[iid] = 0.0
                island_uv_area[iid] = 0.0
            for u, v in uv2:
                if u < b[0]:
                    b[0] = u
                if v < b[1]:
                    b[1] = v
                if u > b[2]:
                    b[2] = u
                if v > b[3]:
                    b[3] = v
            p0 = self.verts[vidxs[0]]
            q0 = uv2[0]
            for k in range(1, len(vidxs) - 1):
                p1, p2 = self.verts[vidxs[k]], self.verts[vidxs[k + 1]]
                q1, q2 = uv2[k], uv2[k + 1]
                island_world_area[iid] += 0.5 * (p1 - p0).cross(p2 - p0).length
                island_uv_area[iid] += 0.5 * abs((q1[0] - q0[0]) * (q2[1] - q0[1]) - (q1[1] - q0[1]) * (q2[0] - q0[0]))

        island_norm_scale: dict[int, float] = {}
        rects: list[tuple[int, float, float]] = []
        total_area = 0.0
        max_dim = 0.0
        for iid, (min_u, min_v, max_u, max_v) in bounds.items():
            wa = max(1e-6, island_world_area[iid])
            ua = max(1e-6, island_uv_area[iid])
            norm_s = math.sqrt(wa / ua)
            island_norm_scale[iid] = norm_s
            w = max(0.01, (max_u - min_u) * norm_s)
            h = max(0.01, (max_v - min_v) * norm_s)
            rects.append((iid, w, h))
            total_area += w * h
            max_dim = max(max_dim, w, h)

        rects.sort(key=lambda item: (-item[2], -item[1]))

        side = max(max_dim * 1.06, math.sqrt(total_area) * 1.18)
        while True:
            pad = max(0.008 * side, 0.004)
            cx = pad
            cy = pad
            row_h = 0.0
            placed: dict[int, tuple[float, float]] = {}
            fits = True
            for iid, w, h in rects:
                if cx + w + pad > side:
                    cx = pad
                    cy += row_h + pad
                    row_h = 0.0
                if cy + h + pad > side:
                    fits = False
                    break
                placed[iid] = (cx, cy)
                cx += w + pad
                if h > row_h:
                    row_h = h
            if fits:
                break
            side *= 1.09

        pack_scale = 0.97 / side
        transforms: dict[int, tuple[float, float, float, float, float]] = {}
        for iid, (px, py) in placed.items():
            min_u, min_v, _, _ = bounds[iid]
            s = island_norm_scale[iid] * pack_scale
            transforms[iid] = (min_u, min_v, s, 0.015 + px * pack_scale, 0.015 + py * pack_scale)

        target_res = 96.0 / pack_scale
        best_res = max(64, int(round(target_res)))
        for candidate in (128, 256, 512, 1024, 2048, 4096, 8192):
            d = candidate * pack_scale
            if 42.0 <= d <= 200.0:
                best_res = candidate
                break
        return transforms, best_res

    def build_object(
        self,
        location: Vector = Vector((0, 0, 0)),
        recalc_normals: bool = True,
        sharp_angle_deg: float | None = None,
    ) -> bpy.types.Object:
        transforms, lm_size = self._pack_uv2()

        mesh = bpy.data.meshes.new(self.name)
        bm = bmesh.new()
        uv0_layer = bm.loops.layers.uv.new("UVMap")
        uv2_layer = bm.loops.layers.uv.new("UV2")
        col_layer = bm.loops.layers.color.new("Col")

        bm_verts = [bm.verts.new(p) for p in self.verts]
        bm.verts.ensure_lookup_table()

        for vidxs, uv0, uv2, mat_idx, iid in self.faces:
            try:
                f = bm.faces.new([bm_verts[i] for i in vidxs])
            except ValueError:
                continue
            f.smooth = True
            f.material_index = mat_idx
            min_u, min_v, s, ox, oy = transforms[iid]
            for loop, u0, u2, vi in zip(f.loops, uv0, uv2, vidxs):
                loop[uv0_layer].uv = (u0[0], u0[1])
                lu = ox + (u2[0] - min_u) * s
                lv = oy + (u2[1] - min_v) * s
                loop[uv2_layer].uv = (max(0.001, min(0.999, lu)), max(0.001, min(0.999, lv)))
                loop[col_layer] = self.vcols[vi]

        if recalc_normals:
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        if sharp_angle_deg is not None:
            bm.normal_update()
            thresh = math.radians(sharp_angle_deg)
            sharp_edges = [
                e for e in bm.edges
                if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > thresh
            ]
            if sharp_edges:
                bmesh.ops.split_edges(bm, edges=sharp_edges)
        bm.to_mesh(mesh)
        bm.free()

        for mat in self.materials:
            mesh.materials.append(mat)
        mesh.uv_layers.active_index = 0
        if mesh.color_attributes:
            mesh.color_attributes.active_color_index = 0
            mesh.color_attributes.render_color_index = 0
        mesh.update()

        # Choose a power-of-two lightmap_size whose actual per-triangle UV2 density stays strictly inside 32..512 texels/m.
        mesh.calc_loop_triangles()
        uv2 = mesh.uv_layers[1].uv
        unit_min = float("inf")
        unit_max = 0.0
        for tri in mesh.loop_triangles:
            p0, p1, p2 = (mesh.vertices[i].co for i in tri.vertices)
            a3 = 0.5 * (p1 - p0).cross(p2 - p0).length
            if a3 <= 1e-12:
                continue
            ua, ub, uc = (uv2[i].vector for i in tri.loops)
            a2 = 0.5 * abs((ub - ua).cross(uc - ua))
            ud = math.sqrt(a2 / a3)
            if ud > 0.0:
                unit_min = min(unit_min, ud)
                unit_max = max(unit_max, ud)
        if unit_max > 0.0 and unit_min < float("inf"):
            for cand in (128, 256, 512, 1024, 2048, 4096, 8192):
                if unit_min * cand >= 33.0 and unit_max * cand <= 500.0:
                    lm_size = cand
                    break

        obj = bpy.data.objects.new(self.name, mesh)
        obj.location = location
        obj["lightmap_size"] = lm_size
        bpy.context.scene.collection.objects.link(obj)
        return obj


# ---------------------------------------------------------------------------
# Spherified-cube karst limestone rock builder
# ---------------------------------------------------------------------------

def build_spherified_karst(
    builder: ChartMeshBuilder,
    mat_idx: int,
    seg: int,
    scale: Vector,
    deform_fn,
    uv_scale: float = 0.25,
) -> None:
    """Create a closed stratified Mediterranean karst limestone rock mass."""
    cube_faces = [
        (Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))),
        (Vector((-1, 0, 0)), Vector((0, -1, 0)), Vector((0, 0, 1))),
        (Vector((0, 1, 0)), Vector((-1, 0, 0)), Vector((0, 0, 1))),
        (Vector((0, -1, 0)), Vector((1, 0, 0)), Vector((0, 0, 1))),
        (Vector((0, 0, 1)), Vector((1, 0, 0)), Vector((0, 1, 0))),
        (Vector((0, 0, -1)), Vector((1, 0, 0)), Vector((0, -1, 0))),
    ]

    vert_cache: dict[tuple[int, int, int], int] = {}

    def get_vertex(cube_p: Vector) -> tuple[int, Vector]:
        key = (round(cube_p.x * 10000), round(cube_p.y * 10000), round(cube_p.z * 10000))
        d = cube_p.normalized()
        p = deform_fn(d, scale)
        if key in vert_cache:
            return vert_cache[key], builder.verts[vert_cache[key]]
        ao = clamp(0.46 + 0.54 * (d.z * 0.5 + 0.5), 0.30, 1.0)
        idx = builder.add_vert(p, (ao, clamp(d.z * 0.5 + 0.5, 0.0, 1.0), 0.0, 0.0))
        vert_cache[key] = idx
        return idx, p

    for normal_axis, u_axis, v_axis in cube_faces:
        grid_pts: list[list[Vector]] = []
        grid_uv0: list[list[tuple[float, float]]] = []
        grid_idx: list[list[int]] = []
        for r in range(seg + 1):
            tv = (r / seg) * 2.0 - 1.0
            row_pts: list[Vector] = []
            row_uv0: list[tuple[float, float]] = []
            row_idx: list[int] = []
            for c in range(seg + 1):
                tu = (c / seg) * 2.0 - 1.0
                wu = math.tan(tu * math.pi * 0.25)
                wv = math.tan(tv * math.pi * 0.25)
                cp = normal_axis + u_axis * wu + v_axis * wv
                idx, p = get_vertex(cp)
                row_idx.append(idx)
                row_pts.append(p)
                row_uv0.append((p.dot(u_axis) * uv_scale, p.dot(v_axis) * uv_scale))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)
            grid_idx.append(row_idx)
        builder.add_grid(grid_pts, grid_uv0, mat_idx, flip=False, shared_indices=grid_idx)


# ---------------------------------------------------------------------------
# Clean named materials (16 total <= 16, ZERO embedded textures, Col wired)
# ---------------------------------------------------------------------------

def make_materials() -> dict[str, bpy.types.Material]:
    specs = {
        "cliff_limestone":       ((0.68, 0.63, 0.55, 1.0), 0.84, 0.0),
        "bark":                  ((0.26, 0.21, 0.17, 1.0), 0.90, 0.0),
        "pine_bark":             ((0.36, 0.23, 0.16, 1.0), 0.86, 0.0),
        "cypress_foliage":       ((0.08, 0.16, 0.09, 1.0), 0.62, 0.0),
        "stone_pine_foliage":    ((0.12, 0.21, 0.10, 1.0), 0.58, 0.0),
        "olive_foliage":         ((0.24, 0.30, 0.20, 1.0), 0.56, 0.0),
        "indoor_olive_foliage":  ((0.25, 0.32, 0.21, 1.0), 0.50, 0.0),
        "bougainvillea_leaf":    ((0.06, 0.14, 0.05, 1.0), 0.48, 0.0),
        "bougainvillea_blossom": ((0.72, 0.06, 0.28, 1.0), 0.54, 0.0),
        "yacht_hull_white":      ((0.94, 0.93, 0.91, 1.0), 0.10, 0.0),
        "yacht_hull_dark":       ((0.08, 0.11, 0.16, 1.0), 0.18, 0.08),
        "yacht_teak":            ((0.52, 0.35, 0.21, 1.0), 0.62, 0.0),
        "yacht_cushion":         ((0.89, 0.86, 0.79, 1.0), 0.76, 0.0),
        "yacht_glass":           ((0.04, 0.07, 0.10, 1.0), 0.05, 0.10),
        "yacht_chrome":          ((0.82, 0.85, 0.88, 1.0), 0.16, 0.92),
        "sail_canvas":           ((0.90, 0.88, 0.82, 1.0), 0.72, 0.0),
    }
    mats: dict[str, bpy.types.Material] = {}
    for name, (rgba, rough, metal) in specs.items():
        mat = bpy.data.materials.new(name=name)
        if mat.node_tree is None:
            mat.use_nodes = True
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        if bsdf:
            vcol_node = nt.nodes.new("ShaderNodeVertexColor")
            vcol_node.layer_name = "Col"
            mix_node = nt.nodes.new("ShaderNodeMix")
            mix_node.data_type = "RGBA"
            mix_node.blend_type = "MULTIPLY"
            mix_node.inputs["Factor"].default_value = 1.0
            mix_node.inputs[6].default_value = rgba
            nt.links.new(vcol_node.outputs["Color"], mix_node.inputs[7])
            nt.links.new(mix_node.outputs[2], bsdf.inputs["Base Color"])
            bsdf.inputs["Roughness"].default_value = rough
            bsdf.inputs["Metallic"].default_value = metal
        mats[name] = mat
    return mats


# ---------------------------------------------------------------------------
# 1 & 2. Iconic Italian Cypresses (lush multi-layered flame silhouettes!)
# ---------------------------------------------------------------------------

def build_italian_cypress(
    name: str,
    mats: dict[str, bpy.types.Material],
    height: float,
    max_radius: float,
    num_tiers: int,
    seed: int,
    location: Vector,
    lean: tuple[float, float] = (0.0, 0.0),
) -> bpy.types.Object:
    rng = random.Random(seed)
    slots = [mats["bark"], mats["cypress_foliage"]]
    M_BARK, M_LEAF = 0, 1
    b = ChartMeshBuilder(name, slots)

    trunk_pts: list[Vector] = []
    trunk_r: list[float] = []
    for i in range(14):
        t = i / 13.0
        z = t * height * 0.90
        sx = lean[0] * (t * t) + 0.09 * math.sin(t * math.pi * 1.4 + seed)
        sy = lean[1] * (t * t) + 0.07 * math.cos(t * math.pi * 1.2 - seed)
        trunk_pts.append(Vector((sx, sy, z)))
        flare = 1.0 + 0.48 * math.exp(-t * 9.0)
        trunk_r.append(max(0.032, 0.17 * (1.0 - 0.80 * t) * flare))

    b.add_tube(
        trunk_pts, trunk_r, sides=8, mat_idx=M_BARK,
        ridge_amp=0.09, ridge_freq=6.0, uv_scale_v=0.8,
        cap_top=True, cap_bottom=False, seed_offset=float(seed),
        vcol_fn=lambda tf: (0.45 + 0.35 * tf, tf, 0.0, clamp(tf * 0.65, 0.0, 1.0)),
    )

    def trunk_center(tf: float) -> Vector:
        sx = lean[0] * (tf * tf) + 0.09 * math.sin(tf * math.pi * 1.4 + seed)
        sy = lean[1] * (tf * tf) + 0.07 * math.cos(tf * math.pi * 1.2 - seed)
        return Vector((sx, sy, tf * height))

    golden_angle = 2.3999632
    ang_acc = rng.uniform(0.0, math.tau)

    for tier in range(num_tiers):
        tf = 0.06 + 0.88 * (tier / max(1, num_tiers - 1))
        base_swell = smoothstep(0.04, 0.22, tf)
        top_taper = (1.0 - smoothstep(0.30, 1.02, tf)) ** 0.74
        tuft_break = 0.82 + 0.24 * math.sin(tf * 21.0 + seed * 0.7) + 0.14 * math.cos(tf * 35.0 - seed)
        tier_r = max(0.15, max_radius * (0.26 + 0.80 * base_swell) * top_taper * tuft_break)

        plumes_in_tier = 11 if tf < 0.56 else (8 if tf < 0.82 else 5)
        center_p = trunk_center(tf)

        # Inner dark density core tufts + outer feathery ascending flame plumes!
        for k in range(plumes_in_tier):
            ang = ang_acc + (k / plumes_in_tier) * math.tau + rng.uniform(-0.22, 0.22)
            rad_dir = Vector((math.cos(ang), math.sin(ang), 0.0))
            tan_dir = Vector((-math.sin(ang), math.cos(ang), 0.0))

            # Outer sculpted flame plume
            pitch = math.radians(rng.uniform(52.0, 68.0) + 14.0 * tf)
            fwd = (rad_dir * math.cos(pitch) + Vector((0.0, 0.0, math.sin(pitch)))).normalized()
            right = (tan_dir * 0.80 + rad_dir.cross(fwd).normalized() * 0.20).normalized()
            upv = right.cross(fwd).normalized()

            origin = center_p + rad_dir * (tier_r * rng.uniform(0.12, 0.36)) + Vector((0.0, 0.0, rng.uniform(-0.20, 0.20)))
            plen = clamp(tier_r * rng.uniform(1.50, 2.15) + 0.48 * (1.0 - tf), 0.55, 2.95)
            pwid = plen * rng.uniform(0.44, 0.62)

            b.add_foliage_plume(
                origin=origin,
                forward=fwd,
                right=right,
                up=upv,
                length=plen,
                max_width=pwid,
                arch=rng.uniform(-0.15, -0.05),
                v_camber=rng.uniform(-0.24, -0.10),
                twist=rng.uniform(-0.28, 0.28),
                mat_idx=M_LEAF,
                segs_len=4,
                ao_base=0.18 + 0.20 * tf,
                ao_tip=0.88 + 0.12 * tf,
                height_frac=tf,
                sun_tip=0.45 + 0.50 * tf,
                sway_base=clamp(0.14 + 0.55 * tf, 0.0, 1.0),
                sway_tip=clamp(0.32 + 0.68 * tf, 0.0, 1.0),
            )

            # Secondary radial cross-fin tuft every alternate plume for 360-degree volumetric depth!
            if k % 2 == 0 and tf < 0.86:
                cross_r = (rad_dir * 0.65 + tan_dir * 0.35).normalized()
                cross_r = (cross_r - fwd * cross_r.dot(fwd)).normalized()
                cross_u = cross_r.cross(fwd).normalized()
                b.add_foliage_plume(
                    origin=origin + rad_dir * 0.06,
                    forward=(fwd + Vector((0.0, 0.0, 0.14))).normalized(),
                    right=cross_r,
                    up=cross_u,
                    length=plen * 0.78,
                    max_width=pwid * 0.82,
                    arch=-0.08,
                    v_camber=-0.16,
                    twist=rng.uniform(-0.22, 0.22),
                    mat_idx=M_LEAF,
                    segs_len=3,
                    ao_base=0.14 + 0.18 * tf,
                    ao_tip=0.76 + 0.16 * tf,
                    height_frac=tf,
                    sun_tip=0.35 + 0.45 * tf,
                    sway_base=clamp(0.14 + 0.55 * tf, 0.0, 1.0),
                    sway_tip=clamp(0.30 + 0.66 * tf, 0.0, 1.0),
                )
        ang_acc += golden_angle

    # Sculpted asymmetrical flame-spire apex (7 slender vertical wisps!).
    apex_p = trunk_center(0.89)
    for k in range(7):
        ang = k * (math.tau / 7.0) + rng.uniform(-0.2, 0.2)
        rad = Vector((math.cos(ang), math.sin(ang), 0.0))
        tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
        tilt = 0.08 if k == 0 else rng.uniform(0.12, 0.24)
        fwd = (rad * tilt + Vector((0.0, 0.0, 1.0))).normalized()
        upv = tan.cross(fwd).normalized()
        b.add_foliage_plume(
            origin=apex_p + rad * 0.07 + Vector((0.0, 0.0, -0.45 + 0.14 * k)),
            forward=fwd,
            right=tan,
            up=upv,
            length=height * (0.15 if k == 0 else rng.uniform(0.09, 0.13)),
            max_width=0.48 if k == 0 else 0.36,
            arch=-0.06,
            v_camber=-0.14,
            twist=rng.uniform(-0.2, 0.2),
            mat_idx=M_LEAF,
            segs_len=4,
            ao_base=0.45,
            ao_tip=1.0,
            height_frac=0.98,
            sun_tip=0.96,
            sway_base=0.84,
            sway_tip=1.0,
        )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 3. Mediterranean Umbrella Stone Pine (Pinus pinea)
# ---------------------------------------------------------------------------

def build_stone_pine_umbrella(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 3141,
) -> bpy.types.Object:
    rng = random.Random(seed)
    slots = [mats["pine_bark"], mats["stone_pine_foliage"]]
    M_BARK, M_LEAF = 0, 1
    b = ChartMeshBuilder("SM_StonePineUmbrella", slots)

    # Tall sculptural sinuous trunk clearing lower 7.5 m before spreading into umbrella crown!
    trunk_pts: list[Vector] = []
    trunk_r: list[float] = []
    for i in range(14):
        t = i / 13.0
        z = t * 8.5
        sx = 0.90 * math.sin(t * math.pi * 0.85) + 0.24 * math.sin(t * math.pi * 2.1)
        sy = -0.48 * t + 0.18 * math.cos(t * math.pi * 1.7)
        trunk_pts.append(Vector((sx, sy, z)))
        flare = 1.0 + 0.45 * math.exp(-t * 8.0)
        trunk_r.append(max(0.22, 0.46 * (1.0 - 0.46 * t) * flare))

    b.add_tube(
        trunk_pts, trunk_r, sides=10, mat_idx=M_BARK,
        ridge_amp=0.10, ridge_freq=7.0, uv_scale_v=0.65,
        cap_top=True, cap_bottom=False, seed_offset=float(seed),
        vcol_fn=lambda tf: (0.62 + 0.30 * tf, tf, 0.0, clamp(tf * 0.45, 0.0, 1.0)),
    )

    fork_base = trunk_pts[-2]
    limb_specs = [
        (0.12, 5.2, 3.6, 0.23),
        (1.04, 4.7, 3.9, 0.21),
        (1.98, 5.3, 3.4, 0.23),
        (2.94, 4.6, 3.8, 0.20),
        (3.92, 5.0, 3.5, 0.22),
        (4.86, 4.5, 4.0, 0.20),
        (5.68, 3.9, 4.3, 0.18),
    ]

    crown_clusters: list[tuple[Vector, float, float]] = []

    for idx, (ang, reach, rise, r0) in enumerate(limb_specs):
        rad = Vector((math.cos(ang), math.sin(ang), 0.0))
        tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
        limb_pts: list[Vector] = []
        limb_rad: list[float] = []
        start_p = fork_base + Vector((0.0, 0.0, -0.80 + 0.22 * (idx % 3)))
        for s in range(8):
            u = s / 7.0
            curve_z = rise * (u ** 0.78) + 0.36 * math.sin(u * math.pi)
            sway_lat = 0.40 * math.sin(u * math.pi + idx)
            p = start_p + rad * (reach * u) + tan * sway_lat + Vector((0.0, 0.0, curve_z))
            limb_pts.append(p)
            limb_rad.append(max(0.055, r0 * (1.0 - 0.72 * u)))
        b.add_tube(
            limb_pts, limb_rad, sides=7, mat_idx=M_BARK,
            ridge_amp=0.06, ridge_freq=5.0, uv_scale_v=0.75,
            cap_top=True, cap_bottom=False, seed_offset=float(seed + idx * 17),
            vcol_fn=lambda tf: (0.55 + 0.35 * tf, 0.72 + 0.25 * tf, 0.0, 0.55),
        )
        for sign in (-1.0, 1.0):
            sub_origin = limb_pts[4]
            sub_ang = ang + sign * rng.uniform(0.34, 0.58)
            srad = Vector((math.cos(sub_ang), math.sin(sub_ang), 0.0))
            sub_pts = [
                sub_origin,
                sub_origin + srad * 1.25 + Vector((0.0, 0.0, 0.65)),
                sub_origin + srad * 2.30 + Vector((0.0, 0.0, 1.05)),
            ]
            b.add_tube(sub_pts, [0.105, 0.068, 0.038], sides=5, mat_idx=M_BARK, cap_top=True)
            crown_clusters.append((sub_pts[-1] + Vector((0.0, 0.0, 0.24)), 2.35, 0.82))

        crown_clusters.append((limb_pts[-1] + Vector((0.0, 0.0, 0.30)), 2.55, 0.88))

    # Rich domed Mediterranean umbrella roof clusters with fuller mid-dome canopy volume
    crown_clusters.extend([
        (fork_base + Vector((0.1, -0.1, 4.95)), 3.10, 0.98),
        (fork_base + Vector((-1.7, 1.3, 4.35)), 2.70, 0.93),
        (fork_base + Vector((1.8, -1.4, 4.30)), 2.70, 0.93),
        (fork_base + Vector((-1.4, -1.7, 4.15)), 2.55, 0.90),
        (fork_base + Vector((1.5, 1.7, 4.20)), 2.55, 0.90),
        (fork_base + Vector((0.0, 2.5, 3.85)), 2.45, 0.87),
        (fork_base + Vector((0.0, -2.6, 3.85)), 2.45, 0.87),
        (fork_base + Vector((-2.9, 0.2, 3.70)), 2.40, 0.85),
        (fork_base + Vector((2.8, -0.3, 3.70)), 2.40, 0.85),
        (fork_base + Vector((-0.8, 0.6, 4.65)), 2.60, 0.96),
        (fork_base + Vector((0.9, -0.7, 4.60)), 2.60, 0.96),
    ])

    for c_pos, c_rad, h_frac in crown_clusters:
        n_fronds = 14
        for k in range(n_fronds):
            ang = (k / n_fronds) * math.tau + rng.uniform(-0.20, 0.20)
            rad = Vector((math.cos(ang), math.sin(ang), 0.0))
            tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
            ring_layer = k % 3
            pitch = math.radians(8.0 + 20.0 * ring_layer + rng.uniform(-5.0, 8.0))
            fwd = (rad * math.cos(pitch) + Vector((0.0, 0.0, math.sin(pitch)))).normalized()
            upv = tan.cross(fwd).normalized()
            orig = c_pos + rad * (c_rad * rng.uniform(0.06, 0.36)) + Vector((0.0, 0.0, -0.26 + 0.28 * ring_layer))
            flen = c_rad * rng.uniform(0.74, 1.12)
            fwid = flen * rng.uniform(0.58, 0.76)

            b.add_foliage_plume(
                origin=orig,
                forward=fwd,
                right=tan,
                up=upv,
                length=flen,
                max_width=fwid,
                arch=rng.uniform(0.06, 0.16),
                v_camber=-0.18,
                twist=rng.uniform(-0.22, 0.22),
                mat_idx=M_LEAF,
                segs_len=4,
                ao_base=0.18 + 0.20 * (ring_layer / 2.0),
                ao_tip=0.86 + 0.14 * (ring_layer / 2.0),
                height_frac=h_frac,
                sun_tip=0.55 + 0.42 * (ring_layer / 2.0),
                sway_base=0.45,
                sway_tip=0.92,
            )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 4. Gnarled Mediterranean Coastal Olive / Maquis Scrub
# ---------------------------------------------------------------------------

def build_coastal_olive_shrub(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 4409,
) -> bpy.types.Object:
    rng = random.Random(seed)
    slots = [mats["bark"], mats["olive_foliage"]]
    M_BARK, M_LEAF = 0, 1
    b = ChartMeshBuilder("SM_CoastalOliveShrub", slots)

    for s_idx in range(7):
        ang = (s_idx / 7.0) * math.tau + rng.uniform(-0.30, 0.30)
        rad = Vector((math.cos(ang), math.sin(ang), 0.0))
        tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
        reach = rng.uniform(1.15, 1.85)
        h = rng.uniform(1.50, 2.45)
        pts = [
            Vector((0.0, 0.0, -0.15)),
            rad * (reach * 0.32) + tan * rng.uniform(-0.18, 0.18) + Vector((0.0, 0.0, h * 0.36)),
            rad * (reach * 0.68) + tan * rng.uniform(-0.22, 0.22) + Vector((0.0, 0.0, h * 0.72)),
            rad * reach + Vector((0.0, 0.0, h)),
        ]
        b.add_tube(pts, [0.11, 0.082, 0.056, 0.030], sides=6, mat_idx=M_BARK, ridge_amp=0.10, cap_top=True)

        for node_p in (pts[2], pts[3]):
            for k in range(9):
                fang = (k / 9.0) * math.tau + rng.uniform(-0.28, 0.28)
                frad = Vector((math.cos(fang), math.sin(fang), 0.0))
                ftan = Vector((-math.sin(fang), math.cos(fang), 0.0))
                pitch = math.radians(rng.uniform(8.0, 56.0))
                fwd = (frad * math.cos(pitch) + Vector((0.0, 0.0, math.sin(pitch)))).normalized()
                upv = ftan.cross(fwd).normalized()
                flen = rng.uniform(0.68, 1.12)
                b.add_foliage_plume(
                    origin=node_p + frad * rng.uniform(0.05, 0.22),
                    forward=fwd,
                    right=ftan,
                    up=upv,
                    length=flen,
                    max_width=flen * rng.uniform(0.56, 0.74),
                    arch=rng.uniform(0.04, 0.14),
                    v_camber=-0.16,
                    twist=rng.uniform(-0.35, 0.35),
                    mat_idx=M_LEAF,
                    segs_len=4,
                    ao_base=0.32,
                    ao_tip=0.98,
                    height_frac=clamp(node_p.z / 2.4, 0.2, 1.0),
                    sun_tip=0.82,
                    sway_base=0.22,
                    sway_tip=0.78,
                )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 5. Sheltered Villa Indoor Potted Olive Tree (sway = 0.0, static shader!)
# ---------------------------------------------------------------------------

def build_indoor_olive_tree(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 5507,
) -> bpy.types.Object:
    rng = random.Random(seed)
    slots = [mats["bark"], mats["indoor_olive_foliage"]]
    M_BARK, M_LEAF = 0, 1
    b = ChartMeshBuilder("SM_IndoorOliveTree", slots)

    trunk_pts = [
        Vector((0.0, 0.0, -0.05)),
        Vector((0.07, -0.04, 0.35)),
        Vector((-0.06, 0.05, 0.76)),
        Vector((0.03, 0.02, 1.15)),
    ]
    b.add_tube(
        trunk_pts, [0.072, 0.056, 0.046, 0.038], sides=8, mat_idx=M_BARK,
        ridge_amp=0.08, cap_top=True,
        vcol_fn=lambda tf: (0.72 + 0.20 * tf, tf, 0.0, 0.0),
    )

    fork = trunk_pts[-1]
    for b_idx in range(7):
        ang = (b_idx / 7.0) * math.tau + 0.4 + rng.uniform(-0.2, 0.2)
        rad = Vector((math.cos(ang), math.sin(ang), 0.0))
        tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
        reach = rng.uniform(0.38, 0.64)
        rise = rng.uniform(0.70, 1.18)
        pts = [
            fork + Vector((0.0, 0.0, -0.10)),
            fork + rad * (reach * 0.46) + tan * rng.uniform(-0.08, 0.08) + Vector((0.0, 0.0, rise * 0.46)),
            fork + rad * reach + Vector((0.0, 0.0, rise)),
        ]
        b.add_tube(pts, [0.032, 0.020, 0.012], sides=6, mat_idx=M_BARK, cap_top=True)

        for node_p in (pts[1], pts[2]):
            for k in range(8):
                fang = (k / 8.0) * math.tau + rng.uniform(-0.28, 0.28)
                frad = Vector((math.cos(fang), math.sin(fang), 0.0))
                ftan = Vector((-math.sin(fang), math.cos(fang), 0.0))
                pitch = math.radians(rng.uniform(12.0, 60.0))
                fwd = (frad * math.cos(pitch) + Vector((0.0, 0.0, math.sin(pitch)))).normalized()
                upv = ftan.cross(fwd).normalized()
                flen = rng.uniform(0.32, 0.52)
                b.add_foliage_plume(
                    origin=node_p + frad * 0.04,
                    forward=fwd,
                    right=ftan,
                    up=upv,
                    length=flen,
                    max_width=flen * rng.uniform(0.56, 0.74),
                    arch=0.08,
                    v_camber=-0.14,
                    twist=rng.uniform(-0.3, 0.3),
                    mat_idx=M_LEAF,
                    segs_len=4,
                    ao_base=0.38,
                    ao_tip=0.98,
                    height_frac=clamp(node_p.z / 2.4, 0.3, 1.0),
                    sun_tip=0.85,
                    sway_base=0.0,
                    sway_tip=0.0,
                )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 6-9. High-Detail Stratified Karst Limestone Cliffs, Sea-Stacks & Boulders
# ---------------------------------------------------------------------------

def _planar_karst_clip(d: Vector, planes: list[tuple[Vector, float]]) -> float:
    """Intersect directional ray with angled karst fracture planes to carve crisp angular rock slabs."""
    r = 1.15
    for n, dist in planes:
        proj = d.dot(n)
        if proj > 0.12:
            # Smooth-min planar intersection preserves sharp chiseled facets without pinching
            cand = dist / proj
            if cand < r:
                r = r - 0.82 * (r - cand)
    return clamp(r, 0.42, 1.18)


def build_karst_cliff_outcrop(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    b = ChartMeshBuilder("SM_KarstCliffOutcrop", [mats["cliff_limestone"]])

    # 12 deterministic angled tectonic fracture planes carving sharp stepped Mediterranean karst facets!
    planes = [
        (Vector((1.0, 0.15, 0.08)).normalized(), 0.84),
        (Vector((0.76, 0.62, 0.16)).normalized(), 0.82),
        (Vector((0.74, -0.64, 0.14)).normalized(), 0.80),
        (Vector((-0.88, 0.34, 0.12)).normalized(), 0.86),
        (Vector((-0.78, -0.58, 0.15)).normalized(), 0.82),
        (Vector((0.18, 0.96, 0.16)).normalized(), 0.78),
        (Vector((-0.22, -0.95, 0.18)).normalized(), 0.78),
        (Vector((0.35, 0.22, 0.91)).normalized(), 0.84),
        (Vector((-0.38, -0.18, 0.90)).normalized(), 0.86),
        (Vector((0.55, -0.35, 0.75)).normalized(), 0.80),
        (Vector((-0.48, 0.44, 0.76)).normalized(), 0.82),
        (Vector((0.0, 0.0, -1.0)), 0.92),
    ]

    def deform(d: Vector, scale: Vector) -> Vector:
        # Crisp angular planar rock mass + sharp vertical cleavage ribs + terraced fracture ledges!
        planar_r = _planar_karst_clip(d, planes)
        # Sharp vertical fracture buttresses running down the sheer cliff wall
        v_rib = ridged3(d.x * 3.1 + 3.1, d.y * 3.1 - 1.7, d.z * 0.48, octaves=3)
        # Smooth organic karst bedding ledges without jagged single-row fold steps
        z_quant = d.z * 3.6 + 0.65 * fbm3(d.x * 1.8, d.y * 1.8, d.z * 0.9, octaves=2)
        macro = fbm3(d.x * 1.3 - 2.2, d.y * 1.3 + 4.5, d.z * 0.9, octaves=3)
        step_cut = 0.024 * math.sin(z_quant * math.pi * 2.0) * (0.45 + 0.55 * macro)
        top_taper = 1.0 - 0.20 * smoothstep(0.45, 0.98, d.z)
        r_xy = (planar_r * 0.84 + 0.20 * v_rib + 0.08 * macro + step_cut) * top_taper
        r_z = planar_r * 0.92 + 0.12 * v_rib + 0.06 * macro
        return Vector((d.x * scale.x * r_xy, d.y * scale.y * r_xy, d.z * scale.z * r_z))

    build_spherified_karst(b, 0, seg=24, scale=Vector((10.8, 6.0, 9.8)), deform_fn=deform, uv_scale=0.12)
    return b.build_object(location=location, sharp_angle_deg=None)


def build_limestone_sea_stack(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    b = ChartMeshBuilder("SM_LimestoneSeaStack", [mats["cliff_limestone"]])

    planes = [
        (Vector((0.92, 0.35, 0.14)).normalized(), 0.82),
        (Vector((-0.88, 0.44, 0.18)).normalized(), 0.80),
        (Vector((0.26, -0.94, 0.18)).normalized(), 0.78),
        (Vector((-0.34, 0.91, 0.22)).normalized(), 0.76),
        (Vector((0.52, -0.52, 0.68)).normalized(), 0.84),
        (Vector((-0.46, 0.38, 0.80)).normalized(), 0.82),
        (Vector((0.0, 0.0, -1.0)), 0.94),
    ]

    def deform(d: Vector, scale: Vector) -> Vector:
        planar_r = _planar_karst_clip(d, planes)
        taper = 1.14 - 0.46 * smoothstep(-0.2, 0.95, d.z)
        crag = ridged3(d.x * 2.8 + 6.4, d.y * 2.8 + 2.1, d.z * 0.95, octaves=3)
        macro = fbm3(d.x * 1.4 - 1.2, d.y * 1.4 + 3.3, d.z * 1.0, octaves=2)
        r_xy = (planar_r * 0.80 + 0.22 * crag + 0.08 * macro) * taper
        r_z = planar_r * 0.90 + 0.16 * crag
        return Vector((d.x * scale.x * r_xy, d.y * scale.y * r_xy, d.z * scale.z * r_z))

    build_spherified_karst(b, 0, seg=20, scale=Vector((4.6, 3.5, 5.4)), deform_fn=deform, uv_scale=0.18)
    return b.build_object(location=location, sharp_angle_deg=None)


def build_limestone_boulder(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    b = ChartMeshBuilder("SM_LimestoneBoulderA", [mats["cliff_limestone"]])

    planes = [
        (Vector((0.88, 0.42, 0.22)).normalized(), 0.84),
        (Vector((-0.82, -0.48, 0.30)).normalized(), 0.82),
        (Vector((0.18, -0.90, 0.40)).normalized(), 0.80),
        (Vector((-0.25, 0.86, 0.44)).normalized(), 0.82),
        (Vector((0.20, 0.12, 0.97)).normalized(), 0.82),
    ]

    def deform(d: Vector, scale: Vector) -> Vector:
        planar_r = _planar_karst_clip(d, planes)
        crag = ridged3(d.x * 2.3 + 1.9, d.y * 2.3 - 3.3, d.z * 1.6, octaves=3)
        r = planar_r * 0.82 + 0.20 * crag
        return Vector((d.x * scale.x * r, d.y * scale.y * r, d.z * scale.z * r))

    build_spherified_karst(b, 0, seg=18, scale=Vector((1.75, 1.32, 1.05)), deform_fn=deform, uv_scale=0.32)
    return b.build_object(location=location, sharp_angle_deg=None)


def build_terrace_wall_rock(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    b = ChartMeshBuilder("SM_TerraceWallRock", [mats["cliff_limestone"]])

    planes = [
        (Vector((0.92, 0.28, 0.24)).normalized(), 0.86),
        (Vector((-0.90, -0.32, 0.26)).normalized(), 0.86),
        (Vector((0.15, 0.94, 0.30)).normalized(), 0.80),
        (Vector((-0.18, -0.92, 0.34)).normalized(), 0.80),
        (Vector((0.0, 0.0, 1.0)), 0.82),
    ]

    def deform(d: Vector, scale: Vector) -> Vector:
        planar_r = _planar_karst_clip(d, planes)
        crag = ridged3(d.x * 2.0 - 4.1, d.y * 2.0 + 1.2, d.z * 1.4, octaves=3)
        r = planar_r * 0.86 + 0.16 * crag
        return Vector((d.x * scale.x * r, d.y * scale.y * r, d.z * scale.z * r))

    build_spherified_karst(b, 0, seg=14, scale=Vector((2.85, 1.55, 1.22)), deform_fn=deform, uv_scale=0.25)
    return b.build_object(location=location, sharp_angle_deg=None)


# ---------------------------------------------------------------------------
# 9b. Dry-Stacked Mediterranean Limestone Retaining Wall (SM_DryStoneWall)
# ---------------------------------------------------------------------------

def build_dry_stone_wall(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 7321,
) -> bpy.types.Object:
    """Sculpt a 7.4 m curved dry-stacked Mediterranean limestone terrace retaining wall.

    Extends 0.65 m below Z=0 so it embeds cleanly into sloped hillsides without floating,
    with 5 staggered courses of individually jittered limestone blocks, dark recessed joints,
    and heavy weathered cap stones along the crest (Z ~ 1.42 m).
    """
    rng = random.Random(seed)
    b = ChartMeshBuilder("SM_DryStoneWall", [mats["cliff_limestone"]])

    wall_len = 7.4
    wall_thick = 0.78
    curve_amp = 0.36

    def spine_pt(u: float) -> tuple[Vector, float]:
        x = (u - 0.5) * wall_len
        y = curve_amp * math.sin((u - 0.5) * math.pi)
        dy_dx = (curve_amp * math.pi / wall_len) * math.cos((u - 0.5) * math.pi)
        yaw = math.atan2(dy_dx, 1.0)
        return Vector((x, y, 0.0)), yaw

    # Dark recessed rubble core so mortarless dry-stone joints show real shadow depth (no light leaks!)
    n_core = 14
    for s_sign in (-1.0, 1.0):
        c_pts: list[list[Vector]] = []
        c_uv: list[list[tuple[float, float]]] = []
        c_col: list[list[tuple[float, float, float, float]]] = []
        for r, z_v in enumerate((-0.65, 1.26)):
            row_p, row_u, row_c = [], [], []
            for c in range(n_core):
                u = c / (n_core - 1)
                sp, yaw = spine_pt(u)
                n_out = Vector((-math.sin(yaw), math.cos(yaw), 0.0)) * (s_sign * (wall_thick * 0.41))
                row_p.append(sp + n_out + Vector((0.0, 0.0, z_v)))
                row_u.append((u * 3.5, float(r) * 0.9))
                row_c.append((0.36 + 0.14 * r, 0.35 + 0.35 * r, 0.0, 0.0))
            c_pts.append(row_p)
            c_uv.append(row_u)
            c_col.append(row_c)
        b.add_grid(c_pts, c_uv, 0, flip=(s_sign > 0), grid_cols=c_col)

    # 5 staggered courses of hand-dressed dry-stacked Mediterranean karst limestone blocks
    course_specs = [
        # (z_bot, height, avg_len, protrude)
        (-0.58, 0.42, 0.78, 0.05),
        (-0.18, 0.36, 0.68, 0.04),
        (0.16,  0.34, 0.62, 0.04),
        (0.48,  0.32, 0.58, 0.03),
        (0.78,  0.30, 0.56, 0.03),
        (1.06,  0.24, 0.64, 0.04),
    ]
    for c_idx, (zb, ch, avg_l, prot) in enumerate(course_specs):
        u = 0.01 + (0.04 if c_idx % 2 == 1 else 0.0)
        while u < 0.985:
            du = (avg_l * rng.uniform(0.72, 1.32)) / wall_len
            u_end = min(0.995, u + du)
            u_mid = 0.5 * (u + u_end)
            seg_l = max(0.28, (u_end - u) * wall_len - rng.uniform(0.02, 0.045))
            sp, yaw = spine_pt(u_mid)
            h_var = ch * rng.uniform(0.86, 1.08)
            th_var = wall_thick + rng.uniform(-0.04, prot * 2.0)
            y_jit = rng.uniform(-0.035, 0.035)
            z_mid = zb + h_var * 0.5 + rng.uniform(-0.02, 0.02)
            # Slight batter (wider at base, gently tapering inward toward top)
            batter = 0.06 * (1.0 - clamp((z_mid + 0.5) / 1.9, 0.0, 1.0))
            ao = clamp(0.68 + 0.24 * ((z_mid + 0.5) / 1.9) + rng.uniform(-0.12, 0.10), 0.48, 0.98)
            n_lat = Vector((-math.sin(yaw), math.cos(yaw), 0.0))
            b.add_box(
                center=sp + n_lat * y_jit + Vector((0.0, 0.0, z_mid)),
                size=Vector((seg_l, th_var + batter * 2.0, h_var)),
                mat_idx=0,
                yaw=yaw + rng.uniform(-0.035, 0.035),
                pitch=rng.uniform(-0.03, 0.03),
                col=(ao, clamp((z_mid + 0.5) / 2.0, 0.1, 1.0), 0.0, 0.0),
                uv_scale=0.35,
            )
            u = u_end + rng.uniform(0.004, 0.010)

    # Heavy weathered flat limestone coping slabs crowning the top of the retaining wall (Z ~ 1.38 m)
    u = 0.0
    while u < 0.99:
        du = rng.uniform(0.62, 0.95) / wall_len
        u_end = min(1.0, u + du)
        u_mid = 0.5 * (u + u_end)
        seg_l = max(0.35, (u_end - u) * wall_len - 0.025)
        sp, yaw = spine_pt(u_mid)
        h_cap = rng.uniform(0.14, 0.19)
        b.add_box(
            center=sp + Vector((0.0, 0.0, 1.30 + h_cap * 0.5)),
            size=Vector((seg_l, wall_thick + rng.uniform(0.08, 0.16), h_cap)),
            mat_idx=0,
            yaw=yaw + rng.uniform(-0.02, 0.02),
            pitch=rng.uniform(-0.02, 0.02),
            col=(rng.uniform(0.86, 0.98), 0.95, 0.0, 0.0),
            uv_scale=0.32,
        )
        u = u_end + 0.004

    return b.build_object(location=location, sharp_angle_deg=None)


# ---------------------------------------------------------------------------
# 9c. Cascading Mediterranean Bougainvillea (SM_BougainvilleaCascade)
# ---------------------------------------------------------------------------

def build_bougainvillea_cascade(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 8419,
) -> bpy.types.Object:
    """Sculpt a lush cascading bougainvillea vine tumbling over stone walls & cliff ledges.

    Origin sits at the top lip of a wall/ledge: woody stems mound upward (~1.2 m) and spill
    forward/downward (-Y/+X front face down to Z = -1.45 m) with dark-green leaf clusters
    studded with vibrant magenta-crimson blossom sprays.
    """
    rng = random.Random(seed)
    slots = [mats["bark"], mats["bougainvillea_leaf"], mats["bougainvillea_blossom"]]
    M_BARK, M_LEAF, M_BLOOM = 0, 1, 2
    b = ChartMeshBuilder("SM_BougainvilleaCascade", slots)

    # 6 sinuous woody cascading vine stems arching up over the wall coping and draping down +Y front
    vine_nodes: list[tuple[Vector, Vector, float]] = []
    for s_idx in range(6):
        x0 = (s_idx / 5.0 - 0.5) * 2.5 + rng.uniform(-0.18, 0.18)
        spill_len = rng.uniform(1.15, 1.85)
        crown_h = rng.uniform(0.65, 1.25)
        pts = [
            Vector((x0 * 0.72, -0.52, -0.15)),
            Vector((x0 * 0.88, -0.18, crown_h * 0.72)),
            Vector((x0 + rng.uniform(-0.15, 0.15), 0.28, crown_h * 0.85)),
            Vector((x0 + rng.uniform(-0.22, 0.22), 0.62, crown_h * 0.18)),
            Vector((x0 + rng.uniform(-0.26, 0.26), 0.74 + rng.uniform(0.0, 0.18), -spill_len * 0.52)),
            Vector((x0 + rng.uniform(-0.28, 0.28), 0.72 + rng.uniform(0.0, 0.22), -spill_len)),
        ]
        b.add_tube(pts, [0.055, 0.045, 0.036, 0.028, 0.020, 0.012], sides=5, mat_idx=M_BARK, cap_top=True)
        for k in range(1, len(pts)):
            tang = (pts[k] - pts[k - 1]).normalized()
            vine_nodes.append((pts[k], tang, 1.0 - (k - 1) / float(len(pts))))

    # Rich layered dark-green leaves + vibrant magenta-crimson blossom bract clusters
    for pos, tang, height_w in vine_nodes:
        # 5 dark-green leaf plumes radiating around each vine node
        for k in range(5):
            ang = (k / 5.0) * math.tau + rng.uniform(-0.35, 0.35)
            rad = Vector((math.cos(ang), math.sin(ang) * 0.75 + 0.35, rng.uniform(-0.45, 0.55))).normalized()
            fwd = (rad * 0.68 + tang * 0.32).normalized()
            ref = Vector((0.0, 0.0, 1.0)) if abs(fwd.z) < 0.85 else Vector((1.0, 0.0, 0.0))
            right = fwd.cross(ref).normalized()
            upv = right.cross(fwd).normalized()
            flen = rng.uniform(0.54, 0.86)
            b.add_foliage_plume(
                origin=pos + Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.08, 0.12), rng.uniform(-0.10, 0.10))),
                forward=fwd,
                right=right,
                up=upv,
                length=flen,
                max_width=flen * rng.uniform(0.62, 0.80),
                arch=rng.uniform(-0.12, 0.10),
                v_camber=-0.16,
                twist=rng.uniform(-0.42, 0.42),
                mat_idx=M_LEAF,
                segs_len=3,
                ao_base=0.28 + 0.20 * height_w,
                ao_tip=0.92,
                height_frac=clamp(0.35 + 0.55 * height_w, 0.1, 1.0),
                sun_tip=0.72,
                sway_base=0.14,
                sway_tip=0.58,
            )

        # 5 abundant vibrant magenta-crimson blossom sprays blooming on outer sunlit side!
        for k in range(5):
            ang = (k / 5.0) * math.tau + rng.uniform(-0.40, 0.40)
            out_bias = Vector((math.cos(ang) * 0.75, 0.55 + 0.45 * math.sin(ang), rng.uniform(-0.35, 0.65))).normalized()
            fwd = (out_bias * 0.78 + tang * 0.22).normalized()
            ref = Vector((0.0, 0.0, 1.0)) if abs(fwd.z) < 0.85 else Vector((1.0, 0.0, 0.0))
            right = fwd.cross(ref).normalized()
            upv = right.cross(fwd).normalized()
            flen = rng.uniform(0.46, 0.78)
            b.add_foliage_plume(
                origin=pos + out_bias * rng.uniform(0.10, 0.28),
                forward=fwd,
                right=right,
                up=upv,
                length=flen,
                max_width=flen * rng.uniform(0.68, 0.88),
                arch=rng.uniform(-0.08, 0.14),
                v_camber=-0.20,
                twist=rng.uniform(-0.50, 0.50),
                mat_idx=M_BLOOM,
                segs_len=3,
                ao_base=0.52 + 0.22 * height_w,
                ao_tip=1.0,
                height_frac=clamp(0.45 + 0.50 * height_w, 0.2, 1.0),
                sun_tip=0.95,
                sway_base=0.22,
                sway_tip=0.72,
            )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 9d. Low Mediterranean Rosemary & Maquis Garrigue Scrub (SM_MaquisScrub)
# ---------------------------------------------------------------------------

def build_maquis_scrub(
    mats: dict[str, bpy.types.Material],
    location: Vector,
    seed: int = 9103,
) -> bpy.types.Object:
    """Sculpt a dense low-mounding Mediterranean rosemary/lentisk/garrigue hillside shrub."""
    rng = random.Random(seed)
    slots = [mats["bark"], mats["olive_foliage"]]
    M_BARK, M_LEAF = 0, 1
    b = ChartMeshBuilder("SM_MaquisScrub", slots)

    # 8 low sprawling woody stems hugging sloped limestone ground
    for s_idx in range(8):
        ang = (s_idx / 8.0) * math.tau + rng.uniform(-0.32, 0.32)
        rad = Vector((math.cos(ang), math.sin(ang), 0.0))
        tan = Vector((-math.sin(ang), math.cos(ang), 0.0))
        reach = rng.uniform(0.75, 1.32)
        h = rng.uniform(0.52, 0.98)
        pts = [
            Vector((0.0, 0.0, -0.22)),
            rad * (reach * 0.45) + tan * rng.uniform(-0.14, 0.14) + Vector((0.0, 0.0, h * 0.48)),
            rad * reach + Vector((0.0, 0.0, h)),
        ]
        b.add_tube(pts, [0.058, 0.038, 0.020], sides=5, mat_idx=M_BARK, cap_top=True)

        for node_p in (pts[1], pts[2]):
            for k in range(6):
                fang = (k / 6.0) * math.tau + rng.uniform(-0.34, 0.34)
                frad = Vector((math.cos(fang), math.sin(fang), 0.0))
                ftan = Vector((-math.sin(fang), math.cos(fang), 0.0))
                pitch = math.radians(rng.uniform(16.0, 68.0))
                fwd = (frad * math.cos(pitch) + Vector((0.0, 0.0, math.sin(pitch)))).normalized()
                upv = ftan.cross(fwd).normalized()
                flen = rng.uniform(0.46, 0.78)
                b.add_foliage_plume(
                    origin=node_p + frad * rng.uniform(0.02, 0.14),
                    forward=fwd,
                    right=ftan,
                    up=upv,
                    length=flen,
                    max_width=flen * rng.uniform(0.56, 0.78),
                    arch=rng.uniform(0.02, 0.14),
                    v_camber=-0.16,
                    twist=rng.uniform(-0.38, 0.38),
                    mat_idx=M_LEAF,
                    segs_len=3,
                    ao_base=0.26,
                    ao_tip=0.96,
                    height_frac=clamp(node_p.z / 1.1, 0.15, 1.0),
                    sun_tip=0.80,
                    sway_base=0.14,
                    sway_tip=0.58,
                )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 10. HERO SHOWSTOPPER: SM_LuxuryYacht (~44 m Sleek Mediterranean Superyacht)
# ---------------------------------------------------------------------------

def build_luxury_yacht(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Sculpt a hyper-detailed 44 m Benetti/Riva-inspired Mediterranean superyacht.

    Local Blender axes: +X = Bow, -X = Stern, +/-Y = Starboard/Port, Z = 0 at Waterline.
    Includes glossy gelcoat hull, teak decks, swim platform with RIB tender, sculpted
    ivory cushioned aft/upper/flybridge/foredeck seating, sunpads, outdoor dining tables,
    stainless double-wire bow pulpit rails, radar arch, and cyan underwater hull LEDs.
    """
    slots = [
        mats["yacht_hull_white"],  # 0
        mats["yacht_hull_dark"],   # 1
        mats["yacht_teak"],        # 2
        mats["yacht_glass"],       # 3
        mats["yacht_chrome"],      # 4
        mats["yacht_cushion"],     # 5
    ]
    M_WHITE, M_DARK, M_TEAK, M_GLASS, M_CHROME, M_CUSHION = 0, 1, 2, 3, 4, 5
    b = ChartMeshBuilder("SM_LuxuryYacht", slots)

    n_len = 36

    def hull_half_beam(u: float) -> float:
        if u < 0.08:
            return 3.78 + 0.56 * smoothstep(0.0, 0.08, u)
        if u < 0.55:
            return 4.34 + 0.10 * math.sin((u - 0.08) / 0.47 * math.pi)
        t_bow = (u - 0.55) / 0.45
        return 4.34 * max(0.0, (1.0 - t_bow ** 1.55)) ** 0.72

    def hull_sheer_z(u: float) -> float:
        # Sweeping Mediterranean S-sheer from low stern beach club (1.58m) up to bold flared bow (4.0m)
        return 1.58 + 1.04 * smoothstep(0.06, 0.36, u) + 1.42 * smoothstep(0.44, 1.0, u)

    # Smooth 36-station lofted hull with underwater dark boot-stripe & flared glossy white topsides!
    prof_rows = 10
    for side_sign in (1.0, -1.0):
        grid_pts: list[list[Vector]] = []
        grid_uv0: list[list[tuple[float, float]]] = []
        grid_cols: list[list[tuple[float, float, float, float]]] = []

        for r in range(prof_rows):
            v = r / (prof_rows - 1)
            row_pts: list[Vector] = []
            row_uv0: list[tuple[float, float]] = []
            row_cols: list[tuple[float, float, float, float]] = []
            for c in range(n_len):
                u = c / (n_len - 1)
                x = -21.5 + u * 44.0 + smoothstep(0.70, 1.0, u) * (v ** 1.35) * 2.35
                hb = hull_half_beam(u)
                sz = hull_sheer_z(u)
                if v < 0.20:
                    t = v / 0.20
                    y = side_sign * hb * (0.04 + 0.80 * t)
                    z = -1.65 + 1.52 * t
                elif v < 0.32:
                    t = (v - 0.20) / 0.12
                    y = side_sign * hb * (0.84 + 0.10 * t)
                    z = -0.13 + 0.36 * t
                else:
                    t = (v - 0.32) / 0.68
                    flare = 1.0 + 0.15 * smoothstep(0.58, 1.0, u) * (t ** 1.2)
                    y = side_sign * hb * (0.94 + 0.06 * t) * flare
                    z = 0.23 + (sz - 0.23) * t
                if c == n_len - 1:
                    y = 0.0
                row_pts.append(Vector((x, y, z)))
                row_uv0.append((u * 14.0, v * 2.5))
                row_cols.append((0.88 + 0.12 * v, v, 0.0, 0.0))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)
            grid_cols.append(row_cols)

        # Outward normals: (+X) x (+Z) = -Y, so flip=(side_sign > 0) guarantees outward faces on BOTH sides!
        b.add_grid(grid_pts[:4], grid_uv0[:4], M_DARK, flip=(side_sign > 0), grid_cols=grid_cols[:4])
        b.add_grid(grid_pts[3:], grid_uv0[3:], M_WHITE, flip=(side_sign > 0), grid_cols=grid_cols[3:])

        # Sculpted teak cap-rail crowning the sheer line!
        rail_pts = [grid_pts[-1][c] + Vector((0.0, -side_sign * 0.12, 0.05)) for c in range(n_len)]
        b.add_tube(rail_pts, [0.10] * n_len, sides=6, mat_idx=M_TEAK, cap_top=True, cap_bottom=True)

    # Stern transom closure + teak swim platform + twin curved beach-club stairways
    hb_stern = hull_half_beam(0.0)
    transom_pts = [
        [Vector((-21.5, -hb_stern * 0.84, -0.25)), Vector((-21.5, 0.0, -0.25)), Vector((-21.5, hb_stern * 0.84, -0.25))],
        [Vector((-21.5, -hb_stern * 0.96, 0.76)), Vector((-21.5, 0.0, 0.76)), Vector((-21.5, hb_stern * 0.96, 0.76))],
        [Vector((-20.3, -hb_stern * 0.98, 1.58)), Vector((-20.3, 0.0, 1.58)), Vector((-20.3, hb_stern * 0.98, 1.58))],
    ]
    transom_uv = [[(0.0, 0.0), (1.0, 0.0), (2.0, 0.0)], [(0.0, 0.5), (1.0, 0.5), (2.0, 0.5)], [(0.0, 1.0), (1.0, 1.0), (2.0, 1.0)]]
    b.add_grid(transom_pts, transom_uv, M_WHITE, flip=True)

    b.add_box(Vector((-21.9, 0.0, 0.40)), Vector((2.8, 7.2, 0.30)), M_TEAK)
    # Subtle warm glowing transom step-light strip at night
    b.add_box(Vector((-20.38, 0.0, 1.48)), Vector((0.12, 4.4, 0.10)), M_GLASS, col=(1.0, 0.95, 0.90, 0.0))
    for s_sign in (-1.0, 1.0):
        for step in range(5):
            sx = -20.5 + step * 0.38
            sz = 0.64 + step * 0.22
            b.add_box(Vector((sx, s_sign * 2.55, sz)), Vector((0.44, 1.45, 0.18)), M_TEAK)

    # Full-length sculpted teak main deck
    deck_pts: list[list[Vector]] = []
    deck_uv0: list[list[tuple[float, float]]] = []
    for c in range(n_len):
        u = c / (n_len - 1)
        x = -20.2 + u * 42.5 + smoothstep(0.70, 1.0, u) * 1.6
        hb = hull_half_beam(u) * 0.93
        z = hull_sheer_z(u) - 0.38
        deck_pts.append([Vector((x, -hb, z)), Vector((x, 0.0, z + 0.09)), Vector((x, hb, z))])
        deck_uv0.append([(u * 14.0, 0.0), (u * 14.0, 1.5), (u * 14.0, 3.0)])
    b.add_grid(deck_pts, deck_uv0, M_TEAK, flip=True)

    # Lower-deck guest-cabin panoramic hull windows conformed flush to the flared hull curvature!
    def hull_surface_pt(u: float, z_target: float, side_sign: float, out_offset: float) -> Vector:
        sz = hull_sheer_z(u)
        t = clamp((z_target - 0.23) / max(0.5, sz - 0.23), 0.0, 1.0)
        v = 0.32 + 0.68 * t
        x = -21.5 + u * 44.0 + smoothstep(0.70, 1.0, u) * (v ** 1.35) * 2.35
        hb = hull_half_beam(u)
        flare = 1.0 + 0.15 * smoothstep(0.58, 1.0, u) * (t ** 1.2)
        y = side_sign * (hb * (0.94 + 0.06 * t) * flare + out_offset)
        return Vector((x, y, z_target))

    for s_sign in (1.0, -1.0):
        for seg_idx, (x0, x1) in enumerate([(-12.2, -6.2), (-4.4, 2.2), (3.8, 9.4), (10.8, 13.6)]):
            u0 = clamp((x0 + 21.5) / 44.0, 0.05, 0.92)
            u1 = clamp((x1 + 21.5) / 44.0, 0.05, 0.92)
            w_pts: list[list[Vector]] = []
            w_uv0: list[list[tuple[float, float]]] = []
            w_col: list[list[tuple[float, float, float, float]]] = []
            for r, dz in enumerate((-0.34, 0.34)):
                row_p, row_u, row_c = [], [], []
                for k in range(6):
                    frac = k / 5.0
                    u = u0 + (u1 - u0) * frac
                    z_v = 1.62 + 0.42 * u + dz
                    row_p.append(hull_surface_pt(u, z_v, s_sign, 0.035))
                    row_u.append((frac * 2.8, float(r)))
                    row_c.append((0.90 - 0.06 * seg_idx, 0.88, 0.15, 0.0))
                w_pts.append(row_p)
                w_uv0.append(row_u)
                w_col.append(row_c)
            b.add_grid(w_pts, w_uv0, M_GLASS, flip=(s_sign > 0), grid_cols=w_col)

    # Tiered Aerodynamic Superstructure Builder (smooth 18-station curved wraparound tiers!)
    def add_superstructure_tier(
        x_aft: float,
        x_fore: float,
        z_bot: float,
        height: float,
        half_w_aft: float,
        half_w_fore: float,
        rake_fore: float,
        win_inset: float,
        tier_id: float,
        overhang_aft: float = 3.4,
    ) -> None:
        n_s = 18
        z_top = z_bot + height
        for s_sign in (1.0, -1.0):
            # Sculpted sleek white fiberglass lower waist coaming (0.58m tall) + recessed dark ribbon glazing!
            waist_pts: list[list[Vector]] = []
            waist_uv: list[list[tuple[float, float]]] = []
            for r, z_v in enumerate((z_bot, z_bot + 0.62)):
                row_p, row_u = [], []
                for c in range(n_s):
                    u = c / (n_s - 1)
                    x = x_aft + (x_fore - x_aft) * u
                    w = (half_w_aft + (half_w_fore - half_w_aft) * (u ** 1.35)) + 0.04
                    row_p.append(Vector((x, s_sign * w, z_v)))
                    row_u.append((u * 8.0, float(r)))
                waist_pts.append(row_p)
                waist_uv.append(row_u)
            b.add_grid(waist_pts, waist_uv, M_WHITE, flip=(s_sign > 0))

            g_pts: list[list[Vector]] = []
            g_uv0: list[list[tuple[float, float]]] = []
            g_cols: list[list[tuple[float, float, float, float]]] = []
            for r, z_v in enumerate((z_bot + 0.58, z_top - 0.34)):
                row_p: list[Vector] = []
                row_u: list[tuple[float, float]] = []
                row_c: list[tuple[float, float, float, float]] = []
                t_z = float(r)
                for c in range(n_s):
                    u = c / (n_s - 1)
                    x = x_aft + (x_fore - x_aft) * u - rake_fore * t_z * smoothstep(0.62, 1.0, u)
                    w = (half_w_aft + (half_w_fore - half_w_aft) * (u ** 1.35)) - win_inset
                    w *= (1.0 - 0.08 * t_z)
                    row_p.append(Vector((x, s_sign * w, z_v)))
                    row_u.append((u * 9.0, t_z))
                    row_c.append((0.88 + 0.12 * (1.0 - t_z), 0.94, tier_id, 0.0))
                g_pts.append(row_p)
                g_uv0.append(row_u)
                g_cols.append(row_c)
            b.add_grid(g_pts, g_uv0, M_GLASS, flip=(s_sign > 0), grid_cols=g_cols)

            # Sleek vertical dark structural window mullions dividing panoramic glazing
            for m in range(1, 5):
                u_m = m / 5.0
                mx = x_aft + (x_fore - x_aft) * u_m
                mw = (half_w_aft + (half_w_fore - half_w_aft) * (u_m ** 1.35)) - win_inset + 0.04
                b.add_tube(
                    [Vector((mx, s_sign * mw, z_bot + 0.16)), Vector((mx - 0.22, s_sign * mw * 0.92, z_top - 0.20))],
                    [0.09, 0.08], sides=5, mat_idx=M_DARK,
                )

        # Curved forward panoramic bridge/saloon windscreen
        wf_bot = half_w_fore - win_inset
        wf_top = (half_w_fore - win_inset) * 0.90
        ws_pts: list[list[Vector]] = []
        ws_uv: list[list[tuple[float, float]]] = []
        ws_col: list[list[tuple[float, float, float, float]]] = []
        for r, (zt, w_scale, xr) in enumerate(((z_bot + 0.20, 1.0, 0.0), (z_top - 0.22, 0.90, rake_fore))):
            row_p, row_u, row_c = [], [], []
            for k in range(7):
                t = k / 6.0
                ang = (t - 0.5) * math.pi
                wy = math.sin(ang) * wf_bot * w_scale
                wx = x_fore - xr - 0.55 + math.cos(ang) * 1.15
                row_p.append(Vector((wx, wy, zt)))
                row_u.append((t * 3.5, float(r)))
                row_c.append((0.92 - 0.08 * r, 0.90, tier_id, 0.0))
            ws_pts.append(row_p)
            ws_uv.append(row_u)
            ws_col.append(row_c)
        b.add_grid(ws_pts, ws_uv, M_GLASS, flip=False, grid_cols=ws_col)

        # Aft sliding glass saloon doors
        wa = half_w_aft - win_inset - 0.20
        aft_pts = [
            [Vector((x_aft, -wa, z_bot + 0.16)), Vector((x_aft, wa, z_bot + 0.16))],
            [Vector((x_aft, -wa * 0.94, z_top - 0.22)), Vector((x_aft, wa * 0.94, z_top - 0.22))],
        ]
        aft_col = [[(0.98, 0.96, tier_id, 0.0)] * 2, [(0.90, 0.92, tier_id, 0.0)] * 2]
        b.add_grid(aft_pts, [[(0.0, 0.0), (2.5, 0.0)], [(0.0, 1.0), (2.5, 1.0)]], M_GLASS, flip=True, grid_cols=aft_col)

        # Sweeping sculpted white roof canopy + smooth edge fascia + curved aft buttress fins!
        roof_pts_top: list[list[Vector]] = []
        roof_pts_bot: list[list[Vector]] = []
        roof_uv: list[list[tuple[float, float]]] = []
        for c in range(n_s):
            u = c / (n_s - 1)
            x = (x_aft - overhang_aft) + ((x_fore - rake_fore + 0.65) - (x_aft - overhang_aft)) * u
            w = (half_w_aft + 0.20) + ((half_w_fore * 0.94) - (half_w_aft + 0.20)) * (u ** 1.45)
            arch_z = 0.18 * math.sin(u * math.pi)
            roof_pts_top.append([
                Vector((x, -w, z_top + arch_z)),
                Vector((x, -w * 0.5, z_top + arch_z + 0.10)),
                Vector((x, 0.0, z_top + arch_z + 0.15)),
                Vector((x, w * 0.5, z_top + arch_z + 0.10)),
                Vector((x, w, z_top + arch_z)),
            ])
            roof_pts_bot.append([
                Vector((x, -w * 0.98, z_top - 0.26 + arch_z)),
                Vector((x, -w * 0.5, z_top - 0.26 + arch_z + 0.05)),
                Vector((x, 0.0, z_top - 0.26 + arch_z + 0.08)),
                Vector((x, w * 0.5, z_top - 0.26 + arch_z + 0.05)),
                Vector((x, w * 0.98, z_top - 0.26 + arch_z)),
            ])
            roof_uv.append([(u * 8.0, 0.0), (u * 8.0, 0.75), (u * 8.0, 1.5), (u * 8.0, 2.25), (u * 8.0, 3.0)])
        b.add_grid(roof_pts_top, roof_uv, M_WHITE, flip=True)
        b.add_grid(roof_pts_bot, roof_uv, M_WHITE, flip=False)
        for s_idx, s_sign in ((0, -1.0), (4, 1.0)):
            fascia_pts = [
                [roof_pts_bot[c][s_idx] for c in range(n_s)],
                [roof_pts_top[c][s_idx] for c in range(n_s)],
            ]
            fascia_uv = [[(c * 0.6, 0.0) for c in range(n_s)], [(c * 0.6, 0.3) for c in range(n_s)]]
            b.add_grid(fascia_pts, fascia_uv, M_WHITE, flip=(s_sign > 0))

        # Sculpted flowing white side-wing buttresses framing open aft lounge!
        for s_sign in (-1.0, 1.0):
            fin_path = [
                Vector((x_aft - overhang_aft * 0.82, s_sign * (half_w_aft + 0.08), z_bot)),
                Vector((x_aft - overhang_aft * 0.56, s_sign * (half_w_aft + 0.12), z_bot + height * 0.50)),
                Vector((x_aft - overhang_aft * 0.16, s_sign * (half_w_aft + 0.05), z_top - 0.10)),
            ]
            b.add_tube(fin_path, [0.38, 0.34, 0.26], sides=7, mat_idx=M_WHITE, cap_top=True, cap_bottom=True)

            # Warm glowing recessed under-overhang deck cove light strip!
            b.add_box(
                Vector((0.5 * (x_aft - overhang_aft + x_fore - 1.4), s_sign * (half_w_aft * 0.88), z_top - 0.26)),
                Vector(((x_fore - 1.4) - (x_aft - overhang_aft), 0.14, 0.11)),
                M_GLASS,
                col=(1.0, 1.0, 0.95, 0.0),
            )

    # Main Deck Saloon (Tier 1) — sleek low-slung Riva/Benetti superyacht proportions!
    add_superstructure_tier(
        x_aft=-14.2, x_fore=9.2, z_bot=2.40, height=2.28,
        half_w_aft=3.86, half_w_fore=3.34, rake_fore=2.15,
        win_inset=0.14, tier_id=0.50, overhang_aft=3.6,
    )
    # Upper Bridge & Sky Lounge Deck (Tier 2)
    add_superstructure_tier(
        x_aft=-10.2, x_fore=5.8, z_bot=4.74, height=2.14,
        half_w_aft=3.26, half_w_fore=2.68, rake_fore=2.35,
        win_inset=0.14, tier_id=0.82, overhang_aft=3.2,
    )

    # Aft cockpit teak dining lounge, sculpted U-shaped ivory sofa, cushions & dining chairs!
    # Main-deck aft sofa base + thick ivory seat & curved backrest cushions
    b.add_box(Vector((-17.2, 0.0, 2.26)), Vector((1.15, 4.4, 0.42)), M_WHITE)
    b.add_box(Vector((-17.15, 0.0, 2.58)), Vector((1.05, 4.3, 0.24)), M_CUSHION)
    b.add_box(Vector((-17.62, 0.0, 2.92)), Vector((0.30, 4.3, 0.48)), M_CUSHION, pitch=-0.16)
    for s_sign in (-1.0, 1.0):
        # Side sofa return arms + cushions
        b.add_box(Vector((-15.75, s_sign * 2.15, 2.26)), Vector((2.10, 0.82, 0.42)), M_WHITE)
        b.add_box(Vector((-15.75, s_sign * 2.12, 2.58)), Vector((2.02, 0.76, 0.24)), M_CUSHION)
        b.add_box(Vector((-15.75, s_sign * 2.44, 2.90)), Vector((2.00, 0.24, 0.44)), M_CUSHION)
        # Throw pillows on aft sofa corners
        b.add_box(Vector((-17.25, s_sign * 1.75, 2.86)), Vector((0.36, 0.48, 0.34)), M_CUSHION, yaw=s_sign * 0.42)
    # Glossy teak outdoor aft dining table on twin stainless pedestals + 3 facing teak/ivory chairs
    b.add_box(Vector((-15.55, 0.0, 2.82)), Vector((1.28, 2.72, 0.10)), M_TEAK)
    for sy in (-0.75, 0.75):
        b.add_tube([Vector((-15.55, sy, 2.04)), Vector((-15.55, sy, 2.78))], [0.09, 0.08], sides=8, mat_idx=M_CHROME)
    for sy in (-0.95, 0.0, 0.95):
        b.add_box(Vector((-14.48, sy, 2.48)), Vector((0.52, 0.56, 0.14)), M_CUSHION)
        b.add_box(Vector((-14.24, sy, 2.82)), Vector((0.12, 0.54, 0.54)), M_TEAK, pitch=0.14)
        b.add_box(Vector((-14.48, sy, 2.24)), Vector((0.48, 0.52, 0.36)), M_TEAK)

    # Upper Deck Aft Teak Floor + curved ivory lounge sofa + coffee table + twin reclining sun loungers!
    b.add_box(Vector((-11.8, 0.0, 4.70)), Vector((6.8, 6.4, 0.16)), M_TEAK)
    b.add_box(Vector((-13.4, 0.0, 4.98)), Vector((1.25, 4.5, 0.40)), M_WHITE)
    b.add_box(Vector((-13.35, 0.0, 5.28)), Vector((1.15, 4.4, 0.22)), M_CUSHION)
    b.add_box(Vector((-13.84, 0.0, 5.60)), Vector((0.28, 4.4, 0.44)), M_CUSHION, pitch=-0.16)
    b.add_box(Vector((-11.75, 0.0, 5.14)), Vector((1.10, 2.20, 0.10)), M_TEAK)
    for s_sign in (-1.0, 1.0):
        # Twin upper-deck reclining teak-and-ivory sun loungers
        b.add_box(Vector((-11.2, s_sign * 2.28, 4.94)), Vector((2.10, 0.86, 0.16)), M_TEAK)
        b.add_box(Vector((-11.0, s_sign * 2.28, 5.10)), Vector((1.55, 0.78, 0.16)), M_CUSHION)
        b.add_box(Vector((-12.02, s_sign * 2.28, 5.34)), Vector((0.68, 0.76, 0.16)), M_CUSHION, pitch=-0.46)

    # Tier 3 Flybridge / Sun Deck Teak Floor + aft sunpads + C-shaped dining banquette + helm station!
    b.add_box(Vector((-4.4, 0.0, 6.94)), Vector((14.8, 5.4, 0.16)), M_TEAK)
    # Sleek forward flybridge windscreen coaming & tinted glass wind deflector
    b.add_box(Vector((2.4, 0.0, 7.34)), Vector((2.5, 4.6, 0.66)), M_WHITE)
    b.add_box(Vector((2.75, 0.0, 7.90)), Vector((0.65, 4.2, 0.52)), M_GLASS, pitch=-0.52, col=(0.82, 0.45, 0.85, 0.0))
    # Flybridge twin helm captain chairs
    for sy in (-0.85, 0.85):
        b.add_box(Vector((0.85, sy, 7.42)), Vector((0.65, 0.62, 0.22)), M_CUSHION)
        b.add_box(Vector((0.56, sy, 7.86)), Vector((0.20, 0.58, 0.68)), M_CUSHION, pitch=-0.14)
        b.add_tube([Vector((0.85, sy, 7.00)), Vector((0.85, sy, 7.38))], [0.09, 0.08], sides=6, mat_idx=M_CHROME)
    # Flybridge midship dining banquette + teak outdoor table + port wet-bar counter
    b.add_box(Vector((-2.6, 1.55, 7.22)), Vector((3.8, 0.92, 0.42)), M_WHITE)
    b.add_box(Vector((-2.6, 1.52, 7.52)), Vector((3.7, 0.84, 0.22)), M_CUSHION)
    b.add_box(Vector((-2.6, 1.88, 7.82)), Vector((3.7, 0.22, 0.42)), M_CUSHION)
    b.add_box(Vector((-2.6, 0.42, 7.68)), Vector((2.8, 0.96, 0.10)), M_TEAK)
    b.add_box(Vector((-2.4, -1.78, 7.46)), Vector((3.4, 0.72, 0.90)), M_WHITE)
    b.add_box(Vector((-2.4, -1.78, 7.95)), Vector((3.48, 0.78, 0.09)), M_TEAK)
    # Sculpted flybridge aft teak plinth & triple ivory sunpad beds with pitched headrests!
    b.add_box(Vector((-8.8, 0.0, 7.16)), Vector((3.8, 4.3, 0.30)), M_TEAK)
    for sy in (-1.35, 0.0, 1.35):
        b.add_box(Vector((-8.65, sy, 7.40)), Vector((2.65, 1.18, 0.22)), M_CUSHION)
        b.add_box(Vector((-10.22, sy, 7.64)), Vector((0.86, 1.16, 0.20)), M_CUSHION, pitch=-0.38)

    # Sculpted Foredeck Lounge: twin ivory bow sunpads + sunken bow sofa & teak cocktail table!
    b.add_box(Vector((12.6, 0.0, 3.24)), Vector((4.8, 3.8, 0.34)), M_WHITE)
    for sy in (-0.98, 0.98):
        b.add_box(Vector((12.85, sy, 3.52)), Vector((3.2, 1.68, 0.24)), M_CUSHION)
        b.add_box(Vector((11.05, sy, 3.76)), Vector((0.84, 1.64, 0.22)), M_CUSHION, pitch=-0.40)
    b.add_box(Vector((15.8, 0.0, 3.48)), Vector((1.55, 2.8, 0.38)), M_CUSHION)
    b.add_box(Vector((14.75, 0.0, 3.58)), Vector((0.92, 1.35, 0.10)), M_TEAK)
    # Twin stainless bow anchor windlasses & curved anchor hawseplates
    for sy in (-0.78, 0.78):
        b.add_tube([Vector((18.2, sy, 3.40)), Vector((18.2, sy, 3.82))], [0.22, 0.18], sides=8, mat_idx=M_CHROME, cap_top=True)
        b.add_box(Vector((19.8, sy * 1.15, 2.35)), Vector((0.95, 0.12, 0.56)), M_CHROME, yaw=-sy * 0.32)

    # Swim platform sleek inflatable RIB tender on chocks + stainless boarding ladder rails!
    t_cx, t_cy, t_cz = -22.05, 0.0, 0.86
    # Tender fiberglass floor & twin dark hypalon inflatable pontoons curving to bow
    b.add_box(Vector((t_cx, t_cy, t_cz - 0.14)), Vector((1.35, 3.60, 0.24)), M_WHITE)
    for sx_t in (-0.64, 0.64):
        pontoon = [
            Vector((t_cx + sx_t, -1.78, t_cz + 0.04)),
            Vector((t_cx + sx_t, -0.45, t_cz + 0.06)),
            Vector((t_cx + sx_t * 0.92, 0.95, t_cz + 0.10)),
            Vector((t_cx, 1.98, t_cz + 0.22)),
        ]
        b.add_tube(pontoon, [0.26, 0.28, 0.26, 0.20], sides=8, mat_idx=M_DARK, cap_top=True, cap_bottom=True)
    b.add_box(Vector((t_cx + 0.04, 0.32, t_cz + 0.28)), Vector((0.56, 0.62, 0.54)), M_WHITE)
    b.add_box(Vector((t_cx - 0.08, -0.58, t_cz + 0.14)), Vector((0.68, 0.95, 0.22)), M_CUSHION)
    b.add_box(Vector((t_cx, -1.96, t_cz + 0.22)), Vector((0.36, 0.48, 0.64)), M_DARK)
    # Stainless swim platform safety grab-rails
    for s_sign in (-1.0, 1.0):
        b.add_tube(
            [Vector((-22.8, s_sign * 3.18, 0.52)), Vector((-22.8, s_sign * 3.18, 1.24)), Vector((-21.2, s_sign * 3.18, 1.24)), Vector((-21.2, s_sign * 3.18, 0.52))],
            [0.036, 0.036, 0.036, 0.036], sides=6, mat_idx=M_CHROME,
        )

    # Swept sculpted white Targa Radar Arch + sleek flybridge hardtop wing + Twin VSAT Domes & Mast
    arch_pts: list[Vector] = []
    arch_r: list[float] = []
    for i in range(17):
        t = i / 16.0
        ang = t * math.pi
        y = -2.42 * math.cos(ang)
        z = 6.96 + 2.55 * math.sin(ang)
        x = -2.8 + 1.40 * math.sin(ang)
        arch_pts.append(Vector((x, y, z)))
        arch_r.append(0.32 - 0.09 * math.sin(ang))
    b.add_tube(arch_pts, arch_r, sides=10, mat_idx=M_WHITE, cap_top=True, cap_bottom=True)

    # Sculpted aerodynamic flybridge hardtop shading the dining lounge & helm
    b.add_box(Vector((-1.9, 0.0, 9.52)), Vector((5.4, 4.4, 0.20)), M_WHITE)
    b.add_box(Vector((-1.9, 0.0, 9.39)), Vector((4.8, 3.8, 0.06)), M_GLASS, col=(1.0, 0.98, 0.90, 0.0))
    for s_sign in (-1.0, 1.0):
        dome_p = [
            Vector((-1.4, s_sign * 1.12, 9.64)),
            Vector((-1.4, s_sign * 1.12, 9.92)),
            Vector((-1.4, s_sign * 1.12, 10.32)),
            Vector((-1.4, s_sign * 1.12, 10.60)),
        ]
        b.add_tube(dome_p, [0.20, 0.44, 0.40, 0.14], sides=12, mat_idx=M_WHITE, cap_top=True)

    mast_pts = [
        Vector((-1.3, 0.0, 9.62)),
        Vector((-1.85, 0.0, 11.15)),
        Vector((-2.35, 0.0, 12.65)),
    ]
    b.add_tube(mast_pts, [0.21, 0.12, 0.055], sides=10, mat_idx=M_WHITE, cap_top=True)
    b.add_box(Vector((-1.70, 0.0, 11.02)), Vector((0.26, 1.95, 0.15)), M_WHITE)
    b.add_box(Vector((-2.35, 0.0, 12.78)), Vector((0.24, 0.24, 0.24)), M_GLASS, col=(1.0, 1.0, 1.0, 0.0))

    # Stainless steel bow pulpit (top + mid safety rail), upper-deck & sundeck railings + stanchions!
    for s_sign in (-1.0, 1.0):
        rail_pts: list[Vector] = []
        mid_rail_pts: list[Vector] = []
        for k in range(13):
            u = 0.54 + 0.46 * (k / 12.0)
            x = -21.5 + u * 44.0 + smoothstep(0.70, 1.0, u) * 2.25
            y = s_sign * hull_half_beam(u) * 0.96
            if k == 12:
                y = 0.0
            z = hull_sheer_z(u) + 0.90
            rail_pts.append(Vector((x, y, z)))
            mid_rail_pts.append(Vector((x, y, z - 0.44)))
        b.add_tube(rail_pts, [0.044] * len(rail_pts), sides=6, mat_idx=M_CHROME, cap_top=True, cap_bottom=True)
        b.add_tube(mid_rail_pts, [0.024] * len(mid_rail_pts), sides=5, mat_idx=M_CHROME, cap_top=True, cap_bottom=True)
        for rp in rail_pts[1:-1:2]:
            b.add_tube([rp - Vector((0.0, 0.0, 0.90)), rp], [0.032, 0.032], sides=5, mat_idx=M_CHROME)

        sd_rail = [Vector((-11.4, s_sign * 2.64, 7.82)), Vector((2.4, s_sign * 2.46, 7.82))]
        b.add_tube(sd_rail, [0.040, 0.040], sides=6, mat_idx=M_CHROME, cap_top=True, cap_bottom=True)
        for k in range(6):
            rx = -11.2 + k * 2.64
            ry = s_sign * (2.64 - 0.03 * k)
            b.add_tube([Vector((rx, ry, 6.96)), Vector((rx, ry, 7.82))], [0.030, 0.030], sides=5, mat_idx=M_CHROME)

    # Cyan-aquamarine underwater transom & aft-side hull LED strips (submerged cleanly at Z=-0.34;
    # COLOR.r = 0.12 -> cyan-aquamarine underwater LED glow in yacht_glass.gdshader, while all warm cabins have COLOR.r >= 0.72!)
    b.add_box(Vector((-21.48, 0.0, -0.34)), Vector((0.12, 5.4, 0.16)), M_GLASS, col=(0.12, 0.99, 0.10, 1.0))
    for s_sign in (-1.0, 1.0):
        for lx in (-17.5, -13.0, -8.5, -4.0, 0.8):
            u_l = clamp((lx + 21.5) / 44.0, 0.06, 0.85)
            hb_l = hull_half_beam(u_l) * 0.86
            b.add_box(Vector((lx, s_sign * hb_l, -0.32)), Vector((1.55, 0.10, 0.16)), M_GLASS, col=(0.12, 0.99, 0.10, 1.0))

    b.add_box(Vector((-20.42, 0.0, 1.08)), Vector((0.12, 3.2, 0.58)), M_DARK)

    return b.build_object(location=location, recalc_normals=False)


# ---------------------------------------------------------------------------
# 11. CLASSIC MEDITERRANEAN SLOOP: SM_Sailboat (~18.5 m hull, 22.5 m mast)
# ---------------------------------------------------------------------------

def build_sailboat(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Sculpt a sleek 18.5 m Mediterranean cruising sloop with tall mast & furled sails."""
    slots = [
        mats["yacht_hull_white"],  # 0
        mats["yacht_hull_dark"],   # 1
        mats["yacht_teak"],        # 2
        mats["yacht_glass"],       # 3
        mats["yacht_chrome"],      # 4
        mats["sail_canvas"],       # 5
    ]
    M_WHITE, M_DARK, M_TEAK, M_GLASS, M_CHROME, M_SAIL = 0, 1, 2, 3, 4, 5
    b = ChartMeshBuilder("SM_Sailboat", slots)

    n_len = 26

    def sloop_hb(u: float) -> float:
        if u < 0.45:
            return 1.68 + 0.68 * smoothstep(0.0, 0.45, u)
        tb = (u - 0.45) / 0.55
        return 2.36 * max(0.0, 1.0 - tb ** 1.48) ** 0.75

    def sloop_sheer(u: float) -> float:
        return 1.30 - 0.14 * math.sin(u * math.pi) + 0.64 * (u ** 1.8)

    prof_rows = 8
    for side_sign in (1.0, -1.0):
        grid_pts: list[list[Vector]] = []
        grid_uv0: list[list[tuple[float, float]]] = []
        for r in range(prof_rows):
            v = r / (prof_rows - 1)
            row_p: list[Vector] = []
            row_u: list[tuple[float, float]] = []
            for c in range(n_len):
                u = c / (n_len - 1)
                x = -9.0 + u * 18.5 + smoothstep(0.74, 1.0, u) * v * 0.98
                hb = sloop_hb(u)
                sz = sloop_sheer(u)
                if v < 0.28:
                    t = v / 0.28
                    y = side_sign * hb * (0.05 + 0.75 * t)
                    z = -1.18 + 1.10 * t
                else:
                    t = (v - 0.28) / 0.72
                    y = side_sign * hb * (0.80 + 0.20 * math.sin(t * math.pi * 0.5))
                    z = -0.08 + (sz + 0.08) * t
                if c == n_len - 1:
                    y = 0.0
                row_p.append(Vector((x, y, z)))
                row_u.append((u * 6.0, v * 1.5))
            grid_pts.append(row_p)
            grid_uv0.append(row_u)
        b.add_grid(grid_pts[:3], grid_uv0[:3], M_DARK, flip=(side_sign > 0))
        b.add_grid(grid_pts[2:], grid_uv0[2:], M_WHITE, flip=(side_sign > 0))

    hb0 = sloop_hb(0.0)
    b.add_box(Vector((-9.0, 0.0, 0.62)), Vector((0.26, hb0 * 1.9, 1.28)), M_WHITE)

    deck_pts: list[list[Vector]] = []
    deck_uv0: list[list[tuple[float, float]]] = []
    for c in range(n_len):
        u = c / (n_len - 1)
        x = -8.8 + u * 18.2 + smoothstep(0.74, 1.0, u) * 0.72
        hb = sloop_hb(u) * 0.94
        z = sloop_sheer(u) - 0.08
        deck_pts.append([Vector((x, -hb, z)), Vector((x, 0.0, z + 0.15)), Vector((x, hb, z))])
        deck_uv0.append([(u * 6.0, 0.0), (u * 6.0, 1.0), (u * 6.0, 2.0)])
    b.add_grid(deck_pts, deck_uv0, M_TEAK, flip=True)

    # Low sleek coachroof + warm glowing cabin windows at night!
    b.add_box(Vector((0.2, 0.0, 1.64)), Vector((7.8, 2.88, 0.70)), M_WHITE)
    for s_sign in (-1.0, 1.0):
        b.add_box(
            Vector((0.2, s_sign * 1.46, 1.70)),
            Vector((6.0, 0.12, 0.36)),
            M_GLASS,
            col=(0.96, 0.98, 0.55, 0.0),
        )
        b.add_box(Vector((-5.8, s_sign * 1.55, 1.50)), Vector((4.8, 0.34, 0.46)), M_WHITE)
        # Twin aft helm wheels!
        wheel_pts = [
            Vector((-7.1, s_sign * 0.95 + 0.42 * math.cos(k / 10.0 * math.tau), 1.85 + 0.42 * math.sin(k / 10.0 * math.tau)))
            for k in range(11)
        ]
        b.add_tube(wheel_pts, [0.028] * 11, sides=5, mat_idx=M_CHROME)

    # Tall tapered aluminum mast (22.4 m above waterline!) + twin spreaders + boom + furled sails!
    mast_x = 1.6
    mast_pts = [
        Vector((mast_x, 0.0, 1.85)),
        Vector((mast_x - 0.08, 0.0, 9.0)),
        Vector((mast_x - 0.18, 0.0, 16.0)),
        Vector((mast_x - 0.28, 0.0, 22.4)),
    ]
    b.add_tube(mast_pts, [0.165, 0.138, 0.108, 0.074], sides=10, mat_idx=M_CHROME, cap_top=True)

    for z_sp, span in ((9.2, 2.30), (15.8, 1.58)):
        mx = mast_x - 0.08 * ((z_sp - 1.85) / 8.0)
        b.add_tube(
            [Vector((mx - 0.16, -span, z_sp)), Vector((mx, 0.0, z_sp)), Vector((mx - 0.16, span, z_sp))],
            [0.038, 0.058, 0.038], sides=6, mat_idx=M_CHROME, cap_top=True, cap_bottom=True,
        )

    boom_z = 3.18
    b.add_tube([Vector((mast_x, 0.0, boom_z)), Vector((-6.9, 0.0, boom_z - 0.12))], [0.115, 0.092], sides=8, mat_idx=M_CHROME, cap_top=True)
    furled_pts = [
        Vector((mast_x - 0.2, 0.0, boom_z + 0.28)),
        Vector((-2.6, 0.0, boom_z + 0.25)),
        Vector((-6.6, 0.0, boom_z + 0.11)),
    ]
    b.add_tube(furled_pts, [0.25, 0.27, 0.16], sides=9, mat_idx=M_SAIL, cap_top=True, cap_bottom=True)

    top_mast = mast_pts[-1]
    bow_pt = Vector((9.9, 0.0, 1.85))
    stern_pt = Vector((-8.8, 0.0, 1.44))
    b.add_tube([bow_pt, top_mast - Vector((0.0, 0.0, 0.45))], [0.072, 0.050], sides=8, mat_idx=M_SAIL, cap_top=True)
    b.add_tube([stern_pt, top_mast], [0.030, 0.026], sides=5, mat_idx=M_CHROME)
    for s_sign in (-1.0, 1.0):
        b.add_tube(
            [Vector((mast_x - 0.4, s_sign * 2.15, 1.38)), Vector((mast_x - 0.15, s_sign * 2.30, 9.2)), top_mast],
            [0.030, 0.028, 0.026], sides=5, mat_idx=M_CHROME,
        )
    # Warm glowing masthead anchor light!
    b.add_box(top_mast + Vector((0.0, 0.0, 0.18)), Vector((0.22, 0.22, 0.22)), M_GLASS, col=(1.0, 1.0, 1.0, 0.0))

    return b.build_object(location=location, recalc_normals=False)


# ---------------------------------------------------------------------------
# Scene assembly & save
# ---------------------------------------------------------------------------

def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene["asset_class"] = "architecture"

    mats = make_materials()

    # Mediterranean cypresses, umbrella stone pine, coastal olive & villa indoor olive tree.
    build_italian_cypress(
        "SM_ItalianCypressTall", mats,
        height=14.6, max_radius=1.22, num_tiers=30, seed=1087,
        location=Vector((-28.0, 0.0, 0.0)), lean=(0.14, -0.06),
    )
    build_italian_cypress(
        "SM_ItalianCypressSlim", mats,
        height=10.6, max_radius=0.92, num_tiers=24, seed=2203,
        location=Vector((-22.0, 0.0, 0.0)), lean=(-0.18, 0.10),
    )
    build_stone_pine_umbrella(mats, location=Vector((-10.0, 0.0, 0.0)), seed=3141)
    build_coastal_olive_shrub(mats, location=Vector((0.0, 0.0, 0.0)), seed=4409)
    build_indoor_olive_tree(mats, location=Vector((6.0, 0.0, 0.0)), seed=5507)

    # Stratified Mediterranean karst limestone cliff outcrop, sea-stack, boulder, terrace rock & dry-stone wall.
    build_karst_cliff_outcrop(mats, location=Vector((22.0, 0.0, 0.0)))
    build_limestone_sea_stack(mats, location=Vector((38.0, 0.0, 0.0)))
    build_limestone_boulder(mats, location=Vector((12.0, -8.0, 0.0)))
    build_terrace_wall_rock(mats, location=Vector((18.0, -8.0, 0.0)))
    build_dry_stone_wall(mats, location=Vector((28.0, -14.0, 0.0)), seed=7321)
    build_bougainvillea_cascade(mats, location=Vector((-6.0, -14.0, 0.0)), seed=8419)
    build_maquis_scrub(mats, location=Vector((4.0, -14.0, 0.0)), seed=9103)

    # Hero vessels: 44 m sleek luxury motor yacht & 18.5 m classic Mediterranean sailboat!
    build_luxury_yacht(mats, location=Vector((0.0, -32.0, 0.0)))
    build_sailboat(mats, location=Vector((36.0, -32.0, 0.0)))

    total_tris = 0
    for obj in sorted(scene.objects, key=lambda o: o.name):
        if obj.type != "MESH":
            continue
        obj.data.calc_loop_triangles()
        tris = len(obj.data.loop_triangles)
        total_tris += tris
        print(f"  {obj.name:24s}: {tris:6d} tris  (lightmap_size={obj.get('lightmap_size')})")
    print(f"TOTAL TRIS: {total_tris} (budget <= 75,000) | MATERIALS: {len(mats)} (budget <= 16)")

    BLEND_OUT.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_OUT))
    print(f"Saved {BLEND_OUT}")


if __name__ == "__main__":
    main()
