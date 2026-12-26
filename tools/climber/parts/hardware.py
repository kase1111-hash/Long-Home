"""Things held in a hand, stood on, or hung on a pack: ice axes, skis with
their poles, a snowboard, and the map. All are modelled at the origin, the way
they are used standing up (see the table of props in the README)."""

import math

import bmesh
from mathutils import Vector

import kit
import palette


# ------------------------------------------------------------------ helpers

def engrave(obj, shape, colour, up=1.0):
    """Paint a convex shape, given as (x, y) in order, onto the faces that look
    up (up=-1: down). The faces are cut along its outline, so that the
    border is clean and nothing has to float above the surface."""
    points = [Vector((p[0], p[1])) for p in shape]
    turn = sum(a.x * b.y - b.x * a.y for a, b in zip(points, points[1:] + points[:1]))
    if turn < 0:
        points.reverse()
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    slot = mesh.faces.layers.int["slot"]
    inside = [f for f in mesh.faces if f.normal.z * up > 0.8]
    for a, b in zip(points, points[1:] + points[:1]):
        out = Vector((b.y - a.y, a.x - b.x, 0.0)).normalized()
        at = Vector((a.x, a.y, 0.0))
        near = [f for f in inside if any((v.co - at).dot(out) < 0 for v in f.verts)]
        geometry = set(near)
        for face in near:
            geometry.update(face.edges)
            geometry.update(face.verts)
        cut = bmesh.ops.bisect_plane(mesh, geom=list(geometry), dist=1e-5, plane_co=at, plane_no=out)
        inside = [f for f in cut["geom"] if isinstance(f, bmesh.types.BMFace) and (f.calc_center_median() - at).dot(out) < 0]
    for face in inside:
        face[slot] = palette.INDEX[colour] + 1
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return obj


def tidy(obj, angle=0.6):
    """After engraving: run faces of one colour that lie in one plane together again"""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    slot = mesh.faces.layers.int["slot"]
    for face in mesh.faces:
        face.material_index = face[slot]
    bmesh.ops.dissolve_limit(mesh, angle_limit=math.radians(angle), use_dissolve_boundaries=False, verts=mesh.verts,
                             edges=mesh.edges, delimit={"MATERIAL"})
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return obj


def steps(a, b, n):
    return [a + (b - a) * i / (n - 1) for i in range(n)]


def webbing(path, out, width, thick=0.003, closed=False, name="webbing"):
    """A flat band along points that lies across the directions `out` (one per
    point, or a rule: point -> direction). kit.strap for where there is no
    one surface to lie on."""
    path = [Vector(p) for p in path]
    count = len(path)
    rings = []
    for i, p in enumerate(path):
        before = path[(i - 1) % count] if closed or i > 0 else p
        after = path[(i + 1) % count] if closed or i < count - 1 else p
        _, up = kit.frame(after - before, out(p) if callable(out) else out[i])
        side = up.cross((after - before).normalized()).normalized() * (width[i] if isinstance(width, list) else width) * 0.5
        rings.append([p + side + up * thick * 0.5, p - side + up * thick * 0.5,
                      p - side - up * thick * 0.5, p + side - up * thick * 0.5])
    if closed:
        rings.append([q.copy() for q in rings[0]])
        return kit.weld(kit.loft(rings, name, False, False), 1e-5)
    return kit.loft(rings, name)


def upright(obj):
    """A plate cut in x and y, stood on edge: its x along +y, its y along +z"""
    return kit.place(obj, turn=(90, 0, 90))


def slab(sections, name):
    """A bar along y, given by sections (y, middle, half width, half height,
    how much of the width its top and bottom keep). Eight-sided, so that its
    long edges catch the light."""
    rings = []
    for y, z, w, h, keep in sections:
        e = h * 0.45
        rings.append([Vector((x, y, z + d)) for x, d in (
            (w * keep, h), (w, h - e), (w, e - h), (w * keep, -h), (-w * keep, -h), (-w, e - h), (-w, h - e), (-w * keep, h))])
    return kit.loft(rings, name)


# --------------------------------------------------------------------- axes

def pick(spans, top, thick, teeth, first, pitch, depth):
    """A toothed blade. spans: (y, height of the blade there); top: y -> its
    upper edge; teeth: how many, the first at `first` and then every `pitch`
    towards the point. Each tooth is steep on the side of the shaft, and the
    blade gets thinner towards the point."""
    def lower(y):
        for (a, ha), (b, hb) in zip(spans, spans[1:]):
            if y <= b:
                return top(y) - ha - (hb - ha) * (y - a) / (b - a)
        return top(y) - spans[-1][1]

    start, end = spans[0][0], spans[-1][0]
    points = [(y, top(y)) for y in steps(start, end, 10)]
    points.append((end - 0.0030, lower(end)))
    for i in reversed(range(teeth)):
        y = first + pitch * i
        points += [(y + 0.0008, lower(y)), (y, lower(y) + depth * (0.75 + 0.5 * i / teeth))]
    points.append((start, lower(start)))
    blade = upright(kit.outline(points, thick, "pick"))
    return kit.push(blade, lambda p, n: Vector((-p.x * 0.62 * (p.y - start) / (end - start), 0, 0)))


def shaft_loft(stations, centre, name, sides=10):
    """Along the shaft. stations: (z, half width across, half width fore and aft)"""
    return kit.loft([kit.ring((0, centre(z), z), x, y, n=sides, square=2.3) for z, x, y in stations], name)


def axe(length, bow, blade, forged, grip, ridges, shaft="axe_shaft", band="axe_grip"):
    """What the three axes share, as a list of painted pieces.

    bow: how far the middle of the shaft stands back from a straight line.
    blade: the pick. forged: sections for slab(), from the adze's edge to where
    it runs into the pick. grip: top and bottom of the rubber sleeve."""
    def centre(z):
        t = max(0.0, min(1.0, -z / length))
        return -bow * math.sin(math.pi * t ** 0.62) ** 1.4

    head = slab(forged, "forged")
    kit.cut_away(head, kit.cylinder((-0.05, 0.001, 0.0010), (0.05, 0.001, 0.0010), 0.0082, sides=10))
    socket = shaft_loft([(-0.010, 0.0094, 0.0145), (-0.019, 0.0126, 0.0180), (-0.047, 0.0122, 0.0176), (-0.052, 0.0106, 0.0158)],
                        centre, "socket")
    parts = [kit.paint(o, "axe_head") for o in (blade, head, socket)]

    top, bottom = grip
    cuts = [-0.045, *((-0.064, -0.073) if band else ()), *steps(-0.14, top - 0.006, 4 if bow else 2)]
    tube = shaft_loft([(z, 0.0104, 0.0152) for z in cuts], centre, "shaft")
    kit.paint(tube, shaft)
    if band:
        kit.paint(tube, band, lambda c, n: -0.073 < c.z < -0.064)
    parts.append(tube)

    # The rubber: a lip at each end, and swellings between the fingers
    stations = [(top, 0.0108, 0.0156), (top - 0.004, 0.0140, 0.0192), (top - 0.012, 0.0136, 0.0188)]
    first, last = top - 0.018, bottom + 0.016
    pitch = (first - last) / ridges
    for i in range(ridges):
        stations += [(first - pitch * i, 0.0116, 0.0164), (first - pitch * (i + 0.5), 0.0136, 0.0190)]
    stations += [(last, 0.0116, 0.0164), (bottom + 0.008, 0.0144, 0.0200), (bottom, 0.0136, 0.0186)]
    parts.append(kit.paint(shaft_loft(stations, centre, "grip"), "axe_grip"))

    spike = kit.loft([
        kit.ring((0, centre(bottom + 0.004), bottom + 0.004), 0.0112, 0.0160, n=10, square=2.3),
        kit.ring((0, centre(bottom - 0.013), bottom - 0.013), 0.0108, 0.0156, n=10, square=2.3),
        kit.ring((0, 0.0005, bottom - 0.030), 0.0052, 0.0128, n=10, square=3.0),
        kit.ring((0, 0.0025, -length + 0.014), 0.0034, 0.0085, n=10, square=3.0),
        kit.ring((0, 0.0060, -length), 0.0010, 0.0016, n=10, square=3.0),
    ], "spike")
    return [*parts, kit.paint(spike, "axe_head")]


@kit.part("axe_50", budget=900, prop=True, shade=0.05)
def axe_50(body):
    """The light axe: a small head on a nearly straight shaft"""
    def top(y):
        return 0.0140 - 0.04 * max(0.0, y) - 2.1 * max(0.0, y - 0.018) ** 2 - 0.06 * max(0.0, y - 0.018)

    blade = pick([(0.012, 0.0270), (0.040, 0.0215), (0.100, 0.0160), (0.132, 0.0024)], top, 0.0056,
                 teeth=6, first=0.052, pitch=0.0118, depth=0.0040)
    forged = [
        (-0.0700, -0.0150, 0.0215, 0.0011, 0.97),
        (-0.0630, -0.0100, 0.0230, 0.0018, 0.96),
        (-0.0480, -0.0020, 0.0210, 0.0028, 0.92),
        (-0.0330, 0.0030, 0.0140, 0.0050, 0.80),
        (-0.0220, 0.0030, 0.0096, 0.0090, 0.66),
        (-0.0110, 0.0005, 0.0086, 0.0145, 0.62),
        (0.0130, -0.0005, 0.0086, 0.0145, 0.62),
        (0.0270, -0.0008, 0.0060, 0.0126, 0.55),
        (0.0420, -0.0020, 0.0024, 0.0106, 0.50),
    ]
    return kit.join(axe(0.50, 0.005, blade, forged, (-0.305, -0.432), 3, shaft="alloy"), "axe_50")


@kit.part("axe_60", budget=900, prop=True, shade=0.05)
def axe_60(body):
    """The all-round axe: curved pick, broad adze, a slightly bent shaft"""
    def top(y):
        return 0.0158 - 0.04 * max(0.0, y) - 2.55 * max(0.0, y - 0.018) ** 2 - 0.10 * max(0.0, y - 0.018)

    blade = pick([(0.012, 0.0300), (0.045, 0.0245), (0.110, 0.0185), (0.152, 0.0026)], top, 0.0066,
                 teeth=8, first=0.050, pitch=0.0118, depth=0.0046)
    forged = [
        (-0.0880, -0.0265, 0.0270, 0.0011, 0.97),
        (-0.0800, -0.0190, 0.0285, 0.0018, 0.96),
        (-0.0600, -0.0060, 0.0255, 0.0030, 0.92),
        (-0.0400, 0.0025, 0.0170, 0.0052, 0.80),
        (-0.0240, 0.0040, 0.0105, 0.0098, 0.66),
        (-0.0120, 0.0010, 0.0092, 0.0160, 0.62),
        (0.0140, 0.0000, 0.0092, 0.0160, 0.62),
        (0.0300, -0.0010, 0.0066, 0.0140, 0.55),
        (0.0480, -0.0038, 0.0026, 0.0118, 0.50),
    ]
    return kit.join(axe(0.60, 0.012, blade, forged, (-0.335, -0.528), 4), "axe_60")


@kit.part("axe_70", budget=900, prop=True, shade=0.05)
def axe_70(body):
    """The long, straight axe of glacier travel, with a wrist leash slipped over its shaft"""
    def top(y):
        return 0.0158 - 0.03 * max(0.0, y) - 1.35 * max(0.0, y - 0.018) ** 2 - 0.05 * max(0.0, y - 0.018)

    blade = pick([(0.012, 0.0300), (0.050, 0.0230), (0.130, 0.0165), (0.168, 0.0026)], top, 0.0064,
                 teeth=6, first=0.086, pitch=0.0118, depth=0.0040)
    forged = [
        (-0.0980, -0.0140, 0.0290, 0.0011, 0.97),
        (-0.0900, -0.0090, 0.0300, 0.0018, 0.96),
        (-0.0680, 0.0000, 0.0255, 0.0030, 0.92),
        (-0.0440, 0.0050, 0.0165, 0.0052, 0.80),
        (-0.0260, 0.0045, 0.0105, 0.0098, 0.66),
        (-0.0120, 0.0010, 0.0092, 0.0160, 0.62),
        (0.0140, 0.0000, 0.0092, 0.0160, 0.62),
        (0.0300, -0.0010, 0.0066, 0.0142, 0.55),
        (0.0500, -0.0020, 0.0026, 0.0114, 0.50),
    ]
    parts = axe(0.70, 0.0, blade, forged, (-0.500, -0.628), 2, band=None)

    # The leash comes out of the hole in the head, runs down the shaft to a
    # slider, and the loop for the wrist hangs round the shaft
    out = lambda p: Vector((p.x, p.y, 0.0))  # noqa: E731
    lead = webbing([(0.0098, 0.001, 0.002), (0.0150, 0.001, -0.016), (0.0165, 0.001, -0.050), (0.0150, 0.002, -0.110),
                    (0.0140, 0.002, -0.200)], out, 0.016, 0.0026)
    loop = webbing([(0.0150, 0.002, -0.195), (0.0165, 0.004, -0.260), (0.0190, 0.008, -0.330), (0.0150, 0.020, -0.372),
                    (0.0, 0.0250, -0.384), (-0.0150, 0.020, -0.372), (-0.0170, 0.008, -0.330), (-0.0140, 0.004, -0.260),
                    (-0.0120, 0.012, -0.214), (0.0, 0.0195, -0.200), (0.0140, 0.012, -0.194)], out, 0.018, 0.0028)
    slider = kit.box((0.0070, 0.024, 0.016), (0.0150, 0.002, -0.196), bevel=0.002, segments=1)
    parts += [kit.paint(lead, "harness_accent"), kit.paint(loop, "harness_accent"), kit.paint(slider, "buckle")]
    return kit.join(parts, "axe_70")


# --------------------------------------------------------------------- skis

def plank(stations, colours, name):
    """A ski or a board along y. stations: (y, half width, base, thickness);
    colours: of the top sheet, the side, the steel edge, the base."""
    rings = []
    for y, w, base, thick in stations:
        edge = base + min(0.0028, thick * 0.3)
        inset = min(0.0035, w * 0.2)
        rings.append([Vector((x, y, z)) for x, z in (
            (-w + inset, base + thick), (w - inset, base + thick), (w, edge), (w, base), (-w, base), (-w, edge))])
    obj = kit.loft(rings, name)
    top, side, edge, base = colours
    count = len(stations) - 1
    kit.paint(obj, side)
    slots = obj.data.attributes["slot"]
    for face in obj.data.polygons[:count * 6]:
        name_ = (top, side, edge, base, edge, side)[face.index % 6]
        slots.data[face.index].value = palette.INDEX[name_] + 1
    return obj


def curve(table, y):
    """Between the values of a table (y, value), smoothly"""
    for (a, va), (b, vb) in zip(table, table[1:]):
        if y <= b:
            t = max(0.0, (y - a) / (b - a))
            return va + (vb - va) * t * t * (3 - 2 * t)
    return table[-1][1]


def rise(y, start, end, height, camber):
    """How far the base stands off its lowest line: an arch between the points
    it rests on (at 0 in the middle, `camber` lower where it rests), then
    turned up towards the end"""
    if abs(y) < abs(start):
        return -camber * math.sin(math.pi / 2 * y / start) ** 2
    return -camber + (height + camber) * ((y - start) / (end - start)) ** 2.1


SKI_TIP, SKI_TAIL = 0.95, -0.80


@kit.part("ski", budget=1200, prop=True, shade=0.06, crease=35)
def ski(body):
    """Touring ski, rockered at both ends, with a pin binding and its brake"""
    sidecut = [(-0.70, 0.052), (-0.03, 0.043), (0.76, 0.059)]
    thick = [(-0.80, 0.008), (-0.55, 0.012), (-0.16, 0.025), (0.24, 0.025), (0.62, 0.011), (0.95, 0.006)]

    def half(y):
        # Rounded off at the ends: the tip long, the tail short
        if y > 0.76:
            t = (y - 0.76) / (SKI_TIP - 0.76)
            return 0.059 * max(0.0, 1.0 - t ** 2.6) ** 0.62 + 0.002
        if y < -0.70:
            t = (y + 0.70) / (SKI_TAIL + 0.70)
            return 0.052 * max(0.0, 1.0 - t ** 4.0) ** 0.40 + 0.004
        return curve(sidecut, y)

    def base(y):
        return -0.025 + (rise(y, 0.50, SKI_TIP, 0.070, 0.0035) if y > 0 else rise(y, -0.56, SKI_TAIL, 0.022, 0.0035))

    ys = [-0.80, -0.794, -0.780, -0.755, -0.70, -0.62, -0.44, -0.22, 0.0, 0.22, 0.42, 0.55, 0.65, 0.72, 0.78, 0.825, 0.865, 0.90,
          0.925, 0.942, 0.95]
    board = plank([(y, half(y), base(y), curve(thick, y)) for y in ys],
                  ("ski_top", "ski_base", "ski_edge", "ski_base"), "ski")
    # A white ridge line along the shovel, and its echo at the tail
    for shape in (
        [(-0.07, 0.50), (0.07, 0.50 + 0.16), (0.07, 0.50 + 0.21), (-0.07, 0.50 + 0.05)],
        [(-0.07, 0.585), (0.07, 0.745), (0.07, 0.865), (-0.07, 0.705)],
        [(-0.07, -0.42), (0.07, -0.58), (0.07, -0.70), (-0.07, -0.54)],
        [(-0.07, -0.345), (0.07, -0.505), (0.07, -0.545), (-0.07, -0.385)],
    ):
        engrave(board, shape, "ski_graphic")
    engrave(board, [(-0.07, 0.905), (0.07, 0.905), (0.07, 0.96), (-0.07, 0.96)], "ski_base")
    parts = [tidy(board)]

    def block(size, at, colour, bevel=0.002, turn=(0, 0, 0)):
        parts.append(kit.paint(kit.box(size, at, bevel=bevel, segments=1, turn=turn), colour))

    # Toe piece: a plate, the housing in front of the boot, two arms whose pins
    # hold the toe from the sides, and the lever that opens them
    block((0.056, 0.112, 0.005), (0, 0.232, 0.0020), "binding_dark", 0.0015)
    block((0.040, 0.050, 0.022), (0, 0.255, 0.0140), "binding", 0.004)
    for sign in (1, -1):
        arm = kit.tube([(0.014 * sign, 0.246, 0.012), (0.036 * sign, 0.232, 0.014), (0.0455 * sign, 0.214, 0.026),
                        (0.0445 * sign, 0.205, 0.034)], [0.0075, 0.0080, 0.0070, 0.0055], 6)
        parts.append(kit.paint(arm, "binding"))
        pin = kit.cylinder((0.046 * sign, 0.205, 0.030), (0.0335 * sign, 0.205, 0.030), 0.0032, 0.0020, 5)
        parts.append(kit.paint(pin, "steel"))
    block((0.020, 0.052, 0.005), (0, 0.298, 0.0200), "binding_dark", 0.0015, (24, 0, 0))

    # Heel piece: its rail, the tower that turns, the two pins, the riser on
    # top; the brake's arms stand up along the ski while the boot is out
    block((0.044, 0.124, 0.006), (0, -0.150, 0.0025), "binding_dark", 0.0015)
    profile = [(0.004, 0.0210, 0.030, 0.034), (0.026, 0.0200, 0.028, 0.030), (0.040, 0.0170, 0.024, 0.026),
               (0.046, 0.0120, 0.018, 0.018)]
    tower = kit.loft([kit.ring((0, -0.152, z), w, f, b, n=8, square=2.6) for z, w, f, b in profile], "tower")
    parts.append(kit.paint(tower, "binding"))
    for sign in (1, -1):
        pin = kit.cylinder((0.0062 * sign, -0.128, 0.031), (0.0062 * sign, -0.104, 0.031), 0.0028, sides=5)
        parts.append(kit.paint(pin, "steel"))
        brake = kit.tube([(0.024 * sign, -0.088, 0.004), (0.050 * sign, -0.094, 0.004), (0.0535 * sign, -0.120, 0.003),
                          (0.0540 * sign, -0.185, -0.010)], 0.0026, 5)
        parts.append(kit.paint(brake, "steel_dark"))
        block((0.010, 0.040, 0.014), (0.0545 * sign, -0.200, -0.014), "binding_dark", 0.003, (12, 0, 0))
    block((0.030, 0.046, 0.006), (0, -0.146, 0.0500), "axe_grip", 0.0015, (-8, 0, 0))
    return kit.join(parts, "ski")


# -------------------------------------------------------------------- board

def strap_binding(turn, at):
    """One strap binding, toes to +x before it is turned: a foot plate, a cupped
    high-back behind the calf, a padded strap over the ankle and one over the toes"""
    parts = []
    disc = kit.cylinder((0, 0, 0.0), (0, 0, 0.0045), 0.062, sides=8)
    parts.append(kit.paint(disc, "binding"))
    plate = kit.outline([(0.110, -0.050), (0.122, -0.030), (0.122, 0.030), (0.110, 0.050), (-0.100, 0.066), (-0.140, 0.044),
                         (-0.152, 0.0), (-0.140, -0.044), (-0.100, -0.066)], 0.008)
    parts.append(kit.paint(kit.place(plate, (0, 0, 0.0070)), "binding_dark"))
    # The rails at the sides rise towards the heel and run round behind it
    rail = [(0.085, 0.060, 0.016), (0.0, 0.066, 0.028), (-0.075, 0.068, 0.050), (-0.128, 0.046, 0.066), (-0.146, 0.018, 0.070)]
    rail += [(x, -y, z) for x, y, z in reversed(rail)]
    hoop = webbing(rail, lambda p: Vector((min(p.x + 0.075, 0.0), p.y, 0.0)),
                   [0.014, 0.018, 0.022, 0.020, 0.020, 0.020, 0.020, 0.022, 0.018, 0.014], 0.009)
    parts.append(kit.paint(hoop, "binding"))
    # High-back: a curved sheet, narrower at the top, leaning forward a little
    rows, across = 3, 4
    points, faces = [], []
    for j in range(rows + 1):
        t = j / rows
        z = 0.040 + 0.215 * t
        w = 0.052 * (1.0 - 0.10 * t) * (1.0 if j < rows else 0.72)
        for i in range(across + 1):
            s = i / across * 2 - 1
            points.append((-0.146 + 0.030 * t + 0.040 * abs(s) ** 2.2 * (1.0 - 0.3 * t), w * s * 1.12, z))
    for j in range(rows):
        for i in range(across):
            a = j * (across + 1) + i
            faces.append((a, a + 1, a + across + 2, a + across + 1))
    back = kit.thicken(kit.new("back", points, faces), 0.006, 0.0)
    kit.outward(back)
    kit.paint(back, "binding_dark")
    parts.append(back)

    def over(path, width, bevel):
        parts.append(kit.paint(webbing(path, lambda p: Vector((0.0 if p.x > 0.05 else -0.55, p.y, max(p.z - 0.03, 0.01))),
                                       width, 0.006), "binding_dark"))
        x, y, z = path[-2]
        ratchet = kit.box((0.034, 0.012, 0.022), (x, y - 0.006, z + 0.003), bevel=bevel, segments=1, turn=(35, 0, 0))
        parts.append(kit.paint(ratchet, "binding"))

    over([(-0.070, 0.074, 0.040), (-0.030, 0.071, 0.082), (0.010, 0.050, 0.118), (0.030, 0.018, 0.134), (0.030, -0.018, 0.134),
          (0.010, -0.050, 0.118), (-0.030, -0.071, 0.082), (-0.070, -0.074, 0.040)],
         [0.024, 0.032, 0.048, 0.054, 0.054, 0.048, 0.032, 0.024], 0.003)
    over([(0.074, 0.070, 0.018), (0.088, 0.069, 0.062), (0.098, 0.046, 0.098), (0.100, 0.0, 0.109), (0.098, -0.046, 0.098),
          (0.088, -0.069, 0.062), (0.074, -0.070, 0.018)], [0.022, 0.026, 0.034, 0.038, 0.034, 0.026, 0.022], 0.0)
    whole = kit.join(parts, "binding")
    return kit.place(whole, at, (0, 0, turn))


@kit.part("board", budget=1200, prop=True, shade=0.08, crease=38)
def board(body):
    """Snowboard with strap bindings, set for riding with the left foot in front"""
    def half(y):
        a = abs(y)
        wide = 0.149 if y > 0 else 0.147
        if a > 0.615:
            t = (a - 0.615) / (0.80 - 0.615)
            return wide * max(0.0, 1.0 - t ** 2.35) ** 0.50 + 0.003
        return curve([(0.0, 0.1265), (0.615, wide)], a)

    thick = [(0.0, 0.0125), (0.40, 0.0115), (0.80, 0.0070)]
    side = [0.20, 0.42, 0.52, 0.60, 0.66, 0.71, 0.75, 0.778, 0.793, 0.80]
    ys = [-y for y in reversed(side)] + [0.0] + side
    deck = plank([(y, half(y), -0.0125 + rise(abs(y), 0.46, 0.80, 0.058, 0.002), curve(thick, abs(y))) for y in ys],
                 ("board_top", "board_base", "ski_edge", "board_base"), "board")
    # Dark peaks towards the nose, their reflection towards the tail
    for sign in (1, -1):
        for shape in (
            [(-0.16, 0.40), (0.16, 0.40), (0.16, 0.455), (-0.16, 0.455)],
            [(-0.16, 0.455), (0.02, 0.455), (-0.055, 0.655)],
            [(-0.16, 0.455), (-0.055, 0.655), (-0.16, 0.520)],
            [(0.02, 0.455), (0.16, 0.455), (0.16, 0.500), (0.085, 0.585), (0.0, 0.508)],
        ):
            engrave(deck, [(x * sign, y * sign) for x, y in shape], "board_graphic")
    front = strap_binding(15, (0.0, 0.26, 0))
    rear = strap_binding(-12, (0.0, -0.26, 0))
    return kit.join([tidy(deck), front, rear], "board")


# -------------------------------------------------------------------- poles

def ski_pole(tip, name, joint, sides):
    """tip: how far below the middle of the grip the point is. joint: where
    the lower tube goes into the upper one."""
    low = -tip + 0.075  # the basket
    parts = [
        kit.paint(kit.cylinder((0, 0, -0.14), (0, 0, joint), 0.0092, sides=sides), "pole_shaft"),
        kit.paint(kit.cylinder((0, 0, joint), (0, 0, low + 0.015), 0.0074, 0.0060, sides), "alloy"),
    ]
    # The clamp that holds the lower tube, with its lever
    profile = ((0.028, 0.0112), (0.022, 0.0132), (-0.010, 0.0120))
    collar = kit.loft([kit.ring((0, 0, joint + z), r, r, n=sides) for z, r in profile], "collar")
    parts.append(kit.paint(collar, "pole_grip"))
    parts.append(kit.paint(kit.box((0.010, 0.010, 0.034), (0.0135, 0, joint + 0.008)), "axe_grip"))
    # Grip: a head that leans forward, a waist for the fingers, foam below it
    grip = kit.loft([kit.ring((0, y, z), w, f, b, n=8, square=2.4) for z, y, w, f, b in (
        (0.074, 0.006, 0.0110, 0.014, 0.014), (0.066, 0.005, 0.0168, 0.022, 0.021), (0.050, 0.003, 0.0162, 0.020, 0.019),
        (0.030, 0.000, 0.0136, 0.0150, 0.0160), (-0.042, 0.000, 0.0142, 0.0162, 0.0170), (-0.054, 0.000, 0.0172, 0.0208, 0.0194),
        (-0.062, 0.000, 0.0125, 0.0135, 0.0135), (-0.152, 0.000, 0.0118, 0.0125, 0.0125))], "grip")
    parts.append(kit.paint(grip, "pole_grip"))
    strap = webbing([(0.004, -0.018, 0.058), (0.012, -0.056, 0.024), (0.014, -0.068, -0.030), (0.0, -0.064, -0.080),
                     (-0.013, -0.052, -0.034), (-0.010, -0.036, 0.022)],
                    lambda p: Vector((p.x, p.y + 0.050, (p.z + 0.012) * 0.8)), 0.020, 0.0030, closed=True)
    parts.append(kit.paint(strap, "strap"))
    # Powder basket: a rim, three spokes, the hub; and the point below it
    circle = [math.tau * i / 10 for i in range(10)]
    rim = kit.tube([(0.050 * math.cos(a), 0.050 * math.sin(a), low) for a in circle], 0.0046, 3, closed=True)
    parts.append(kit.paint(rim, "pole_grip"))
    for a in circle[1::3]:
        spoke = kit.tube([(0, 0, low + 0.008), (0.050 * math.cos(a), 0.050 * math.sin(a), low)], [0.0070, 0.0042], 4,
                         flat=0.6, up=(0, 0, 1))
        parts.append(kit.paint(spoke, "pole_grip"))
    point = kit.loft([kit.ring((0, 0, z), r, r, n=6) for z, r in (
        (low + 0.020, 0.0090), (low - 0.010, 0.0098), (-tip + 0.022, 0.0062), (-tip + 0.018, 0.0040), (-tip, 0.0016))], "point")
    kit.paint(point, "pole_grip")
    parts.append(kit.paint(point, "steel", lambda c, n: c.z < -tip + 0.021))
    return kit.join(parts, name)


@kit.part("pole", budget=500, prop=True, shade=0.05)
def pole(body):
    """Touring pole at its full 1.20 m, with a powder basket"""
    return ski_pole(1.20, "pole", -0.62, 8)


@kit.part("pole_short", budget=400, prop=True, shade=0.05)
def pole_short(body):
    """The same pole pushed together, for the outside of the pack"""
    return ski_pole(0.60, "pole_short", -0.45, 5)


# ---------------------------------------------------------------------- map

def oval(x, y, a, b, turn, n):
    c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
    around = [(a * math.cos(math.tau * i / n), b * math.sin(math.tau * i / n)) for i in range(n)]
    return [(x + u * c - v * s, y + u * s + v * c) for u, v in around]


@kit.part("map", budget=400, prop=True, shade=0.05, crease=6)
def map_(body):
    """Topographic sheet, unfolded, still bent where it was folded"""
    wide, deep = 0.60, 0.42
    xs = steps(-wide / 2, wide / 2, 5)
    ys = [0.0, deep / 2, deep]

    def height(i, j):
        return (0.011 if i % 2 else -0.011) + (0.010 if j == 1 else 0.0) - 0.012 * abs(xs[i] / 0.3) ** 2

    points = [(x, y, height(i, j)) for j, y in enumerate(ys) for i, x in enumerate(xs)]
    row = len(xs)
    faces = [(j * row + i, j * row + i + 1, (j + 1) * row + i + 1, (j + 1) * row + i) for j in range(2) for i in range(row - 1)]
    sheet = kit.thicken(kit.new("map", points, faces), 0.0014, 0.0)
    kit.outward(sheet)
    kit.paint(sheet, "map_paper")
    # The print: a wood in the valley and a lake; the contours of two hills,
    # each a brown shape with a slightly smaller one of paper in it; the
    # contours of the slope between them
    engrave(sheet, [(-0.28, 0.02), (-0.03, 0.02), (-0.08, 0.12), (-0.19, 0.20), (-0.28, 0.20)], "map_green")
    engrave(sheet, oval(0.215, 0.080, 0.050, 0.030, 35, 6), "map_water")
    for x, y, a, b, turn, n in (
            (0.100, 0.268, 0.160, 0.112, 24, 8), (0.108, 0.272, 0.120, 0.080, 28, 8), (0.114, 0.276, 0.080, 0.050, 32, 7),
            (0.118, 0.280, 0.042, 0.024, 36, 6), (-0.200, 0.325, 0.080, 0.060, -20, 7), (-0.205, 0.330, 0.036, 0.026, -10, 6)):
        engrave(sheet, oval(x, y, a, b, turn, n), "map_print")
        engrave(sheet, oval(x, y, a - 0.0045, b - 0.0045, turn, n), "map_paper")
    contour = [(0.285, 0.170), (0.090, 0.095), (0.030, 0.080), (-0.050, 0.150), (-0.095, 0.240), (-0.085, 0.410)]
    for (x, y), (u, v) in zip(contour, contour[1:]):
        across = Vector((v - y, x - u)).normalized() * 0.0024
        engrave(sheet, [(x - across.x, y - across.y), (x + across.x, y + across.y), (u + across.x, v + across.y),
                        (u - across.x, v - across.y)], "map_print")
    # The other side: the folded sheet's cover
    engrave(sheet, [(0.0, 0.0), (0.15, 0.0), (0.15, 0.21), (0.0, 0.21)], "map_print", up=-1)
    engrave(sheet, [(0.014, 0.03), (0.136, 0.03), (0.136, 0.135), (0.014, 0.135)], "map_green", up=-1)
    return tidy(sheet)
