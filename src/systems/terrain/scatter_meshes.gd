class_name ScatterMeshes
extends RefCounted
## Low-poly models for everything that stands and lies about on a mountain:
## conifers, krummholz, dead snags, logs and withered tufts; boulders, handfuls
## of stones and blocks of glacier ice. All of it is made in code from a seed:
## the same seed gives the same mesh, on every machine.
##
## How they are made:
##   - Trees are whorls of branches: a fan of boughs hung from the trunk, long
##     tips and short notches in turn, each bough folded along its middle and
##     dark towards the trunk. A bough is a single sheet; the foliage shader
##     draws it from both sides.
##   - Rock and ice are hewn: a block, cut by one plane after another as real
##     rock breaks along its joints. Bedded rock is several such blocks on top
##     of one another, so it has ledges. Every block is a closed solid.
##   - Wood is a round limb drawn along a line of points.
##
## Every mesh is authored in a unit frame, so that an instance's scale is its
## size in metres: base on y = 0 and height 1 (trees, shrubs, snags, ice), about
## 1 across with the base a little below y = 0 (boulders, stones), 1 long along
## +X (logs), about 1 across (tufts). One surface, flat normals. Vertex colours
## are written as they look on a screen, like the palette (sRGB). Colour alpha
## tells the materials made here where snow comes to rest; any other material can
## leave it alone. UV holds no picture: it tells the foliage shader which shapes
## lie down and which are leafy, and only logs and tufts have it.
##
## Swapping in better meshes: put a Mesh resource (.tres/.res/.mesh) or a
## model scene (.glb/.gltf/.tscn/.scn) in res://assets/scatter/ named
## <kind>_<variant> (e.g. conifer_0.glb, boulder_2.tres) or just <kind> for
## every variant. load_override() returns it with a transform that fits it
## into the unit frame from its bounding box, so it can be authored at any
## scale; its own materials are kept.

# =============================================================================
# CONSTANTS
# =============================================================================

const OVERRIDE_EXTENSIONS: Array[String] = ["tres", "res", "mesh", "glb", "gltf", "tscn", "scn"]

const ROCK_SHADER: Shader = preload("res://src/systems/terrain/scatter_rock.gdshader")
const FOLIAGE_SHADER: Shader = preload("res://src/systems/terrain/scatter_foliage.gdshader")

## Number of styles of each kind
const CONIFER_STYLES := 6
const SHRUB_STYLES := 3
const BOULDER_STYLES := 8
const ROCK_STYLES := 4
const SERAC_STYLES := 3
const TUFT_STYLES := 2

enum Conifer { SPRUCE, FIR, PINE, LADEN, FLAGGED, BROKEN }
enum Boulder { BLOCK, SLAB, SPLIT, ROUNDED, STACKED, WEDGE, FIN, OUTCROP }

const TRUNK_COLOR := Color(0.26, 0.19, 0.14)
const SNAG_COLOR := Color(0.5, 0.46, 0.41)
const BARK_COLOR := Color(0.24, 0.18, 0.13)
const WOOD_COLOR := Color(0.5, 0.39, 0.27)
const FOLIAGE_COLORS: Array[Color] = [
	Color(0.12, 0.25, 0.16),   # Spruce: dark, blue-green
	Color(0.15, 0.3, 0.16),    # Fir: green
	Color(0.22, 0.34, 0.14),   # Young pine: yellow-green
	Color(0.12, 0.25, 0.17),   # Spruce under its snow
	Color(0.17, 0.27, 0.14),   # Wind-burnt
	Color(0.13, 0.26, 0.15),
]
const SHRUB_COLORS: Array[Color] = [
	Color(0.17, 0.29, 0.14),
	Color(0.24, 0.3, 0.15),
	Color(0.15, 0.26, 0.16),
]
const STRAW_COLOR := Color(0.62, 0.49, 0.28)
const HEATHER_COLOR := Color(0.36, 0.25, 0.2)
const SNOW_COLOR := Color(0.86, 0.87, 0.89)
const ICE_LIGHT := Color(0.52, 0.7, 0.78)
const ICE_DEEP := Color(0.17, 0.37, 0.5)

## Radius of the far conifers' skirts, as a part of how far the branches reach
const FAR_REACH := 0.82

## Colour alpha from which the foliage shader shows snow (on average: the edge is
## ragged)
const SNOW_LINE := 0.41

## What a shape can be (Shape.nature). LYING: it lies along X, and so does the
## grain of its wood. LEAFY: its normals are those of a round tuft, not of the
## single leaves, and hold for both sides of a leaf
const LYING := Vector2(1.0, 0.0)
const LEAFY := Vector2(0.0, 1.0)

## Side of the shared noise picture (pixels)
const GRAIN_SIZE := 128

## The least share of its snow that a corner on the rim of a ledge keeps
const RIM_SNOW := 0.15
## Tone of the darkest plate of rock in that picture (see _grain_texture). The
## rock shader reckons with the same number
const PLATE_DARKEST := 0.4

## Nearer to a cutting plane than this, a corner counts as lying on it
const ON_PLANE := 0.0002


# =============================================================================
# SHAPES IN THE MAKING
# =============================================================================

## Loose triangles, three vertices each, with the normal of the flat face they
## belong to
class Shape:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	## What the foliage shader has to know about the whole of it, written as UV
	## of every vertex: LYING, LEAFY or nothing (then it has no UV)
	var nature := Vector2.ZERO

	## One triangle, its corners counter-clockwise as seen from outside
	func triangle(a: Vector3, b: Vector3, c: Vector3, normal: Vector3, color_a: Color, color_b: Color, color_c: Color) -> void:
		# Godot's front faces wind clockwise
		vertices.append(a)
		vertices.append(c)
		vertices.append(b)
		colors.append(color_a)
		colors.append(color_c)
		colors.append(color_b)
		for _i in range(3):
			normals.append(normal)

	## One triangle whose corners come in any order, facing the way `outward` does
	func facet(a: Vector3, b: Vector3, c: Vector3, outward: Vector3, color_a: Color, color_b: Color, color_c: Color) -> void:
		var normal := (b - a).cross(c - a)
		if normal.length_squared() < 1.0e-14:
			return
		normal = normal.normalized()
		if normal.dot(outward) < 0.0:
			triangle(a, c, b, -normal, color_a, color_c, color_b)
		else:
			triangle(a, b, c, normal, color_a, color_b, color_c)

	## After the vertices were moved
	func renew_normals() -> void:
		for i in range(0, vertices.size(), 3):
			var normal := (vertices[i + 2] - vertices[i]).cross(vertices[i + 1] - vertices[i]).normalized()
			for corner in range(3):
				normals[i + corner] = normal

	func to_mesh() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		if nature != Vector2.ZERO:
			var uvs := PackedVector2Array()
			uvs.resize(vertices.size())
			uvs.fill(nature)
			arrays[Mesh.ARRAY_TEX_UV] = uvs
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh


## A convex solid: flat polygons, counter-clockwise from outside, and the normal
## of each. Neighbouring polygons share their corners exactly.
class Block:
	var faces: Array[PackedVector3Array] = []
	var normals := PackedVector3Array()

	static func box(half: Vector3) -> Block:
		var block := Block.new()
		for axis in range(3):
			var u := (axis + 1) % 3
			var v := (axis + 2) % 3
			for way in [-1.0, 1.0]:
				var face := PackedVector3Array()
				for turn in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
					var corner := Vector3.ZERO
					corner[axis] = half[axis] * way
					corner[u] = half[u] * turn.x * way
					corner[v] = half[v] * turn.y
					face.append(corner)
				var normal := Vector3.ZERO
				normal[axis] = way
				block.faces.append(face)
				block.normals.append(normal)
		return block

	func copy() -> Block:
		var block := Block.new()
		block.faces = faces.duplicate()
		block.normals = normals.duplicate()
		return block

	## How far the solid reaches in a direction
	func reach(direction: Vector3) -> float:
		var furthest := -INF
		for face in faces:
			for corner in face:
				furthest = maxf(furthest, direction.dot(corner))
		return furthest

	## Break off everything beyond the plane; nothing is left of a solid that
	## lies beyond it altogether
	func cut(plane: Plane) -> void:
		var kept: Array[PackedVector3Array] = []
		var kept_normals := PackedVector3Array()
		var rim: Array[Vector3] = []
		var touched := false
		var spared := false
		for f in range(faces.size()):
			var face := faces[f]
			var count := face.size()
			var beyond := PackedFloat32Array()
			var inside := 0
			var outside := 0
			for corner in face:
				var distance := plane.distance_to(corner)
				if absf(distance) < ON_PLANE:
					distance = 0.0
				elif distance < 0.0:
					inside += 1
				else:
					outside += 1
				beyond.append(distance)
			if outside > 0:
				touched = true
			if inside == 0:
				continue
			spared = true
			var clipped := PackedVector3Array()
			for i in range(count):
				var j := (i + 1) % count
				var here := beyond[i]
				var next := beyond[j]
				if here <= 0.0:
					clipped.append(face[i])
					if here == 0.0 and not rim.has(face[i]):
						rim.append(face[i])
				# Reckoned from the inner corner in both polygons that share the
				# edge, so that both get the very same point
				if here < 0.0 and next > 0.0:
					clipped.append(face[i] + (face[j] - face[i]) * (here / (here - next)))
				elif here > 0.0 and next < 0.0:
					clipped.append(face[j] + (face[i] - face[j]) * (next / (next - here)))
				else:
					continue
				var crossing := clipped[clipped.size() - 1]
				if not rim.has(crossing):
					rim.append(crossing)
			if clipped.size() >= 3:
				kept.append(clipped)
				kept_normals.append(normals[f])
		if touched and not spared:
			faces.clear()
			normals.clear()
			return
		if not touched or rim.size() < 3:
			return
		kept.append(_ring(rim, plane.normal))
		kept_normals.append(plane.normal)
		faces = kept
		normals = kept_normals

	## Break off the outermost `depth` in a direction
	func chip(direction: Vector3, depth: float) -> void:
		var normal := direction.normalized()
		cut(Plane(normal, reach(normal) - depth))

	## Move, turn, lean or stretch it
	func place(transform: Transform3D) -> void:
		var normal_basis := transform.basis.inverse().transposed()
		for f in range(faces.size()):
			faces[f] = transform * faces[f]
			normals[f] = (normal_basis * normals[f]).normalized()

	## Points of a convex polygon in order round its normal
	func _ring(points: Array[Vector3], normal: Vector3) -> PackedVector3Array:
		var centre := Vector3.ZERO
		for point in points:
			centre += point
		centre /= float(points.size())
		var u := (points[0] - centre).normalized()
		var v := normal.cross(u)
		var angles: Array[float] = []
		var ordered: Array[Vector3] = []
		for point in points:
			var angle := atan2((point - centre).dot(v), (point - centre).dot(u))
			var at := 0
			while at < angles.size() and angles[at] < angle:
				at += 1
			angles.insert(at, angle)
			ordered.insert(at, point)
		return PackedVector3Array(ordered)


static func _rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng


## The colour made lighter or darker, carrying this much snow
static func _tone(color: Color, light: float, snow: float) -> Color:
	return Color(clampf(color.r * light, 0.0, 1.0), clampf(color.g * light, 0.0, 1.0), clampf(color.b * light, 0.0, 1.0), clampf(snow, 0.0, 1.0))


## A horizontal direction, `angle` round from +X towards +Z
static func _heading(angle: float) -> Vector3:
	return Vector3(cos(angle), 0.0, sin(angle))


## The solids a mesh of rock or ice made here is put together from: the corners of
## each. The faces of a solid share their corners exactly, and so do pieces of one
## block that still fit together: those count as one
static func solids_of(mesh: Mesh) -> Array[PackedVector3Array]:
	var faces := mesh.get_faces()
	# Each corner with the next one round every face it belongs to
	var beside := {}
	for i in range(faces.size()):
		if not beside.has(faces[i]):
			beside[faces[i]] = PackedVector3Array()
		beside[faces[i]].append(faces[i - i % 3 + (i + 1) % 3])
	var solids: Array[PackedVector3Array] = []
	var found := {}
	for corner: Vector3 in beside:
		if found.has(corner):
			continue
		found[corner] = true
		var solid := PackedVector3Array([corner])
		var next := 0
		while next < solid.size():
			for other: Vector3 in beside[solid[next]]:
				if not found.has(other):
					found[other] = true
					solid.append(other)
			next += 1
		solids.append(solid)
	return solids


# =============================================================================
# OVERRIDES
# =============================================================================

## A replacement mesh for a kind/variant, or {} when none is installed.
## Returns {"mesh": Mesh, "fit": Transform3D} where fit maps the mesh into the
## unit frame (see fit_to_unit).
static func load_override(directory: String, kind_name: String, variant: int, across: bool = false) -> Dictionary:
	if directory.is_empty():
		return {}
	for base_name in ["%s_%d" % [kind_name, variant], kind_name]:
		for extension in OVERRIDE_EXTENSIONS:
			var path := "%s/%s.%s" % [directory, base_name, extension]
			if not ResourceLoader.exists(path):
				continue
			var mesh := _mesh_from_resource(load(path))
			if mesh == null:
				continue
			return {"mesh": mesh, "fit": fit_to_unit(mesh.get_aabb(), across)}
	return {}


## Transform that puts a mesh with this bounding box base-down at y = 0, 1 unit
## tall, or, for what is measured across, 1 unit along its longer side
static func fit_to_unit(aabb: AABB, across: bool = false) -> Transform3D:
	var length := maxf(aabb.size.x, aabb.size.z) if across else aabb.size.y
	var scale := 1.0 / maxf(length, 0.001)
	return Transform3D(Basis.from_scale(Vector3.ONE * scale), Vector3(0.0, -aabb.position.y * scale, 0.0))


static func _mesh_from_resource(resource: Resource) -> Mesh:
	if resource is Mesh:
		return resource
	if resource is PackedScene:
		var scene: Node = (resource as PackedScene).instantiate()
		var found := _first_mesh(scene)
		scene.free()
		return found
	return null


static func _first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for child in node.get_children():
		var mesh := _first_mesh(child)
		if mesh != null:
			return mesh
	return null


# =============================================================================
# TREES
# =============================================================================

## A conifer. Styles (enum Conifer): 0 tall slim spruce, 1 broad fir, 2 young
## round pine, 3 spruce loaded with snow, 4 wind-flagged (its branches stream
## towards +X, the lee side), 5 spruce with a broken or a double top.
## `snow` 0..1 is how much lies on the branches. detail 1 is the tree to walk
## past, 0 the one for the distance: the same outline and colour in 16 faces; -1
## in about half as many, where the whole tree is a finger's breadth on the screen.
static func build_conifer(seed_value: int, style: int, snow: float, detail: int = 1) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	var crowns: Array[Array] = []
	style = clampi(style, 0, CONIFER_STYLES - 1)
	var lying := _branch_snow(snow)
	match style:
		Conifer.SPRUCE:
			_add_trunk(shape, 0.026, 0.92, 0.0)
			crowns.append(_grow_crown(rng, {"low": 0.06, "radius": 0.17, "steep": 1.1, "layers": 9, "boughs": 7, "taper": 0.85}))
		Conifer.FIR:
			_add_trunk(shape, 0.034, 0.92, 0.0)
			crowns.append(_grow_crown(rng, {"low": 0.05, "radius": 0.29, "steep": 0.6, "layers": 7, "boughs": 9, "taper": 0.9}))
		Conifer.PINE:
			_add_trunk(shape, 0.034, 0.92, 0.0)
			crowns.append(_grow_crown(rng, {"low": 0.19, "radius": 0.25, "steep": 0.6, "layers": 6, "boughs": 8, "taper": 0.5, "tip": 0.17}))
		Conifer.LADEN:
			_add_trunk(shape, 0.03, 0.92, 0.0)
			crowns.append(_grow_crown(rng, {"low": 0.035, "radius": 0.19, "steep": 1.35, "layers": 7, "boughs": 7, "taper": 0.8}))
			lying = minf(lying * 1.25 + 0.15 * smoothstep(0.0, 0.2, lying), 1.0)
		Conifer.FLAGGED:
			_add_trunk(shape, 0.034, 0.95, 0.06)
			crowns.append(_grow_crown(rng, {"low": 0.17, "radius": 0.2, "steep": 0.5, "layers": 8, "boughs": 8, "taper": 0.75, "lean": 0.06, "flag": 1.0}))
			# The wind strips the snow off
			lying *= 0.8
		Conifer.BROKEN:
			if rng.randf() < 0.5:
				_add_trunk(shape, 0.036, 0.71, 0.0)
				crowns.append(_grow_crown(rng, {"low": 0.06, "high": 0.72, "radius": 0.2, "steep": 0.9, "layers": 5, "boughs": 8, "taper": 0.5, "tip": 0.16}))
				# Two leaders have taken over from the one that died
				var apart := rng.randf_range(0.06, 0.075)
				var lower := rng.randf_range(0.86, 0.93)
				for leader: Vector2 in [Vector2(apart, 1.0), Vector2(-apart, lower)]:
					var stem := PackedVector3Array([Vector3(0.0, 0.26, 0.0), Vector3(leader.x, 0.4, 0.0), Vector3(leader.x, leader.y - 0.03, 0.0)])
					_add_limb(shape, stem, PackedFloat32Array([0.016, 0.014, 0.0]), 3, TRUNK_COLOR, TRUNK_COLOR, 0.0)
				crowns.append(_grow_crown(rng, {"low": 0.5, "radius": 0.1, "steep": 1.1, "layers": 4, "boughs": 6, "taper": 0.8, "x": apart, "tip": 0.12}))
				crowns.append(_grow_crown(rng, {"low": 0.48, "high": lower, "radius": 0.1, "steep": 1.1, "layers": 4, "boughs": 6, "taper": 0.8, "x": -apart, "tip": 0.12}))
			else:
				_add_limb(shape, PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.5, 0.0), Vector3(0.0, 0.88, 0.0)]), PackedFloat32Array([0.036, 0.029, 0.02]), 5, TRUNK_COLOR, SNAG_COLOR, 0.0)
				_add_break(shape, rng, Vector3(0.0, 0.88, 0.0), Vector3(0.0, 0.12, 0.0), 0.02, 5)
				crowns.append(_grow_crown(rng, {"low": 0.06, "high": 0.84, "radius": 0.21, "steep": 0.9, "layers": 6, "boughs": 7, "taper": 0.55, "tip": 0.13, "stump": 0.07}))
	var trunk_end := shape.vertices.size()
	for crown in crowns:
		for whorl: Whorl in crown:
			_add_whorl(shape, rng, whorl, FOLIAGE_COLORS[style], lying)
	if detail <= 0:
		return _far_conifer(shape, trunk_end, crowns, detail < 0)
	return shape.to_mesh()


## Branches hold on to the little there is: the first snow already shows at the
## tips
static func _branch_snow(snow: float) -> float:
	snow = clampf(snow, 0.0, 1.0)
	return snow * (1.6 - 0.6 * snow)


## One layer of branches
class Whorl:
	## Where it hangs on the trunk, how far it reaches out and down
	var hub := Vector3.ZERO
	var radius := 0.2
	var drop := 0.1
	var boughs := 7
	## Where the notches between the boughs lie, as a part of the radius
	var notch := 0.6
	## 0 = the same all round, 1 = hardly a branch on the windward side
	var flag := 0.0
	## The box round its tips, once they have grown
	var box := AABB()


static func _add_trunk(shape: Shape, radius: float, top: float, lean: float) -> void:
	var points := PackedVector3Array()
	var radii := PackedFloat32Array()
	for y in [0.0, top * 0.4, top]:
		points.append(Vector3(lean * y * y, y, 0.0))
		radii.append(radius * lerpf(1.0, 0.25, y / top))
	_add_limb(shape, points, radii, 5, TRUNK_COLOR, TRUNK_COLOR, 0.0)


## The layers of a crown, lowest first. `low` is where the lowest tips hang,
## `high` the leader, `steep` how far a bough drops for its length, `taper` how
## the crown narrows (1 a cone, less a rounder one), `tip` the length of the
## leader, `lean` how far the top is blown over, x where it stands
static func _grow_crown(rng: RandomNumberGenerator, plan: Dictionary) -> Array[Whorl]:
	var whorls: Array[Whorl] = []
	var layers := int(plan["layers"])
	var low := float(plan["low"])
	var high := float(plan.get("high", 1.0))
	var leader := float(plan.get("tip", 0.14))
	var stump := float(plan.get("stump", 0.045))
	var spacing := (high - leader - low) / float(layers - 1)
	for i in range(layers):
		var t := float(i) / float(layers - 1)
		var whorl := Whorl.new()
		whorl.boughs = int(plan["boughs"]) - (2 if t > 0.75 else (1 if t > 0.45 else 0))
		whorl.flag = float(plan.get("flag", 0.0))
		whorl.radius = float(plan["radius"]) * pow(1.0 - t, float(plan["taper"])) + stump * t
		# Layers hang into one another, or daylight would show between them
		whorl.drop = maxf(whorl.radius * float(plan["steep"]), spacing * 1.45)
		var y := low + spacing * float(i) + whorl.drop
		if i == layers - 1:
			# The leader stands up as a spike
			whorl.drop = leader
			y = high
		else:
			whorl.radius *= rng.randf_range(0.88, 1.1)
			y += rng.randf_range(-0.12, 0.12) * spacing
			whorl.hub = Vector3(rng.randf_range(-0.008, 0.008), 0.0, rng.randf_range(-0.008, 0.008))
		whorl.hub += Vector3(float(plan.get("x", 0.0)) + float(plan.get("lean", 0.0)) * y * y, y, 0.0)
		whorls.append(whorl)
	return whorls


## Boughs hung round the trunk: from the hub to each tip and to the notch on
## either side of it, which lies further in and a little lower than the bough's
## middle, so that every bough is folded like a roof
static func _add_whorl(shape: Shape, rng: RandomNumberGenerator, whorl: Whorl, foliage: Color, snow: float) -> void:
	var count := whorl.boughs
	var phase := rng.randf_range(0.0, TAU)
	var angles := PackedFloat32Array()
	var lengths := PackedFloat32Array()
	for i in range(count):
		angles.append(phase + TAU * (float(i) + rng.randf_range(-0.2, 0.2)) / float(count))
		var length := rng.randf_range(0.8, 1.14)
		if rng.randf() < 0.14:
			length *= 0.7
		if whorl.flag > 0.0:
			length *= lerpf(1.0, lerpf(0.3, 1.7, 0.5 + 0.5 * cos(angles[i])), whorl.flag)
		lengths.append(length)
	var tips := PackedVector3Array()
	var notches := PackedVector3Array()
	for i in range(count):
		var j := (i + 1) % count
		var tip := whorl.hub + _heading(angles[i]) * whorl.radius * lengths[i]
		tip.y = maxf(whorl.hub.y - whorl.drop * lengths[i] * rng.randf_range(0.94, 1.12), 0.012)
		tips.append(tip)
		whorl.box = AABB(tip, Vector3.ZERO) if i == 0 else whorl.box.expand(tip)
		var middle := angles[i] + 0.5 * wrapf(angles[j] - angles[i], 0.0, TAU)
		var inner := whorl.notch * rng.randf_range(0.87, 1.13) * minf(lengths[i], lengths[j])
		var notch := whorl.hub + _heading(middle) * whorl.radius * inner
		notch.y = maxf(whorl.hub.y - whorl.drop * (inner + 0.5 * (1.0 - whorl.notch)), 0.012)
		notches.append(notch)
	var layer_light := rng.randf_range(0.94, 1.06)
	var core := _tone(foliage, 0.5 * layer_light, snow * 0.3)
	for i in range(count):
		var light := layer_light * rng.randf_range(0.9, 1.1)
		var tip_color := _tone(foliage, 1.45 * light, snow * rng.randf_range(0.85, 1.2))
		var notch_color := _tone(foliage, 0.85 * light, snow * 0.42)
		var outward := _heading(angles[i]) + Vector3.UP
		for side: Vector3 in [notches[(i + count - 1) % count], notches[i]]:
			shape.facet(whorl.hub, side, tips[i], outward, core, notch_color, tip_color)


## The average colour of a shape's leaves (its triangles from this vertex on), and
## in alpha which part of them lies under snow
static func _average(near: Shape, from: int) -> Color:
	var mean := Color(0.0, 0.0, 0.0, 0.0)
	var total := 0.0
	var white := 0.0
	for i in range(from, near.vertices.size(), 3):
		var area := (near.vertices[i + 1] - near.vertices[i]).cross(near.vertices[i + 2] - near.vertices[i]).length()
		var color := (near.colors[i] + near.colors[i + 1] + near.colors[i + 2]) / 3.0
		mean += color * area
		total += area
		# Snow lies where alpha is over SNOW_LINE: the share of the corners and
		# the middle that are
		for alpha: float in [near.colors[i].a, near.colors[i + 1].a, near.colors[i + 2].a, color.a]:
			white += area * 0.25 * smoothstep(SNOW_LINE - 0.06, SNOW_LINE + 0.1, alpha)
	mean /= maxf(total, 0.0001)
	white /= maxf(total, 0.0001)
	# A little snow lies on tips that are too thin to be seen from far off, a
	# lot of it hides the needles between them too
	white = minf(white * lerpf(0.7, 1.25, white), 1.0)
	return Color(mean.r, mean.g, mean.b, white)


## The tree as seen from far off: skirts that run through the tips of the
## whorls, and two crossed blades for the trunk. They are painted with the
## average of the near tree, and carry snow over as large a part of them. In the
## distance two skirts and one blade will do.
static func _far_conifer(near: Shape, trunk_end: int, crowns: Array[Array], distant: bool) -> ArrayMesh:
	var mean := _average(near, trunk_end)
	var white := mean.a
	var shape := Shape.new()
	var half := 0.0
	for i in range(trunk_end):
		if near.vertices[i].y < 0.01:
			half = maxf(half, near.vertices[i].x)
	# It ends inside the crown: next to the leader it would look like a second one
	var trunk_top: Vector3 = crowns[0][crowns[0].size() - 1].hub * 0.8
	var bark := near.colors[0]
	var blades: Array[Vector3] = [Vector3(half, 0.0, half) * 0.75, Vector3(half, 0.0, -half) * 0.75]
	for side in blades.slice(0, 1 if distant else 2):
		shape.facet(side, -side, trunk_top, side.cross(Vector3.UP), bark, bark, bark)
	for c in range(crowns.size()):
		var crown: Array[Whorl] = crowns[c]
		var top := crown[crown.size() - 1].hub
		# Sixteen faces to share out: a double top has three crowns, a broken one
		# a stump sticking out of it
		var sides := [5, 5, 4]
		if crowns.size() > 1:
			sides = [4, 4] if c == 0 else [3]
		elif top.y < 0.95:
			sides = [4, 4, 3]
			_add_skirt(shape, Vector3(0.0, top.y - 0.06, 0.0), Vector3(0.0, 1.0, 0.0), Vector3.ONE * 0.03, Vector3(0.0, top.y - 0.06, 0.0), 0.0, 3, 0.0, SNAG_COLOR, 0.0)
		if distant:
			sides = [4, 3] if crowns.size() == 1 else [3]
		for s in range(sides.size()):
			var whorl := crown[crown.size() * s / sides.size()]
			var apex := top
			if s + 1 < sides.size():
				# Narrow enough at the next skirt to be seen under it
				var next := crown[crown.size() * (s + 1) / sides.size()]
				var narrowing := 0.7 * next.box.size.x / maxf(whorl.box.size.x, 0.001)
				var y := whorl.box.get_center().y
				var next_y := next.box.get_center().y
				var peak := minf(next_y + (next_y - y) * narrowing / maxf(1.0 - narrowing, 0.2), top.y - 0.06)
				# On the line the crown leans along
				apex = next.hub.lerp(top, clampf((peak - next.hub.y) / maxf(top.y - next.hub.y, 0.001), 0.0, 1.0))
				apex.y = peak
			# Between tips and notches: as much of the sky is hidden as by the
			# ragged edge of the near tree. The bare inner part of a skirt hides
			# under the next one, except for the topmost.
			_add_skirt(shape, whorl.box.get_center(), apex, whorl.box.size * 0.5 * FAR_REACH, whorl.hub, whorl.drop / (whorl.radius * FAR_REACH), sides[s], 0.6 * float(s), mean, white * (0.9 if s + 1 < sides.size() else 1.25))
	return shape.to_mesh()


## A cone of a few faces with an uneven hem, the outer `white` of it under snow.
## Like the boughs from `hub` it hangs `fall` lower for its length, so on the lee
## side of a wind-blown tree the hem is lowest.
static func _add_skirt(shape: Shape, centre: Vector3, apex: Vector3, reach: Vector3, hub: Vector3, fall: float, sides: int, phase: float, mean: Color, white: float) -> void:
	# Going down a face the snow begins where alpha crosses SNOW_LINE; what lies
	# beyond that point is `white` of the face's area
	var begins := sqrt(1.0 - clampf(white, 0.0, 1.0))
	var falls := 0.55 if white > 0.01 else 0.0
	var inner := _tone(mean, 0.62, (SNOW_LINE - falls * begins) if white > 0.01 else 0.0)
	var outer := _tone(mean, 1.18, (SNOW_LINE + falls * (1.0 - begins)) if white > 0.01 else 0.0)
	var hem := PackedVector3Array()
	for i in range(sides):
		var ragged := fposmod(float(i) * 0.618 + phase, 1.0) - 0.5
		hem.append(centre + _heading(phase + TAU * float(i) / float(sides)) * reach * (1.0 - 0.2 * ragged))
		var length := Vector2(hem[i].x - hub.x, hem[i].z - hub.z).length()
		hem[i].y = maxf(hub.y - fall * length + ragged * 0.35 * reach.x, 0.012)
	for i in range(sides):
		var next := hem[(i + 1) % sides]
		shape.facet(apex, hem[i], next, hem[i] + next - 2.0 * centre + Vector3.UP * 0.2, inner, outer, outer)


## Krummholz: conifers the wind and the snow keep down, wider than tall.
## Styles: 0 a round cushion, 1 a mat streaming towards +X (the lee side), 2 a
## clump of dwarf trees
## detail 0 is the one for the distance: a skirt for each mat of branches and each
## shoot.
static func build_shrub(seed_value: int, style: int, snow: float, detail: int = 1) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	style = clampi(style, 0, SHRUB_STYLES - 1)
	snow = _branch_snow(snow)
	var whorls: Array[Whorl] = []
	var shoots: Array[Vector3] = []
	match style:
		0:
			whorls.append(_mat_whorl(Vector3(0.0, 0.52, 0.0), 0.74, 0.5, 12, 0.0))
			whorls.append(_mat_whorl(Vector3(0.0, 0.78, 0.0), 0.54, 0.42, 9, 0.0))
			shoots = [Vector3(0.05, 1.0, 0.0), Vector3(-0.3, 0.84, 0.2), Vector3(0.18, 0.8, -0.32)]
		1:
			for i in range(4):
				var t := float(i) / 3.0
				whorls.append(_mat_whorl(Vector3(-0.42 + 0.62 * t, 0.42 + 0.34 * t, rng.randf_range(-0.14, 0.14)), 0.55, 0.36, 8, 0.8))
			shoots = [Vector3(0.4, 1.0, 0.06), Vector3(0.12, 0.84, -0.2)]
			for i in range(3):
				# Twigs the wind has killed
				var root := Vector3(rng.randf_range(-0.5, -0.2), 0.2, rng.randf_range(-0.3, 0.3))
				var bent := root + Vector3(0.05, rng.randf_range(0.28, 0.42), 0.0)
				_add_limb(shape, PackedVector3Array([root, bent, bent + Vector3(0.24, 0.1, rng.randf_range(-0.1, 0.1))]), PackedFloat32Array([0.025, 0.016, 0.0]), 3, SNAG_COLOR, SNAG_COLOR, snow)
		2:
			whorls.append(_mat_whorl(Vector3(0.0, 0.4, 0.0), 0.76, 0.38, 12, 0.0))
			shoots = [Vector3(0.02, 1.0, 0.04), Vector3(0.42, 0.74, 0.12), Vector3(-0.36, 0.82, -0.14), Vector3(0.05, 0.62, -0.44)]
	for whorl in whorls:
		_add_whorl(shape, rng, whorl, SHRUB_COLORS[style], snow)
	if detail <= 0:
		return _far_shrub(shape, whorls, shoots)
	for top in shoots:
		for i in range(2):
			var shoot := _mat_whorl(top - Vector3(0.0, 0.24 * float(1 - i), 0.0), lerpf(0.3, 0.17, float(i)) * lerpf(0.8, 1.1, top.y), 0.34, 6 - i, 0.5 if style == 1 else 0.0)
			_add_whorl(shape, rng, shoot, SHRUB_COLORS[style], snow)
	return shape.to_mesh()


static func _far_shrub(near: Shape, whorls: Array[Whorl], shoots: Array[Vector3]) -> ArrayMesh:
	var mean := _average(near, 0)
	var shape := Shape.new()
	for w in range(whorls.size()):
		var whorl := whorls[w]
		var reach := whorl.box.size * 0.5 * FAR_REACH
		_add_skirt(shape, whorl.box.get_center(), whorl.hub, reach, whorl.hub, whorl.drop / (whorl.radius * FAR_REACH), 6 if whorls.size() < 3 else 4, 0.7 * float(w), mean, mean.a)
	for top in shoots:
		var wide := 0.24 * lerpf(0.8, 1.1, top.y)
		var foot := Vector3(top.x, top.y - 0.4, top.z)
		_add_skirt(shape, foot, top, Vector3.ONE * wide, top, 0.4 / wide, 3, top.x, mean, mean.a)
	return shape.to_mesh()


static func _mat_whorl(hub: Vector3, radius: float, drop: float, boughs: int, flag: float) -> Whorl:
	var whorl := Whorl.new()
	whorl.hub = hub
	whorl.radius = radius
	whorl.drop = drop
	whorl.boughs = boughs
	whorl.flag = flag
	whorl.notch = 0.74
	return whorl


## A round limb through the points, from radius to radius. A last radius of 0
## runs out into a point. Snow lies along its upper side.
static func _add_limb(
	shape: Shape, points: PackedVector3Array, radii: PackedFloat32Array, sides: int,
	from_color: Color, to_color: Color, snow: float
) -> void:
	var axis := (points[points.size() - 1] - points[0]).normalized()
	var reference := Vector3.UP if absf(axis.y) < 0.8 else Vector3.RIGHT
	var rings: Array[PackedVector3Array] = []
	for p in range(points.size()):
		var direction := (points[mini(p + 1, points.size() - 1)] - points[maxi(p - 1, 0)]).normalized()
		var side := direction.cross(reference).normalized()
		var up := side.cross(direction)
		var ring := PackedVector3Array()
		for s in range(sides):
			var angle := TAU * float(s) / float(sides)
			ring.append(points[p] + (side * cos(angle) + up * sin(angle)) * radii[p])
		rings.append(ring)
	for p in range(points.size() - 1):
		var low := from_color.lerp(to_color, float(p) / float(points.size() - 1))
		var high := from_color.lerp(to_color, float(p + 1) / float(points.size() - 1))
		var middle := (points[p] + points[p + 1]) * 0.5
		for s in range(sides):
			var n := (s + 1) % sides
			var outward := (rings[p][s] + rings[p][n] + rings[p + 1][s] + rings[p + 1][n]) * 0.25 - middle
			var light := 0.86 + 0.28 * absf(fposmod(float(s) * 0.618, 1.0) - 0.5) * 2.0
			var lying := snow * clampf(outward.normalized().y * 1.6 - 0.3, 0.0, 1.0)
			var low_color := _tone(low, light, lying)
			var high_color := _tone(high, light, lying)
			shape.facet(rings[p][s], rings[p][n], rings[p + 1][s], outward, low_color, low_color, high_color)
			shape.facet(rings[p][n], rings[p + 1][n], rings[p + 1][s], outward, low_color, high_color, high_color)


## Where a trunk snapped: a crown of splinters round a pale core, `along` the way
## the trunk was going and as far as the longest splinter reaches
static func _add_break(shape: Shape, rng: RandomNumberGenerator, centre: Vector3, along: Vector3, radius: float, sides: int) -> void:
	var direction := along.normalized()
	var side := direction.cross(Vector3.UP if absf(direction.y) < 0.8 else Vector3.RIGHT).normalized()
	var up := side.cross(direction)
	var longest := rng.randi_range(0, sides - 1)
	for s in range(sides):
		var from := side * cos(TAU * float(s) / float(sides)) + up * sin(TAU * float(s) / float(sides))
		var to := side * cos(TAU * float(s + 1) / float(sides)) + up * sin(TAU * float(s + 1) / float(sides))
		var tip := centre + (from + to) * radius * 0.35 + along * (1.0 if s == longest else rng.randf_range(0.15, 0.6))
		shape.facet(centre + from * radius, centre + to * radius, tip, from + to, _tone(SNAG_COLOR, 0.8, 0.0), _tone(SNAG_COLOR, 0.8, 0.0), _tone(SNAG_COLOR, 1.15, 0.0))
		shape.facet(centre + from * radius, centre + to * radius, centre + along * 0.08, direction, _tone(WOOD_COLOR, 1.0, 0.0), _tone(WOOD_COLOR, 1.0, 0.0), _tone(WOOD_COLOR, 0.6, 0.0))


## A dead snag: a silver-grey trunk that has lost its bark, its top and most of
## its branches. detail 0 is the one for the distance: a post with the longer of
## them
static func build_snag(seed_value: int, detail: int = 1) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	var trunk := PackedVector3Array()
	var radii := PackedFloat32Array()
	var sway := Vector3(rng.randf_range(-0.04, 0.04), 0.0, rng.randf_range(-0.04, 0.04))
	for y: float in [0.0, 0.07, 0.35, 0.65, 0.9]:
		trunk.append(Vector3(sway.x * sin(y * 5.0), y, sway.z * sin(y * 4.0 + 1.0) - sway.z * sin(1.0)))
		# Spreading into the roots at the foot
		radii.append(0.052 if y == 0.0 else lerpf(0.036, 0.015, y))
	var bark := BARK_COLOR.lerp(SNAG_COLOR, 0.35)
	if detail > 0:
		_add_limb(shape, trunk, radii, 6, bark, SNAG_COLOR, 0.0)
		_add_break(shape, rng, trunk[4], Vector3(0.0, 0.1, 0.0), radii[4], 6)
	else:
		# (As many numbers drawn as for the break, or the branches would grow elsewhere)
		_add_break(Shape.new(), rng, trunk[4], Vector3(0.0, 0.1, 0.0), radii[4], 6)
		var post := PackedVector3Array([trunk[0], trunk[2], trunk[4] + Vector3(0.0, 0.1, 0.0)])
		_add_limb(shape, post, PackedFloat32Array([0.042, radii[2], 0.006]), 3, bark, SNAG_COLOR, 0.0)
	var branches := rng.randi_range(6, 8)
	for i in range(branches):
		var y := lerpf(0.26, 0.84, (float(i) + rng.randf_range(0.0, 0.7)) / float(branches))
		var direction := _heading(2.4 * float(i) + rng.randf_range(-0.5, 0.5))
		# Some are whole, most are stubs
		var length := rng.randf_range(0.16, 0.27) if rng.randf() < 0.5 else rng.randf_range(0.04, 0.09)
		length *= lerpf(1.2, 0.7, y)
		var root := _along_path(trunk, y)
		var elbow := root + direction * length * 0.6 + Vector3.UP * length * rng.randf_range(-0.15, 0.1)
		var end := elbow + direction * length * 0.45 + Vector3.UP * length * rng.randf_range(0.05, 0.4)
		if detail <= 0:
			if length > 0.12:
				_add_limb(shape, PackedVector3Array([root, end]), PackedFloat32Array([0.011, 0.0]), 3, SNAG_COLOR, _tone(SNAG_COLOR, 0.85, 1.0), 0.3)
			continue
		_add_limb(shape, PackedVector3Array([root, elbow, end]), PackedFloat32Array([0.012, 0.008, 0.0]), 3, SNAG_COLOR, _tone(SNAG_COLOR, 0.85, 1.0), 0.3)
	return shape.to_mesh()


## The point of an upright path at a height
static func _along_path(path: PackedVector3Array, y: float) -> Vector3:
	for p in range(path.size() - 1):
		if y <= path[p + 1].y:
			return path[p].lerp(path[p + 1], (y - path[p].y) / maxf(path[p + 1].y - path[p].y, 0.0001))
	return path[path.size() - 1]


## A fallen trunk, 1 long along X with its middle over the origin, lying on
## y = 0: snapped at both ends, with the stubs of its branches
static func build_log(seed_value: int, snow: float) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	shape.nature = LYING
	var path := PackedVector3Array()
	var radii := PackedFloat32Array()
	var bow := rng.randf_range(-0.03, 0.03)
	for i in range(4):
		var t := float(i) / 3.0
		radii.append(lerpf(0.058, 0.034, t))
		path.append(Vector3(lerpf(-0.42, 0.42, t), radii[i] * 0.93, bow * sin(t * PI)))
	_add_limb(shape, path, radii, 7, BARK_COLOR, BARK_COLOR.lerp(SNAG_COLOR, 0.6), snow)
	_add_break(shape, rng, path[0], Vector3(-0.08, 0.0, 0.0), radii[0], 7)
	_add_break(shape, rng, path[3], Vector3(0.08, 0.0, 0.0), radii[3], 7)
	for i in range(6):
		var t := (float(i) + rng.randf_range(0.1, 0.9)) / 6.0
		var root := Vector3(lerpf(-0.36, 0.4, t), lerpf(0.05, 0.034, t), bow * sin(t * PI))
		# Up or to either side: those underneath broke when it fell
		var angle := rng.randf_range(0.15, PI - 0.15)
		var direction := Vector3(rng.randf_range(0.2, 0.6), sin(angle), cos(angle)).normalized()
		var length := rng.randf_range(0.05, 0.1) if i % 3 != 1 else rng.randf_range(0.14, 0.2)
		var elbow := root + direction * length * 0.6
		_add_limb(shape, PackedVector3Array([root, elbow, elbow + (direction + Vector3(0.5, 0.1, 0.0)) * length * 0.35]), PackedFloat32Array([0.013, 0.009, 0.003]), 3, BARK_COLOR, SNAG_COLOR, snow * 0.6)
	return shape.to_mesh()


## What still sticks out of the snow in winter, about 1 across and 0.4 high.
## Styles: 0 withered grass in tussocks, 1 low bushes of heather
static func build_tuft(seed_value: int, style: int, snow: float) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	shape.nature = LEAFY
	snow = _branch_snow(snow)
	if style <= 0:
		for tussock in range(4):
			var root := Vector3.ZERO if tussock == 0 else _heading(2.1 * float(tussock) + rng.randf_range(-0.3, 0.3)) * rng.randf_range(0.2, 0.32)
			var tall := 0.4 if tussock == 0 else rng.randf_range(0.2, 0.32)
			for blade in range(11 - tussock):
				var way := _heading(2.4 * float(blade) + rng.randf_range(-0.4, 0.4))
				var length := tall * (1.0 if blade == 0 else rng.randf_range(0.6, 0.97))
				var tip := root + way * length * (0.15 if blade == 0 else rng.randf_range(0.25, 0.75)) + Vector3.UP * length
				var foot := root + way * 0.03
				var width := way.cross(Vector3.UP) * rng.randf_range(0.016, 0.028)
				var light := rng.randf_range(0.85, 1.2)
				shape.triangle(foot + width, foot - width, tip, (way + Vector3.UP * 0.6).normalized(),
					_tone(STRAW_COLOR, 0.6 * light, 0.0), _tone(STRAW_COLOR, 0.6 * light, 0.0), _tone(STRAW_COLOR, 1.15 * light, snow * 0.5))
	else:
		for bush in range(3):
			var spot := Vector3.ZERO if bush == 0 else _heading(2.6 * float(bush) + rng.randf_range(-0.3, 0.3)) * rng.randf_range(0.26, 0.32)
			var wide := 0.3 if bush == 0 else rng.randf_range(0.18, 0.22)
			var tall := 0.39 if bush == 0 else wide * rng.randf_range(1.0, 1.25)
			var foliage := HEATHER_COLOR.lerp(SHRUB_COLORS[1], rng.randf_range(0.2, 0.8))
			var twigs := 32 if bush == 0 else 23
			for twig in range(twigs):
				# From the root to a ragged dome, broad at the end where it is green
				var way := _heading(2.4 * float(twig) + rng.randf_range(-0.3, 0.3))
				var out := sqrt((float(twig) + 0.5) / float(twigs))
				var up := sqrt(1.0 - 0.8 * out * out)
				var length := 1.0 if twig == 0 else rng.randf_range(0.78, 1.0)
				var end := spot + (way * wide * out + Vector3.UP * tall * up) * length
				var width := way.cross(Vector3.UP) * wide * rng.randf_range(0.1, 0.18) + Vector3.UP * wide * rng.randf_range(-0.1, 0.1)
				var light := rng.randf_range(0.8, 1.25)
				var tips := _tone(foliage.lerp(HEATHER_COLOR, rng.randf()), 1.35 * light, snow * up)
				shape.triangle(spot + way * wide * 0.5 * out, end + width, end - width, (way * out + Vector3.UP * up).normalized(),
					_tone(foliage, 0.35, 0.0), tips, tips)
	return shape.to_mesh()


# =============================================================================
# ROCK
# =============================================================================

## A boulder, about 1 across, its base a little below y = 0. Styles (enum
## Boulder): 0 angular block, 1 tilted slab, 2 split in two with a gap, 3
## rounded, 4 one on top of another, 5 wedge, 6 tall fin, 7 low broad outcrop.
## `snow` 0 keeps it bare whatever the material says. `subdivisions` 0 leaves out
## the small breaks (the same boulder from far off), -1 broken edges and corners
## as well (in the distance), 2 adds more of them.
static func build_boulder(seed_value: int, style: int, snow: float, subdivisions: int = 1, palette: MountainPalette = null) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	var paint := RockPaint.new(palette, seed_value, snow, subdivisions)
	match clampi(style, 0, BOULDER_STYLES - 1):
		Boulder.BLOCK:
			_build_block(shape, rng, paint)
		Boulder.SLAB:
			_build_slab(shape, rng, paint)
		Boulder.SPLIT:
			_build_split(shape, rng, paint)
		Boulder.ROUNDED:
			_build_rounded(shape, rng, paint)
		Boulder.STACKED:
			_build_stacked(shape, rng, paint)
		Boulder.WEDGE:
			_build_wedge(shape, rng, paint)
		Boulder.FIN:
			_build_fin(shape, rng, paint)
		Boulder.OUTCROP:
			_build_outcrop(shape, rng, paint)
	return shape.to_mesh()


## How a block of rock is coloured. The small breaks and the colours are drawn
## from a stream of their own, so that leaving them out does not change the
## boulder's shape.
class RockPaint:
	var light := Color.WHITE
	var dark := Color.BLACK
	var lichen := Color.WHITE
	var rng := RandomNumberGenerator.new()
	## 0 = no snow ever comes to rest on it
	var snow := 1.0
	var detail := 1
	## Height over which it is darker towards the ground
	var foot := 0.3
	## Loose rock has weathered on all sides and is paler than the wall it fell
	## from, which also makes up for its faces being steeper than the slope
	var pale := 1.14
	## How far the colour pales towards the top (ice: it is snow up there)
	var firn := 0.0
	## Whether faces that look straight down are drawn
	var underside := true
	## A face looking this way is a fresh break in the shade of the other half
	var gap := Vector3.ZERO

	func _init(palette: MountainPalette, seed_value: int, snow_amount: float, level: int) -> void:
		if palette == null:
			palette = MountainPalette.new()
		light = palette.rock_light
		dark = palette.rock_dark
		lichen = palette.lichen
		rng.seed = seed_value + 7177
		snow = smoothstep(0.0, 0.3, snow_amount)
		detail = level


## A block roughly 2 * half in size with no two faces quite square to each
## other, some of its edges and corners broken off, except in the distance
static func _hew(rng: RandomNumberGenerator, paint: RockPaint, half: Vector3, askew: float, edges: int, corners: int) -> Block:
	# Generous, so that nothing of the box itself is left
	var block := Block.box(half * 2.2)
	for axis in range(3):
		for way in [-1.0, 1.0]:
			var direction := Vector3(rng.randf_range(-askew, askew), rng.randf_range(-askew, askew), rng.randf_range(-askew, askew))
			direction[axis] = way
			block.cut(Plane(direction.normalized(), half[axis] * rng.randf_range(0.9, 1.05)))
	for _e in range(edges):
		# Between two of the sides, or a side and the top
		var direction := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(0.0, 1.0), rng.randf_range(-1.0, 1.0))
		var skipped := rng.randi_range(0, 2)
		direction[skipped] = rng.randf_range(-0.25, 0.25)
		direction /= half
		var depth := rng.randf_range(0.12, 0.3) * minf(half.x, minf(half.y, half.z))
		if paint.detail >= 0:
			block.chip(direction, depth)
	for _c in range(corners):
		var corner := Vector3(-1.0 if rng.randf() < 0.5 else 1.0, 1.0 if rng.randf() < 0.75 else -0.6, -1.0 if rng.randf() < 0.5 else 1.0)
		corner = (corner + Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.5, 0.5), rng.randf_range(-0.5, 0.5))) / half
		var depth := rng.randf_range(0.2, 0.5) * minf(half.x, minf(half.y, half.z))
		if paint.detail >= 0:
			block.chip(corner, depth)
	return block


## Small breaks along the edges that only show from near by. `top` is the way a
## face looks that carries another block: it is left whole, or that block would
## hang in the air above it
static func _weather(block: Block, paint: RockPaint, breaks: int, depth: float, top := Vector3.ZERO) -> void:
	if paint.detail <= 0:
		return
	for _b in range(breaks * paint.detail):
		var direction := Vector3(paint.rng.randf_range(-1.0, 1.0), paint.rng.randf_range(-0.2, 1.0), paint.rng.randf_range(-1.0, 1.0))
		var reach := depth * paint.rng.randf_range(0.4, 1.0)
		if direction.normalized().dot(top) < 0.75:
			block.chip(direction, reach)


## Paint a block and add it to the shape
static func _add_rock(shape: Shape, block: Block, paint: RockPaint) -> void:
	# A corner on the rim of a ledge carries snow, whichever face it is drawn for:
	# one corner more, the next less, for the wind keeps the rim clear in places. A
	# block that is white from rim to rim cannot be told from the snow behind it
	var ledges := {}
	for f in range(block.faces.size()):
		var resting := smoothstep(0.35, 0.6, block.normals[f].y) * paint.snow
		if resting <= 0.0:
			continue
		for corner in block.faces[f]:
			ledges[corner] = maxf(float(ledges.get(corner, 0.0)), resting * _snow_kept(corner))
	var body := paint.rng.randf_range(0.6, 0.78)
	for f in range(block.faces.size()):
		var face := block.faces[f]
		var normal := block.normals[f]
		if normal.y < -0.85 and not paint.underside:
			continue
		var mix := clampf(body + paint.rng.randf_range(-0.25, 0.25) + 0.2 * normal.y, 0.0, 1.0)
		var color := paint.dark.lerp(paint.light, mix)
		if normal.y > -0.2 and paint.rng.randf() < 0.15:
			color = color.lerp(paint.lichen, paint.rng.randf_range(0.1, 0.25))
		var fresh := paint.gap != Vector3.ZERO and normal.dot(paint.gap) > 0.8
		var colors := PackedColorArray()
		for corner in face:
			colors.append(_rock_color(color, corner, float(ledges.get(corner, 0.0)), fresh, paint))
		var middle := _rough_middle(face, normal, paint)
		if middle == Vector3.INF:
			for i in range(1, face.size() - 1):
				shape.triangle(face[0], face[i], face[i + 1], normal, colors[0], colors[i], colors[i + 1])
			continue
		var resting := smoothstep(0.35, 0.6, normal.y) * paint.snow
		for i in range(face.size()):
			var next := (i + 1) % face.size()
			var shade := paint.rng.randf_range(0.93, 1.07)
			shape.facet(face[i], face[next], middle, normal, _tone(colors[i], shade, colors[i].a), _tone(colors[next], shade, colors[next].a),
				_rock_color(color * shade, middle, resting, fresh, paint))


## The share of its snow that a corner on the rim of a ledge keeps, as good as
## random and the same for one and the same corner
static func _snow_kept(corner: Vector3) -> float:
	var roll := sin(corner.x * 91.7 + corner.y * 57.3 + corner.z * 131.9) * 437.585
	return lerpf(RIM_SNOW, 1.0, roll - floorf(roll))


## The colour of a corner: darker towards the ground, and deep in a crack
static func _rock_color(color: Color, corner: Vector3, resting: float, fresh: bool, paint: RockPaint) -> Color:
	var light := lerpf(0.74, 1.08, smoothstep(-0.05, paint.foot, corner.y))
	if fresh:
		light *= lerpf(0.45, 0.85, smoothstep(0.0, 0.6, corner.y))
	else:
		color = color.lerp(SNOW_COLOR, paint.firn * smoothstep(0.35, 1.0, corner.y))
	return _tone(color, light * paint.pale, resting)


## No broken face is quite flat: a point somewhere in the middle of a large one,
## a little proud of it or hollow, or INF where the face is to stay as it is:
## small ones, and the one it lies on
static func _rough_middle(face: PackedVector3Array, normal: Vector3, paint: RockPaint) -> Vector3:
	if paint.detail <= 0 or face.size() < 4 or normal.y < -0.85:
		return Vector3.INF
	var middle := Vector3.ZERO
	var total := 0.0
	for corner in face:
		var weight := paint.rng.randf_range(0.4, 1.6)
		middle += corner * weight
		total += weight
	middle /= total
	var nearest := INF
	for i in range(face.size()):
		nearest = minf(nearest, middle.distance_to(Geometry3D.get_closest_point_to_segment(middle, face[i], face[(i + 1) % face.size()])))
	if nearest < 0.09:
		return Vector3.INF
	return middle + normal * nearest * paint.rng.randf_range(-0.16, 0.24)


## Nothing hangs below the level the boulder is sunk to
static func _bed_down(block: Block, depth: float) -> void:
	block.cut(Plane(Vector3.DOWN, depth))


## Three pieces of one block: a bed below, and the one above it cracked across,
## one part of it broken off lower than the other
static func _build_block(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var block := _hew(rng, paint, Vector3(0.44, 0.42, 0.39), 0.15, 2, 2)
	var turn := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) * Basis(Vector3.RIGHT, rng.randf_range(0.08, 0.18))
	var bed := Vector3(rng.randf_range(-0.12, 0.12), 1.0, rng.randf_range(-0.12, 0.12)).normalized()
	var bed_height := rng.randf_range(-0.1, 0.02)
	var crack := Vector3(1.0, rng.randf_range(-0.2, 0.2), rng.randf_range(-0.6, 0.6)).normalized()
	var crack_at := rng.randf_range(-0.12, 0.12)
	var pieces: Array[Block] = []
	for i in range(3):
		var piece := block.copy()
		if i == 0:
			piece.cut(Plane(bed, bed_height))
		else:
			var way := 1.0 if i == 1 else -1.0
			piece.cut(Plane(-bed, -bed_height))
			piece.cut(Plane(crack * way, crack_at * way))
			piece.chip(Vector3(way * 0.25, 1.0, 0.2), 0.03 if i == 1 else rng.randf_range(0.14, 0.24))
			piece.chip(crack * way + _heading(rng.randf_range(0.0, TAU)) * 0.5, rng.randf_range(0.03, 0.09))
		pieces.append(piece)
	for i in range(3):
		var piece := pieces[i]
		_weather(piece, paint, 2, 0.055, bed if i == 0 else Vector3.ZERO)
		piece.place(Transform3D(turn, Vector3(0.0, 0.3, 0.0)))
		_bed_down(piece, 0.07)
		_add_rock(shape, piece, paint)


## A plate leaning on a stone
static func _build_slab(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var tilt := rng.randf_range(0.42, 0.56)
	var slab := _hew(rng, paint, Vector3(0.56, 0.1, 0.4), 0.1, 2, 2)
	slab.chip(Vector3(1.0, 0.0, rng.randf_range(-0.9, 0.9)), 0.12)
	slab.chip(Vector3(-0.8, 0.0, rng.randf_range(-0.9, 0.9)), 0.12)
	_weather(slab, paint, 3, 0.05)
	slab.place(Transform3D(Basis(Vector3.BACK, tilt), Vector3(0.0, 0.26, 0.0)))
	_bed_down(slab, 0.06)
	_add_rock(shape, slab, paint)
	var prop := _hew(rng, paint, Vector3(0.17, 0.22, 0.24), 0.2, 2, 1)
	prop.place(Transform3D(Basis(Vector3.UP, rng.randf_range(-0.5, 0.5)), Vector3(0.3, 0.1, rng.randf_range(-0.06, 0.06))))
	_bed_down(prop, 0.06)
	_add_rock(shape, prop, paint)


## One boulder that frost has burst, its halves leaning apart
static func _build_split(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var block := _hew(rng, paint, Vector3(0.48, 0.42, 0.42), 0.2, 4, 3)
	var across := Vector3(1.0, 0.0, rng.randf_range(-0.35, 0.35)).normalized()
	var offset := rng.randf_range(-0.1, 0.06)
	for way in [-1.0, 1.0]:
		var half := block.copy()
		half.cut(Plane(across * way, offset * way))
		_weather(half, paint, 2, 0.06)
		var lean := Basis(across.cross(Vector3.UP), way * -rng.randf_range(0.07, 0.13))
		# One half has settled deeper than the other
		half.place(Transform3D(lean, across * -way * 0.07 + Vector3(0.0, 0.31 - 0.14 * maxf(way, 0.0), 0.0)))
		_bed_down(half, 0.07)
		paint.gap = across * way
		_add_rock(shape, half, paint)
	paint.gap = Vector3.ZERO


## Carried here by a glacier and worn round on the way
static func _build_rounded(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var half := Vector3(0.52, rng.randf_range(0.36, 0.42), 0.46)
	var block := Block.box(half * 1.2)
	var count := 18
	for i in range(count):
		# Evenly over the sphere, a golden angle apart, then shaken
		var y := 1.0 - 2.0 * (float(i) + 0.5) / float(count)
		var direction := _heading(2.39996 * float(i)) * sqrt(1.0 - y * y) + Vector3.UP * y
		direction = (direction + Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2))).normalized()
		var normal := (direction / half).normalized()
		var at := normal.dot(direction * half) * rng.randf_range(0.93, 1.04)
		# With half the faces it would stand out further between them
		if paint.detail >= 0:
			block.cut(Plane(normal, at))
		elif i % 2 == 0:
			block.cut(Plane(normal, at * 0.92))
	_weather(block, paint, 8, 0.035)
	block.place(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)) * Basis(Vector3.RIGHT, 0.12), Vector3(0.0, 0.3, 0.0)))
	_bed_down(block, 0.07)
	_add_rock(shape, block, paint)


## A smaller block left on top of a broad one
static func _build_stacked(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var lower := _hew(rng, paint, Vector3(0.5, 0.24, 0.42), 0.22, 4, 2)
	_weather(lower, paint, 3, 0.05, Vector3.UP)
	lower.place(Transform3D(Basis(Vector3.BACK, rng.randf_range(-0.08, 0.08)), Vector3(0.0, 0.15, 0.0)))
	_bed_down(lower, 0.07)
	_add_rock(shape, lower, paint)
	var upper := _hew(rng, paint, Vector3(0.31, 0.2, 0.27), 0.18, 3, 2)
	_weather(upper, paint, 3, 0.045)
	upper.place(Transform3D(Basis(Vector3.UP, rng.randf_range(0.3, 1.2)) * Basis(Vector3.BACK, rng.randf_range(0.08, 0.18)), Vector3(rng.randf_range(-0.04, 0.06), 0.53, rng.randf_range(-0.05, 0.05))))
	paint.foot = 0.1
	_add_rock(shape, upper, paint)
	paint.foot = 0.3


## Steep on one side, a ramp on the other
static func _build_wedge(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var block := _hew(rng, paint, Vector3(0.52, 0.4, 0.36), 0.12, 1, 1)
	block.cut(Plane(Vector3(-rng.randf_range(0.6, 0.75), 1.0, rng.randf_range(-0.2, 0.2)).normalized(), 0.08))
	block.chip(Vector3(1.0, 0.6, rng.randf_range(-0.5, 0.5)), 0.06)
	_weather(block, paint, 4, 0.06)
	block.place(Transform3D(Basis(), Vector3(0.0, 0.3, 0.0)))
	_bed_down(block, 0.07)
	_add_rock(shape, block, paint)


## Upright plates side by side, each broken off at its own height
static func _build_fin(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var lean := Basis(Vector3.RIGHT, rng.randf_range(0.08, 0.16))
	var heights := [rng.randf_range(0.55, 0.68), 0.98, rng.randf_range(0.7, 0.84)]
	for i in range(3):
		var tall: float = heights[i]
		var plate := _hew(rng, paint, Vector3(rng.randf_range(0.36, 0.44), tall * 0.5 + 0.06, 0.085), 0.07, 0, 0)
		var way := -1.0 if rng.randf() < 0.5 else 1.0
		plate.chip(Vector3(way * 0.9, 1.0, 0.0), 0.2)
		if paint.detail >= 0:
			plate.chip(Vector3(-way * 1.4, 0.8, 0.0), 0.1)
		_weather(plate, paint, 2, 0.05)
		plate.place(Transform3D(lean, Vector3(rng.randf_range(-0.05, 0.05), tall * 0.5 - 0.04, (float(i) - 1.0) * 0.15)))
		_bed_down(plate, 0.07)
		_add_rock(shape, plate, paint)


## Bedrock that shows through: beds stepping back one over another
static func _build_outcrop(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint) -> void:
	var dip := Basis(Vector3.BACK, rng.randf_range(0.12, 0.2))
	var set_back := 0.0
	for i in range(3):
		var bed := _hew(rng, paint, Vector3(0.56 - 0.1 * float(i), 0.075, 0.42 - 0.07 * float(i)), 0.06, 0, 0)
		for _s in range(2):
			var direction := _heading(rng.randf_range(0.0, TAU))
			var depth := rng.randf_range(0.05, 0.14)
			if paint.detail >= 0:
				bed.chip(direction, depth)
		_weather(bed, paint, 2, 0.04, Vector3.UP if i < 2 else Vector3.ZERO)
		bed.place(Transform3D(dip * Basis(Vector3.UP, rng.randf_range(-0.12, 0.12)), Vector3(set_back, 0.02 + 0.135 * float(i), rng.randf_range(-0.03, 0.03))))
		_bed_down(bed, 0.07)
		_add_rock(shape, bed, paint)
		set_back += rng.randf_range(0.02, 0.07)


## A handful of stones, about 1 across. Styles: 0 broken stones of all sizes, 1
## flat shards, 2 a little heap of even ones, 3 one big stone with chips round it
static func build_rock(seed_value: int, style: int, snow: float, palette: MountainPalette = null) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	var paint := RockPaint.new(palette, seed_value, snow, 0)
	paint.foot = 0.12
	# Thousands of them lie about, each on its underside
	paint.underside = false
	# The wind keeps such small things half bare. Under a full cap only slivers of
	# their sides would be seen on snow
	paint.snow *= 0.65
	style = clampi(style, 0, ROCK_STYLES - 1)
	var stones := 5
	for i in range(stones):
		var size := lerpf(0.2, 0.07, sqrt(float(i) / float(stones - 1))) * rng.randf_range(0.9, 1.1)
		var half := Vector3(size, size * 0.72, size * 0.82)
		var cuts := 3 if i == 0 else i % 2
		match style:
			1:
				half = Vector3(size * 1.25, size * 0.2, size * 0.95)
			2:
				size = 0.155 * rng.randf_range(0.9, 1.1)
				half = Vector3(size, size * 0.74, size * 0.92)
				cuts = 1 + i % 2
			3:
				size = 0.3 if i == 0 else size * 0.7
				half = Vector3(size, size * 0.72, size * 0.85)
				cuts += 1 if i == 0 else 0
		var stone := _hew(rng, paint, half, 0.12 if style == 1 else 0.3, 0, 0)
		for _c in range(cuts):
			var break_off := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.2, 1.0), rng.randf_range(-1.0, 1.0)) / half
			stone.chip(break_off, minf(half.x, half.y) * rng.randf_range(0.3, 0.7))
		# The big one in the middle, the others round it, each on its own side
		var away := 0.05 if i == 0 else (rng.randf_range(0.24, 0.4) if style != 3 else rng.randf_range(0.32, 0.42))
		var spot := _heading(2.4 * float(i) + rng.randf_range(-0.3, 0.3)) * away
		if style == 2:
			# Four in a ring and the last one on top of them
			spot = _heading(0.25 * TAU * float(i) + rng.randf_range(-0.2, 0.2)) * rng.randf_range(0.17, 0.27)
			if i == stones - 1:
				spot = Vector3(0.0, size * 0.95, 0.0)
				paint.underside = true
		var turn := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) * Basis(Vector3.RIGHT, rng.randf_range(-0.35, 0.35) * (0.4 if style == 1 else 1.0))
		stone.place(Transform3D(turn, spot + Vector3(0.0, half.y * 0.55, 0.0)))
		_bed_down(stone, 0.1)
		_add_rock(shape, stone, paint)
	return shape.to_mesh()


# =============================================================================
# ICE
# =============================================================================

## A leaning block of glacier ice, 1 tall, its base a little below y = 0.
## Styles: 0 a tower split from top to bottom, 1 a jam of broken blocks, 2 a
## sharp fin with a slice of it about to slide off
static func build_serac(seed_value: int, style: int) -> ArrayMesh:
	var rng := _rng(seed_value)
	var shape := Shape.new()
	var paint := RockPaint.new(null, seed_value, 1.0, 1)
	paint.light = ICE_LIGHT
	paint.dark = ICE_DEEP
	paint.lichen = ICE_LIGHT
	paint.foot = 0.4
	paint.firn = 0.7
	paint.pale = 1.0
	match clampi(style, 0, SERAC_STYLES - 1):
		0:
			var tower := _hew(rng, paint, Vector3(0.3, 0.56, 0.26), 0.14, 3, 2)
			_add_ice(shape, rng, paint, tower, Vector3(0.0, 0.46, 0.0), Vector3(0.22, 0.0, 0.08), Vector3(1.0, 0.25, 0.3))
		1:
			for i in range(4):
				var tall: float = [1.0, 0.74, 0.5, 0.32][i]
				var piece := _hew(rng, paint, Vector3(tall * 0.2 + 0.06, tall * 0.5 + 0.04, tall * 0.17 + 0.06), 0.18, 2 if i < 2 else 1, 1)
				piece.place(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)), Vector3.ZERO))
				var spot := _heading(2.1 * float(i) + rng.randf_range(-0.3, 0.3)) * (0.0 if i == 0 else 0.3)
				var lean := _heading(rng.randf_range(0.0, TAU)) * rng.randf_range(0.15, 0.3)
				_add_ice(shape, rng, paint, piece, spot + Vector3(0.0, tall * 0.5 - 0.04, 0.0), lean, Vector3.ZERO)
		2:
			var fin := _hew(rng, paint, Vector3(0.42, 0.56, 0.16), 0.14, 1, 2)
			fin.chip(Vector3(0.8, 1.0, 0.0), 0.3)
			_add_ice(shape, rng, paint, fin, Vector3(0.0, 0.46, 0.0), Vector3(0.1, 0.0, 0.25), Vector3(0.5, 1.0, 0.1))
	# However it broke, the highest corner is at 1
	var top := 0.0
	for corner in shape.vertices:
		top = maxf(top, corner.y)
	for i in range(shape.vertices.size()):
		shape.vertices[i].y /= top
	shape.renew_normals()
	return shape.to_mesh()


## A block of ice set up at a spot, `lean` how far its top hangs over, split
## across `crack` unless that is zero: upright, there is a gap between the halves;
## lying, the upper half has slid a little way down on the lower one
static func _add_ice(shape: Shape, rng: RandomNumberGenerator, paint: RockPaint, block: Block, spot: Vector3, lean: Vector3, crack: Vector3) -> void:
	var across := crack.normalized()
	var lying := across.y > 0.5
	var downhill := (across * across.y - Vector3.UP).normalized() if lying else Vector3.ZERO
	for way: float in ([-1.0, 1.0] if crack != Vector3.ZERO else [0.0]):
		var part := block.copy()
		if way != 0.0:
			part.cut(Plane(across * way, 0.004 if lying else rng.randf_range(-0.02, 0.0)))
			_weather(part, paint, 3, 0.07, across if lying and way > 0.0 else Vector3.ZERO)
		else:
			_weather(part, paint, 1, 0.07)
		part.place(Transform3D(Basis(Vector3(1, 0, 0), Vector3(lean.x, 1, lean.z), Vector3(0, 0, 1)), spot - (Vector3.ZERO if lying else across * way * 0.014)))
		if lying and way < 0.0:
			part.place(Transform3D(Basis(), downhill * rng.randf_range(0.04, 0.07)))
		_bed_down(part, 0.07)
		paint.gap = across * way
		_add_rock(shape, part, paint)
		# The lower half has the other one lying on it
		if not (lying and way > 0.0):
			_add_snow_cap(shape, rng, part, 5 if way != 0.0 else 3)
	paint.gap = Vector3.ZERO


## A pillow of old snow on top of a block, a little wider than what carries it
static func _add_snow_cap(shape: Shape, rng: RandomNumberGenerator, block: Block, chips: int) -> void:
	var peak := Vector3.DOWN
	for face in block.faces:
		for corner in face:
			if corner.y > peak.y:
				peak = corner
	if peak.y < 0.55:
		return
	var cap := block.copy()
	var under := Vector3(rng.randf_range(-0.13, 0.13), -1.0, rng.randf_range(-0.13, 0.13)).normalized()
	cap.cut(Plane(under, peak + Vector3.DOWN * 0.08))
	var middle := (Vector3(cap.reach(Vector3.RIGHT) - cap.reach(Vector3.LEFT), 0.0, cap.reach(Vector3.BACK) - cap.reach(Vector3.FORWARD))) * 0.5
	middle.y = peak.y - 0.08
	var swell := Transform3D(Basis.from_scale(Vector3(1.09, 1.5, 1.09)), Vector3.ZERO)
	cap.place(Transform3D(Basis(), middle) * swell * Transform3D(Basis(), -middle))
	for _c in range(chips):
		cap.chip(_heading(rng.randf_range(0.0, TAU)) + Vector3.UP * rng.randf_range(0.5, 1.4), rng.randf_range(0.015, 0.04))
	for f in range(cap.faces.size()):
		var face := cap.faces[f]
		var color := _tone(SNOW_COLOR, 1.0 if cap.normals[f].y > -0.2 else 0.7, 1.0)
		for i in range(1, face.size() - 1):
			shape.triangle(face[0], face[i], face[i + 1], cap.normals[f], color, color, color)


# =============================================================================
# MATERIALS
# =============================================================================

static var _grain: ImageTexture = null


## For trees, shrubs, snags, logs and tufts: one per mountain, the wind set on
## it as wind_strength (0..1) and wind_direction (a unit vector, x and z)
static func foliage_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = FOLIAGE_SHADER
	material.set_shader_parameter("grain_texture", _grain_texture())
	return material


## For boulders and stones: one per mountain. `snow` 0..1 is how much lies on
## whatever faces up.
static func rock_material(palette: MountainPalette, snow: float) -> ShaderMaterial:
	if palette == null:
		palette = MountainPalette.new()
	var material := ShaderMaterial.new()
	material.shader = ROCK_SHADER
	material.set_shader_parameter("grain_texture", _grain_texture())
	material.set_shader_parameter("snow", clampf(snow, 0.0, 1.0))
	material.set_shader_parameter("crack_color", palette.rock_dark.darkened(0.45))
	material.set_shader_parameter("lichen_color", palette.lichen)
	return material


## For seracs: the same shader, smooth, wet and lit from within
static func ice_material() -> Material:
	var material := ShaderMaterial.new()
	material.shader = ROCK_SHADER
	material.set_shader_parameter("grain_texture", _grain_texture())
	material.set_shader_parameter("snow", 1.0)
	material.set_shader_parameter("grain_metres", 3.0)
	material.set_shader_parameter("grain_contrast", 0.3)
	material.set_shader_parameter("relief", 0.8)
	material.set_shader_parameter("crack_color", Color(0.7, 0.8, 0.85))
	material.set_shader_parameter("crack_amount", 0.35)
	material.set_shader_parameter("lichen_amount", 0.0)
	material.set_shader_parameter("damp", 0.1)
	material.set_shader_parameter("roughness_value", 0.35)
	material.set_shader_parameter("specular_value", 0.5)
	material.set_shader_parameter("translucence", Vector3(0.05, 0.16, 0.24))
	material.set_shader_parameter("glow", Vector3(0.004, 0.018, 0.032))
	return material


## The noise all three share, made on first use: slope (red, green), tone (blue)
## and the plates rock is cracked into (alpha), repeating without a seam. Every
## plate has a tone of its own, from PLATE_DARKEST to 1; in the cracks between
## them, which open only here and there, alpha drops to 0.
static func _grain_texture() -> ImageTexture:
	if _grain != null:
		return _grain
	var tone := _noise_bytes(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.045, 4, 5407)
	var gaps := _noise_bytes(FastNoiseLite.TYPE_CELLULAR, 0.03, 1, 911)
	var plates := _noise_bytes(FastNoiseLite.TYPE_CELLULAR, 0.03, 1, 911, FastNoiseLite.RETURN_CELL_VALUE)
	var where := _noise_bytes(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.02, 2, 77)
	var count := GRAIN_SIZE * GRAIN_SIZE
	var height := PackedByteArray()
	height.resize(count)
	var plate := PackedByteArray()
	plate.resize(count)
	for i in range(count):
		# Thin lines between the plates, here and there: round every plate they would
		# make a wall of masonry
		var line := clampi((24 - gaps[i]) * 16, 0, 255)
		line = line * clampi((where[i] - 115) * 5, 0, 255) / 255
		plate[i] = int(lerpf(PLATE_DARKEST * 255.0, 255.0, float(plates[i]) / 255.0)) * (255 - line) / 255
		height[i] = clampi(tone[i] - line / 3, 0, 255)
	var relief := Image.create_from_data(GRAIN_SIZE, GRAIN_SIZE, false, Image.FORMAT_L8, height)
	relief.bump_map_to_normal_map(5.0)
	relief.convert(Image.FORMAT_RGBA8)
	var pixels := relief.get_data()
	for i in range(count):
		pixels[i * 4 + 2] = tone[i]
		pixels[i * 4 + 3] = plate[i]
	var picture := Image.create_from_data(GRAIN_SIZE, GRAIN_SIZE, false, Image.FORMAT_RGBA8, pixels)
	picture.generate_mipmaps()
	_grain = ImageTexture.create_from_image(picture)
	return _grain


static func _noise_bytes(
	type: FastNoiseLite.NoiseType, frequency: float, octaves: int, seed_value: int,
	cells: FastNoiseLite.CellularReturnType = FastNoiseLite.RETURN_DISTANCE2_SUB
) -> PackedByteArray:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = type
	noise.frequency = frequency
	noise.fractal_octaves = octaves
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	noise.cellular_return_type = cells
	# Where the ends are joined smooth noise is blended over a tenth of the picture.
	# Plates would only be smeared by that: they end there at a straight joint
	var skirt := 0.1 if type != FastNoiseLite.TYPE_CELLULAR else 0.02
	return noise.get_seamless_image(GRAIN_SIZE, GRAIN_SIZE, false, false, skirt).get_data()
