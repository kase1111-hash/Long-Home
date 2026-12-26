"""Boots: double mountaineering boots with a built-in gaiter, and ski touring
boots.

Both stand on the same sole (outline()), so that any crampon fits either.
Everything is modelled for the right foot and mirrored."""

import math

import bmesh
from mathutils import Vector

import kit
import rig
from parts.hands import crisp, left_too, webbing

SOLE = 0.034            # top of the sole, where the upper starts
HEEL, TOE = -0.096, 0.212

# The right sole's outline, from the toe over the outer side to the heel, and
# back over the inner side: (from the foot's middle outward, forward)
_KEYS = [(-0.007, 0.212), (0.020, 0.204), (0.041, 0.182), (0.053, 0.146), (0.055, 0.105), (0.050, 0.060), (0.044, 0.015),
         (0.041, -0.030), (0.037, -0.066), (0.023, -0.089), (0.000, -0.096), (-0.023, -0.089), (-0.036, -0.066),
         (-0.039, -0.030), (-0.038, 0.015), (-0.041, 0.060), (-0.047, 0.105), (-0.049, 0.146), (-0.044, 0.182), (-0.030, 0.204)]


def middle(y):
    """x of the foot's middle line: the feet point a little outward"""
    return rig.FOOT.x + (y - rig.FOOT.y) * 0.05


def outline(n, grow=0.0, welt=0.0):
    """The sole seen from above: n points from the toe round by the outer side,
    grown by a little. welt: how much further it sticks out at toe and heel,
    for a crampon's bails"""
    path = kit.resample([(x, y, 0) for x, y in _KEYS], n, closed=True)
    points = []
    for i, p in enumerate(path):
        d = (path[(i + 1) % n] - path[i - 1]).normalized()
        ledge = welt * (kit.ease(0.165, 0.200, p.y) + kit.ease(-0.055, -0.085, p.y))
        q = p + Vector((-d.y, d.x, 0)) * (grow + ledge)
        points.append(Vector((middle(q.y) + q.x, q.y)))
    return points


def half_width(y, side):
    """How far the sole reaches at y, on the outer (1) or the inner (-1) side"""
    keys = sorted((k[1], abs(k[0])) for k in _KEYS if k[0] * side > 0 or k[1] in (HEEL, TOE))
    for (y0, w0), (y1, w1) in zip(keys, keys[1:]):
        if y0 <= y <= y1:
            return w0 + (w1 - w0) * (y - y0) / (y1 - y0)
    return 0.0


def spring(y):
    """The sole curls up a little under the toes"""
    return 0.006 * kit.ease(0.135, 0.215, y)


def follow(p):
    """What moves a boot: the foot, the shin above the ankle (higher in front
    than behind), and the toes a little: these soles hardly bend"""
    shin = kit.ease(0.092, 0.178, p.z - 0.25 * (p.y - rig.FOOT.y))
    toes = 0.25 * kit.ease(0.075, 0.165, p.y)
    return {"RightLowerLeg": shin, "RightFoot": (1 - shin) * (1 - toes), "RightToes": (1 - shin) * toes}


def pair(pieces, name):
    """Pieces of the right boot -> both, bound"""
    for piece in pieces:
        if not piece.get("own_normals"):
            crisp(piece)
    right = kit.join(pieces, name)
    rig.bind_by(right, follow)
    return left_too(right, name)


def fan(rings, n, flat=3.4, between=3, name="skin"):
    """A boot's skin. Its rings open like a fan round the instep: upright at
    the toes, level at the shin. rings: ((y, z) in front or on top, (y, z)
    behind or below, half width); more are put between them. flat: how square
    the lower half of a ring is. Near the sole it keeps inside the outline."""
    keys = [(*front, *back, wide) for front, back, wide in rings]
    full = []
    for i in range(len(keys) - 1):
        k0, k1, k2, k3 = (keys[max(0, min(len(keys) - 1, i + j))] for j in (-1, 0, 1, 2))
        for step in range(between):
            t = step / between
            full.append([0.5 * (2 * q1 + (q2 - q0) * t + (2 * q0 - 5 * q1 + 4 * q2 - q3) * t * t
                                + (3 * q1 - q0 - 3 * q2 + q3) * t ** 3) for q0, q1, q2, q3 in zip(k0, k1, k2, k3)])
    full.append(list(keys[-1]))
    loops = []
    for y0, z0, y1, z1, wide in full:
        a, b = Vector((0, y0, z0)), Vector((0, y1, z1))
        centre, reach = (a + b) * 0.5, (a - b) * 0.5
        level = kit.ease(0.6, 0.98, abs(reach.normalized().y))      # a ring of the shaft is a plain oval
        loop = []
        for i in range(n):
            t = math.tau * i / n
            s, c = math.sin(t), math.cos(t)
            square = 2.3 if c >= 0 else flat + (2.3 - flat) * level
            r = (abs(s) ** square + abs(c) ** square) ** (-1.0 / square)
            p = centre + reach * (c * r)
            side = 1 if s >= 0 else -1
            low = kit.ease(0.100, 0.050, p.z)
            x = wide * (1 + 0.16 * low * max(0.0, -c)) * abs(s) * r
            limit = half_width(max(HEEL + 0.004, min(TOE - 0.004, p.y)), side) - 0.003
            loop.append(Vector((middle(p.y) + side * (x + (min(x, limit) - x) * low), p.y, p.z)))
        loops.append(loop)
    return kit.loft(loops, name)


def outermost(trees, angle, y, z, lean=90.0, lift=0.0):
    """See Upper.on(): the same for whichever of several skins lies outside"""
    ahead = Vector((0, math.sin(math.radians(lean)), math.cos(math.radians(lean))))
    out = Vector((1, 0, 0)) * math.sin(math.radians(angle)) + ahead * math.cos(math.radians(angle))
    centre = Vector((middle(y), y, z))
    hits = [tree.ray_cast(centre + out * 0.3, -out) for tree in trees]
    hit, normal, _, _ = max((h for h in hits if h[0]), key=lambda h: (h[0] - centre).dot(out))
    return hit + normal * lift, normal


class Upper:
    """A boot's upper: a skin in two finenesses, and layers cut out of it"""

    def __init__(self, fine, triangles):
        self.fine = fine
        self.coarse = kit.reduce(kit.copy(fine, "coarse"), triangles, keep_look=False)
        self.tree = kit.surface(fine)

    def layer(self, name, colour, keep, cuts, lift=0.0, lip=0.004):
        """What lies over the skin, or the skin itself: the faces for whose
        middle keep() holds, after cutting along planes (place, normal[,
        where to cut]), lifted off the skin and with its edge turned in (but
        not where the sole hides it)."""
        obj = kit.copy(self.coarse, name)
        mesh = bmesh.new()
        mesh.from_mesh(obj.data)
        for at, normal, *where in cuts:
            faces = [f for f in mesh.faces if not where or where[0](f.calc_center_median())]
            corners, sides = {v for f in faces for v in f.verts}, {e for f in faces for e in f.edges}
            bmesh.ops.bisect_plane(mesh, geom=[*corners, *sides, *faces], dist=4e-4,
                                   plane_co=Vector(at), plane_no=Vector(normal).normalized())
        mesh.normal_update()
        moves = {v: v.normal.copy() for v in mesh.verts}
        bmesh.ops.delete(mesh, geom=[f for f in mesh.faces if not keep(f.calc_center_median())], context="FACES")
        for v in mesh.verts:
            v.co += moves[v] * lift
        turned = mesh.faces.layers.int.new("lip")
        if lift and lip:
            edges = [e for e in mesh.edges if e.is_boundary and min(v.co.z for v in e.verts) > SOLE + 0.002]
            before = set(mesh.faces)
            made = bmesh.ops.extrude_edge_only(mesh, edges=edges)["geom"]
            for v in made:
                if isinstance(v, bmesh.types.BMVert):
                    v.co += self.normal(v.co) * -lip
            for f in set(mesh.faces) - before:
                f[turned] = 1
        mesh.to_mesh(obj.data)
        mesh.free()
        obj.data.update()
        # Shaded like the fine skin, but for the edges
        crisp(obj, 50)
        own = {}
        for face, mark in zip(obj.data.polygons, obj.data.attributes["lip"].data):
            if mark.value:
                own.update({i: Vector(obj.data.corner_normals[i].vector) for i in face.loop_indices})
        obj.data.attributes.remove(obj.data.attributes["lip"])
        model = kit.copy(self.fine, "model")
        kit.look_like(obj, model)
        kit.remove(model)
        obj.data.normals_split_custom_set([own.get(i, Vector(n.vector)) for i, n in enumerate(obj.data.corner_normals)])
        return kit.paint(obj, colour)

    def normal(self, p):
        return self.tree.find_nearest(p)[1]

    def on(self, angle, y, z, lean=90.0, lift=0.0):
        """A place on the outside, seen from the foot's middle at (y, z), and
        which way it faces. angle: degrees from the front round by the outer
        side. lean: where that front is, 90 forward, 0 straight up, so that a
        strap can go over the instep."""
        return outermost([self.tree], angle, y, z, lean, lift)

    def belt(self, places, width, thick, colour, lift=0.0):
        """Webbing over places as for on(), given as tuples"""
        return webbing([self.on(*q, lift=lift + thick * 0.5) for q in places], width, thick, colour)

    def done(self):
        kit.remove(self.fine, self.coarse)


def stack(levels, n, name="sole"):
    """Outlines of the sole on top of each other: (z, grown by, welt)"""
    loops = []
    for z, grow, welt in levels:
        flat = kit.ease(0.030, 0.060, z)
        loops.append([Vector((p.x, p.y, z + spring(p.y) * (1.0 - flat))) for p in outline(n, grow, welt)])
    return kit.loft(loops, name)


def lugs(count, inset, size):
    """Blocks of rubber round the sole's edge, with a gap under the arch, and
    bars across the middle"""
    blocks = []
    edge = outline(count, -inset)
    for i, p in enumerate(edge):
        if -0.040 < p.y < 0.040:
            continue
        ahead = edge[(i + 1) % count] - edge[i - 1]
        blocks.append((p, size, math.degrees(math.atan2(ahead.y, ahead.x))))
    blocks += [(Vector((middle(y), y)), (0.040, 0.014), 0) for y in (-0.055, 0.075, 0.110, 0.145)]
    made = []
    for p, (long, wide), turn in blocks:
        block = kit.box((long, wide, 0.013), (p.x, p.y, 0.0065 + spring(p.y)), turn=(0, 0, turn))
        made.append(kit.slice_open(block, (0, 0, 0.0125), (0, 0, 1), drop="above"))
    return kit.paint(kit.join(made, "lugs"), "boots_sole")


UPPER = [  # front or top, behind or below, half width
    ((0.206, 0.055), (0.207, 0.030), 0.022), ((0.200, 0.077), (0.203, 0.028), 0.037), ((0.183, 0.091), (0.186, 0.028), 0.046),
    ((0.153, 0.102), (0.158, 0.028), 0.050), ((0.120, 0.112), (0.118, 0.028), 0.050), ((0.092, 0.124), (0.080, 0.028), 0.048),
    ((0.069, 0.140), (0.036, 0.028), 0.046), ((0.054, 0.158), (-0.012, 0.028), 0.045), ((0.046, 0.174), (-0.070, 0.028), 0.045),
    ((0.043, 0.186), (-0.091, 0.050), 0.046), ((0.043, 0.196), (-0.087, 0.090), 0.047), ((0.044, 0.206), (-0.077, 0.135), 0.048),
    ((0.046, 0.220), (-0.070, 0.180), 0.049), ((0.049, 0.242), (-0.066, 0.224), 0.050), ((0.051, 0.270), (-0.063, 0.262), 0.050),
    ((0.053, 0.300), (-0.060, 0.300), 0.049)]
SHELL = [  # a boxier toe, a cuff leaning forward; the instep as high, for one strap has to fit both
    ((0.206, 0.057), (0.207, 0.030), 0.028), ((0.202, 0.076), (0.204, 0.028), 0.043), ((0.186, 0.089), (0.188, 0.028), 0.050),
    ((0.154, 0.100), (0.158, 0.028), 0.052), ((0.121, 0.110), (0.118, 0.028), 0.052), ((0.093, 0.122), (0.082, 0.028), 0.050),
    ((0.070, 0.139), (0.036, 0.028), 0.047), ((0.054, 0.159), (-0.012, 0.028), 0.046), ((0.047, 0.177), (-0.070, 0.028), 0.045),
    ((0.045, 0.190), (-0.091, 0.050), 0.046), ((0.045, 0.201), (-0.088, 0.090), 0.046), ((0.046, 0.212), (-0.078, 0.135), 0.047),
    ((0.048, 0.226), (-0.070, 0.180), 0.048), ((0.051, 0.246), (-0.064, 0.224), 0.049), ((0.053, 0.272), (-0.059, 0.262), 0.049),
    ((0.054, 0.300), (-0.055, 0.300), 0.048)]
# Where the gaiter starts, and where a ski boot's cuff turns on its shell: a
# place on the line, and the way up from it
SEAM = Vector((0, 0.0, 0.119)), Vector((0, -0.10, 1.0))
HINGE = Vector((0, 0.0, 0.128)), Vector((0, -0.36, 1.0))
LAYER = 0.0025          # how far the rand, the gaiter and the ski boot's shell stand off the skin
CUFF = 0.0055


def above(line, p):
    """Whether p is above a slanting line such as SEAM"""
    at, up = line
    return (p - at).dot(up) > 0


def outsides():
    """What has to fit round either boot is laid over these: the skins of
    both, as thick as their layers"""
    trees = []
    for rings, flat, lift in ((UPPER, 3.4, lambda p: LAYER if p.z < 0.07 or above(SEAM, p) else 0.0),
                              (SHELL, 3.8, lambda p: CUFF if above(HINGE, p) else LAYER)):
        skin = kit.push(fan(rings, 24, flat, between=2), lambda p, _normal, lift=lift: lift(p))
        trees.append(kit.surface(skin))
        kit.remove(skin)
    return trees


@kit.part("boots", budget=3000, shade=0.08)
def boots(body):
    """Double mountaineering boots with a built-in gaiter"""
    skin = fan(UPPER, 32)

    def folds(p, _normal):
        """Cloth folds where the ankle bends, more in front than behind"""
        ankle = kit.ease(0.128, 0.150, p.z) * kit.ease(0.220, 0.185, p.z)
        wave = math.sin((p.z + 0.35 * p.y) * 300 + 2.0 * kit.crumple(p, 0.06, 2) + 6 * (p.x - 0.108))
        dents = 0.0014 * kit.crumple(p, 0.035, 6) * kit.ease(0.07, 0.13, p.z)
        return 0.0022 * ankle * wave * (1.0 if p.y > -0.01 else 0.7) + dents

    upper = Upper(kit.push(skin, folds), 450)
    # The gaiter lies over the foot; the rand rises round the toes and the heel
    planes = [((0, 0, 0.050), (0, 0, 1)), ((0, 0.150, 0.050), (0, -0.40, 1)), ((0, -0.030, 0.050), (0, 0.55, 1))]
    toes, heel = (lambda c: c.y > 0.12), (lambda c: c.y < 0.0)
    cuts = [planes[0], (*planes[1], toes), (*planes[2], heel)]
    # Two straps of the shell run from the instep down to the arch
    stays = [((0, y, 0.060), (0, 1.0, -0.62), lambda c: not in_rand(c)) for y in (0.000, 0.020, 0.044, 0.064)]

    def in_rand(c):
        return any((c - Vector(at)).dot(Vector(n)) < 0 for at, n in planes)

    def in_stay(c):
        return sum((c - Vector(at)).dot(Vector(n)) > 0 for at, n, _ in stays) in (1, 3)

    foot = upper.layer("foot", "boots_main", lambda c: not above(SEAM, c) and not in_rand(c), [SEAM, *cuts, *stays])
    kit.paint(foot, "boots_panel", lambda c, n: in_stay(c))
    gaiter = upper.layer("gaiter", "gaiter_main", lambda c: above(SEAM, c), [SEAM], LAYER)
    band = upper.layer("rand", "boots_panel", lambda c: in_rand(c) and c.z > SOLE - 0.004, cuts, LAYER)
    # The gaiter's zip, and a loop to pull the boot on by
    zip_ = upper.belt([(66, 0.008, 0.152), (82, 0.000, 0.176), (94, -0.006, 0.205), (100, -0.006, 0.245), (104, -0.004, 0.292)],
                      0.013, 0.005, "gaiter_trim", 0.0015)
    loop = upper.belt([(180, -0.02, 0.130), (180, -0.02, 0.160), (180, -0.02, 0.190)], 0.016, 0.007, "gaiter_trim", 0.002)
    upper.done()
    sole = stack([(0.011, -0.003, 0), (0.022, 0.0, 0), (0.026, 0.0015, 0.005), (0.033, 0.0015, 0.005), (0.035, -0.003, 0)], 24)
    kit.paint(sole, "boots_sole")
    return pair([foot, gaiter, band, zip_, loop, sole, lugs(20, 0.010, (0.021, 0.018))], "boots")


@kit.part("boots_ski", budget=3000, shade=0.08)
def boots_ski(body):
    """Ski touring boots: a plastic shell and cuff, buckles, a lever for walking at the back"""
    upper = Upper(fan(SHELL, 32, flat=3.8), 362)
    # The cuff turns on the shell at the ankle; both are open in front, over the liner's tongue
    gap, end = 0.013, 0.140
    slope = Vector((1, -0.05, 0))
    slot = [((middle(0) + gap, 0, 0), slope, lambda c: c.y > 0.0), ((middle(0) - gap, 0, 0), slope, lambda c: c.y > 0.0),
            ((0, end, 0), (0, 1, 0), lambda c: c.z > 0.08 and abs(c.x - middle(c.y)) < 0.03)]

    def in_slot(c):
        return abs(c.x - middle(c.y)) < gap and 0.0 < c.y < end and c.z > 0.08

    tongue = upper.layer("tongue", "boots_panel", in_slot, slot)
    shell = upper.layer("shell", "boots_shell", lambda c: not in_slot(c) and not above(HINGE, c) and c.z > SOLE - 0.004,
                        [HINGE, *slot], LAYER, 0.005)
    cuff = upper.layer("cuff", "boots_shell", lambda c: not in_slot(c) and above(HINGE, c), [HINGE, *slot], CUFF, 0.007)
    # Buckles: a ladder strap over the gap, and on the outer side its lever.
    # Between the second and the third there is room for a crampon's strap.
    fittings = []
    for (y, z, lean), reach, lift in (((0.108, 0.055, 14), 58, 0.003), ((0.040, 0.078, 34), 62, 0.004),
                                      ((-0.005, 0.178, 84), 70, 0.006)):
        ladder = [(a, y, z, lean) for a in range(-reach, 31, (reach + 30) // 4)]
        lever = [(a, y, z, lean) for a in (20, (20 + reach) / 2, reach)]
        fittings.append(upper.belt(ladder, 0.012, 0.003, "strap", lift))
        fittings.append(upper.belt(lever, 0.016, 0.006, "alloy", lift + 0.001))
    # The lever that frees the cuff for walking, and the hinge's rivets
    fittings.append(upper.belt([(180, -0.02, z) for z in (0.122, 0.150, 0.190, 0.232)], 0.016, 0.009, "boots_panel", 0.005))
    fittings.append(upper.belt([(180, -0.02, z) for z in (0.145, 0.175)], 0.010, 0.007, "alloy", 0.013))
    for side in (90, -90):
        p, normal = upper.on(side, -0.018, 0.122, lift=0.003)
        fittings.append(kit.paint(kit.cylinder(p, p + normal * 0.005, 0.0095, 0.008, 7), "alloy"))
        # and what the binding's pins hold on to
        p, normal = upper.on(side * 0.3, 0.150, 0.047)
        fittings.append(kit.paint(kit.cylinder(p, p + normal * 0.005, 0.0045, sides=5), "steel"))
    upper.done()
    sole = stack([(0.010, -0.003, 0), (0.022, 0.0, 0), (0.026, 0.0015, 0.005), (0.034, 0.0015, 0.005), (0.036, -0.003, 0)], 24)
    kit.paint(sole, "boots_sole")
    return pair([shell, cuff, tongue, *fittings, sole, lugs(18, 0.008, (0.026, 0.018))], "boots_ski")
