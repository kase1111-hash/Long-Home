"""The warmest clothes: a big down parka for high altitude, and padded
trousers.

Down is held in baffles: tubes that puff up between lines of stitching. They are
built as such, ring by ring, so that every seam is a clean line of edges; a
finer version of the same rings gives the shading."""

import math

from mathutils import Vector
from mathutils.interpolate import poly_3d_calc

import kit
import rig
from parts import clothes_shell as tailor

UP = Vector((0, 0, 1))


def sparse(_baffle):
    """Where the cross-sections of one baffle are, from seam to seam"""
    return 0.0, 0.27, 0.73


def sparse_sleeve(baffle):
    """The shoulders are outlined against the sky: rounder there"""
    return (0.0, 0.16, 0.5, 0.84) if baffle in (1, 2) else (0.0, 0.27, 0.73)


def dense(_baffle):
    """For the version that only gives the shading"""
    return tuple(i / 8 for i in range(8))


def puffed(u):
    """How full a baffle is between its seams (u = 0 and 1)"""
    return max(0.0, 1.0 - abs(2.0 * u - 1.0) ** 2.4) ** 0.7


def table(rows, x):
    """Look a row of numbers up between the rows of a table (first column: x)"""
    rows = sorted(rows)
    if x <= rows[0][0]:
        return rows[0][1:]
    for a, b in zip(rows, rows[1:]):
        if x <= b[0]:
            t = (x - a[0]) / (b[0] - a[0])
            return tuple(p + (q - p) * t for p, q in zip(a[1:], b[1:]))
    return rows[-1][1:]


def quilt(seams, ring, steps):
    """The cross-sections of a row of baffles. ring(i, u, at) gives the one at
    `at`, u of the way through baffle i. steps(i): where in a baffle they are.
    Returns them, and each one's baffle."""
    rings, which = [], []
    for i, (a, b) in enumerate(zip(seams, seams[1:])):
        for u in steps(i):
            rings.append(ring(i, u, a + (b - a) * u))
            which.append(i)
    rings.append(ring(len(seams) - 2, 1.0, seams[-1]))
    which.append(len(seams) - 1)
    return rings, which


def piece(obj, number, n=1, which=()):
    """Remember through the union which piece a face came from, and which
    baffle of it: n points round, which[j] the baffle of cross-section j"""
    layer = obj.data.attributes.get("piece") or obj.data.attributes.new("piece", "INT", "FACE")
    for i, d in enumerate(layer.data):
        j = i // n
        d.value = number * 100 + (which[j] if j < len(which) else 99)
    return obj


def sewn(pieces, name):
    """One skin of closed pieces that overlap, painted already"""
    whole = pieces[0]
    for other in pieces[1:]:
        kit.modify(whole, "BOOLEAN", operation="UNION", object=other, solver="EXACT")
        kit.remove(other)
    whole.name = whole.data.name = name
    kit.weld(whole, 2e-4)
    return whole


def shade_like(obj, fine):
    """Give the corners the normals of the fine pieces. Each baffle is shaded
    for itself, so that a seam stays a sharp valley."""
    trees = {number: kit.surface(o) for number, o in fine.items()}
    mesh = obj.data
    which = mesh.attributes["piece"].data
    found = {}
    keys = [None] * len(mesh.loops)
    for face in mesh.polygons:
        baffle = which[face.index].value
        source = fine[baffle // 100].data
        for loop in face.loop_indices:
            vertex = mesh.loops[loop].vertex_index
            co = mesh.vertices[vertex].co
            at, _, index, _ = trees[baffle // 100].find_nearest(co.lerp(face.center, 0.14))
            corners = source.polygons[index].vertices
            weights = poly_3d_calc([source.vertices[v].co for v in corners], at)
            normal = Vector((0, 0, 0))
            for v, w in zip(corners, weights):
                normal += source.vertices[v].normal * w
            keys[loop] = (vertex, baffle)
            found[keys[loop]] = found.get(keys[loop], Vector((0, 0, 0))) + normal.normalized()
    for face in mesh.polygons:
        face.use_smooth = True
    mesh.normals_split_custom_set([found[k].normalized() for k in keys])
    mesh.attributes.remove(mesh.attributes["piece"])
    return obj


# height: right, front, back of the seams; how far the down puffs out
BODY = [
    (0.72, 0.224, 0.164, 0.170, 0.018), (0.80, 0.226, 0.164, 0.171, 0.020), (0.87, 0.222, 0.162, 0.168, 0.020),
    (0.93, 0.205, 0.151, 0.157, 0.017), (0.985, 0.170, 0.124, 0.126, 0.007), (1.047, 0.168, 0.123, 0.124, 0.006),
    (1.11, 0.173, 0.127, 0.125, 0.013), (1.18, 0.213, 0.159, 0.134, 0.021), (1.25, 0.225, 0.168, 0.138, 0.021),
    (1.32, 0.227, 0.166, 0.140, 0.021), (1.39, 0.212, 0.146, 0.139, 0.019), (1.44, 0.174, 0.120, 0.128, 0.014),
    (1.47, 0.120, 0.104, 0.108, 0.008), (1.49, 0.098, 0.094, 0.092, 0.0),
]
BODY_SEAMS = [0.790, 0.852, 0.920, 0.985, 1.047, 1.110, 1.180, 1.254, 1.326, 1.398, 1.440, 1.480]


def drop(z, y):
    """The parka is longer in the back: how far down a seam comes there"""
    return 0.062 * kit.ease(0.985, 0.790, z) * kit.ease(0.13, -0.14, y)


def body_ring(n):
    def ring(i, u, z):
        right, front, back, puff = table(BODY, z)
        full = puffed(u) * puff
        points = kit.ring((0, -0.004, z), right, front, back, n=n, square=2.2)
        for p in points:
            out = Vector((p.x, p.y, 0)).normalized()
            here = full * (1.0 + 0.55 * kit.crumple((p.x, p.y, i * 0.31), 0.085, 3))
            # Pressed flat under a pack
            if p.y < 0 and z > 1.0:
                here *= 1.0 - 0.62 * kit.ease(0.17, 0.10, abs(p.x))
            p += out * here
            p.z -= drop(z, p.y) + 0.007 * kit.crumple((p.x, p.y, (i + u) * 0.7), 0.13, 8)
        return points
    return ring


# From beside the neck, over the shoulder and down the arm
SLEEVE_PATH = [Vector((0.086, -0.015, 1.462)), Vector((0.135, -0.016, 1.443)), tailor.down_arm(0.02), tailor.down_arm(0.35),
               tailor.down_arm(0.70), tailor.down_arm(1.0), tailor.down_arm(1.35), tailor.down_arm(1.70), tailor.down_arm(1.96)]
# metres down that path: half the width, half the depth, puff
SLEEVE = [
    (0.00, 0.040, 0.078, 0.009), (0.06, 0.058, 0.087, 0.014), (0.12, 0.077, 0.090, 0.016), (0.20, 0.083, 0.089, 0.017),
    (0.30, 0.080, 0.085, 0.017), (0.42, 0.076, 0.080, 0.017), (0.48, 0.071, 0.074, 0.016), (0.525, 0.056, 0.059, 0.010),
    (0.585, 0.048, 0.051, 0.007), (0.65, 0.043, 0.046, 0.005),
]
# Seven full baffles, then two flat ones that go into a mitten's gauntlet
SLEEVE_SEAMS = [0.0, 0.075, 0.150, 0.225, 0.300, 0.375, 0.450, 0.525, 0.585, 1.0]


class Path:
    """A smooth line, asked by distance along it"""

    def __init__(self, points):
        self.points = kit.resample(points, 200)
        self.length = sum((b - a).length for a, b in zip(self.points, self.points[1:]))

    def at(self, distance):
        x = max(0.0, min(0.9999, distance / self.length)) * (len(self.points) - 1)
        i = int(x)
        place = self.points[i].lerp(self.points[i + 1], x - i)
        ahead = self.points[min(i + 6, len(self.points) - 1)] - self.points[max(i - 6, 0)]
        return place, ahead.normalized()


def sleeve_ring(path, n):
    def ring(i, u, distance):
        width, depth, puff = table(SLEEVE, distance)
        full = puffed(u) * puff
        at, ahead = path.at(distance)
        # No seam is quite square to the arm
        tilt = Vector((0.10 * kit.crumple((i * 1.7, 0, 0), 1.0, 2), 0.16 * kit.crumple((0, i * 1.3, 0), 1.0, 6), 0))
        points = kit.ring(at, width, depth, n=n, direction=ahead + tilt, up=(0, 1, 0))
        for p in points:
            out = (p - at).normalized()
            p += out * full * (1.0 + 0.6 * kit.crumple((p.x, p.y, i * 0.37 + p.z), 0.07, 5))
        return points
    return ring


def parka(n_body, n_sleeve, body_steps, sleeve_steps):
    """The quilted pieces: the body and two sleeves, closed, painted"""
    rings, body_which = quilt(BODY_SEAMS, body_ring(n_body), body_steps)
    edge = rings[0]
    inside = []
    for r, up in ((-0.030, 0.060), (-0.010, 0.004), (0.001, 0.000), (0.003, 0.010)):
        inside.append([p + Vector((p.x, p.y, 0)).normalized() * r + UP * (up - 0.012) for p in edge])
    m = len(inside)
    body = tailor.lofted(inside + rings, lambda j, k: "jacket_lining" if j < 2 else "jacket_trim" if j < m
                         else "jacket_yoke" if body_which[j - m] >= 9 else "jacket_main", "body")
    path = Path(SLEEVE_PATH)
    count = len(SLEEVE_SEAMS) - 1
    rings, which = quilt([*SLEEVE_SEAMS[:-1], path.length], sleeve_ring(path, n_sleeve), sleeve_steps)
    end, ahead = path.at(path.length)
    for t, w, d in ((1.965, 0.045, 0.049), (2.03, 0.043, 0.047)):
        rings.append(kit.ring(tailor.down_arm(t), w, d, n=n_sleeve, direction=ahead, up=(0, 1, 0)))
        which.append(count)
    sleeve = tailor.lofted(rings, lambda j, k: "jacket_trim" if which[j] >= count else "jacket_yoke" if which[j] < 3
                           else "jacket_main", "sleeve")
    piece(body, 1, n_body, [90 + j for j in range(m)] + body_which)
    piece(sleeve, 2, n_sleeve, which)
    left = kit.mirror(sleeve)
    return [body, sleeve, piece(left, 3, n_sleeve, which)]


def collar(outside, inside, main, lining, n=26, dip=0.0):
    """A collar standing round the neck, with room for a scarf inside.

    outside: (height, right, front, back) from below up to the edge; inside:
    the same from the edge down. dip: how much lower the edge is at the back."""
    rings = []
    top = outside[-1][0]
    for z, right, front, back in [*outside, *inside]:
        ring = kit.ring((0, -0.004, z), right, front, back, n=n)
        for p in ring:
            p.z -= dip * kit.ease(top - 0.05, top, z) * kit.ease(0.02, -0.07, p.y)
        rings.append(ring)
    return tailor.lofted(rings, lambda j, k: main if j < len(outside) - 1 else lining, "collar", False, True)


def big_hood():
    """An insulated hood lying behind the neck: two baffles deep, its padded
    edge standing up round the opening"""
    def rumple(k, angle):
        off = abs(angle - 180.0)
        crease = math.exp(-((off - 26) / 9) ** 2) + math.exp(-((off - 68) / 10) ** 2) + 0.7 * math.exp(-((off - 104) / 10) ** 2)
        if k in (2, 3, 4, 5):
            return (-0.004 if k == 4 else -0.010) * crease, -0.003 * crease
        if k in (6, 7):
            return -0.005 * crease, -0.007 * crease
        return 0.0, 0.0

    return tailor.lofted(tailor.around((0, -0.008, 0), {
        26: [(0.082, 1.440), (0.094, 1.440), (0.101, 1.444), (0.103, 1.451), (0.103, 1.457), (0.102, 1.462), (0.099, 1.465),
             (0.096, 1.464), (0.094, 1.461), (0.092, 1.458), (0.090, 1.455), (0.086, 1.450)],
        54: [(0.084, 1.448), (0.120, 1.448), (0.142, 1.456), (0.149, 1.472), (0.142, 1.486), (0.145, 1.503),
             (0.134, 1.520), (0.120, 1.520), (0.110, 1.502), (0.104, 1.496), (0.098, 1.500), (0.088, 1.470)],
        100: [(0.086, 1.448), (0.142, 1.452), (0.178, 1.462), (0.187, 1.482), (0.178, 1.502), (0.184, 1.526),
              (0.170, 1.550), (0.148, 1.551), (0.134, 1.524), (0.124, 1.512), (0.110, 1.524), (0.090, 1.480)],
        180: [(0.084, 1.440), (0.138, 1.462), (0.176, 1.464), (0.191, 1.486), (0.182, 1.508), (0.191, 1.534),
              (0.181, 1.561), (0.156, 1.563), (0.143, 1.530), (0.130, 1.512), (0.114, 1.534), (0.090, 1.480)],
    }, 23, start=26.0, wobble=rumple), lambda j, k: "jacket_lining" if k in (7, 8, 9, 10) else "jacket_yoke", "hood")


def zip_cover(under):
    """The padded strip over the front zip, stitched through where the baffles
    are. It lies on top of the baffles and does not dip in between them."""
    tree = kit.surface(under)

    def front(z):
        return max(tree.ray_cast(Vector((x, 0.6, z)), Vector((0, -1, 0)))[0].y for x in (-0.02, 0.02))

    seams = [0.800, *BODY_SEAMS[1:10], 1.470, 1.558]
    heights = [z for a, b in zip(seams, seams[1:]) for z in (a, a + (b - a) * 0.5)] + [seams[-1]]
    fronts = [front(z) for z in heights]
    rings = []
    for i, z in enumerate(heights):
        crown = fronts[i] if i % 2 else (fronts[max(i - 1, 1)] + fronts[min(i + 1, len(heights) - 2)]) * 0.5 - 0.003
        full = crown + (0.011 if i % 2 else 0.005)
        if i in (0, len(heights) - 1):
            full = fronts[i] + 0.006
        deep = 0.040 if z < 1.45 else 0.013
        section = ((-0.030, deep), (-0.029, 0.007), (-0.016, 0.0), (0.016, 0.0), (0.029, 0.007), (0.030, deep))
        rings.append([Vector((x, full - y, z)) for x, y in section])
    return tailor.crisp(tailor.lofted(rings, lambda j, k: "jacket_yoke", "zip_cover"), 55)


@kit.part("jacket_down", budget=5000)
def jacket_down(body):
    """Down parka with a big hood, hood down"""
    fine = dict(enumerate(parka(84, 44, dense, dense), 1))
    jacket = sewn(parka(26, 14, sparse, sparse_sleeve), "jacket_down")
    kit.paint(jacket, "jacket_lining", tailor.in_collar)
    shade_like(jacket, fine)
    outside = [(1.440, 0.116, 0.112, 0.108), (1.474, 0.103, 0.100, 0.098), (1.500, 0.112, 0.110, 0.105),
               (1.526, 0.103, 0.103, 0.097), (1.548, 0.107, 0.108, 0.099)]
    inside = [(1.566, 0.098, 0.099, 0.090), (1.560, 0.087, 0.089, 0.081), (1.480, 0.081, 0.081, 0.079)]
    neck = collar(outside, inside, "jacket_yoke", "jacket_lining", n=22, dip=0.010)
    under = kit.join([kit.copy(jacket), kit.copy(neck)], "under")
    pieces = [neck, big_hood(), zip_cover(under)]
    for sign in (1, -1):
        pieces.append(tailor.cord_lock(jacket, tailor.on_body(80 * sign, 0.785, 0.23, 0.17)))
    kit.remove(under)
    whole = tailor.wear(jacket, pieces, body, "jacket_down")
    kit.remove(*fine.values())
    return whole


# height: half the width; front, back; puff (the seams of a leg)
LEG = [
    (0.200, 0.062, 0.062, 0.064, 0.005), (0.235, 0.067, 0.067, 0.071, 0.010), (0.300, 0.075, 0.074, 0.080, 0.012),
    (0.400, 0.079, 0.079, 0.085, 0.013), (0.500, 0.081, 0.088, 0.080, 0.013), (0.600, 0.085, 0.092, 0.088, 0.013),
    (0.700, 0.090, 0.097, 0.096, 0.013), (0.800, 0.091, 0.097, 0.102, 0.011), (0.900, 0.084, 0.092, 0.104, 0.005),
]
LEG_SEAMS = [0.225, 0.300, 0.378, 0.456, 0.536, 0.612, 0.690, 0.768, 0.850]


def leg_ring(n):
    def ring(i, u, z):
        width, front, back, puff = table(LEG, z)
        t = (rig.UPPER_LEG.z - z) / (rig.UPPER_LEG.z - rig.LOWER_LEG.z)
        middle = tailor.down_leg(t if t < 1 else 1 + (rig.LOWER_LEG.z - z) / (rig.LOWER_LEG.z - rig.FOOT.z))
        points = kit.ring(middle, width, front, back, n=n)
        for p in points:
            out = (p - middle).normalized()
            p += out * puffed(u) * puff * (1.0 + 0.6 * kit.crumple((p.x, p.y, i * 0.43), 0.075, 9))
            p.z += 0.010 * kit.crumple((p.x, p.y, (i + u) * 0.6), 0.10, 4)
        return points
    return ring


def padded_leg(n, steps):
    """A leg from the ankle up: a hem to look into, then baffles. The knee and
    the inside of the ankle are reinforced."""
    rings, which = quilt(LEG_SEAMS, leg_ring(n), steps)
    middle = tailor.down_leg(1.745)
    hem = [kit.ring(Vector((middle.x, middle.y, z)), r, r, r + 0.003, n=n)
           for z, r in ((0.250, 0.046), (0.202, 0.058), (0.200, 0.064), (0.214, 0.067))]
    top = kit.ring(rig.UPPER_LEG + Vector((-0.014, -0.004, 0.030)), 0.074, 0.084, 0.098, n=n)
    m = len(hem)

    def colour(j, k):
        around = (k + 0.5) / n
        if j < m:
            return "trousers_panel"
        if j - m < len(which) and which[j - m] in (3, 4) and min(around, 1 - around) < 0.17:
            return "trousers_panel"
        if j - m < len(which) and which[j - m] in (0, 1) and 0.60 < around < 0.90:
            return "trousers_panel"
        return "trousers_main"

    leg = tailor.lofted(hem + rings + [top], colour, "leg")
    return leg, [90 + j for j in range(m)] + which


def padded(n, steps, around=24):
    leg, which = padded_leg(n, steps)
    seat = kit.loft([
        kit.ring((0, 0.000, 0.800), 0.070, 0.070, 0.092, n=around),
        kit.ring((0, -0.002, 0.838), 0.150, 0.108, 0.130, n=around),
        kit.ring((0, -0.002, 0.910), 0.172, 0.112, 0.133, n=around),
        kit.ring((0, 0.000, 0.980), 0.156, 0.106, 0.116, n=around),
        kit.ring((0, 0.000, 1.040), 0.146, 0.102, 0.104, n=around),
    ], "seat")
    kit.paint(seat, "trousers_main")
    return [piece(seat, 1), piece(leg, 2, n, which), piece(kit.mirror(leg), 3, n, which)]


@kit.part("trousers_down", budget=3000)
def trousers_down(body):
    """Padded trousers in baffles, with reinforced knees"""
    fine = dict(enumerate(padded(48, dense, 60), 1))
    trousers = sewn(padded(18, sparse), "trousers_down")
    shade_like(trousers, fine)
    whole = tailor.wear(trousers, [], body, "trousers_down", only=tailor.TROUSER_BONES)
    kit.remove(*fine.values())
    return whole
