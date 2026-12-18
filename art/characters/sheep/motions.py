"""blender -b art/characters/sheep/sheep.blend --python-exit-code 1 -P art/characters/sheep/motions.py
Then run tools/godot.sh --headless --path game --script ../art/characters/sheep/pack_motions.gd
"""
from math import radians
from pathlib import Path
import json
import sys

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'pipeline'))
from export_glb import stats

rig = bpy.data.objects['SheepRig']
rig.animation_data_create()
bpy.context.scene.render.fps = 30


def pose(frame, breath=0, lean=0, turn=0, tilt=0, perk=0, left=0, right=0, sweep=0, nod=0, open_l=0):
    # Local Y is up, Z points towards the guest. Leave the seat and feet planted.
    rotations = {'spine.02': (lean, 0, tilt), 'spine.04': (-breath, turn * .35, 0),
                 'neck.02': (nod, turn * .65, -tilt * .5), 'ear.L.01': (0, 0, perk),
                 'ear.R.01': (0, 0, -perk * .84), 'ear.L.02': (0, 0, -.3 * perk),
                 'arm.L': (-left, open_l, 0), 'arm.R': (-right, sweep, 0),
                 'forearm.R': (-right * .32, 0, 0), 'fleece.02': (breath, 0, tilt)}
    for name, angles in rotations.items():
        bone = rig.pose.bones['DEF-' + name]
        bone.rotation_mode = 'XYZ'
        bone.rotation_euler = tuple(map(radians, angles))
        bone.keyframe_insert('rotation_euler', frame=frame)
    chest = rig.pose.bones['DEF-spine.03']
    chest.location.y = breath * .003
    chest.keyframe_insert('location', frame=frame)


def action(name, *keys):
    clip = bpy.data.actions.new(name)
    rig.animation_data.action = clip
    clip.use_fake_user = True
    for frame, values in keys:
        pose(frame, **values)


rest = (0, {})
action('sit', rest, (54, dict(breath=1.7, tilt=1.2)), (116, dict(tilt=-.6)),
       (164, dict(breath=1.2, tilt=-1.6, perk=3)), (228, {}))
for speed, beats in [('slow', 1), ('medium', 2), ('fast', 3)]:
    action('type_' + speed, *((i * 36 / (beats * 2), dict(lean=3, breath=.6 * (i % 2),
           left=4 * (i % 2), right=4 * (1 - i % 2), perk=beats)) for i in range(beats * 2 + 1)))
action('thinking', (0, dict(tilt=3)), (65, dict(breath=1.6, tilt=5, perk=6, nod=-5)), (132, dict(tilt=3)))
action('coffee', rest, (15, dict(left=3)), (36, dict(left=45, lean=4, nod=6)),
       (54, dict(left=48, lean=3, nod=-3, perk=4)), (78, dict(left=3)), (90, {}))
action('stretch', rest, (38, dict(breath=4, lean=-8, left=67, right=52, open_l=48, sweep=-48, perk=14)), (72, {}))
action('glance', rest, (26, dict(turn=25, nod=-7, perk=4)), (56, dict(turn=22)), (84, {}))
action('flag', rest, (12, dict(right=30, turn=-16, perk=11)), (24, dict(turn=-8, perk=5)))
action('wave', rest, (10, dict(right=61, sweep=-42, perk=12)),
       (19, dict(right=65, sweep=-26, tilt=3, perk=9)), (28, dict(right=61, sweep=-42, perk=5)), (42, {}))
action('patient', rest, (60, dict(tilt=-3, breath=1, perk=5)), (138, {}))
action('celebrate', rest, (7, dict(breath=-2, lean=5, perk=-7)),
       (17, dict(left=59, open_l=33, right=41, sweep=-32, breath=6, lean=-6, perk=26)),
       (29, dict(left=42, open_l=30, perk=6)), (45, {}))
action('nod', rest, (9, dict(nod=13, perk=-4)), (20, {}))
action('listen', rest, (7, dict(perk=29, tilt=3)), (26, dict(perk=22, tilt=4, breath=1)),
       (55, dict(perk=24, tilt=4)), (84, dict(perk=22, tilt=4, breath=1)))
action('speak', rest, (16, dict(breath=2, nod=4, perk=8)), (34, dict(tilt=2, nod=-2)), (54, {}))
action('still', rest, (30, {}))

bpy.ops.object.select_all(action='DESELECT')
rig.select_set(True)
# Keep a single skinned part so the glTF reader recognises bone channels, not empty nodes.
bpy.data.objects['SK_EyeLeft'].select_set(True)
path = Path('assets/characters/sheep/motions.glb').resolve()
path.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(filepath=str(path), use_selection=True, export_materials='NONE',
                          export_animation_mode='ACTIONS', export_anim_single_armature=True,
                          export_optimize_animation_keep_anim_armature=False)
path.with_suffix('.json').write_text(json.dumps(stats(path, 'mascot'), sort_keys=True, indent=2) + '\n')
