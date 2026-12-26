"""The climber's head: a plain, weathered adult.

The face is sculpted as a field: simple solids (a skull, a jaw, a nose's
bridge) melted into one another and carved, so that `field(p)` says how far a
place is from the skin. Rays from inside the head find the skin; the mesh that
gives is reduced, cut along the borders of lips, lids and hair so that the paint
is clean, and shaded with the field's own slope.

The sculpture is in millimetres: x to the climber's right, y forward, z above the
joint of the head (`rig.HEAD`). Only the right half is made; the left mirrors it.
"""

import math

import bmesh
import numpy as np
from mathutils import Vector, geometry

import kit
import palette
import rig

MM = 0.001


def world(p):
    """A place in the sculpture, in the climber's metres"""
    return Vector((p[0] * MM, p[1] * MM, rig.HEAD.z + p[2] * MM))


def sculpture(points):
    """The climber's metres into the sculpture's millimetres (an array of points)"""
    return (np.asarray(points, dtype=float) - np.array([0.0, 0.0, rig.HEAD.z])) / MM


def build(points, faces, colours):
    """A painted mesh from places in the sculpture. colours: one name, or one for each face"""
    obj = kit.new("piece", [world(q) for q in points], faces)
    layer = obj.data.attributes.new("slot", "INT", "FACE")
    for i in range(len(faces)):
        layer.data[i].value = palette.INDEX[colours if isinstance(colours, str) else colours[i]] + 1
    return obj


def bands(rings, colours, closed=True, cap=None):
    """Bands of quads between rings of equal count. colours: one name, or for
    each band a name or a function of the column. cap: closes the last ring in that colour"""
    n = len(rings[0])
    faces, slots = [], []
    for j in range(len(rings) - 1):
        colour = colours if isinstance(colours, str) else colours[j]
        for i in range(n if closed else n - 1):
            k = (i + 1) % n
            faces.append((j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i))
            slots.append(colour(i) if callable(colour) else colour)
    if cap:
        faces.append(tuple((len(rings) - 1) * n + i for i in range(n)))
        slots.append(cap)
    return kit.outward(build([q for ring in rings for q in ring], faces, slots))


def facing(obj, place):
    """Turn an open sheet so that its painted side looks toward a place (x, y, z)"""
    at = world(place)
    if sum((at - f.center).normalized().dot(f.normal) * f.area for f in obj.data.polygons) < 0:
        obj.data.flip_normals()
    return obj


def bend(stations, steps):
    """Points (of any size) with their corners rounded off (Catmull-Rom), `steps` to a span"""
    s = np.array(stations, dtype=float)
    s = np.vstack([2 * s[0] - s[1], s, 2 * s[-1] - s[-2]])
    result = []
    for i in range(1, len(s) - 2):
        for t in (k / steps for k in range(steps)):
            result.append(0.5 * (2 * s[i] + (s[i + 1] - s[i - 1]) * t
                                 + (2 * s[i - 1] - 5 * s[i] + 4 * s[i + 1] - s[i + 2]) * t * t
                                 + (3 * s[i] - s[i - 1] - 3 * s[i + 1] + s[i + 2]) * t ** 3))
    return [tuple(q) for q in [*result, s[-2]]]


# --------------------------------------------------------------- the field

def _ellipsoid(p, at, radii, square=2.0):
    """square above 2 gives it corners (a skull is flatter on top than an egg)"""
    q = np.abs(p - np.array(at, float)) / np.array(radii, float)
    if square != 2.0:
        return ((q ** square).sum(axis=1) ** (1.0 / square) - 1.0) * min(radii)
    k0 = np.linalg.norm(q, axis=1) + 1e-9
    k1 = np.linalg.norm(q / np.array(radii, float), axis=1) + 1e-9
    return k0 * (k0 - 1.0) / k1


def _cord(p, stations):
    """A rounded cord through (x, y, z, radius) stations"""
    best = np.full(len(p), 1e9)
    for a, b in zip(stations, stations[1:]):
        a, b = np.array(a, float), np.array(b, float)
        along = b[:3] - a[:3]
        t = np.clip(((p - a[:3]) @ along) / (along @ along), 0.0, 1.0)
        away = np.linalg.norm(p - a[:3] - t[:, None] * along, axis=1)
        best = np.minimum(best, away - (a[3] + (b[3] - a[3]) * t))
    return best


def _add(d, other, blend):
    """Melt a solid on, over `blend` millimetres"""
    h = np.maximum(blend - np.abs(d - other), 0.0) / blend
    return np.minimum(d, other) - h * h * blend * 0.25


def _carve(d, other, blend):
    return -_add(-d, other, blend)


# The eyeball, and the paths of what runs along the face: (x, y, z, radius)
EYE = (32.0, 76.5, 115.0)
EYE_RADIUS = 15.0
LID = 1.5
JAW = bend([(55, 6, 70, 9), (47, 17, 37, 9), (28, 62, 15, 11), (0, 84, 13, 11)], 4)
BROW = bend([(0, 96, 134, 8), (14, 96, 134.5, 8.5), (30, 91.5, 138, 8), (45, 80, 135, 7), (52, 69, 122, 6),
             (52, 66, 106, 6)], 3)
LID_FOLD = bend([(19, 93, 118, 1), (26, 97, 124, 1), (36, 96, 124.5, 1), (45, 87, 119, 1)], 3)
UPPER_LIP = bend([(0, 104, 55.5, 4.6), (9, 103.4, 56.2, 4.6), (18, 98, 54.2, 4), (27, 88.5, 50.8, 2.6)], 3)
LOWER_LIP = bend([(0, 101.8, 45.2, 5.2), (10, 100.8, 45.2, 5), (19, 95.8, 47, 4.2), (27, 88.5, 50, 2.6)], 3)
UNDER_EYE = bend([(17, 99, 107, 1), (24, 100, 101.5, 1.5), (35, 97, 99.5, 1.5), (47, 87, 104, 1)], 3)
FOLD = bend([(18, 106, 84, 3), (25, 99, 70, 3), (32, 91, 56, 3), (34, 86, 44, 2)], 3)


def field(points):
    """How far each place (n x 3, millimetres) is outside the skin"""
    p = np.array(points, dtype=float)
    p[:, 0] = np.abs(p[:, 0])

    # Skull: back, crown and forehead
    d = _ellipsoid(p, (0, -4, 145), (75, 84, 82), 2.35)
    d = _add(d, _ellipsoid(p, (0, 28, 146), (62, 75, 72)), 20)

    # The front of the face under it, cheeks, jaw and chin
    d = _add(d, _ellipsoid(p, (0, 44, 74), (57, 53, 64)), 16)
    d = _add(d, _ellipsoid(p, (30, 46, 74), (34, 44, 46)), 16)
    d = _add(d, _ellipsoid(p, (47, 24, 77), (20, 38, 42)), 18)
    d = _add(d, _cord(p, JAW), 24)
    d = _add(d, _ellipsoid(p, (0, 87, 17), (21, 15, 14)), 14)
    d = _carve(d, _ellipsoid(p, (82, 66, 148), (15, 26, 26)), 20)

    # Neck, its cords and the muscles of the nape
    neck = _cord(p, [(0, -14, -110, 61), (0, -8, -20, 55), (0, -3, 40, 52)])
    neck = _add(neck, _cord(p, [(56, -6, 78, 9), (40, 20, 8, 9), (13, 40, -72, 9)]), 12)
    neck = _add(neck, _cord(p, [(20, -44, 110, 16), (20, -45, 0, 16), (28, -54, -90, 20)]), 16)
    neck = _add(neck, _ellipsoid(p, (0, 45, -16), (9, 8, 14)), 14)
    d = _add(d, neck, 12)

    # Cheekbones, a slight hollow under them, the muzzle
    d = _add(d, _ellipsoid(p, (43, 64, 97), (20, 22, 13)), 20)
    d = _add(d, _cord(p, [(50, 62, 101, 5), (61, 34, 104, 4), (64, 6, 106, 4)]), 22)
    d = _carve(d, _ellipsoid(p, (76, 64, 60), (15, 20, 24)), 28)
    d = _add(d, _ellipsoid(p, (0, 79, 55), (32, 27, 27)), 18)

    # Brow and the outer rim of the socket, the socket, the lids on the eyeball
    d = _add(d, _cord(p, BROW), 14)
    d = _carve(d, _ellipsoid(p, (31, 108, 115), (20, 17, 11)), 10)
    d = _add(d, np.linalg.norm(p - np.array(EYE), axis=1) - (EYE_RADIUS + LID), 5)
    d = _carve(d, _cord(p, LID_FOLD), 3)

    # Nose: bridge and tip, its sides, wings, the wall between the nostrils
    d = _add(d, _cord(p, [(0, 93, 126, 8), (0, 102, 110, 8), (0, 110, 96, 8.5), (0, 116, 86, 10)]), 11)
    d = _add(d, _cord(p, [(7, 90, 112, 6), (9, 99, 90, 8)]), 9)
    d = _add(d, _ellipsoid(p, (12, 105, 81), (7, 11, 8)), 5)
    d = _add(d, _cord(p, [(0, 105, 73, 4), (0, 116, 79, 4)]), 6)
    d = _carve(d, _ellipsoid(p, (6.5, 110, 73), (3.6, 6.5, 4)), 2)

    # Lips, the groove above them and the folds beside
    d = _carve(d, _cord(p, [(0, 114, 72, 4), (0, 115, 62, 4)]), 6)
    d = _add(d, np.minimum(_cord(p, UPPER_LIP), _cord(p, LOWER_LIP)), 5)
    d = _carve(d, _cord(p, FOLD), 10)
    d = _carve(d, _cord(p, UNDER_EYE), 6)

    # Short hair stands a little off the skin
    depth = -hairline(p)
    return d - 3.2 * _ease(0, 9, depth)


def _ease(a, b, x):
    """kit.ease for arrays"""
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def slope(points, step=0.8):
    """The skin's normal near each place"""
    p = np.asarray(points, dtype=float)
    n = np.stack([field(p + np.eye(3)[k] * step) - field(p - np.eye(3)[k] * step) for k in range(3)], axis=1)
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-12)


def cast(origins, directions, start=190.0):
    """Where rays meet the skin, coming in from `start` millimetres out"""
    t = np.full(len(origins), float(start))
    going = np.arange(len(origins))
    for _ in range(90):
        if not len(going):
            break
        d = field(origins[going] + directions[going] * t[going, None])
        t[going] = np.maximum(t[going] - d * 0.8, 1.0)
        going = going[(np.abs(d) > 0.02) & (t[going] > 1.0)]
    return origins + directions * t[:, None]


def from_front(places):
    """Points (x, z) as seen from the front, on the skin"""
    q = np.array([(x, 0.0, z) for x, z in places])
    return cast(q, np.tile((0.0, 1.0, 0.0), (len(q), 1)), start=150.0)


# ------------------------------------------------------- borders on the skin
#
# Each says on which side of a line a place is: below 0 inside.

# Height of the hairline by the angle round the head (0 front, 90 the ear)
HAIRLINE = [(-10, 190), (0, 190), (30, 188), (48, 177), (62, 158), (71, 140), (75, 122), (77, 101), (87, 98), (91, 126),
            (104, 126), (113, 98), (128, 62), (150, 50), (180, 46), (190, 46)]
AROUND = 1.3  # millimetres to a degree, about


def hairline(p):
    """The edge of the hair, measured on the head unrolled"""
    turn = np.degrees(np.arctan2(np.abs(p[:, 0]), p[:, 1] - 10.0))
    line = np.array(HAIRLINE, dtype=float) * (AROUND, 1.0)
    at = np.stack([turn * AROUND, p[:, 2]], axis=1)
    away = np.full(len(p), 1e9)
    for a, b in zip(line, line[1:]):
        t = np.clip(((at - a) @ (b - a)) / ((b - a) @ (b - a)), 0.0, 1.0)
        away = np.minimum(away, np.linalg.norm(at - a - t[:, None] * (b - a), axis=1))
    return np.where(p[:, 2] > np.interp(turn * AROUND, line[:, 0], line[:, 1]), -away, away)


def _oval(p, centre, wide, up, down, front):
    """An oval seen from the front (its middle in x, z), forward of y = front"""
    x = (np.abs(p[:, 0]) - centre[0]) / wide
    z = p[:, 2] - centre[1]
    away = np.sqrt(x * x + (z / np.where(z > 0, up, down)) ** 2) - 1.0
    return np.maximum(away * min(wide, up, down), front - p[:, 1])


def eye_place(p):
    """The part of the skin that is made separately round an eye"""
    return _oval(p, (32.5, 114.5), 23, 13.5, 14, 55)


def mouth_place(p):
    """The same round the mouth"""
    return _oval(p, (0, 50), 34, 19, 18, 70)


def flush(p):
    """Where wind and sun have been: over the nose from cheekbone to cheekbone"""
    x = np.stack([np.abs(p[:, 0]), p[:, 1], p[:, 2]], axis=1)
    nose = _ellipsoid(x, (0, 118, 93), (18, 22, 22))
    cheek = _ellipsoid(x, (39, 84, 91), (24, 24, 14))
    return _add(nose, cheek, 12)


# ------------------------------------------------------------- from field to mesh

# Rays start on the head's axis and fan out: (y, z, pitch in degrees, rows to the next)
FAN = [(-14, -100, 0, 14), (-6, -40, -14, 18), (4, 20, -38, 24), (10, 70, -44, 14), (10, 95, -44, 66),
       (12, 100, -8, 62), (10, 112, 24, 26), (4, 122, 90, 0)]


def _half(columns=110):
    """The right half of the head as a fine, even net"""
    rows = []
    for a, b in zip(FAN, FAN[1:]):
        rows += [[a[k] + (b[k] - a[k]) * i / a[3] for k in range(3)] for i in range(a[3])]
    rows.append(FAN[-1][:3])
    # Closer together at the front, where the face is
    turn = [math.pi * (0.62 * t + 0.38 * t ** 2.2) for t in (i / columns for i in range(columns + 1))]
    origins, directions = [], []
    for y, z, pitch in rows:
        level, rise = math.cos(math.radians(pitch)), math.sin(math.radians(pitch))
        for a in turn:
            origins.append((0.0, y, z))
            directions.append((math.sin(a) * level, math.cos(a) * level, rise))
    skin = cast(np.array(origins), np.array(directions))
    wide = columns + 1
    skin[::wide, 0] = skin[columns::wide, 0] = 0.0
    faces = []
    for j in range(len(rows) - 1):
        for i in range(columns):
            a = j * wide + i
            faces.append((a, a + wide, a + wide + 1, a + 1))
    half = kit.new("half", [world(q) for q in skin], faces)
    kit.weld(half, 2e-5)
    return half


def cut_along(obj, border, colour=None, snap=0.22, drop=False):
    """Cut a mesh along a curved border, border(places) -> below 0 inside, and
    paint what is inside, or drop it. Points that nearly lie on the border are
    moved there, so that no slivers are left. Returns the points on the border."""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    edges = list(mesh.edges)
    mesh.verts.index_update()
    value = border(sculpture([v.co[:] for v in mesh.verts]))
    level = {v: value[v.index] for v in mesh.verts}
    crossing = [e for e in edges if level[e.verts[0]] * level[e.verts[1]] < 0]
    a = np.array([e.verts[0].co[:] for e in crossing])
    b = np.array([e.verts[1].co[:] for e in crossing])
    sign = np.sign([level[e.verts[0]] for e in crossing])
    low, high = np.zeros(len(a)), np.ones(len(a))
    for _ in range(14):
        middle = (low + high) * 0.5
        same = np.sign(border(sculpture(a + (b - a) * middle[:, None]))) == sign
        low, high = np.where(same, middle, low), np.where(same, high, middle)
    where = {e: (float(t), Vector(p)) for e, t, p in zip(crossing, low, a + (b - a) * low[:, None])}
    for v in mesh.verts:
        best = None
        for e in v.link_edges:
            if e in where:
                t = where[e][0] if e.verts[0] is v else 1.0 - where[e][0]
                if t < snap and (best is None or t < best[0]):
                    best = (t, where[e][1])
        if best and (abs(v.co.x) > 1e-6 or abs(best[1].x) < 1e-6):
            v.co, level[v] = best[1], 0.0
    for e in crossing:
        p, q = e.verts
        if level[p] * level[q] < 0:
            t, at = where[e]
            _, middle = bmesh.utils.edge_split(e, p, t)
            middle.co, level[middle] = at, 0.0
    for face in list(mesh.faces):
        on = [v for v in face.verts if level[v] == 0.0]
        if len(on) == 2 and min(level[v] for v in face.verts) < 0 < max(level[v] for v in face.verts):
            bmesh.utils.face_split(face, *on)

    def is_inside(face):
        lowest = min(level[v] for v in face.verts)
        if lowest == 0.0 and all(level[v] == 0.0 for v in face.verts):
            lowest = border(sculpture([face.calc_center_median()[:]]))[0]
        return lowest < 0

    inside = [f for f in mesh.faces if is_inside(f)]
    points = [v.co.copy() for v in mesh.verts if level[v] == 0.0 and v.link_faces]
    if colour:
        slot = mesh.faces.layers.int["slot"]
        for f in inside:
            f[slot] = palette.INDEX[colour] + 1
    if drop:
        bmesh.ops.delete(mesh, geom=inside, context="FACES")
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return points


def _close_neck(obj):
    """A lid on the cut end of the neck"""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    low = rig.HEAD.z - 0.09
    rim = [e for e in mesh.edges if e.is_boundary and all(v.co.z < low for v in e.verts)]
    slot = mesh.faces.layers.int["slot"]
    for face in bmesh.ops.contextual_create(mesh, geom=rim)["faces"]:
        face[slot] = palette.INDEX["skin"] + 1
    mesh.to_mesh(obj.data)
    mesh.free()
    return obj


def shade_as_sculpted(obj):
    """Shade a reduced mesh with the slope of the sculpture itself"""
    normals = slope(sculpture([v.co[:] for v in obj.data.vertices]))
    for face in obj.data.polygons:
        face.use_smooth = True
    obj.data.normals_split_custom_set_from_vertices(normals.tolist())
    return obj


# ------------------------------------------------------------------ pieces

def within(q, loop):
    """Is a flat place inside a loop of flat points?"""
    odd = False
    for (ax, ay), (bx, by) in zip(loop, [*loop[1:], loop[0]]):
        if (ay > q[1]) != (by > q[1]) and q[0] < (bx - ax) * (q[1] - ay) / (by - ay) + ax:
            odd = not odd
    return odd


def _replace(skin, border, centre, rings, colours):
    """Take the skin out within a border and put rings of points there, the
    outermost first: around an eye or the mouth the mesh follows the opening."""
    rim = sculpture([v[:] for v in cut_along(skin, border, snap=0.35, drop=True)])
    rim = sorted((tuple(q) for q in rim), key=lambda q: math.atan2(q[0] - centre[0], q[2] - centre[1]))
    ring = [tuple(q) for q in rings[0]]
    # What is left between the old skin and the first ring, joined up as seen from the front
    points = [*rim, *ring]
    flat = [(q[0], q[2]) for q in points]
    loops = [list(range(len(rim))), list(range(len(rim), len(points)))]
    found = geometry.delaunay_2d_cdt([Vector(q) for q in flat], [], loops, 1, 1e-7)
    if len(found[0]) != len(points):
        raise ValueError("the first ring crosses the border")
    hole = flat[len(rim):]
    faces = [f for f in found[2] if not within(np.mean([flat[i] for i in f], axis=0), hole)]
    return [build(points, faces, "skin"), bands(rings, colours)]


def _almond(k, n, inner, outer, top, foot, skew):
    """A point on the outline of an eye or a mouth: 0 at the inner corner,
    over the top to the outer one and back below. (x, z)"""
    t = 2.0 * k / n
    upper = t <= 1.0
    u = t if upper else 2.0 - t
    u = 0.5 - 0.5 * math.cos(math.pi * u)
    peak = (4.0 * u * (1.0 - u)) ** 0.85 * (1.0 + (skew if upper else -skew) * (1.0 - 2.0 * u))
    base = inner[1] + (outer[1] - inner[1]) * u
    return (inner[0] + (outer[0] - inner[0]) * u, base + (top if upper else -foot) * peak)


def _eye(skin, n=20):
    """The right eye: lids, their rim, the eyeball"""
    def ring(out, more_up=1.0):
        return [_almond(k, n, (18.6 - out * 0.8, 113.4), (45.8 + out * 0.85, 114.4), 5.1 + out * more_up, 4.3 + out * 0.9, 0.12)
                for k in range(n)]

    edge = from_front(ring(0.0))
    rings = [from_front(ring(6.5, 0.9)), from_front(ring(3.4)), edge]
    pieces = _replace(skin, eye_place, (32.5, 114.5), rings, "skin")
    centre = np.array(EYE)
    toward = edge - centre
    inner = centre + toward / np.linalg.norm(toward, axis=1, keepdims=True) * (EYE_RADIUS - 0.5)
    rim = facing(bands([edge, inner], [lambda i: "eye_dark" if 0 < i < n // 2 else "skin_flush"]), (32, 95, 115))
    # The eyeball: only its front, looking straight ahead
    circles, sides = [], 14
    for degrees in (0.01, 9.5, 24, 44, 72):
        r, a = EYE_RADIUS, math.radians(degrees)
        bulge = 0.5 if degrees < 20 else 0.0
        circles.append([centre + np.array((math.sin(math.tau * k / sides) * math.sin(a) * r, math.cos(a) * r + bulge,
                                           math.cos(math.tau * k / sides) * math.sin(a) * r)) for k in range(sides)])
    ball = bands(circles, ["eye_dark", "eye_iris", "eye_white", "eye_white"])
    kit.weld(ball, 2e-5)
    return pieces, [rim, ball]


def _mouth(skin, n=24):
    """Lips: rings from the skin round them down to the line between them"""
    def ring(half, top, foot, bow=0.0):
        places = []
        for k in range(n):
            t = math.tau * k / n
            s, c = math.sin(t), math.cos(t)
            x = half * math.copysign(abs(s) ** 0.9, s)
            u = min(1.0, abs(x) / half)
            z = 50.6 + (top if c > 0 else -foot) * (1.0 - u ** 1.7) ** 0.9 * (1.0 if abs(c) > 1e-6 else 0.0) - 0.6 * u
            if c > 0 and bow:
                z += bow * (math.exp(-((abs(x) - 5.0) / 3.5) ** 2) - 0.8 * math.exp(-(x / 2.6) ** 2))
            places.append((x, z))
        return places

    rings = [from_front(ring(30.5, 13.0, 14.0)), from_front(ring(26.5, 7.0, 8.6, 0.9)), from_front(ring(25.5, 3.6, 5.0, 0.4)),
             from_front(ring(25, 0.45, 0.45))]
    rings.append(rings[-1] * np.array((1, 0, 0)) + np.array((0, 1, 0)) * (rings[-1][:, 1:2] - 5.0) + np.array((0, 0, 50.4)))
    return _replace(skin, mouth_place, (0.0, 50.0), rings, ["skin", "lips", "lips", "eye_dark"])


def _skin(triangles):
    """The right half of the head's skin, painted, before eye and mouth are put in"""
    half = _half()
    # Few triangles where a hat or a collar will be, many where the face is
    places = sculpture([v.co[:] for v in half.data.vertices])
    face = _ease(40, 85, places[:, 1]) * _ease(-10, 10, places[:, 2]) * (1 - _ease(142, 160, places[:, 2]))
    face = 0.02 + 0.9 * face
    group = half.vertex_groups.new(name="face")
    for i, w in enumerate(face):
        group.add([i], float(w), "REPLACE")
    kit.modify(half, "DECIMATE", ratio=triangles * 0.5 / kit.count(half), use_collapse_triangulate=True,
               vertex_group="face", vertex_group_factor=0.001, invert_vertex_group=True)
    half.vertex_groups.clear()
    for v in half.data.vertices:
        if abs(v.co.x) < 0.0004:
            v.co.x = 0.0
    kit.paint(half, "skin")
    cut_along(half, flush, "skin_warm")
    cut_along(half, lambda p: np.maximum(flush(p) + 5, np.abs(p[:, 0]) - 24), "skin_flush")
    cut_along(half, hairline, "hair")
    return half


# The ear, looked at from the side: its outline as (angle: 0 front, 90 up; radius)
EAR_OUTLINE = [(0, 11), (30, 13), (60, 22), (80, 29), (100, 31.5), (125, 30), (150, 25.5), (180, 21), (210, 20), (235, 22.5),
               (255, 26), (275, 28), (295, 24.5), (315, 17), (335, 13), (360, 11)]
# and how far it stands out from its own plane, from the middle to the edge
# and round to the back, in five directions
EAR_ACROSS = (0.0, 0.25, 0.42, 0.56, 0.70, 0.84, 0.94, 1.0, 0.96, 0.72, 0.35)
EAR_RELIEF = {0: (-9, -9, -6, 0, 2.5, 1, -2, -6, -8, -10, -12), 55: (-9, -8, -3, 0, 0, 1.5, 3, 0, -3, -8, -12),
              100: (-9, -8, -1, 2, 0, 0.5, 4.5, 2.5, -1, -4.5, -12), 180: (-9, -9, -6, 2, 3, 0.5, 4.5, 2.5, -1, -4.5, -12),
              265: (-9, -8, -4, 2.5, 1.5, 2, 2, 0, -2, -3.5, -12), 320: (-9, -8, -6, 1, 2, 1, -1, -5, -7, -10, -12),
              360: (-9, -9, -6, 0, 2.5, 1, -2, -6, -8, -10, -12)}


def _ear(triangles=150):
    """The right ear: rim, inner ridge, bowl and lobe, sunk into the side of the head"""
    side = cast(np.array([[0.0, 4, 102]]), np.array([[1.0, 0, 0]]))[0]
    out, tilt = math.radians(19), math.radians(9)
    ahead = np.array([-math.sin(out), math.cos(out), 0.0])
    up = np.array([0.0, -math.sin(tilt), math.cos(tilt)])
    away = np.cross(ahead, up)
    middle = side + (6.0, 0, 0)
    angles = [360.0 * k / 24 for k in range(24)]
    at = sorted(EAR_RELIEF)
    rings = []
    for j, s in enumerate(EAR_ACROSS):
        ring = []
        for a in angles:
            r = s * np.interp(a, *np.array(EAR_OUTLINE, float).T)
            h = np.interp(a, at, [EAR_RELIEF[k][j] for k in at])
            ring.append(middle + ahead * (r * math.cos(math.radians(a))) + up * (r * math.sin(math.radians(a))) + away * h)
        rings.append(ring)
    ear = bands(rings, "skin_warm")
    kit.weld(ear, 2e-5)
    kit.smooth(kit.outward(ear), 1)
    kit.reduce(ear, triangles)
    return kit.paint(ear, "skin_warm")


def _brow(columns=13):
    """The right eyebrow: a thin ridge of hair, its edges in the skin"""
    line = bend([(8, 129.5), (18, 132.5), (30, 136), (41, 135), (51, 128)], 6)
    rows = []
    for i in range(columns):
        t = i / (columns - 1)
        x, z = line[round(t * (len(line) - 1))]
        half = 3.5 * (1 - t ** 2) + 0.4 if t > 0 else 2.2
        ragged = 0.9 * math.sin(i * 2.3) * (1 - 0.6 * t)
        rows.append(((x + 1.0, z + half + ragged), (x, z), (x - 1.0, z - half - ragged * 0.6)))
    places = [from_front([row[k] for row in rows]) for k in range(3)]
    normals = slope(places[1])
    return bands([places[0] - slope(places[0]) * 0.4, places[1] + normals * 1.1, places[2] - slope(places[2]) * 0.4],
                "hair", closed=False)


def _wisps():
    """Short ends of hair over the hairline, at the temple and on the nape"""
    line = np.array(bend(HAIRLINE[3:-1], 1), float)
    points, faces = [], []
    spots = [(66, 0), (70, 0), (73.5, 0), (75.5, 0), (78, 0), (81, 0), (84, 0), (87, 0),
             *((113 + 5.2 * k, 1) for k in range(13))]
    for k, (turn, nape) in enumerate(spots):
        z = np.interp(turn, line[:, 0], line[:, 1])
        wide = 3.2 if not nape else 3.9
        long = (7.5 if nape else 5.5) * (1.0 + 0.3 * math.sin(k * 2.4))
        lean = (1.6 if nape else 1.2) + math.sin(k * 5.1)

        def spot(t, height, lift):
            a = math.radians(t)
            d = np.array([[math.sin(a), math.cos(a), 0.0]])
            q = cast(np.array([[0.0, 10.0, height]]), d)
            return (q + slope(q) * lift)[0]

        base = [spot(turn - wide, z + 5, -0.5), spot(turn + wide, z + 5, -0.5)]
        ridge, tip = spot(turn, z + 3, 1.6), spot(turn + lean, z - long, 0.3)
        i = len(points)
        points += [*base, ridge, tip]
        faces += [(i, i + 1, i + 2), (i, i + 2, i + 3), (i + 2, i + 1, i + 3)]
    return build(points, faces, "hair")


def _lopsided(obj):
    """No face is the same on both sides: a nose a little to one side, one
    corner of the mouth and one brow a little higher"""
    def by(co, _normal):
        x, y, z = sculpture([co[:]])[0]
        ahead = kit.ease(55, 85, y)
        nose = 1.2 * math.exp(-((z - 86) / 20) ** 2 - (x / 16) ** 2)
        mouth = math.exp(-((z - 50) / 16) ** 2)
        brow = math.exp(-((z - 134) / 9) ** 2)
        side = math.tanh(x / 14)
        return Vector((nose - 0.6 * mouth, 0.0, side * (0.8 * mouth - 0.7 * brow))) * ahead * MM
    return kit.push(obj, by)


def binding(co):
    """Head above the jaw's line, which climbs toward the nape; then the neck; the chest at its foot"""
    x, y, z = sculpture([co[:]])[0]
    head_ = kit.ease(-40, 35, z + 0.4 * y)
    chest = 1.0 - kit.ease(-100, -50, z)
    return {"Head": head_, "Neck": (1.0 - head_) * (1.0 - chest), "UpperChest": (1.0 - head_) * chest}


@kit.part("head", budget=2600, shade=0.05)
def head(body):
    """Face, ears, neck, and a little hair"""
    half = _skin(1300)
    pieces, loose = _eye(half)
    loose += [_ear(), _brow(), _wisps()]
    half = kit.join([half, *pieces], "half")
    kit.weld(half, 2e-5)
    whole = kit.join([half, kit.mirror(half)], "head")
    kit.weld(whole, 2e-5)
    whole = kit.join([whole, *_mouth(whole)], "head")
    kit.weld(whole, 2e-5)
    kit.outward(_close_neck(whole))
    shade_as_sculpted(whole)
    whole = kit.join([whole, *(q for o in loose for q in (o, kit.mirror(o)))], "head")
    _lopsided(whole)
    rig.bind_by(whole, binding)
    return whole
