"""What is worn over the clothes, other than the pack: harness and rack, and
the things for finding the way (compass, altimeter, the map in its pocket).

All of it is wrapped round `worn`, the clothes of one layer, and takes its
movement from the cloth it lies on, so that it neither sinks in nor lifts off
in a stride. Hard things take the movement of one place on that cloth."""

import math

from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

import kit
import palette
import rig
from parts.hardware import webbing


# ------------------------------------------------------------ on the clothes

class Cloth:
    """The clothes of a layer as something to lie on: the outside of it all,
    and the trousers alone (the jacket's hem hangs over them)."""

    def __init__(self, worn):
        self.mesh = worn.data
        self.points = [v.co.copy() for v in worn.data.vertices]
        self.groups = [g.name for g in worn.vertex_groups]
        slots = worn.data.attributes.get("slot")
        faces = [tuple(p.vertices) for p in worn.data.polygons]
        legs = {i for i, name in enumerate(palette.SLOTS, 1) if name.startswith("trousers")}
        self.faces = {"all": faces, "legs": [f for i, f in enumerate(faces) if slots and slots.data[i].value in legs] or faces}
        self.trees = {name: BVHTree.FromPolygons(self.points, some) for name, some in self.faces.items()}

    def outside(self, axis, direction, reach=0.34):
        """Where the outermost cloth is, seen from an upright axis; and its normal"""
        d = Vector(direction).normalized()
        at, normal, _, _ = self.trees["all"].ray_cast(Vector(axis) + d * reach, -d)
        return at, normal

    def nearest(self, p, which="all"):
        at, normal, _, _ = self.trees[which].find_nearest(Vector(p))
        return at, normal

    def gap(self, p):
        at, normal = self.nearest(p)
        return (p - at).dot(normal)

    def off(self, p):
        """How far out a place beside the hips is from the outermost cloth, on
        a level. (Not gap(): the hem is a thin lip with an inside as well.)"""
        flat = Vector((p.x, p.y, 0.0))
        at, _ = self.outside((0, 0, p.z), flat)
        return flat.length - Vector((at.x, at.y, 0.0)).length if at else 1.0

    def weights(self, p, which="all"):
        """How the cloth at a place moves: {bone: weight}"""
        at, _, face, _ = self.trees[which].find_nearest(Vector(p))
        total = {}
        for index in self.faces[which][face]:
            near = 1.0 / ((self.points[index] - at).length + 0.002)
            for entry in self.mesh.vertices[index].groups:
                name = self.groups[entry.group]
                total[name] = total.get(name, 0.0) + entry.weight * near
        return total

    def follow(self, obj, which="all"):
        """Soft things: every point moves as the cloth under it"""
        rig.bind_by(obj, lambda p: self.weights(p, which))
        return obj

    def carry(self, obj, at, which="all", hips=0.0):
        """Hard things: all of it moves as one place of the cloth does (or
        partly as the hips do, for what hangs)"""
        found = self.weights(at, which)
        whole = sum(found.values())
        found = {bone: w / whole * (1.0 - hips) for bone, w in found.items()}
        found["Hips"] = found.get("Hips", 0.0) + hips
        kept = dict(sorted(found.items(), key=lambda item: -item[1])[:4])
        rig.bind_by(obj, lambda p: kept)
        return obj


def around(angle, right=1.0, front=1.0):
    """0 is the front, 90 the climber's right"""
    a = math.radians(angle)
    return Vector((right * math.sin(a), front * math.cos(a), 0.0))


def padded(stations, name="pad"):
    """A padded band. stations: (place, out, along the width, width, thickness,
    width of the stripe down its middle). Faces 2 of every 6 are the stripe."""
    rings = []
    for at, out, side, width, thick, stripe in stations:
        w, s = width * 0.5, stripe * 0.5
        rings.append([at - side * w, at - side * (w - 0.002) + out * thick * 0.65, at - side * s + out * thick,
                      at + side * s + out * thick, at + side * (w - 0.002) + out * thick * 0.65, at + side * w])
    rings.append([p.copy() for p in rings[0]])
    band = kit.loft(rings, name, False, False)
    kit.weld(band, 1e-5)
    return band


def striped(band, cloth, stripe):
    """Paint a padded() band: cloth, and the stripe on it (built in rows of six)"""
    kit.paint(band, cloth)
    slot = band.data.attributes["slot"]
    for face in band.data.polygons:
        if face.index % 6 == 2:
            slot.data[face.index].value = palette.INDEX[stripe] + 1
    return band


def evened(values, rounds=2):
    """Smooth a closed row of places or directions"""
    for _ in range(rounds):
        values = [values[i - 1] * 0.25 + values[i] * 0.5 + values[(i + 1) % len(values)] * 0.25 for i in range(len(values))]
    return values


def pulled_tight(cloth, places, outs, lift, width=0.0, closed=False):
    """Raise a strap's places until it is clear of the cloth all along, between
    them and at its edges as well: it runs from ridge to ridge, over what
    lies in between."""
    places = [p.copy() for p in places]
    count = len(places)
    for _ in range(3):
        raised = [0.0] * count
        for i in range(count if closed else count - 1):
            k = (i + 1) % count
            across = (places[k] - places[i]).cross(outs[i]).normalized() * width * 0.5
            for t in (0.0, 0.25, 0.5, 0.75, 1.0):
                out = outs[i].lerp(outs[k], t).normalized()
                middle = places[i].lerp(places[k], t)
                for p in (middle, middle + across, middle - across) if width else (middle,):
                    sunk = lift - (cloth.off(p) if abs(out.z) < 0.6 else cloth.gap(p))
                    raised[i] = max(raised[i], sunk * (1.0 - t * 0.5))
                    raised[k] = max(raised[k], sunk * (0.5 + t * 0.5))
        for i, by in enumerate(raised):
            places[i] += outs[i] * min(by, 0.03)
    return places


def lying(cloth, guide, count, lift, width=0.0, closed=False):
    """Places on the cloth along a line drawn near it, evened out so that a
    strap does not follow every crease; and the ways out of the cloth"""
    places, outs = [], []
    for p in kit.resample([Vector(p) for p in guide], count, closed):
        at, normal = cloth.nearest(p)
        places.append(at + normal * lift)
        outs.append(normal)
    if closed:
        places, outs = evened(places, 3), [o.normalized() for o in evened(outs, 4)]
    return pulled_tight(cloth, places, outs, lift, width, closed), outs


# ------------------------------------------------------------------ harness

BELT_Z = 1.013
# How much of its movement a thing hanging from the belt takes straight from
# the hips, and not from the jacket, which swings with the thighs
HANGING = 0.6
# Where the gear loops hang from the belt: angles from the front, on each side
FRONT_LOOP = (54.0, 90.0)
BACK_LOOP = (97.0, 134.0)


def belt_line(cloth, count):
    """Round the waist on the outermost cloth: places, the ways out, and the
    ways up the belt, which leans as the jacket does. A belt bridges hollows:
    it is never inside the cloth, at its middle or at its edges."""
    def reach(angle, z):
        at, _ = cloth.outside((0, 0, z), around(angle, 1.0, 0.86))
        return Vector((at.x, at.y, 0.0)).length

    rows = []
    for z in (BELT_Z - 0.030, BELT_Z, BELT_Z + 0.030):
        # The largest nearby, so that nothing shows through between two places
        near = [max(reach(360.0 * (i + k) / count, z) for k in (-0.5, 0.0, 0.5)) for i in range(count)]
        rows.append([max(a, b) for a, b in zip(near, evened(near, 3))])
    places, outs, ups = [], [], []
    for i in range(count):
        flat = around(360.0 * i / count, 1.0, 0.86).normalized()
        low, middle, high = (row[i] for row in rows)
        places.append(flat * max(middle, (low + high) / 2) + Vector((0, 0, BELT_Z)))
        ups.append((flat * (high - low) + Vector((0, 0, 0.060))).normalized())
        outs.append((flat - ups[-1] * flat.dot(ups[-1])).normalized())
    return places, outs, ups


def on_belt(cloth, angle, z=BELT_Z, lift=0.0):
    """One place on the belt line, and the way out"""
    at, _ = cloth.outside((0, 0, z), around(angle, 1.0, 0.86))
    out = Vector((at.x * 0.75, at.y, 0.0)).normalized()
    return at + out * lift, out


def gear_loop(cloth, angles, sign):
    """The line a gear loop follows: out of the belt, sagging, back into it"""
    path = []
    for i in range(7):
        t = i / 6
        sag = 1.0 - abs(2 * t - 1) ** 2.4
        at, out = on_belt(cloth, (angles[0] + (angles[1] - angles[0]) * t) * sign, 0.992)
        low = Vector((at.x, at.y, 0.992 - 0.044 * sag))
        surface, _ = cloth.outside((0, 0, low.z), Vector((at.x, at.y, 0.0)))
        reach = max((at - Vector((0, 0, at.z))).length, (surface - Vector((0, 0, surface.z))).length)
        flat = Vector((at.x, at.y, 0.0)).normalized()
        path.append(flat * (reach + 0.007 + 0.010 * sag) + Vector((0, 0, low.z)))
    return path


def leg_axis(z, sign):
    at = rig.UPPER_LEG.lerp(rig.LOWER_LEG, (rig.UPPER_LEG.z - z) / (rig.UPPER_LEG.z - rig.LOWER_LEG.z))
    return Vector((at.x * sign, at.y, z))


def on_leg(cloth, angle, sign, lift=0.0):
    """On a thigh just under the jacket's hem, higher at the front and inside,
    where the two leg loops are joined. angle: 0 the front, 90 the outside."""
    d = around(angle)
    z = 0.750 + 0.014 * d.dot(around(-30))
    d.x *= sign
    axis = leg_axis(z, sign)
    hit, _, _, _ = cloth.trees["legs"].ray_cast(axis, d)
    return axis + d * ((min((hit - axis).length, 0.125) if hit else 0.088) + lift), d


def leg_line(cloth, count, sign):
    places, outs = zip(*[on_leg(cloth, 360.0 * i / count, sign) for i in range(count)])
    smooth = evened(places, 2)
    return [p if (p - s).dot(o) > 0 else s for p, s, o in zip(places, smooth, outs)], outs


@kit.part("harness", budget=1800, over=True, shade=0.05)
def harness(body, worn, layer):
    """Alpine harness: padded belt and leg loops, belay loop, four gear loops"""
    cloth = Cloth(worn)
    up = Vector((0, 0, 1))
    parts = []

    # Belt: wide and padded at the back and the sides, webbing in front
    count = 30
    places, outs, ups = belt_line(cloth, count)
    stations = []
    for i, (p, o, u) in enumerate(zip(places, outs, ups)):
        front = 1.0 - kit.ease(24, 62, abs((360.0 * i / count + 180) % 360 - 180))
        stations.append((p, o, u, 0.060 - 0.024 * front, 0.0100 - 0.0035 * front, 0.021))
    parts.append(cloth.follow(striped(padded(stations, "belt"), "harness_web", "harness_accent")))
    belt = [p + o * 0.003 - u * 0.022 for p, o, u in zip(places, outs, ups)]

    def on_top(angle):
        """The outside of the belt: place, way out, way up"""
        i = round(angle / 360.0 * count) % count
        return places[i] + outs[i] * stations[i][4], outs[i], ups[i]

    # The buckle, a little to the right of the middle
    at, out, along = on_top(24)
    for size, colour, lift in (((0.046, 0.034, 0.0035), "alloy", 0.001), ((0.026, 0.026, 0.0030), "steel_dark", 0.0036)):
        plate = kit.aim(kit.box(size, bevel=0.0012, segments=1), at + out * lift, out, along)
        parts.append(cloth.carry(kit.paint(plate, colour), at))
    # Haul loop at the back
    at, out, along = on_top(180)
    profile = [(-0.002, 0.016), (0.005, 0.006), (0.008, -0.022), (0.003, -0.032), (-0.004, -0.024)]
    haul = webbing([at + out * a + along * b for a, b in profile],
                   [out + along * 0.3, out, out - along * 0.4, -along - out * 0.3, -out], 0.013, 0.003)
    parts.append(cloth.carry(kit.paint(haul, "harness_accent"), at))

    # Gear loops
    for sign in (1, -1):
        for angles in (FRONT_LOOP, BACK_LOOP):
            path = gear_loop(cloth, angles, sign)
            loop = kit.paint(kit.tube(path, 0.0042, 5, name="gear_loop"), "harness_web")
            parts.append(cloth.carry(loop, path[3], hips=HANGING))

    # Belay loop, through the tie-in points of the belt and the leg loops
    front, _ = on_belt(cloth, 0)
    low, _ = cloth.outside((0, 0, 0.885), (0, 1, 0))
    lean = (low.y - front.y) / (0.885 - BELT_Z)

    def before(z):
        """Just in front of the jacket, where the belay loop hangs"""
        return front.y + 0.004 + lean * (z - BELT_Z)

    ring = [(0.000, 1.020), (0.007, 1.026), (0.0125, 1.014), (0.0125, 0.955), (0.0125, 0.900), (0.007, 0.886), (0.001, 0.892),
            (0.000, 0.955)]
    outs = [(-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0)]
    belay = webbing([(0, before(z) + a, z) for a, z in ring], [Vector((0, a, b)) for a, b in outs], 0.018, 0.0042, closed=True)
    parts.append(cloth.carry(kit.paint(belay, "harness_accent"), (0, before(0.955), 0.955), hips=0.5))

    # Leg loops, and what holds them: a strap from each to the belay loop in
    # front, an elastic to the belt behind. Both run over the hem.
    def over_hem(bottom, points, last, lift, width, sign):
        """A strap from a leg loop round the jacket's hem and up over the
        jacket. points: (x, front or back, z) near the cloth in between"""
        def place(x, y, z):
            at, _ = cloth.outside((0, 0, z), (x * sign, y, 0))
            return at + Vector((at.x, at.y, 0)).normalized() * lift if at else Vector((0, 0, z))

        # Down the jacket until it ends
        x, y, _ = points[0]
        z = 0.850
        while (place(x, y, z - 0.004) - place(x, y, z)).length < 0.014:
            z -= 0.004
        lip = place(x, y, z) - up * 0.005
        line = [lip, *[place(*p) for p in points if p[2] > z + 0.008], last]
        outs = [Vector((p.x, p.y, 0)).normalized() for p in line]
        tight = pulled_tight(cloth, line, outs, lift - 0.0005, width)
        line = [bottom, lip, *tight[1:-1], last]
        return cloth.follow(kit.paint(webbing(line, [outs[0], *outs], width, 0.003), "harness_web"))

    for sign in (1, -1):
        places, outs = leg_line(cloth, 20, sign)
        stations = []
        for i, (p, o) in enumerate(zip(places, outs)):
            inner = 1.0 - kit.ease(20, 85, abs((18.0 * i + 50 + 180) % 360 - 180))
            stations.append((p, o, up, 0.044 - 0.016 * inner, 0.0085 - 0.0030 * inner, 0.016))
        parts.append(cloth.follow(striped(padded(stations, "leg_loop"), "harness_web", "harness_accent"), "legs"))
        at, out = on_leg(cloth, 24, sign, 0.0078)
        for size, colour, lift in (((0.030, 0.026, 0.003), "alloy", 0.0), ((0.016, 0.018, 0.003), "steel_dark", 0.0016)):
            plate = kit.aim(kit.box(size, bevel=0.001 if lift == 0.0 else 0.0, segments=1), at + out * lift, out, up)
            parts.append(cloth.carry(kit.paint(plate, colour), at, "legs"))

        bottom, _ = on_leg(cloth, -28, sign, 0.006)
        parts.append(over_hem(bottom, [(0.047, 0.14, 0.815), (0.034, 0.14, 0.838), (0.021, 0.14, 0.864)],
                              Vector((0.006 * sign, before(0.893) + 0.007, 0.893)), 0.004, 0.018, sign))
        bottom, _ = on_leg(cloth, 172, sign, 0.006)
        behind = [(0.081, 0.815), (0.078, 0.850), (0.074, 0.885), (0.070, 0.920), (0.066, 0.955)]
        i = round(count * 0.44) * sign % count
        parts.append(over_hem(bottom, [(x, -0.14, z) for x, z in behind], belt[i], 0.004, 0.013, sign))
    return kit.join(parts, "harness")


# ------------------------------------------------------- what hangs on it

def carabiner(colour, locking=False):
    """A D-shaped carabiner, 10 cm tall, flat in x and z: its gate towards +x,
    hanging from the origin, which is the inside of its top"""
    frame = [(0.0215, -0.0200), (0.0245, -0.0060), (0.0140, 0.0055), (-0.0010, 0.0065), (-0.0170, 0.0010), (-0.0250, -0.0150),
             (-0.0265, -0.0450), (-0.0220, -0.0740), (-0.0100, -0.0860), (0.0050, -0.0870), (0.0160, -0.0770), (0.0200, -0.0640)]
    parts = [kit.paint(kit.tube([(x, 0, z) for x, z in frame], 0.0056, 5), colour),
             kit.paint(kit.cylinder((0.0200, 0, -0.063), (0.0216, 0, -0.021), 0.0046, sides=5), "alloy")]
    if locking:
        parts.append(kit.paint(kit.cylinder((0.0203, 0, -0.052), (0.0214, 0, -0.026), 0.0084, sides=7), "steel_dark"))
    return kit.join(parts, "carabiner")


def quickdraw(colour, sling):
    """Two carabiners on a short sewn sling"""
    lower = kit.place(carabiner(colour), (0, 0, -0.225), (180, 0, 0))
    band = webbing([(0, 0, z) for z in (-0.076, -0.088, -0.110, -0.134, -0.146)], lambda p: Vector((0, 1, 0)),
                   [0.014, 0.017, 0.016, 0.017, 0.014], 0.0065)
    return kit.join([carabiner(colour), lower, kit.paint(band, sling)], "quickdraw")


def hang(cloth, item, at, turn, clear=0.002):
    """Hang a thing modelled below the origin on a place of a gear loop. It
    would like to be turned round its cord by `turn` degrees from lying flat
    along the hip, and to hang straight down; it is laid flatter and leant
    outwards as little as it takes to be clear of the clothes. It moves with
    the loop, not with the cloth further down."""
    at = Vector(at)
    out = Vector((at.x, at.y, 0.0)).normalized()
    along = out.cross(Vector((0, 0, 1)))
    upright = Matrix((along, out, (0, 0, 1))).transposed().to_4x4()
    points = [v.co.copy() for v in item.data.vertices if v.co.z < -0.010][::3]
    tries = [(lean + abs(turn) * (1 - share) * 0.6 + slip * 900, lean, share, slip)
             for lean in range(0, 40, 2) for share in (1.0, 0.8, 0.6, 0.4, 0.2, 0.0) for slip in (0.0, 0.004, 0.008)]
    for _, lean, share, slip in sorted(tries):
        m = (Matrix.Translation(at + out * slip) @ Matrix.Rotation(math.radians(lean), 4, along) @ upright
             @ Matrix.Rotation(math.radians(turn * share), 4, "Z"))
        if all(cloth.off(m @ p) > clear for p in points):
            break
    item.matrix_basis = m
    kit.settle(item)
    return cloth.carry(item, at, hips=HANGING)


def along_path(path, t):
    t *= len(path) - 1
    return path[int(t)].lerp(path[int(t) + 1], t % 1.0)


def doubled(points, twist=0.0):
    """A narrow closed loop hanging from a carabiner's lower end, from half of
    its outline: (half width, z) from the top down"""
    return [Vector((w, twist * z, z)) for w, z in points] + [Vector((-w, twist * z, z)) for w, z in reversed(points)]


@kit.part("rack", budget=2600, over=True, shade=0.04)
def rack(body, worn, layer):
    """What hangs on the front gear loops and the belay loop: quickdraws, spare
    carabiners, a belay device, a prusik loop; and a sling over one shoulder"""
    cloth = Cloth(worn)
    parts = []
    right, left = (gear_loop(cloth, FRONT_LOOP, sign) for sign in (1, -1))

    # Right: two quickdraws, and a carabiner with a sling
    line = doubled([(0.004, -0.080), (0.010, -0.100), (0.013, -0.140), (0.009, -0.172), (0.003, -0.180)], twist=0.03)
    loop = webbing(line, lambda p: Vector((p.x * 8, 0, 0.02 if p.z > -0.12 else -0.4)), 0.011, 0.003, closed=True)
    slung = kit.join([carabiner("anodised_blue"), kit.paint(loop, "sling_a")], "slung")
    for item, t, turn in ((slung, 0.26, -40), (quickdraw("alloy", "sling_b"), 0.50, -28),
                          (quickdraw("anodised_red", "harness_web"), 0.72, -30)):
        parts.append(hang(cloth, item, along_path(right, t), turn))

    # Left: a prusik loop on its carabiner, a locking one and a plain one
    loop = kit.tube(doubled([(0.003, -0.080), (0.010, -0.100), (0.014, -0.150), (0.004, -0.178)]), 0.0036, 4, closed=True)
    knot = kit.ball((0.012, 0, -0.122), (0.0075, 0.0075, 0.014), 6)
    prusik = [carabiner("anodised_green"), kit.paint(loop, "harness_accent"), kit.paint(knot, "harness_accent")]
    for item, t, turn in ((kit.join(prusik, "prusik"), 0.28, 40), (carabiner("alloy", locking=True), 0.50, 30),
                          (carabiner("anodised_red"), 0.72, 38)):
        parts.append(hang(cloth, item, along_path(left, t), turn))

    # The belay device on its locking carabiner: a block with two slots for
    # the rope, and the wire that keeps it on the carabiner
    device = [carabiner("anodised_blue", locking=True),
              kit.paint(kit.box((0.040, 0.030, 0.036), (0.002, 0.0, -0.118), bevel=0.005, segments=1), "anodised_green")]
    for x in (-0.007, 0.011):
        device.append(kit.paint(kit.box((0.009, 0.0315, 0.020), (x, 0.0, -0.118)), "buckle"))
    wire = [(0.010, -0.102), (0.010, -0.084), (0.002, -0.076), (-0.008, -0.084), (-0.009, -0.102)]
    device.append(kit.paint(kit.tube([(0.002, y, z) for y, z in wire], 0.0020, 4), "steel"))
    low, _ = cloth.outside((0, 0, 0.885), (0, 1, 0))
    parts.append(hang(cloth, kit.join(device, "device"), (0, low.y + 0.011, 0.8885), 8))

    # The long sling, from the right shoulder to the left side
    guide = [(0.142, -0.010, 1.500), (0.108, 0.150, 1.390), (0.045, 0.170, 1.315), (-0.030, 0.170, 1.245), (-0.110, 0.140, 1.170),
             (-0.180, 0.070, 1.125), (-0.215, -0.010, 1.115), (-0.180, -0.090, 1.130), (-0.100, -0.150, 1.190),
             (-0.010, -0.170, 1.275), (0.070, -0.165, 1.360), (0.125, -0.100, 1.445)]
    sling = webbing(*lying(cloth, guide, 34, 0.0028, 0.016, closed=True), 0.016, 0.0034, closed=True)
    parts.append(cloth.follow(kit.paint(sling, "sling_a")))
    return kit.join(parts, "rack")


def ice_screw(knob):
    """Hanging by its hanger, point down: 15 cm of tube with its thread"""
    thread = [(-0.100 - 0.015 * i, 0.0098) for i in range(4)] + [(-0.107 - 0.015 * i, 0.0080) for i in range(4)]
    stations = sorted([(-0.012, 0.0080), (-0.095, 0.0080), *thread, (-0.164, 0.0062)], reverse=True)
    tube = kit.loft([kit.ring((0, 0, z), r, r, n=7) for z, r in stations], "tube")
    kit.paint(tube, "alloy")
    kit.paint(tube, "buckle", lambda c, n: n.z < -0.9)
    hanger = kit.outline([(-0.012, 0.004), (-0.004, 0.012), (0.008, 0.012), (0.018, 0.002), (0.016, -0.016), (0.000, -0.024),
                          (-0.014, -0.016)], 0.003)
    kit.paint(kit.place(hanger, turn=(90, 0, 0)), "steel_dark")
    head = kit.cylinder((0, -0.006, -0.010), (0, 0.013, -0.010), 0.0095, sides=6)
    return kit.join([tube, hanger, kit.paint(head, knob)], "ice_screw")


def piton(length, wide, colour):
    """A blade beside its eye, hanging by the eye"""
    blade = kit.outline([(-0.009, 0.008), (0.016, 0.008), (0.017, -0.008), (0.007 + wide, -0.026), (0.008 + wide * 0.4, -length),
                         (0.006, -length), (0.007 - wide * 0.6, -0.020), (-0.007, -0.010), (-0.011, -0.002)], 0.0055)
    eye = kit.cylinder((0, 0, -0.0034), (0, 0, 0.0034), 0.0050, sides=6)
    return kit.place(kit.join([kit.paint(blade, colour), kit.paint(eye, "buckle")], "piton"), turn=(90, 0, 0))


@kit.part("anchor_kit", budget=2600, over=True, shade=0.04)
def anchor_kit(body, worn, layer):
    """What an anchor is made of, on the back gear loops: ice screws in a
    clipper, pitons, a cordelette"""
    cloth = Cloth(worn)
    parts = []
    right, left = (gear_loop(cloth, BACK_LOOP, sign) for sign in (1, -1))

    # Right: the clipper, a wide plastic hook, with four ice screws side by side
    frame = [(0.034, -0.018), (0.032, 0.000), (0.018, 0.006), (-0.018, 0.006), (-0.032, -0.002), (-0.036, -0.024),
             (-0.032, -0.046), (-0.016, -0.052), (0.018, -0.052), (0.032, -0.044)]
    hook = kit.tube([(x, 0, z) for x, z in frame], 0.0058, 5)
    bar = kit.cylinder((0.0335, 0, -0.043), (0.0335, 0, -0.019), 0.0040, sides=5)
    screws = [kit.paint(hook, "harness_web"), kit.paint(bar, "alloy")]
    for i, knob in enumerate(("anodised_red", "anodised_blue", "anodised_red", "anodised_green")):
        x = -0.024 + 0.0165 * i
        screws.append(kit.place(ice_screw(knob), (x, 0.004 if i % 2 else -0.004, -0.057), (0, -x * 160, 14)))
    parts.append(hang(cloth, kit.join(screws, "screws"), along_path(right, 0.5), -22))

    # Left: pitons fanned on a carabiner, and the cordelette in a wrapped bundle
    pitons = [carabiner("alloy")]
    for x, y, lean, turn, blade in (
            (-0.012, -0.007, 5, -20, (0.100, 0.0085, "steel_dark")), (0.000, 0.001, -2, 10, (0.118, 0.0065, "steel")),
            (0.012, 0.009, -8, 38, (0.088, 0.0095, "steel_dark"))):
        pitons.append(kit.place(piton(*blade), (x, y, -0.092), (0, lean, turn)))
    parts.append(hang(cloth, kit.join(pitons, "pitons"), along_path(left, 0.30), 26))
    bundle = [carabiner("anodised_blue")]
    for i in range(3):
        half = [(0.005, -0.082), (0.016 + 0.002 * i, -0.110), (0.020 - 0.002 * i, -0.160), (0.014, -0.196 - 0.006 * i),
                (0.005, -0.207 - 0.006 * i)]
        loop = kit.paint(kit.tube(doubled(half), 0.0046, 4, closed=True), "sling_b")
        bundle.append(kit.place(loop, (0, -0.007 + 0.007 * i, 0), (0, 0, 12 * (i - 1))))
    wound = [(-0.108, 0.018), (-0.111, 0.024), (-0.119, 0.021), (-0.122, 0.024), (-0.130, 0.021), (-0.133, 0.024),
             (-0.142, 0.018)]
    bundle.append(kit.paint(kit.loft([kit.ring((0, 0, z), r, r * 0.86, n=8) for z, r in wound], "wraps"), "sling_b"))
    parts.append(hang(cloth, kit.join(bundle, "bundle"), along_path(left, 0.68), 24))
    return kit.join(parts, "anchor_kit")


# ------------------------------------------------------- finding the way

def facing(obj, at, out, up=(0, 0, 1)):
    """A thing modelled lying on its back (x across, y up it, z towards whoever
    looks at it), put on the cloth"""
    out = Vector(out).normalized()
    y = (Vector(up) - out * out.dot(Vector(up))).normalized()
    obj.matrix_basis = Matrix.Translation(Vector(at)) @ Matrix((y.cross(out), y, out)).transposed().to_4x4()
    return kit.settle(obj)


@kit.part("compass", budget=320, over=True, shade=0.04)
def compass(body, worn, layer):
    """Baseplate compass on a cord round the neck, resting right of the zip"""
    cloth = Cloth(worn)
    plate = kit.outline([(-0.029, -0.046), (-0.025, -0.050), (0.025, -0.050), (0.029, -0.046), (0.029, 0.040), (0.022, 0.050),
                         (-0.022, 0.050), (-0.029, 0.040)], 0.0045)
    parts = [kit.paint(plate, "compass_base")]
    profile = ((0.002, 0.0255), (0.0095, 0.0250), (0.0100, 0.0205))
    dial = kit.loft([kit.ring((0, -0.014, z), r, r, n=14) for z, r in profile], "dial")
    kit.paint(dial, "compass_dial")
    kit.paint(dial, "compass_base", lambda c, n: n.z > 0.9 and abs(c.x) < 0.01 and abs(c.y + 0.014) < 0.01)
    parts.append(dial)
    for tip, colour in ((0.017, "compass_needle"), (-0.017, "compass_dial")):
        needle = kit.outline([(-0.0042, 0), (0.0042, 0), (0, tip)], 0.0012)
        parts.append(kit.paint(kit.place(needle, (0, -0.014, 0.0108), (0, 0, 28)), colour))
    arrow = kit.outline([(-0.002, 0.016), (0.002, 0.016), (0.002, 0.032), (0.007, 0.032), (0.0, 0.043), (-0.007, 0.032),
                         (-0.002, 0.032)], 0.0012)
    parts.append(kit.paint(kit.place(arrow, (0, 0, 0.0026)), "compass_needle"))
    place, _ = cloth.outside((0, 0, 1.212), (0.080, 0.128, 0))
    normals = [cloth.outside((0, 0, z), (x, 0.128, 0))[1] for x in (0.060, 0.080, 0.100) for z in (1.18, 1.21, 1.24)]
    out = sum(normals, Vector()).normalized()
    whole = kit.join(parts, "compass")
    # As far out as it takes to rest on the cloth's highest point
    trial = kit.copy(whole)
    facing(trial, place, out)
    lift = max(0.0, max(-cloth.gap(v.co) for v in trial.data.vertices)) + 0.0015
    kit.remove(trial)
    facing(whole, place + out * lift, out)
    cloth.carry(whole, place)

    # The cord, from the top of the plate to both sides of the collar and round behind the neck
    top = place + out * lift + Vector((0, 0, 0.046))
    guide = [top, (0.086, 0.150, 1.330), (0.090, 0.120, 1.410), (0.098, 0.060, 1.475), (0.094, 0.000, 1.500),
             (0.060, -0.075, 1.500), (0.000, -0.100, 1.500), (-0.060, -0.075, 1.500), (-0.094, 0.000, 1.500),
             (-0.092, 0.060, 1.480), (-0.050, 0.130, 1.405), (0.010, 0.160, 1.330)]
    # (Behind the neck it is out of sight, under the hood and the scarf)
    line = kit.resample([Vector(p) for p in guide], 22, closed=True)
    line[0] = top
    on_chest = [i for i, p in enumerate(line) if p.y > 0.03]
    split = next(i for i, (a, b) in enumerate(zip(on_chest, on_chest[1:])) if b - a > 1) + 1
    for run in (on_chest[1:split], on_chest[split:]):
        nearest = [cloth.nearest(line[i]) for i in run]
        outs = [normal for _, normal in nearest]
        for i, p in zip(run, pulled_tight(cloth, [at + n * 0.0024 for at, n in nearest], outs, 0.0022)):
            line[i] = p
    cord = kit.tube(line, 0.0024, 3, closed=True)
    parts = [whole, cloth.follow(kit.paint(cord, "compass_needle"))]
    return kit.join(parts, "compass")


# How far down the forearm the watch sits: just above the gloves that go with
# each set of clothes, whose cuffs reach further up the warmer they are
WATCH_AT = {"light": 0.68, "shell": 0.53, "down": 0.37}


@kit.part("altimeter", budget=320, over=True, shade=0.03)
def altimeter(body, worn, layer):
    """Altimeter watch, strapped over the left sleeve above the glove"""
    cloth = Cloth(worn)

    def left(p):
        return Vector((-p.x, p.y, p.z))

    axis = left(rig.LOWER_ARM.lerp(rig.HAND, WATCH_AT[layer]))
    along = left(rig.ARM_DIRECTION)
    back = Vector((along.z, 0, -along.x))  # the back of the hand: up and outwards
    side = along.cross(back)
    reach, outs = [], []
    for i in range(14):
        a = math.tau * i / 14
        outs.append(back * math.cos(a) + side * math.sin(a))
        # Over the highest of the creases it crosses
        hits = [cloth.trees["all"].ray_cast(axis + along * o, back * math.cos(a + t) + side * math.sin(a + t))[3]
                for o in (-0.012, 0.0, 0.012) for t in (-0.22, 0.0, 0.22)]
        reach.append(max(h or 0.05 for h in hits))
    reach = [max(a, b) for a, b in zip(reach, evened(reach, 2))]
    places = [axis + o * (r + 0.0022) for r, o in zip(reach, outs)]
    band = kit.paint(webbing(places, outs, 0.024, 0.0036, closed=True), "strap")
    profile = [(-0.003, 0.0225), (0.002, 0.0255), (0.0100, 0.0255), (0.0135, 0.0215), (0.0120, 0.0195)]
    face = kit.loft([kit.ring((0, 0, z), r, r, n=12) for z, r in profile], "case")
    kit.paint(face, "watch_case")
    kit.paint(face, "watch_face", lambda c, n: n.z > 0.99 and c.z > 0.011)
    pieces = [face]
    # The figures on its display: height, and the line of pressure under it
    for x in (-0.0088, -0.0012, 0.0064):
        pieces.append(kit.paint(kit.box((0.0058, 0.0088, 0.001), (x, 0.0040, 0.0123)), "watch_case"))
    pieces.append(kit.paint(kit.box((0.022, 0.0024, 0.001), (0, -0.0070, 0.0123)), "watch_case"))
    for x in (1, -1):
        pieces.append(kit.paint(kit.box((0.006, 0.007, 0.006), (0.0262 * x, 0.010, 0.006)), "steel"))
    case = facing(kit.join(pieces, "case"), places[0] + back * 0.002, back, up=(0, -1, 0))
    cloth.carry(case, places[0])
    return kit.join([case, cloth.carry(band, places[0])], "altimeter")


@kit.part("map_pocket", budget=240, over=True, shade=0.05)
def map_pocket(body, worn, layer):
    """A folded topographic map sticking out of a pocket on the right thigh"""
    cloth = Cloth(worn)

    def on_thigh(angle, z, lift=0.0):
        d = around(angle)
        axis = leg_axis(z, 1)
        hit, _, _, _ = cloth.trees["legs"].ray_cast(axis, d)
        return (hit if hit else axis + d * 0.08) + d * lift

    # The map: folded, 9 cm wide, bent a little to the leg; its cover outside
    middle = 72
    radius = max((on_thigh(middle + a, 0.645) - leg_axis(0.645, 1)).length for a in (-25, -12, 0, 12, 25))

    def fold(angle, z, lift):
        """The map keeps to one curve, whatever the creases of the cloth do"""
        d = around(angle)
        return leg_axis(z, 1) + d * (radius + 0.003 + lift)

    bands = [(0.630, "map_paper"), (0.662, "map_green"), (0.688, "map_paper"), (0.692, "map_print"), (0.699, "map_paper"),
             (0.707, None)]
    across = [middle + a for a in (-28, -10, 10, 28)]
    rings = [[fold(a, z, 0.009) for a in across] + [fold(a, z, 0.0) for a in reversed(across)] for z, _ in bands]
    sheet = kit.loft(rings, "sheet")
    kit.paint(sheet, "map_paper")
    slot = sheet.data.attributes["slot"]
    for face in sheet.data.polygons[:(len(bands) - 1) * 8]:
        if face.index % 8 < 3:
            slot.data[face.index].value = palette.INDEX[bands[face.index // 8][1]] + 1
    cloth.carry(sheet, on_thigh(middle, 0.650), "legs")

    # The pocket: a patch that bulges over it, with a hem along its opening
    points, faces = [], []
    heights = [0.532, 0.545, 0.595, 0.644, 0.656]
    for z in heights:
        for t in (-1.0, -0.84, -0.35, 0.35, 0.84, 1.0):
            full = 0.0 if abs(t) == 1.0 else 0.30 + 0.70 * kit.ease(0.540, 0.600, z)
            points.append(on_thigh(middle + 37 * t, z, 0.0015).lerp(fold(middle + 37 * t, z, 0.011), full))
    for j in range(len(heights) - 1):
        for i in range(5):
            k = j * 6 + i
            faces.append((k, k + 1, k + 7, k + 6))
    patch = kit.new("pocket", points, faces)
    if patch.data.polygons[2].normal.dot(around(middle)) < 0:
        patch.data.flip_normals()
    kit.thicken(patch, 0.003, 1.0)
    kit.paint(patch, "trousers_main")
    kit.paint(patch, "trousers_trim", lambda c, n: c.z > 0.6441)
    cloth.follow(patch, "legs")
    return kit.join([patch, sheet], "map_pocket")
