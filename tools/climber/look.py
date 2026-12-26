"""Pictures of the parts while they are being made.

A small ray caster, not a renderer: a sun with hard shadows, a sky, snow
underfoot, and the shade that was baked into the parts. It takes a second or
two a picture on one core and shows what the game will show, near enough to
judge shape and colour by."""

import math

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

import palette

# name: degrees round the climber, from the front by their right (0 = seen from the front)
VIEWS = {"front": 0, "three": 35, "right": 90, "behind": 145, "back": 180, "backleft": 215, "left": 270, "threeleft": 325,
         "top": None, "under": None}

# name: (what is looked at, metres from top to bottom of the picture, width / height)
ZOOMS = {
    "all": ((0, 0, 0.93), 2.05, 0.62), "torso": ((0, 0, 1.25), 1.05, 0.9), "head": ((0, 0.01, 1.66), 0.44, 1.0),
    "chest": ((0, 0, 1.25), 0.65, 1.0), "hips": ((0, 0, 0.95), 0.60, 1.0), "legs": ((0, 0, 0.50), 1.10, 0.62),
    "feet": ((0, 0.04, 0.12), 0.50, 1.0), "hand": ((0.60, 0.02, 0.98), 0.34, 1.0), "pack": ((0, -0.25, 1.25), 1.0, 0.8),
    # Things modelled at the origin
    "prop": ((0, 0, 0), 0.9, 1.0), "small": ((0, 0, 0), 0.25, 1.0), "long": ((0, 0, 0), 2.0, 1.0),
}

GROUND = np.array([0.80, 0.84, 0.90])
SKY = np.array([0.42, 0.56, 0.78])
SUN = 1.05
AMBIENT = np.array([0.34, 0.39, 0.48])
BOUNCE = np.array([0.24, 0.25, 0.27])


def _gather():
    """All that is to be drawn, posed: triangles with their normals and colours"""
    depsgraph = bpy.context.evaluated_depsgraph_get()
    colours = np.array([[pow(c, 2.2) for c in palette.srgb(s)] for s in palette.SLOTS] + [[0.5, 0.35, 0.3]])
    gloss = np.array([[palette.PALETTE[s][1], palette.PALETTE[s][2]] for s in palette.SLOTS] + [[0.9, 0.0]])
    points, normals, colour, shine = [], [], [], []
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or obj.hide_render:
            continue
        shown = obj.evaluated_get(depsgraph)
        mesh = shown.to_mesh()
        mesh.calc_loop_triangles()
        n = len(mesh.loop_triangles)
        corners = np.empty(n * 3, dtype=np.int32)
        mesh.loop_triangles.foreach_get("loops", corners)
        verts = np.empty(n * 3, dtype=np.int32)
        mesh.loop_triangles.foreach_get("vertices", verts)
        co = np.empty(len(mesh.vertices) * 3, dtype=np.float32)
        mesh.vertices.foreach_get("co", co)
        no = np.empty(len(mesh.loops) * 3, dtype=np.float32)
        mesh.corner_normals.foreach_get("vector", no)
        matrix = np.array(shown.matrix_world)
        co = co.reshape(-1, 3) @ matrix[:3, :3].T + matrix[:3, 3]
        no = no.reshape(-1, 3) @ matrix[:3, :3].T
        points.append(co[verts].reshape(-1, 3, 3))
        normals.append(no[corners].reshape(-1, 3, 3))
        if mesh.uv_layers:
            uv = np.empty(len(mesh.loops) * 2, dtype=np.float32)
            mesh.uv_layers[0].uv.foreach_get("vector", uv)
            slot = (uv.reshape(-1, 2)[corners[::3], 0] * len(palette.SLOTS)).astype(int)
            shade = np.empty(len(mesh.vertices) * 4, dtype=np.float32)
            mesh.color_attributes["shade"].data.foreach_get("color", shade)
            shade = shade.reshape(-1, 4)[verts, 0].reshape(-1, 3) ** 2.2
        else:
            slot = np.full(n, len(palette.SLOTS))
            shade = np.ones((n, 3))
        colour.append(colours[slot][:, None, :] * shade[:, :, None])
        shine.append(gloss[slot])
        shown.to_mesh_clear()
    return np.concatenate(points), np.concatenate(normals), np.concatenate(colour), np.concatenate(shine)


def _picture(tree, scene, eye, target, tall, aspect, width, grounded, fine):
    points, normals, colour, shine = scene
    w = width * fine
    h = int(width / aspect) * fine
    ahead = (target - eye).normalized()
    side = ahead.cross(Vector((0, 0, 1)) if abs(ahead.z) < 0.99 else Vector((0, 1, 0))).normalized()
    up = side.cross(ahead)
    far = (target - eye).length
    half = tall * 0.5 / far
    xs = (np.arange(w) + 0.5) / w * 2 - 1
    ys = 1 - (np.arange(h) + 0.5) / h * 2
    gx, gy = np.meshgrid(xs * half * aspect, ys * half)
    a, s, u = (np.array(v) for v in (ahead, side, up))
    rays = a + gx[..., None] * s + gy[..., None] * u
    rays /= np.linalg.norm(rays, axis=2, keepdims=True)
    rays = rays.reshape(-1, 3)
    cast = tree.ray_cast
    origin = tuple(eye)
    hits = [cast(origin, tuple(r)) for r in rays.tolist()]
    index = np.array([-1 if x[2] is None else x[2] for x in hits])
    reach = np.array([1e9 if x[3] is None else x[3] for x in hits])
    out = SKY * (1.0 + 0.35 * (1.0 - np.clip(rays[:, 2:3] * 3, -1, 1)))
    o = np.array(eye)
    level = np.zeros(len(rays), dtype=bool)
    if grounded:
        t = np.where(rays[:, 2] < -1e-4, -o[2] / np.minimum(rays[:, 2], -1e-4), 1e9)
        level = (t < reach) & (t < 60)
        reach = np.where(level, t, reach)
        index = np.where(level, -1, index)
    sun = (-np.array(ahead) * np.array([1, 1, 0.0]))
    sun = sun / max(np.linalg.norm(sun), 1e-6)
    turn = math.radians(42)
    sun = np.array([sun[0] * math.cos(turn) - sun[1] * math.sin(turn), sun[0] * math.sin(turn) + sun[1] * math.cos(turn), 0.95])
    sun /= np.linalg.norm(sun)

    def lit(places):
        d = tuple(sun)
        return np.array([cast(tuple(p), d)[2] is None for p in places.tolist()], dtype=float)

    on = index >= 0
    if on.any():
        k = index[on]
        p = o + rays[on] * reach[on][:, None]
        a0, b0, c0 = points[k, 0], points[k, 1], points[k, 2]
        v0, v1, v2 = b0 - a0, c0 - a0, p - a0
        d00, d01, d11 = (v0 * v0).sum(1), (v0 * v1).sum(1), (v1 * v1).sum(1)
        d20, d21 = (v2 * v0).sum(1), (v2 * v1).sum(1)
        den = d00 * d11 - d01 * d01 + 1e-20
        v = np.clip((d11 * d20 - d01 * d21) / den, 0, 1)
        z = np.clip((d00 * d21 - d01 * d20) / den, 0, 1)
        bary = np.stack([np.clip(1 - v - z, 0, 1), v, z], 1)
        n = (normals[k] * bary[:, :, None]).sum(1)
        n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
        flat = np.cross(v0, v1)
        flat /= np.linalg.norm(flat, axis=1, keepdims=True) + 1e-12
        flat *= np.sign((flat * -rays[on]).sum(1))[:, None]
        n = np.where(((n * flat).sum(1) < 0)[:, None], -n, n)
        base = (colour[k] * bary[:, :, None]).sum(1)
        rough, metal = shine[k, 0], shine[k, 1]
        clear = lit(p + flat * 0.002)
        facing = np.clip((n * sun).sum(1), 0, 1) * clear
        sky = 0.5 + 0.5 * n[:, 2:3]
        light = SUN * facing[:, None] * np.array([1.0, 0.96, 0.9]) + AMBIENT * sky + BOUNCE * (1 - sky)
        halfway = sun - rays[on]
        halfway /= np.linalg.norm(halfway, axis=1, keepdims=True)
        power = 2.0 / np.maximum(rough, 0.05) ** 3
        glint = np.clip((n * halfway).sum(1), 0, 1) ** power * clear * (1 - rough) ** 1.5 * 1.6
        mirrored = (0.55 + 0.45 * n[:, 2:3]) * np.array([0.7, 0.8, 0.95])
        out[on] = base * light * (1 - 0.55 * metal[:, None]) + glint[:, None] * (0.5 + base * metal[:, None]) \
            + base * mirrored * metal[:, None] * 0.7
    if level.any():
        p = o + rays[level] * reach[level][:, None]
        near = (np.abs(p[:, :2]) < 2.5).all(1)
        clear = np.ones(len(p))
        clear[near] = lit(p[near] + np.array([0, 0, 0.002]))
        out[level] = GROUND * (AMBIENT * 0.9 + 0.75 * clear[:, None])
    picture = np.clip(out, 0, 1).reshape(h, w, 3)
    if fine > 1:
        picture = picture.reshape(h // fine, fine, w // fine, fine, 3).mean((1, 3))
    return picture ** (1 / 2.2)


def sheet(out, views, zoom, width, fine=1):
    """The views side by side in one .png"""
    scene = _gather()
    points = scene[0]
    tree = BVHTree.FromPolygons(points.reshape(-1, 3).tolist(), np.arange(len(points) * 3).reshape(-1, 3).tolist(),
                                all_triangles=True)
    at, tall, aspect = ZOOMS[zoom]
    pictures = []
    for view in views:
        turn = VIEWS[view]
        if turn is None:
            offset = Vector((0, -0.02, 1 if view == "top" else -1))
        else:
            offset = Vector((math.sin(math.radians(turn)), math.cos(math.radians(turn)), 0.2))
        eye = Vector(at) + offset.normalized() * (tall * 2.6)
        pictures.append(_picture(tree, scene, eye, Vector(at), tall, aspect, width, zoom not in ("prop", "small", "long"), fine))
    whole = np.concatenate(pictures, axis=1)[::-1]
    height, across = whole.shape[:2]
    image = bpy.data.images.new("sheet", across, height, alpha=False)
    image.pixels.foreach_set(np.concatenate([whole, np.ones((height, across, 1))], axis=2).astype(np.float32).ravel())
    image.filepath_raw = str(out)
    image.file_format = "PNG"
    image.save()
