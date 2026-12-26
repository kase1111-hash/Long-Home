"""The three packs, their straps, and the avalanche airbag and beacon.

A pack is a stack of soft cross-sections (section, bag), so that its panels
follow the corners of the bag, with webbing, buckles and pockets laid on it.
All three have the same back panel, so that one set of shoulder straps fits."""

import math

import bmesh
from mathutils import Matrix, Vector

import kit
import rig

UP = Vector((0, 0, 1))
OUT = Vector((0, -1, 0))        # away from the climber's back

# The back panel: flat, just behind the thickest jacket
PANEL_Y = -0.150

# Columns of a section, going round from the middle of the back panel by the climber's right
FRONT, RIGHT, REAR, LEFT = (23, 24, 25, 0, 1, 2), range(3, 9), range(9, 17), range(17, 23)
COLUMNS = 26


# ------------------------------------------------------------ soft bags

def section(z, wide, front, rear, corner=(0.030, 0.045), bow=(0.0, 0.006, 0.010), x=0.0, tilt=0.0):
    """A rounded box seen from above, 26 points. wide: half its width; front,
    rear: the y of its faces; corner: radii at the climber's back and behind;
    bow: how far the front, the sides and the rear swell; tilt: rear lower"""
    near, far = corner
    middle = (front + rear) * 0.5
    half = [(0.0, front + bow[0]), ((wide - near) * 0.5, front + bow[0] * 0.75)]
    for degrees in (90, 45, 0):
        a = math.radians(degrees)
        half.append((wide - near + near * math.cos(a), front - near + near * math.sin(a)))
    for t in (0.25, 0.5, 0.75):
        half.append((wide + bow[1] * (1 - (2 * t - 1) ** 2), front - near + (rear + far - front + near) * t))
    for degrees in (0, -45, -90):
        a = math.radians(degrees)
        half.append((wide - far + far * math.cos(a), rear + far + far * math.sin(a)))
    for t in (0.36, 0.70, 1.0):
        half.append(((wide - far) * (1 - t), rear - bow[2] * (1 - (1 - t) ** 2)))
    ring = half + [(-px, py) for px, py in reversed(half[1:-1])]
    return [Vector((x + px, py, z + tilt * (py - middle))) for px, py in ring]


def bag(sections, name="bag"):
    return kit.loft(sections, name)


def colour_columns(obj, colour, columns, rows=None):
    """Paint whole panels of a bag: its faces lie in rows of 26"""
    slot = kit.palette.INDEX[colour] + 1
    layer = obj.data.attributes["slot"]
    for index in range(len(obj.data.polygons)):
        row, column = divmod(index, COLUMNS)
        if column in columns and (rows is None or row in rows):
            layer.data[index].value = slot


def crisp(obj, degrees=35.0):
    """Keep edges sharper than this sharp, whatever the part does as a whole"""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    for edge in mesh.edges:
        edge.smooth = len(edge.link_faces) == 2 and edge.calc_face_angle(0.0) < math.radians(degrees)
    mesh.to_mesh(obj.data)
    mesh.free()
    return obj


# ------------------------------------------------- webbing and hardware

def lay(obj, at, along, out):
    """Put a thing modelled flat (x across, y along, z out) onto a surface"""
    out = Vector(out).normalized()
    along = Vector(along)
    along = (along - out * along.dot(out)).normalized()
    turn = Matrix((along.cross(out), along, out)).transposed().to_4x4()
    obj.matrix_basis = Matrix.Translation(Vector(at)) @ turn
    return kit.settle(obj)


def chip(size, inset, at=(0, 0, 0), name="chip"):
    """A flat block with sloping sides: 12 triangles that look bevelled"""
    w, d, h = size[0] * 0.5, size[1] * 0.5, size[2]
    base = [(-w, -d, 0), (w, -d, 0), (w, d, 0), (-w, d, 0)]
    top = [(math.copysign(abs(x) - inset, x), math.copysign(abs(y) - inset, y), h) for x, y, _ in base]
    obj = kit.new(name, [Vector(p) + Vector(at) for p in base + top],
                  [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)])
    return obj


def buckle(at, along, out, width=0.024, colour="buckle"):
    """A side-release buckle: the two halves with a waist between them"""
    halves = [chip((width * 1.25, width * 0.95, width * 0.36), 0.0025, (0, -width * 0.40, 0)),
              chip((width * 0.95, width * 0.75, width * 0.28), 0.002, (0, width * 0.42, 0))]
    return kit.paint(lay(kit.join(halves, "buckle"), at, along, out), colour)


def on_surface(tree, p, lift=0.0):
    at, normal, _, _ = tree.find_nearest(Vector(p))
    return at + normal * lift, normal


def ribbon(path, outs, width, thick=0.0028, colour="strap"):
    """Webbing through points that each know which way is out"""
    rings = []
    for i, (p, out) in enumerate(zip(path, outs)):
        d = (path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]).normalized()
        out = (Vector(out) - d * d.dot(Vector(out))).normalized()
        side, w = out.cross(d) * 0.5, width[i] if isinstance(width, (list, tuple)) else width
        rings.append([p + side * w + out * thick, p - side * w + out * thick, p - side * w, p + side * w])
    return kit.paint(kit.loft(rings, "ribbon"), colour)


def thrown(tree, p, inward, lift=0.0):
    """Where a point lands on a surface when it is thrown at it: (place, normal)"""
    p, inward = Vector(p), Vector(inward).normalized()
    at, normal, _, _ = tree.ray_cast(p - inward * 0.3, inward)
    if at is None:
        at, normal, _, _ = tree.find_nearest(p)
    return at + normal * lift, normal


def across(tree, points, width=0.020, lift=0.0020, colour="strap", thick=0.0028, axis=None):
    """Webbing over a surface, through the places nearest to these points; or
    with axis (x, y): level, thrown at that upright line"""
    if axis:
        found = [thrown(tree, p, (axis[0] - p[0], axis[1] - p[1], 0), lift) for p in points]
    else:
        found = [on_surface(tree, p, lift) for p in points]
    return ribbon([f[0] for f in found], [f[1] for f in found], width, thick, colour)


def pouch(tree, corner, along, upward, inward, depth, nu=6, nv=4, colour="mesh_foam", rim="pack_accent", hollow=0.020):
    """A pocket sewn onto a bag. corner, along, upward: its outline in space,
    thrown onto the bag in the direction `inward`. Open at the top with a rim
    of its own colour, or closed all round (rim None)."""
    corner, along, upward, inward = (Vector(v) for v in (corner, along, upward, inward))
    points, faces = [], []
    # Its sides stand up steeply, so that a flat thing fits in
    columns = [0.0] + [0.05 + 0.90 * i / (nu - 2) for i in range(nu - 1)] + [1.0]

    def skin(u, v, off):
        p = corner + along * u + upward * v
        hit = tree.ray_cast(p - inward * 0.25, inward)
        return (hit[0] or p) - inward * off

    for j in range(nv + 1):
        v = j / nv
        for u in columns:
            swell = (1 - (2 * u - 1) ** 14) * (1 - (1 - v) ** 3) * (1.0 - 0.15 * v)
            if rim is None:
                swell = (1 - (2 * u - 1) ** 6) * (1 - (2 * v - 1) ** 6)
            points.append(skin(u, v, -0.002 + (depth + 0.002) * swell))
    rows = [(j * (nu + 1), (j + 1) * (nu + 1)) for j in range(nv)]
    # The rim: its upper edge, then down into the pocket
    lip = len(points)
    if rim:
        for i in range(nu + 1):
            points.append(points[nv * (nu + 1) + i] + inward * min(0.004, depth * 0.4) + upward.normalized() * 0.001)
        for i in range(nu + 1):
            points.append(skin(columns[i], 1.0 - hollow / upward.length, -0.003))
        rows += [(nv * (nu + 1), lip), (lip, lip + nu + 1)]
    for a, b in rows:
        for i in range(nu):
            faces.append((a + i, a + i + 1, b + i + 1, b + i))
    obj = kit.outward(kit.new("pouch", points, faces))
    kit.paint(obj, colour)
    slot = obj.data.attributes["slot"]
    for i in range(nu if rim else 0):
        slot.data[nv * nu + i].value = kit.palette.INDEX[rim] + 1
        slot.data[(nv + 1) * nu + i].value = kit.palette.INDEX["buckle"] + 1
    return obj


def piping(bag_, columns, rows, tree, colour="strap", radius=0.0026):
    """A corded seam along the corners of a bag: which column of points, from
    which row to which"""
    seams = []
    for column in columns:
        path = [bag_.data.vertices[row * COLUMNS + column].co.copy() for row in rows]
        seams.append(kit.tube([p + tree.find_nearest(p)[1] * 0.0008 for p in path], radius, 3))
    return kit.paint(kit.join(seams, "piping"), colour)


def axe_loop(foot, sign=1, colour="pack_accent"):
    """The sewn loop an axe's head hangs in, from its upper end down"""
    path = [(0, 0, 0.004), (0, -0.005, -0.018), (0.002, -0.019, -0.040), (0.004, -0.030, -0.058), (0.005, -0.028, -0.070),
            (0.005, -0.015, -0.071), (0.004, -0.001, -0.058), (0.001, 0.007, -0.036)]
    outs = [(0, -1, 0), (0, -1, 0.3), (0, -1, 0.5), (0, -1, 0.1), (0, -0.5, -1), (0, 0.5, -1), (0, 1, -0.5), (0, 1, -0.2)]
    return ribbon([foot + Vector((x * sign, y, z)) for x, y, z in path], outs, 0.016, 0.0022, colour)


def rim_piping(lid, row, colour="strap", radius=0.0026):
    """The corded seam right round a lid"""
    path = [lid.data.vertices[row * COLUMNS + i].co.copy() for i in range(COLUMNS)]
    return kit.paint(kit.tube(path, radius, 3, closed=True), colour)


def keeper(at, out=0.034, radius=0.018, colour="strap"):
    """The elastic loop that holds an axe's shaft, with its toggle: from the
    bag at `at` as far as 2 x out behind it"""
    at = Vector(at) + OUT * out
    ring = [at + Vector((math.sin(a) * radius, math.cos(a) * out, 0.006 * math.cos(a)))
            for a in (math.tau * i / 10 for i in range(10))]
    cord = kit.paint(kit.tube(ring, 0.0026, 4, closed=True), colour)
    toggle = kit.paint(chip((0.013, 0.016, 0.011), 0.003), "buckle")
    lay(toggle, at + Vector((radius * 0.86, -out * 0.4, -0.002)), UP, (0.9, -0.4, 0))
    return kit.join([cord, toggle], "keeper")


def haul_loop(z, y, wide=0.030, high=0.050):
    """The handle at the top of the back panel"""
    path = [Vector(p) for p in ((-wide, y - 0.006, z - 0.03), (-wide, y, z), (-wide * 0.72, y + 0.004, z + high * 0.75),
                                (0, y + 0.005, z + high), (wide * 0.72, y + 0.004, z + high * 0.75), (wide, y, z),
                                (wide, y - 0.006, z - 0.03))]
    outs = [(-1, 0, 0), (-1, 0, 0), (-0.7, 0, 0.7), (0, 0, 1), (0.7, 0, 0.7), (1, 0, 0), (1, 0, 0)]
    return ribbon(path, outs, 0.020, 0.0035)


def lash_patch(tree, at, inward, size=0.026, colour="strap"):
    """The leather square with two slits that things are lashed to"""
    place_, normal = thrown(tree, at, inward, 0.0002)
    return kit.paint(lay(chip((size, size, 0.004), 0.003), place_, UP if abs(normal.z) < 0.8 else (0, 1, 0), normal), colour)


def daisy(tree, start, end, loops, width=0.018, colour="strap"):
    """Webbing sewn down every few centimetres, standing off in between"""
    start, end = Vector(start), Vector(end)
    path, count = [], loops * 2 + 1
    for i in range(count):
        path.append(thrown(tree, start.lerp(end, i / (count - 1)), -OUT, 0.0060 if i % 2 else 0.0020)[0])
    return kit.paint(kit.strap(path, width, 0.0025, up=OUT), colour)


def tail(at, out, length, width=0.016, side=0.0, colour="strap", tree=None):
    """The loose end of a strap, hanging from its buckle. tree: what it hangs
    in front of, to keep off it"""
    at, out = Vector(at), Vector(out).normalized()
    sway = Vector((side, 0, 0))
    path = [at + out * 0.003, at + out * 0.012 + sway * 0.3 - UP * length * 0.35,
            at + out * 0.008 + sway * 0.8 - UP * length * 0.75, at + out * 0.013 + sway - UP * length]
    for i, off in ((1, 0.013), (2, 0.008), (3, 0.013)):
        if tree:
            sunk = (thrown(tree, path[i], -out)[0] - path[i]).dot(out) + off
            path[i] += out * max(0.0, min(0.03, sunk))
    return kit.paint(kit.strap(path, width, 0.0022, up=out), colour)


def packed(obj, lumps):
    """What is in the bag shows: (where, how wide, how far it pushes out)"""
    return kit.push(obj, lambda p, n: sum(h * math.exp(-((p - Vector(c)).length / r) ** 2) for c, r, h in lumps))


def soften(obj, seed=0.0, depth=0.0055, squeezed=()):
    """Shade a coarse bag like the creased cloth of a fine one. squeezed:
    heights where a strap draws the cloth in, and folds run into it."""
    fine = kit.smooth(kit.copy(obj, "fine"), 2)

    def creases(p, _normal):
        soft = kit.crumple((p.x, p.y, p.z * 1.6), 0.050, seed)
        pulled = 0.0
        for z in squeezed:
            near = math.exp(-((p.z - z) / 0.035) ** 2)
            pulled += near * math.sin((p.x * 1.0 + p.y * 1.3) * 130 + 4 * kit.crumple(p, 0.07, seed + 9))
        return depth * soft + depth * 0.55 * pulled

    kit.push(fine, creases)
    kit.look_like(obj, fine)
    kit.remove(fine)
    return obj


def back_panel(wide=0.115):
    """Two foam pads and one across the loins. They reach the back of the
    thinnest jacket; the thicker ones press into them."""
    pads = []
    for sign in (1, -1):
        pads.append(kit.box((wide - 0.022, 0.040, 0.300), (sign * (wide * 0.5 + 0.006), PANEL_Y + 0.006, 1.290), 0.012, 1))
    pads.append(kit.box((wide * 2 + 0.010, 0.040, 0.085), (0, PANEL_Y + 0.012, 1.085), 0.012, 1))
    return kit.paint(kit.join(pads, "pads"), "mesh_foam")


def sag(p, normal, seed=0.0):
    """The dents and folds of a filled bag, a few millimetres"""
    folds = math.sin(p.z * 95 + 5 * kit.crumple(p, 0.10, seed + 2) + p.x * 16)
    return 0.007 * kit.crumple(p, 0.16, seed + 6) + 0.005 * kit.crumple(p, 0.09, seed) + 0.0016 * folds


def side_strap(tree, z, sign, y, reach=(0.012, 0.075, 0.140, 0.195, 0.250), end=0.118, rear=0.300, clip=0.135, loose=0.06):
    """A compression strap along the side of a pack at one height, round its
    rear corner, with its buckle and tail. reach: how far behind the panel its
    points are."""
    path = [((0.20 if r < rear - 0.06 else 0.165) * sign, y - r, z) for r in reach] + [(end * sign, y - rear, z)]
    strip = across(tree, path, 0.017, axis=(0, y - rear * 0.45))
    at, out = thrown(tree, (0.20 * sign, y - clip, z), (-sign, 0, 0), 0.003)
    return kit.join([strip, buckle(at, (0, 1, 0), out, 0.020), tail(at + Vector((0, 0.022, 0)), out, loose, 0.014, tree=tree)],
                    "side")


def assemble(bits, name):
    """One object. Bags bring their own shading along, so the edges of all that
    is sewn on have to be marked sharp here (kit.finish leaves them alone then)"""
    for bit in bits:
        if not bit.data.has_custom_normals:
            crisp(bit)
    return kit.join(bits, name)


# ------------------------------------------------------------ the packs

@kit.part("pack_standard", budget=3500, crease=50.0)
def pack_standard(body):
    """38 litre alpine pack: lid, daisy chains, compression straps, axe loops"""
    y = PANEL_Y
    rows = [
        # z, half width, front, rear, corners, swelling
        (0.982, 0.092, y - 0.030, y - 0.150, (0.030, 0.040), (0, 0.0, 0.002)),
        (0.990, 0.124, y - 0.012, y - 0.198, (0.032, 0.050), (0, 0.002, 0.004)),
        (1.012, 0.140, y - 0.002, y - 0.222, (0.030, 0.052), (0, 0.004, 0.008)),
        (1.055, 0.147, y, y - 0.234, (0.026, 0.050), (0, 0.006, 0.010)),
        (1.110, 0.150, y, y - 0.240, (0.026, 0.050), (0, 0.008, 0.013)),
        (1.165, 0.149, y, y - 0.240, (0.026, 0.050), (0, 0.005, 0.014)),
        (1.200, 0.144, y, y - 0.236, (0.026, 0.050), (0, -0.004, 0.012)),
        (1.240, 0.149, y, y - 0.240, (0.026, 0.050), (0, 0.007, 0.014)),
        (1.290, 0.150, y, y - 0.239, (0.026, 0.050), (0, 0.008, 0.014)),
        (1.330, 0.146, y, y - 0.234, (0.026, 0.050), (0, 0.001, 0.011)),
        (1.352, 0.142, y, y - 0.230, (0.026, 0.050), (0, -0.004, 0.010)),
        (1.385, 0.146, y - 0.003, y - 0.230, (0.028, 0.054), (0, 0.004, 0.009)),
        (1.425, 0.141, y - 0.012, y - 0.222, (0.032, 0.058), (0, 0.003, 0.007)),
        (1.465, 0.124, y - 0.034, y - 0.204, (0.038, 0.060), (0, 0.001, 0.005)),
        (1.510, 0.104, y - 0.052, y - 0.186, (0.040, 0.050), (0, 0.000, 0.000)),
    ]
    sack = bag([section(z, w, f, r, c, b, x=0.002 * math.sin(z * 17)) for z, w, f, r, c, b in rows], "sack")
    kit.push(sack, lambda p, n: 0.0 if p.y > PANEL_Y - 0.03 else sag(p, n))
    packed(sack, [((0.080, -0.39, 1.275), 0.070, 0.010), ((-0.070, -0.39, 1.110), 0.080, 0.009),
                  ((0.150, -0.30, 1.265), 0.060, 0.007),
                  ((-0.150, -0.25, 1.290), 0.060, 0.005)])
    soften(sack, 1.0, 0.0075, squeezed=(1.200, 1.352, 1.44))
    kit.paint(sack, "pack_main")
    colour_columns(sack, "pack_panel", [*RIGHT, *LEFT])
    colour_columns(sack, "pack_panel", range(COLUMNS), range(0, 3))
    colour_columns(sack, "pack_panel", range(COLUMNS), range(12, 14))
    colour_columns(sack, "mesh_foam", FRONT)
    kit.paint(sack, "pack_panel", lambda c, n: abs(n.z) > 0.95)
    skin = kit.surface(sack)

    # The lid: a flat pouch pulled down over the opening
    lid = bag([
        section(1.462, 0.128, y - 0.058, y - 0.232, (0.030, 0.050), (0, 0.000, 0.004), tilt=0.20),
        section(1.466, 0.150, y - 0.042, y - 0.250, (0.032, 0.056), (0, 0.003, 0.010), tilt=0.20),
        section(1.482, 0.157, y - 0.040, y - 0.258, (0.034, 0.058), (0, 0.004, 0.013), tilt=0.20),
        section(1.504, 0.158, y - 0.041, y - 0.258, (0.036, 0.060), (0, 0.005, 0.013), tilt=0.18),
        section(1.530, 0.150, y - 0.047, y - 0.248, (0.040, 0.064), (0, 0.005, 0.012), tilt=0.15),
        section(1.550, 0.132, y - 0.061, y - 0.228, (0.044, 0.064), (0, 0.004, 0.010), tilt=0.13),
        section(1.562, 0.098, y - 0.086, y - 0.200, (0.040, 0.050), (0, 0.003, 0.006), tilt=0.11),
        section(1.567, 0.050, y - 0.114, y - 0.172, (0.024, 0.026), (0, 0.000, 0.000), tilt=0.10),
    ], "lid")
    kit.push(lid, lambda p, n: sag(p, n, 4.0) * 1.15)
    packed(lid, [((0.080, -0.30, 1.560), 0.070, 0.010), ((-0.060, -0.38, 1.530), 0.060, 0.006)])
    soften(lid, 5.0, 0.0075, squeezed=(1.475,))
    kit.paint(lid, "pack_main")
    colour_columns(lid, "pack_panel", range(COLUMNS), (0, 1))
    top = kit.surface(lid)

    bits = [sack, lid, back_panel()]
    rear = y - 0.30
    for sign in (1, -1):
        bits.append(daisy(skin, (0.036 * sign, rear, 1.415), (0.036 * sign, rear, 1.075), 7))
        # Lid straps: over the lid, down to a buckle on the bag
        over = [on_surface(top, (0.070 * sign, yy, zz), 0.0022) for yy, zz in
                ((y - 0.110, 1.60), (y - 0.150, 1.60), (y - 0.190, 1.60), (y - 0.230, 1.565), (y - 0.29, 1.540),
                 (y - 0.30, 1.510), (y - 0.30, 1.480))]
        low, out = thrown(skin, (0.070 * sign, rear, 1.372), -OUT, 0.003)
        mid = over[-1][0].lerp(low, 0.45) - Vector((0, 0.004, 0))
        bits.append(ribbon([p for p, _ in over] + [mid, low], [n for _, n in over] + [OUT, out], 0.018))
        bits.append(buckle(low + Vector((0, 0, -0.004)), UP, out))
        bits.append(tail(low + Vector((0, 0, -0.022)), out, 0.075, side=0.006 * sign, colour="pack_accent", tree=skin))
        # Compression straps along the sides
        bits.append(side_strap(skin, 1.200, sign, y, clip=0.185, loose=0.055))
        bits.append(side_strap(skin, 1.352, sign, y, loose=0.067))
        # Axe loops at the bottom, and what keeps the shafts at the top
        bits.append(axe_loop(thrown(skin, (0.104 * sign, rear, 1.045), -OUT, 0.001)[0], sign))
        # Pockets of stretch cloth
        bits.append(pouch(skin, (0.16 * sign, y - 0.014, 1.004), (0, -0.150, 0), (0, 0, 0.158), (-sign, 0, 0), 0.025))
        # Where the shafts are held, lash points on the lid, a loop for a ski's tail
        bits.append(keeper(thrown(skin, (0.104 * sign, rear, 1.385), -OUT, 0.0)[0], 0.036 if sign < 0 else 0.022))
        for yy in (y - 0.105, y - 0.215):
            bits.append(lash_patch(top, (0.112 * sign, yy, 1.60), -UP))
        at, out = thrown(skin, (0.2 * sign, y - 0.185, 1.040), (-sign, 0, 0), 0.0)
        bits.append(ribbon([at + UP * 0.022, at + out * 0.013 + UP * 0.012, at + out * 0.013 - UP * 0.012, at - UP * 0.022],
                           [out] * 4, 0.024))
    bits.append(piping(sack, (9, 17), range(3, 14), skin))
    bits.append(rim_piping(lid, 2))
    bits.append(haul_loop(1.462, y - 0.012))
    # Zip of the lid pocket
    zip_ = [(x, y - 0.30, 1.508 + 0.004 * math.cos(x * 20)) for x in (-0.125, -0.085, -0.045, 0.0, 0.045, 0.085, 0.125)]
    bits.append(across(top, zip_, 0.010, 0.0004, "pack_accent", 0.003))
    whole = assemble(bits, "pack_standard")
    rig.bind_rigid(whole, "Pack")
    return whole


@kit.part("pack_light", budget=2200, crease=50.0)
def pack_light(body):
    """20 litre summit pack without a frame: roll top, one daisy chain, a cord across the back"""
    y = PANEL_Y
    rows = [
        (1.030, 0.078, y - 0.022, y - 0.112, (0.026, 0.040), (0, 0.000, 0.002)),
        (1.038, 0.106, y - 0.008, y - 0.150, (0.028, 0.050), (0, 0.002, 0.004)),
        (1.062, 0.123, y, y - 0.172, (0.024, 0.052), (0, 0.004, 0.010)),
        (1.105, 0.131, y, y - 0.183, (0.022, 0.054), (0, 0.006, 0.013)),
        (1.160, 0.132, y, y - 0.184, (0.022, 0.054), (0, 0.007, 0.014)),
        (1.215, 0.129, y, y - 0.178, (0.022, 0.052), (0, 0.006, 0.013)),
        (1.270, 0.124, y, y - 0.169, (0.022, 0.050), (0, 0.004, 0.011)),
        (1.320, 0.119, y, y - 0.158, (0.022, 0.048), (0, 0.002, 0.010)),
        (1.365, 0.116, y - 0.002, y - 0.148, (0.022, 0.044), (0, 0.003, 0.008)),
        (1.405, 0.113, y - 0.008, y - 0.136, (0.022, 0.040), (0, 0.002, 0.006)),
        (1.440, 0.112, y - 0.022, y - 0.120, (0.020, 0.032), (0, 0.000, 0.004)),
        (1.468, 0.114, y - 0.042, y - 0.102, (0.018, 0.022), (0, 0.000, 0.000)),
        (1.488, 0.116, y - 0.056, y - 0.092, (0.012, 0.014), (0, 0.000, 0.000)),
    ]
    sack = bag([section(z, w, f, r, c, b, x=0.003 * math.sin(z * 14 + 1)) for z, w, f, r, c, b in rows], "sack")
    kit.push(sack, lambda p, n: 0.0 if p.y > PANEL_Y - 0.03 else sag(p, n, 11.0))
    packed(sack, [((0.060, -0.33, 1.150), 0.070, 0.010), ((-0.080, -0.32, 1.260), 0.060, 0.006)])
    soften(sack, 12.0, 0.0075, squeezed=(1.35, 1.45))
    kit.paint(sack, "pack_main")
    colour_columns(sack, "pack_panel", range(COLUMNS), range(0, 3))
    colour_columns(sack, "pack_panel", range(COLUMNS), range(9, 12))
    colour_columns(sack, "mesh_foam", FRONT)
    kit.paint(sack, "pack_panel", lambda c, n: abs(n.z) > 0.95)
    skin = kit.surface(sack)
    rear = y - 0.25

    # The mouth, rolled down three times and its ends pulled to the sides
    rings = []
    stations = [(-0.139, 1.432, 0.021, 0.005), (-0.137, 1.456, 0.027, 0.009), (-0.126, 1.479, 0.031, 0.015),
                (-0.098, 1.493, 0.034, 0.020), (-0.045, 1.497, 0.035, 0.022), (0.006, 1.499, 0.034, 0.023),
                (0.055, 1.497, 0.035, 0.022), (0.099, 1.491, 0.033, 0.020), (0.126, 1.477, 0.031, 0.015),
                (0.138, 1.455, 0.027, 0.009), (0.140, 1.432, 0.021, 0.005)]
    for i, (x, z, deep, tall) in enumerate(stations):
        before, after = stations[max(i - 1, 0)], stations[min(i + 1, len(stations) - 1)]
        up = Vector((before[1] - after[1], 0, after[0] - before[0])).normalized()
        rings.append([Vector((x, y - 0.076, z)) + Vector((0, 1, 0)) * deep * math.cos(a) + up * tall * math.sin(a)
                      for a in (math.tau * k / 12 for k in range(12))])
    roll = kit.loft(rings, "roll")
    kit.paint(roll, "pack_main")
    round_ = kit.surface(roll)
    bits = [sack, roll, back_panel(0.100)]
    # The stiff edge of the roll shows as a dark line along it
    bits.append(across(round_, [(x, y - 0.13, 1.497 - 0.3 * x * x) for x in (-0.118, -0.06, 0.0, 0.06, 0.118)], 0.010, 0.0006))
    for sign in (1, -1):
        end, out = on_surface(round_, (0.145 * sign, y - 0.076, 1.445), 0.001)
        low, low_out = thrown(skin, (0.2 * sign, y - 0.085, 1.330), (-sign, 0, 0), 0.003)
        bits.append(ribbon([end + UP * 0.012, end - UP * 0.012, end.lerp(low, 0.55) + Vector((0.004 * sign, 0, 0)), low],
                           [out, out, low_out, low_out], 0.018))
        bits.append(buckle(low + UP * 0.012, UP, low_out, 0.022))
        bits.append(tail(low - UP * 0.010, low_out, 0.070, colour="pack_accent", tree=skin))
        bits.append(lash_patch(skin, (0.082 * sign, rear, 1.100), -OUT, 0.020))
    # One strap over the top, buckled on the back
    over = [on_surface(round_, (0.0, yy, zz), 0.0022) for yy, zz in
            ((y - 0.03, 1.500), (y - 0.060, 1.54), (y - 0.095, 1.54), (y - 0.13, 1.505))]
    low, out = thrown(skin, (0.0, rear, 1.392), -OUT, 0.003)
    bits.append(ribbon([p for p, _ in over] + [over[-1][0].lerp(low, 0.5), low], [n for _, n in over] + [OUT, out], 0.018))
    bits.append(buckle(low, UP, out))
    bits.append(tail(low - UP * 0.020, out, 0.055, side=0.022, colour="pack_accent", tree=skin))
    bits.append(daisy(skin, (0, rear, 1.335), (0, rear, 1.075), 6, colour="pack_accent"))
    bits.append(axe_loop(thrown(skin, (-0.076, rear, 1.082), -OUT, 0.001)[0], -1))
    bits.append(keeper(thrown(skin, (-0.076, rear, 1.350), -OUT, 0.0)[0], 0.024))
    # Stretch pockets low on the sides
    for sign in (1, -1):
        bits.append(pouch(skin, (0.15 * sign, y - 0.012, 1.046), (0, -0.135, 0), (0, 0, 0.140), (-sign, 0, 0), 0.024, nu=5, nv=3))
    bits.append(piping(sack, (9, 17), range(3, 10), skin))
    bits.append(haul_loop(1.450, y - 0.012))
    whole = assemble(bits, "pack_light")
    rig.bind_rigid(whole, "Pack")
    return whole


@kit.part("pack_airbag", budget=3700, crease=50.0)
def pack_airbag(body):
    """45 litre avalanche pack: the airbag folded behind a red zip over the shoulders, a tool pocket"""
    y = PANEL_Y
    near, far = 0.022, 0.036
    rows = [
        (0.978, 0.104, y - 0.024, y - 0.172, (0.028, 0.034), (0, 0.000, 0.002)),
        (0.986, 0.137, y - 0.008, y - 0.216, (0.026, 0.038), (0, 0.002, 0.004)),
        (1.010, 0.151, y, y - 0.236, (near, far), (0, 0.003, 0.006)),
        (1.055, 0.156, y, y - 0.245, (near, far), (0, 0.004, 0.007)),
        (1.110, 0.158, y, y - 0.248, (near, far), (0, 0.005, 0.008)),
        (1.170, 0.157, y, y - 0.247, (near, far), (0, 0.003, 0.008)),
        (1.205, 0.153, y, y - 0.243, (near, far), (0, -0.002, 0.007)),
        (1.245, 0.157, y, y - 0.247, (near, far), (0, 0.004, 0.008)),
        (1.310, 0.158, y, y - 0.247, (near, far), (0, 0.005, 0.008)),
        (1.360, 0.156, y, y - 0.244, (near, far), (0, 0.002, 0.007)),
        (1.390, 0.153, y - 0.002, y - 0.240, (near, far), (0, -0.002, 0.006)),
        (1.430, 0.157, y - 0.010, y - 0.241, (near, far), (0, 0.004, 0.006)),
        (1.480, 0.157, y - 0.028, y - 0.239, (0.028, 0.040), (0, 0.005, 0.006)),
        (1.525, 0.152, y - 0.044, y - 0.234, (0.034, 0.046), (0, 0.004, 0.006)),
        (1.560, 0.140, y - 0.054, y - 0.222, (0.040, 0.052), (0, 0.003, 0.004)),
        (1.582, 0.114, y - 0.070, y - 0.200, (0.040, 0.050), (0, 0.002, 0.002)),
        (1.592, 0.064, y - 0.100, y - 0.164, (0.024, 0.026), (0, 0.000, 0.000)),
    ]
    sack = bag([section(z, w, f, r, c, b, x=0.002 * math.sin(z * 15 + 2), tilt=0.10 * kit.ease(1.45, 1.58, z))
                for z, w, f, r, c, b in rows], "sack")
    kit.push(sack, lambda p, n: 0.0 if p.y > PANEL_Y - 0.03 else sag(p, n, 21.0) * 0.8)
    packed(sack, [((-0.120, -0.39, 1.300), 0.070, 0.007), ((0.060, -0.30, 1.590), 0.080, 0.006),
                  ((0.155, -0.30, 1.300), 0.060, 0.005)])
    soften(sack, 22.0, 0.0065, squeezed=(1.205, 1.390))
    kit.paint(sack, "pack_main")
    colour_columns(sack, "pack_panel", range(COLUMNS), range(0, 3))
    colour_columns(sack, "mesh_foam", FRONT, range(0, 12))
    kit.paint(sack, "pack_panel", lambda c, n: n.z < -0.95)
    # The airbag lies in front of a slanting line: low on the sides, round behind just under the top
    low, high = Vector((0, y - 0.050, 1.215)), Vector((0, y - 0.250, 1.500))
    slant = (high - low).cross(Vector((1, 0, 0))).normalized()
    slant = slant if slant.z > 0 else -slant
    kit.slice_open(sack, low, slant)
    kit.paint(sack, "pack_panel", lambda c, n: (c - low).dot(slant) > 0 and c.z > 1.20)
    skin = kit.surface(sack)
    rear = y - 0.32
    bits = [sack, back_panel(0.120)]

    # The burst zip along that line, with a red stop at either end
    line = []
    for i in range(25):
        a = math.radians(-112 + 224 * i / 24)
        a = a - 0.16 * math.sin(2 * a)                 # closer together round the corners
        inward, z = Vector((-math.sin(a), math.cos(a), 0)), 1.40
        for _ in range(6):
            at, out = thrown(skin, Vector((0, y - 0.125, z)) - inward * 0.12, inward, 0.0016)
            z = low.z + (low.y - at.y) * slant.y / slant.z
        line.append((at, out))
    bits.append(ribbon([p for p, _ in line], [n for _, n in line], 0.013, 0.004, "airbag_balloon"))
    for (at, out), (after, _) in ((line[0], line[1]), (line[-1], line[-2])):
        bits.append(kit.paint(lay(chip((0.017, 0.026, 0.007), 0.003), at, after - at, out), "airbag_handle"))
    # A sewn label on the airbag's cover
    at, out = thrown(skin, (0.040, rear, 1.538), (0, 1, 0), 0.0004)
    bits.append(kit.paint(lay(chip((0.050, 0.022, 0.003), 0.002), at, UP, out), "airbag_handle"))

    # The pocket for shovel and probe, off centre: the axe hangs beside it
    left, right, foot, head = -0.082, 0.118, 1.040, 1.385
    pocket = pouch(skin, (left, rear, foot), (right - left, 0, 0), (0, 0, head - foot), -OUT, 0.028, nu=7, nv=7,
                   colour="pack_main", rim=None)
    crisp(pocket, 70)
    bits.append(pocket)
    tool = kit.surface(pocket)
    edge = [(left + 0.004, foot + 0.02), (left + 0.004, 1.20), (left + 0.006, head - 0.030), (left + 0.030, head - 0.006),
            (0.02, head - 0.004), (right - 0.030, head - 0.006), (right - 0.006, head - 0.030), (right - 0.004, 1.20),
            (right - 0.004, foot + 0.02)]
    bits.append(ribbon(*zip(*[thrown(tool, (x, rear, z), -OUT, 0.001) for x, z in edge]), 0.006, 0.003))
    zip_ = [(left + 0.020, 1.20), (left + 0.020, head - 0.070), (left + 0.045, head - 0.036), (0.02, head - 0.034),
            (right - 0.045, head - 0.036), (right - 0.020, head - 0.070), (right - 0.020, 1.15)]
    bits.append(ribbon(*zip(*[thrown(tool, (x, rear, z), -OUT, 0.0008) for x, z in zip_]), 0.008, 0.0025, "pack_accent"))
    at, out = thrown(tool, (right - 0.020, rear, 1.15), -OUT, 0.003)
    bits.append(tail(at, out, 0.035, 0.009, colour="pack_accent"))
    for x in (left + 0.045, right - 0.045):
        for z in (1.085, 1.300):
            bits.append(lash_patch(tool, (x, rear, z), -OUT, 0.022))

    for sign in (1, -1):
        bits.append(side_strap(skin, 1.205, sign, y, rear=0.290, end=0.135, clip=0.195, loose=0.060))
        bits.append(side_strap(skin, 1.390, sign, y, reach=(0.175, 0.205, 0.230, 0.255), rear=0.290, end=0.128, clip=0.200,
                               loose=0.045))
        bits.append(pouch(skin, (0.17 * sign, y - 0.014, 1.004), (0, -0.155, 0), (0, 0, 0.158), (-sign, 0, 0), 0.025))
        for yy in (y - 0.120, y - 0.205):
            bits.append(lash_patch(skin, (0.105 * sign, yy, 1.62), -UP))
    bits.append(axe_loop(thrown(skin, (-0.112, rear, 1.040), -OUT, 0.001)[0], -1))
    bits.append(keeper(thrown(skin, (-0.112, rear, 1.395), -OUT, 0.0)[0], 0.022))
    bits.append(piping(sack, (9, 17), range(3, 12), skin))
    bits.append(haul_loop(1.468, y - 0.016))
    whole = assemble(bits, "pack_airbag")
    rig.bind_rigid(whole, "Pack")
    return whole


@kit.part("airbag_balloon", budget=1400, shade=0.30, crease=60.0)
def airbag_balloon(body):
    """The 150 litre airbag, full: a horseshoe behind the head and down to both shoulders"""
    # The game grows it from inside the pack's top, at (0, -0.270, 1.565)
    # One side from its end above the shoulder to the top: place, half-width across and along the seam
    side = [((0.356, 0.116, 1.604), 0.045, 0.049), ((0.370, 0.083, 1.609), 0.110, 0.119),
            ((0.388, 0.010, 1.633), 0.143, 0.157), ((0.399, -0.074, 1.680), 0.152, 0.168),
            ((0.388, -0.158, 1.748), 0.146, 0.164), ((0.356, -0.231, 1.826), 0.158, 0.177),
            ((0.293, -0.287, 1.904), 0.160, 0.180), ((0.213, -0.322, 1.965), 0.152, 0.172),
            ((0.110, -0.342, 1.998), 0.164, 0.184)]
    stations = side + [((0.0, -0.348, 2.007), 0.167, 0.187)] + [((-x, y, z), a, b) for (x, y, z), a, b in reversed(side)]
    rings = []
    for i, (p, a, b) in enumerate(stations):
        ahead = Vector(stations[min(i + 1, len(stations) - 1)][0]) - Vector(stations[max(i - 1, 0)][0])
        out = Vector((0, 0.45, 0.9)).cross(ahead).cross(ahead).normalized()
        flat = ahead.cross(out).normalized()
        rings.append([Vector(p) + out * b * math.cos(t) + flat * a * math.sin(t) for t in (math.tau * k / 20 for k in range(20))])
    arch = kit.loft(rings, "arch")
    # The middle of the bag stands on the pack
    middle = kit.limb([(Vector((0, -0.268, 1.537)), 0.095, 0.050), (Vector((0, -0.287, 1.627)), 0.168, 0.090),
                       (Vector((0, -0.315, 1.739)), 0.230, 0.121), (Vector((0, -0.337, 1.862)), 0.241, 0.134),
                       (Vector((0, -0.346, 1.985)), 0.179, 0.101)], 20, "middle", up=(0, 1, 0))
    balloon = kit.fuse([arch, middle], "airbag_balloon", voxel=0.022, rounds=6)

    def drawn(p, _normal):
        """Two welds draw the cloth in; it puckers beside them"""
        near = sum(math.exp(-((p.x - x) / 0.022) ** 2) for x in (-0.132, 0.132)) * kit.ease(1.60, 1.74, p.z)
        return -0.012 * near + 0.003 * kit.crumple(p, 0.11, 31) + 0.0024 * near * math.sin(p.z * 190 + p.y * 145)

    kit.push(balloon, drawn)
    kit.reduce(balloon, 960)
    kit.paint(balloon, "airbag_balloon")
    tree = kit.surface(balloon)
    bits = [balloon]
    # Seam tapes: along the outside of the horseshoe, and down both welds behind
    crest = []
    for p in kit.resample([p for p, _, _ in stations], 31):
        out = (p - Vector((0, -0.10, 1.63))).normalized()
        crest.append(thrown(tree, p + out * 0.17, -out, 0.0024))
    bits.append(ribbon(*zip(*crest), 0.022, 0.0030, "bivy_sack"))
    for sign in (1, -1):
        path = [thrown(tree, (0.132 * sign, -0.65, 1.67 + 0.050 * i), -OUT, 0.0024) for i in range(9)]
        bits.append(ribbon(*zip(*path), 0.015, 0.0030, "bivy_sack"))
    # A patch with the maker's mark
    at, out = thrown(tree, (0.0, -0.65, 1.885), -OUT, 0.0012)
    bits.append(kit.paint(lay(chip((0.120, 0.060, 0.003), 0.002), at, UP, out), "jacket_mark"))
    whole = assemble(bits, "airbag_balloon")
    rig.bind_rigid(whole, "Pack")
    return whole


# ------------------------------------------------------ worn over the clothes

# The right shoulder strap's padded part: from inside the pack over the shoulder and down the chest
SHOULDER = [(0.080, -0.175, 1.440), (0.092, -0.130, 1.480), (0.112, -0.080, 1.505), (0.124, -0.025, 1.515),
            (0.128, 0.030, 1.505), (0.126, 0.075, 1.465), (0.122, 0.110, 1.405), (0.119, 0.130, 1.340),
            (0.121, 0.135, 1.280), (0.128, 0.130, 1.225)]
# and the webbing from there, under the arm, to the pack's lower corner
UNDER_ARM = [(0.128, 0.130, 1.232), (0.146, 0.110, 1.185), (0.174, 0.060, 1.155), (0.190, 0.000, 1.138),
             (0.180, -0.060, 1.128), (0.155, -0.115, 1.124), (0.128, -0.172, 1.122)]


def outermost(tree, p, inward, reach=0.07):
    """The outside of the clothes near p, looking in from a hand's breadth away"""
    at, normal, _, _ = tree.ray_cast(p - inward * reach, inward, reach * 2.5)
    if at is None:
        at, normal, _, _ = tree.find_nearest(p)
    return at, normal if normal.dot(inward) < 0 else -normal


def lying(tree, guide, steps, lift, sign=1, wide=0.020, closed=False):
    """A strap pulled taut over the clothes near a guide: (places, ways out).
    It rests on whatever stands highest under its width and bridges the
    grooves between, as webbing does on a down jacket."""
    places, outs = [], []
    for p in kit.resample(guide, steps, closed):
        p = Vector((p.x * sign, p.y, p.z))
        # Over the shoulder things lie from above, on the chest and the waist from around
        middle = Vector((p.x, -0.02, 1.38)) if p.z > 1.38 else Vector((p.x * 0.6 if p.z > 1.2 else 0.0, -0.01, p.z))
        at, normal = outermost(tree, p, (middle - p).normalized())
        places.append(p if p.y < PANEL_Y and not closed else at)      # its ends are inside the pack
        outs.append(normal)
    last = len(places) - 1

    def either_side(row, i):
        if closed:
            return row[i - 1], row[(i + 1) % len(row)]
        return row[max(i - 1, 0)], row[min(i + 1, last)]

    def even(row):
        result = []
        for i, v in enumerate(row):
            before, after = either_side(row, i)
            result.append((before + v * 2 + after) / 4)
        return result

    for _ in range(4):
        outs = [n.normalized() for n in even(outs)]
    for _ in range(10):
        evened = even(places)
        places = evened if closed else [places[0], *evened[1:-1], places[-1]]
        for i, p in enumerate(places):
            before, after = either_side(places, i)
            side = (after - before).cross(outs[i]).normalized() * wide * 0.4
            high = max((outermost(tree, p + side * s, -outs[i], 0.05)[0] - p).dot(outs[i]) for s in (-1, 0, 1))
            held = 1.0 if closed else kit.ease(PANEL_Y - 0.008, PANEL_Y + 0.012, p.y)
            places[i] = p + outs[i] * max(0.0, min(0.05, high)) * held
    return [p + n * lift for p, n in zip(places, outs)], outs


def shoulder_line(tree, sign):
    """The padded part of a shoulder strap: (places, ways out)"""
    return lying(tree, SHOULDER, 17, 0.002, sign, wide=0.045)


def padded(tree, places, outs, wide, thick, colour="pack_panel", edge="strap"):
    """A foam strap that bends over what it lies on. wide, thick: per point"""
    profile = [(-1.0, 0.15), (-0.68, 0.92), (0.0, 1.0), (0.68, 0.92), (1.0, 0.15), (0.86, -0.55), (-0.86, -0.55)]
    ways, drops = [], []
    for i, (p, n) in enumerate(zip(places, outs)):
        d = (places[min(i + 1, len(places) - 1)] - places[max(i - 1, 0)]).normalized()
        n = (n - d * d.dot(n)).normalized()
        ways.append((n, d.cross(n)))
        drop = []
        for s in (-1, 1):
            q = p + ways[-1][1] * s * wide[i] * 0.45
            drop.append(max(-0.010, min(0.006, (outermost(tree, q, -n, 0.04)[0] - q).dot(n))))
        drops.append(drop)
    rings = []
    for i, (p, (n, side)) in enumerate(zip(places, ways)):
        near = drops[max(i - 1, 0):i + 2]
        left, right = (sum(d[k] for d in near) / len(near) for k in (0, 1))
        rings.append([p + side * s * wide[i] * 0.5 + n * (abs(s) * (left if s < 0 else right) + thick[i] * h) for s,
                      h in profile])
    obj = kit.paint(kit.loft(rings, "padded"), edge)
    slot = obj.data.attributes["slot"]
    for row in range(len(rings) - 1):
        for column in (1, 2):
            slot.data[row * len(profile) + column].value = kit.palette.INDEX[colour] + 1
    return obj


def follow_pack(obj, held=-0.158, free=-0.105):
    """Where a strap comes out of the pack it moves with it: wholly behind
    y = held, not at all in front of y = free"""
    pack = obj.vertex_groups.new(name="Pack")
    names = {g.index: g for g in obj.vertex_groups}
    for vertex in obj.data.vertices:
        share = 1.0 - kit.ease(held, free, vertex.co.y)
        if share < 0.004:
            continue
        cloth = sorted(((g.group, g.weight) for g in vertex.groups if g.group != pack.index), key=lambda g: -g[1])
        for index, _ in cloth[3:]:
            names[index].remove([vertex.index])
        total = sum(w for _, w in cloth[:3]) or 1.0
        for index, weight in cloth[:3]:
            names[index].add([vertex.index], weight / total * (1.0 - share), "REPLACE")
        pack.add([vertex.index], share, "REPLACE")


@kit.part("straps", budget=1600, over=True, crease=38.0)
def straps(body, worn, layer):
    """The pack's shoulder straps, chest strap and belt"""
    tree = kit.surface(worn)
    bits = []
    for sign in (1, -1):
        places, outs = shoulder_line(tree, sign)
        n = len(places)
        wide = [0.050 + 0.014 * math.sin(math.pi * min(1.0, i / (n - 1) * 1.15)) - 0.016 * kit.ease(0.75, 1.0, i / (n - 1))
                for i in range(n)]
        thick = [0.012 - 0.004 * kit.ease(0.8, 1.0, i / (n - 1)) for i in range(n)]
        bits.append(padded(tree, places, outs, wide, thick))
        on_top = [p + o * 0.0125 for p, o in zip(places, outs)]
        bits.append(ribbon(on_top[7:], outs[7:], 0.018, 0.0022))
        end, out = on_top[-1], outs[-1]
        down = (places[-1] - places[-2]).normalized()
        under, under_outs = lying(tree, UNDER_ARM, 12, 0.003, sign)
        under[0] = end - out * 0.006
        bits.append(ribbon(under, under_outs, 0.020))
        bits.append(buckle(end - out * 0.004 + down * 0.006, down, out, 0.026))
        bits.append(tail(end + down * 0.018 - out * 0.002, out, 0.085, 0.018, side=-0.012 * sign, colour="pack_accent"))
    # Chest strap, from one shoulder strap to the other
    guide = [(0.118, 0.14, 1.318), (0.060, 0.16, 1.312), (0.0, 0.17, 1.310), (-0.060, 0.16, 1.312), (-0.118, 0.14, 1.318)]
    places, outs = lying(tree, guide, 9, 0.002)
    for i in (0, -1):
        places[i] += outs[i] * 0.011
    bits.append(ribbon(places, outs, 0.018, 0.003))
    bits.append(buckle(places[4] + outs[4] * 0.002, (1, 0, 0), outs[4], 0.022))
    # Belt: wide where it leaves the pack, webbing in front
    guide = [(0.118, -0.175, 1.085), (0.150, -0.125, 1.085), (0.172, -0.070, 1.085), (0.182, 0.000, 1.085), (0.160, 0.075, 1.085),
             (0.100, 0.122, 1.085), (0.0, 0.145, 1.085)]
    guide += [(-x, yy, z) for x, yy, z in reversed(guide[:-1])]
    places, outs = lying(tree, guide, 27, 0.002, wide=0.044)
    outs = [Vector((o.x, o.y, 0)).normalized() for o in outs]
    middle = 13
    wide = [0.048 - 0.020 * kit.ease(5, 8, middle - abs(i - middle)) for i in range(27)]
    bits.append(ribbon(places, outs, wide, 0.0045))
    bits.append(buckle(places[middle] + outs[middle] * 0.003, (1, 0, 0), outs[middle], 0.030))
    whole = assemble(bits, "straps")
    rig.bind_like_body(whole, worn, smooth=1)       # as the cloth under it moves
    follow_pack(whole)
    return whole


@kit.part("airbag_handle", budget=260, over=True, crease=50.0)
def airbag_handle(body, worn, layer):
    """The red grip that fires the airbag, out of its sleeve on the left shoulder strap"""
    places, outs = shoulder_line(kit.surface(worn), -1)
    at, out = places[10] + outs[10] * 0.0135, outs[10]
    down = (places[12] - places[8]).normalized()
    side = down.cross(out).normalized()
    sleeve = kit.paint(lay(chip((0.034, 0.060, 0.010), 0.004), at - down * 0.020, down, out), "strap")
    stem = kit.paint(lay(chip((0.017, 0.050, 0.010), 0.003), at + down * 0.022 + out * 0.004, down, out), "airbag_handle")
    grip = at + down * 0.050 + out * 0.011
    bar = kit.limb([(grip + side * s + down * (0.006 * (abs(s) / 0.036) ** 2), r, r * 0.85) for s, r in
                    ((-0.037, 0.0060), (-0.032, 0.0105), (-0.014, 0.0098), (0.0, 0.0112), (0.014, 0.0098), (0.032, 0.0105),
                     (0.037, 0.0060))], 10, "bar", up=out)
    kit.paint(bar, "airbag_handle")
    whole = kit.join([sleeve, stem, bar], "airbag_handle")
    rig.bind_like_body(whole, worn, smooth=1)
    return whole


@kit.part("transceiver", budget=500, over=True)
def transceiver(body, worn, layer):
    """Avalanche beacon in its holster on the chest: a band round the ribs, a strap over the right shoulder"""
    tree = kit.surface(worn)
    height = 1.168
    ring = [(0.0, 0.145), (0.10, 0.125), (0.165, 0.070), (0.190, 0.000), (0.165, -0.075), (0.10, -0.120)]
    guide = [(x, y, height) for x, y in ring] + [(0.0, -0.130, height)] + [(-x, y, height) for x, y in reversed(ring[1:])]
    places, outs = lying(tree, guide, 22, 0.0035, closed=True, wide=0.022)
    band = ribbon([*places, places[0]], [*outs, outs[0]], 0.022, 0.0028)
    guide = [(-0.010, 0.150, 1.200), (0.030, 0.150, 1.280), (0.070, 0.135, 1.360), (0.098, 0.095, 1.440), (0.112, 0.030, 1.505),
             (0.108, -0.030, 1.515), (0.092, -0.090, 1.480), (0.060, -0.130, 1.400), (0.020, -0.140, 1.290), (0.0, -0.135, 1.180)]
    # (it goes on behind the back panel, where a pack hides it)
    guide = [(x, max(y, PANEL_Y + 0.001), z) for x, y, z in guide]
    sling = ribbon(*lying(tree, guide, 20, 0.0020), 0.020, 0.0028)
    middle = Vector((-0.030, 0.145, 1.178))
    at, out = outermost(tree, middle, Vector((0, -1, 0)))
    out = (out + Vector((0, 2.5, 0))).normalized()
    side = UP.cross(out).normalized()
    at += out * (max((outermost(tree, at + side * u + UP * v, -out, 0.05)[0] - at).dot(out)
                     for u in (-0.032, 0, 0.032) for v in (-0.045, 0, 0.045)) - 0.003)
    # The holster, the beacon in it with its window up, and the strap that closes it
    holster = kit.paint(lay(chip((0.082, 0.118, 0.016), 0.006), at - out * 0.004, UP, out), "mesh_foam")
    beacon = kit.box((0.064, 0.100, 0.020), (0, 0, 0.020), 0.007, 1)
    kit.paint(beacon, "beacon_body")
    window = kit.paint(chip((0.042, 0.030, 0.003), 0.002, (0, 0.022, 0.0295)), "beacon_face")
    switch = kit.paint(chip((0.018, 0.012, 0.005), 0.003, (0.014, -0.036, 0.0295)), "airbag_handle")
    closing = kit.paint(kit.new("closing", *_bridge(0.078, 0.022, -0.008, 0.032)), "strap")
    device = lay(kit.join([beacon, window, switch, closing], "beacon"), at, UP, out)
    whole = kit.join([band, sling, holster, device], "transceiver")
    rig.bind_like_body(whole, worn, smooth=1)
    return whole


def _bridge(wide, deep, y, high):
    """A flat strap across a thing lying on z = 0: points and faces"""
    outline = [(-wide * 0.5, 0.004), (-wide * 0.5 + 0.006, high), (wide * 0.5 - 0.006, high), (wide * 0.5, 0.004)]
    points = [(x, y + s * deep * 0.5, z) for s in (-1, 1) for x, z in outline]
    return points, [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (3, 2, 1, 0), (4, 5, 6, 7)]
