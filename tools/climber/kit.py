"""The workbench: making, shaping, painting and finishing the parts.

A part is a function registered with @part. It returns one mesh object in
the climber's rest pose (see rig.py for the axes), with every face painted
in a palette name and bound to the skeleton:

    @part("helmet", budget=1800)
    def helmet(body):
        shell = kit.loft([...])
        kit.paint(shell, "helmet_main")
        ...
        whole = kit.join([shell, strap], "helmet")
        rig.bind_rigid(whole, "Head")
        return whole

`body` is the mannequin under the clothes: something to measure, and what
clothes take their movement from.

What is worn over the clothes (a harness, pack straps, a watch) has to fit
each of the three sets of them, so it is made three times:

    @part("harness", budget=1500, over=True)
    def harness(body, worn, layer):

`worn` is the jacket and trousers of that layer as one object, to wrap things
round; in the .glb the results are harness_light, harness_shell, harness_down.

Props that leave the body (an axe, a map) are modelled at the origin and bound
to nothing: @part("axe", budget=600, prop=True).
"""

import math
from dataclasses import dataclass

import bpy
import addon_utils  # noqa: I001  (these two come with bpy, so after it)
import bmesh
from mathutils import Matrix, Vector, noise
from mathutils.bvhtree import BVHTree

import palette


@dataclass
class Part:
    name: str
    build: object
    budget: int        # triangles it may have
    prop: bool         # modelled at the origin, carried by a hand or a strap
    over: bool         # made once for each layer of clothes, to fit over them
    shade: float       # how far shading reaches (metres)
    crease: float      # edges sharper than this stay sharp (degrees)
    doc: str


PARTS = {}

# The three sets of clothes: jacket_<layer> and trousers_<layer>
LAYERS = ("light", "shell", "down")


def part(name, budget, prop=False, over=False, shade=0.12, crease=40.0):
    def register(function):
        if name in PARTS:
            raise ValueError(f"two parts are called {name}")
        PARTS[name] = Part(name, function, budget, prop, over, shade, crease, (function.__doc__ or "").strip())
        return function
    return register


# ------------------------------------------------------------------ making

def new(name, points, faces):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([tuple(p) for p in points], [], [tuple(f) for f in faces])
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def frame(direction, up=None):
    """(across, up) at right angles to a direction. Along the spine, across is
    the climber's right and up is their front."""
    d = Vector(direction).normalized()
    if up is None:
        up = Vector((0.0, 1.0, 0.0)) if abs(d.y) < 0.9 else Vector((0.0, 0.0, 1.0))
    u = Vector(up) - d * d.dot(Vector(up))
    u.normalize()
    return u.cross(d).normalized() * (1.0 if d.z >= -1e-6 else -1.0), u


def ring(centre, right, front, back=None, n=24, direction=(0, 0, 1), up=None, square=2.0, bulge=None, twist=0.0):
    """A cross-section: n points round a centre, starting at the front and
    going round by the climber's right.

    right, front, back: half-widths. square: 2 is an ellipse, 3 and more
    a rounded box. bulge(angle in degrees) -> factor, to push out a side
    (0 front, 90 right, 180 back, 270 left)."""
    back = front if back is None else back
    across, ahead = frame(direction, up)
    points = []
    for i in range(n):
        a = math.tau * i / n + math.radians(twist)
        s, c = math.sin(a), math.cos(a)
        r = (abs(s) ** square + abs(c) ** square) ** (-1.0 / square)
        if bulge:
            r *= bulge(math.degrees(a) % 360.0)
        points.append(Vector(centre) + across * (right * s * r) + ahead * ((front if c >= 0 else back) * c * r))
    return points


def loft(rings, name="loft", start=True, end=True):
    """A skin over cross-sections of equal count. start, end: close them."""
    n = len(rings[0])
    points = [p for r in rings for p in r]
    faces = []
    for j in range(len(rings) - 1):
        for i in range(n):
            k = (i + 1) % n
            faces.append((j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i))
    if start:
        faces.append(tuple(range(n)))
    if end:
        faces.append(tuple(reversed([(len(rings) - 1) * n + i for i in range(n)])))
    obj = new(name, points, faces)
    outward(obj)
    return obj


def limb(stations, n=16, name="limb", start=True, end=True, up=None):
    """A loft along a path. stations: (centre, right, front[, back]) in order"""
    centres = [Vector(s[0]) for s in stations]
    rings = []
    for i, s in enumerate(stations):
        ahead = centres[min(i + 1, len(centres) - 1)] - centres[max(i - 1, 0)]
        rings.append(ring(centres[i], s[1], s[2], s[3] if len(s) > 3 else None, n=n, direction=ahead, up=up))
    return loft(rings, name, start, end)


def tube(path, radius, sides=8, closed=False, name="tube", flat=1.0, up=None, caps=True):
    """A rope, a cord, a wire along points. radius: a number, or one per point.
    flat < 1 squashes it into a strap (thin along `up`)."""
    path = [Vector(p) for p in path]
    count = len(path)
    radii = radius if isinstance(radius, (list, tuple)) else [radius] * count
    rings = []
    ahead = None
    for i in range(count):
        before = path[(i - 1) % count] if closed or i > 0 else path[i]
        after = path[(i + 1) % count] if closed or i < count - 1 else path[i]
        d = (after - before).normalized()
        # Carry the frame along, so that the tube does not twist
        if ahead is None and up is None:
            _, ahead = frame(d)
        if up is not None:
            _, ahead = frame(d, up(path[i]) if callable(up) else up)
        else:
            ahead = (ahead - d * d.dot(ahead)).normalized()
        across = ahead.cross(d).normalized()
        rings.append([path[i] + (across * math.sin(math.tau * k / sides)
                                 + ahead * math.cos(math.tau * k / sides) * flat) * radii[i] for k in range(sides)])
    if closed:
        rings.append([p.copy() for p in rings[0]])
        obj = loft(rings, name, False, False)
        weld(obj, 1e-5)
        return obj
    return loft(rings, name, caps, caps)


def strap(path, width, thick=0.003, on=None, lift=0.002, up=None, closed=False, name="strap", steps=None):
    """Webbing along points. on: an object it lies on (each point is moved to
    its surface and the strap turned to lie flat there). steps: resample."""
    path = [Vector(p) for p in path]
    if steps:
        path = resample(path, steps, closed)
    ups = []
    if on is not None:
        tree = surface(on)
        for i, p in enumerate(path):
            at, normal, _, _ = tree.find_nearest(p)
            path[i] = at + normal * (lift + thick * 0.5)
            ups.append(normal)
    count = len(path)
    rings = []
    for i in range(count):
        before = path[(i - 1) % count] if closed or i > 0 else path[i]
        after = path[(i + 1) % count] if closed or i < count - 1 else path[i]
        d = (after - before).normalized()
        _, u = frame(d, ups[i] if ups else up)
        side = u.cross(d).normalized()
        w, t = width * 0.5, thick * 0.5
        rings.append([path[i] + side * w + u * t, path[i] - side * w + u * t,
                      path[i] - side * w - u * t, path[i] + side * w - u * t])
    if closed:
        rings.append([p.copy() for p in rings[0]])
        obj = loft(rings, name, False, False)
        weld(obj, 1e-5)
        return obj
    return loft(rings, name)


def resample(path, steps, closed=False):
    """The same path in even steps, rounded where it bends (Catmull-Rom)"""
    pts = [Vector(p) for p in path]
    count = len(pts)
    fine = []
    spans = count if closed else count - 1
    for i in range(spans):
        p1, p2 = pts[i], pts[(i + 1) % count]
        p0 = pts[(i - 1) % count] if closed or i > 0 else p1 * 2 - p2
        p3 = pts[(i + 2) % count] if closed or i + 2 < count else p2 * 2 - p1
        for k in range(16):
            t = k / 16
            fine.append(0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                               + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
    fine.append(pts[0].copy() if closed else pts[-1].copy())
    lengths = [0.0]
    for a, b in zip(fine, fine[1:]):
        lengths.append(lengths[-1] + (b - a).length)
    result, j = [], 0
    for i in range(steps):
        want = lengths[-1] * i / (steps if closed else steps - 1)
        while j < len(lengths) - 2 and lengths[j + 1] < want:
            j += 1
        span = max(lengths[j + 1] - lengths[j], 1e-9)
        result.append(fine[j].lerp(fine[j + 1], min(1.0, (want - lengths[j]) / span)))
    return result


def box(size, at=(0, 0, 0), bevel=0.0, segments=2, turn=(0, 0, 0), name="box"):
    """turn: degrees about x, y, z"""
    x, y, z = (s * 0.5 for s in size)
    obj = new(name, [(a * x, b * y, c * z) for a in (-1, 1) for b in (-1, 1) for c in (-1, 1)],
              [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)])
    if bevel > 0.0:
        round_edges(obj, min(bevel, min(size) * 0.49), segments)
    return place(obj, at, turn)


def cylinder(a, b, radius, end_radius=None, sides=12, name="cylinder"):
    a, b = Vector(a), Vector(b)
    end_radius = radius if end_radius is None else end_radius
    return loft([ring(a, radius, radius, n=sides, direction=b - a),
                 ring(b, end_radius, end_radius, n=sides, direction=b - a)], name)


def ball(at, radius, n=16, name="ball"):
    """radius: a number or (x, y, z)"""
    bpy.ops.mesh.primitive_uv_sphere_add(segments=n, ring_count=max(4, n // 2), radius=1.0)
    obj = bpy.context.object
    obj.name = name
    obj.scale = radius if isinstance(radius, (list, tuple, Vector)) else (radius,) * 3
    obj.location = at
    return settle(obj)


def outline(points, thick, name="plate", bevel=0.0, up=(0, 0, 1)):
    """A flat plate cut to a closed outline of (x, y), centred on its plane,
    facing z: a pick, an adze, a carabiner's blank, a crampon's frame"""
    mesh = bmesh.new()
    ring_ = [mesh.verts.new((p[0], p[1], -thick * 0.5)) for p in points]
    face = mesh.faces.new(ring_)
    out = bmesh.ops.extrude_face_region(mesh, geom=[face])
    for v in out["geom"]:
        if isinstance(v, bmesh.types.BMVert):
            v.co.z += thick
    data = bpy.data.meshes.new(name)
    mesh.to_mesh(data)
    mesh.free()
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    outward(obj)
    if bevel > 0.0:
        round_edges(obj, bevel, 1)
    return obj


# ----------------------------------------------------------------- shaping

def settle(obj):
    """Bake the object's own transform into its mesh"""
    obj.data.transform(obj.matrix_basis)
    if obj.matrix_basis.determinant() < 0:
        obj.data.flip_normals()
    obj.matrix_basis = Matrix.Identity(4)
    obj.data.update()
    return obj


def place(obj, at=(0, 0, 0), turn=(0, 0, 0), size=1.0):
    """Turn (degrees about x, y, z), scale, then move"""
    r = (Matrix.Rotation(math.radians(turn[2]), 4, "Z") @ Matrix.Rotation(math.radians(turn[1]), 4, "Y")
         @ Matrix.Rotation(math.radians(turn[0]), 4, "X"))
    scale = Matrix.Diagonal((*((size,) * 3 if isinstance(size, (int, float)) else size), 1.0))
    obj.matrix_basis = Matrix.Translation(Vector(at)) @ r @ scale
    return settle(obj)


def aim(obj, at, direction, up=None):
    """Put a thing modelled along +z at a place, pointing along a direction"""
    d = Vector(direction).normalized()
    across, ahead = frame(d, up)
    if across.cross(ahead).dot(d) < 0:
        across = -across
    m = Matrix((across, ahead, d)).transposed().to_4x4()
    obj.matrix_basis = Matrix.Translation(Vector(at)) @ m
    return settle(obj)


def copy(obj, name=None):
    other = obj.copy()
    other.data = obj.data.copy()
    other.name = name or obj.name
    bpy.context.scene.collection.objects.link(other)
    return other


def mirror(obj):
    """The same thing for the other side of the body (a new object)"""
    other = copy(obj, obj.name + "_left")
    other.matrix_basis = Matrix.Scale(-1.0, 4, (1, 0, 0))
    return settle(other)


def both(obj):
    """Right and left as one object"""
    return join([obj, mirror(obj)], obj.name)


def join(objects, name):
    """One object of several (the first keeps its place; the rest are gone)"""
    objects = [o for o in objects if o is not None]
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    if len(objects) > 1:
        bpy.ops.object.join()
    objects[0].name = name
    objects[0].data.name = name
    return objects[0]


def remove(*objects):
    for o in objects:
        bpy.data.objects.remove(o, do_unlink=True)


def modify(obj, kind, **settings):
    """Apply any of Blender's modifiers at once"""
    modifier = obj.modifiers.new("m", kind)
    for key, value in settings.items():
        setattr(modifier, key, value)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=modifier.name)
    return obj


def smooth(obj, levels=1):
    """Subdivide into a rounder surface (Catmull-Clark)"""
    return modify(obj, "SUBSURF", levels=levels)


def round_edges(obj, width, segments=2, angle=30.0):
    return modify(obj, "BEVEL", width=width, segments=segments, limit_method="ANGLE", angle_limit=math.radians(angle))


def relax(obj, factor=0.5, rounds=4):
    return modify(obj, "SMOOTH", factor=factor, iterations=rounds)


def thicken(obj, thickness, offset=-1.0):
    """Give a sheet a thickness. offset -1 grows inward, 1 outward"""
    return modify(obj, "SOLIDIFY", thickness=thickness, offset=offset, use_even_offset=True)


def fuse(objects, name, voxel=0.012, rounds=3):
    """Melt closed shapes that overlap into one even skin (paint afterwards)"""
    whole = join(objects, name)
    modify(whole, "REMESH", mode="VOXEL", voxel_size=voxel, use_smooth_shade=True)
    if rounds:
        relax(whole, 0.5, rounds)
    return whole


def cut_away(obj, cutter, keep_cutter=False):
    """Boolean difference with a closed shape"""
    modify(obj, "BOOLEAN", operation="DIFFERENCE", object=cutter, solver="EXACT")
    if not keep_cutter:
        remove(cutter)
    return obj


def reduce(obj, triangles, keep_look=True):
    """Fewer triangles where they are missed least. keep_look: go on shading
    like the fine shape did (paint and slice_open afterwards, not before)"""
    now = count(obj)
    if now <= triangles:
        return obj
    fine = copy(obj, obj.name + "_fine") if keep_look else None
    modify(obj, "DECIMATE", ratio=triangles / now, use_collapse_triangulate=False)
    if fine:
        look_like(obj, fine)
        remove(fine)
    return obj


def look_like(obj, fine):
    """Shade an object with the normals of a finer version of itself"""
    for o in (obj, fine):
        for face in o.data.polygons:
            face.use_smooth = True
    modify(obj, "DATA_TRANSFER", object=fine, use_loop_data=True, data_types_loops={"CUSTOM_NORMAL"},
           loop_mapping="POLYINTERP_NEAREST")
    obj["own_normals"] = True
    return obj


def slice_open(obj, at, normal, drop=None):
    """Cut along a plane, so that paint (or an opening) can follow the line.
    drop "above" or "below" takes that side of the plane away."""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    bmesh.ops.bisect_plane(mesh, geom=mesh.verts[:] + mesh.edges[:] + mesh.faces[:], dist=1e-5,
                           plane_co=Vector(at), plane_no=Vector(normal).normalized(),
                           clear_outer=drop == "above", clear_inner=drop == "below")
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return obj


def push(obj, by):
    """Move every point: by(position, normal) -> a distance along the normal,
    or a vector"""
    normals = [v.normal.copy() for v in obj.data.vertices]
    for v, normal in zip(obj.data.vertices, normals):
        move = by(v.co.copy(), normal)
        v.co += normal * move if isinstance(move, (int, float)) else Vector(move)
    obj.data.update()
    return obj


def crumple(at, size, seed=0.0):
    """Soft noise in -1..1 for creases and dents. size: metres per crease"""
    return noise.noise(Vector(at) / size + Vector((seed, seed * 1.7, -seed)))


def ease(a, b, x):
    """0 at a, 1 at b, smoothly"""
    t = max(0.0, min(1.0, (x - a) / (b - a)))
    return t * t * (3.0 - 2.0 * t)


def weld(obj, distance=1e-4):
    return modify(obj, "WELD", merge_threshold=distance)


def outward(obj):
    """Make every face look out of the shape"""
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    bmesh.ops.recalc_face_normals(mesh, faces=mesh.faces)
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()
    return obj


def surface(obj):
    """For finding the nearest place on an object: .find_nearest(p) and
    .ray_cast(from, direction) give (place, normal, face, distance)"""
    return BVHTree.FromPolygons([v.co.copy() for v in obj.data.vertices], [tuple(p.vertices) for p in obj.data.polygons])


def grow(obj, clearance, of=None):
    """Push whatever lies closer than `clearance` to another object out of it
    (a jacket off the body, a strap off a jacket)"""
    tree = surface(of)
    for v in obj.data.vertices:
        at, normal, _, _ = tree.find_nearest(v.co)
        gap = (v.co - at).dot(normal)
        if gap < clearance:
            v.co += normal * (clearance - gap)
    obj.data.update()
    return obj


# ---------------------------------------------------------------- painting

def paint(obj, colour, where=None):
    """Give faces a palette name. where(centre, normal) -> bool; all if None"""
    slot = palette.INDEX[colour]
    layer = obj.data.attributes.get("slot") or obj.data.attributes.new("slot", "INT", "FACE")
    for face in obj.data.polygons:
        if where is None or where(face.center, face.normal):
            layer.data[face.index].value = slot + 1
    return obj


def count(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


# --------------------------------------------------------------- finishing

def material():
    """The one material of the whole climber"""
    found = bpy.data.materials.get("climber")
    if found:
        return found
    size = len(palette.SLOTS)
    strips = {}
    for name, values in {
        "palette": [(*palette.srgb(s), 1.0) for s in palette.SLOTS],
        "surface": [(1.0, palette.PALETTE[s][1], palette.PALETTE[s][2], 1.0) for s in palette.SLOTS],
    }.items():
        image = bpy.data.images.new(name, size, 1, alpha=False)
        if name == "surface":
            image.colorspace_settings.name = "Non-Color"
        image.pixels = [c for v in values for c in v]
        image.pack()
        strips[name] = image
    m = bpy.data.materials.new("climber")
    m.use_nodes = True
    nodes, links = m.node_tree.nodes, m.node_tree.links
    shader = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    colour = nodes.new("ShaderNodeTexImage")
    colour.image, colour.interpolation = strips["palette"], "Closest"
    shade = nodes.new("ShaderNodeVertexColor")
    shade.layer_name = "shade"
    mix = nodes.new("ShaderNodeMix")
    mix.data_type, mix.blend_type = "RGBA", "MULTIPLY"
    mix.inputs[0].default_value = 1.0
    links.new(colour.outputs["Color"], mix.inputs[6])
    links.new(shade.outputs["Color"], mix.inputs[7])
    links.new(mix.outputs[2], shader.inputs["Base Color"])
    finish_ = nodes.new("ShaderNodeTexImage")
    finish_.image, finish_.interpolation = strips["surface"], "Closest"
    split = nodes.new("ShaderNodeSeparateColor")
    links.new(finish_.outputs["Color"], split.inputs["Color"])
    links.new(split.outputs["Green"], shader.inputs["Roughness"])
    links.new(split.outputs["Blue"], shader.inputs["Metallic"])
    return m


def finish(obj, spec):
    """Smooth shading, palette, baked shade; and the checks every part gets"""
    settle(obj)
    mesh = obj.data
    problems = []
    loose = bmesh.new()
    loose.from_mesh(mesh)
    bmesh.ops.delete(loose, geom=[v for v in loose.verts if not v.link_faces], context="VERTS")
    bmesh.ops.dissolve_degenerate(loose, dist=1e-6, edges=loose.edges)
    loose.to_mesh(mesh)
    loose.free()

    slots = mesh.attributes.get("slot")
    if slots is None or any(d.value == 0 for d in slots.data):
        bare = len(mesh.polygons) if slots is None else sum(d.value == 0 for d in slots.data)
        problems.append(f"{bare} faces are not painted")
    if not spec.prop and not obj.get("bound"):
        problems.append("it is not bound to the skeleton")
    triangles = count(obj)
    if triangles > spec.budget:
        problems.append(f"{triangles} triangles, over its {spec.budget}")

    while mesh.uv_layers:
        mesh.uv_layers.remove(mesh.uv_layers[0])
    uv = mesh.uv_layers.new(name="palette")
    for face in mesh.polygons:
        at = palette.texel(palette.SLOTS[max(slots.data[face.index].value - 1, 0)]) if slots else (0, 0)
        for loop in face.loop_indices:
            uv.data[loop].uv = at
    mesh.materials.clear()
    mesh.materials.append(material())
    for face in mesh.polygons:
        face.material_index = 0
        face.use_smooth = True
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    if not mesh.has_custom_normals:
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(spec.crease))
    _bake_shade(obj, spec.shade)
    print(f"[climber] {obj.name}: {triangles} triangles" + "".join(f"\n[climber]   PROBLEM {p}" for p in problems))
    return problems


def _bake_shade(obj, reach):
    """Where light does not get to: under a collar, between two baffles.
    Kept per vertex and multiplied over the colour."""
    scene = bpy.context.scene
    addon_utils.enable("cycles")
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 48
    if scene.world is None:
        scene.world = bpy.data.worlds.new("World")
    scene.world.light_settings.distance = reach
    mesh = obj.data
    for old in list(mesh.color_attributes):
        mesh.color_attributes.remove(old)
    shade = mesh.color_attributes.new("shade", "FLOAT_COLOR", "POINT")
    mesh.color_attributes.active_color = shade
    hidden = [o for o in scene.objects if o is not obj and not o.hide_render]
    for o in hidden:
        o.hide_render = True
    obj.hide_render = False
    scene.render.bake.target = "VERTEX_COLORS"
    bpy.ops.object.bake(type="AO")
    for o in hidden:
        o.hide_render = False
    values = [c.color[0] for c in shade.data]
    # One round of evening out: the bake is grainy
    near = [[v] for v in values]
    for e in mesh.edges:
        a, b = e.vertices
        near[a].append(values[b])
        near[b].append(values[a])
    for c, n in zip(shade.data, near):
        v = 0.30 + 0.70 * (sum(n) / len(n)) ** 0.9
        # Kept as the game reads it (vertex_color_is_srgb): a factor on the
        # colour as it is shown, not on the light
        v = v ** (1.0 / 2.2)
        c.color = (v, v, v, 1.0)
