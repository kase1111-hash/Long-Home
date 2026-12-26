"""The standard clothes: a hard shell with its hood down, and shell trousers
with reinforced knees. Also the pattern for how a garment is made, and the
tailor's tools that the light and the down clothes share.

How a garment comes about: a few closed shapes are melted into one fine skin,
folds are drawn on it as strokes, it is thinned out to what the budget allows,
cut along its seams so that the panels have clean borders, painted, and shaded
with the fine skin's normals. Hood, collar, zips and tabs are separate pieces."""

import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector

import kit
import palette
import rig

UP = Vector((0, 0, 1))
RIGHT_ARM = ("RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand")
JACKET_BONES = {"Hips", "Spine", "Chest", "UpperChest", "Neck", "RightUpperLeg", "LeftUpperLeg",
                *RIGHT_ARM, *(b.replace("Right", "Left") for b in RIGHT_ARM)}
TROUSER_BONES = {"Hips", "Spine", "RightUpperLeg", "RightLowerLeg", "LeftUpperLeg", "LeftLowerLeg"}

# At right angles to the arm at rest, away from the body
ARM_OUT = Vector((-rig.ARM_DIRECTION.z, 0.0, rig.ARM_DIRECTION.x))


# Cross-sections for band(), as (across, height): a zip and a flat label
ZIP = [(-0.0055, -0.002), (-0.004, 0.0022), (0.004, 0.0022), (0.0055, -0.002)]
LABEL = [(-0.006, -0.001), (-0.006, 0.002), (0.006, 0.002), (0.006, -0.001)]


# ------------------------------------------------------- places on the body

def along(a, b, t):
    return a.lerp(b, t)


def down_arm(t):
    """The middle of the arm: 0 shoulder, 1 elbow, 2 wrist"""
    return along(rig.UPPER_ARM, rig.LOWER_ARM, t) if t <= 1 else along(rig.LOWER_ARM, rig.HAND, t - 1)


def down_leg(t):
    """The middle of the leg: 0 hip, 1 knee, 2 ankle"""
    return along(rig.UPPER_LEG, rig.LOWER_LEG, t) if t <= 1 else along(rig.LOWER_LEG, rig.FOOT, t - 1)


def on_arm(t, angle, reach=0.06):
    """Near the sleeve's surface. angle: 0 front, 90 outer side, 180 back, 270 inner side"""
    a = math.radians(angle)
    return down_arm(t) + (Vector((0, 1, 0)) * math.cos(a) + ARM_OUT * math.sin(a)) * reach


def on_leg(t, angle, reach=0.07):
    """Near the leg's surface. angle: 0 front, 90 outer side, 180 back, 270 inner side"""
    a = math.radians(angle)
    return down_leg(t) + Vector((math.sin(a), math.cos(a), 0)) * reach


def on_body(angle, z, right=0.20, front=0.14):
    """Near the jacket's surface. angle: 0 front, 90 the climber's right, 180 back"""
    a = math.radians(angle)
    return Vector((math.sin(a) * right, math.cos(a) * front, z))


def turned(points, sign=1):
    """The same points on the climber's right (1) or left (-1)"""
    return [Vector((p[0] * sign, p[1], p[2])) for p in points]


# ------------------------------------------------------------ tailor's tools

def sleeve(stations, n=20):
    """Stations as (how far down the arm, see down_arm; width, depth)"""
    return kit.limb([(down_arm(t), w, d) for t, w, d in stations], n, "sleeve", up=(0, 1, 0))


def places_of(obj):
    points = np.empty(len(obj.data.vertices) * 3)
    obj.data.vertices.foreach_get("co", points)
    return points.reshape(-1, 3)


def draw_folds(obj, folds, still=None):
    """Raise folds of cloth along strokes.

    folds: (points near the surface, width, height[, "end"]), the height
    negative for a groove. A fold fades out at both ends, or only at its end
    when it starts in a seam or where the cloth is held.
    still(points) -> 0..1 for each point: 0 where the cloth lies flat."""
    tree = kit.surface(obj)
    points = places_of(obj)
    normals = np.empty(len(points) * 3)
    obj.data.vertices.foreach_get("normal", normals)
    rise = np.zeros(len(points))
    for path, width, height, *fade in folds:
        path = np.array([tree.find_nearest(p)[0] for p in kit.resample(path, 12)])
        near = np.all((points > path.min(0) - width * 2.6) & (points < path.max(0) + width * 2.6), axis=1)
        if not near.any():
            continue
        p = points[near][:, None, :]
        a, b = path[None, :-1], path[None, 1:]
        t = np.clip(((p - a) * (b - a)).sum(2) / np.maximum(((b - a) ** 2).sum(2), 1e-12), 0, 1)
        gaps = np.linalg.norm(p - (a + (b - a) * t[..., None]), axis=2)
        best = gaps.argmin(1)
        row = np.arange(len(best))
        gap = gaps[row, best] / width
        s = (best + t[row, best]) / (len(path) - 1)
        strength = np.minimum(1.0, (1 - s) * 2.2 if fade else np.minimum(s, 1 - s) * 3)
        strength = strength * strength * (3 - 2 * strength)
        # A ridge with a shallow valley on either side
        rise[near] += height * strength * (1.0 - 0.75 * gap ** 2) * np.exp(-gap ** 2)
    if still is not None:
        rise *= still(points)
    points += normals.reshape(-1, 3) * rise[:, None]
    obj.data.vertices.foreach_set("co", points.ravel())
    obj.data.update()
    return obj


def flat_front_and_back(middle):
    """For draw_folds: no folds under a zip or a flap that reaches so far from
    the middle, and hardly any where a pack's back panel lies"""
    def still(p):
        front = np.clip((np.abs(p[:, 0]) - middle) / 0.03, 0, 1)
        back = (p[:, 1] < -0.05) & (np.abs(p[:, 0]) < 0.14) & (p[:, 2] > 1.0)
        return front * np.where(back, 0.25, 1.0)
    return still


def other_side(folds, wander=0.007, seed=1):
    """The same folds for the left side, not quite in the same places"""
    chance = np.random.default_rng(seed)
    result = []
    for path, width, height, *fade in folds:
        moved = [Vector((-p[0], p[1], p[2])) + Vector(chance.uniform(-wander, wander, 3)) for p in path]
        result.append((moved, width * chance.uniform(0.9, 1.15), height * chance.uniform(0.75, 1.1), *fade))
    return result


def cut_along(obj, field):
    """Cut the mesh where field(place) is zero, so that paint can follow any
    line, not only a plane. Points that lie nearly on the line are moved onto
    it, which leaves no slivers."""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    value = {v: field(v.co) for v in mesh.verts}

    def crossing(a, b):
        low, high = 0.0, 1.0
        t = value[a] / (value[a] - value[b])
        for _ in range(6):
            f = field(a.co.lerp(b.co, t))
            if f * value[a] > 0:
                low = t
            else:
                high = t
            t = (low + high) * 0.5
        return t

    moved = {}
    for e in mesh.edges:
        a, b = e.verts
        if value[a] * value[b] < 0:
            t = crossing(a, b)
            for v, other, share in ((a, b, t), (b, a, 1 - t)):
                if share < 0.22 and (v not in moved or share < moved[v][0]):
                    moved[v] = (share, v.co.lerp(other.co, share))
    for v, (_, place) in moved.items():
        v.co = place
        value[v] = 0.0
    for e in list(mesh.edges):
        a, b = e.verts
        if value[a] * value[b] < 0:
            _, new = bmesh.utils.edge_split(e, a, crossing(a, b))
            value[new] = 0.0
    for f in list(mesh.faces):
        on = [v for v in f.verts if value[v] == 0.0]
        if len(on) == 2 and not any(set(on) == set(e.verts) for e in f.edges):
            bmesh.utils.face_split(f, on[0], on[1])
    mesh.normal_update()
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return obj


def lofted(rings, colour, name, start=True, end=True):
    """kit.loft, painted as it is made: colour(j, k) names the faces between
    cross-sections j and j + 1, and points k and k + 1 of them (the ends are
    painted like the first and the last)"""
    obj = kit.loft(rings, name, start, end)
    n, spans = len(rings[0]), len(rings) - 1
    names = [colour(j, k) for j in range(spans) for k in range(n)]
    names += [names[0]] * bool(start) + [names[-1]] * bool(end)
    kit.paint(obj, names[0])
    layer = obj.data.attributes["slot"]
    for index, painted in enumerate(names):
        layer.data[index].value = palette.INDEX[painted] + 1
    return obj


def crisp(obj, angle=38.0):
    """Mark the edges that stay sharp, for a piece that is joined to one with
    normals of its own"""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(angle))
    return obj


def band(path, section, colours, on, closed=False, steps=None, name="band"):
    """A strip along points that lies on a surface: a flap, a zip, a tab.

    section: the outline of its cross-section as (across, height) in metres;
    colours: a palette name for each side of that outline, or one for all."""
    path = kit.resample(path, steps, closed) if steps else [Vector(p) for p in path]
    tree = kit.surface(on)
    path, ups = zip(*(tree.find_nearest(p)[:2] for p in path))
    count = len(path)
    # Even out the ups, so that it does not flutter over a fold
    ups = [(ups[max(i - 1, 0)] + ups[i] * 2 + ups[min(i + 1, count - 1)]).normalized() for i in range(count)]
    rings = []
    for i in range(count):
        before = path[(i - 1) % count] if closed or i > 0 else path[i]
        after = path[(i + 1) % count] if closed or i < count - 1 else path[i]
        d = (after - before).normalized()
        up = (ups[i] - d * d.dot(ups[i])).normalized()
        side = d.cross(up).normalized()
        rings.append([path[i] + side * u + up * h for u, h in section])
    if closed:
        rings.append([p.copy() for p in rings[0]])
    obj = lofted(rings, lambda j, k: colours if isinstance(colours, str) else colours[k], name, not closed, not closed)
    if closed:
        kit.weld(obj, 1e-5)
    return crisp(obj)


def wear(garment, pieces, body, name, smooth=4, only=JACKET_BONES):
    """Bind a garment to the body, and what is sewn on it to the garment (so
    that a zip neither floats nor sinks in when the cloth moves); then join"""
    rig.bind_like_body(garment, body, smooth=smooth, only=only)
    if "RightUpperArm" in only:
        ease_shoulders(garment)
    for piece in pieces:
        rig.bind_like_body(piece, garment, smooth=0, only=only)
    whole = kit.join([garment, *pieces], name)
    whole["bound"] = True
    return whole


def ease_shoulders(obj):
    """Let the cloth over the shoulder joint turn with the arm bit by bit.

    The body's own weights change within a few centimetres there, and a jacket
    folds up over them when an arm is raised. Here the share of the upper arm
    grows from the armhole outward, and the collarbone takes part of the rest."""
    names = {g.index: g.name for g in obj.vertex_groups}
    for side, sign in (("Right", 1), ("Left", -1)):
        for bone in ("UpperArm", "Shoulder"):
            if side + bone not in obj.vertex_groups:
                obj.vertex_groups.new(name=side + bone)
        arm, collar_ = obj.vertex_groups[side + "UpperArm"], obj.vertex_groups[side + "Shoulder"]
        for v in obj.data.vertices:
            p = Vector((v.co.x * sign, v.co.y, v.co.z))
            q = p - rig.UPPER_ARM
            down, below = q.dot(rig.ARM_DIRECTION), max(0.0, -q.dot(ARM_OUT))
            if p.x < 0.05 or down > 0.24 or p.z < 1.18:
                continue
            off = (q - rig.ARM_DIRECTION * down).length
            # Later in the armpit than on top of the shoulder, and not at all on the ribs
            turns = kit.ease(-0.075, 0.115, down - 0.6 * below) * kit.ease(0.15, 0.09, off) * kit.ease(0.125, 0.07, below)
            lifts = (1 - turns) * 0.75 * kit.ease(0.045, 0.150, p.x) * kit.ease(1.33, 1.44, p.z)
            fade = kit.ease(0.24, 0.19, down)
            before = {g.group: g.weight for g in v.groups}
            others = {g: w for g, w in before.items() if names.get(g) not in (arm.name, collar_.name, side + "LowerArm")}
            if not others:
                others = {obj.vertex_groups["UpperChest"].index: 1.0}
            had = sum(others.values())
            after = {g: w / had * (1 - turns - lifts) for g, w in others.items()}
            after[arm.index], after[collar_.index] = turns, lifts
            for g in set(before) | set(after):
                obj.vertex_groups[g].add([v.index], before.get(g, 0.0) * (1 - fade) + after.get(g, 0.0) * fade, "REPLACE")
    rig._tidy_weights(obj, 1)
    return obj


def around(centre, profiles, steps, start=45.0, wobble=None):
    """A collar or a hood lying round the neck: cross-sections in planes through
    the neck's axis, from the right (start degrees from the front) round the
    back to the left.

    profiles: {degrees from the front: [(out from the axis, height), ...]},
    blended in between. wobble(k, angle) -> (out, up) to add to point k."""
    keys = sorted(profiles)
    rings = []
    for i in range(steps):
        angle = start + (360.0 - 2 * start) * i / (steps - 1)
        off = min(angle, 360.0 - angle)
        after = next((k for k in keys if k >= off), keys[-1])
        before = next((k for k in reversed(keys) if k <= off), keys[0])
        mix = kit.ease(before, after, off) if after > before else 0.0
        a = math.radians(angle)
        out = Vector((math.sin(a), math.cos(a), 0))
        section = []
        for k, (p, q) in enumerate(zip(profiles[before], profiles[after])):
            r, z = p[0] + (q[0] - p[0]) * mix, p[1] + (q[1] - p[1]) * mix
            if wobble:
                dr, dz = wobble(k, angle)
                r, z = r + dr, z + dz
            section.append(Vector(centre) + out * r + UP * z)
        rings.append(section)
    return rings


def _drop_faces(obj, gone):
    """Take away the faces for whose middle gone() holds"""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    bmesh.ops.delete(mesh, geom=[f for f in mesh.faces if gone(f.calc_center_median())], context="FACES")
    mesh.to_mesh(obj.data)
    mesh.free()


def in_collar(c, _normal):
    """What one sees down inside a collar, for painting it like the lining"""
    return c.z > 1.45 and math.hypot(c.x, c.y + 0.004) < 0.080


def open_neck(obj, height, trim, lining, n=26):
    """Cut the collar's top off at height(place), and finish the edge and the
    inside: room for a neck with a scarf round it"""
    cut_along(obj, lambda p: height(p) - p.z if abs(p.x) < 0.14 else 1.0)
    _drop_faces(obj, lambda c: c.z > height(c) and abs(c.x) < 0.14)
    tree = kit.surface(obj)
    outs = [Vector((math.sin(math.tau * i / n), math.cos(math.tau * i / n), 0)) for i in range(n)]
    tops = [height(out * 0.085) for out in outs]
    reaches = [tree.ray_cast(Vector((0, -0.004, top - 0.005)), out)[3] for out, top in zip(outs, tops)]
    # Over the edge from outside, then down to the shoulders
    rings = [[Vector((0, -0.004, top + up)) + out * (reach + r) for out, top, reach in zip(outs, tops, reaches)]
             for r, up in ((0.0018, -0.006), (0.0020, 0.0), (-0.0020, 0.0025))]
    rings.append([Vector((0, -0.004, top - 0.004)) + out * 0.0815 for out, top in zip(outs, tops)])
    rings.append([Vector((0, -0.004, 1.476)) + out * 0.080 for out in outs])
    return lofted(rings, lambda j, k: trim if j < 2 else lining, "neck", False, True)


def trim_hem(obj, height, trim, lining, n=30, deep=0.055, middle=(0.0, 0.0), across=0.3, cord=1.0):
    """Cut a garment off at height(place) and finish the edge: a hem with a cord
    in it, and the lining for as far up as one can see inside.

    middle, across: where the opening is (x, y), and how far from it the cut
    reaches to either side (so that a sleeve or the other leg is left alone).
    cord: how thick the hem is, 1 for one with a cord in it"""
    middle = Vector((*middle, 0))
    cut_along(obj, lambda p: p.z - height(p) if abs(p.x - middle.x) < across else 1.0)
    _drop_faces(obj, lambda c: c.z < height(c) and abs(c.x - middle.x) < across)
    tree = kit.surface(obj)
    outs = [Vector((math.sin(math.tau * i / n), math.cos(math.tau * i / n), 0)) for i in range(n)]
    heights, reaches = [], []
    for out in outs:
        z = height(middle + out * 0.10)
        z = height(middle + out * (tree.ray_cast(middle + UP * (z + 0.004), out)[3] or 0.10))
        heights.append(z)
        reaches.append(max(tree.ray_cast(middle + UP * (z + up), out)[3] or 0.0 for up in (0.003, 0.013)))
    for _ in range(2):      # the cut edge is all corners, the band over it is not
        reaches = [max(r, (reaches[i - 1] + 2 * r + reaches[(i + 1) % n]) * 0.25) for i, r in enumerate(reaches)]
    # Tuck the cut edge in under the band, or it shows through when a leg moves the cloth
    for v in obj.data.vertices:
        if abs(v.co.x - middle.x) < across and v.co.z < height(v.co) + 0.002:
            v.co -= Vector((v.co.x - middle.x, v.co.y - middle.y, 0)).normalized() * 0.003
    obj.data.update()
    edge = ((0.0016, 0.014), (0.0032 + 0.0018 * cord, 0.006), (0.0024, -0.002 * cord), (-0.012, 0.0), (-0.030, deep))
    rings = [[middle + UP * (z + up) + out * (reach + r) for out, z, reach in zip(outs, heights, reaches)] for r, up in edge]
    return lofted(rings, lambda j, k: trim if j < 3 else lining, "hem", False, True)


def cord_lock(on, near, hang=0.050):
    """A loop of cord hanging out of a small lock: the end of a hem's cord, or
    the pull of a zip"""
    place, out, _, _ = kit.surface(on).find_nearest(near)
    out = Vector((out.x, out.y, 0)).normalized()
    side = out.cross(UP).normalized()
    lock = kit.box((0.012, 0.010, 0.020), place + out * 0.004, turn=(0, 0, -math.degrees(math.atan2(out.x, out.y))))
    loop = kit.tube([place + out * 0.006 + side * x - UP * z for x, z in
                     ((-0.003, 0.006), (-0.007, hang * 0.6), (0.0, hang), (0.007, hang * 0.6), (0.003, 0.006))], 0.0022, 4)
    return crisp(kit.join([kit.paint(lock, "buckle"), kit.paint(loop, "jacket_trim")], "cord_lock"))


# ------------------------------------------------------------- the hard shell

@kit.part("jacket_shell", budget=4200)
def jacket_shell(body):
    """Hard shell jacket, hood down"""
    torso = kit.loft([
        kit.ring((0, -0.004, 0.740), 0.206, 0.143, 0.156),
        kit.ring((0, -0.004, 0.830), 0.207, 0.145, 0.158),
        kit.ring((0, -0.003, 0.900), 0.199, 0.140, 0.152),
        # Drawn in where a harness or a pack's belt goes
        kit.ring((0, 0.000, 0.975), 0.176, 0.128, 0.134),
        kit.ring((0, 0.000, 1.015), 0.169, 0.123, 0.127),
        kit.ring((0, 0.000, 1.070), 0.171, 0.126, 0.125),
        kit.ring((0, 0.000, 1.115), 0.178, 0.135, 0.127),
        kit.ring((0, -0.002, 1.200), 0.190, 0.143, 0.131, square=2.15),
        kit.ring((0, -0.004, 1.290), 0.200, 0.145, 0.139, square=2.25),
        kit.ring((0, -0.008, 1.370), 0.204, 0.134, 0.140, square=2.25),
        kit.ring((0, -0.012, 1.425), 0.186, 0.112, 0.126, square=2.1),
        kit.ring((0, -0.012, 1.462), 0.134, 0.096, 0.104),
        # The collar
        kit.ring((0, -0.007, 1.480), 0.104, 0.093, 0.094),
        kit.ring((0, -0.004, 1.495), 0.093, 0.091, 0.088),
        kit.ring((0, -0.004, 1.535), 0.090, 0.091, 0.086),
        kit.ring((0, -0.004, 1.590), 0.090, 0.092, 0.086),
    ], "torso")
    arm = sleeve([(-0.10, 0.068, 0.072), (0.12, 0.080, 0.083), (0.45, 0.073, 0.077), (0.80, 0.066, 0.070),
                  (1.00, 0.065, 0.071), (1.25, 0.063, 0.067), (1.60, 0.056, 0.059), (1.82, 0.050, 0.053),
                  (1.94, 0.045, 0.049), (2.03, 0.041, 0.045)])
    shoulder = kit.limb([(Vector((0.060, -0.014, 1.468)), 0.040, 0.070), (Vector((0.125, -0.016, 1.452)), 0.050, 0.080),
                         (Vector((0.190, -0.015, 1.424)), 0.060, 0.080)], 16, "shoulder", up=(0, 1, 0))
    fine = kit.fuse([torso, arm, kit.mirror(arm), shoulder, kit.mirror(shoulder)], "jacket_shell", voxel=0.007, rounds=4)

    side = [
        # Pulled from the armpit across the chest, and round to the back
        ([on_body(62, 1.345), on_body(48, 1.330), on_body(30, 1.322)], 0.015, 0.008, "end"),
        ([on_body(66, 1.315), on_body(54, 1.275), on_body(38, 1.245)], 0.017, 0.010, "end"),
        ([on_body(76, 1.300), on_body(70, 1.235), on_body(58, 1.175)], 0.016, 0.009, "end"),
        ([on_body(118, 1.340), on_body(124, 1.290), on_body(130, 1.225)], 0.016, 0.008, "end"),
        ([on_body(104, 1.300), on_body(106, 1.235), on_body(112, 1.170)], 0.016, 0.008, "end"),
        # Bloused over the belt
        ([on_body(18, 1.150), on_body(42, 1.128), on_body(70, 1.142)], 0.014, 0.010),
        ([on_body(52, 1.185), on_body(76, 1.160), on_body(100, 1.168)], 0.015, 0.009),
        ([on_body(84, 1.130), on_body(108, 1.120), on_body(134, 1.138)], 0.013, 0.009),
        # Flared under it: from nothing, or the seat creases over when a leg goes back
        ([on_body(26, 0.965), on_body(30, 0.930), on_body(33, 0.850)], 0.016, 0.009),
        ([on_body(58, 0.965), on_body(60, 0.920), on_body(60, 0.825)], 0.018, 0.010),
        ([on_body(92, 0.965), on_body(90, 0.930), on_body(86, 0.840)], 0.017, 0.010),
        ([on_body(128, 0.965), on_body(128, 0.920), on_body(132, 0.825)], 0.018, 0.010),
        ([on_body(160, 0.965), on_body(158, 0.930), on_body(156, 0.840)], 0.018, 0.008),
        # The upper arm hangs from the shoulder
        ([on_arm(0.22, 330), on_arm(0.42, 10), on_arm(0.62, 50)], 0.013, 0.008),
        ([on_arm(0.25, 230), on_arm(0.50, 190), on_arm(0.68, 140)], 0.013, 0.007),
        # Squeezed in the crook of the elbow: they meet there and run out round the sides
        ([on_arm(0.98, 350), on_arm(0.90, 40), on_arm(0.76, 85)], 0.011, 0.009),
        ([on_arm(1.02, 10), on_arm(0.92, 320), on_arm(0.80, 270)], 0.011, 0.009),
        ([on_arm(1.03, 345), on_arm(1.12, 40), on_arm(1.24, 95)], 0.011, 0.008),
        ([on_arm(1.06, 15), on_arm(1.16, 315), on_arm(1.30, 260)], 0.011, 0.008),
        # Pushed up over the cuff
        ([on_arm(1.50, 300), on_arm(1.56, 0), on_arm(1.48, 70)], 0.011, 0.007),
        ([on_arm(1.60, 60), on_arm(1.68, 130), on_arm(1.62, 210)], 0.011, 0.007),
        ([on_arm(1.38, 120), on_arm(1.44, 190), on_arm(1.36, 260)], 0.012, 0.006),
    ]
    draw_folds(fine, side + other_side(side, seed=4), flat_front_and_back(0.018))
    kit.push(fine, lambda p, n: 0.0035 * kit.crumple(p, 0.10, 5))

    jacket = kit.copy(fine, "jacket_shell")
    kit.reduce(jacket, 2300, keep_look=False)

    def yoke(p):
        return p.z - 1.352 - 0.10 * max(0.0, abs(p.x) - 0.10)

    def cuff(p):
        return (Vector((abs(p.x), p.y, p.z)) - down_arm(1.90)).dot(rig.ARM_DIRECTION) if abs(p.x) > 0.3 else -0.1

    def forearm(p):
        """What one leans on: from the point of the elbow to the cuff"""
        q = Vector((abs(p.x), p.y, p.z)) - down_arm(1.0)
        if abs(p.x) < 0.25 or q.y > 0.01:
            return -1.0
        return 1.0 - (max(0.0, 0.010 - q.dot(rig.ARM_DIRECTION)) / 0.075) ** 2.6 - (abs(q.dot(ARM_OUT) + 0.002) / 0.040) ** 2.6

    for line in (yoke, cuff, forearm):
        cut_along(jacket, line)
    kit.paint(jacket, "jacket_main")
    kit.paint(jacket, "jacket_yoke", lambda c, n: yoke(c) > 0 or forearm(c) > 0)
    kit.paint(jacket, "jacket_trim", lambda c, n: cuff(c) > 0)
    neck = open_neck(jacket, lambda p: 1.556 - 0.012 * kit.ease(0.02, -0.07, p.y), "jacket_trim", "jacket_lining")
    hem = trim_hem(jacket, lambda p: 0.803 - 0.014 * kit.ease(0.05, -0.10, p.y), "jacket_trim", "jacket_lining")
    kit.look_like(jacket, fine)

    # The hood lies folded behind the neck: its back sags over the top of a
    # pack, the stiff brim is the edge, and one looks into it from above
    def sag(k, angle):
        off = abs(angle - 180.0)
        crease = sum(deep * math.exp(-((off - at) / wide) ** 2) for at, wide, deep in ((33, 8, 1.0), (68, 9, 0.9), (100, 9, 0.6)))
        middle = math.exp(-(off / 22) ** 2)
        if 2 <= k <= 5:
            return -0.010 * crease + 0.003 * middle, -0.005 * middle * (k < 4) + 0.003 * crease
        if k in (6, 7, 8):
            return -0.005 * crease, 0.005 * middle - 0.008 * crease
        return 0.0, 0.0

    spans = 25
    hood = lofted(around((0, -0.010, 0), {
        # Out of the seam under the collar
        26: [(0.080, 1.446), (0.090, 1.446), (0.094, 1.449), (0.096, 1.454), (0.096, 1.458), (0.095, 1.462), (0.093, 1.464),
             (0.091, 1.463), (0.089, 1.460), (0.087, 1.458), (0.084, 1.454)],
        58: [(0.078, 1.450), (0.110, 1.450), (0.121, 1.458), (0.124, 1.470), (0.121, 1.479), (0.121, 1.491), (0.114, 1.500),
             (0.108, 1.498), (0.102, 1.488), (0.095, 1.488), (0.085, 1.470)],
        100: [(0.080, 1.450), (0.134, 1.450), (0.153, 1.460), (0.158, 1.478), (0.152, 1.493), (0.157, 1.512), (0.147, 1.527),
              (0.138, 1.524), (0.124, 1.498), (0.106, 1.512), (0.088, 1.480)],
        180: [(0.080, 1.440), (0.142, 1.462), (0.176, 1.464), (0.187, 1.482), (0.180, 1.498), (0.189, 1.522), (0.179, 1.546),
              (0.168, 1.543), (0.143, 1.498), (0.112, 1.525), (0.088, 1.480)],
    }, spans, start=26.0, wobble=sag), lambda j, k: "jacket_lining" if k in (7, 8, 9) else "jacket_trim" if k == 6
        else "jacket_main" if abs(j - (spans - 2) / 2) < 2.1 else "jacket_yoke", "hood")

    everything = kit.join([kit.copy(jacket), kit.copy(neck)], "under")
    pieces = [neck, hood, hem]
    # The flap over the front zip, with the zip showing at its free edge
    pieces.append(band([(0, 0.2, 0.808), (0, 0.2, 0.90), (0, 0.2, 1.00), (0, 0.2, 1.10), (0, 0.2, 1.22), (0, 0.2, 1.34),
                        (0, 0.15, 1.43), (0, 0.12, 1.49), (0, 0.10, 1.552)],
                       [(-0.022, -0.002), (-0.020, 0.0040), (0.014, 0.0055), (0.016, 0.0028), (0.026, 0.0024), (0.027, -0.002)],
                       ["jacket_main", "jacket_main", "jacket_main", "jacket_trim", "jacket_trim", "jacket_trim"],
                       everything, steps=17, name="flap"))
    for sign in (1, -1):
        pieces.append(band(turned([on_body(20, 1.295), on_body(26, 1.220), on_body(31, 1.140)], sign),
                           ZIP, "jacket_trim", everything, steps=5, name="pocket"))
        pieces.append(band(turned([on_body(90, 1.21), on_body(90, 1.30), on_arm(0.22, 270), on_arm(0.44, 268)], sign),
                           ZIP, "jacket_trim", everything, steps=7, name="pit_zip"))
        pieces.append(band(turned([on_arm(1.80, a, 0.05) for a in (75, 110, 145, 175)], sign),
                           [(-0.012, -0.002), (-0.011, 0.0035), (0.011, 0.0035), (0.012, -0.002)],
                           "jacket_trim", everything, steps=5, name="cuff_tab"))
        pieces.append(cord_lock(everything, on_body(78 * sign, 0.812)))
    pieces.append(cord_lock(everything, Vector((-0.021, 0.12, 1.522)), hang=0.030))
    pieces.append(band([on_body(21, 1.325), on_body(31, 1.321)], LABEL, "jacket_mark", everything, steps=3, name="mark"))
    kit.remove(everything)
    whole = wear(jacket, pieces, body, "jacket_shell")
    kit.remove(fine)
    return whole


def off_leg(p):
    """(degrees round the leg as in on_leg, how far down it) for a place on either leg"""
    t = (rig.UPPER_LEG.z - p.z) / (rig.UPPER_LEG.z - rig.LOWER_LEG.z)
    t = t if t < 1 else 1 + (rig.LOWER_LEG.z - p.z) / (rig.LOWER_LEG.z - rig.FOOT.z)
    middle = down_leg(t)
    return math.degrees(math.atan2(abs(p.x) - middle.x, p.y - middle.y)), t


def inner_thigh(top, bottom):
    """Fills the crotch: at the top of the legs the cloth of the two all but touches"""
    return kit.limb([(Vector((0.052, -0.006, 0.850)), top, 0.072), (Vector((0.058, -0.002, 0.770)), top, 0.074),
                     (Vector((0.070, 0.004, 0.680)), bottom, 0.066), (Vector((0.090, 0.010, 0.590)), bottom * 0.9, 0.056)],
                    14, "inner_thigh", up=(0, 1, 0))


@kit.part("trousers_shell", budget=2600)
def trousers_shell(body):
    """Shell trousers with reinforced knees and kick patches"""
    seat = kit.loft([
        kit.ring((0, 0.000, 0.806), 0.080, 0.070, 0.092),
        kit.ring((0, -0.002, 0.845), 0.158, 0.106, 0.130),
        kit.ring((0, -0.002, 0.910), 0.174, 0.112, 0.134),
        kit.ring((0, 0.000, 0.980), 0.158, 0.106, 0.118),
        kit.ring((0, 0.000, 1.040), 0.148, 0.102, 0.104),
    ], "seat")
    leg = kit.limb([
        (rig.UPPER_LEG + Vector((-0.012, -0.004, 0.030)), 0.080, 0.094, 0.108),
        (down_leg(0.12), 0.086, 0.094, 0.102),
        (down_leg(0.45), 0.084, 0.090, 0.090),
        (down_leg(0.80), 0.076, 0.081, 0.075),
        (down_leg(1.00), 0.075, 0.082, 0.072),
        (down_leg(1.25), 0.074, 0.073, 0.080),
        (down_leg(1.55), 0.075, 0.073, 0.081),
        (down_leg(1.90), 0.077, 0.077, 0.083),
    ], 20, "leg", up=(0, 1, 0))
    inside = inner_thigh(0.056, 0.050)
    fine = kit.fuse([seat, leg, kit.mirror(leg), inside, kit.mirror(inside)], "trousers_shell", voxel=0.0065, rounds=3)
    side = [
        # Drawn from the crotch round the thigh
        ([(0.022, 0.09, 0.800), (0.085, 0.12, 0.735), (0.165, 0.06, 0.690)], 0.015, 0.008, "end"),
        ([(0.020, 0.08, 0.770), (0.070, 0.12, 0.680), (0.110, 0.11, 0.600)], 0.015, 0.008, "end"),
        ([(0.020, -0.08, 0.790), (0.080, -0.12, 0.715), (0.160, -0.06, 0.660)], 0.016, 0.009, "end"),
        ([(0.022, -0.06, 0.740), (0.075, -0.10, 0.650), (0.120, -0.08, 0.590)], 0.015, 0.008, "end"),
        # Squeezed behind the knee
        ([on_leg(0.96, 172), on_leg(0.90, 125), on_leg(0.80, 82)], 0.012, 0.009, "end"),
        ([on_leg(0.93, 188), on_leg(0.88, 235), on_leg(0.80, 280)], 0.012, 0.009, "end"),
        ([on_leg(1.04, 185), on_leg(1.09, 128), on_leg(1.18, 80)], 0.012, 0.009, "end"),
        ([on_leg(1.08, 175), on_leg(1.13, 235), on_leg(1.23, 285)], 0.012, 0.008, "end"),
        # Hanging from the knee, then piling up on the boot
        ([on_leg(1.16, 300), on_leg(1.26, 0), on_leg(1.38, 60)], 0.014, 0.007),
        ([on_leg(1.28, 250), on_leg(1.38, 185), on_leg(1.46, 110)], 0.014, 0.008),
        ([on_leg(1.44, 330), on_leg(1.51, 30), on_leg(1.46, 90)], 0.012, 0.008),
        ([on_leg(1.55, 285), on_leg(1.60, 345), on_leg(1.54, 50)], 0.012, 0.009),
        ([on_leg(1.54, 110), on_leg(1.61, 175), on_leg(1.55, 240)], 0.012, 0.009),
    ]
    draw_folds(fine, side + other_side(side, seed=9))
    kit.push(fine, lambda p, n: 0.003 * kit.crumple(p, 0.09, 4))
    # The jacket hides the top of them: they keep out of its way there
    kit.push(fine, lambda p, n: -0.010 * kit.ease(0.80, 0.85, p.z))
    trousers = kit.copy(fine, "trousers_shell")
    kit.reduce(trousers, 1800, keep_look=False)

    def knee(p):
        angle, _ = off_leg(p)
        return 1.0 - (abs(p.z - 0.505) / 0.120) ** 4 - (abs(angle) / 66.0) ** 4 if p.z < 0.75 else -1.0

    def kick(p):
        angle, _ = off_leg(p)
        return 1.0 - (max(0.0, p.z - 0.20) / 0.170) ** 4 - (abs(angle + 100.0) / 62.0) ** 4 if angle < 60 else -1.0

    for line in (knee, kick):
        cut_along(trousers, line)
    kit.paint(trousers, "trousers_main")
    kit.paint(trousers, "trousers_panel", lambda c, n: knee(c) > 0 or kick(c) > 0)
    hems = [trim_hem(trousers, lambda p: 0.200, "trousers_panel", "trousers_panel", n=18, deep=0.05,
                     middle=(0.107 * sign, -0.005), across=0.095) for sign in (1, -1)]
    kit.look_like(trousers, fine)
    pieces = [*hems]
    for sign in (1, -1):
        seam = [on_leg(t, 96) for t in (0.30, 0.55, 0.80, 1.05, 1.30, 1.55, 1.73)]
        pieces.append(band(turned(seam, sign), ZIP, "trousers_panel", trousers, steps=12, name="side_zip"))
    # On the left thigh: the map's pocket is on the right one
    pocket = turned([on_leg(t, 50) for t in (0.36, 0.52, 0.70)], -1)
    pieces.append(band(pocket, ZIP, "trousers_trim", trousers, steps=4, name="pocket"))
    whole = wear(trousers, pieces, body, "trousers_shell", only=TROUSER_BONES)
    kit.remove(fine)
    return whole
