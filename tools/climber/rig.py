"""The climber's skeleton, and how things are bound to it.

Blender's axes while modelling: the climber stands on z = 0 and faces +y, so
their right hand is at +x. The .glb turns that into Godot's axes by itself:
there the climber faces -z with their right hand still at +x.

Bones carry the names of Godot's humanoid profile, so that recorded motion
could be put on this skeleton one day. The rest pose is a relaxed "A": arms
45 degrees out, palms toward the thighs, thumbs forward.
"""

import math

import bpy
from mathutils import Matrix, Vector

# Joints in metres, for the climber's right side (+x). The left is a mirror.
HIPS = Vector((0.0, 0.0, 0.95))
SPINE = Vector((0.0, -0.005, 1.05))
CHEST = Vector((0.0, -0.01, 1.18))
UPPER_CHEST = Vector((0.0, -0.01, 1.31))
NECK = Vector((0.0, -0.015, 1.475))
HEAD = Vector((0.0, 0.0, 1.565))
HEAD_TOP = Vector((0.0, 0.0, 1.79))

SHOULDER = Vector((0.03, -0.005, 1.425))
UPPER_ARM = Vector((0.185, -0.015, 1.415))
ARM_DIRECTION = Vector((math.sin(math.radians(45)), 0.0, -math.cos(math.radians(45))))
UPPER_ARM_LENGTH = 0.285
LOWER_ARM_LENGTH = 0.255
LOWER_ARM = UPPER_ARM + ARM_DIRECTION * UPPER_ARM_LENGTH + Vector((0.0, -0.008, 0.0))
HAND = LOWER_ARM + ARM_DIRECTION * LOWER_ARM_LENGTH + Vector((0.0, 0.012, 0.0))
FINGERS = HAND + ARM_DIRECTION * 0.095
FINGER_TIPS = FINGERS + ARM_DIRECTION * 0.048
FINGER_END = FINGER_TIPS + ARM_DIRECTION * 0.042
THUMB = HAND + ARM_DIRECTION * 0.030 + Vector((0.0, 0.028, 0.0))
THUMB_END = THUMB + ARM_DIRECTION * 0.045 + Vector((0.0, 0.042, 0.0))

UPPER_LEG = Vector((0.095, 0.0, 0.915))
LOWER_LEG = Vector((0.102, 0.018, 0.50))
FOOT = Vector((0.108, -0.015, 0.105))
TOES = Vector((0.114, 0.115, 0.035))
TOES_END = Vector((0.118, 0.185, 0.030))

# The pack rides on its own bone, so that it can lag behind the back a little
PACK = Vector((0.0, -0.13, 1.30))
PACK_END = Vector((0.0, -0.13, 1.05))


def mirrored(point):
    return Vector((-point.x, point.y, point.z))


def _bones():
    """name -> (parent, head, tail), parents first"""
    bones = {
        "Hips": (None, HIPS, SPINE),
        "Spine": ("Hips", SPINE, CHEST),
        "Chest": ("Spine", CHEST, UPPER_CHEST),
        "UpperChest": ("Chest", UPPER_CHEST, NECK),
        "Neck": ("UpperChest", NECK, HEAD),
        "Head": ("Neck", HEAD, HEAD_TOP),
        "Pack": ("UpperChest", PACK, PACK_END),
    }
    for side, at in (("Left", mirrored), ("Right", lambda p: p.copy())):
        bones.update({
            f"{side}Shoulder": ("UpperChest", at(SHOULDER), at(UPPER_ARM)),
            f"{side}UpperArm": (f"{side}Shoulder", at(UPPER_ARM), at(LOWER_ARM)),
            f"{side}LowerArm": (f"{side}UpperArm", at(LOWER_ARM), at(HAND)),
            f"{side}Hand": (f"{side}LowerArm", at(HAND), at(FINGERS)),
            f"{side}Fingers": (f"{side}Hand", at(FINGERS), at(FINGER_TIPS)),
            f"{side}FingerTips": (f"{side}Fingers", at(FINGER_TIPS), at(FINGER_END)),
            f"{side}Thumb": (f"{side}Hand", at(THUMB), at(THUMB_END)),
            f"{side}UpperLeg": ("Hips", at(UPPER_LEG), at(LOWER_LEG)),
            f"{side}LowerLeg": (f"{side}UpperLeg", at(LOWER_LEG), at(FOOT)),
            f"{side}Foot": (f"{side}LowerLeg", at(FOOT), at(TOES)),
            f"{side}Toes": (f"{side}Foot", at(TOES), at(TOES_END)),
        })
    return bones


BONES = _bones()

# Bones that clothes and skin never follow (the pack is not part of the body)
NOT_BODY = {"Pack"}


def build_armature():
    data = bpy.data.armatures.new("Climber")
    armature = bpy.data.objects.new("Climber", data)
    bpy.context.scene.collection.objects.link(armature)
    bpy.context.view_layer.objects.active = armature
    bpy.ops.object.mode_set(mode="EDIT")
    for name, (parent, head, tail) in BONES.items():
        bone = data.edit_bones.new(name)
        bone.head, bone.tail = head, tail
        # Every bone's x axis along the climber's own (left to right), as far
        # as its direction lets it
        along = (tail - head).normalized()
        across = Vector((1.0, 0.0, 0.0)) - along * along.x
        if across.length < 0.3:
            across = Vector((0.0, -1.0, 0.0)) - along * -along.y
        bone.align_roll(across.normalized().cross(along))
        if parent:
            bone.parent = data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    return armature


# ---------------------------------------------------------------- binding

def _clear_groups(obj):
    obj.vertex_groups.clear()


def bind_rigid(obj, bone):
    """The whole object follows one bone (a helmet, a boot's crampon)"""
    _clear_groups(obj)
    group = obj.vertex_groups.new(name=bone)
    group.add(range(len(obj.data.vertices)), 1.0, "REPLACE")
    obj["bound"] = True


def bind_by(obj, weights):
    """weights(co) -> {bone: weight}, for a part that needs its own rule"""
    _clear_groups(obj)
    groups = {}
    for vertex in obj.data.vertices:
        found = {b: w for b, w in weights(obj.matrix_world @ vertex.co).items() if w > 0.004}
        total = sum(found.values())
        for bone, weight in found.items():
            if bone not in groups:
                groups[bone] = obj.vertex_groups.new(name=bone)
            groups[bone].add([vertex.index], weight / total, "REPLACE")
    obj["bound"] = True


def bind_like_body(obj, body, smooth=2, only=None):
    """Clothes: each vertex moves as the nearest place on the body does.

    smooth: rounds of evening out over the cloth, more for loose cloth.
    only: the bones this part may follow (a jacket never follows a shin)."""
    _clear_groups(obj)
    for group in body.vertex_groups:
        obj.vertex_groups.new(name=group.name)
    transfer = obj.modifiers.new("weights", "DATA_TRANSFER")
    transfer.object = body
    transfer.use_vert_data = True
    transfer.data_types_verts = {"VGROUP_WEIGHTS"}
    transfer.vert_mapping = "POLYINTERP_NEAREST"
    transfer.layers_vgroup_select_src = "ALL"
    transfer.layers_vgroup_select_dst = "NAME"
    _apply(obj, transfer)
    if only is not None:
        for group in list(obj.vertex_groups):
            if group.name not in only:
                obj.vertex_groups.remove(group)
    _tidy_weights(obj, smooth)
    obj["bound"] = True


def _apply(obj, modifier):
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=modifier.name)


def _tidy_weights(obj, smooth):
    """Even the weights out along the mesh, keep the four largest, sum to 1"""
    mesh = obj.data
    names = [g.name for g in obj.vertex_groups]
    count = len(mesh.vertices)
    table = [{} for _ in range(count)]
    for vertex in mesh.vertices:
        for entry in vertex.groups:
            if entry.weight > 0.0:
                table[vertex.index][entry.group] = entry.weight
    near = [[] for _ in range(count)]
    for edge in mesh.edges:
        a, b = edge.vertices
        near[a].append(b)
        near[b].append(a)
    for _ in range(smooth):
        after = []
        for index in range(count):
            mixed = {g: w * 0.5 for g, w in table[index].items()}
            if near[index]:
                share = 0.5 / len(near[index])
                for other in near[index]:
                    for g, w in table[other].items():
                        mixed[g] = mixed.get(g, 0.0) + w * share
            after.append(mixed)
        table = after
    obj.vertex_groups.clear()
    groups = [obj.vertex_groups.new(name=n) for n in names]
    lost = 0
    for index, weights in enumerate(table):
        best = sorted(weights.items(), key=lambda item: -item[1])[:4]
        total = sum(w for _, w in best)
        if total <= 1e-6:
            lost += 1
            groups[names.index("Hips")].add([index], 1.0, "REPLACE") if "Hips" in names else None
            continue
        for g, w in best:
            if w / total > 0.004:
                groups[g].add([index], w / total, "REPLACE")
    if lost:
        print(f"[rig] {obj.name}: {lost} vertices found no bone")


# ---------------------------------------------------------------- test poses

def pose(armature, turns, drop=0.0):
    """turns: bone -> (pitch, yaw, roll) in degrees about the climber's own
    axes at rest: pitch + leans back / swings a leg or arm forward, yaw + turns
    to the left, roll + tips the top to the left (so it swings a hanging arm to
    the right). The same rule as in the game."""
    for bone in armature.pose.bones:
        bone.matrix_basis = Matrix.Identity(4)
    for name, (pitch, yaw, roll) in turns.items():
        bone = armature.pose.bones[name]
        turn = (Matrix.Rotation(math.radians(yaw), 4, "Z")
                @ Matrix.Rotation(math.radians(pitch), 4, "X")
                @ Matrix.Rotation(math.radians(-roll), 4, "Y"))
        rest = bone.bone.matrix_local.to_3x3().to_4x4()
        bone.matrix_basis = rest.inverted() @ turn @ rest
    armature.location.z = -drop
    bpy.context.view_layer.update()


POSES = {
    "rest": {},
    "stand": {"LeftUpperArm": (0, 0, 36), "RightUpperArm": (0, 0, -36),
              "LeftLowerArm": (14, 0, 0), "RightLowerArm": (14, 0, 0)},
    "stride": {"LeftUpperLeg": (32, 0, 0), "LeftLowerLeg": (-22, 0, 0),
               "RightUpperLeg": (-22, 0, 0), "RightLowerLeg": (-28, 0, 0), "RightToes": (25, 0, 0),
               "LeftUpperArm": (-28, 0, 34), "RightUpperArm": (32, 0, -34),
               "LeftLowerArm": (24, 0, 0), "RightLowerArm": (48, 0, 0), "Spine": (-6, 6, 0)},
    "highstep": {"LeftUpperLeg": (88, 0, 6), "LeftLowerLeg": (-95, 0, 0), "LeftFoot": (8, 0, 0),
                 "Spine": (-12, 0, 0), "Chest": (-8, 0, 0),
                 "RightUpperArm": (120, 0, -10), "RightLowerArm": (30, 0, 0),
                 "LeftUpperArm": (40, 0, 30), "LeftLowerArm": (60, 0, 0)},
    "sit": {"LeftUpperLeg": (80, 0, 6), "RightUpperLeg": (80, 0, -6),
            "LeftLowerLeg": (-60, 0, 0), "RightLowerLeg": (-60, 0, 0), "Spine": (12, 0, 0),
            "LeftUpperArm": (35, 0, 30), "RightUpperArm": (35, 0, -30),
            "LeftLowerArm": (80, 0, 0), "RightLowerArm": (80, 0, 0)},
    "reach": {"LeftUpperArm": (160, 0, 20), "RightUpperArm": (150, 0, -20),
              "LeftLowerArm": (20, 0, 0), "RightLowerArm": (20, 0, 0), "Spine": (8, 0, 0)},
}
