"""Build art/vinter/alpine_kit.blend in Blender 5.3.0.

Procedural hyper-realistic Nordic alpine exterior kit for the Vinter world:
- SM_SnowSpruceTall, SM_SnowSpruceMid, SM_SnowPineTwisted: multi-tiered drooping
  evergreen boughs with layered needle-cluster fronds, vertex-shaded inner AO &
  frost tips, tapered ridged bark trunks, and thick sculpted curved snow pillows.
- SM_GraniteBoulderA, SM_GraniteBoulderB, SM_AlpineCliffOutcrop: craggy faceted
  displaced alpine granite rocks & stratified cliff faces with crisp snow caps.
- SM_WinterJuniper, SM_FrostBirch: low snow-dusted shoreline shrubs & graceful
  white-barked birch saplings with fine frosted twigs.
- SM_IndoorSpruce: lush sculpted miniature Nordic spruce for cabin stoneware planters.

Run from repo root:
    blender --background --threads 1 --factory-startup --python-exit-code 1 \
        --python art/vinter/build_alpine_kit.py
"""
from __future__ import annotations

import math
import random
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
BLEND_OUT = REPO_ROOT / "art" / "vinter" / "alpine_kit.blend"


# ---------------------------------------------------------------------------
# Deterministic 3D value noise, fBM & ridged multifractal for granite/snow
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
        # Each face: (vert_indices, uv0_list, uv2_metric_list, mat_idx, island_id)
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
            row_v = [sum(v_arc[r][c] for r in range(cols)) / cols for r in range(rows)]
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
        """Build a smooth parallel-transported organic trunk/branch tube."""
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
                    flute += ridge_amp * math.sin(ridge_freq * ang + cum_v * 1.5 + seed_offset) * (1.0 - 0.55 * t_frac)
                r = r_base * flute
                offset = (normal * math.cos(ang) + binormal * math.sin(ang)) * r
                row_pts.append(path[i] + offset)
                row_uv0.append((u * circum, cum_v * uv_scale_v))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)

        idxs: list[list[int]] = []
        for r in range(n_rings):
            t_frac = r / max(1, n_rings - 1)
            col = vcol_fn(t_frac) if vcol_fn else (0.75, t_frac, 0.0, 0.0)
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

        if cap_top and radii[-1] >= 0.018:
            iid = self.new_island()
            center = path[-1] + tangents[-1] * (radii[-1] * 0.35)
            col_top = vcol_fn(1.0) if vcol_fn else (0.75, 1.0, 0.0, 0.0)
            c_idx = self.add_vert(center, col_top)
            r_cap = max(0.018, radii[-1])
            for j in range(sides):
                a0 = 2.0 * math.pi * j / sides
                a1 = 2.0 * math.pi * (j + 1) / sides
                self.add_tri(
                    c_idx, idxs[-1][j], idxs[-1][j + 1],
                    ((0.0, 0.0), (math.cos(a0) * r_cap, math.sin(a0) * r_cap), (math.cos(a1) * r_cap, math.sin(a1) * r_cap)),
                    ((0.0, 0.0), (math.cos(a0) * r_cap, math.sin(a0) * r_cap), (math.cos(a1) * r_cap, math.sin(a1) * r_cap)),
                    mat_idx, iid,
                )
        if cap_bottom and radii[0] >= 0.02:
            iid = self.new_island()
            col_bot = vcol_fn(0.0) if vcol_fn else (0.65, 0.0, 0.0, 0.0)
            c_idx = self.add_vert(path[0], col_bot)
            r_cap = max(0.02, radii[0])
            for j in range(sides):
                a0 = 2.0 * math.pi * j / sides
                a1 = 2.0 * math.pi * (j + 1) / sides
                self.add_tri(
                    c_idx, idxs[0][j + 1], idxs[0][j],
                    ((0.0, 0.0), (math.cos(a1) * r_cap, math.sin(a1) * r_cap), (math.cos(a0) * r_cap, math.sin(a0) * r_cap)),
                    ((0.0, 0.0), (math.cos(a1) * r_cap, math.sin(a1) * r_cap), (math.cos(a0) * r_cap, math.sin(a0) * r_cap)),
                    mat_idx, iid,
                )

    def add_needle_frond(
        self,
        origin: Vector,
        forward: Vector,
        right: Vector,
        up: Vector,
        length: float,
        max_width: float,
        droop: float,
        v_camber: float,
        twist: float,
        mat_idx: int,
        segs_len: int = 4,
        ao_base: float = 0.28,
        ao_tip: float = 0.96,
        height_frac: float = 0.5,
        frost_base: float = 0.15,
        frost_tip: float = 0.80,
        sway_base: float = 0.22,
        sway_tip: float = 0.95,
    ) -> None:
        """Build a sculpted 3D curved conifer needle-cluster frond with V-camber & vertex AO."""
        fwd = forward.normalized()
        rgt = right.normalized()
        upv = up.normalized()
        iid = self.new_island()

        base_col = (ao_base, height_frac, frost_base, sway_base)
        base_idx = self.add_vert(origin, base_col)
        uv0_base = (0.5, 0.0)
        uv2_base = (0.0, 0.0)

        rows_idx: list[tuple[int, int, int]] = []
        rows_uv0: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []
        rows_uv2: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []

        for s in range(1, segs_len):
            v = s / segs_len
            # Tapered bristling conifer shoot profile: slim & feathery, NEVER a wide tropical leaf!
            w_factor = math.sin(math.pi * (v ** 0.68)) * (1.05 - 0.25 * v)
            w_factor = max(0.22, w_factor)
            half_w = max(0.020, 0.5 * max_width * w_factor)

            # Classic gravity-drooped spruce bough curve in world Z (NO upward banana hook!).
            arch_z = length * (0.04 * math.sin(math.pi * v) - droop * (v * v))
            center = origin + fwd * (length * v) + Vector((0.0, 0.0, arch_z))

            tw = twist * (v - 0.3)
            ct, st = math.cos(tw), math.sin(tw)
            r_tw = rgt * ct + upv * st
            u_tw = -rgt * st + upv * ct

            # Soft downward-curved cross-section wrapping gracefully around the bough twig.
            edge_lift = u_tw * (half_w * v_camber)
            mid_lift = u_tw * (half_w * 0.14)

            p_l = center - r_tw * half_w + edge_lift
            p_m = center + mid_lift
            p_r = center + r_tw * half_w + edge_lift

            ao_v = ao_base + (ao_tip - ao_base) * v
            fr_v = frost_base + (frost_tip - frost_base) * (v ** 0.9)
            sw_v = sway_base + (sway_tip - sway_base) * v
            col_edge = (clamp(ao_v * 0.92, 0.08, 1.0), height_frac, clamp(fr_v * 0.85, 0.0, 1.0), clamp(sw_v, 0.0, 1.0))
            col_mid = (clamp(ao_v * 1.06, 0.08, 1.0), height_frac, clamp(fr_v * 1.08, 0.0, 1.0), clamp(sw_v * 0.92, 0.0, 1.0))

            il = self.add_vert(p_l, col_edge)
            im = self.add_vert(p_m, col_mid)
            ir = self.add_vert(p_r, col_edge)
            rows_idx.append((il, im, ir))
            rows_uv0.append(((0.0, v), (0.5, v), (1.0, v)))
            rows_uv2.append(((-half_w, v * length), (0.0, v * length), (half_w, v * length)))

        tip_pos = origin + fwd * length + Vector((0.0, 0.0, -length * droop))
        tip_col = (clamp(ao_tip, 0.1, 1.0), height_frac, clamp(frost_tip, 0.0, 1.0), clamp(sway_tip, 0.0, 1.0))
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

    def add_snow_pillow(
        self,
        origin: Vector,
        forward: Vector,
        right: Vector,
        up: Vector,
        length: float,
        max_width: float,
        thickness: float,
        droop: float,
        mat_idx: int,
        segs_len: int = 5,
        segs_w: int = 5,
        seed: float = 0.0,
        sway_base: float = 0.18,
        sway_tip: float = 0.90,
    ) -> None:
        """Build a delicate sculpted wind-settled snow ledge resting along an upper evergreen bough."""
        fwd = forward.normalized()
        rgt = right.normalized()

        grid_pts: list[list[Vector]] = []
        grid_uv0: list[list[tuple[float, float]]] = []
        grid_cols: list[list[tuple[float, float, float, float]]] = []

        for r in range(segs_len + 1):
            v = r / segs_len
            sin_v = math.sin(math.pi * clamp(v, 0.04, 0.96))
            # Tapered irregular drift ribbon: slim near inner bough, cresting mid-bough, feathering before tips.
            inner_taper = smoothstep(0.0, 0.34, v)
            w_prof = (sin_v ** 0.68) * (0.48 + 0.56 * inner_taper) * (1.04 - 0.34 * v)
            half_w = max(0.018, 0.5 * max_width * w_prof)
            thick_v = thickness * (sin_v ** 0.78) * (0.56 + 0.48 * inner_taper) * (1.04 - 0.28 * v)

            # Hug the bough's exact world-Z gravity droop so snow ledges perch naturally ON TOP.
            arch_z = length * (0.04 * math.sin(math.pi * v) - droop * (v * v))
            center = origin + fwd * (length * v) + Vector((0.0, 0.0, arch_z))

            row_pts: list[Vector] = []
            row_uv0: list[tuple[float, float]] = []
            row_cols: list[tuple[float, float, float, float]] = []
            sw_v = sway_base + (sway_tip - sway_base) * v

            rgt_h = Vector((rgt.x, rgt.y, 0.0))
            if rgt_h.length < 1e-4:
                rgt_h = Vector((1.0, 0.0, 0.0))
            rgt_h.normalize()
            up_w = Vector((0.0, 0.0, 1.0))

            for c in range(segs_w + 1):
                u = c / segs_w
                # Low sculpted wind-crested ledge cross-section (flat tucked edge, soft convex snow top).
                phi = 0.02 * math.pi + u * 0.96 * math.pi
                lat = -math.cos(phi) * half_w
                s_phi = max(0.0, math.sin(phi))
                vert = (s_phi ** 0.85) * thick_v - (1.0 - s_phi) * 0.015
                p_raw = center + rgt_h * lat + up_w * vert
                drift = fbm3(p_raw.x * 2.8 + seed, p_raw.y * 2.8 - seed, p_raw.z * 2.8, octaves=2)
                p = p_raw + up_w * (drift * thickness * 0.28 * s_phi)
                row_pts.append(p)
                row_uv0.append((u * max_width * 0.90, v * length * 0.90))
                crown_ao = clamp(0.58 + 0.42 * s_phi, 0.42, 1.0)
                row_cols.append((crown_ao, v, 1.0, clamp(sw_v, 0.0, 1.0)))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)
            grid_cols.append(row_cols)

        v_cum = [0.0] * (segs_len + 1)
        for r in range(1, segs_len + 1):
            mid = segs_w // 2
            v_cum[r] = v_cum[r - 1] + max(0.02, (grid_pts[r][mid] - grid_pts[r - 1][mid]).length)
        uv2_grid: list[list[tuple[float, float]]] = []
        for r in range(segs_len + 1):
            u_arc = [0.0] * (segs_w + 1)
            for c in range(1, segs_w + 1):
                u_arc[c] = u_arc[c - 1] + max(0.015, (grid_pts[r][c] - grid_pts[r][c - 1]).length)
            half_arc = u_arc[-1] * 0.5
            uv2_grid.append([(u_arc[c] - half_arc, v_cum[r]) for c in range(segs_w + 1)])

        self.add_grid(grid_pts, grid_uv0, mat_idx, flip=False, uv2_grid=uv2_grid, grid_cols=grid_cols)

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

        target_res = 128.0 / pack_scale
        best_res = max(64, int(round(target_res)))
        for candidate in (128, 256, 512, 1024, 2048, 4096, 8192):
            d = candidate * pack_scale
            if 72.0 <= d <= 240.0:
                best_res = candidate
                break
        return transforms, best_res

    def build_object(self, location: Vector = Vector((0, 0, 0))) -> bpy.types.Object:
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

        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(mesh)
        bm.free()

        for mat in self.materials:
            mesh.materials.append(mat)
        mesh.uv_layers.active_index = 0
        if mesh.color_attributes:
            mesh.color_attributes.active_color_index = 0
            mesh.color_attributes.render_color_index = 0
        mesh.update()

        obj = bpy.data.objects.new(self.name, mesh)
        obj.location = location
        obj["lightmap_size"] = lm_size
        bpy.context.scene.collection.objects.link(obj)
        return obj


# ---------------------------------------------------------------------------
# Spherified-cube alpine granite rock + sculpted snow-cap builder
# ---------------------------------------------------------------------------

def build_spherified_rock(
    builder: ChartMeshBuilder,
    mat_idx: int,
    seg: int,
    scale: Vector,
    deform_fn,
    uv_scale: float = 0.35,
    snow_mat_idx: int | None = None,
    snow_thick: float = 0.16,
    snow_z_thresh: float = 0.42,
    snow_seed: float = 0.0,
) -> None:
    """Create a closed craggy alpine granite rock + sculpted snow cap on top planes."""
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
        ao = clamp(0.45 + 0.55 * (d.z * 0.5 + 0.5), 0.3, 1.0)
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

    # Sculpted crisp snow cap crowning the top +Z hemisphere using exact top-down orthographic UV2!
    if snow_mat_idx is not None:
        cap_seg = max(8, seg - 4)
        cap_pts: list[list[Vector]] = []
        cap_uv0: list[list[tuple[float, float]]] = []
        cap_uv2: list[list[tuple[float, float]]] = []
        cap_cols: list[list[tuple[float, float, float, float]]] = []
        max_xy = math.sqrt(max(0.08, 1.0 - snow_z_thresh * snow_z_thresh))
        for r in range(cap_seg + 1):
            tv = (r / cap_seg) * 2.0 - 1.0
            row_pts = []
            row_uv0 = []
            row_uv2 = []
            row_cols = []
            for c in range(cap_seg + 1):
                tu = (c / cap_seg) * 2.0 - 1.0
                # Softly rounded square-to-disk mapping avoiding extreme corner shear.
                ang_x = tu * math.sqrt(max(0.0, 1.0 - 0.36 * tv * tv))
                ang_y = tv * math.sqrt(max(0.0, 1.0 - 0.36 * tu * tu))
                rad = math.sqrt(ang_x * ang_x + ang_y * ang_y)
                dx = ang_x * max_xy * 0.92
                dy = ang_y * max_xy * 0.92
                dz = math.sqrt(max(0.08, 1.0 - dx * dx - dy * dy))
                d = Vector((dx, dy, dz)).normalized()
                base_p = deform_fn(d, scale)
                edge_t = 1.0 - smoothstep(0.55, 1.02, rad)
                drift = 0.72 + 0.36 * fbm3(base_p.x * 1.1 + snow_seed, base_p.y * 1.1, base_p.z * 1.1, octaves=2)
                lift = snow_thick * edge_t * clamp(drift, 0.25, 1.35) - 0.04 * (1.0 - edge_t)
                p = base_p + Vector((0.0, 0.0, lift)) + d * (lift * 0.22)
                row_pts.append(p)
                row_uv0.append((p.x * 0.45, p.y * 0.45))
                # Strictly injective orthographic metric UV2 (never folds under crag overhangs!).
                row_uv2.append((ang_x * max_xy * scale.x, ang_y * max_xy * scale.y))
                row_cols.append((clamp(0.74 + 0.26 * edge_t, 0.58, 1.0), 1.0, 1.0, 0.0))
            cap_pts.append(row_pts)
            cap_uv0.append(row_uv0)
            cap_uv2.append(row_uv2)
            cap_cols.append(row_cols)
        builder.add_grid(cap_pts, cap_uv0, snow_mat_idx, flip=False, uv2_grid=cap_uv2, grid_cols=cap_cols)


# ---------------------------------------------------------------------------
# Clean named materials (ZERO embedded textures; vertex color wired for glTF)
# ---------------------------------------------------------------------------

def make_materials() -> dict[str, bpy.types.Material]:
    specs = {
        "alpine_stone":    ((0.18, 0.19, 0.21, 1.0), 0.84, 0.0),
        "fresh_snow":      ((0.88, 0.91, 0.96, 1.0), 0.62, 0.0),
        "bark":            ((0.17, 0.13, 0.10, 1.0), 0.90, 0.0),
        "birch_bark":      ((0.78, 0.77, 0.74, 1.0), 0.76, 0.0),
        "pine_needles":    ((0.06, 0.13, 0.07, 1.0), 0.56, 0.0),
        "juniper_needles": ((0.09, 0.17, 0.13, 1.0), 0.58, 0.0),
        "frost_twigs":     ((0.30, 0.28, 0.27, 1.0), 0.72, 0.0),
        "indoor_needles":  ((0.09, 0.20, 0.10, 1.0), 0.48, 0.0),
    }
    mats: dict[str, bpy.types.Material] = {}
    for name, (rgba, rough, metal) in specs.items():
        mat = bpy.data.materials.new(name=name)
        if mat.node_tree is None:
            mat.use_nodes = True
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        if bsdf:
            # Wire Vertex Color attribute ("Col") into Base Color via Multiply so Blender 5.3's
            # glTF exporter ALWAYS preserves COLOR_0 for Godot shaders (inner AO, frost, sway)!
            vcol_node = nt.nodes.new("ShaderNodeVertexColor")
            vcol_node.layer_name = "Col"
            mix_node = nt.nodes.new("ShaderNodeMix")
            mix_node.data_type = "RGBA"
            mix_node.blend_type = "MULTIPLY"
            mix_node.inputs["Factor"].default_value = 1.0
            mix_node.inputs[6].default_value = rgba  # A color
            nt.links.new(vcol_node.outputs["Color"], mix_node.inputs[7])  # B color
            nt.links.new(mix_node.outputs[2], bsdf.inputs["Base Color"])
            bsdf.inputs["Roughness"].default_value = rough
            bsdf.inputs["Metallic"].default_value = metal
        mats[name] = mat
    return mats


# ---------------------------------------------------------------------------
# 1 & 2. Nordic Snow-Laden Spruces (SM_SnowSpruceTall, SM_SnowSpruceMid)
# ---------------------------------------------------------------------------

def build_snow_spruce(
    name: str,
    mats: dict[str, bpy.types.Material],
    height: float,
    max_radius: float,
    num_tiers: int,
    seed: int,
    location: Vector,
    skirt_start: float = 0.08,
    pillow_detail: tuple[int, int] = (6, 6),
) -> bpy.types.Object:
    """Build a photorealistic multi-tiered drooping Nordic spruce with thick snow pillows."""
    rng = random.Random(seed)
    slot_mats = [mats["bark"], mats["pine_needles"], mats["fresh_snow"]]
    M_BARK, M_NEEDLE, M_SNOW = 0, 1, 2
    b = ChartMeshBuilder(name, slot_mats)

    # 1. Tapered, fluted organic bark trunk extending -0.35m below origin.
    lean_x = rng.uniform(-0.18, 0.18)
    lean_y = rng.uniform(-0.18, 0.18)
    trunk_segs = 14
    trunk_path: list[Vector] = []
    trunk_radii: list[float] = []
    base_r = max_radius * 0.095
    for i in range(trunk_segs + 1):
        t = i / trunk_segs
        z = -0.35 + (height * 0.96 + 0.35) * t
        sway_x = lean_x * (t ** 1.6) + 0.06 * math.sin(t * math.pi * 2.1 + seed)
        sway_y = lean_y * (t ** 1.6) + 0.06 * math.cos(t * math.pi * 1.8 - seed)
        trunk_path.append(Vector((sway_x, sway_y, z)))
        flare = 1.0 + 0.38 * ((1.0 - smoothstep(0.0, 0.15, t)) ** 2)
        r = base_r * flare * ((1.0 - 0.93 * t) ** 1.02)
        trunk_radii.append(max(0.014, r))

    b.add_tube(
        trunk_path, trunk_radii, sides=12, mat_idx=M_BARK,
        ridge_amp=0.08, ridge_freq=6.0, uv_scale_v=0.9,
        cap_top=True, cap_bottom=False, seed_offset=float(seed),
        vcol_fn=lambda t: (0.45 + 0.35 * t, t, 0.0, 0.08 * t),
    )

    def trunk_center_at(t_h: float) -> Vector:
        z = height * t_h
        sx = lean_x * (t_h ** 1.6) + 0.06 * math.sin(t_h * math.pi * 2.1 + seed)
        sy = lean_y * (t_h ** 1.6) + 0.06 * math.cos(t_h * math.pi * 1.8 - seed)
        return Vector((sx, sy, z))

    # 2. Multi-tiered drooping evergreen bough whorls in golden-angle phyllotaxis.
    golden = 2.39996323
    ang_accum = rng.uniform(0.0, math.tau)
    p_len_seg, p_w_seg = pillow_detail
    for tier in range(num_tiers):
        tf = tier / max(1, num_tiers - 1)
        t_h = skirt_start + tf * (0.89 - skirt_start)

        tier_jitter = rng.uniform(0.88, 1.12)
        env = ((1.0 - tf) ** 0.64) * (0.94 + 0.14 * math.sin(tf * math.pi * 1.25))
        tier_len = max_radius * clamp(env, 0.24, 1.06) * tier_jitter

        boughs_in_tier = 8 if tf < 0.45 else (7 if tf < 0.82 else 6)
        for k in range(boughs_in_tier):
            ang = ang_accum + k * (math.tau / boughs_in_tier) + rng.uniform(-0.20, 0.20)
            t_local = clamp(t_h + rng.uniform(-0.015, 0.015), 0.05, 0.94)
            origin = trunk_center_at(t_local)
            radial = Vector((math.cos(ang), math.sin(ang), 0.0))
            side = Vector((-math.sin(ang), math.cos(ang), 0.0))

            pitch_deg = rng.uniform(-19.0, -11.0) * (1.0 - tf) + rng.uniform(-10.0, -2.0) * tf
            pitch = math.radians(pitch_deg)
            fwd = (radial * math.cos(pitch) + Vector((0, 0, math.sin(pitch)))).normalized()
            upv = side.cross(fwd).normalized()

            blen = tier_len * rng.uniform(0.86, 1.14)
            droop = (0.28 - 0.16 * tf) * rng.uniform(0.86, 1.14)

            # Structural dark woody branch limb tucked cleanly UNDER the bough spine (never pokes through!).
            if blen > 0.72:
                br_pts = []
                br_rad = []
                for s in range(5):
                    sv = s / 4.0
                    pz = blen * (0.03 * math.sin(math.pi * sv) - droop * (sv * sv)) - 0.065
                    br_pts.append(origin + fwd * (blen * 0.62 * sv) + Vector((0.0, 0.0, pz)))
                    br_rad.append(max(0.011, (0.044 * (1.0 - 0.55 * tf)) * (1.0 - 0.75 * sv)))
                b.add_tube(br_pts, br_rad, sides=5, mat_idx=M_BARK, cap_top=False, cap_bottom=False)

            # Primary central needle-cluster frond along bough spine (crisp dark evergreen spruce shoot).
            frond_w = clamp(blen * (0.50 + 0.12 * (1.0 - tf)), 0.32, 0.98)
            b.add_needle_frond(
                origin=origin + radial * 0.03,
                forward=fwd,
                right=side,
                up=upv,
                length=blen,
                max_width=frond_w,
                droop=droop,
                v_camber=-0.22,
                twist=rng.uniform(-0.18, 0.18),
                mat_idx=M_NEEDLE,
                segs_len=4,
                ao_base=0.16 + 0.16 * tf,
                ao_tip=0.92 + 0.08 * tf,
                height_frac=t_local,
                frost_base=0.05,
                frost_tip=0.38,
                sway_base=0.10 + 0.25 * tf,
                sway_tip=0.65 + 0.35 * tf,
            )

            # Paired inner + outer lateral feathery sub-fronds giving crisp layered dark spruce volume!
            if blen > 0.34:
                sub_positions = (0.18, 0.44, 0.68) if blen > 1.25 else ((0.24, 0.54) if blen > 0.65 else (0.30,))
                for sp in sub_positions:
                    for sign in (-1.0, 1.0):
                        sub_start = origin + fwd * (blen * sp) + Vector((0.0, 0.0, -blen * droop * sp * sp - 0.035))
                        yaw_off = sign * rng.uniform(0.46, 0.80)
                        sub_fwd = (fwd * math.cos(yaw_off) + side * math.sin(yaw_off) + Vector((0, 0, -0.16))).normalized()
                        sub_rgt = (sub_fwd.cross(Vector((0, 0, 1)))).normalized()
                        sub_up = sub_rgt.cross(sub_fwd).normalized()
                        roll = sign * rng.uniform(0.24, 0.52)
                        cr, sr = math.cos(roll), math.sin(roll)
                        r_rot = sub_rgt * cr + sub_up * sr
                        u_rot = -sub_rgt * sr + sub_up * cr
                        scale_sub = (1.0 - 0.34 * sp) * rng.uniform(0.58, 0.74)
                        b.add_needle_frond(
                            origin=sub_start,
                            forward=sub_fwd,
                            right=r_rot,
                            up=u_rot,
                            length=blen * scale_sub,
                            max_width=frond_w * scale_sub * 0.98,
                            droop=droop * 1.04,
                            v_camber=-0.26,
                            twist=sign * rng.uniform(0.10, 0.24),
                            mat_idx=M_NEEDLE,
                            segs_len=3,
                            ao_base=0.18 + 0.16 * tf,
                            ao_tip=0.94,
                            height_frac=t_local,
                            frost_base=0.04,
                            frost_tip=0.34,
                            sway_base=0.22 + 0.20 * tf,
                            sway_tip=0.80 + 0.20 * tf,
                        )

            # Underside dark-shaded drooping evergreen foliage curtain so tree reads rich & dense (~70% dark green!).
            if tf < 0.88 and blen > 0.44:
                under_fwd = (fwd + Vector((0, 0, -0.28))).normalized()
                under_up = side.cross(under_fwd).normalized()
                b.add_needle_frond(
                    origin=origin + fwd * (blen * 0.08) + Vector((0, 0, -0.08)),
                    forward=under_fwd,
                    right=side,
                    up=under_up,
                    length=blen * 0.86,
                    max_width=frond_w * 0.90,
                    droop=droop * 1.14,
                    v_camber=-0.28,
                    twist=rng.uniform(-0.14, 0.14),
                    mat_idx=M_NEEDLE,
                    segs_len=3,
                    ao_base=0.12,
                    ao_tip=0.58,
                    height_frac=t_local,
                    frost_base=0.0,
                    frost_tip=0.10,
                    sway_base=0.18,
                    sway_tip=0.72,
                )

            # Upper-crown trunk-hugging shoots on every bough filling vertical gaps between upper whorls.
            if tf >= 0.48:
                hug_orig = trunk_center_at(clamp(t_local - 0.022, 0.10, 0.92))
                hug_ang = ang + rng.uniform(-0.28, 0.28)
                hug_rad = Vector((math.cos(hug_ang), math.sin(hug_ang), 0.0))
                hug_side = Vector((-math.sin(hug_ang), math.cos(hug_ang), 0.0))
                hug_fwd = (hug_rad * 0.84 + Vector((0, 0, -0.54))).normalized()
                hug_up = hug_side.cross(hug_fwd).normalized()
                b.add_needle_frond(
                    origin=hug_orig,
                    forward=hug_fwd,
                    right=hug_side,
                    up=hug_up,
                    length=max(0.36, blen * 0.76),
                    max_width=max(0.28, frond_w * 0.86),
                    droop=0.18,
                    v_camber=-0.22,
                    twist=rng.uniform(-0.16, 0.16),
                    mat_idx=M_NEEDLE,
                    segs_len=2,
                    ao_base=0.18,
                    ao_tip=0.80,
                    height_frac=t_local,
                    frost_base=0.0,
                    frost_tip=0.16,
                    sway_base=0.30,
                    sway_tip=0.80,
                )

            # Delicate sculpted snow ribbon perched ONLY along mid-to-outer upper sunlit bough spine (~30% snow, ~70% dark green!).
            # Starts cleanly outward from the trunk (start_v=0.16..0.20) so no isolated white nubs sit across the trunk center.
            has_snow_ledge = blen > 0.48 and (tf > 0.60 or (k + tier) % 3 != 0)
            if has_snow_ledge:
                pillow_len = blen * rng.uniform(0.50, 0.64)
                pillow_w = frond_w * rng.uniform(0.32, 0.42)
                pillow_thick = clamp(0.030 + 0.034 * (1.0 - 0.42 * tf) * rng.uniform(0.85, 1.15), 0.026, 0.064)
                start_v = rng.uniform(0.16, 0.20)
                start_arch = blen * (0.04 * math.sin(math.pi * start_v) - droop * (start_v * start_v))
                pillow_origin = origin + fwd * (blen * start_v) + Vector((0.0, 0.0, start_arch + 0.015))
                b.add_snow_pillow(
                    origin=pillow_origin,
                    forward=fwd,
                    right=side,
                    up=Vector((0.0, 0.0, 1.0)),
                    length=pillow_len,
                    max_width=pillow_w,
                    thickness=pillow_thick,
                    droop=droop * 0.96,
                    mat_idx=M_SNOW,
                    segs_len=p_len_seg if tf < 0.65 else max(3, p_len_seg - 2),
                    segs_w=p_w_seg if tf < 0.55 else max(3, p_w_seg - 2),
                    seed=float(seed * 13 + tier * 7 + k * 3),
                    sway_base=0.12 + 0.25 * tf,
                    sway_tip=0.62 + 0.32 * tf,
                )
        ang_accum += golden

    # 3. Continuous lush tapering Norway spruce apical spire (7 tightly overlapping mini-whorls, ZERO bare trunk gaps!).
    for sub_t, sub_rad in (
        (0.850, 0.33),
        (0.874, 0.28),
        (0.896, 0.23),
        (0.918, 0.185),
        (0.940, 0.14),
        (0.962, 0.10),
        (0.980, 0.065),
    ):
        apex_orig = trunk_center_at(sub_t)
        for k in range(6):
            ang = ang_accum + k * (math.tau / 6.0) + sub_t * 15.0
            radial = Vector((math.cos(ang), math.sin(ang), 0.0))
            side = Vector((-math.sin(ang), math.cos(ang), 0.0))
            lift = -0.18 + 0.62 * ((sub_t - 0.850) / 0.130)
            fwd = (radial * 0.88 + Vector((0, 0, lift))).normalized()
            upv = side.cross(fwd).normalized()
            mlen = max_radius * sub_rad * rng.uniform(0.92, 1.16)
            b.add_needle_frond(
                origin=apex_orig,
                forward=fwd,
                right=side,
                up=upv,
                length=mlen,
                max_width=mlen * 0.80,
                droop=0.11 * (1.0 - (sub_t - 0.850) * 4.5),
                v_camber=-0.16,
                twist=rng.uniform(-0.14, 0.14),
                mat_idx=M_NEEDLE,
                segs_len=2,
                ao_base=0.34,
                ao_tip=0.96,
                height_frac=sub_t,
                frost_base=0.08,
                frost_tip=0.40,
                sway_base=0.60,
                sway_tip=1.0,
            )
            if sub_t < 0.910 and k % 2 == 0:
                b.add_snow_pillow(
                    origin=apex_orig + fwd * (mlen * 0.18) + Vector((0, 0, 0.012)),
                    forward=fwd,
                    right=side,
                    up=Vector((0.0, 0.0, 1.0)),
                    length=mlen * 0.50,
                    max_width=mlen * 0.30,
                    thickness=0.028,
                    droop=0.06,
                    mat_idx=M_SNOW,
                    segs_len=3,
                    segs_w=3,
                    seed=float(seed + k * 7 + int(sub_t * 100)),
                    sway_base=0.65,
                    sway_tip=0.95,
                )
    top_p = trunk_center_at(0.985)
    b.add_snow_pillow(
        origin=top_p + Vector((-0.06, 0.0, 0.02)),
        forward=Vector((1.0, 0.0, 0.0)),
        right=Vector((0.0, 1.0, 0.0)),
        up=Vector((0.0, 0.0, 1.0)),
        length=0.12,
        max_width=0.11,
        thickness=0.065,
        droop=0.02,
        mat_idx=M_SNOW,
        segs_len=3,
        segs_w=3,
        seed=float(seed + 99),
        sway_base=0.72,
        sway_tip=0.98,
    )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 3. Wind-Sculpted Sub-Alpine Pine (SM_SnowPineTwisted)
# ---------------------------------------------------------------------------

def build_snow_pine_twisted(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Build a gnarled wind-sculpted sub-alpine Scots/stone pine with tiered snow-capped pads."""
    rng = random.Random(3049)
    slot_mats = [mats["bark"], mats["pine_needles"], mats["fresh_snow"]]
    M_BARK, M_NEEDLE, M_SNOW = 0, 1, 2
    b = ChartMeshBuilder("SM_SnowPineTwisted", slot_mats)

    height = 9.2
    trunk_path: list[Vector] = []
    trunk_radii: list[float] = []
    for i in range(15):
        t = i / 14.0
        z = -0.35 + (height * 0.87 + 0.35) * t
        x = 0.58 * math.sin(t * math.pi * 1.15) + 0.40 * (t ** 1.8)
        y = 0.34 * math.cos(t * math.pi * 0.95) - 0.34
        trunk_path.append(Vector((x, y, z)))
        flare = 1.0 + 0.36 * ((1.0 - smoothstep(0.0, 0.16, t)) ** 2)
        trunk_radii.append(max(0.042, 0.26 * flare * ((1.0 - 0.78 * t) ** 0.82)))

    b.add_tube(
        trunk_path, trunk_radii, sides=12, mat_idx=M_BARK,
        ridge_amp=0.11, ridge_freq=5.0, uv_scale_v=0.85,
        cap_top=True, cap_bottom=False, seed_offset=3.7,
        vcol_fn=lambda t: (0.48 + 0.32 * t, t, 0.0, 0.12 * t),
    )

    # 8 spreading crooked upper limbs carrying lush layered pine needle pads & snow cushions!
    limb_specs = [
        (5, -35.0, 2.65, 0.55, 1.42),
        (6, 115.0, 2.50, 0.72, 1.36),
        (7, 235.0, 2.35, 0.68, 1.32),
        (8, 25.0, 2.25, 0.95, 1.28),
        (9, 175.0, 2.05, 1.02, 1.24),
        (10, -110.0, 1.90, 1.08, 1.20),
        (12, 65.0, 1.65, 1.12, 1.22),
        (14, -45.0, 1.25, 1.18, 1.38),
    ]

    for li, (ti, yaw_deg, reach, rise, pad_r) in enumerate(limb_specs):
        base = trunk_path[ti]
        yaw = math.radians(yaw_deg)
        dir_xy = Vector((math.cos(yaw), math.sin(yaw), 0.0))
        side_xy = Vector((-math.sin(yaw), math.cos(yaw), 0.0))

        l_path = []
        l_rad = []
        for s in range(6):
            sv = s / 5.0
            bend = 0.28 * math.sin(sv * math.pi) * (1.0 if li % 2 == 0 else -1.0)
            p = base + dir_xy * (reach * sv) + side_xy * bend + Vector((0, 0, rise * (sv ** 0.85) - 0.18 * math.sin(sv * math.pi)))
            l_path.append(p)
            l_rad.append(max(0.024, 0.115 * (1.0 - 0.72 * sv)))
        b.add_tube(l_path, l_rad, sides=7, mat_idx=M_BARK, ridge_amp=0.06, cap_top=True, cap_bottom=False)

        # Build 2 overlapping lush needle-cluster sub-pads along each crooked limb.
        for sub_idx, (pt_idx, sub_scale) in enumerate([(3, 0.76), (5, 1.0)]):
            pad_center = l_path[pt_idx]
            r_eff = pad_r * sub_scale
            # Radiating cloud of sculpted pine needle fans + lower shaded needle cluster!
            n_fans = 13 if sub_idx == 1 else 9
            for fi in range(n_fans):
                fang = fi * (math.tau / n_fans) + li * 0.7 + rng.uniform(-0.18, 0.18)
                f_dir = Vector((math.cos(fang), math.sin(fang), rng.uniform(-0.20, 0.22))).normalized()
                f_rgt = f_dir.cross(Vector((0, 0, 1)))
                if f_rgt.length < 1e-4:
                    f_rgt = Vector((1, 0, 0))
                f_rgt.normalize()
                f_up = f_rgt.cross(f_dir).normalized()
                b.add_needle_frond(
                    origin=pad_center + Vector((0, 0, rng.uniform(-0.14, 0.10))),
                    forward=f_dir,
                    right=f_rgt,
                    up=f_up,
                    length=r_eff * rng.uniform(0.95, 1.25),
                    max_width=r_eff * rng.uniform(0.68, 0.88),
                    droop=rng.uniform(0.14, 0.26),
                    v_camber=-0.18,
                    twist=rng.uniform(-0.22, 0.22),
                    mat_idx=M_NEEDLE,
                    segs_len=4,
                    ao_base=0.22,
                    ao_tip=0.96,
                    height_frac=clamp(pad_center.z / height, 0.3, 1.0),
                    frost_base=0.18,
                    frost_tip=0.82,
                    sway_base=0.35,
                    sway_tip=0.95,
                )

            pillow_fwd = Vector((math.cos(yaw + 0.3), math.sin(yaw + 0.3), 0.0)).normalized()
            pillow_rgt = Vector((-pillow_fwd.y, pillow_fwd.x, 0.0))
            b.add_snow_pillow(
                origin=pad_center - pillow_fwd * (r_eff * 0.52) + Vector((0, 0, 0.11)),
                forward=pillow_fwd,
                right=pillow_rgt,
                up=Vector((0, 0, 1)),
                length=r_eff * 1.06,
                max_width=r_eff * 0.88,
                thickness=0.11 * sub_scale,
                droop=0.03,
                mat_idx=M_SNOW,
                segs_len=5,
                segs_w=5,
                seed=float(li * 19 + sub_idx * 7),
                sway_base=0.40,
                sway_tip=0.82,
            )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 4, 5 & 6. Craggy Alpine Granite Boulders & Cliff Outcrop with Snow Caps
# ---------------------------------------------------------------------------

def build_granite_boulder(
    name: str,
    mats: dict[str, bpy.types.Material],
    scale: Vector,
    seg: int,
    seed: float,
    location: Vector,
    snow_thick: float = 0.20,
) -> bpy.types.Object:
    """Build a faceted craggy alpine granite boulder with a crisp sculpted snow cap."""
    b = ChartMeshBuilder(name, [mats["alpine_stone"], mats["fresh_snow"]])

    def deform(d: Vector, sc: Vector) -> Vector:
        p0 = Vector((d.x * sc.x, d.y * sc.y, d.z * sc.z))
        r1 = ridged3(d.x * 2.2 + seed, d.y * 2.2 - seed * 0.7, d.z * 2.5 + seed * 0.4, octaves=3)
        f1 = fbm3(d.x * 1.4 - seed, d.y * 1.4 + seed, d.z * 1.6, octaves=3)
        # Sharp faceted glacial granite cleavage planes.
        facet = math.floor(f1 * 4.5 + 0.5) / 4.5
        disp = 0.79 + 0.25 * r1 + 0.16 * (0.52 * f1 + 0.48 * facet)
        p = p0 * disp
        # Smoothly flattened stable underside (no hard clamp kink that pinches UV2 density!).
        if p.z < 0.0:
            p.z *= 0.58
        p.z += sc.z * 0.34
        return p

    build_spherified_rock(
        b, mat_idx=0, seg=seg, scale=scale, deform_fn=deform, uv_scale=0.42,
        snow_mat_idx=1, snow_thick=snow_thick, snow_z_thresh=0.42, snow_seed=seed + 11.3,
    )
    return b.build_object(location=location)


def build_alpine_cliff_outcrop(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Build a dramatic stratified alpine granite cliff outcrop with snow-capped top shelves."""
    b = ChartMeshBuilder("SM_AlpineCliffOutcrop", [mats["alpine_stone"], mats["fresh_snow"]])

    def deform_main(d: Vector, sc: Vector) -> Vector:
        p0 = Vector((d.x * sc.x, d.y * sc.y, d.z * sc.z))
        strata = math.sin(d.z * 7.8 + d.x * 2.4) * 0.065
        crag = ridged3(d.x * 2.4 + 1.3, d.y * 2.2 - 0.8, d.z * 2.8 + 0.5, octaves=3)
        macro = fbm3(d.x * 1.2 + 3.1, d.y * 1.2 + 1.7, d.z * 1.4, octaves=3)
        disp = 0.78 + 0.28 * crag + 0.16 * macro + strata
        p = p0 * disp
        # Smoothly terraced plateau on top without a hard clamp crease.
        if p.z > 0.0:
            p.z = sc.z * 0.78 * math.tanh(p.z / (sc.z * 0.78))
        p.z += sc.z * 0.48
        return p

    build_spherified_rock(
        b, mat_idx=0, seg=20, scale=Vector((5.4, 2.9, 3.9)),
        deform_fn=deform_main, uv_scale=0.28,
        snow_mat_idx=1, snow_thick=0.40, snow_z_thresh=0.46, snow_seed=5.2,
    )

    def deform_shoulder(d: Vector, sc: Vector) -> Vector:
        p0 = Vector((d.x * sc.x, d.y * sc.y, d.z * sc.z))
        crag = ridged3(d.x * 2.6 - 4.1, d.y * 2.5 + 2.3, d.z * 2.6, octaves=3)
        macro = fbm3(d.x * 1.5 - 2.2, d.y * 1.5 + 0.9, d.z * 1.5, octaves=3)
        p = p0 * (0.80 + 0.25 * crag + 0.14 * macro)
        p.x += 3.5
        p.y -= 0.78
        p.z += sc.z * 0.42
        return p

    build_spherified_rock(
        b, mat_idx=0, seg=15, scale=Vector((2.8, 2.1, 2.4)),
        deform_fn=deform_shoulder, uv_scale=0.32,
        snow_mat_idx=1, snow_thick=0.28, snow_z_thresh=0.44, snow_seed=9.4,
    )

    def deform_flank(d: Vector, sc: Vector) -> Vector:
        p0 = Vector((d.x * sc.x, d.y * sc.y, d.z * sc.z))
        crag = ridged3(d.x * 2.8 + 5.7, d.y * 2.6 - 3.1, d.z * 2.7, octaves=3)
        p = p0 * (0.82 + 0.26 * crag)
        p.x -= 3.6
        p.y += 0.65
        p.z += sc.z * 0.38
        return p

    build_spherified_rock(
        b, mat_idx=0, seg=12, scale=Vector((2.3, 1.9, 1.8)),
        deform_fn=deform_flank, uv_scale=0.34,
        snow_mat_idx=1, snow_thick=0.22, snow_z_thresh=0.44, snow_seed=14.1,
    )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 7. Shoreline Winter Juniper (SM_WinterJuniper)
# ---------------------------------------------------------------------------

def build_winter_juniper(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Build a low sprawling snow-dusted alpine shoreline juniper shrub."""
    rng = random.Random(7121)
    slot_mats = [mats["bark"], mats["juniper_needles"], mats["fresh_snow"]]
    M_BARK, M_NEEDLE, M_SNOW = 0, 1, 2
    b = ChartMeshBuilder("SM_WinterJuniper", slot_mats)

    n_stems = 12
    for s in range(n_stems):
        ang = s * (math.tau / n_stems) + rng.uniform(-0.20, 0.20)
        radial = Vector((math.cos(ang), math.sin(ang), 0.0))
        side = Vector((-math.sin(ang), math.cos(ang), 0.0))
        reach = rng.uniform(0.78, 1.12)
        h_max = rng.uniform(0.42, 0.80)

        path = []
        rads = []
        for k in range(5):
            kv = k / 4.0
            p = radial * (reach * kv) + side * (0.09 * math.sin(kv * math.pi)) + Vector((0, 0, -0.08 + h_max * (kv ** 0.72)))
            path.append(p)
            rads.append(max(0.012, 0.044 * (1.0 - 0.68 * kv)))
        b.add_tube(path, rads, sides=6, mat_idx=M_BARK, cap_top=False, cap_bottom=False)

        # 6 layered dense alpine juniper sprig fans per stem!
        for fi in range(6):
            t_pos = 0.20 + fi * 0.15
            orig = radial * (reach * t_pos) + Vector((0, 0, h_max * (t_pos ** 0.75)))
            yaw_off = ((fi % 3) - 1) * rng.uniform(0.40, 0.68)
            fwd = (radial * math.cos(yaw_off) + side * math.sin(yaw_off) + Vector((0, 0, 0.26))).normalized()
            rgt = fwd.cross(Vector((0, 0, 1))).normalized()
            upv = rgt.cross(fwd).normalized()
            b.add_needle_frond(
                origin=orig,
                forward=fwd,
                right=rgt,
                up=upv,
                length=rng.uniform(0.44, 0.68),
                max_width=rng.uniform(0.36, 0.54),
                droop=rng.uniform(0.18, 0.30),
                v_camber=-0.16,
                twist=rng.uniform(-0.24, 0.24),
                mat_idx=M_NEEDLE,
                segs_len=4,
                ao_base=0.22,
                ao_tip=0.96,
                height_frac=0.35 + 0.45 * t_pos,
                frost_base=0.28,
                frost_tip=0.92,
                sway_base=0.10,
                sway_tip=0.45,
            )

        if s % 3 == 0:
            p_orig = radial * (reach * 0.24) + Vector((0, 0, h_max * 0.64))
            p_fwd = (radial + Vector((0, 0, 0.10))).normalized()
            p_up = side.cross(p_fwd).normalized()
            b.add_snow_pillow(
                origin=p_orig,
                forward=p_fwd,
                right=side,
                up=p_up,
                length=reach * 0.54,
                max_width=0.34,
                thickness=0.068,
                droop=0.12,
                mat_idx=M_SNOW,
                segs_len=5,
                segs_w=5,
                seed=float(s * 11 + 3),
                sway_base=0.05,
                sway_tip=0.22,
            )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 8. Slender White-Barked Frost Birch Cluster (SM_FrostBirch)
# ---------------------------------------------------------------------------

def build_frost_birch(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Build a slender triple-stem Nordic silver-white birch with fine frosted winter twigs."""
    rng = random.Random(8843)
    slot_mats = [mats["birch_bark"], mats["frost_twigs"]]
    M_BIRCH, M_TWIG = 0, 1
    b = ChartMeshBuilder("SM_FrostBirch", slot_mats)

    stems = [
        (Vector((-0.09, -0.05, 0.0)), 6.5, 0.090, Vector((-0.38, 0.22, 0.0)), 14),
        (Vector((0.10, 0.06, 0.0)), 5.3, 0.072, Vector((0.48, -0.26, 0.0)), 11),
        (Vector((-0.02, 0.12, 0.0)), 4.1, 0.056, Vector((0.16, 0.44, 0.0)), 8),
    ]

    for si, (offset, h, r0, lean, n_branches) in enumerate(stems):
        path = []
        rads = []
        for i in range(13):
            t = i / 12.0
            z = -0.25 + (h + 0.25) * t
            p = offset + lean * (t ** 1.45) + Vector((0.06 * math.sin(t * math.pi * 2.0 + si), 0.05 * math.cos(t * math.pi * 1.7), z))
            path.append(p)
            rads.append(max(0.012, r0 * ((1.0 - 0.85 * t) ** 0.85)))
        b.add_tube(
            path, rads, sides=10, mat_idx=M_BIRCH, ridge_amp=0.02, uv_scale_v=1.1,
            cap_top=True, cap_bottom=False,
            vcol_fn=lambda t: (0.85 + 0.15 * t, t, 0.0, 0.22 * t),
        )

        for bi in range(n_branches):
            tf = 0.26 + 0.70 * (bi / max(1, n_branches - 1))
            idx_f = tf * 12.0
            i0 = min(11, int(idx_f))
            frac = idx_f - i0
            origin = path[i0].lerp(path[i0 + 1], frac)
            ang = bi * 2.39996 + si * 1.8 + rng.uniform(-0.2, 0.2)
            radial = Vector((math.cos(ang), math.sin(ang), 0.0))
            side = Vector((-math.sin(ang), math.cos(ang), 0.0))
            blen = (1.50 - 0.85 * tf) * (1.0 - 0.14 * si) * rng.uniform(0.85, 1.18)

            b_path = []
            b_rads = []
            for k in range(5):
                kv = k / 4.0
                p = origin + radial * (blen * kv) + Vector((0, 0, blen * (0.52 * kv - 0.22 * kv * kv)))
                b_path.append(p)
                b_rads.append(max(0.009, 0.023 * (1.0 - 0.6 * tf) * (1.0 - 0.6 * kv)))
            b.add_tube(b_path, b_rads, sides=5, mat_idx=M_BIRCH, cap_top=False, cap_bottom=False)

            for tw_i in range(3):
                tw_orig = b_path[min(4, tw_i + 2)]
                tw_yaw = ((tw_i - 1) * 0.42) * (1.0 if bi % 2 == 0 else -1.0)
                tw_fwd = (radial * math.cos(tw_yaw) + side * math.sin(tw_yaw) + Vector((0, 0, -0.20))).normalized()
                tw_rgt = tw_fwd.cross(Vector((0, 0, 1))).normalized()
                tw_up = tw_rgt.cross(tw_fwd).normalized()
                b.add_needle_frond(
                    origin=tw_orig,
                    forward=tw_fwd,
                    right=tw_rgt,
                    up=tw_up,
                    length=blen * rng.uniform(0.50, 0.74),
                    max_width=blen * rng.uniform(0.30, 0.44),
                    droop=rng.uniform(0.32, 0.50),
                    v_camber=0.08,
                    twist=rng.uniform(-0.3, 0.3),
                    mat_idx=M_TWIG,
                    segs_len=3,
                    ao_base=0.55,
                    ao_tip=1.0,
                    height_frac=tf,
                    frost_base=0.60,
                    frost_tip=0.98,
                    sway_base=0.40,
                    sway_tip=1.0,
                )

    return b.build_object(location=location)


# ---------------------------------------------------------------------------
# 9. Lush Sculpted Miniature Indoor Spruce (SM_IndoorSpruce)
# ---------------------------------------------------------------------------

def build_indoor_spruce(mats: dict[str, bpy.types.Material], location: Vector) -> bpy.types.Object:
    """Build a lush sculpted miniature Nordic spruce/cypress for cabin stoneware planters (NO snow)."""
    rng = random.Random(5519)
    slot_mats = [mats["bark"], mats["indoor_needles"]]
    M_BARK, M_NEEDLE = 0, 1
    b = ChartMeshBuilder("SM_IndoorSpruce", slot_mats)

    height = 1.40
    max_r = 0.48

    path = []
    rads = []
    for i in range(10):
        t = i / 9.0
        z = -0.06 + (height * 0.94 + 0.06) * t
        path.append(Vector((0.015 * math.sin(t * math.pi), 0.012 * math.cos(t * math.pi), z)))
        rads.append(max(0.010, 0.038 * (1.0 - 0.78 * t)))
    b.add_tube(path, rads, sides=9, mat_idx=M_BARK, cap_top=True, cap_bottom=False)

    n_tiers = 13
    ang_accum = 0.4
    for tier in range(n_tiers):
        tf = tier / max(1, n_tiers - 1)
        z = 0.10 + tf * (height * 0.82)
        env = ((1.0 - tf) ** 0.72) * (0.92 + 0.16 * math.sin(tf * math.pi))
        tier_len = max_r * clamp(env, 0.20, 1.05)
        n_boughs = 9 if tf < 0.45 else (8 if tf < 0.78 else 6)
        for k in range(n_boughs):
            ang = ang_accum + k * (math.tau / n_boughs) + rng.uniform(-0.18, 0.18)
            radial = Vector((math.cos(ang), math.sin(ang), 0.0))
            side = Vector((-math.sin(ang), math.cos(ang), 0.0))
            pitch = math.radians(rng.uniform(4.0, 22.0) + 16.0 * tf)
            fwd = (radial * math.cos(pitch) + Vector((0, 0, math.sin(pitch)))).normalized()
            upv = side.cross(fwd).normalized()
            blen = tier_len * rng.uniform(0.86, 1.14)

            b.add_needle_frond(
                origin=Vector((0.0, 0.0, z + rng.uniform(-0.02, 0.02))),
                forward=fwd,
                right=side,
                up=upv,
                length=blen,
                max_width=blen * rng.uniform(0.60, 0.76),
                droop=rng.uniform(0.04, 0.12),
                v_camber=-0.16,
                twist=rng.uniform(-0.22, 0.22),
                mat_idx=M_NEEDLE,
                segs_len=4,
                ao_base=0.26 + 0.18 * tf,
                ao_tip=0.98,
                height_frac=tf,
                frost_base=0.0,
                frost_tip=0.0,
                sway_base=0.0,
                sway_tip=0.0,
            )

            # Paired lateral miniature feathered side-sprigs for lush photoreal botanical fullness.
            if tf < 0.75:
                for sign in (-1.0, 1.0):
                    yaw_off = sign * rng.uniform(0.38, 0.62)
                    sfwd = (fwd * math.cos(yaw_off) + side * math.sin(yaw_off) + Vector((0, 0, 0.08))).normalized()
                    srgt = sfwd.cross(Vector((0, 0, 1))).normalized()
                    sup = srgt.cross(sfwd).normalized()
                    b.add_needle_frond(
                        origin=Vector((0.0, 0.0, z)) + fwd * (blen * 0.28),
                        forward=sfwd,
                        right=srgt,
                        up=sup,
                        length=blen * 0.64,
                        max_width=blen * 0.48,
                        droop=0.06,
                        v_camber=-0.14,
                        twist=sign * 0.18,
                        mat_idx=M_NEEDLE,
                        segs_len=3,
                        ao_base=0.30 + 0.15 * tf,
                        ao_tip=0.98,
                        height_frac=tf,
                        frost_base=0.0,
                        frost_tip=0.0,
                        sway_base=0.0,
                        sway_tip=0.0,
                    )
        ang_accum += 2.39996

    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.3
        radial = Vector((math.cos(ang), math.sin(ang), 0.0))
        side = Vector((-math.sin(ang), math.cos(ang), 0.0))
        fwd = (radial * 0.30 + Vector((0, 0, 0.95))).normalized()
        upv = side.cross(fwd).normalized()
        b.add_needle_frond(
            origin=Vector((0.0, 0.0, height * 0.86)),
            forward=fwd,
            right=side,
            up=upv,
            length=0.22,
            max_width=0.14,
            droop=0.02,
            v_camber=-0.10,
            twist=0.0,
            mat_idx=M_NEEDLE,
            segs_len=3,
            ao_base=0.55,
            ao_tip=1.0,
            height_frac=0.98,
            frost_base=0.0,
            frost_tip=0.0,
            sway_base=0.0,
            sway_tip=0.0,
        )

    return b.build_object(location=location)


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

    # Nordic snow-laden conifers (slender layered dark evergreen silhouette + delicate top snow ledges).
    build_snow_spruce(
        "SM_SnowSpruceTall", mats,
        height=13.2, max_radius=2.60, num_tiers=18, seed=1041,
        location=Vector((-18.0, 0.0, 0.0)), skirt_start=0.07, pillow_detail=(5, 5),
    )
    build_snow_spruce(
        "SM_SnowSpruceMid", mats,
        height=8.8, max_radius=2.20, num_tiers=15, seed=2187,
        location=Vector((-10.0, 0.0, 0.0)), skirt_start=0.06, pillow_detail=(5, 5),
    )
    build_snow_pine_twisted(mats, location=Vector((-2.0, 0.0, 0.0)))

    # Craggy alpine granite boulders & cliff outcrop with snow caps.
    build_granite_boulder(
        "SM_GraniteBoulderA", mats,
        scale=Vector((1.35, 1.08, 0.88)), seg=20, seed=2.71,
        location=Vector((6.0, 0.0, 0.0)), snow_thick=0.22,
    )
    build_granite_boulder(
        "SM_GraniteBoulderB", mats,
        scale=Vector((0.95, 0.80, 0.70)), seg=18, seed=7.43,
        location=Vector((11.0, 0.0, 0.0)), snow_thick=0.17,
    )
    build_alpine_cliff_outcrop(mats, location=Vector((20.0, 0.0, 0.0)))

    # Shoreline juniper, frost birch & cabin indoor miniature spruce.
    build_winter_juniper(mats, location=Vector((-10.0, -8.0, 0.0)))
    build_frost_birch(mats, location=Vector((-3.0, -8.0, 0.0)))
    build_indoor_spruce(mats, location=Vector((4.0, -8.0, 0.0)))

    total_tris = 0
    for obj in sorted(scene.objects, key=lambda o: o.name):
        if obj.type != "MESH":
            continue
        obj.data.calc_loop_triangles()
        tris = len(obj.data.loop_triangles)
        total_tris += tris
        print(f"  {obj.name:24s}: {tris:6d} tris  (lightmap_size={obj.get('lightmap_size')})")
    print(f"TOTAL TRIS: {total_tris} (target 55,000-75,000)")

    BLEND_OUT.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_OUT))
    print(f"Saved {BLEND_OUT}")


if __name__ == "__main__":
    main()
