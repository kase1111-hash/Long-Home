"""The body under the clothes. It is never shown: clothes are measured on it
and take their movement from it."""

import bpy
from mathutils import Vector

import kit
import rig


def build(armature):
    torso = kit.loft([
        kit.ring((0, 0.000, 0.840), 0.085, 0.075, 0.095),
        kit.ring((0, 0.000, 0.880), 0.150, 0.095, 0.120),
        kit.ring((0, 0.000, 0.940), 0.168, 0.100, 0.125),
        kit.ring((0, 0.000, 1.010), 0.152, 0.100, 0.108),
        kit.ring((0, -0.002, 1.090), 0.138, 0.098, 0.096),
        kit.ring((0, -0.004, 1.180), 0.152, 0.108, 0.104),
        kit.ring((0, -0.006, 1.270), 0.170, 0.119, 0.115),
        kit.ring((0, -0.008, 1.350), 0.178, 0.114, 0.120),
        kit.ring((0, -0.012, 1.410), 0.166, 0.092, 0.108),
        kit.ring((0, -0.014, 1.450), 0.118, 0.070, 0.084),
        kit.ring((0, -0.012, 1.480), 0.066, 0.058, 0.062),
        kit.ring((0, -0.006, 1.530), 0.056, 0.055, 0.058),
        kit.ring((0, 0.000, 1.575), 0.055, 0.056, 0.060),
    ], "torso")
    head = kit.ball((0, 0.012, 1.680), (0.076, 0.098, 0.113), 20, "head")

    def point(a, b, t):
        return a.lerp(b, t)

    # From the neck down onto the shoulder
    slope = kit.limb([
        (Vector((0.030, -0.020, 1.500)), 0.034, 0.040),
        (Vector((0.085, -0.020, 1.462)), 0.034, 0.046),
        (Vector((0.150, -0.016, 1.432)), 0.036, 0.050),
        (Vector((0.195, -0.014, 1.408)), 0.034, 0.046),
    ], 12, "slope", up=(0, 1, 0))
    arm = kit.limb([
        (rig.SHOULDER.lerp(rig.UPPER_ARM, 0.45), 0.044, 0.050),
        (rig.SHOULDER.lerp(rig.UPPER_ARM, 0.85), 0.056, 0.060),
        (point(rig.UPPER_ARM, rig.LOWER_ARM, 0.10), 0.058, 0.062),
        (point(rig.UPPER_ARM, rig.LOWER_ARM, 0.40), 0.048, 0.050),
        (point(rig.UPPER_ARM, rig.LOWER_ARM, 0.85), 0.040, 0.041),
        (rig.LOWER_ARM, 0.038, 0.040),
        (point(rig.LOWER_ARM, rig.HAND, 0.25), 0.041, 0.043),
        (point(rig.LOWER_ARM, rig.HAND, 0.70), 0.033, 0.033),
        (rig.HAND, 0.022, 0.029),
        (point(rig.HAND, rig.FINGERS, 0.45), 0.018, 0.042),
        (rig.FINGERS, 0.016, 0.043),
        (rig.FINGER_TIPS, 0.013, 0.040),
        (rig.FINGER_END, 0.008, 0.032),
    ], 14, "arm", up=(0, 1, 0))
    thumb = kit.limb([
        (rig.THUMB - Vector((0, 0.018, 0)), 0.015, 0.015),
        (rig.THUMB, 0.014, 0.014),
        (rig.THUMB_END, 0.010, 0.010),
    ], 8, "thumb")
    leg = kit.limb([
        (rig.UPPER_LEG + Vector((-0.012, 0, 0.02)), 0.080, 0.088, 0.100),
        (point(rig.UPPER_LEG, rig.LOWER_LEG, 0.12), 0.084, 0.086, 0.092),
        (point(rig.UPPER_LEG, rig.LOWER_LEG, 0.45), 0.071, 0.074, 0.074),
        (point(rig.UPPER_LEG, rig.LOWER_LEG, 0.85), 0.054, 0.054, 0.054),
        (rig.LOWER_LEG, 0.051, 0.052, 0.050),
        (point(rig.LOWER_LEG, rig.FOOT, 0.25), 0.050, 0.046, 0.062),
        (point(rig.LOWER_LEG, rig.FOOT, 0.60), 0.040, 0.038, 0.046),
        (rig.FOOT + Vector((0, 0, 0.02)), 0.034, 0.036, 0.040),
        (rig.FOOT + Vector((0, 0.005, -0.05)), 0.036, 0.050, 0.056),
    ], 16, "leg", up=(0, 1, 0))
    foot = kit.limb([
        (rig.FOOT + Vector((0, -0.050, -0.065)), 0.030, 0.026),
        (rig.FOOT + Vector((0, 0.010, -0.048)), 0.036, 0.045),
        (rig.TOES + Vector((0, -0.030, 0.008)), 0.043, 0.032),
        (rig.TOES + Vector((0, 0.030, -0.004)), 0.043, 0.024),
        (rig.TOES_END, 0.026, 0.016),
    ], 12, "foot", up=(0, 0, 1))
    parts = [torso, head]
    for o in (slope, arm, thumb, leg, foot):
        parts += [o, kit.mirror(o)]
    body = kit.fuse(parts, "mannequin", voxel=0.011, rounds=2)
    _bind(body, armature)
    body.hide_render = True
    return body


def _bind(body, armature):
    """Blender's own heat weights, once, for everything that is worn"""
    for bone in armature.data.bones:
        bone.use_deform = bone.name not in rig.NOT_BODY
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    armature.select_set(True)
    bpy.context.view_layer.objects.active = armature
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    for bone in armature.data.bones:
        bone.use_deform = True
    _still_waist(body)
    body["bound"] = True


def _still_waist(body):
    """The heat lets the waist follow the thighs: every belt would be dragged
    down on the side of a raised knee. Above the hip joint only the hips count."""
    names = {group.index: group.name for group in body.vertex_groups}
    hips = body.vertex_groups["Hips"]
    for vertex in body.data.vertices:
        keep = 1.0 - kit.ease(0.90, 1.00, vertex.co.z)
        if keep >= 1.0:
            continue
        freed = 0.0
        for entry in vertex.groups:
            if names[entry.group].endswith("UpperLeg"):
                freed += entry.weight * (1.0 - keep)
                entry.weight *= keep
        if freed > 0.0:
            hips.add([vertex.index], freed, "ADD")
