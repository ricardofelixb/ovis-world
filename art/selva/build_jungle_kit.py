"""Build art/selva/jungle_kit.blend in Blender 5.3.0.

Procedural sculpted volcanic basalt cliffs, asymmetric waterfall ledges,
river-worn boulders, and individual-leaf tropical flora for the Selva world.
Run from repo root:
    blender --background --threads 1 --factory-startup --python-exit-code 1 \
        --python art/selva/build_jungle_kit.py
"""
from __future__ import annotations

import math
import random
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
BLEND_OUT = REPO_ROOT / "art" / "selva" / "jungle_kit.blend"


# ---------------------------------------------------------------------------
# Deterministic 3D value noise & fBM for organic volcanic rock sculpting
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


# ---------------------------------------------------------------------------
# Lightweight metric-UV + auto-UV2 mesh builder
# ---------------------------------------------------------------------------

class ChartMeshBuilder:
    """Builds smooth indexed meshes with metric UV0 and distortion-free packed UV2."""

    def __init__(self, name: str, material_slots: list[bpy.types.Material]):
        self.name = name
        self.materials = material_slots
        self.verts: list[Vector] = []
        self.faces: list[tuple[tuple[int, ...], list[tuple[float, float]], list[tuple[float, float]], int, int]] = []
        # Each face entry: (vert_indices, uv0_list, uv2_metric_list, mat_idx, island_id)
        self._island_counter = 0

    def new_island(self) -> int:
        iid = self._island_counter
        self._island_counter += 1
        return iid

    def add_vert(self, p: Vector) -> int:
        idx = len(self.verts)
        self.verts.append(p.copy())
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
    ) -> list[list[int]]:
        """Add an (R x C) quad grid as a single metric UV2 island."""
        rows = len(grid_pts)
        cols = len(grid_pts[0])
        if shared_indices is not None:
            idxs = shared_indices
        else:
            idxs = [[self.add_vert(grid_pts[r][c]) for c in range(cols)] for r in range(rows)]

        if uv2_grid is None:
            # Build cumulative arc-length metric UV2 along rows and columns.
            u_arc = [[0.0] * cols for _ in range(rows)]
            v_arc = [[0.0] * cols for _ in range(rows)]
            for r in range(rows):
                for c in range(1, cols):
                    u_arc[r][c] = u_arc[r][c - 1] + (grid_pts[r][c] - grid_pts[r][c - 1]).length
            for c in range(cols):
                for r in range(1, rows):
                    v_arc[r][c] = v_arc[r - 1][c] + (grid_pts[r][c] - grid_pts[r - 1][c]).length
            # Use average row/col arc lengths so the UV2 grid is strictly rectangular & never self-overlaps!
            col_u = [sum(u_arc[r][c] for r in range(rows)) / rows for c in range(cols)]
            row_v = [sum(v_arc[r][c] for c in range(cols)) / cols for r in range(rows)]
            # Guarantee strictly monotonic coordinates.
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
        ring_bumps: float = 0.0,
        ring_freq: float = 12.0,
        uv_scale_v: float = 1.0,
        cap_top: bool = True,
        cap_bottom: bool = False,
        seed_offset: float = 0.0,
    ) -> None:
        """Build a smooth parallel-transported organic stem/trunk/culm tube."""
        n_rings = len(path)
        if n_rings < 2:
            return
        tangents: list[Vector] = []
        for i in range(n_rings):
            p_prev = path[max(0, i - 1)]
            p_next = path[min(n_rings - 1, i + 1)]
            t = p_next - p_prev
            tangents.append(t.normalized() if t.length > 1e-6 else Vector((0, 0, 1)))

        # Initial reference normal perpendicular to first tangent.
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
                # Parallel transport frame to prevent twisting.
                t_prev = tangents[i - 1]
                t_curr = tangents[i]
                axis = t_prev.cross(t_curr)
                if axis.length > 1e-6:
                    angle = math.acos(max(-1.0, min(1.0, t_prev.dot(t_curr))))
                    normal = Matrix.Rotation(angle, 3, axis.normalized()) @ normal
                normal = (normal - t_curr * normal.dot(t_curr)).normalized()
            binormal = tangents[i].cross(normal).normalized()

            t_frac = i / max(1, n_rings - 1)
            r_base = max(0.005, radii[i])
            ring_mod = 1.0
            if ring_bumps > 0.0:
                # Sharp raised rings like palm leaf-scars or bamboo nodes.
                wave = math.sin(cum_v * ring_freq + seed_offset)
                ring_mod += ring_bumps * (wave ** 3 if wave > 0 else wave * 0.25)

            row_pts: list[Vector] = []
            row_uv0: list[tuple[float, float]] = []
            for j in range(sides + 1):
                u = j / sides
                ang = 2.0 * math.pi * u
                flute = 1.0
                if ridge_amp > 0.0:
                    flute += ridge_amp * math.sin(ridge_freq * ang + cum_v * 1.4 + seed_offset) * (1.0 - 0.5 * t_frac)
                r = r_base * ring_mod * flute
                offset = (normal * math.cos(ang) + binormal * math.sin(ang)) * r
                row_pts.append(path[i] + offset)
                row_uv0.append((u * circum, cum_v * uv_scale_v))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)

        # Share seam vertex indices so normals wrap seamlessly around the circumference.
        idxs: list[list[int]] = []
        for r in range(n_rings):
            row_idx: list[int] = []
            for c in range(sides):
                row_idx.append(self.add_vert(grid_pts[r][c]))
            row_idx.append(row_idx[0])
            idxs.append(row_idx)

        self.add_grid(grid_pts, grid_uv0, mat_idx, flip=False, shared_indices=idxs)

        if cap_top and radii[-1] >= 0.015:
            iid = self.new_island()
            center = path[-1] + tangents[-1] * (radii[-1] * 0.35)
            c_idx = self.add_vert(center)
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
        if cap_bottom and radii[0] >= 0.02:
            iid = self.new_island()
            c_idx = self.add_vert(path[0])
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

    def add_leaf_blade(
        self,
        origin: Vector,
        forward: Vector,
        right: Vector,
        up: Vector,
        length: float,
        max_width: float,
        droop: float,
        camber: float,
        twist: float,
        mat_idx: int,
        segs_len: int = 4,
        profile_power: float = 0.75,
        midrib_fold: bool = True,
    ) -> None:
        """Build an individual sculpted 3D pointed leaf with midrib camber, droop & twist."""
        fwd = forward.normalized()
        rgt = right.normalized()
        upv = up.normalized()
        iid = self.new_island()

        # Rows: base (point), intermediate rows (3 verts: left, midrib, right), tip (point).
        base_idx = self.add_vert(origin)
        uv0_base = (0.5, 0.0)
        uv2_base = (0.0, 0.0)

        rows_idx: list[tuple[int, int, int]] = []
        rows_uv0: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []
        rows_uv2: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []

        # Sample interior rows along v in (0, 1).
        for s in range(1, segs_len):
            v = s / segs_len
            # Botanical lanceolate / ovate width profile.
            w_factor = math.sin(math.pi * (v ** profile_power))
            w_factor = max(0.18, w_factor)
            half_w = max(0.012, 0.5 * max_width * w_factor)

            # Natural parabolic droop + gentle S-arch.
            arch_z = length * (0.09 * math.sin(math.pi * v) - droop * v * v)
            center = origin + fwd * (length * v) + upv * arch_z

            # Rotate cross-section slightly for natural leaf twist.
            tw = twist * (v - 0.3)
            ct, st = math.cos(tw), math.sin(tw)
            r_tw = rgt * ct + upv * st
            u_tw = -rgt * st + upv * ct

            # V-camber lifts outer edges slightly (or droops them for convex camber).
            fold_lift = u_tw * (half_w * camber)
            mid_drop = -u_tw * (half_w * 0.14 if midrib_fold else 0.0)

            p_l = center - r_tw * half_w + fold_lift
            p_m = center + mid_drop
            p_r = center + r_tw * half_w + fold_lift

            il = self.add_vert(p_l)
            im = self.add_vert(p_m)
            ir = self.add_vert(p_r)
            rows_idx.append((il, im, ir))
            rows_uv0.append(((0.0, v), (0.5, v), (1.0, v)))
            rows_uv2.append(((-half_w, v * length), (0.0, v * length), (half_w, v * length)))

        tip_pos = origin + fwd * length + upv * (length * (-droop))
        tip_idx = self.add_vert(tip_pos)
        uv0_tip = (0.5, 1.0)
        uv2_tip = (0.0, length)

        # Base triangles.
        il0, im0, ir0 = rows_idx[0]
        u0l, u0m, u0r = rows_uv0[0]
        l0l, l0m, l0r = rows_uv2[0]
        self.add_tri(base_idx, im0, il0, (uv0_base, u0m, u0l), (uv2_base, l0m, l0l), mat_idx, iid)
        self.add_tri(base_idx, ir0, im0, (uv0_base, u0r, u0m), (uv2_base, l0r, l0m), mat_idx, iid)

        # Interior quads (left half and right half).
        for k in range(len(rows_idx) - 1):
            a_l, a_m, a_r = rows_idx[k]
            b_l, b_m, b_r = rows_idx[k + 1]
            ua_l, ua_m, ua_r = rows_uv0[k]
            ub_l, ub_m, ub_r = rows_uv0[k + 1]
            la_l, la_m, la_r = rows_uv2[k]
            lb_l, lb_m, lb_r = rows_uv2[k + 1]
            self.add_quad(a_l, a_m, b_m, b_l, (ua_l, ua_m, ub_m, ub_l), (la_l, la_m, lb_m, lb_l), mat_idx, iid)
            self.add_quad(a_m, a_r, b_r, b_m, (ua_m, ua_r, ub_r, ub_m), (la_m, la_r, lb_r, lb_m), mat_idx, iid)

        # Tip triangles.
        iln, imn, irn = rows_idx[-1]
        unl, unm, unr = rows_uv0[-1]
        lnl, lnm, lnr = rows_uv2[-1]
        self.add_tri(iln, imn, tip_idx, (unl, unm, uv0_tip), (lnl, lnm, uv2_tip), mat_idx, iid)
        self.add_tri(imn, irn, tip_idx, (unm, unr, uv0_tip), (lnm, lnr, uv2_tip), mat_idx, iid)

    def _pack_uv2(self) -> tuple[dict[int, tuple[float, float, float]], int]:
        """Shelf-pack all metric UV2 islands into [0.015, 0.985]^2 with uniform density.

        Returns (island_transform_map, lightmap_size) where each transform is
        (offset_x, offset_y, scale) mapping local metric (u, v) -> final UV2.
        """
        # Gather bounding box and true world-to-UV area ratio per island.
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
            # Accumulate triangle areas to normalize per-island metric scale if needed.
            p0 = self.verts[vidxs[0]]
            q0 = uv2[0]
            for k in range(1, len(vidxs) - 1):
                p1, p2 = self.verts[vidxs[k]], self.verts[vidxs[k + 1]]
                q1, q2 = uv2[k], uv2[k + 1]
                island_world_area[iid] += 0.5 * (p1 - p0).cross(p2 - p0).length
                island_uv_area[iid] += 0.5 * abs((q1[0] - q0[0]) * (q2[1] - q0[1]) - (q1[1] - q0[1]) * (q2[0] - q0[0]))

        # Normalize each island's metric UV2 so its average UV area equals its exact 3D surface area!
        # This guarantees uniform texel density across every island of the object.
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

        # Sort tallest first for tight shelf packing.
        rects.sort(key=lambda item: (-item[2], -item[1]))

        # Find minimal square side S that fits all islands with generous padding.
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

        # Map [0, side]^2 into [0.015, 0.985]^2.
        pack_scale = 0.97 / side
        transforms: dict[int, tuple[float, float, float, float, float]] = {}
        # Store (min_u, min_v, norm_s * pack_scale, ox, oy)
        for iid, (px, py) in placed.items():
            min_u, min_v, _, _ = bounds[iid]
            s = island_norm_scale[iid] * pack_scale
            transforms[iid] = (min_u, min_v, s, 0.015 + px * pack_scale, 0.015 + py * pack_scale)

        # Pick lightmap_size so target density = lightmap_size * pack_scale sits near 128 texels/m
        # (well inside art/pipeline/lightmap_uv.py's required [32, 512] band).
        target_res = 128.0 / pack_scale
        # Try powers of 2 first; fall back to clamped exact integer if needed.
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
            for loop, u0, u2 in zip(f.loops, uv0, uv2):
                loop[uv0_layer].uv = (u0[0], u0[1])
                lu = ox + (u2[0] - min_u) * s
                lv = oy + (u2[1] - min_v) * s
                loop[uv2_layer].uv = (max(0.001, min(0.999, lu)), max(0.001, min(0.999, lv)))

        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(mesh)
        bm.free()

        for mat in self.materials:
            mesh.materials.append(mat)
        mesh.uv_layers.active_index = 0
        mesh.update()

        obj = bpy.data.objects.new(self.name, mesh)
        obj.location = location
        obj["lightmap_size"] = lm_size
        bpy.context.scene.collection.objects.link(obj)
        return obj


# ---------------------------------------------------------------------------
# Spherified-cube rock builder (ZERO poles, 6 clean non-overlapping UV2 charts)
# ---------------------------------------------------------------------------

def build_spherified_rock(
    builder: ChartMeshBuilder,
    mat_idx: int,
    seg: int,
    scale: Vector,
    deform_fn,
    uv_scale: float = 0.35,
) -> None:
    """Create a closed smooth organic rock from a 6-face subdivided cube-sphere."""
    # Six faces of [-1, 1]^3 with outward winding.
    cube_faces = [
        (Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))),   # +X
        (Vector((-1, 0, 0)), Vector((0, -1, 0)), Vector((0, 0, 1))), # -X
        (Vector((0, 1, 0)), Vector((-1, 0, 0)), Vector((0, 0, 1))),  # +Y
        (Vector((0, -1, 0)), Vector((1, 0, 0)), Vector((0, 0, 1))),  # -Y
        (Vector((0, 0, 1)), Vector((1, 0, 0)), Vector((0, 1, 0))),   # +Z
        (Vector((0, 0, -1)), Vector((1, 0, 0)), Vector((0, -1, 0))), # -Z
    ]

    # Deduplicate shared edge vertices by quantized cube-surface coordinates so
    # smooth normals cross the 6 chart seams seamlessly!
    vert_cache: dict[tuple[int, int, int], int] = {}

    def get_vertex(cube_p: Vector) -> tuple[int, Vector]:
        key = (round(cube_p.x * 10000), round(cube_p.y * 10000), round(cube_p.z * 10000))
        d = cube_p.normalized()
        p = deform_fn(d, scale)
        if key in vert_cache:
            return vert_cache[key], builder.verts[vert_cache[key]]
        idx = builder.add_vert(p)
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
                # Slightly tangent-warped cube mapping for more uniform quad areas.
                wu = math.tan(tu * math.pi * 0.25)
                wv = math.tan(tv * math.pi * 0.25)
                cp = normal_axis + u_axis * wu + v_axis * wv
                idx, p = get_vertex(cp)
                row_idx.append(idx)
                row_pts.append(p)
                # Metric triplanar-like UV0 aligned with each face's axes.
                row_uv0.append((p.dot(u_axis) * uv_scale, p.dot(v_axis) * uv_scale))
            grid_pts.append(row_pts)
            grid_uv0.append(row_uv0)
            grid_idx.append(row_idx)
        builder.add_grid(grid_pts, grid_uv0, mat_idx, flip=False, shared_indices=grid_idx)


# ---------------------------------------------------------------------------
# Materials (clean named placeholders; ZERO embedded textures)
# ---------------------------------------------------------------------------

def make_materials() -> dict[str, bpy.types.Material]:
    specs = {
        "mossy_rock":    ((0.14, 0.14, 0.13, 1.0), 0.84, 0.0),
        "jungle_ground": ((0.16, 0.13, 0.09, 1.0), 0.90, 0.0),
        "bark":          ((0.20, 0.15, 0.11, 1.0), 0.88, 0.0),
        "leaf_broad":    ((0.12, 0.29, 0.08, 1.0), 0.42, 0.0),
        "leaf_palm":     ((0.14, 0.32, 0.09, 1.0), 0.45, 0.0),
        "leaf_fern":     ((0.16, 0.36, 0.10, 1.0), 0.48, 0.0),
        "bamboo":        ((0.26, 0.34, 0.14, 1.0), 0.34, 0.0),
        "vine":          ((0.11, 0.26, 0.07, 1.0), 0.46, 0.0),
    }
    mats: dict[str, bpy.types.Material] = {}
    for name, (rgba, rough, metal) in specs.items():
        mat = bpy.data.materials.new(name=name)
        if mat.node_tree is None:
            mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            bsdf.inputs["Base Color"].default_value = rgba
            bsdf.inputs["Roughness"].default_value = rough
            bsdf.inputs["Metallic"].default_value = metal
        mats[name] = mat
    return mats


# ---------------------------------------------------------------------------
# 1. Sculpted Volcanic Basalt Cliffs & Waterfall Ledges
# ---------------------------------------------------------------------------

def build_cliff_main(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Wide sculpted dark stratified basalt waterfall amphitheatre (~28m wide, 16.5m tall)."""
    b = ChartMeshBuilder("SM_CliffMain", [mats["mossy_rock"]])

    # Closed spherified basalt massif sculpted into a wide concave waterfall cliff face.
    # Blender -Y faces Godot +Z directly toward the pavilion.
    seg = 30  # 10,800 tris — crisp stratified volcanic basalt fracture steps!
    scale = Vector((14.6, 5.4, 8.8))

    def deform(d: Vector, sc: Vector) -> Vector:
        x = d.x * sc.x
        y = d.y * sc.y
        z = (d.z * 0.5 + 0.5) * (sc.z * 2.0) - 0.8

        h_frac = max(0.0, min(1.0, z / 16.0))
        x *= 1.06 - 0.10 * h_frac
        if d.z > 0.32:
            z -= (d.z - 0.32) * 2.8

        # Crescent canyon curve: flanks sweep forward (-Y), center recesses (+Y).
        flank = (x / 14.0) ** 2
        y -= 3.2 * flank

        # Asymmetric dual-waterfall notches carved into the front face:
        # Fuller main chute around x = +1.4m, thinner side chute around x = -3.8m,
        # separated by a craggy mossy basalt buttress at x = -1.3m!
        front_mask = max(0.0, min(1.0, (-d.y + 0.25) / 0.85))
        main_chute = math.exp(-((x - 1.45) / 2.65) ** 2)
        side_chute = math.exp(-((x + 3.85) / 1.35) ** 2)
        center_crag = math.exp(-((x + 1.35) / 1.80) ** 2)

        y += front_mask * (2.35 * main_chute + 1.55 * side_chute)
        # Smooth grounded undercut shadow recess along the lower face (blending solidly into the
        # plunge-pool floor so NO detached lower rock lobe ever pinches out in shadow!).
        undercut = (1.0 - max(0.0, min(1.0, (h_frac - 0.08) / 0.32))) * (0.45 + 0.55 * math.tanh(-(x - 2.5) * 0.22))
        y += front_mask * 1.45 * undercut
        # Keep the central crag solidly continuous from top lip all the way down into the pool!
        y -= front_mask * 1.55 * center_crag * (0.72 + 0.28 * math.sin(h_frac * math.pi))

        # Asymmetric rocky crest notches where the water pours smoothly over the lip.
        top_mask = max(0.0, (h_frac - 0.70) / 0.30)
        z -= top_mask * (1.85 * main_chute + 1.25 * side_chute)
        z += top_mask * (0.75 * math.sin(x * 0.22 + 0.7) + 0.65 * fbm3(x * 0.18, 1.3, 2.7, 3))

        # Crisp stepped horizontal volcanic basalt strata + vertical fracture joints!
        strata_h = z + 0.06 * x + 0.55 * fbm3(x * 0.18, y * 0.18, z * 0.10, 2)
        # Terraced step wave (sharp ledges, flat vertical rock faces).
        s_wave = math.sin(strata_h * 1.95) + 0.52 * math.sin(strata_h * 4.1 + 0.9)
        strata_ledge = math.tanh(s_wave * 2.2) * 0.58

        # Angular ridged basalt fractures & block joints (crisp rock, never smooth dough!).
        fracture = (ridged3(x * 0.44 + 3.1, y * 0.32, z * 0.14 + 1.7, 3) - 0.55) * 1.15
        macro_rock = fbm3(x * 0.14 + 5.2, y * 0.16 + 2.1, z * 0.15 - 1.4, 4)
        crag_detail = (ridged3(x * 0.85 - 4.0, y * 0.85 + 7.0, z * 0.72 + 2.3, 3) - 0.5) * 0.48

        disp_dir = Vector((d.x * 0.55, d.y * 1.15, d.z * 0.28))
        if disp_dir.length > 1e-4:
            disp_dir.normalize()
        disp = 1.25 * macro_rock + strata_ledge + fracture + crag_detail
        p = Vector((x, y, z)) + disp_dir * disp
        # Keep base seated firmly and smoothly below water level without pinching inward.
        if p.z < 0.8:
            p.y = max(p.y, y - 0.6)
        if p.z < -1.2:
            p.z = -1.2 + (p.z + 1.2) * 0.25
        return p

    build_spherified_rock(b, 0, seg, scale, deform, uv_scale=0.22)
    return b.build_object(Vector((0, 0, 0)))


def build_cliff_buttress(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Tall angular stratified volcanic cliff outcrop with crisp basalt shelves."""
    b = ChartMeshBuilder("SM_CliffButtress", [mats["mossy_rock"]])
    seg = 20  # 4,800 tris
    scale = Vector((5.2, 4.4, 7.8))

    def deform(d: Vector, sc: Vector) -> Vector:
        x = d.x * sc.x
        y = d.y * sc.y
        z = (d.z * 0.5 + 0.5) * (sc.z * 2.0) - 0.6
        h_frac = max(0.0, min(1.0, z / 15.0))
        # Broad grounded base tapering into stepped fractured cliff shoulders (no peanut bulges!).
        taper = 1.14 - 0.26 * (h_frac ** 1.15)
        x = x * taper + 0.45 * math.sin(h_frac * 1.6 + 0.4)
        y = y * taper - 0.35 * math.cos(h_frac * 1.4)

        # Crisp horizontal volcanic rock strata + vertical fracture planes.
        strata_h = z + 0.11 * x + 0.45 * fbm3(x * 0.2, y * 0.2, z * 0.12, 2)
        strata = math.tanh((math.sin(strata_h * 1.85) + 0.45 * math.sin(strata_h * 3.9)) * 2.0) * 0.48
        macro = fbm3(x * 0.20 + 11.4, y * 0.20 - 3.2, z * 0.18 + 4.1, 4)
        cracks = (ridged3(x * 0.46 - 2.1, y * 0.46 + 6.4, z * 0.22, 3) - 0.52) * 0.95
        crags = (ridged3(x * 0.95 + 1.3, y * 0.95 - 4.7, z * 0.85, 2) - 0.5) * 0.36

        p = Vector((x, y, z)) + d * (0.95 * macro + cracks + strata + crags)
        return p

    build_spherified_rock(b, 0, seg, scale, deform, uv_scale=0.25)
    return b.build_object(Vector((22.0, 0, 0)))


def build_waterfall_ledge(
    name: str,
    mats: dict[str, bpy.types.Material],
    scale: Vector,
    seed: float,
    tilt_x: float,
    loc: Vector,
) -> bpy.types.Object:
    """Distinctly asymmetric craggy stratified wet basalt rock shelf."""
    b = ChartMeshBuilder(name, [mats["mossy_rock"]])
    seg = 16  # 3,072 tris

    def deform(d: Vector, sc: Vector) -> Vector:
        x = d.x * sc.x
        y = d.y * sc.y
        z = d.z * sc.z
        # Flat-topped blocky basalt shelf with fractured vertical face.
        if d.z > 0.18:
            z = sc.z * (0.18 + (d.z - 0.18) * 0.32)
        z += tilt_x * x + 0.28 * math.sin(x * 0.72 + seed)
        if d.y < 0.0 and d.z < 0.12:
            y += 0.45 * (-d.y) * (0.12 - d.z)
        strata = math.tanh(math.sin((z + 0.16 * x + seed) * 2.8) * 2.1) * 0.24
        macro = fbm3(x * 0.34 + seed, y * 0.34 - seed * 0.7, z * 0.36 + 1.9, 4)
        cracks = (ridged3(x * 0.72 - seed, y * 0.72 + 2.1, z * 0.58, 3) - 0.5) * 0.42
        p = Vector((x, y, z)) + d * (0.48 * macro + cracks + strata)
        return p

    build_spherified_rock(b, 0, seg, scale, deform, uv_scale=0.35)
    return b.build_object(loc)


def build_boulder(
    name: str,
    mats: dict[str, bpy.types.Material],
    scale: Vector,
    seg: int,
    seed: float,
    loc: Vector,
) -> bpy.types.Object:
    """Smooth river-worn rounded volcanic boulder with seated base & natural weathering."""
    b = ChartMeshBuilder(name, [mats["mossy_rock"]])

    def deform(d: Vector, sc: Vector) -> Vector:
        x = d.x * sc.x
        y = d.y * sc.y
        z = d.z * sc.z
        # Broaden and gently flatten the seated underside so boulders nestle into soil/riverbed.
        if d.z < -0.25:
            z = sc.z * (-0.25 + (d.z + 0.25) * 0.55)
            flare = 1.0 + 0.12 * (-d.z - 0.25)
            x *= flare
            y *= flare
        # Asymmetric skew & river-worn facets.
        x += 0.18 * sc.x * math.sin(d.z * 2.1 + seed)
        y += 0.14 * sc.y * math.cos(d.x * 1.9 - seed)
        macro = fbm3(d.x * 1.6 + seed, d.y * 1.6 - seed * 0.5, d.z * 1.6 + 3.1, 4)
        ridge = ridged3(d.x * 2.4 - seed, d.y * 2.4 + 1.3, d.z * 2.4, 2) - 0.5
        amp = min(sc.x, sc.y, sc.z) * 0.24
        p = Vector((x, y, z)) + d * (amp * (macro + 0.38 * ridge))
        p.z += sc.z * 0.55  # Pivot near bottom third so placement sits cleanly on ground!
        return p

    build_spherified_rock(b, 0, seg, scale, deform, uv_scale=0.5)
    return b.build_object(loc)


# ---------------------------------------------------------------------------
# 2. High-Poly Individual-Leaf Tropical Flora (ZERO spheres/cones/blobs!)
# ---------------------------------------------------------------------------

def build_banana_palm(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Multi-stem banana clump with 9 broad arching split leaves & central midribs."""
    b = ChartMeshBuilder("SM_BananaPalm", [mats["bark"], mats["leaf_broad"]])
    rng = random.Random(7101)

    # 3 tightly grouped overlapping curved pseudostems (main + 2 offsets).
    stems = [
        (Vector((0.0, 0.0, 0.0)), Vector((0.06, -0.05, 2.05)), 0.16, 0.095, 5),
        (Vector((0.36, 0.22, 0.0)), Vector((0.52, 0.36, 1.55)), 0.125, 0.075, 3),
        (Vector((-0.34, 0.28, 0.0)), Vector((-0.50, 0.44, 1.30)), 0.115, 0.070, 2),
    ]

    leaf_anchors: list[tuple[Vector, float, float, float, float]] = []
    # (anchor_pos, azimuth, pitch_up_rad, length, max_width)
    golden = 2.3999632
    for s_idx, (base, top, r0, r1, n_leaves) in enumerate(stems):
        mid = base.lerp(top, 0.5) + Vector((rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06), 0.0))
        path = []
        radii = []
        for k in range(8):
            t = k / 7.0
            p = ((1 - t) ** 2) * base + 2 * (1 - t) * t * mid + (t ** 2) * top
            path.append(p)
            radii.append(r0 * (1.0 - t) + r1 * t + (0.03 * (1.0 - t) ** 2))
        b.add_tube(path, radii, sides=10, mat_idx=0, ring_bumps=0.05, ring_freq=9.0, seed_offset=s_idx * 2.1)

        for l_idx in range(n_leaves):
            az = s_idx * 1.95 + l_idx * golden + rng.uniform(-0.22, 0.22)
            tier = l_idx / max(1, n_leaves - 1)
            anchor = path[-2].lerp(path[-1], 0.35 + 0.65 * tier)
            pitch = math.radians(22.0 + 36.0 * tier + rng.uniform(-5.0, 5.0))
            length = (1.85 + 0.65 * (1.0 - 0.3 * tier)) * (1.0 if s_idx == 0 else 0.82)
            width = (0.58 + 0.18 * rng.random()) * (1.0 if s_idx == 0 else 0.85)
            leaf_anchors.append((anchor, az, pitch, length, width))

    # Sculpt every broad arching banana leaf with curved petiole, raised midrib, and physical wind tears!
    for l_i, (anchor, az, pitch, length, max_w) in enumerate(leaf_anchors):
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))
        petiole_len = length * 0.26
        blade_len = length * 0.74
        bank = rng.uniform(-0.22, 0.22)

        # Curved petiole + continuing midrib spine.
        pet_pts: list[Vector] = []
        pet_r: list[float] = []
        for k in range(6):
            t = k / 5.0
            p = anchor + out * (petiole_len * t) + Vector((0, 0, petiole_len * math.sin(pitch) * t + 0.12 * t * (1 - t)))
            pet_pts.append(p)
            pet_r.append(0.034 * (1 - t) + 0.018 * t)
        b.add_tube(pet_pts, pet_r, sides=6, mat_idx=1, cap_top=False)

        blade_start = pet_pts[-1]
        # Build left & right blade halves separately with staggered natural wind-splits!
        n_rows = 20
        n_cols = 5  # across half-blade width
        droop = rng.uniform(0.42, 0.68)
        spine_up_init = math.sin(pitch) * 0.68

        # Spine curve samples for both halves.
        spine_pts: list[Vector] = []
        spine_rgt: list[Vector] = []
        spine_up: list[Vector] = []
        for r in range(n_rows + 1):
            v = r / n_rows
            horiz = blade_len * (v - 0.10 * v * v * v)
            vert = blade_len * (spine_up_init * v - droop * v * v)
            p = blade_start + out * horiz + Vector((0, 0, vert))
            spine_pts.append(p)

        for r in range(n_rows + 1):
            p_prev = spine_pts[max(0, r - 1)]
            p_next = spine_pts[min(n_rows, r + 1)]
            tang = (p_next - p_prev).normalized()
            v = r / n_rows
            tw = bank + 0.24 * math.sin(v * math.pi + l_i)
            r_vec = (side * math.cos(tw) + Vector((0, 0, 1)) * math.sin(tw))
            r_vec = (r_vec - tang * r_vec.dot(tang)).normalized()
            u_vec = tang.cross(r_vec).normalized()
            if u_vec.z < 0:
                u_vec = -u_vec
            spine_rgt.append(r_vec)
            spine_up.append(u_vec)

        # Midrib rib running along the blade.
        rib_radii = [max(0.005, 0.017 * (1.0 - (r / n_rows) ** 0.85)) for r in range(0, n_rows + 1, 2)]
        b.add_tube(spine_pts[::2], rib_radii, sides=5, mat_idx=1, cap_top=False)

        for hand in (-1, 1):
            # Choose 2-4 realistic wind-tear row locations on this half.
            split_rows = set()
            for candidate in (5, 9, 13, 16):
                if rng.random() < 0.62:
                    split_rows.add(candidate + (1 if hand > 0 and candidate < 16 else 0))

            # Build grid of points for this blade half.
            half_pts: list[list[Vector]] = []
            half_uv0: list[list[tuple[float, float]]] = []
            half_uv2: list[list[tuple[float, float]]] = []
            for r in range(n_rows + 1):
                v = r / n_rows
                # Broad rounded banana leaf profile: fast widening at base, broad middle, tapered apex.
                w_prof = math.sin(math.pi * (v ** 0.62))
                w_prof = max(0.06 if r in (0, n_rows) else 0.14, w_prof)
                half_w = 0.5 * max_w * w_prof

                row_p: list[Vector] = []
                row_u0: list[tuple[float, float]] = []
                row_u2: list[tuple[float, float]] = []
                for c in range(n_cols + 1):
                    u = c / n_cols
                    # Midrib V-trough camber curving down gracefully at outer edge.
                    camber_z = half_w * (0.24 * u - 0.34 * u * u)
                    ripple = 0.022 * math.sin(v * 19.0 + hand * 1.4 + l_i) * (u * u)
                    pos = (
                        spine_pts[r]
                        + spine_rgt[r] * (hand * u * half_w)
                        + spine_up[r] * (camber_z + ripple)
                    )
                    row_p.append(pos)
                    row_u0.append((0.5 + hand * 0.5 * u, v))
                    row_u2.append((u * 0.5 * max_w, v * blade_len))
                half_pts.append(row_p)
                half_uv0.append(row_u0)
                half_uv2.append(row_u2)

            # Emit quads, skipping outer columns at wind-tear rows so the leaf has genuine split gaps!
            iid = b.new_island()
            idxs = [[b.add_vert(half_pts[r][c]) for c in range(n_cols + 1)] for r in range(n_rows + 1)]
            for r in range(n_rows):
                tear = r in split_rows
                for c in range(n_cols):
                    if tear and c >= 1:
                        # Skip outer strip to create an organic wind-split notch!
                        continue
                    i00, i10 = idxs[r][c], idxs[r][c + 1]
                    i11, i01 = idxs[r + 1][c + 1], idxs[r + 1][c]
                    u00, u10 = half_uv0[r][c], half_uv0[r][c + 1]
                    u11, u01 = half_uv0[r + 1][c + 1], half_uv0[r + 1][c]
                    l00, l10 = half_uv2[r][c], half_uv2[r][c + 1]
                    l11, l01 = half_uv2[r + 1][c + 1], half_uv2[r + 1][c]
                    if hand > 0:
                        b.add_quad(i00, i10, i11, i01, (u00, u10, u11, u01), (l00, l10, l11, l01), 1, iid)
                    else:
                        b.add_quad(i00, i01, i11, i10, (u00, u01, u11, u10), (l00, l01, l11, l10), 1, iid)

    return b.build_object(Vector((-16.0, 12.0, 0)))


def build_jungle_palm(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Curved ringed coconut/areca palm with 14 arching pinnate fronds & individual leaflets."""
    b = ChartMeshBuilder("SM_JunglePalm", [mats["bark"], mats["leaf_palm"]])
    rng = random.Random(7102)

    # Graceful S-curving ringed trunk (~9.6m tall).
    n_trunk = 22
    trunk_pts: list[Vector] = []
    trunk_r: list[float] = []
    height = 9.4
    for i in range(n_trunk):
        t = i / (n_trunk - 1)
        lean_x = 1.35 * math.sin(t * math.pi * 0.72) + 0.25 * t
        lean_y = 0.45 * math.sin(t * math.pi * 1.15)
        z = t * height
        trunk_pts.append(Vector((lean_x, lean_y, z)))
        # Flared root collar tapering to slender neck.
        r = 0.145 + 0.16 * ((1.0 - t) ** 2.6) + 0.04 * (1.0 - t)
        trunk_r.append(r)

    b.add_tube(trunk_pts, trunk_r, sides=12, mat_idx=0, ring_bumps=0.075, ring_freq=18.0, cap_top=False)

    # Smooth green crownshaft at top of trunk.
    crown_base = trunk_pts[-2]
    crown_top = trunk_pts[-1] + Vector((0.06, 0.02, 0.72))
    cs_pts = [crown_base.lerp(crown_top, k / 4.0) for k in range(5)]
    cs_r = [0.16, 0.185, 0.195, 0.165, 0.11]
    b.add_tube(cs_pts, cs_r, sides=10, mat_idx=1, cap_top=True)

    # 14 gracefully arching pinnate fronds in 3 natural phyllotactic tiers!
    golden = 2.3999632
    n_fronds = 14
    for f_idx in range(n_fronds):
        tier = f_idx / (n_fronds - 1)  # 0 = lower drooping, 1 = upper upright
        az = f_idx * golden + rng.uniform(-0.14, 0.14)
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))

        origin = crown_top - Vector((0, 0, 0.35 * (1.0 - tier))) + out * 0.08
        frond_len = rng.uniform(3.2, 4.1) * (0.86 + 0.22 * (1.0 - abs(tier - 0.45)))
        init_lift = 0.22 + 0.92 * tier
        arch_droop = 0.78 - 0.34 * tier

        # Rachis spine (7 segments).
        n_rach = 9
        rach_pts: list[Vector] = []
        rach_r: list[float] = []
        for k in range(n_rach):
            t = k / (n_rach - 1)
            horiz = frond_len * (t - 0.06 * t * t * t)
            vert = frond_len * (init_lift * t - arch_droop * (t ** 1.85))
            sway = side * (0.14 * math.sin(t * math.pi) * rng.uniform(-1, 1) if k == 0 else 0.0)
            rach_pts.append(origin + out * horiz + Vector((0, 0, vert)) + sway)
            rach_r.append(max(0.008, 0.036 * (1.0 - 0.78 * t)))
        b.add_tube(rach_pts, rach_r, sides=4, mat_idx=1, cap_top=False)

        # Individual angled drooping leaflets along both sides of the rachis!
        n_pairs = 21
        for p_idx in range(n_pairs):
            t = 0.14 + 0.84 * (p_idx / max(1, n_pairs - 1))
            # Interpolate position & tangent along rachis.
            ft = t * (n_rach - 1)
            i0 = min(n_rach - 2, int(ft))
            frac = ft - i0
            p_on = rach_pts[i0].lerp(rach_pts[i0 + 1], frac)
            tang = (rach_pts[i0 + 1] - rach_pts[i0]).normalized()
            r_side = tang.cross(Vector((0, 0, 1)))
            r_side = r_side.normalized() if r_side.length > 1e-4 else side
            u_local = r_side.cross(tang).normalized()

            # Smooth tapered frond silhouette envelope.
            env = math.sin(math.pi * ((t - 0.10) / 0.92))
            env = max(0.24, env)
            leaflet_len = (0.76 + 0.18 * rng.random()) * env * (frond_len / 3.6)
            leaflet_w = 0.092 * (0.65 + 0.45 * env)

            for hand in (-1, 1):
                # Angle leaflet forward along rachis and slightly upward V-angle, then droop!
                dir_l = (r_side * (hand * 0.78) + tang * 0.56 + u_local * (0.28 - 0.18 * t)).normalized()
                # Cross axis perpendicular to leaflet direction.
                l_right = dir_l.cross(Vector((0, 0, 1)))
                l_right = l_right.normalized() if l_right.length > 1e-4 else tang
                l_up = l_right.cross(dir_l).normalized()
                # 3-segment gracefully arching V-folded leaflet (8 tris each -> smooth curved droop!).
                b.add_leaf_blade(
                    origin=p_on,
                    forward=dir_l,
                    right=l_right,
                    up=l_up,
                    length=leaflet_len,
                    max_width=leaflet_w,
                    droop=rng.uniform(0.42, 0.65),
                    camber=0.14,
                    twist=hand * rng.uniform(0.15, 0.35),
                    mat_idx=1,
                    segs_len=3,
                    profile_power=0.72,
                    midrib_fold=True,
                )

    return b.build_object(Vector((-8.0, 12.0, 0)))


def build_rainforest_tree(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Buttress-rooted canopy tree with crooked boughs & individual sculpted leaf sprays."""
    b = ChartMeshBuilder("SM_RainforestTree", [mats["bark"], mats["leaf_broad"]])
    rng = random.Random(7103)

    # Tall gnarled trunk (~10.5m high).
    trunk_pts = [
        Vector((0.0, 0.0, -0.35)),
        Vector((0.06, -0.04, 0.9)),
        Vector((0.18, 0.08, 2.4)),
        Vector((0.08, 0.22, 4.1)),
        Vector((-0.14, 0.16, 5.8)),
        Vector((-0.05, -0.06, 7.4)),
        Vector((0.12, 0.04, 8.9)),
        Vector((0.04, -0.08, 10.2)),
    ]
    trunk_r = [0.68, 0.50, 0.38, 0.34, 0.30, 0.26, 0.20, 0.12]
    b.add_tube(trunk_pts, trunk_r, sides=12, mat_idx=0, ridge_amp=0.14, ridge_freq=5.0, cap_top=True)

    # 5 dramatic sweeping buttress roots flaring into the rainforest floor!
    for i in range(5):
        az = i * (2.0 * math.pi / 5.0) + rng.uniform(-0.22, 0.22)
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))
        reach = rng.uniform(1.65, 2.35)
        start_z = rng.uniform(1.85, 2.65)
        r_pts = [
            Vector((0, 0, start_z)) + out * 0.22,
            Vector((0, 0, start_z * 0.58)) + out * (reach * 0.36) + side * rng.uniform(-0.14, 0.14),
            Vector((0, 0, start_z * 0.22)) + out * (reach * 0.72) + side * rng.uniform(-0.18, 0.18),
            Vector((0, 0, -0.25)) + out * reach,
        ]
        r_rad = [0.22, 0.20, 0.15, 0.07]
        b.add_tube(r_pts, r_rad, sides=7, mat_idx=0, ridge_amp=0.10, cap_top=False)

    # 9 primary ascending/spreading crooked boughs (starting lower for fuller rainforest wall!).
    spray_tips: list[tuple[Vector, Vector, float]] = []  # (center, outward_dir, leaf_scale)
    bough_specs = [
        (3, 0.7, 3.6, 1.4, 0.19),
        (3, 3.8, 3.8, 1.5, 0.19),
        (4, 2.2, 4.1, 1.9, 0.18),
        (4, 5.2, 3.9, 2.0, 0.18),
        (5, 1.2, 3.7, 2.6, 0.16),
        (5, 4.3, 3.8, 2.5, 0.16),
        (6, 3.1, 3.4, 2.6, 0.15),
        (6, 5.8, 3.6, 2.4, 0.15),
        (7, 0.8, 2.4, 2.2, 0.12),
    ]

    for idx_t, az, span, rise, r_start in bough_specs:
        start = trunk_pts[idx_t]
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))
        p1 = start + out * (span * 0.35) + side * rng.uniform(-0.4, 0.4) + Vector((0, 0, rise * 0.45))
        p2 = start + out * (span * 0.72) + side * rng.uniform(-0.5, 0.5) + Vector((0, 0, rise * 0.82))
        p3 = start + out * span + Vector((0, 0, rise))
        b.add_tube([start, p1, p2, p3], [r_start, r_start * 0.74, r_start * 0.48, 0.045], sides=7, mat_idx=0, cap_top=True)
        spray_tips.append((p3, (p3 - p2).normalized(), 1.05))

        # 3 secondary sub-branches per primary bough.
        for sub_i in range(3):
            base_pt = p1 if sub_i == 0 else p2
            sub_az = az + (sub_i - 1) * 0.85 + rng.uniform(-0.25, 0.25)
            sub_out = Vector((math.cos(sub_az), math.sin(sub_az), 0.0))
            sub_span = rng.uniform(1.4, 2.4)
            sub_rise = rng.uniform(0.55, 1.55)
            sp1 = base_pt + sub_out * (sub_span * 0.52) + Vector((0, 0, sub_rise * 0.58))
            sp2 = base_pt + sub_out * sub_span + Vector((0, 0, sub_rise))
            b.add_tube([base_pt, sp1, sp2], [r_start * 0.45, r_start * 0.28, 0.025], sides=5, mat_idx=0, cap_top=True)
            spray_tips.append((sp2, (sp2 - sp1).normalized(), rng.uniform(0.88, 1.15)))
            spray_tips.append((sp1 + Vector((0, 0, 0.35)), (sub_out + Vector((0, 0, 0.6))).normalized(), 0.85))

    # Add central crown crest sprays so canopy silhouette is lush and layered from every angle.
    crown_apex = trunk_pts[-1] + Vector((0, 0, 1.35))
    for k in range(7):
        az = k * (2.0 * math.pi / 7.0) + 0.3
        c_pos = crown_apex + Vector((math.cos(az) * 1.45, math.sin(az) * 1.45, rng.uniform(-0.3, 0.7)))
        spray_tips.append((c_pos, Vector((math.cos(az) * 0.6, math.sin(az) * 0.6, 0.8)).normalized(), 1.05))
    spray_tips.append((crown_apex + Vector((0, 0, 0.95)), Vector((0, 0, 1)), 1.0))

    # At EVERY branch tip, grow a lush radiating layered spray of individual pointed tropical leaves!
    # 57 sprays * 22 leaves = ~1,254 sculpted curved 3D tropical leaves (8 tris each = ~10,032 tris)!
    golden = 2.3999632
    for s_i, (center, out_dir, l_scale) in enumerate(spray_tips):
        n_leaves = 22
        for l_i in range(n_leaves):
            az = s_i * 1.7 + l_i * golden + rng.uniform(-0.2, 0.2)
            # Layered dome-fan spray: inner leaves pitch upward, outer leaves fan horizontally/droop.
            layer_t = l_i / (n_leaves - 1)
            pitch = rng.uniform(-0.30, 0.62) + 0.24 * (1.0 - layer_t)
            radial = Vector((math.cos(az), math.sin(az), 0.0))
            fwd = (radial * math.cos(pitch) + Vector((0, 0, math.sin(pitch))) + out_dir * 0.18).normalized()
            rgt = fwd.cross(Vector((0, 0, 1)))
            rgt = rgt.normalized() if rgt.length > 1e-4 else Vector((1, 0, 0))
            upv = rgt.cross(fwd).normalized()

            jitter = radial * rng.uniform(0.05, 0.85) + Vector((0, 0, rng.uniform(-0.38, 0.48)))
            leaf_len = rng.uniform(0.68, 1.12) * l_scale
            leaf_w = leaf_len * rng.uniform(0.38, 0.50)
            b.add_leaf_blade(
                origin=center + jitter,
                forward=fwd,
                right=rgt,
                up=upv,
                length=leaf_len,
                max_width=leaf_w,
                droop=rng.uniform(0.24, 0.48),
                camber=rng.uniform(0.12, 0.24),
                twist=rng.uniform(-0.40, 0.40),
                mat_idx=1,
                segs_len=3,
                profile_power=0.68,
                midrib_fold=True,
            )

    return b.build_object(Vector((2.0, 14.0, 0)))


def build_tree_fern(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Lush rosette of 12 finely arched serrated tropical fern fronds with curved stems."""
    b = ChartMeshBuilder("SM_TreeFern", [mats["bark"], mats["leaf_fern"]])
    rng = random.Random(7104)

    # Short fibrous dark tree-fern trunk (~1.15m tall, matches the tall tree fern in the reference!).
    t_pts = [
        Vector((0.0, 0.0, -0.15)),
        Vector((0.04, 0.02, 0.35)),
        Vector((0.09, -0.03, 0.85)),
        Vector((0.06, -0.05, 1.25)),
    ]
    b.add_tube(t_pts, [0.22, 0.17, 0.15, 0.13], sides=9, mat_idx=0, ridge_amp=0.14, ridge_freq=7.0, cap_top=True)

    crown = t_pts[-1]
    golden = 2.3999632
    n_fronds = 12
    for f_idx in range(n_fronds):
        tier = f_idx / (n_fronds - 1)  # 0 = lower wide arching, 1 = inner upright young fronds
        az = f_idx * golden + rng.uniform(-0.12, 0.12)
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))

        frond_len = rng.uniform(1.65, 2.35) * (1.0 - 0.22 * tier)
        lift = 0.34 + 0.72 * tier
        droop = 0.62 - 0.25 * tier

        n_rach = 8
        rach_pts: list[Vector] = []
        rach_r: list[float] = []
        for k in range(n_rach):
            t = k / (n_rach - 1)
            p = crown + out * (frond_len * t) + Vector((0, 0, frond_len * (lift * t - droop * (t ** 1.8))))
            rach_pts.append(p)
            rach_r.append(max(0.005, 0.024 * (1.0 - 0.78 * t)))
        b.add_tube(rach_pts, rach_r, sides=4, mat_idx=1, cap_top=False)

        # 16 pairs of individual tapered serrated fern pinnae per frond!
        n_pairs = 16
        for p_idx in range(n_pairs):
            t = 0.16 + 0.81 * (p_idx / max(1, n_pairs - 1))
            ft = t * (n_rach - 1)
            i0 = min(n_rach - 2, int(ft))
            frac = ft - i0
            p_on = rach_pts[i0].lerp(rach_pts[i0 + 1], frac)
            tang = (rach_pts[i0 + 1] - rach_pts[i0]).normalized()
            r_side = tang.cross(Vector((0, 0, 1)))
            r_side = r_side.normalized() if r_side.length > 1e-4 else side
            u_local = r_side.cross(tang).normalized()

            env = math.sin(math.pi * ((t - 0.10) / 0.92))
            env = max(0.20, env)
            pinna_len = (0.50 + 0.10 * rng.random()) * env * (frond_len / 2.0)
            pinna_w = 0.125 * (0.55 + 0.45 * env)

            for hand in (-1, 1):
                dir_p = (r_side * (hand * 0.86) + tang * 0.44 + u_local * 0.14).normalized()
                p_right = dir_p.cross(Vector((0, 0, 1)))
                p_right = p_right.normalized() if p_right.length > 1e-4 else tang
                p_up = p_right.cross(dir_p).normalized()
                b.add_leaf_blade(
                    origin=p_on,
                    forward=dir_p,
                    right=p_right,
                    up=p_up,
                    length=pinna_len,
                    max_width=pinna_w,
                    droop=rng.uniform(0.18, 0.36),
                    camber=0.14,
                    twist=hand * 0.14,
                    mat_idx=1,
                    segs_len=3,
                    profile_power=0.62,
                    midrib_fold=True,
                )

    return b.build_object(Vector((12.0, 12.0, 0)))


def build_bamboo_clump(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Cluster of 8 tall segmented curved bamboo culms with delicate angled leaf sprays."""
    b = ChartMeshBuilder("SM_BambooClump", [mats["bamboo"], mats["leaf_fern"]])
    rng = random.Random(7105)

    n_culms = 8
    for c_idx in range(n_culms):
        az = c_idx * (2.0 * math.pi / n_culms) + rng.uniform(-0.28, 0.28)
        base_r = rng.uniform(0.12, 0.52) if c_idx > 0 else 0.0
        base = Vector((math.cos(az) * base_r, math.sin(az) * base_r, -0.2))
        out = Vector((math.cos(az), math.sin(az), 0.0))
        side = Vector((-math.sin(az), math.cos(az), 0.0))

        culm_h = rng.uniform(6.4, 10.6)
        arch_out = rng.uniform(1.1, 2.5)
        r_base = rng.uniform(0.042, 0.062)

        n_pts = 14
        pts: list[Vector] = []
        radii: list[float] = []
        for k in range(n_pts):
            t = k / (n_pts - 1)
            p = base + out * (arch_out * (t ** 1.85)) + side * (0.22 * math.sin(t * 3.1 + c_idx)) + Vector((0, 0, culm_h * (t - 0.05 * t * t * t)))
            pts.append(p)
            radii.append(max(0.012, r_base * (1.0 - 0.72 * t)))

        # Raised segmented bamboo nodes via ring_bumps.
        b.add_tube(pts, radii, sides=7, mat_idx=0, ring_bumps=0.14, ring_freq=11.0, seed_offset=c_idx * 1.7, cap_top=True)

        # Delicate angled bamboo leaf sprays along the upper 45% of each culm!
        for node_i in range(7, n_pts):
            node_pos = pts[node_i]
            n_sprays = 2 if node_i < n_pts - 1 else 3
            for s_i in range(n_sprays):
                s_az = az + (s_i - 0.5) * 1.6 + node_i * 1.1 + rng.uniform(-0.3, 0.3)
                s_out = Vector((math.cos(s_az), math.sin(s_az), 0.0))
                twig_end = node_pos + s_out * rng.uniform(0.45, 0.85) + Vector((0, 0, rng.uniform(0.05, 0.35)))
                b.add_tube([node_pos, twig_end], [0.009, 0.004], sides=4, mat_idx=0, cap_top=False)

                # Fan of 5 slender lanceolate bamboo leaves per twig.
                for l_i in range(5):
                    fan = (l_i - 2.0) * 0.42
                    l_az = s_az + fan
                    l_dir = (Vector((math.cos(l_az), math.sin(l_az), rng.uniform(-0.28, 0.18)))).normalized()
                    l_rgt = l_dir.cross(Vector((0, 0, 1)))
                    l_rgt = l_rgt.normalized() if l_rgt.length > 1e-4 else side
                    l_up = l_rgt.cross(l_dir).normalized()
                    origin_l = node_pos.lerp(twig_end, 0.45 + 0.55 * (l_i / 4.0))
                    b.add_leaf_blade(
                        origin=origin_l,
                        forward=l_dir,
                        right=l_rgt,
                        up=l_up,
                        length=rng.uniform(0.32, 0.50),
                        max_width=rng.uniform(0.068, 0.095),
                        droop=rng.uniform(0.28, 0.52),
                        camber=0.08,
                        twist=rng.uniform(-0.25, 0.25),
                        mat_idx=1,
                        segs_len=2,
                        profile_power=0.75,
                        midrib_fold=False,
                    )

    return b.build_object(Vector((20.0, 12.0, 0)))


def build_hanging_vine(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    """Organic draping liana vine curtain with trailing heart/lanceolate leaves."""
    b = ChartMeshBuilder("SM_HangingVine", [mats["vine"]])
    rng = random.Random(7106)

    # 7 staggered organic tendrils hanging down 2.8m..7.4m (matching reference cliff vines!).
    n_strands = 7
    for s_idx in range(n_strands):
        x0 = -1.65 + (s_idx / (n_strands - 1)) * 3.30 + rng.uniform(-0.26, 0.26)
        y0 = rng.uniform(-0.22, 0.22)
        drop = rng.uniform(2.8, 7.4) if s_idx % 2 == 0 else rng.uniform(1.8, 4.8)
        n_pts = 13
        pts: list[Vector] = []
        radii: list[float] = []
        phase = rng.uniform(0, 6.28)
        for k in range(n_pts):
            t = k / (n_pts - 1)
            x = x0 + 0.11 * math.sin(t * 4.5 + phase)
            y = y0 + 0.09 * math.cos(t * 3.8 + phase * 0.7) - 0.12 * t
            z = -drop * t
            pts.append(Vector((x, y, z)))
            # Sturdy liana stems (28-52mm diameter) so leaves read clearly attached at pavilion distance.
            radii.append(max(0.014, 0.026 * (1.0 - 0.45 * t)))
        b.add_tube(pts, radii, sides=6, mat_idx=0, cap_top=False)

        # Delicate trailing heart/lanceolate leaves spaced naturally along each vine tendril.
        n_leaves = int(drop * 3.8)
        for l_i in range(n_leaves):
            t = 0.08 + 0.90 * (l_i / max(1, n_leaves - 1))
            ft = t * (n_pts - 1)
            i0 = min(n_pts - 2, int(ft))
            p_on = pts[i0].lerp(pts[i0 + 1], ft - i0)
            az = l_i * 2.4 + s_idx * 1.3 + rng.uniform(-0.4, 0.4)
            fwd = Vector((math.cos(az) * 0.72, math.sin(az) * 0.72, rng.uniform(-0.85, -0.35))).normalized()
            rgt = fwd.cross(Vector((0, 0, 1)))
            rgt = rgt.normalized() if rgt.length > 1e-4 else Vector((1, 0, 0))
            upv = rgt.cross(fwd).normalized()
            b.add_leaf_blade(
                origin=p_on,
                forward=fwd,
                right=rgt,
                up=upv,
                length=rng.uniform(0.18, 0.34),
                max_width=rng.uniform(0.12, 0.20),
                droop=rng.uniform(0.14, 0.28),
                camber=0.14,
                twist=rng.uniform(-0.4, 0.4),
                mat_idx=0,
                segs_len=2,
                profile_power=0.58,
                midrib_fold=True,
            )

    return b.build_object(Vector((28.0, 12.0, 6.0)))


# ---------------------------------------------------------------------------
# Main scene assembly
# ---------------------------------------------------------------------------

def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene["asset_class"] = "architecture"

    mats = make_materials()

    # Sculpted volcanic basalt cliffs, asymmetric waterfall ledges, and river boulders.
    build_cliff_main(mats)
    build_cliff_buttress(mats)
    build_waterfall_ledge(
        "SM_WaterfallLedgeA", mats,
        scale=Vector((3.8, 2.4, 1.9)), seed=1.37, tilt_x=-0.16, loc=Vector((-18.0, -8.0, 0)),
    )
    build_waterfall_ledge(
        "SM_WaterfallLedgeB", mats,
        scale=Vector((3.1, 2.0, 1.45)), seed=4.91, tilt_x=0.22, loc=Vector((-9.0, -8.0, 0)),
    )
    build_boulder(
        "SM_BoulderA", mats,
        scale=Vector((1.85, 1.45, 1.15)), seg=14, seed=2.45, loc=Vector((0.0, -8.0, 0)),
    )
    build_boulder(
        "SM_BoulderB", mats,
        scale=Vector((1.35, 1.05, 0.92)), seg=12, seed=6.82, loc=Vector((6.0, -8.0, 0)),
    )
    build_boulder(
        "SM_RiverStone", mats,
        scale=Vector((0.82, 0.64, 0.36)), seg=10, seed=9.17, loc=Vector((11.0, -8.0, 0)),
    )

    # High-poly individual-leaf tropical flora.
    build_banana_palm(mats)
    build_jungle_palm(mats)
    build_rainforest_tree(mats)
    build_tree_fern(mats)
    build_bamboo_clump(mats)
    build_hanging_vine(mats)

    # Print exact triangle breakdown.
    total_tris = 0
    for obj in sorted(scene.objects, key=lambda o: o.name):
        if obj.type != "MESH":
            continue
        obj.data.calc_loop_triangles()
        tris = len(obj.data.loop_triangles)
        total_tris += tris
        print(f"  {obj.name:22s}: {tris:6d} tris  (lightmap_size={obj.get('lightmap_size')})")
    print(f"TOTAL TRIS: {total_tris} (budget <= 80,000)")

    BLEND_OUT.parent.mkdir(parents=True, exist_ok=True)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_OUT))
    print(f"Saved {BLEND_OUT}")


if __name__ == "__main__":
    main()
