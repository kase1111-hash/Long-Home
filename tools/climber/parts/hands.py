"""Hands and what is worn on them: bare hands, light gloves, insulated gloves,
mittens.

All four grow from one cage of quads (Skin): a palm of rings, four fingers
that share their webs, and a thumb pulled out of the palm's side. The cage
knows which bone each of its points follows, so everything closes round a
shaft in the same way. Measures are given along the hand's own axes, from the
wrist: d down the arm toward the fingertips, t toward the thumb, p out of the
palm."""

import math

import bpy
from mathutils import Vector

import kit
import rig

DOWN = rig.ARM_DIRECTION
THUMBWARD = Vector((0, 1, 0))
PALMWARD = Vector((DOWN.z, 0, -DOWN.x))
TIP_JOINT = (rig.FINGER_TIPS - rig.HAND).length     # where FingerTips bends
SLANT = (rig.HAND.y - rig.LOWER_ARM.y) / rig.LOWER_ARM_LENGTH       # the forearm lies a little askew to the hand


def at(d, t, p):
    """A place on the right hand"""
    return rig.HAND + DOWN * d + THUMBWARD * t + PALMWARD * p


def on_arm(d):
    """Weights of the wrist: the sleeve's end lies over the joint"""
    hand = kit.ease(-0.050, 0.045, d)
    return {"RightLowerArm": 1.0 - hand, "RightHand": hand}


def on_finger(d):
    """Weights of the palm's end and the fingers"""
    first = kit.ease(0.080, 0.109, d)
    second = kit.ease(TIP_JOINT - 0.012, TIP_JOINT + 0.012, d)
    if first < 1.0:
        wrist = on_arm(d)
        return {**{b: w * (1.0 - first) for b, w in wrist.items()}, "RightFingers": first}
    return {"RightFingers": 1.0 - second, "RightFingerTips": second}


class Skin:
    """The cage: points, the bones they follow, and faces with their colour"""

    def __init__(self):
        self.points, self.weights, self.faces, self.colours = [], [], [], []
        self.hard = 0       # so many of the first faces are a cuff with crisp edges

    def point(self, d, t, p, weights):
        self.points.append(at(d, t, p))
        self.weights.append(weights)
        return len(self.points) - 1

    def face(self, corners, colour):
        self.faces.append(corners)
        self.colours.append(colour)

    def band(self, one, other, colour):
        """Quads between two loops. colour(k) -> name, or None for a hole"""
        n = len(one)
        for k in range(n):
            j = (k + 1) % n
            name = colour(k)
            if name:
                self.face((one[k], one[j], other[j], other[k]), name)

    def fan(self, loop, end, colour):
        """Close a loop to a point: a fingertip"""
        for k in range(len(loop)):
            self.face((loop[k], loop[(k + 1) % len(loop)], end), colour)

    def close(self, loop, colour):
        """Close a loop with quads"""
        n = len(loop)
        for k in range((n - 2) // 2):
            self.face((loop[k], loop[k + 1], loop[n - 2 - k], loop[n - 1 - k]), colour)

    def build(self, name, fine=2):
        """The mesh, shaded as if it had been subdivided `fine` times, but for
        the cuff"""
        obj = kit.new(name, self.points, self.faces)
        kit.outward(obj)
        for colour in set(self.colours):
            mine = {i for i, c in enumerate(self.colours) if c == colour}
            _paint_faces(obj, colour, mine)
        groups = {}
        for index, weights in enumerate(self.weights):
            for bone, weight in weights.items():
                if weight > 0.004:
                    if bone not in groups:
                        groups[bone] = obj.vertex_groups.new(name=bone)
                    groups[bone].add([index], weight, "REPLACE")
        hard = sum(len(f) for f in self.faces[:self.hard])
        own = [Vector(n.vector) for n in crisp(obj).data.corner_normals][:hard]
        model = kit.smooth(kit.copy(obj, name + "_fine"), fine)
        kit.look_like(obj, model)
        kit.remove(model)
        rest = [Vector(n.vector) for n in obj.data.corner_normals][hard:]
        obj.data.normals_split_custom_set(own + rest)
        return obj


def _paint_faces(obj, colour, indices):
    layer = obj.data.attributes.get("slot") or obj.data.attributes.new("slot", "INT", "FACE")
    slot = kit.palette.INDEX[colour] + 1
    for i in indices:
        layer.data[i].value = slot


def crisp(obj, angle=35.0):
    """Keep the edges of a small hard piece sharp when it is joined to a skin
    that brings its own shading"""
    for face in obj.data.polygons:
        face.use_smooth = True
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(angle))
    return obj


def webbing(path, width, thick, colour, closed=False):
    """A strap along (place, which way is up there)"""
    rings = []
    count = len(path)
    for i, (p, up) in enumerate(path):
        before, after = (path[(i + j) % count] if closed else path[max(0, min(count - 1, i + j))] for j in (-1, 1))
        ahead = (after[0] - before[0]).normalized()
        up = (up - ahead * ahead.dot(up)).normalized()
        side, up = up.cross(ahead) * (width * 0.5), up * (thick * 0.5)
        rings.append([p + side + up, p - side + up, p - side - up, p + side - up])
    if closed:
        rings.append([p.copy() for p in rings[0]])
    strap = kit.loft(rings, "webbing", not closed, not closed)
    return kit.paint(kit.weld(strap, 1e-5) if closed else strap, colour)


def left_too(right, name):
    """What is bound to the right side's bones -> the same on both sides"""
    left = kit.mirror(right)
    for group in left.vertex_groups:
        group.name = group.name.replace("Right", "Left")
    both = kit.join([right, left], name)
    both["bound"] = True
    return both


def pair(pieces, name):
    """Right hand of several pieces -> both hands, bound. The first piece is
    the skin with its weights; the others move with the nearest place on it."""
    skin, *others = pieces
    for piece in others:
        crisp(piece)
        rig.bind_like_body(piece, skin, smooth=0)
    return left_too(kit.join(pieces, name), name)


# --------------------------------------------------------------- the cage

def oval(d, thumb, little, back, palm, square=2.2, hollow=0.0, n=20):
    """A ring of the palm or the cuff as (d, t, p), starting at the thumb's
    side and going over the back. hollow: dips the palm in the middle."""
    points = []
    middle, half = (thumb + little) * 0.5, (thumb - little) * 0.5
    middle += min(d, 0.0) * SLANT
    for k in range(n):
        a = math.tau * k / n
        c, s = math.cos(a), math.sin(a)
        r = (abs(c) ** square + abs(s) ** square) ** (-1.0 / square)
        t, p = c * r, -s * r
        dip = 1.0 - hollow * max(0.0, 1.0 - (t / 0.75) ** 2) if p > 0 else 1.0
        points.append((d, middle + half * t, p * (back if p < 0 else palm * dip)))
    return points


def octagon(half, back, palm, square=2.3):
    """Eight places round a finger as (toward the thumb, out of the palm),
    from the back on the thumb's side, over the back"""
    places = []
    for k in range(8):
        a = math.radians(45 + 45 * k)
        c, s = math.cos(a), math.sin(a)
        r = (abs(c) ** square + abs(s) ** square) ** (-1.0 / square)
        places.append((c * r * half, -s * r * (back if s > 0 else palm)))
    return places


# Which of the 20 points of a palm's ring are the borders between fingers and
# the fingers' middles (thumb's side first): on the back, and on the palm
BACK = [1, 2, 3, 4, 5, 6, 7, 8, 9]
PALM = [19, 18, 17, 16, 15, 14, 13, 12, 11]


def grow_fingers(skin, loop, fingers, web, knuckles, pad, colour):
    """From the middle of the palm to the fingertips.

    loop: the palm's last ring. fingers: (middle t, half width, half
    thickness, tip d, spread in degrees), forefinger to little finger.
    web: how far down the five borders between them lie. knuckles: (d for
    each finger, height of the back over them, between them, the palm).
    pad: how much thicker the back of the fingers is than their inside.
    colour(part, span, k) -> palette name; part is palm, finger or tip."""
    borders = [fingers[0][0] + fingers[0][1]]
    borders += [(a[0] - a[1] + b[0] + b[1]) * 0.5 for a, b in zip(fingers, fingers[1:])]
    borders += [fingers[-1][0] - fingers[-1][1]]
    thick = sum(f[2] for f in fingers) / 4

    # Over the knuckles
    down, high, low, under = knuckles
    downs = [down[0]] + [(a + b) * 0.5 for a, b in zip(down, down[1:])] + [down[-1]]
    row = [None] * 20
    for i in range(5):
        inner = 0 < i < 4
        row[BACK[2 * i]] = (downs[i], borders[i], -low * (1.0 if inner else 0.72))
        row[PALM[2 * i]] = (downs[i], borders[i], under * (0.94 if inner else 0.70))
    for i, f in enumerate(fingers):
        row[BACK[2 * i + 1]] = (down[i], f[0], -high)
        row[PALM[2 * i + 1]] = (down[i], f[0], under)
    row[0] = (downs[0], borders[0] + 0.0015, (under - low) * 0.35)
    row[10] = (downs[4], borders[4] - 0.0015, (under - low) * 0.35)
    over = [skin.point(*p, on_finger(p[0])) for p in row]
    skin.band(loop, over, lambda k: colour("palm", 0, k))

    # The loop the fingers start from, and the three webs inside it
    for i in range(5):
        inner = 0 < i < 4
        row[BACK[2 * i]] = (web[i] - (0.005 if inner else 0.0), borders[i], -thick * pad * (0.42 if inner else 0.68))
        row[PALM[2 * i]] = (web[i], borders[i], thick * (0.80 if inner else 0.72))
    for i, f in enumerate(fingers):
        d = (web[i] + web[i + 1]) * 0.5
        row[BACK[2 * i + 1]] = (d - 0.002, f[0], -f[2] * pad * 1.06)
        row[PALM[2 * i + 1]] = (d, f[0], f[2] * 1.12)
    row[0] = (web[0], borders[0] + 0.0006, 0.0)
    row[10] = (web[4], borders[4] - 0.0006, 0.0)
    last = [skin.point(*p, on_finger(p[0])) for p in row]
    skin.band(over, last, lambda k: colour("palm", 1, k))
    webs = [skin.point(web[i] + 0.002, borders[i], thick * 0.15, on_finger(web[i])) for i in (1, 2, 3)]
    webs = [last[0], *webs, last[10]]

    for i, (t, half, thin, tip, spread) in enumerate(fingers):
        previous = [last[BACK[2 * i]], last[BACK[2 * i + 1]], last[BACK[2 * i + 2]], webs[i + 1],
                    last[PALM[2 * i + 2]], last[PALM[2 * i + 1]], last[PALM[2 * i]], webs[i]]
        lean = math.tan(math.radians(spread))
        begin = (web[i] + web[i + 1]) * 0.5
        # Before, on and after the joint, then the rounded end:
        # (d, width, back's thickness, inside's thickness)
        stations = [((begin + TIP_JOINT) * 0.5 - 0.001, 0.98, 1.0, 1.0), (TIP_JOINT - 0.009, 0.96, 0.95, 0.96),
                    (TIP_JOINT, 1.02, 1.05, 0.96), (TIP_JOINT + 0.010, 0.95, 0.94, 0.95),
                    (tip - 0.011, 0.90, 0.80, 0.90), (tip - 0.003, 0.60, 0.42, 0.62)]
        for j, (d, wide, back, inside) in enumerate(stations):
            places = octagon(half * wide, thin * pad * back, thin * inside)
            now = [skin.point(d, t + lean * (d - begin) + a, p, on_finger(d)) for a, p in places]
            skin.band(previous, now, lambda k, j=j: colour("finger", j, k))
            previous = now
        end = skin.point(tip, t + lean * (tip - begin), thin * 0.12, on_finger(tip))
        skin.fan(previous, end, colour("tip", 0, 0))


def grow_thumb(skin, edge, thumb, colour):
    """edge: the hole in the palm's side, eight points from the back on the
    wrist's side, over the back. thumb: stations (d, t, p, half width, half
    thickness) from its base; the last is its tip."""
    root = Vector((0.030, 0.028))
    line = [Vector(s[:3]) for s in thumb]
    previous = edge

    def follow(q):
        w = kit.ease(0.0, 0.030, (Vector(q[:2]) - root).dot(Vector((0.73, 0.68))))
        return {"RightHand": 1.0 - w, "RightThumb": w}

    for j, (_, _, _, half, thin) in enumerate(thumb[:-1]):
        ahead = (line[j + 1] - line[max(j - 1, 0)]).normalized()
        over = Vector((0, 0, -1))
        over = (over - ahead * ahead.dot(over)).normalized()
        across = Vector((ahead.y, -ahead.x, 0)).normalized()     # toward the fingers
        # The thumb's pad faces the fingers more than the palm does
        turn = math.radians(12 + 26 * j / len(thumb))
        across, over = (across * math.cos(turn) + over * math.sin(turn), over * math.cos(turn) - across * math.sin(turn))
        now = []
        for a, p in octagon(half, thin, thin):
            q = line[j] - across * a - over * p
            now.append(skin.point(*q, follow(q)))
        skin.band(previous, now, lambda k, j=j: colour("thumb", j, k))
        previous = now
    skin.fan(previous, skin.point(*line[-1], follow(line[-1])), colour("tip", 0, 0))


def grow_palm(skin, rings, colour, cuff=0):
    """rings: ovals from the cuff to the middle of the palm, the first `cuff`
    spans of them a cuff open at the end. Returns the last loop and the hole
    left for the thumb between the last three."""
    loops = [[skin.point(*p, on_arm(p[0])) for p in ring] for ring in rings]
    skin.close(loops[0], colour("cuff", 0, 0))
    for j in range(len(loops) - 1):
        hole = (0, len(loops[0]) - 1) if j >= len(loops) - 3 else ()
        skin.band(loops[j], loops[j + 1], lambda k, j=j, hole=hole: None if k in hole else colour("cuff", j, k))
        if j + 1 == cuff:
            skin.hard = len(skin.faces)
    a, b, c = loops[-3:]
    return loops[-1], [a[1], b[1], c[1], c[0], c[-1], b[-1], a[-1], a[0]]


def on_top(tree, d, angle, lift=0.0):
    """The place on a glove's outside round the arm at d, and which way it
    faces there. angle: degrees from the thumb's side, over the back"""
    out = THUMBWARD * math.cos(math.radians(angle)) - PALMWARD * math.sin(math.radians(angle))
    hit, normal, _, _ = tree.ray_cast(at(d, 0, 0) + out * 0.2, -out)
    normal = normal if normal.dot(out) > 0 else -normal
    return hit + normal * lift, normal


def across_back(glove, places, width, colour, thick=0.004):
    """A strap lying on a glove. places: (d, angle) as for on_top"""
    tree = kit.surface(glove)
    return webbing([on_top(tree, d, angle, thick * 0.5) for d, angle in places], width, thick, colour)


def leash(mitten):
    """The cord that keeps a mitten on the arm: a loop lying on the gauntlet"""
    tree = kit.surface(mitten)
    loop = ((0.002, 58), (-0.030, 40), (-0.070, 36), (-0.105, 44), (-0.124, 62),
            (-0.105, 80), (-0.070, 88), (-0.030, 84), (0.002, 66))
    path = [on_top(tree, d, angle, 0.0022)[0] for d, angle in loop]
    return kit.paint(kit.tube(kit.resample(path, 11), 0.0040, 3), "gloves_accent")


# --------------------------------------------------------------- the parts

def is_back(part, k, n=20):
    """Whether a face of the cage is on the back of the hand. n: how many
    there are round the palm"""
    return k < n // 2 if part in ("palm", "cuff") else k in (0, 1, 2, 7)


@kit.part("hands", budget=1600, shade=0.05)
def hands(body):
    """Bare hands"""
    skin = Skin()

    def colour(part, span, k):
        nail = (part, span) in (("finger", 5), ("thumb", 4)) and k in (0, 1)
        return "skin_flush" if nail else "skin"

    loop, hole = grow_palm(skin, [
        oval(-0.030, 0.0290, -0.0285, 0.0215, 0.0215, 2.1),
        oval(0.000, 0.0290, -0.0280, 0.0185, 0.0185, 2.2),
        oval(0.018, 0.0305, -0.0325, 0.0160, 0.0210, 2.4, 0.10),
        oval(0.037, 0.0355, -0.0385, 0.0148, 0.0235, 2.5, 0.25),
        oval(0.058, 0.0410, -0.0415, 0.0142, 0.0195, 2.6, 0.25)], colour)
    grow_fingers(
        skin, loop,
        fingers=[(0.0315, 0.0100, 0.0093, 0.177, 4.5), (0.0106, 0.0103, 0.0096, 0.188, 1.5),
                 (-0.0101, 0.0099, 0.0092, 0.179, -2.0), (-0.0298, 0.0090, 0.0082, 0.164, -7.0)],
        web=[0.099, 0.110, 0.112, 0.107, 0.096],
        knuckles=((0.088, 0.091, 0.088, 0.082), 0.0150, 0.0118, 0.0135), pad=1.0, colour=colour)
    grow_thumb(skin, hole, [
        (0.047, 0.047, 0.008, 0.0122, 0.0112), (0.060, 0.060, 0.010, 0.0114, 0.0104), (0.070, 0.0695, 0.011, 0.0114, 0.0102),
        (0.082, 0.0805, 0.010, 0.0110, 0.0088), (0.0905, 0.0880, 0.009, 0.0072, 0.0055), (0.0940, 0.0910, 0.0085, 0, 0)], colour)
    return pair([skin.build("hands")], "hands")


@kit.part("gloves_light", budget=1800, shade=0.05)
def gloves_light(body):
    """Light gloves: stretch backs, leather palms, a short cuff over the sleeve's end"""
    skin = Skin()

    def colour(part, span, k):
        if part == "cuff" and span < 5:
            return "gloves_cuff"
        end = part == "tip" or (part, span) in (("finger", 5), ("thumb", 4))
        return "gloves_main" if is_back(part, k) and not end else "gloves_palm"

    loop, hole = grow_palm(skin, [
        # Inside the sleeve; the cuff's edge, in and out; over the sleeve's end
        oval(-0.012, 0.0430, -0.0430, 0.0390, 0.0390, 2.0),
        oval(-0.029, 0.0520, -0.0520, 0.0505, 0.0480, 2.0),
        oval(-0.030, 0.0550, -0.0550, 0.0535, 0.0510, 2.0),
        oval(-0.004, 0.0530, -0.0525, 0.0505, 0.0485, 2.0),
        oval(0.013, 0.0450, -0.0440, 0.0385, 0.0385, 2.1),
        oval(0.026, 0.0375, -0.0385, 0.0245, 0.0270, 2.3),
        oval(0.041, 0.0395, -0.0420, 0.0185, 0.0260, 2.5, 0.20),
        oval(0.060, 0.0450, -0.0450, 0.0175, 0.0220, 2.6, 0.20)], colour, cuff=3)
    grow_fingers(
        skin, loop,
        fingers=[(0.0350, 0.0117, 0.0112, 0.181, 4.5), (0.0118, 0.0120, 0.0115, 0.192, 1.5),
                 (-0.0115, 0.0116, 0.0111, 0.183, -2.0), (-0.0335, 0.0107, 0.0102, 0.168, -6.0)],
        web=[0.100, 0.111, 0.113, 0.108, 0.097],
        knuckles=((0.088, 0.091, 0.088, 0.082), 0.0185, 0.0150, 0.0160), pad=1.08, colour=colour)
    grow_thumb(skin, hole, [
        (0.049, 0.050, 0.009, 0.0142, 0.0136), (0.061, 0.062, 0.010, 0.0134, 0.0126), (0.071, 0.0715, 0.011, 0.0134, 0.0124),
        (0.083, 0.0825, 0.010, 0.0128, 0.0108), (0.0925, 0.0905, 0.009, 0.0084, 0.0066), (0.0965, 0.0940, 0.0085, 0, 0)], colour)
    glove = skin.build("gloves_light")
    tab = across_back(glove, [(0.008, a) for a in (58, 88, 118)], 0.016, "gloves_accent", 0.003)
    return pair([glove, tab], "gloves_light")


@kit.part("gloves_insulated", budget=2000, shade=0.06)
def gloves_insulated(body):
    """Insulated gloves: padded backs, leather palms and fingertips, a strap at the wrist, a gauntlet"""
    skin = Skin()

    def colour(part, span, k):
        if part == "cuff" and span < 6:
            return "gloves_accent" if span == 1 else "gloves_cuff"
        if (part, span) == ("palm", 1) and is_back(part, k):
            return "gloves_cuff"        # a guard over the knuckles
        end = part == "tip" or (part, span) in (("finger", 5), ("thumb", 4))
        return "gloves_main" if is_back(part, k) and not end else "gloves_palm"

    loop, hole = grow_palm(skin, [
        # Down inside, the gauntlet's edge, and back over the sleeve
        oval(-0.052, 0.0490, -0.0490, 0.0450, 0.0450, 2.0),
        oval(-0.086, 0.0655, -0.0655, 0.0630, 0.0630, 2.0),
        oval(-0.088, 0.0690, -0.0690, 0.0665, 0.0665, 2.0),
        oval(-0.045, 0.0635, -0.0635, 0.0610, 0.0610, 2.0),
        oval(-0.004, 0.0550, -0.0545, 0.0505, 0.0505, 2.0),
        oval(0.017, 0.0460, -0.0465, 0.0375, 0.0370, 2.1),
        oval(0.031, 0.0465, -0.0490, 0.0360, 0.0325, 2.3),
        oval(0.048, 0.0490, -0.0510, 0.0290, 0.0290, 2.5, 0.20),
        oval(0.067, 0.0550, -0.0545, 0.0330, 0.0240, 2.6, 0.20)], colour, cuff=3)
    grow_fingers(
        skin, loop,
        fingers=[(0.0420, 0.0138, 0.0118, 0.187, 4.0), (0.0141, 0.0142, 0.0121, 0.198, 1.3),
                 (-0.0139, 0.0137, 0.0117, 0.189, -1.8), (-0.0402, 0.0127, 0.0109, 0.174, -5.0)],
        web=[0.103, 0.114, 0.116, 0.111, 0.100],
        knuckles=((0.089, 0.092, 0.089, 0.083), 0.0290, 0.0225, 0.0180), pad=1.45, colour=colour)
    grow_thumb(skin, hole, [
        (0.055, 0.057, 0.008, 0.0172, 0.0170), (0.065, 0.068, 0.010, 0.0162, 0.0158), (0.075, 0.0775, 0.011, 0.0160, 0.0152),
        (0.087, 0.0885, 0.010, 0.0150, 0.0134), (0.0975, 0.0970, 0.009, 0.0096, 0.0084), (0.1020, 0.1010, 0.0085, 0, 0)], colour)
    glove = skin.build("gloves_insulated", fine=1)
    strap = across_back(glove, [(0.018, a) for a in (8, 36, 64, 92, 120)], 0.018, "strap")
    tail = across_back(glove, [(0.018, 110), (0.018, 140), (0.014, 168)], 0.014, "gloves_accent", 0.007)
    tab = across_back(glove, [(-0.084, 92), (-0.060, 92)], 0.012, "gloves_accent")
    return pair([glove, strap, tail, tab], "gloves_insulated")


@kit.part("mittens", budget=1400, shade=0.07)
def mittens(body):
    """Big padded mittens with a long gauntlet and a leash"""
    skin = Skin()

    def colour(part, span, k):
        if part == "cuff" and span < 7:
            return "gloves_accent" if span in (1, 2) else "gloves_cuff"
        end = part == "tip" or (part, span) == ("thumb", 4)
        return "gloves_main" if is_back(part, k, 16) and not end else "gloves_palm"

    def ring(*measures):
        return oval(*measures, n=16)

    loop, hole = grow_palm(skin, [
        ring(-0.070, 0.0520, -0.0520, 0.0490, 0.0490, 2.0),
        ring(-0.129, 0.0695, -0.0695, 0.0660, 0.0660, 2.0),
        ring(-0.131, 0.0735, -0.0735, 0.0700, 0.0700, 2.0),
        ring(-0.119, 0.0728, -0.0728, 0.0692, 0.0692, 2.0),
        ring(-0.070, 0.0680, -0.0675, 0.0640, 0.0640, 2.0),
        ring(-0.015, 0.0600, -0.0595, 0.0560, 0.0560, 2.0),
        ring(0.013, 0.0480, -0.0485, 0.0410, 0.0400, 2.1),
        ring(0.031, 0.0530, -0.0555, 0.0470, 0.0370, 2.3),
        ring(0.050, 0.0570, -0.0580, 0.0390, 0.0335, 2.4),
        ring(0.070, 0.0640, -0.0630, 0.0480, 0.0310, 2.5)], colour, cuff=3)
    for measures in [
            (0.095, 0.0615, -0.0600, 0.0370, 0.0245, 2.5),
            (0.119, 0.0655, -0.0630, 0.0470, 0.0270, 2.5),
            (0.143, 0.0605, -0.0580, 0.0350, 0.0235, 2.5),
            (0.169, 0.0590, -0.0555, 0.0420, 0.0250, 2.4),
            (0.192, 0.0440, -0.0410, 0.0275, 0.0190, 2.3),
            (0.203, 0.0240, -0.0220, 0.0130, 0.0110, 2.2)]:
        now = [skin.point(*p, on_finger(p[0])) for p in ring(*measures)]
        skin.band(loop, now, lambda k: "gloves_main" if k < 8 and measures[0] < 0.18 else "gloves_palm")
        loop = now
    skin.close(loop, "gloves_palm")
    grow_thumb(skin, hole, [
        (0.056, 0.064, 0.006, 0.0215, 0.0215), (0.068, 0.076, 0.009, 0.0205, 0.0200), (0.080, 0.0870, 0.010, 0.0200, 0.0190),
        (0.093, 0.0990, 0.009, 0.0180, 0.0165), (0.1040, 0.1080, 0.008, 0.0115, 0.0100), (0.1090, 0.1130, 0.0075, 0, 0)], colour)
    mitten = skin.build("mittens", fine=1)
    strap = across_back(mitten, [(0.013, a) for a in (10, 42, 74, 106, 138, 170)], 0.017, "strap", 0.006)
    return pair([mitten, strap, leash(mitten)], "mittens")
