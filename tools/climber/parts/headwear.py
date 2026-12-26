"""What is worn on the head and neck: hat, helmets, goggles, glasses, buff.

All of it is made in the sculpture's millimetres (see head.py), so that it can
be laid on the skin itself: `resting` pushes a strap out of the cheek, `cast`
finds where a goggle's foam meets the face.
"""

import math

import numpy as np
from mathutils import Matrix, Vector, geometry

import kit
import rig
from parts.head import bands, bend, binding, build, cast, field, slope, within, world

# ------------------------------------------------------------------ helpers


def resting(path, lift=1.2, rounds=4):
    """Points pushed out of the skin where they are in it; and which way is out"""
    p = np.array(path, dtype=float)
    for _ in range(rounds):
        d = field(p)
        p += slope(p) * np.maximum(lift - d, 0.0)[:, None]
    return p, slope(p)


def ribbon(path, normals, width, thick, colour, closed=False, under=True):
    """Webbing: a flat band along points, its broad side to the normals.
    under=False leaves out the side that lies on something."""
    p, n = np.array(path, float), np.array(normals, float)
    ahead = np.roll(p, -1, axis=0) - np.roll(p, 1, axis=0)
    if not closed:
        ahead[0], ahead[-1] = p[1] - p[0], p[-1] - p[-2]
    ahead /= np.linalg.norm(ahead, axis=1, keepdims=True)
    n = n - ahead * (n * ahead).sum(axis=1, keepdims=True)
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    side = np.cross(n, ahead) * np.reshape(np.broadcast_to(np.asarray(width, float) * 0.5, len(p)), (-1, 1))
    top, low = n * thick * 0.5, n * -thick * 0.5
    rows = [p + side + low, p + side + top, p - side + top, p - side + low]
    count = len(p)
    points = [q for row in rows for q in row]
    faces = []
    for k in range(4 if under else 3):
        a, b = k * count, (k + 1) % 4 * count
        for i in range(count if closed else count - 1):
            j = (i + 1) % count
            faces.append((a + i, b + i, b + j, a + j))
    if not closed:
        faces += [(0, 3 * count, 2 * count, count), (count - 1, 2 * count - 1, 3 * count - 1, 4 * count - 1)]
    obj = build(points, faces, colour)
    kit.outward(obj)
    return obj


def block(at, normal, along, size, colour, bevel=2.0):
    """A small hard thing (a buckle, a clip) lying on a surface. size: along, across, thick"""
    n = Vector(normal).normalized()
    a = Vector(along)
    a = (a - n * a.dot(n)).normalized()
    obj = kit.box([s * 0.001 for s in size], bevel=bevel * 0.001, segments=1)
    turn = Matrix((a, n.cross(a), n)).transposed().to_4x4()
    obj.matrix_basis = Matrix.Translation(world(at)) @ turn
    return kit.paint(kit.settle(obj), colour)


# ------------------------------------------------------------------ helmets
#
# A shell is a distance from a point inside it, by the angle round the head
# (0 front, 90 right) and the angle down from the top. It is drawn on a flat
# map (angle down, as a distance from the middle, in the direction round), and
# the holes and the rim are cut out there.

MIDDLE = np.array((0.0, 6.0, 150.0))


def shell_radius(u, v, wide=97.0, front=118.0, back=117.0, tall=103.0, low=165.0, square=2.25):
    """The plain shell both helmets start from: half-widths in millimetres"""
    down = np.radians(np.hypot(u, v))
    turn = np.arctan2(u, v)
    x, y, z = np.sin(turn) * np.sin(down), np.cos(turn) * np.sin(down), np.cos(down)
    return (np.abs(x / wide) ** square + np.abs(y / np.where(y > 0, front, back)) ** square
            + np.abs(z / np.where(z > 0, tall, low)) ** square) ** (-1.0 / square)


def on_shell(places, radius, lift=0.0):
    """Places (u, v) on the map -> points in space, `lift` off the shell"""
    q = np.asarray(places, dtype=float)
    u, v = q[:, 0], q[:, 1]
    down, turn = np.radians(np.hypot(u, v)), np.arctan2(u, v)
    ray = np.stack([np.sin(turn) * np.sin(down), np.cos(turn) * np.sin(down), np.cos(down)], axis=1)
    p = MIDDLE + ray * radius(u, v)[:, None]
    return p + shell_normal(q, radius) * lift if lift else p


def shell_normal(places, radius, step=0.5):
    """Which way is out, at places on the map"""
    q = np.asarray(places, dtype=float)
    du = on_shell(q + (step, 0), radius) - on_shell(q - (step, 0), radius)
    dv = on_shell(q + (0, step), radius) - on_shell(q - (0, step), radius)
    n = np.cross(du, dv)
    n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    out = on_shell(q, radius) - MIDDLE
    return n * np.sign((n * out).sum(axis=1))[:, None]


def around(turns, heights, radius):
    """Places on the map at given heights (z) for given angles round the head"""
    result = []
    down = np.linspace(20, 140, 481)
    for turn, z in zip(turns, heights):
        s, c = math.sin(math.radians(turn)), math.cos(math.radians(turn))
        level = on_shell(np.stack([down * s, down * c], axis=1), radius)[:, 2]
        d = down[int(np.argmin(np.abs(level - z)))]
        result.append((d * s, d * c))
    return np.array(result)


def _away(q, loop):
    """How far a place on the map is from a loop"""
    best = 1e9
    for a, b in zip(loop, [*loop[1:], loop[0]]):
        a, b = np.array(a), np.array(b)
        t = np.clip((q - a) @ (b - a) / ((b - a) @ (b - a)), 0, 1)
        best = min(best, float(np.linalg.norm(q - a - t * (b - a))))
    return best


def rounded(corners, cut=0.25):
    """A polygon with its corners cut off (two points for each)"""
    loop = []
    n = len(corners)
    for i in range(n):
        a, b, c = (np.array(corners[(i + k) % n], float) for k in (-1, 0, 1))
        loop += [tuple(b + (a - b) * cut), tuple(b + (c - b) * cut)]
    return loop


def shell(radius, rim, vents, depth, net, lines=(), inner=15.0, lip=3.0):
    """The hard part of a helmet: its outside with the vents sunk into it, the
    rim, and the inside as far up as one can see. rim: the edge on the map;
    vents: loops on the map; net: free points between them;
    lines: where edges must run, besides."""
    rim = [tuple(q) for q in rim]
    vents = [*vents, *([(-u, v) for u, v in reversed(loop)] for loop in vents)]
    free = [q for q in net if within(q, rim) and _away(np.array(q), rim) > 7
            and all(not within(q, w) and _away(np.array(q), w) > 5.5 for w in vents)
            and all(_away(np.array(q), w) > 4 for w in lines)]
    places, loops = [], []
    for loop in [rim, *vents]:
        loops.append(list(range(len(places), len(places) + len(loop))))
        places += loop
    edges = []
    for line in lines:
        edges += [(len(places) + i, len(places) + i + 1) for i in range(len(line) - 1)]
        places += line
    places += free
    out = geometry.delaunay_2d_cdt([Vector(q) for q in places], edges, loops, 1, 1e-6)
    flat = np.array([tuple(q) for q in out[0]])
    top = [f for f in out[2] if not any(within(flat[list(f)].mean(axis=0), w) for w in vents)]
    pieces = [build(on_shell(flat, radius), top, "helmet_main")]
    for loop in vents:
        edge = on_shell(loop, radius)
        middle = edge.mean(axis=0)
        floor = edge - shell_normal(loop, radius) * depth
        floor = floor + (middle - edge) * 0.12
        pieces.append(bands([edge, floor], "helmet_main", cap="helmet_vent"))
    # Round the rim and up the inside, until the hair hides the rest
    edge = on_shell(rim, radius)
    n = shell_normal(rim, radius)
    down = np.array((0, 0, -1.0))
    pieces.append(bands([edge, edge - n * lip + down * lip * 0.9, edge - n * (inner - 2) + down * lip * 0.5,
                         edge - n * (inner + 9) + (0, 0, 20.0)], "helmet_vent"))
    whole = kit.join(pieces, "shell")
    kit.weld(whole, 2e-5)
    return kit.outward(whole)


def free_net(rings):
    """Points for `shell`: (angle down, how many, first angle round)"""
    points = [(0.0, 0.0)]
    for down, count, first in rings:
        for k in range(count):
            a = math.radians(first + 360.0 * k / count)
            points.append((down * math.sin(a), down * math.cos(a)))
    return points


def chin_straps(rim_z):
    """Webbing from the helmet in front of and behind each ear, meeting under
    the lobe, on under the jaw to the buckle. rim_z: heights of its two ends."""
    front = [(80, 52, rim_z[0]), (73, 40, 124), (71, 31, 100), (69, 21, 76), (64, 9, 57)]
    rear = [(76, -46, rim_z[1]), (66, -32, 100), (62, -20, 80), (64, 6, 56)]
    chin = [(65, 9, 60), (60, 16, 38), (45, 33, 12), (24, 52, 2), (0, 60, 0)]
    pieces = [ribbon(*resting(bend(path, 2), 1.5), 14, 1.8, "helmet_strap") for path in (front, rear, chin)]
    knot, out = resting([(65, 8, 57)], 3.0)
    pieces.append(block(knot[0], out[0], (0, 0.5, 1), (22, 20, 5), "helmet_vent", 1.5))
    sides = kit.both(kit.join(pieces, "straps"))
    clip, out = resting([(12, 58, 1)], 4.0)
    return kit.join([sides, block(clip[0], out[0], (1, 0, 0), (34, 20, 8), "helmet_vent", 2.5)], "straps")


def torch(radius):
    """A head torch at the front, its elastic band round the shell, a clip at each side"""
    def height(turn):
        """The band sinks a little toward the back"""
        return 164.0 + 3.0 * math.cos(math.radians(turn))

    turns = [360.0 * k / 24 for k in range(24)]
    path = around(turns, [height(t) for t in turns], radius)
    pieces = [ribbon(on_shell(path, radius), shell_normal(path, radius), 17, 3.6, "helmet_strap", closed=True, under=False)]
    front = around([0], [166], radius)
    at, out = on_shell(front, radius)[0], shell_normal(front, radius)[0]
    up = np.array((0.0, -out[2], out[1]))

    def ring(wide, high, off, square=3.6):
        """A cross-section of the lamp, `off` millimetres off the shell"""
        return [at + out * off + up * p.y + (p.x, 0.0, 0.0)
                for p in kit.ring((0, 0, 0), wide * 0.5, high * 0.5, n=12, square=square)]

    lamp = [ring(62, 34, -4), ring(64, 36, 5), ring(60, 33, 17), ring(50, 25, 23)]
    pieces.append(bands(lamp, "helmet_vent", cap="helmet_vent"))
    pieces.append(bands([ring(25, 25, 20, 2.0), ring(24, 24, 25.5, 2.0), ring(18, 18, 24, 2.0)], "helmet_strap", cap="alloy"))
    for turn in (62, -62):
        spot = around([turn], [height(turn)], radius)
        place, normal = on_shell(spot, radius, 2.0)[0], shell_normal(spot, radius)[0]
        pieces.append(block(place, normal, np.cross((0, 0, 1.0), normal), (12, 22, 5), "helmet_vent", 1.2))
    return kit.join(pieces, "torch")


def _finish(pieces, name):
    """One object, moving with the head"""
    whole = kit.join(pieces, name)
    rig.bind_rigid(whole, "Head")
    return whole


RIM_TURNS = [360.0 * k / 36 for k in range(36)]


def rim_heights(table):
    """The rim's height at RIM_TURNS, from (angle from the front, height) on one side"""
    return [float(np.interp(min(t, 360 - t), *np.array(table, float).T)) for t in RIM_TURNS]


def light_radius(u, v):
    """Foam: a spine along the top, a slight peak over the forehead, a tail"""
    r = shell_radius(u, v)
    down, turn = np.hypot(u, v), np.degrees(np.arctan2(np.abs(u), v))
    r = r + 2.5 * np.exp(-(u / 7.0) ** 2) * (1 - np.clip((down - 60) / 25, 0, 1))
    r = r + 4.0 * np.clip((down - 82) / 14, 0, 1) ** 2 * np.clip(1 - turn / 55, 0, 1)
    return r + 3.0 * np.clip((down - 88) / 20, 0, 1) * np.clip((turn - 130) / 50, 0, 1)


@kit.part("helmet_light", budget=1700, shade=0.05, crease=38)
def helmet_light(body):
    """Vented foam helmet, with its straps and a head torch"""
    low = rim_heights([(0, 149), (30, 148), (60, 140), (85, 130), (110, 121), (145, 109), (180, 104)])
    rim = around(RIM_TURNS, low, light_radius)
    vents = [rounded(q, 0.2) for q in [
        # Beside the spine, over the temples, along the side, low at the back
        [(8, 31), (18, 28), (22, 56), (10, 61)], [(7, -9), (21, -9), (19, 19), (7, 22)],
        [(7, -51), (23, -47), (22, -18), (7, -18)], [(25, 27), (36, 20), (49, 40), (34, 54)],
        [(28, -11), (47, -15), (44, 9), (25, 17)], [(30, -51), (49, -42), (48, -24), (29, -20)],
        [(54, -23), (67, -27), (67, 3), (51, 7)], [(10, -78), (27, -72), (26, -56), (9, -61)]]]
    net = free_net([(16, 4, 45), (30, 6, 30), (46, 8, 0), (62, 12, 0), (74, 14, 0), (86, 16, 9)])
    outside = shell(light_radius, rim, vents, 9, net)
    return _finish([outside, chin_straps((141, 119)), torch(light_radius)], "helmet_light")


def hard_radius(u, v):
    """Moulded shell: rounder, a broad raised band along the top, a rim turned out"""
    r = shell_radius(u, v, wide=99.0, front=118.0, back=116.0, tall=107.0, square=2.1)
    down = np.hypot(u, v)
    r = r + 3.0 * np.clip((18.5 - np.abs(u)) / 4, 0, 1) * (1 - np.clip((down - 66) / 16, 0, 1))
    return r


@kit.part("helmet_hard", budget=1900, shade=0.05, crease=38)
def helmet_hard(body):
    """Round hard-shell helmet with a rim, its straps and a head torch"""
    low = rim_heights([(0, 149), (35, 147), (65, 140), (90, 131), (120, 121), (150, 114), (180, 111)])
    rim = around(RIM_TURNS, low, hard_radius)
    vents = [rounded(q) for q in [
        [(27, 8), (34, 4), (46, 26), (38, 32)], [(28, -16), (36, -12), (52, -32), (44, -40)],
        [(56, 0), (62, -4), (72, 12), (66, 16)]]]
    net = free_net([(14, 6, 0), (26, 10, 0), (40, 16, 0), (54, 18, 10), (68, 22, 0), (80, 26, 7), (92, 28, 0)])
    # The step at the sides of the raised band
    lines = [[(sign * u, v) for v in (-68, -45, -22, 0, 22, 45, 68)] for sign in (1, -1) for u in (14, 19)]
    outside = shell(hard_radius, rim, vents, 6, net, lines)
    # The rim: a rolled edge that stands out all the way round
    edge = on_shell(rim, hard_radius)
    n = shell_normal(rim, hard_radius)
    up = np.array((0, 0, 1.0))
    roll = bands([edge + n * out + up * rise for out, rise in ((0, 11), (3.4, 6.5), (5.2, 0.5), (2.0, -3.2), (-4, -2))],
                 "helmet_main")
    return _finish([outside, roll, chin_straps((141, 121)), torch(hard_radius)], "helmet_hard")


# ------------------------------------------------------------------ goggles

# The outline seen from the front, right half, from the top round to the nose
GOGGLES = [(0, 145), (22, 146), (46, 145), (64, 139), (75, 127), (77.5, 113), (72, 98), (59, 88), (42, 84), (27, 85),
           (17, 91), (9, 99.5), (0, 103)]
GOGGLES_MIDDLE = np.array((0.0, 117.0))


def _goggles_outline():
    """All the way round, clockwise from the top as seen from behind them"""
    right = [q[:2] for q in kit.resample([(x, z, 0) for x, z in GOGGLES], 20)]
    return np.array([*right, *[(-x, z) for x, z in reversed(right[1:-1])]], dtype=float)


def _bow(x, z, front=129.0):
    """The curve of the lens: how far forward it is"""
    return front - x * x / 160.0 - (z - 117.0) ** 2 / 420.0


def goggles(contact, move):
    """Frame, lens and foam. contact(points) -> where the foam ends;
    move(points): puts the whole thing where it is worn"""
    outline = _goggles_outline()

    def ring(scale, inset, back):
        q = outline - GOGGLES_MIDDLE
        far = np.linalg.norm(q, axis=1, keepdims=True)
        q = GOGGLES_MIDDLE + q * scale * (far - inset) / far
        return move(np.stack([q[:, 0], _bow(q[:, 0], q[:, 1]) - back, q[:, 1]], axis=1))

    shape = [ring(0.985, 0, 15), ring(1.0, 0, 3.0), ring(1.0, 3.0, 0.0), ring(1.0, 6.5, 0.2), ring(1.0, 8.0, 2.2)]
    frame = bands(shape, "goggles_frame")
    foam = bands([contact(ring(0.90, 0, 22)), ring(0.965, 0, 14.5)], "mesh_foam")

    def lens_ring(share, back):
        """Toward the middle the lens forgets the notch for the nose"""
        q = outline - GOGGLES_MIDDLE
        oval = q / np.linalg.norm(q / (72.0, 27.0), axis=1, keepdims=True)
        q = GOGGLES_MIDDLE + (q * 0.15 + oval * 0.85) * share
        return move(np.stack([q[:, 0], _bow(q[:, 0], q[:, 1]) - back, q[:, 1]], axis=1))

    lens = kit.weld(bands([ring(1.0, 7.6, 2.0), lens_ring(0.6, -0.6), lens_ring(0.0, -1.4)], "goggles_lens"), 2e-5)
    ends = [move(np.array([[sign * 77.0, _bow(77, 114) - 9.0, 114.0]]))[0] for sign in (1, -1)]
    return [frame, foam, lens], ends


def _both_shells(u, v):
    """The larger of the two helmets, with the rolled rim of the hard one"""
    return np.maximum(light_radius(u, v), hard_radius(u, v))


def goggles_strap(ends, turns, heights, lift, width=30.0):
    """From one end of the goggles round the back of the helmet to the other"""
    path = around(turns, heights, _both_shells)
    n = shell_normal(path, _both_shells)
    p = on_shell(path, _both_shells) + n * np.reshape(np.broadcast_to(lift, len(n)), (-1, 1))
    start = (n[0] + (0.5, 0.0, 0.0)) / np.linalg.norm(n[0] + (0.5, 0.0, 0.0))
    p, n = np.array([ends[0], *p]), np.array([start, *n])
    other = np.array((-1.0, 1.0, 1.0))
    p, n = np.concatenate([p, (p * other)[-2::-1]]), np.concatenate([n, (n * other)[-2::-1]])
    wide = np.full(len(p), width)
    wide[[0, -1]] = width * 0.8
    pieces = [ribbon(p, n, wide, 2.6, "goggles_strap"),
              ribbon(p[1:-1] + n[1:-1] * 0.8, n[1:-1], width * 0.28, 1.8, "goggles_lens", under=False)]
    # What joins the strap to the frame
    for i, k in ((0, 1), (-1, -2)):
        ahead = p[k] - p[i]
        pieces.append(block(p[i] + ahead * 0.04, n[i], ahead, (15, width * 0.92, 6.5), "goggles_frame", 1.8))
    return kit.join(pieces, "strap")


@kit.part("goggles_on", budget=900, shade=0.05)
def goggles_on(body):
    """Goggles over the eyes, the strap round a helmet (or, with a little air, a hat)"""
    pieces, ends = goggles(_on_face, lambda p: p)
    turns = [56, 68, 80, 94, 110, 128, 146, 164, 180]
    strap = goggles_strap(ends, turns, [142, 146, 148, 148, 146, 144, 142, 141, 141], [7.5, 7, 6, 5, 4, 3.4, 3.2, 3.2, 3.2])
    return _finish([*pieces, strap], "goggles_on")


def _on_face(ring):
    """Where the goggles' foam meets the face: straight back from the frame, no
    wider than the temples"""
    q = ring.copy()
    q[:, 0] = np.clip(q[:, 0], -61, 61)
    q[:, 1] = 0.0
    found = cast(q, np.tile((0.0, 1.0, 0.0), (len(q), 1)), start=160.0)
    return found - slope(found) * 1.0


@kit.part("goggles_up", budget=900, shade=0.05)
def goggles_up(body):
    """The same goggles pushed up on the front of a helmet, above the head torch"""
    seat = np.array([[0.0, 47.0]])
    at, out = on_shell(seat, _both_shells)[0], shell_normal(seat, _both_shells)[0]
    up = np.array((0.0, -out[2], out[1]))

    def move(p):
        q = p - (0.0, 111.0, 117.0)
        return at + q[:, :1] * (1.0, 0, 0) + q[:, 1:2] * out + q[:, 2:3] * up

    def contact(ring):
        ray = ring - MIDDLE
        ray /= np.linalg.norm(ray, axis=1, keepdims=True)
        down, turn = np.degrees(np.arccos(ray[:, 2])), np.arctan2(ray[:, 0], ray[:, 1])
        return on_shell(np.stack([down * np.sin(turn), down * np.cos(turn)], axis=1), _both_shells, -1.0)

    pieces, ends = goggles(contact, move)
    turns = [58, 72, 86, 100, 116, 132, 148, 164, 180]
    strap = goggles_strap(ends, turns, [200, 191, 181, 170, 158, 148, 142, 139, 138], 4.2, 28)
    return _finish([*pieces, strap], "goggles_up")


# ------------------------------------------------------------------ glasses

@kit.part("glasses", budget=500, shade=0.04)
def glasses(body):
    """Glacier glasses: round dark lenses, leather at the sides, a cord behind the neck"""
    n = 12
    pieces = []
    centre = np.array((32.5, 107.0, 113.0))
    out = np.array((math.sin(math.radians(9)), math.cos(math.radians(9)), -0.05))
    out /= np.linalg.norm(out)
    across = np.cross(out, (0, 0, 1.0))
    across /= np.linalg.norm(across)
    up = np.cross(across, out)

    def ring(wide, high, off):
        return [centre + across * p.x * wide + up * p.y * high + out * off for p in kit.ring((0, 0, 0), 1, 1, n=n, square=2.4)]

    pieces.append(bands([ring(22, 19, -2.5), ring(24.5, 21.5, -2), ring(24.5, 21.5, 1.4), ring(21, 18, 0.6)], "goggles_frame"))
    pieces.append(bands([ring(21, 18, 0.6), ring(11, 9.5, 2.4)], "glasses_lens", cap="glasses_lens"))
    # The leather between the lens and the temple
    edge = [ring(24, 21, -1.5)[k] for k in (1, 2, 3, 4, 5)]
    back, normal = resting([(62, 68, 128), (65, 62, 121), (66, 60, 113), (65, 61, 105), (61, 67, 97)], 0.5)
    shield = kit.thicken(bands([edge, back], "glasses_shield", closed=False), 0.0018, 1.0)
    pieces.append(shield)
    # The arm over the ear, and the cord from its end
    arm, normal = resting([(59, 88, 121), (70, 58, 122), (74, 25, 126), (76, -4, 130), (71, -24, 116)], 2.0)
    pieces.append(ribbon(arm, normal, 5.5, 2.6, "goggles_frame"))
    cord, _ = resting([(71, -24, 116), (68, -36, 86), (54, -56, 58), (28, -74, 48), (0, -78, 46)], 3.0)
    pieces.append(_cord_of(cord, 1.7, "helmet_strap", 4))
    whole = kit.both(kit.join(pieces, "glasses"))
    bridge = _cord_of(np.array([(-13, 107, 119), (-6, 111, 122), (6, 111, 122), (13, 107, 119)]), 2.0, "goggles_frame")
    return _finish([whole, bridge], "glasses")


def _cord_of(path, radius, colour, sides=5):
    """A round cord or wire"""
    return kit.paint(kit.tube([world(q) for q in path], radius * 0.001, sides), colour)


# ---------------------------------------------------------------------- hat

@kit.part("hat", budget=700, shade=0.04, crease=32)
def hat(body):
    """Ribbed knitted hat with its band turned up, over the tops of the ears"""
    columns = 52
    turns = np.radians([360.0 * k / columns for k in range(columns)])
    side = np.degrees(np.minimum(turns, math.tau - turns))
    level = np.stack([np.sin(turns), np.cos(turns), np.zeros(columns)], axis=1)
    edge = np.interp(side, [0, 35, 70, 95, 130, 180], [151, 148, 132, 120, 109, 105])
    rib = np.array([(-1.0) ** k for k in range(columns)])
    # Loose at the back, which also brings it out to where the goggles' strap goes
    slack = np.interp(side, [60, 90, 125, 180], [0, 2.5, 6, 6])

    def row(z, off, deep=2.0, loose=1.0):
        """On the hair at a height, `off` millimetres out; further over the ears"""
        q = cast(np.stack([np.zeros(columns), np.full(columns, 4.0), z], axis=1), level)
        ear = 8.0 * np.exp(-((side - 97) / 17) ** 2) * np.clip((152 - z) / 24, 0, 1)
        return q + level * (off + ear + slack * loose + rib * deep)[:, None]

    band = [row(edge + 3, -1.0, 0.5, 0.0), row(edge + 7, 11.0, 2.2), row(edge + 40, 11.0, 2.2)]
    # The crown, from under the band to the top, where the ribs run together
    foot = row(edge + 44, 5.5, 1.6)
    ray = foot - MIDDLE
    down, turn = np.arccos(ray[:, 2] / np.linalg.norm(ray, axis=1)), np.arctan2(ray[:, 0], ray[:, 1])
    crown = [foot]
    for share, off, deep in ((0.74, 9.0, 2.0), (0.45, 10.5, 1.9), (0.18, 10.5, 1.0)):
        d = np.stack([np.sin(turn) * np.sin(down * share), np.cos(turn) * np.sin(down * share), np.cos(down * share)], axis=1)
        q = cast(np.tile(MIDDLE, (columns, 1)), d)
        crown.append(q + d * (off + slack * share + rib * deep)[:, None])
    peak = MIDDLE + (0.0, 0.0, 92.0)
    lid = build([*crown[-1], peak], [(k, (k + 1) % columns, columns) for k in range(columns)], "hat_main")
    whole = kit.join([bands([*band, crown[0]], "hat_band"), bands(crown, "hat_main"), kit.outward(lid)], "hat")
    kit.weld(whole, 2e-5)
    kit.outward(whole)
    rig.bind_rigid(whole, "Head")
    return whole


# --------------------------------------------------------------------- buff

@kit.part("buff", budget=700, shade=0.04, crease=70)
def buff(body):
    """Tube scarf, bunched between the collar and the chin"""
    columns, rows = 28, 11
    # From the foot in the collar (0) to the edge tucked in under the jaw (1)
    share = [0, 0.4, 0.75, 0.93, 1]
    rings = []
    for j in range(rows):
        t = j / (rows - 1)
        wide, front, back = (np.interp(t, share, r) for r in ((68, 73, 73, 69, 60), (70, 77, 82, 80, 70), (78, 80, 80, 76, 66)))
        ring = []
        for k in range(columns):
            turn = math.tau * k / columns
            s, c = math.sin(turn), math.cos(turn)
            top = float(np.interp(abs(math.degrees(math.atan2(s, c))), [0, 35, 65, 90, 125, 180], [4, 7, 26, 36, 44, 46]))
            # The folds run round it, a little askew
            wave = t * 3.1 + 0.16 * math.sin(2 * turn + 0.8) + 0.10 * math.sin(3 * turn)
            fold = 3.2 * math.sin(math.tau * wave) * math.sin(math.pi * t) ** 0.5
            ring.append(((wide + fold) * s, -2 + ((front if c > 0 else back) + fold) * c,
                         -66 + (top + 66) * t + 2.0 * math.sin(3 * turn + 1)))
        rings.append(ring)
    whole = bands(rings, ["buff_print" if j in (3, 7) else "buff_main" for j in range(rows - 1)])
    rig.bind_by(whole, binding)
    return whole
