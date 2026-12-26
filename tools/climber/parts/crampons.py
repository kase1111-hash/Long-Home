"""Crampons, worn on either boot (their soles have the same outline), and a
pair strapped up for the outside of a pack.

The frame lies against the sole's underside at z = 0; the points bite 3 to 4
centimetres into the snow below it."""

import math

from mathutils import Vector

import kit
from parts import boots
from parts.boots import middle, outermost, outline
from parts.hands import webbing

UP = Vector((0, 0, 1))


def edge(y, side, grow=0.0):
    """The place on the sole's outline at y, on the outer (1) or inner (-1)
    side, and the way out from it"""
    around = outline(96, grow)
    half = [p for p in around if (p.x - middle(p.y)) * side > 0]
    p = min(half, key=lambda q: abs(q.y - y))
    i = around.index(p)
    d = (around[(i + 1) % 96] - around[i - 1]).normalized()
    return Vector((p.x, p.y, 0)), Vector((-d.y, d.x, 0))


def bar(points, up, width, thick, colour):
    """A flat metal bar along points; width across it, thick along up"""
    return webbing([(Vector(p), Vector(up)) for p in points], width, thick, colour)


def rail(ys, side, colour, height=0.015, thick=0.0032):
    """The upright side of the frame, standing round the edge of the sole"""
    path = []
    for y in ys:
        p, out = edge(y, side, 0.0032)
        path.append((p + UP * (height * 0.5 - 0.006 + boots.spring(y)), out))
    return webbing(path, height, thick, colour)


def spike(root, down, along, width, thick, colour, flare=1.55, blunt=0.0022):
    """A point cut from sheet metal: down is where it goes (and how far),
    along the way its broad side lies, flare how much broader it is where it
    leaves the frame (0: plain)"""
    root, down = Vector(root), Vector(down)
    way = down.normalized()
    along = (Vector(along) - way * way.dot(Vector(along))).normalized()
    side = way.cross(along)
    rings = []
    base = [(0.0, flare), (0.14, 1.0)] if flare else [(0.0, 1.1)]
    for t, w in (*base, (0.55, 0.58), (1.0, blunt / width)):
        a, b = along * (width * w * 0.5), side * (thick * (0.5 if t < 1 else 0.3))
        rings.append([root + down * t + a + b, root + down * t - a + b, root + down * t - a - b, root + down * t + a - b])
    return kit.paint(kit.loft(rings, "spike", start=False), colour)


def side_spikes(ys, length, width, colour, lean=0.0, thick=0.0036, flare=1.55):
    """Points down from the rails, in pairs. lean: how far their tips stand
    forward, by the metre"""
    made = []
    for y in ys:
        for side in (1, -1):
            p, out = edge(y, side, 0.0032)
            ahead = Vector((-out.y, out.x, 0))
            down = Vector((out.x * 0.10, lean + out.y * 0.10, -1.0)) * length
            made.append(spike(p + UP * (-0.002 + boots.spring(y)), down, ahead, width, thick, colour, flare))
    return made


def plate(y0, y1, inset, colour, z=-0.0065, thick=0.0035, waist=0.0):
    """The sheet of plastic under the frame that keeps snow from balling up"""
    points = []
    steps = 5
    for side in (1, -1):
        ys = [y0 + (y1 - y0) * i / (steps - 1) for i in range(steps)]
        for i, y in enumerate(ys if side > 0 else reversed(ys)):
            p, _ = edge(y, side, -inset)
            points.append((p.x - side * waist * math.sin(math.pi * i / (steps - 1)), p.y))
    return kit.paint(kit.place(kit.outline(points, thick), (0, 0, z)), colour)


def cross(y, colour, width=0.014):
    """A bar under the sole, from one side to the other"""
    a, b = edge(y, 1)[0], edge(y, -1)[0]
    z = UP * (-0.0025 + boots.spring(y))
    return bar([a + z, b + z], UP, width, 0.004, colour)


def frame(metal, plates, front, back, height=0.015):
    """Rails, bars across, the bar that joins the two halves, and the plastic.
    front, back: (from y, to y)"""
    parts = []
    for y0, y1 in (front, back):
        for side in (1, -1):
            parts.append(rail([y0 + (y1 - y0) * i / 3 for i in range(4)], side, metal, height))
        parts += [cross(y0 + (y1 - y0) * t, metal) for t in (0.12, 0.88)]
        parts.append(plate(y0 + 0.006, y1 - 0.006, 0.006, plates, waist=0.004))
    a, b = back[1] - 0.02, front[0] + 0.02
    parts.append(bar([(middle(a), a, -0.0035), (middle(b), b, -0.0035)], UP, 0.022, 0.0035, metal))
    return parts


def ankle_strap(trees, thick=0.003):
    """Webbing round the ankle, its buckle on the outer side and the loose end
    hanging from it"""
    lean, y, z = 72, -0.015, 0.128
    loop = [outermost(trees, a, y, z, lean, 0.0030 + thick * 0.5) for a in range(0, 360, 18)]
    parts = [webbing(loop, 0.017, thick, "strap", closed=True)]
    parts.append(webbing([outermost(trees, a, y, z, lean, 0.0070) for a in (52, 66, 80)], 0.024, 0.005, "buckle"))
    parts.append(webbing([outermost(trees, a, y, z, lean, 0.0105) for a in (60, 72)], 0.012, 0.004, "alloy"))
    tail = []
    for a, drop, lift in ((82, 0.002, 0.007), (92, 0.012, 0.009), (99, 0.032, 0.011), (102, 0.056, 0.013)):
        p, normal = outermost(trees, a, y, z, lean)
        tail.append((p - UP * drop + normal * lift, normal))
    parts.append(webbing(tail, 0.017, 0.0025, "strap"))
    return parts


def wire(stations, end=(), steps=13):
    """A wire bail from one side of the sole to the other. stations: (y, how
    far out from the sole's edge, z); end: a place between the two sides"""
    outer, inner = ([edge(y, side, grow)[0] + UP * z for y, grow, z in stations] for side in (1, -1))
    path = kit.resample([*outer, *end, *reversed(inner)], steps)
    return kit.paint(kit.tube(path, 0.0026, 5), "steel_dark")


def wire_bail():
    """The wire over the welt at the toes"""
    return wire([(0.152, 0.006, 0.002), (0.172, 0.0095, 0.020), (0.188, 0.0075, 0.034), (0.202, 0.0035, 0.0372)],
                [Vector((middle(0.212) - 0.005, 0.2155, 0.0372))])


def heel_lever(trees):
    """A bail from the rear rails under the heel's welt, and the lever that
    presses it home"""
    parts = [wire([(-0.045, 0.006, 0.002), (-0.070, 0.010, 0.020), (-0.090, 0.009, 0.034)], steps=10)]
    stem = [outermost(trees, 180, -0.02, z, 90, lift)
            for z, lift in ((0.036, 0.013), (0.058, 0.0075), (0.084, 0.006), (0.104, 0.009))]
    parts.append(webbing(stem, 0.024, 0.007, "crampon_plate"))
    parts.append(webbing([(p + n * 0.004, n) for p, n in stem[1:3]], 0.012, 0.004, "steel_dark"))
    return parts


def front_points(colour, length, width, thick, down, flat):
    """The two that kick into ice, ahead of the toes. flat: lying like a
    chisel, or standing like the pick of an axe"""
    parts = []
    for x in (0.020, -0.027):
        root = Vector((middle(0.19) + x, 0.196, 0.0005))
        back = root + Vector((0, -0.050, -0.0035 - boots.spring(0.196) + boots.spring(0.146)))
        parts.append(bar([back, root], UP, width if flat else 0.012, thick, colour))
        parts.append(spike(root - Vector((0, 0.004, 0)), Vector((0, 1.0, -down)).normalized() * length,
                           (1, 0, 0) if flat else (0, 0, 1), width, thick, colour, flare=0))
    return parts


def cup(trees, colour, heel=False, height=0.018):
    """Plastic round the toes or the heel, fixed to the rails on either side"""
    path = []
    wide = 100 if heel else 112
    y = -0.040 if heel else 0.150
    for i in range(9):
        a = -wide + 2 * wide * i / 8
        z = 0.004 + (0.044 if heel else 0.050) * kit.ease(wide, 45, abs(a))
        p, normal = outermost(trees, a + (180 if heel else 0), y, max(z, 0.036), 90, 0.004)
        path.append((Vector((p.x, p.y, z)), normal))
    return webbing(path, height, 0.004, colour)


def instep_strap(trees):
    """From the cup at the toes back to the strap round the ankle"""
    path = [outermost(trees, 0, 0.150, 0.045, lean, 0.002) for lean in (72, 52)]
    path += [outermost(trees, 0, y, 0.040, 0, 0.002) for y in (0.170, 0.140, 0.108, 0.080, 0.064)]
    return webbing(path, 0.015, 0.003, "strap")


@kit.part("crampons_light", budget=2000, shade=0.05)
def crampons_light(body):
    """Ten aluminium points on plastic cups and webbing"""
    trees = boots.outsides()
    metal = "alloy"
    parts = frame(metal, "strap", (0.085, 0.190), (-0.078, -0.010), 0.013)
    parts += side_spikes((0.096, 0.146), 0.032, 0.022, metal)
    parts += side_spikes((-0.068, -0.020), 0.032, 0.022, metal)
    parts += front_points(metal, 0.026, 0.016, 0.004, 0.55, flat=True)
    parts += [cup(trees, "crampon_plate"), cup(trees, "crampon_plate", heel=True), instep_strap(trees), *ankle_strap(trees)]
    # From the heel's cup up to the strap round the ankle
    for a in (146, -146):
        parts.append(webbing([outermost(trees, a, -0.020, z, 90, 0.0035) for z in (0.052, 0.080, 0.108)], 0.014, 0.003, "strap"))
    return boots.pair(parts, "crampons_light")


@kit.part("crampons_hybrid", budget=2600, shade=0.05)
def crampons_hybrid(body):
    """Twelve points, a plastic cup at the toes and a lever at the heel"""
    trees = boots.outsides()
    metal = "crampon_metal"
    parts = frame(metal, "crampon_plate", (0.062, 0.192), (-0.080, -0.004))
    parts += side_spikes((0.068, 0.112, 0.154), 0.036, 0.021, metal)
    parts += side_spikes((-0.071, -0.014), 0.036, 0.021, metal)
    parts += front_points(metal, 0.036, 0.015, 0.004, 0.42, flat=True)
    parts += [cup(trees, "crampon_plate"), instep_strap(trees)]
    parts += [*heel_lever(trees), *ankle_strap(trees)]
    return boots.pair(parts, "crampons_hybrid")


@kit.part("crampons_steel", budget=3000, shade=0.05)
def crampons_steel(body):
    """Steel for steep ice: long upright front points, wire at the toes, a lever at the heel"""
    trees = boots.outsides()
    metal = "steel"
    parts = frame(metal, "crampon_plate", (0.056, 0.196), (-0.082, -0.002), 0.017)
    parts += side_spikes((0.062, 0.100, 0.138), 0.038, 0.022, metal, thick=0.0042)
    parts += side_spikes((0.176,), 0.040, 0.022, metal, lean=0.75, thick=0.0042)
    parts += side_spikes((-0.072, -0.012), 0.038, 0.022, metal, thick=0.0042)
    parts += front_points(metal, 0.062, 0.017, 0.0045, 0.20, flat=False)
    parts += [wire_bail(), *heel_lever(trees), *ankle_strap(trees)]
    return boots.pair(parts, "crampons_steel")


def folded():
    """One crampon with its bindings laid flat, drawn together to 28 cm"""
    metal = "crampon_metal"
    parts = frame(metal, "crampon_plate", (0.062, 0.192), (-0.080, -0.004))
    parts += side_spikes((0.068, 0.112, 0.154), 0.034, 0.021, metal, flare=0)
    parts += side_spikes((-0.071, -0.014), 0.034, 0.021, metal, flare=0)
    parts += front_points(metal, 0.032, 0.015, 0.004, 0.42, flat=True)
    # The cup at the toes and the lever at the heel, down on the frame
    lie = [(middle(y) + x, y, 0.010) for x, y in ((0.050, 0.150), (0.046, 0.115), (0.020, 0.094),
                                                  (-0.016, 0.094), (-0.040, 0.115), (-0.044, 0.150))]
    parts.append(webbing([(Vector(p), UP) for p in lie], 0.016, 0.004, "crampon_plate"))
    parts.append(bar([(middle(y), y, 0.007) for y in (-0.074, -0.044, -0.014)], UP, 0.024, 0.007, "crampon_plate"))
    whole = kit.join(parts, "crampon")
    # The two halves slide together, and the middle comes to the origin
    kit.push(whole, lambda p, n: Vector((-middle(p.y), -0.075 + 0.032 * kit.ease(0.052, 0.006, p.y), 0)))
    return whole


def bundle_strap(z, deep, wide, turns=0.0):
    """Webbing round the bundle at a height, its corners rounded, drawn a
    little askew"""
    path = []
    for i in range(16):
        a = math.tau * (i + 0.5) / 16
        c, s = math.cos(a), math.sin(a)
        r = (abs(c) ** 5 + abs(s) ** 5) ** -0.2
        out = Vector((c * abs(c) ** 3 / wide, s * abs(s) ** 3 / deep, 0)).normalized()
        path.append((Vector((c * r * wide, s * r * deep, z + turns * c)), out))
    return webbing(path, 0.017, 0.003, "strap", closed=True)


@kit.part("crampons_stowed", budget=1500, prop=True, shade=0.05)
def crampons_stowed(body):
    """A pair of crampons, points inward, strapped up in their own webbing"""
    one = folded()
    other = kit.place(kit.mirror(one), turn=(0, 180, 0))
    for crampon, side in ((one, 1), (other, -1)):
        kit.place(crampon, (0, 0.009 * side, 0.024 * side))
    parts = [kit.place(kit.join([one, other], "pair"), turn=(90, 0, 0))]
    parts += [bundle_strap(0.075, 0.039, 0.062, 0.004), bundle_strap(-0.068, 0.037, 0.050, -0.005)]
    # The buckle, and the end that is left over
    parts.append(bar([(0.012, 0.041, 0.075), (-0.014, 0.041, 0.075)], (0, 1, 0), 0.024, 0.006, "buckle"))
    tail = [(-0.012, 0.046, 0.074), (-0.026, 0.049, 0.062), (-0.031, 0.050, 0.030), (-0.029, 0.049, -0.004)]
    parts.append(bar(tail, (0, 1, 0), 0.017, 0.0025, "strap"))
    return kit.join(parts, "crampons_stowed")
