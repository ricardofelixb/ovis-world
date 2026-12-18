#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sample=art/samples/sample_desk.blend
exporter=art/pipeline/export_glb.py
for run in 1 2; do
    blender -b --factory-startup "$sample" --python-exit-code 1 -P "$exporter" -- --out "$tmp/$run.glb"
done
cmp "$tmp/1.glb" "$tmp/2.glb"
cmp "$tmp/1.json" "$tmp/2.json"
python3 - "$tmp" <<'PY'
import json, struct, sys
from pathlib import Path
root = Path(sys.argv[1])
stats = json.loads((root / '1.json').read_text())
assert stats['tris'] == 60 and stats['materials'] == 1, stats
data = (root / '1.glb').read_bytes()
size, = struct.unpack_from('<I', data, 12)
gltf = json.loads(data[20:20 + size])
assert any(n['name'] == 'COL_Desk' for n in gltf['nodes'])
mesh = next(m for m in gltf['meshes'] if m['name'] == 'SM_Desk')
assert {'TANGENT', 'TEXCOORD_1'} <= mesh['primitives'][0]['attributes'].keys()
PY
if blender -b "$sample" --python-expr 'import bpy; bpy.data.objects["SM_Desk"].name="BadName"' \
    -P "$exporter" -- --out "$tmp/bad.glb" >"$tmp/log" 2>&1; then
    echo 'Accepted an unnamed mesh' >&2; exit 1
fi
grep -F BadName "$tmp/log"
cp "$exporter" "$tmp/"
echo 0.0.0 > "$tmp/blender.version"
if blender -b "$sample" -P "$tmp/export_glb.py" -- --out "$tmp/bad.glb" >"$tmp/log" 2>&1; then
    echo 'Accepted the wrong Blender version' >&2; exit 1
fi
grep -F 0.0.0 "$tmp/log"

# Regenerating both outputs locally must not hide an outdated commit.
repo=$tmp/repo
git init -q "$repo"
mkdir -p "$repo/tools" "$repo/assets/samples"
mkdir "$repo/art"
cp -r art/pipeline art/samples "$repo/art/"
cp tools/export-all.sh "$repo/tools/"
cp assets/samples/sample_desk.json "$repo/assets/samples/"
printf 'stale' > "$repo/assets/samples/sample_desk.glb"
git -C "$repo" add assets
git -C "$repo" -c user.name=Test -c user.email=test@example.org commit -qm stale
cp assets/samples/sample_desk.glb "$repo/assets/samples/"
if "$repo/tools/export-all.sh" --check > "$tmp/log" 2>&1; then
    echo 'Accepted an outdated committed GLB' >&2; exit 1
fi
grep -F sample_desk.glb "$tmp/log"
