#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
reject() {
    local log
    if log=$(blender -b art/samples/sample_desk.blend --python-expr \
        "import bpy; mesh=bpy.data.objects['SM_Desk'].data; layer=mesh.uv_layers[1]; $2" \
        -P art/pipeline/lightmap_uv.py -- --check 2>&1); then
        echo "Lightmap check accepted $1" >&2; exit 1
    fi
    grep -F "SM_Desk: $1" <<<"$log"
}
log=$(blender -b art/samples/sample_desk.blend -P art/pipeline/lightmap_uv.py -- --check 2>&1)
if grep -F 'Not freed memory blocks' <<<"$log"; then exit 1; fi
reject 'missing UV2' 'mesh.uv_layers.remove(layer)'
reject 'overlapping UV2' 'exec("for i in range(4): layer.uv[i].vector=layer.uv[4+i].vector")'
reject 'UV2 density' 'exec("for corner in layer.uv: corner.vector *= 0.01")'
