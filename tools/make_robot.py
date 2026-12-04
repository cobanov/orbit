"""Builds orbit's bundled sample, a small robot with three looping clips, and writes it as a .glb.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python-exit-code 1 \
        -P tools/make_robot.py -- App/Samples/Robot.glb [--render <dir>]

Every part is a rounded primitive bound whole to one bone, so the robot moves like a jointed toy. With --render,
four frames of each clip are also drawn to <dir> to check the poses.
"""
import math
import sys

import bmesh
import bpy
from mathutils import Euler, Vector

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out = args[0] if args else "Robot.glb"
render_dir = args[args.index("--render") + 1] if "--render" in args else None

for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
scene = bpy.context.scene
scene.render.fps = 30


# Materials

def linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def material(name, rgb, roughness, metallic=0.0, glow=None):
    m = bpy.data.materials.new(name)
    bsdf = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*map(linear, rgb), 1)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if glow:
        bsdf.inputs["Emission Color"].default_value = (*map(linear, glow), 1)
        bsdf.inputs["Emission Strength"].default_value = 1.0
    m.diffuse_color = (*map(linear, rgb), 1)
    return m


PAINT = material("Paint", (0.87, 0.35, 0.11), 0.32)
SHELL = material("Shell", (0.93, 0.93, 0.91), 0.38)
JOINT = material("Joint", (0.17, 0.18, 0.20), 0.30, metallic=0.7)
VISOR = material("Visor", (0.03, 0.035, 0.045), 0.06)
EYES = material("Eyes", (0.60, 0.95, 1.00), 0.40, glow=(0.55, 0.93, 1.00))
CORE = material("Core", (1.00, 0.72, 0.30), 0.40, glow=(1.00, 0.62, 0.22))


# Parts: each is built in place, then bound to one bone

parts = []


def part(bm, bone, mat, bevel=0.0):
    me = bpy.data.meshes.new(bone)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    me.materials.append(mat)
    ob = bpy.data.objects.new(bone, me)
    scene.collection.objects.link(ob)
    if bevel:
        mod = ob.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 4
        mod.limit_method = "NONE"
        mod.harden_normals = True
    group = ob.vertex_groups.new(name=bone)
    group.add(list(range(len(me.vertices))), 1.0, "REPLACE")
    parts.append(ob)


def box(size, center, bone, mat, round_=0.25):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2])) + Vector(center)
    part(bm, bone, mat, bevel=min(size) * round_)


def ball(radius, center, bone, mat, scale=(1, 1, 1)):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=28, v_segments=14, radius=radius)
    for v in bm.verts:
        v.co = Vector((v.co.x * scale[0], v.co.y * scale[1], v.co.z * scale[2])) + Vector(center)
    part(bm, bone, mat)


def place(bm, a, b):
    a, b = Vector(a), Vector(b)
    turn = Vector((0, 0, 1)).rotation_difference((b - a).normalized())
    for v in bm.verts:
        v.co = turn @ v.co + (a + b) / 2


def capsule(radius, a, b, bone, mat):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=28, v_segments=14, radius=radius)
    half = (Vector(b) - Vector(a)).length / 2
    for v in bm.verts:
        if v.co.z > 1e-6:
            v.co.z += half
        elif v.co.z < -1e-6:
            v.co.z -= half
    place(bm, a, b)
    part(bm, bone, mat)


def disc(radius, a, b, bone, mat):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=36, radius1=radius, radius2=radius,
                          depth=(Vector(b) - Vector(a)).length)
    place(bm, a, b)
    part(bm, bone, mat, bevel=0.006)


# Body, from the ground up. The robot faces -Y (front in Blender, +Z in glTF); its left is +X.
for side, x in (("L", 1), ("R", -1)):
    box((0.15, 0.25, 0.08), (0.12 * x, -0.035, 0.04), f"foot.{side}", JOINT, round_=0.35)
    ball(0.05, (0.12 * x, 0, 0.11), f"foot.{side}", JOINT)
    capsule(0.058, (0.12 * x, 0, 0.14), (0.12 * x, 0, 0.31), f"shin.{side}", PAINT)
    ball(0.064, (0.12 * x, 0, 0.35), f"shin.{side}", JOINT)
    capsule(0.064, (0.12 * x, 0, 0.39), (0.12 * x, 0, 0.55), f"thigh.{side}", SHELL)
    ball(0.07, (0.12 * x, 0, 0.59), f"thigh.{side}", JOINT)

    ball(0.075, (0.30 * x, 0, 1.02), f"upperarm.{side}", JOINT)
    capsule(0.055, (0.31 * x, 0, 0.97), (0.31 * x, 0, 0.81), f"upperarm.{side}", SHELL)
    ball(0.055, (0.31 * x, 0, 0.77), f"forearm.{side}", JOINT)
    capsule(0.06, (0.31 * x, 0, 0.74), (0.31 * x, 0, 0.59), f"forearm.{side}", PAINT)
    ball(0.062, (0.31 * x, 0, 0.51), f"hand.{side}", JOINT, scale=(0.85, 1.0, 1.15))

    disc(0.065, (0.215 * x, 0, 1.29), (0.255 * x, 0, 1.29), "head", PAINT)
    ball(0.03, (0.085 * x, -0.198, 1.305), "head", EYES, scale=(1.0, 0.5, 1.35))

box((0.36, 0.22, 0.13), (0, 0, 0.645), "hips", PAINT)
disc(0.12, (0, 0, 0.70), (0, 0, 0.74), "spine", JOINT)
box((0.46, 0.30, 0.36), (0, 0, 0.90), "spine", PAINT)
box((0.32, 0.03, 0.21), (0, -0.152, 0.915), "spine", SHELL, round_=0.45)
disc(0.042, (0, -0.16, 0.925), (0, -0.182, 0.925), "spine", CORE)
disc(0.05, (0, 0, 1.07), (0, 0, 1.15), "neck", JOINT)
box((0.42, 0.34, 0.30), (0, 0, 1.29), "head", SHELL)
box((0.34, 0.04, 0.15), (0, -0.165, 1.30), "head", VISOR, round_=0.4)
disc(0.012, (0, 0, 1.43), (0, 0, 1.55), "antenna", JOINT)
ball(0.032, (0, 0, 1.57), "antenna", PAINT)


# One mesh: bake the bevels (keeping their hardened normals), then join

body = parts[0]
for ob in parts:
    deps = bpy.context.evaluated_depsgraph_get()
    baked = bpy.data.meshes.new_from_object(ob.evaluated_get(deps), preserve_all_data_layers=True, depsgraph=deps)
    ob.modifiers.clear()
    ob.data = baked
with bpy.context.temp_override(active_object=body, object=body, selected_objects=parts,
                               selected_editable_objects=parts):
    assert bpy.ops.object.join() == {"FINISHED"}
body.name = "Robot"
body.data.name = "Robot"


# Skeleton

arm = bpy.data.armatures.new("Rig")
rig = bpy.data.objects.new("Rig", arm)
scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active = rig
BONES = [
    ("hips", None, (0, 0, 0.59), (0, 0, 0.70)),
    ("spine", "hips", (0, 0, 0.70), (0, 0, 1.07)),
    ("neck", "spine", (0, 0, 1.07), (0, 0, 1.15)),
    ("head", "neck", (0, 0, 1.15), (0, 0, 1.43)),
    ("antenna", "head", (0, 0, 1.43), (0, 0, 1.57)),
]
for side, x in (("L", 1), ("R", -1)):
    BONES += [
        (f"upperarm.{side}", "spine", (0.30 * x, 0, 1.02), (0.31 * x, 0, 0.77)),
        (f"forearm.{side}", f"upperarm.{side}", (0.31 * x, 0, 0.77), (0.31 * x, 0, 0.55)),
        (f"hand.{side}", f"forearm.{side}", (0.31 * x, 0, 0.55), (0.31 * x, 0, 0.45)),
        (f"thigh.{side}", "hips", (0.12 * x, 0, 0.59), (0.12 * x, 0, 0.35)),
        (f"shin.{side}", f"thigh.{side}", (0.12 * x, 0, 0.35), (0.12 * x, 0, 0.11)),
        (f"foot.{side}", f"shin.{side}", (0.12 * x, 0, 0.11), (0.12 * x, -0.15, 0.04)),
    ]
with bpy.context.temp_override(active_object=rig, object=rig):
    bpy.ops.object.mode_set(mode="EDIT")
    for name, parent, head, tail in BONES:
        eb = arm.edit_bones.new(name)
        eb.head, eb.tail, eb.roll = head, tail, 0
        if parent:
            eb.parent = arm.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")

body.parent = rig
body.modifiers.new("Armature", "ARMATURE").object = rig


# Clips. Rotations are given in degrees about the body's own axes (X: nod forward is +, Y: tip toward +X is -,
# Z: turn toward +X is +) at each bone's joint, and carried along by the bones above it.

def wave(t, n=1, phase=0.0):
    return math.sin(2 * math.pi * n * t - phase)


def idle(t):
    return {
        "hips": ((0, 0, 0), (0, 0, 0.006 * wave(t))),
        "spine": ((1.5 * wave(t, phase=0.6), 0, 0), None),
        "head": ((-2 * wave(t, 2), 3 * wave(t, phase=1.2), 12 * wave(t)), None),
        "antenna": ((4 * wave(t, 2, 1.0), 9 * wave(t, phase=0.9), 0), None),
        "upperarm.L": ((0, -5 - 2 * wave(t), 0), None),
        "upperarm.R": ((0, 5 + 2 * wave(t), 0), None),
        "forearm.L": ((-12 - 3 * wave(t, phase=0.5), 0, 0), None),
        "forearm.R": ((-12 - 3 * wave(t, phase=0.5), 0, 0), None),
    }


def waving(t):
    return {
        "hips": ((0, 0, 0), (0, 0, 0.004 * wave(t, 3))),
        "spine": ((0, 3, -4), None),
        "head": ((-4, -8 + 2 * wave(t, 3, 0.4), -6), None),
        "antenna": ((0, 12 * wave(t, 3, 1.0), 0), None),
        "upperarm.R": ((-12, 105, 0), None),
        "forearm.R": ((0, 62 + 24 * wave(t, 3), 0), None),
        "hand.R": ((0, 12 * wave(t, 3, 0.7), 0), None),
        "upperarm.L": ((4, -6, 0), None),
        "forearm.L": ((-14, 0, 0), None),
    }


def walk(t):
    stride = 22
    swing = wave(t)
    reach = math.cos(2 * math.pi * t)
    # The leg that stands is straight; lowering the hips by what its slant costs keeps its foot on the ground.
    drop = -0.48 * (1 - math.cos(math.radians(stride * abs(swing))))
    pose = {
        "hips": ((0, 0, 3 * swing), (0, 0, drop)),
        "spine": ((5, 0, -7 * swing), None),
        "head": ((-4, 0, 4 * swing), None),
        "antenna": ((8 * wave(t, 2, 0.9), 0, 0), None),
    }
    for side, sign in (("L", 1), ("R", -1)):
        thigh = -stride * swing * sign
        shin = 42 * max(0.0, reach * sign) ** 1.5
        pose[f"thigh.{side}"] = ((thigh, 0, 0), None)
        pose[f"shin.{side}"] = ((shin, 0, 0), None)
        pose[f"foot.{side}"] = ((-(thigh + shin), 0, 0), None)
        pose[f"upperarm.{side}"] = ((20 * swing * sign, -5 * sign, 0), None)
        pose[f"forearm.{side}"] = ((-22, 0, 0), None)
    return pose


CLIPS = [("Idle", 60, idle), ("Wave", 60, waving), ("Walk", 30, walk)]
rig.animation_data_create()
actions = []
for name, frames, pose_at in CLIPS:
    action = bpy.data.actions.new(name)
    action.use_fake_user = True
    rig.animation_data.action = action
    previous = {}
    for frame in range(frames + 1):
        pose = pose_at(frame / frames)
        for pb in rig.pose.bones:
            rot, loc = pose.get(pb.name, ((0, 0, 0), None))
            rest = pb.bone.matrix_local.to_3x3()
            turn = Euler([math.radians(a) for a in rot], "XYZ").to_matrix()
            q = (rest.inverted() @ turn @ rest).to_quaternion()
            if pb.name in previous and previous[pb.name].dot(q) < 0:
                q.negate()
            previous[pb.name] = q
            pb.rotation_mode = "QUATERNION"
            pb.rotation_quaternion = q
            pb.location = rest.inverted() @ Vector(loc or (0, 0, 0))
            pb.keyframe_insert("rotation_quaternion", frame=frame)
            pb.keyframe_insert("location", frame=frame)
    actions.append(action)
    track = rig.animation_data.nla_tracks.new()
    track.name = name
    track.strips.new(name, 0, action)
    track.mute = True
rig.animation_data.action = None
for pb in rig.pose.bones:
    pb.rotation_quaternion = (1, 0, 0, 0)
    pb.location = (0, 0, 0)

bpy.ops.export_scene.gltf(
    filepath=out, export_format="GLB", export_animation_mode="ACTIONS", export_apply=True,
    export_yup=True, export_skins=True, export_force_sampling=True, export_texcoords=False,
    export_cameras=False, export_lights=False, export_extras=False)

deps = bpy.context.evaluated_depsgraph_get()
tris = sum(len(p.vertices) - 2 for p in body.data.polygons)
print("@@JSON@@", {"out": out, "triangles": tris, "vertices": len(body.data.vertices),
                   "dimensions": tuple(round(d, 3) for d in body.dimensions), "bones": len(arm.bones),
                   "clips": [a.name for a in actions], "materials": len(body.data.materials)})

if render_dir:
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_shadows = True
    scene.render.resolution_x, scene.render.resolution_y = 360, 480
    cam = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    scene.collection.objects.link(cam)
    cam.location = (1.9, -3.4, 1.25)
    cam.rotation_euler = (Vector((0, 0, 0.8)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 45
    scene.camera = cam
    for action, (name, frames, _) in zip(actions, CLIPS):
        rig.animation_data.action = action
        for i in range(4):
            scene.frame_set(int(frames * i / 4))
            scene.render.filepath = f"{render_dir}/{name}-{i}.png"
            bpy.ops.render.render(write_still=True)
