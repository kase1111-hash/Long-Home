"""What hangs on a pack or comes out of it: rope, bivouac roll, guidebook, shovel, probe.

What is stowed brings the webbing that holds it, since the packs themselves
do not change when something is hung on them."""

import math
import random

from mathutils import Vector

import kit
from parts.packs import assemble, buckle, chip, lay, ribbon, tail

UP = Vector((0, 0, 1))
ROPE = 0.0056          # a 9 mm rope, a little bolder so that strands show


# --------------------------------------------------------------------- rope

def strand(path, seed, sides=4, closed=True):
    """A length of rope with its flecks"""
    rope = kit.paint(kit.tube(path, ROPE, sides, closed=closed), "rope_main")
    pick = random.Random(seed)
    slot = rope.data.attributes["slot"]
    fleck = kit.palette.INDEX["rope_fleck"] + 1
    for face in rope.data.polygons:
        if len(face.vertices) == 4 and pick.random() < 0.17:
            slot.data[face.index].value = fleck
    return rope


def turns(y, z, high, wide, count, points=8, pitch=0.0118, start=0.0):
    """Rope wound round a bundle that runs along x"""
    path = []
    for i in range(int(count * points) + 1):
        a = math.tau * i / points + start
        path.append(Vector((pitch * (i / points - count * 0.5), y + wide * math.cos(a), z + high * math.sin(a))))
    return path


def coil(loops, reach, drop, broad, seed, layers=2):
    """A butterfly coil laid over the top of a pack: long loops, half of them
    down each side, the bundle whipped in the middle.

    reach: from the middle to where it hangs down; drop: how far; broad: half
    the breadth of the bundle; layers: how many strands deep. The origin is under the middle of the bundle."""
    pick = random.Random(seed)
    parts = []
    deep = ROPE * 2.05
    for k in range(loops):
        t = (k + 0.6) / loops
        half = broad * t                    # the loop's two strands lie on either side of the middle
        layer = deep * (0.7 + k % layers) + pick.uniform(-0.0015, 0.0015)
        crown = 0.012 + deep * (k % layers) + 0.012 * math.sqrt(max(0.0, 1 - t * t))
        lobes = []
        for sign in (1, -1):
            low = drop * (0.80 + 0.20 * t) + pick.uniform(-0.016, 0.016)
            lean = pick.uniform(-0.007, 0.007)
            x, y = reach + layer, half + pick.uniform(-0.002, 0.002)
            side = [(x - 0.066, y * 0.98, crown + 0.003), (x - 0.024, y * 1.02, crown - 0.010),
                    (x - 0.005, y * 1.04 + lean * 0.2, crown - 0.034),
                    (x + 0.003, y * 1.06 + lean * 0.4, crown - 0.075), (x + 0.006, y * 1.10 + lean * 0.8, -low + half * 1.1),
                    (x + 0.003, y * 0.80 + lean, -low + half * 0.32)]
            lobes.append([(sign * a, b, c) for a, b, c in side] + [(sign * (x + 0.002), lean, -low)]
                         + [(sign * a, 2 * lean * (i < 2) - b, c) for i, (a, b, c) in enumerate(reversed(side))])
        parts.append(strand(lobes[0] + lobes[1][::-1], seed * 31 + k, 3 if k % layers == 0 and k < loops - 2 else 4))
    # Fills the bundle, so that nobody looks through it
    path = [(-reach - 0.012, 0, -drop * 0.72), (-reach - 0.012, 0, -0.05), (-reach + 0.016, 0, 0.004), (0, 0, 0.012),
            (reach - 0.016, 0, 0.004), (reach + 0.012, 0, -0.05), (reach + 0.012, 0, -drop * 0.72)]
    size = [(broad * 0.45, 0.004), (broad * 0.86, 0.009), (broad * 0.86, 0.011), (broad * 0.76, 0.012), (broad * 0.86, 0.011),
            (broad * 0.86, 0.009), (broad * 0.45, 0.004)]
    core = []
    for i, (p, (w, h)) in enumerate(zip(path, size)):
        d = (Vector(path[min(i + 1, 6)]) - Vector(path[max(i - 1, 0)])).normalized()
        out = Vector((0, 1, 0)).cross(d)
        core.append([Vector(p) + Vector((0, w * math.cos(a), 0)) + out * h * math.sin(a)
                     for a in (math.tau * j / 5 for j in range(5))])
    parts.append(kit.paint(kit.loft(core, "core"), "rope_main"))
    # The whipping, and the two ends
    top = 0.018 + deep * 0.5 * (layers - 1)
    parts.append(strand(turns(0, top - 0.004, 0.010 + 0.007 * layers, broad * 0.98 + 0.006, 3.25), seed + 5, closed=False))
    for sign, long in ((1, 0.085), (-1, 0.060)):
        y = sign * (broad * 0.98 + 0.006)
        end = [(0.018 * sign, y * 0.6, top + 0.020), (0.030 * sign, y * 0.96, top + 0.012), (0.036 * sign, y * 1.08, top - 0.022),
               (0.030 * sign, y * 1.09, top - 0.022 - long)]
        parts.append(strand(kit.resample(end, 5), seed + 7 + sign, closed=False))
        parts.append(kit.paint(kit.cylinder(Vector(end[-1]) + UP * 0.004, Vector(end[-1]) - UP * 0.012, ROPE * 1.15, sides=5),
                               "buckle"))
    # The pack's straps over it
    for sign in (1, -1):
        x, y, z = sign * (reach - 0.075), broad + 0.007, top + 0.004 + 0.006 * layers
        path = [(x, y - 0.004, -0.030), (x, y + 0.003, top - 0.010), (x, y * 0.78, z - 0.001), (x, 0, z + 0.004),
                (x, -y * 0.78, z - 0.001),
                (x, -y - 0.003, top - 0.010), (x, -y + 0.004, -0.045)]
        outs = [(0, 1, 0), (0, 1, 0.2), (0, 0.6, 1), (0, 0, 1), (0, -0.6, 1), (0, -1, 0.2), (0, -1, 0)]
        parts.append(ribbon([Vector(p) for p in path], outs, 0.018, 0.0025))
    return parts


@kit.part("rope_coil_short", budget=2200, prop=True, shade=0.05, crease=95.0)
def rope_coil_short(body):
    """A 9 mm rope of up to 50 m in a butterfly coil, laid over the top of a pack"""
    return kit.join(coil(9, 0.166, 0.225, 0.047, 3), "rope_coil_short")


@kit.part("rope_coil_long", budget=2800, prop=True, shade=0.05, crease=95.0)
def rope_coil_long(body):
    """A rope of 60 m or more, the same way: thicker and hanging lower"""
    return kit.join(coil(12, 0.168, 0.275, 0.057, 8, layers=3), "rope_coil_long")


@kit.part("rope_hank", budget=700, prop=True, shade=0.05, crease=95.0)
def rope_hank(body):
    """A few loops of rope hanging from a fist, which closes round them at the origin"""
    pick = random.Random(12)
    parts = []
    for k in range(6):
        x, long = 0.0085 * (k - 2.5), 0.235 + 0.028 * ((k * 2) % 3) + pick.uniform(-0.01, 0.01)
        out, lean = 0.028 + 0.007 * k, pick.uniform(-0.02, 0.02)
        path = [(x, 0.007, 0.0), (x * 1.3, 0.010, -0.045), (x * 2.2 + lean * 0.3, out, -long * 0.50),
                (x * 2.4 + lean, out * 1.05, -long * 0.82), (x * 2.4 + lean, out * 0.55, -long),
                (x * 2.2 + lean, -out * 0.55, -long), (x * 2.0 + lean, -out * 1.05, -long * 0.82),
                (x * 1.6 + lean * 0.3, -out, -long * 0.50), (x, -0.010, -0.045), (x * 0.8, -0.007, 0.0),
                (x, -0.018, 0.040), (x, 0.0, 0.060 + 0.006 * k), (x, 0.018, 0.040)]
        parts.append(strand(path, 40 + k))
    free = [(0.018, 0.004, 0.030), (0.020, 0.012, -0.040), (0.034, 0.030, -0.140), (0.030, 0.022, -0.300), (0.044, 0.030, -0.400)]
    parts.append(strand(kit.resample(free, 9), 50, closed=False))
    return kit.join(parts, "rope_hank")


# ------------------------------------------------------------------ shelter

def spiral(turns_, inner, outer, thick, points):
    """The outline of a mat rolled up, seen from its end"""
    out, back = [], []
    for i in range(points + 1):
        t = i / points
        a, r = math.tau * turns_ * t + 0.6, inner + (outer - inner) * t
        out.append((r * math.cos(a), r * math.sin(a)))
        back.append(((r - thick) * math.cos(a), (r - thick) * math.sin(a)))
    return out + back[::-1]


@kit.part("bivy_roll", budget=900, prop=True, shade=0.06)
def bivy_roll(body):
    """Foam mat with an orange bivouac sack rolled up in it, in two straps"""
    long, r = 0.215, 0.064
    stations = [(-long, 0.97), (-long + 0.014, 1.02), (-0.148, 1.02), (-0.118, 0.93), (-0.082, 1.03), (0.082, 1.03),
                (0.118, 0.93), (0.148, 1.02), (long - 0.014, 1.02), (long, 0.97)]
    rings = []
    for x, s in stations:
        ring = []
        for i in range(16):
            a = math.tau * i / 16
            step = 1.0 + 0.045 * (1 - i / 16)       # the mat's loose edge makes a step along the roll
            ring.append(Vector((x, r * s * step * 1.05 * math.cos(a), r * s * step * 0.96 * math.sin(a))))
        rings.append(ring)
    parts = [kit.paint(kit.loft(rings, "mat"), "bivy_mat")]
    for sign in (1, -1):
        sack = kit.limb([((sign * (long - 0.010), 0, 0), 0.050, 0.050), ((sign * (long + 0.010), 0, 0), 0.047, 0.047),
                         ((sign * (long + 0.019), 0.002, -0.002), 0.026, 0.028)], 9, "sack", up=(0, 0, 1))
        parts.append(kit.paint(sack, "bivy_sack"))
        whorl = kit.outline(spiral(1.5, 0.022, r * 0.99, 0.0085, 13), 0.022)
        parts.append(kit.paint(kit.place(whorl, (sign * (long + 0.006), 0, 0), (90, 0, 90)), "bivy_mat"))
        # Straps round it, and up to the bottom of the pack
        x, q = 0.118 * sign, r * 0.955
        path = [Vector((x, 1.05 * q * 1.03 * math.cos(a), q * 1.01 * math.sin(a)))
                for a in (math.radians(100 + 48.6 * i) for i in range(8))]
        path = [Vector((x, 0.012, r + 0.045))] + path + [Vector((x, 0.004, r + 0.045))]
        outs = [Vector((0, 1, 0))] + [Vector((0, p.y, p.z)) for p in path[1:-1]] + [Vector((0, -1, 0))]
        parts.append(ribbon(path, outs, 0.020, 0.0030))
        out = Vector((0, -0.94, 0.35))
        at = Vector((x, 0, 0)) + out * (r * 1.02)
        parts.append(buckle(at, (0, 0.35, 0.94), out, 0.021))
        parts.append(tail(at + Vector((0, -0.001, -0.020)), (0, -1, 0), 0.055, 0.015, side=0.006, colour="pack_accent"))
    return assemble(parts, "bivy_roll")


@kit.part("guidebook", budget=160, prop=True, shade=0.03)
def guidebook(body):
    """A worn guidebook, 12 x 18 cm, held shut with an elastic band"""
    wide, tall, thick = 0.120, 0.180, 0.021
    w, t = wide * 0.5, thick * 0.5
    cover = [(w, t), (-w + 0.004, t), (-w - 0.002, t * 0.4), (-w - 0.002, -t * 0.4), (-w + 0.004, -t), (w + 0.002, -t - 0.002),
             (w + 0.002, -t + 0.001), (-w + 0.004, -t + 0.003), (-w + 0.004, t - 0.003), (w, t - 0.003)]
    boards = kit.paint(kit.outline(cover, tall), "book_cover")
    pages = kit.paint(kit.box((wide - 0.010, thick - 0.0055, tall - 0.009), (0.001, 0, 0)), "book_pages")
    title = kit.paint(lay(chip((0.076, 0.050, 0.0012), 0.001), (0.004, t, 0.036), UP, (0, 1, 0)), "book_pages")
    peak = kit.paint(kit.new("peak", [(-0.034, t + 0.0014, 0.016), (0.040, t + 0.0014, 0.016), (0.012, t + 0.0014, 0.052),
                                      (-0.008, t + 0.0014, 0.032)], [(0, 1, 2, 3)]), "map_print")
    kit.thicken(peak, 0.0008, 1.0)
    kit.paint(peak, "map_print")
    band = kit.paint(ribbon([Vector(p) for p in ((0.042, 0, 0.0915), (0.042, t + 0.0008, 0.0905), (0.042, t + 0.0008, -0.0905),
                                                 (0.042, 0, -0.0915))],
                            [(0, 0, 1), (0, 1, 1), (0, 1, -1), (0, 0, -1)], 0.006, 0.0014), "strap")
    marks = [kit.paint(kit.box((0.012, 0.0012, 0.022), (x, y, 0.094)), c) for x, y, c in
             ((0.020, 0.003, "pack_accent"), (-0.014, -0.002, "airbag_handle"))]
    return kit.join([boards, pages, title, peak, band, *marks], "guidebook")


# ---------------------------------------------------------- shovel and probe

def blade(at=(0, 0, 0), nu=8, nv=7):
    """A scoop about 0.23 x 0.28 m, its cutting edge down, hollow toward +y"""
    points, faces = [], []
    for j in range(nv + 1):
        v = j / nv                                                      # 0 at the shoulders, 1 at the edge
        half = 0.100 + 0.016 * kit.ease(0.0, 0.5, v) - 0.010 * kit.ease(0.75, 1.0, v)
        for i in range(nu + 1):
            u = 2 * i / nu - 1
            cup = 0.040 * abs(u) ** 3 * (1 - 0.55 * v) + 0.020 * (1 - v) ** 4
            rib = -0.010 * math.exp(-(u / 0.22) ** 2) * (1 - kit.ease(0.35, 0.85, v))
            tip = 0.022 * (1 - abs(u) ** 2.2) * kit.ease(0.6, 1.0, v)
            teeth = 0.004 * (i % 2) if j == nv else 0.0
            points.append(Vector((u * half, cup + rib + 0.016 * v * v, 0.130 - 0.250 * v - tip + teeth)) + Vector(at))
    for j in range(nv):
        for i in range(nu):
            a = j * (nu + 1) + i
            faces.append((a, a + 1, a + nu + 2, a + nu + 1))
    sheet = kit.new("blade", points, faces)
    kit.thicken(sheet, 0.0035, 0.0)
    return kit.paint(kit.outward(sheet), "shovel_blade")


def tee(at, wide=0.112):
    """The T-grip, across x"""
    at = Vector(at)
    bar = kit.limb([(at + Vector((s * wide, 0, -0.012 * (2 * abs(s)) ** 2)), r, r * 0.85) for s, r in
                    ((-0.5, 0.008), (-0.46, 0.0135), (-0.22, 0.0135), (0, 0.0155), (0.22, 0.0135), (0.46, 0.0135), (0.5, 0.008))],
                   8, "tee", up=(0, 0, 1))
    neck = kit.limb([(at - UP * 0.008, 0.019, 0.013), (at - UP * 0.035, 0.0165, 0.0135), (at - UP * 0.058, 0.0165, 0.0135)], 8,
                    "neck")
    return kit.paint(kit.join([bar, neck], "tee"), "pole_grip")


@kit.part("shovel", budget=700, prop=True, shade=0.06)
def shovel(body):
    """Avalanche shovel put together, 0.95 m, held by its T-grip"""
    parts = [tee((0, 0, 0))]
    parts.append(kit.paint(kit.limb([((0, 0, -0.05), 0.0150, 0.0120), ((0, 0, -0.440), 0.0150, 0.0120)], 8, "upper"),
                           "shovel_shaft"))
    parts.append(kit.paint(kit.limb([((0, 0, -0.425), 0.0175, 0.0145), ((0, 0, -0.455), 0.0175, 0.0145)], 8, "collar"), "buckle"))
    parts.append(kit.paint(kit.limb([((0, 0, -0.45), 0.0125, 0.0100), ((0, 0, -0.690), 0.0125, 0.0100)], 8, "lower"),
                           "shovel_shaft"))
    socket = kit.limb([((0, 0, -0.640), 0.0170, 0.0140), ((0, 0.001, -0.700), 0.0170, 0.0145), ((0, 0.004, -0.770), 0.020, 0.012),
                       ((0, 0.006, -0.840), 0.014, 0.004)], 8, "socket")
    parts.append(kit.paint(socket, "shovel_blade"))
    scoop = blade()
    kit.place(scoop, (0, 0.004, -0.806), (7, 0, 0))
    parts.append(scoop)
    for z in (-0.442, -0.668):
        parts.append(kit.paint(kit.cylinder((0, 0.008, z), (0, 0.0185, z), 0.0055, sides=6), "anodised_red"))
    return assemble(parts, "shovel")


@kit.part("shovel_stowed", budget=600, prop=True, shade=0.06)
def shovel_stowed(body):
    """The shovel taken apart for the outside of a pack: the blade hollow side out, the shaft beside it"""
    x = 0.114
    scoop = blade(nu=6, nv=5)
    socket = kit.limb([((0, -0.004, 0.155), 0.0165, 0.0140), ((0, -0.004, 0.110), 0.0165, 0.0140),
                       ((0, 0.000, 0.050), 0.018, 0.010),
                       ((0, 0.000, 0.000), 0.012, 0.004)], 8, "socket")
    parts = [kit.place(o, turn=(0, 0, 180)) for o in (scoop, kit.paint(socket, "shovel_blade"))]
    parts.append(tee((x, 0.018, 0.205), 0.096))
    parts.append(kit.paint(kit.limb([((x, 0.018, 0.155), 0.0150, 0.0120), ((x, 0.018, -0.175), 0.0150, 0.0120)], 8, "upper"),
                           "shovel_shaft"))
    parts.append(kit.paint(kit.limb([((x, 0.018, -0.165), 0.0175, 0.0145), ((x, 0.018, -0.195), 0.0175, 0.0145)], 8, "collar"),
                           "buckle"))
    for z, y in ((0.070, -0.040), (-0.066, -0.034)):
        path = [(-0.104, 0.040, z), (-0.122, 0.004, z), (-0.119, y + 0.004, z), (-0.100, y - 0.003, z), (0.092, y - 0.003, z),
                (x + 0.010, y + 0.018, z), (x + 0.0185, 0.012, z), (x + 0.010, 0.040, z)]
        outs = [(-1, -0.6, 0), (-1, 0, 0), (-1, -0.7, 0), (-0.3, -1, 0), (0.3, -1, 0), (1, -0.8, 0), (1, 0, 0), (1, 0.6, 0)]
        parts.append(ribbon([Vector(p) for p in path], outs, 0.018, 0.0025))
        parts.append(buckle((0.030, y - 0.0055, z), (1, 0, 0), (0, -1, 0), 0.020))
    return assemble(parts, "shovel_stowed")


@kit.part("probe", budget=300, prop=True, shade=0.03)
def probe(body):
    """Avalanche probe, 2.4 m in six sections, with its tensioning cord at the top"""
    r = 0.0056
    parts = [kit.paint(kit.cylinder((0, 0, -1.060), (0, 0, 1.290), r, sides=6), "probe_tube")]
    parts.append(kit.paint(kit.cylinder((0, 0, -1.055), (0, 0, -1.100), r * 1.35, 0.0015, sides=6), "steel_dark"))
    for i in range(1, 6):
        z = -1.10 + 0.40 * i
        parts.append(kit.paint(kit.cylinder((0, 0, z - 0.022), (0, 0, z + 0.022), r * 1.28, sides=6),
                               "airbag_handle" if i % 2 else "strap"))
    parts.append(kit.paint(kit.cylinder((0, 0, 1.255), (0, 0, 1.300), r * 1.7, r * 1.4, sides=6), "buckle"))
    cord = [(0, 0, 1.298), (0.010, 0.004, 1.330), (0.030, 0.008, 1.322), (0.040, 0.008, 1.270), (0.030, 0.006, 1.215),
            (0.014, 0.004, 1.235),
            (0.008, 0.002, 1.275)]
    parts.append(kit.paint(kit.tube(cord, 0.0022, 3), "airbag_handle"))
    return kit.join(parts, "probe")
