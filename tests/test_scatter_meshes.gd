extends SceneTree
## Headless checks for the models of ScatterMeshes: that each one keeps to its
## frame and its share of triangles, that faces look outwards and solids are
## closed, that nothing floats, where snow comes to rest, that far versions look
## like the near ones, that styles differ and seeds repeat, that rock takes the
## mountain's colours, that the materials have what the game sets on them, and
## that the noise they share holds plates of rock with cracks between them.
## Everything is run over several seeds, since each seed is another shape.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter_meshes.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() (see smoke_goal.gd).

## With the last two the lower part of a block of Storm Peak's and that of an ice
## fin would break where they carry the upper one, were they allowed to
const SEEDS: Array[int] = [1, 77, 4242, 90001, 182138, 538493, 2942699090, 506829]

## Kind -> number of styles, smallest and largest corner of the box a mesh has
## to stay in, and the most triangles it may have
const KINDS := {
	"conifer": {"styles": 6, "low": Vector3(-0.45, -0.002, -0.375), "high": Vector3(0.45, 1.001, 0.375), "triangles": 220},
	"conifer_far": {"styles": 6, "low": Vector3(-0.45, -0.002, -0.375), "high": Vector3(0.45, 1.001, 0.375), "triangles": 16},
	"conifer_distant": {"styles": 6, "low": Vector3(-0.45, -0.002, -0.375), "high": Vector3(0.45, 1.001, 0.375), "triangles": 11},
	"shrub_far": {"styles": 3, "low": Vector3(-1.2, -0.002, -1.0), "high": Vector3(1.2, 1.001, 1.0), "triangles": 24},
	"snag_far": {"styles": 1, "low": Vector3(-0.35, -0.02, -0.35), "high": Vector3(0.35, 1.001, 0.35), "triangles": 36},
	"shrub": {"styles": 3, "low": Vector3(-1.2, -0.002, -1.0), "high": Vector3(1.2, 1.001, 1.0), "triangles": 150},
	"snag": {"styles": 1, "low": Vector3(-0.35, -0.02, -0.35), "high": Vector3(0.35, 1.001, 0.35), "triangles": 150},
	"boulder": {"styles": 8, "low": Vector3(-0.78, -0.1, -0.78), "high": Vector3(0.78, 1.1, 0.78), "triangles": 150},
	"boulder_far": {"styles": 8, "low": Vector3(-0.78, -0.1, -0.78), "high": Vector3(0.78, 1.1, 0.78), "triangles": 90},
	"boulder_distant": {"styles": 8, "low": Vector3(-0.86, -0.1, -0.86), "high": Vector3(0.86, 1.2, 0.86), "triangles": 60},
	"rock": {"styles": 4, "low": Vector3(-0.65, -0.12, -0.65), "high": Vector3(0.65, 0.6, 0.65), "triangles": 100},
	"serac": {"styles": 3, "low": Vector3(-0.75, -0.1, -0.75), "high": Vector3(0.75, 1.001, 0.75), "triangles": 250},
	"log": {"styles": 1, "low": Vector3(-0.501, -0.02, -0.25), "high": Vector3(0.501, 0.3, 0.25), "triangles": 160},
	"tuft": {"styles": 2, "low": Vector3(-0.6, -0.002, -0.6), "high": Vector3(0.6, 0.45, 0.6), "triangles": 80},
}
const SOLIDS: Array[String] = ["boulder", "boulder_far", "boulder_distant", "serac"]
## Boughs that hang over one another like roof tiles need not touch
const SHEETS: Array[String] = ["conifer", "conifer_far", "conifer_distant", "shrub", "shrub_far", "tuft"]
## Leaves are lit as if they stood upright, whatever their own slope
const BLADES: Array[String] = ["tuft"]
const PLANTS: Array[String] = ["conifer", "conifer_far", "conifer_distant", "shrub", "shrub_far", "log", "tuft"]

const MOUNTAINS: Array[String] = ["storm_peak", "the_couloir", "knife_edge", "north_face", "long_way_down"]

## Grid a silhouette is drawn on: cells across (-0.6..0.6) and up (0..1.2)
const GRID := 60

var _meshes: GDScript
var _palettes: GDScript
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_meshes = load("res://src/systems/terrain/scatter_meshes.gd")
	_palettes = load("res://src/systems/terrain/mountain_palette.gd")
	if _meshes == null or _palettes == null:
		_expect(false, "the scripts load")
		_finish()
		return
	_check_contract()
	_check_shapes()
	_check_beds()
	_check_natures()
	_check_snow()
	_check_far_conifers()
	_check_far_boulders()
	_check_styles()
	_check_determinism()
	_check_palette()
	_check_materials()
	_check_grain()
	_check_time()
	_finish()


# =============================================================================
# THE CONTRACT WITH THE PLACEMENT
# =============================================================================

func _check_contract() -> void:
	_expect(_meshes.CONIFER_STYLES == 6 and _meshes.SHRUB_STYLES == 3 and _meshes.BOULDER_STYLES == 8
		and _meshes.ROCK_STYLES == 4 and _meshes.SERAC_STYLES == 3 and _meshes.TUFT_STYLES == 2,
		"there are 6 conifers, 3 shrubs, 8 boulders, 4 handfuls of stones, 3 seracs and 2 tufts")
	var short_calls: Array[ArrayMesh] = [
		_meshes.build_conifer(5, 0, 0.5), _meshes.build_boulder(5, 0, 0.5), _meshes.build_rock(5, 0, 0.5)]
	var full_calls: Array[ArrayMesh] = [
		_meshes.build_conifer(5, 0, 0.5, 1), _meshes.build_boulder(5, 0, 0.5, 1, null), _meshes.build_rock(5, 0, 0.5, null)]
	var same := true
	for i in range(short_calls.size()):
		same = same and _fingerprint(short_calls[i]) == _fingerprint(full_calls[i])
	_expect(same, "detail, subdivisions and palette can be left out")
	_expect(_triangles(_meshes.build_conifer(5, 99, 0.5)) > 0 and _triangles(_meshes.build_conifer(5, -1, 0.5)) > 0
		and _triangles(_meshes.build_boulder(5, 99, 0.5)) > 0 and _triangles(_meshes.build_serac(5, 99)) > 0
		and _triangles(_meshes.build_rock(5, 99, 0.5)) > 0 and _triangles(_meshes.build_shrub(5, 99, 0.5)) > 0,
		"a style that does not exist gives one that does")


# =============================================================================
# SHAPE
# =============================================================================

func _check_shapes() -> void:
	for kind: String in KINDS:
		var limits: Dictionary = KINDS[kind]
		var out_of_frame := ""
		var too_heavy := ""
		var faulty := ""
		var open := ""
		var floating := ""
		var most := 0
		for style in range(int(limits["styles"])):
			for seed_value in SEEDS:
				var name := "style %d seed %d" % [style, seed_value]
				var mesh := _build(kind, seed_value, style, 0.6)
				if mesh.get_surface_count() != 1:
					faulty = name + " has not one surface"
					continue
				var arrays := mesh.surface_get_arrays(0)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var box := mesh.get_aabb()
				if not _inside(box, limits["low"], limits["high"]) or not _fills_frame(kind, box):
					out_of_frame = "%s: %s" % [name, box]
				most = maxi(most, vertices.size() / 3)
				if vertices.size() / 3 > int(limits["triangles"]):
					too_heavy = name
				var fault := _face_fault(arrays, kind)
				if fault != "":
					faulty = "%s: %s" % [name, fault]
				if kind in SOLIDS:
					fault = _solid_fault(vertices)
				elif kind == "rock":
					fault = _stone_fault(vertices)
				else:
					fault = ""
				if fault != "":
					open = "%s: %s" % [name, fault]
				if _floats(vertices, kind) or (kind == "conifer" and _off_the_trunk(arrays)):
					floating = name
		_expect(out_of_frame == "", "%s: keeps to its frame %s" % [kind, out_of_frame])
		_expect(too_heavy == "", "%s: %d triangles at most, %d allowed %s" % [kind, most, limits["triangles"], too_heavy])
		_expect(faulty == "", "%s: faces have flat unit normals on the side they are drawn on, and sound colours %s" % [kind, faulty])
		if kind in SOLIDS:
			_expect(open == "", "%s: every block is closed and right side out %s" % [kind, open])
		elif kind == "rock":
			_expect(open == "", "%s: stones are open underneath and nowhere else %s" % [kind, open])
		_expect(floating == "", "%s: all of it hangs together or stands on the ground %s" % [kind, floating])


func _inside(box: AABB, low: Vector3, high: Vector3) -> bool:
	return box.position.x >= low.x and box.position.y >= low.y and box.position.z >= low.z \
		and box.end.x <= high.x and box.end.y <= high.y and box.end.z <= high.z


## The frame is only of use if the mesh reaches its edges, too: the size of an
## instance is the size of the thing
func _fills_frame(kind: String, box: AABB) -> bool:
	match kind:
		"conifer", "conifer_far", "conifer_distant":
			return box.end.y > 0.999 and box.position.y < 0.002 and maxf(box.size.x, box.size.z) < 0.75 and minf(box.size.x, box.size.z) > 0.15
		"shrub", "shrub_far":
			return box.end.y > 0.999 and box.position.y < 0.05 and box.size.x > 1.0 and box.size.z > 0.9
		"snag", "snag_far":
			return box.end.y > 0.999 and box.position.y < 0.002
		"boulder", "boulder_far", "boulder_distant":
			return box.position.y < -0.03 and maxf(box.size.x, box.size.z) > 0.75
		"rock":
			return box.position.y < -0.005 and maxf(box.size.x, box.size.z) > 0.7
		"serac":
			return box.end.y > 0.999 and box.position.y < -0.03 and maxf(box.size.x, box.size.z) > 0.7
		"log":
			return absf(box.size.x - 1.0) < 0.002 and box.position.y < 0.002
		"tuft":
			return box.position.y < 0.05 and box.size.y > 0.3 and maxf(box.size.x, box.size.z) > 0.6
	return true


## What is wrong with the first bad face, or ""
func _face_fault(arrays: Array, kind: String) -> String:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	if vertices.is_empty() or vertices.size() % 3 != 0 or normals.size() != vertices.size() or colors.size() != vertices.size():
		return "arrays do not match"
	for i in range(0, vertices.size(), 3):
		var cross := (vertices[i + 2] - vertices[i]).cross(vertices[i + 1] - vertices[i])
		if not cross.is_finite() or cross.length() < 0.00000001:
			return "face %d has no area" % (i / 3)
		if absf(normals[i].length() - 1.0) > 0.01:
			return "normal of face %d is not of unit length" % (i / 3)
		if normals[i] != normals[i + 1] or normals[i] != normals[i + 2]:
			return "face %d is not flat shaded" % (i / 3)
		# Front faces wind clockwise
		var agrees := cross.normalized().dot(normals[i])
		if kind not in BLADES and agrees < 0.9999:
			return "normal of face %d is off by %.1f degrees" % [i / 3, rad_to_deg(acos(clampf(agrees, -1.0, 1.0)))]
		for corner in range(i, i + 3):
			var color := colors[corner]
			for channel in range(4):
				if not (color[channel] >= 0.0 and color[channel] <= 1.0):
					return "colour of face %d is out of range: %s" % [i / 3, color]
	return ""


## A solid is closed when each edge is walked once each way, and right side out
## when its volume is positive
func _solid_fault(vertices: PackedVector3Array) -> String:
	var open := _open_edges(vertices)
	if open > 0:
		return "%d open edges" % open
	for part in _parts(vertices):
		var volume := 0.0
		for i: int in part:
			volume += vertices[i].dot(vertices[i + 2].cross(vertices[i + 1])) / 6.0
		if volume < 0.00001:
			return "a block with a volume of %f" % volume
	return ""


## A stone without its underside: seen from below its faces do not add up, and
## only from below
func _stone_fault(vertices: PackedVector3Array) -> String:
	for part in _parts(vertices):
		var missing := Vector3.ZERO
		for i: int in part:
			missing -= (vertices[i + 2] - vertices[i]).cross(vertices[i + 1] - vertices[i]) * 0.5
		if missing.length() > 0.00001 and missing.normalized().y > -0.85:
			return "a hole facing %s" % missing.normalized()
	return ""


func _open_edges(vertices: PackedVector3Array) -> int:
	var walked := {}
	for i in range(0, vertices.size(), 3):
		for corner in range(3):
			var from := vertices[i + corner]
			var to := vertices[i + (corner + 1) % 3]
			if walked.get([to, from], 0) > 0:
				walked[[to, from]] -= 1
			else:
				walked[[from, to]] = int(walked.get([from, to], 0)) + 1
	var open := 0
	for edge in walked:
		open += int(walked[edge])
	return open


## First corners of the triangles that hang together by shared corners
func _parts(vertices: PackedVector3Array) -> Array[Array]:
	var owner := {}
	var parts := {}
	for i in range(0, vertices.size(), 3):
		var joined := {}
		for corner in range(3):
			if owner.has(vertices[i + corner]):
				joined[owner[vertices[i + corner]]] = true
		var home: int = i
		if not joined.is_empty():
			home = joined.keys()[0]
		if not parts.has(home):
			parts[home] = []
		for other: int in joined:
			if other != home:
				for triangle: int in parts[other]:
					parts[home].append(triangle)
					for corner in range(3):
						owner[vertices[triangle + corner]] = home
				parts.erase(other)
		parts[home].append(i)
		for corner in range(3):
			owner[vertices[i + corner]] = home
	var found: Array[Array] = []
	found.assign(parts.values())
	return found


## Whether a part neither stands on the ground nor touches one that does
func _floats(vertices: PackedVector3Array, kind: String) -> bool:
	var ground := 0.03 if not kind.begins_with("shrub") else 0.08
	var loose: Array[Array] = []
	var held: Array[Array] = []
	for part in _parts(vertices):
		if _box_of(vertices, part).position.y < ground:
			held.append(part)
		else:
			loose.append(part)
	var next := 0
	while next < held.size():
		for i in range(loose.size() - 1, -1, -1):
			var near := _box_of(vertices, held[next]).grow(0.004).intersects(_box_of(vertices, loose[i]))
			if near and (kind in SHEETS or _touch(vertices, held[next], loose[i])):
				held.append(loose[i])
				loose.remove_at(i)
		next += 1
	return not loose.is_empty()


## Whether a layer of boughs of a near conifer has no wood in its middle, a
## little below its highest point.
## Wood is brown and boughs are green.
func _off_the_trunk(arrays: Array) -> bool:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var wood: Array[int] = []
	var layers: Array[Array] = []
	for part in _parts(vertices):
		if colors[part[0]].g > colors[part[0]].r:
			layers.append(part)
		else:
			wood.append_array(part)
	for layer in layers:
		var hub := vertices[layer[0]]
		for i: int in layer:
			for corner in range(3):
				if vertices[i + corner].y > hub.y:
					hub = vertices[i + corner]
		hub.y -= 0.1
		var hangs := false
		for turn in range(16):
			var way := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(turn) / 16.0) * 0.05
			for i in wood:
				if not hangs and Geometry3D.segment_intersects_triangle(hub, hub + way, vertices[i], vertices[i + 1], vertices[i + 2]) != null:
					hangs = true
		if not hangs:
			return true
	return layers.is_empty()


func _box_of(vertices: PackedVector3Array, part: Array) -> AABB:
	var box := AABB(vertices[part[0]], Vector3.ZERO)
	for i: int in part:
		for corner in range(3):
			box = box.expand(vertices[i + corner])
	return box


## Two parts touch when an edge of one goes through a face of the other, or a
## corner of one lies on a face of the other
func _touch(vertices: PackedVector3Array, first: Array, second: Array) -> bool:
	const REACH := 0.006
	for pair: Array in [[first, second], [second, first]]:
		for i: int in pair[0]:
			var a := vertices[i]
			var b := vertices[i + 1]
			var c := vertices[i + 2]
			var normal := (b - a).cross(c - a).normalized() * REACH
			for j: int in pair[1]:
				for corner in range(3):
					var from := vertices[j + corner]
					if Geometry3D.segment_intersects_triangle(from, vertices[j + (corner + 1) % 3], a, b, c) != null \
							or Geometry3D.segment_intersects_triangle(from - normal, from + normal, a, b, c) != null:
						return true
	return false


## A block that carries another one may lose its edges to the weather, not the
## face the other one lies on
func _check_beds() -> void:
	var least := INF
	var least_free := INF
	for seed_value in range(300):
		for carries: bool in [true, false]:
			var bed: RefCounted = _meshes.Block.box(Vector3(0.5, 0.1, 0.4))
			var paint: RefCounted = _meshes.RockPaint.new(null, seed_value, 1.0, 1)
			_meshes._weather(bed, paint, 6, 0.05, Vector3.UP if carries else Vector3.ZERO)
			if carries:
				least = minf(least, _level_area(bed, 0.1))
			else:
				least_free = minf(least_free, _level_area(bed, 0.1))
	_expect(least > 0.6, "a bed keeps the face that carries the next one (%.2f of 0.80 at worst)" % least)
	_expect(least_free < 0.4, "a block that carries none may break on top as well (%.2f)" % least_free)


## Area of the level face of a block at this height
func _level_area(block: RefCounted, height: float) -> float:
	for f in range(block.faces.size()):
		var face: PackedVector3Array = block.faces[f]
		if block.normals[f].y > 0.999 and absf(face[0].y - height) < 0.0001:
			var twice := Vector3.ZERO
			for i in range(1, face.size() - 1):
				twice += (face[i] - face[0]).cross(face[i + 1] - face[0])
			return 0.5 * twice.length()
	return 0.0


## UV tells the foliage shader about logs and tufts, and about nothing else
func _check_natures() -> void:
	var wrong := ""
	for kind: String in KINDS:
		var wanted := Vector2.ZERO
		if kind == "log":
			wanted = Vector2(1.0, 0.0)
		elif kind == "tuft":
			wanted = Vector2(0.0, 1.0)
		for style in range(int(KINDS[kind]["styles"])):
			var uvs: Variant = _build(kind, 77, style, 0.6).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
			if uvs == null or (uvs as PackedVector2Array).is_empty():
				if wanted != Vector2.ZERO:
					wrong = kind
			elif (uvs as PackedVector2Array).count(wanted) != (uvs as PackedVector2Array).size():
				wrong = kind
	_expect(wrong == "", "logs are marked as lying, tufts as lit from both sides, the others not at all %s" % wrong)


# =============================================================================
# SNOW
# =============================================================================

## Colour alpha says where snow lies
func _check_snow() -> void:
	var stays_bare := ""
	var grows := ""
	for kind in PLANTS + ["boulder", "rock"]:
		for style in range(int(KINDS[kind]["styles"])):
			var before := -1.0
			for amount: float in [0.0, 0.35, 1.0]:
				var mesh := _build(kind, 77, style, amount)
				var mean := 0.0
				var most := 0.0
				var colors: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
				for color in colors:
					mean += color.a / float(colors.size())
					most = maxf(most, color.a)
				if amount == 0.0 and most > 0.0:
					stays_bare = "%s %d" % [kind, style]
				# A boulder only says where; how much is the material's affair
				if mean < before or (amount > 0.0 and mean <= 0.02) or (kind in PLANTS and mean <= before):
					grows = "%s %d: %f after %f at snow %.2f" % [kind, style, mean, before, amount]
				before = mean
	_expect(stays_bare == "", "without snow none lies on anything %s" % stays_bare)
	_expect(grows == "", "with more snow more of it lies %s" % grows)

	var wrong := ""
	var corners := 0
	var blown_bare := 0
	for style in range(8):
		for seed_value in SEEDS:
			var arrays := _build("boulder", seed_value, style, 1.0).surface_get_arrays(0)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var ledges := {}
			var top_faces := 0
			var on_top := 0.0
			for i in range(vertices.size()):
				if normals[i].y > 0.3:
					ledges[vertices[i]] = true
				if normals[i].y > 0.7:
					top_faces += 1
					on_top += colors[i].a
					blown_bare += int(colors[i].a < 0.4)
			corners += top_faces
			if on_top < 0.5 * top_faces:
				wrong = "what is level is bare (style %d seed %d)" % [style, seed_value]
			if top_faces == 0 and style != 5 and style != 1:
				wrong = "nothing on top (style %d seed %d)" % [style, seed_value]
			for i in range(vertices.size()):
				if colors[i].a > 0.02 and not ledges.has(vertices[i]):
					wrong = "snow on a wall (style %d seed %d)" % [style, seed_value]
	_expect(wrong == "", "on boulders it rests on what faces up, and its rim %s" % wrong)
	var bare := float(blown_bare) / float(corners)
	_expect(bare > 0.08 and bare < 0.35, "the wind keeps the rim clear here and there, or a block could not be told from the snow behind it (%.0f %% of the corners)" % (bare * 100.0))

	var laden := _mean_color(_build("conifer", 77, 3, 0.35)).a
	var spruce := _mean_color(_build("conifer", 77, 0, 0.35)).a
	_expect(laden > spruce * 1.15, "the laden conifer carries more than the spruce (%.2f, %.2f)" % [laden, spruce])


# =============================================================================
# FAR VERSIONS
# =============================================================================

func _check_far_conifers() -> void:
	# A near tree has gaps between its boughs, so a good part of a far one that
	# hides as much must lie over them
	_check_likeness("conifer", "conifer_far", 6, {"edge": 0.045, "overlap": 0.55, "area": 0.3, "color": 0.06, "snow": 0.2})
	# These are drawn where a tree is a finger's breadth high
	_check_likeness("conifer", "conifer_distant", 6, {"edge": 0.07, "overlap": 0.5, "area": 0.4, "color": 0.06, "snow": 0.2})
	_check_likeness("shrub", "shrub_far", 3, {"edge": 0.15, "overlap": 0.6, "area": 0.3, "color": 0.06, "snow": 0.2})
	_check_likeness("snag", "snag_far", 1, {"edge": 0.05, "overlap": 0.4, "area": 0.45, "color": 0.1, "snow": 0.2})


func _check_far_boulders() -> void:
	_check_likeness("boulder", "boulder_far", 8, {"edge": INF, "overlap": 0.85, "area": 0.15, "color": 0.07, "snow": INF})
	_check_likeness("boulder", "boulder_distant", 8, {"edge": INF, "overlap": 0.75, "area": 0.3, "color": 0.09, "snow": INF})


## A stand-in has fewer triangles than the mesh to walk past, its outline and its
## colour. `most`: how far off it may be
func _check_likeness(kind: String, stand_in: String, styles: int, most: Dictionary) -> void:
	var worst_edge := 0.0
	var worst_overlap := 1.0
	var worst_area := 0.0
	var worst_color := 0.0
	var worst_snow := 0.0
	var where := ""
	var lighter := true
	for style in range(styles):
		for seed_value in SEEDS.slice(0, 4):
			var near := _build(kind, seed_value, style, 0.5)
			var far := _build(stand_in, seed_value, style, 0.5)
			lighter = lighter and _triangles(far) < _triangles(near)
			for view in range(2):
				var a := _silhouette(near, 0.4 + 1.5 * float(view))
				var b := _silhouette(far, 0.4 + 1.5 * float(view))
				worst_edge = maxf(worst_edge, _edges_apart(a, b))
				if _overlap(a, b) < worst_overlap:
					worst_overlap = _overlap(a, b)
					where = "style %d seed %d" % [style, seed_value]
				worst_area = maxf(worst_area, absf(float(b.count(1)) / float(a.count(1)) - 1.0))
			var mean := _mean_color(near)
			var far_mean := _mean_color(far)
			for channel in range(3):
				worst_color = maxf(worst_color, absf(mean[channel] - far_mean[channel]))
			worst_snow = maxf(worst_snow, absf(mean.a - far_mean.a))
	_expect(lighter, "%s: fewer triangles than %s" % [stand_in, kind])
	_expect(worst_edge < most["edge"], "%s: the outline of the near one (%.3f of its size off at worst)" % [stand_in, worst_edge])
	_expect(worst_overlap > most["overlap"], "%s: lies over it (overlap %.2f at worst, %s)" % [stand_in, worst_overlap, where])
	_expect(worst_area < most["area"], "%s: hides as much of what is behind (%.0f %% off at worst)" % [stand_in, worst_area * 100.0])
	_expect(worst_color < most["color"], "%s: in the same colour (%.3f off at worst)" % [stand_in, worst_color])
	_expect(worst_snow < most["snow"], "%s: under as much snow (%.2f off at worst)" % [stand_in, worst_snow])


## The cells of the grid a mesh covers, seen level from `yaw`
func _silhouette(mesh: ArrayMesh, yaw: float) -> PackedByteArray:
	var cells := PackedByteArray()
	cells.resize(GRID * GRID)
	var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var turn := Basis(Vector3.UP, yaw)
	var points := PackedVector2Array()
	for vertex in vertices:
		var seen := turn * vertex
		points.append(Vector2(seen.x + 0.6, seen.y) * float(GRID) / 1.2)
	for i in range(0, points.size(), 3):
		var a := points[i]
		var b := points[i + 1]
		var c := points[i + 2]
		var low := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.y, minf(b.y, c.y)))
		var high := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.y, maxf(b.y, c.y)))
		for y in range(clampi(int(low.y), 0, GRID), clampi(int(high.y) + 1, 0, GRID)):
			for x in range(clampi(int(low.x), 0, GRID), clampi(int(high.x) + 1, 0, GRID)):
				if cells[y * GRID + x] == 0 and Geometry2D.point_is_inside_triangle(Vector2(float(x) + 0.5, float(y) + 0.5), a, b, c):
					cells[y * GRID + x] = 1
	return cells


## How far the left and right edges of two silhouettes lie apart, on the average
## over their height (a part of the unit frame)
func _edges_apart(a: PackedByteArray, b: PackedByteArray) -> float:
	var apart := 0
	var rows := 0
	for y in range(GRID):
		var edges := PackedInt32Array()
		for cells: PackedByteArray in [a, b]:
			var row := cells.slice(y * GRID, (y + 1) * GRID)
			edges.append(row.find(1))
			edges.append(row.rfind(1))
		if edges[0] < 0 or edges[2] < 0:
			continue
		apart += absi(edges[0] - edges[2]) + absi(edges[1] - edges[3])
		rows += 2
	return float(apart) / maxf(float(rows), 1.0) * 1.2 / float(GRID)


## Cells both cover, as a part of those either does
func _overlap(a: PackedByteArray, b: PackedByteArray) -> float:
	var both := 0
	var either := 0
	for i in range(a.size()):
		both += a[i] & b[i]
		either += a[i] | b[i]
	return float(both) / maxf(float(either), 1.0)


# =============================================================================
# VARIETY
# =============================================================================

## Different kinds of boulder, not the same one eight times: from one style to
## another the shape changes far more than from one lot of seeds to the next
func _check_styles() -> void:
	for kind: String in ["conifer", "boulder", "shrub", "serac", "rock"]:
		var count: int = KINDS[kind]["styles"]
		var usual: Array[PackedFloat32Array] = []
		var by_chance := PackedFloat32Array()
		for style in range(count):
			var some := _mean_profile(kind, style, 0)
			var others := _mean_profile(kind, style, 5)
			by_chance.append(_unlike(some, others))
			for band in range(some.size()):
				some[band] = 0.5 * (some[band] + others[band])
			usual.append(some)
		var closest := INF
		var pair := ""
		for a in range(count):
			for b in range(a + 1, count):
				var margin := _unlike(usual[a], usual[b]) - maxf(by_chance[a], by_chance[b])
				if margin < closest:
					closest = margin
					pair = "%d and %d, %.2f apart, %.2f and %.2f by chance" % [a, b, _unlike(usual[a], usual[b]), by_chance[a], by_chance[b]]
		_expect(closest > 0.02, "%s: every style has a shape of its own (closest: %s)" % [kind, pair])


## What a style looks like on the average over seeds and sides: in ten bands up
## its height, how wide it is and how much sky shows between its edges
func _mean_profile(kind: String, style: int, seed_offset: int) -> PackedFloat32Array:
	const BANDS := 10
	var profile := PackedFloat32Array()
	profile.resize(BANDS * 2)
	for seed_value in SEEDS:
		var mesh := _build(kind, seed_value + seed_offset, style, 0.5)
		for view in range(4):
			var cells := _silhouette(mesh, TAU * float(view) / 8.0)
			for y in range(GRID):
				var row := cells.slice(y * GRID, (y + 1) * GRID)
				if row.find(1) < 0:
					continue
				var width := row.rfind(1) - row.find(1) + 1
				profile[y * BANDS / GRID] += float(width)
				profile[BANDS + y * BANDS / GRID] += 3.0 * float(width - row.count(1))
	return profile


## How much two profiles differ, as a part of what they are
func _unlike(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var apart := 0.0
	var whole := 0.0
	for i in range(a.size()):
		apart += absf(a[i] - b[i])
		whole += 0.5 * (a[i] + b[i])
	return apart / maxf(whole, 0.001)


func _check_determinism() -> void:
	var repeats := true
	var seeds_matter := true
	var order_free := true
	for kind: String in KINDS:
		for style in range(int(KINDS[kind]["styles"])):
			var first := _fingerprint(_build(kind, 1234, style, 0.5))
			seed(style)
			randi()
			repeats = repeats and _fingerprint(_build(kind, 1234, style, 0.5)) == first
			seeds_matter = seeds_matter and _fingerprint(_build(kind, 1235, style, 0.5)) != first
			_build(kind, 9, 0, 0.1)
			order_free = order_free and _fingerprint(_build(kind, 1234, style, 0.5)) == first
	_expect(repeats and order_free, "the same seed gives the same mesh")
	_expect(seeds_matter, "another seed gives another one")

	seed(99)
	var expected := randi()
	seed(99)
	for kind: String in KINDS:
		_build(kind, 3, 0, 0.5)
	_expect(randi() == expected, "nothing is drawn from the game's own random numbers")


# =============================================================================
# COLOUR
# =============================================================================

func _check_palette() -> void:
	var outside := ""
	var other_way := ""
	var even := ""
	for kind: String in ["boulder", "rock"]:
		var means: Array[Color] = []
		var palettes: Array[Object] = []
		for id in MOUNTAINS:
			var palette: Object = _palettes.for_mountain(id)
			var mean := Color(0.0, 0.0, 0.0, 0.0)
			var spread := 0.0
			for style in range(int(KINDS[kind]["styles"])):
				for seed_value in SEEDS.slice(0, 3):
					var mesh := _build(kind, seed_value, style, 0.0, palette)
					mean += _mean_color(mesh) / float(int(KINDS[kind]["styles"]) * 3)
					spread += _tone_spread(mesh) / float(int(KINDS[kind]["styles"]) * 3)
			if spread < 0.03:
				even = "%s on %s: %.3f" % [kind, id, spread]
			for channel in range(3):
				if mean[channel] < palette.rock_dark[channel] * 0.8 or mean[channel] > palette.rock_light[channel] * 1.05:
					outside = "%s on %s: %s" % [kind, id, mean]
			means.append(mean)
			palettes.append(palette)
		# From one mountain to another it changes as their rock does
		for a in range(means.size()):
			for b in range(a + 1, means.size()):
				for channel in range(3):
					var asked: float = 0.5 * (palettes[a].rock_dark[channel] + palettes[a].rock_light[channel]
						- palettes[b].rock_dark[channel] - palettes[b].rock_light[channel])
					var given: float = means[a][channel] - means[b][channel]
					if absf(given - asked) > 0.015 + 0.35 * absf(asked):
						other_way = "%s, %s and %s: %.3f instead of %.3f" % [kind, MOUNTAINS[a], MOUNTAINS[b], given, asked]
	_expect(outside == "", "rock is between the mountain's dark and light rock %s" % outside)
	_expect(other_way == "", "and differs between mountains as theirs does %s" % other_way)
	_expect(even == "", "its faces differ in tone %s" % even)
	var ice := _mean_color(_build("serac", 77, 0, 0.5))
	_expect(ice.b > ice.g and ice.b > ice.r + 0.15, "ice is blue (%s)" % ice)


## How much the brightness of the faces varies (standard deviation), leaving out
## the ones near the ground, which are darker anyway
func _tone_spread(mesh: ArrayMesh) -> float:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var above := 0.4 * mesh.get_aabb().end.y
	var tones := PackedFloat32Array()
	var mean := 0.0
	for i in range(colors.size()):
		if vertices[i].y > above:
			tones.append(colors[i].v)
			mean += colors[i].v
	mean /= float(tones.size())
	var spread := 0.0
	for tone in tones:
		spread += (tone - mean) * (tone - mean)
	return sqrt(spread / float(tones.size()))


# =============================================================================
# MATERIALS
# =============================================================================

func _check_materials() -> void:
	var palette: Object = _palettes.for_mountain("the_couloir")
	var foliage: ShaderMaterial = _meshes.foliage_material()
	var rock: ShaderMaterial = _meshes.rock_material(palette, 0.7)
	var ice: ShaderMaterial = _meshes.ice_material()
	_expect(foliage != null and foliage.shader != null and rock != null and rock.shader != null and ice != null and ice.shader != null,
		"foliage, rock and ice have their shaders")
	var missing := ""
	for pair: Array in [[foliage, "wind_strength"], [foliage, "wind_direction"], [foliage, "roughness_value"], [foliage, "grain_texture"], [foliage, "climber"],
			[rock, "snow"], [rock, "grain_texture"], [rock, "crack_color"], [rock, "lichen_color"]]:
		if not _has_uniform(pair[0].shader, pair[1]):
			missing = pair[1]
	for material: ShaderMaterial in [foliage, rock, ice]:
		for setting in material.get_property_list():
			var name: String = setting["name"]
			if name.begins_with("shader_parameter/") and material.get(name) != null and not _has_uniform(material.shader, name.get_slice("/", 1)):
				missing = name
	_expect(missing == "", "every setting has a uniform behind it %s" % missing)
	_expect(is_equal_approx(rock.get_shader_parameter("snow"), 0.7) and rock.get_shader_parameter("lichen_color") == palette.lichen,
		"rock takes the snow and the lichen of its mountain")
	_expect(_meshes.rock_material(null, 0.2) != null, "and does without a palette")
	_expect(_meshes.foliage_material() != foliage and _meshes.rock_material(palette, 0.1) != rock,
		"each caller gets a material of its own")

	var grain: Texture2D = foliage.get_shader_parameter("grain_texture")
	_expect(grain != null and grain == rock.get_shader_parameter("grain_texture") and grain == ice.get_shader_parameter("grain_texture")
		and grain == _meshes.foliage_material().get_shader_parameter("grain_texture"), "they all share one texture")
	_expect(grain != null and grain.get_width() <= 256 and grain.get_height() <= 256, "a small one")
	var reads: Array[int] = []
	for material: ShaderMaterial in [foliage, rock]:
		reads.append(material.shader.code.count("texture(") + material.shader.code.count("textureLod("))
	_expect(reads[0] <= 1 and reads[1] <= 3, "read once for foliage and three times for rock at most (%s)" % [reads])
	# The sun's camera is no eye a bough could be in the way of: measured from
	# there every tree would be asked
	_expect(foliage.shader.code.contains("bool follows = climber.w > 0.5 && PROJECTION_MATRIX[3][3] < 0.5;") and foliage.shader.code.count("climber.") == 2,
		"trees look for the climber in the picture only, not in the shadow map")
	_expect(foliage.shader.code.contains("OUTPUT_IS_SRGB") and rock.shader.code.contains("OUTPUT_IS_SRGB"),
		"vertex colours are turned into light where the renderer reckons in light")


## The shared noise: plates of flat tones, cracks between them here and there,
## and an even tone on the whole, or rock seen from far off would change colour
func _check_grain() -> void:
	var image: Image = (_meshes.foliage_material().get_shader_parameter("grain_texture") as Texture2D).get_image()
	var size := image.get_width()
	var darkest: float = _meshes.PLATE_DARKEST
	var tone := 0.0
	var plates := 0.0
	var cracks := 0
	var flat := 0
	for y in range(size):
		for x in range(size):
			var pixel := image.get_pixel(x, y)
			tone += pixel.b / float(size * size)
			if pixel.a < darkest * 0.6:
				cracks += 1
			plates += clampf((pixel.a - darkest) / (1.0 - darkest), 0.0, 1.0) / float(size * size)
			if absf(pixel.a - image.get_pixel((x + 1) % size, y).a) < 0.005:
				flat += 1
	var share := float(cracks) / float(size * size)
	_expect(share > 0.01 and share < 0.12, "cracks are few and thin (%.1f %% of the noise)" % (share * 100.0))
	_expect(float(flat) / float(size * size) > 0.6, "plates are flat (%.0f %% of it)" % (100.0 * float(flat) / float(size * size)))
	_expect(absf(tone - 0.5) < 0.06 and absf(plates - 0.5) < 0.1, "neither lightens or darkens the rock (%.2f, %.2f)" % [tone, plates])
	var code: String = _meshes.ROCK_SHADER.code
	_expect(code.contains("const float GRAIN_SIZE = %.1f;" % size), "the rock shader knows how large it is")
	_expect(code.contains("(alpha - %.1f) / %.1f" % [darkest, 1.0 - darkest]), "the rock shader reads the plates as they were written")


func _has_uniform(shader: Shader, name: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("uniform\\s+\\w+\\s+%s\\b" % name)
	return pattern.search(shader.code) != null


# =============================================================================
# TIME
# =============================================================================

func _check_time() -> void:
	var best := INF
	for _attempt in range(3):
		var start := Time.get_ticks_usec()
		for kind: String in KINDS:
			for style in range(int(KINDS[kind]["styles"])):
				_build(kind, 31, style, 0.5)
		best = minf(best, float(Time.get_ticks_usec() - start) / 1000.0)
	_expect(best < 150.0, "one of each is made in %.0f ms" % best)


# =============================================================================
# HELPERS
# =============================================================================

func _build(kind: String, seed_value: int, style: int, snow: float, palette: Object = null) -> ArrayMesh:
	match kind:
		"conifer":
			return _meshes.build_conifer(seed_value, style, snow)
		"conifer_far":
			return _meshes.build_conifer(seed_value, style, snow, 0)
		"conifer_distant":
			return _meshes.build_conifer(seed_value, style, snow, -1)
		"shrub":
			return _meshes.build_shrub(seed_value, style, snow)
		"shrub_far":
			return _meshes.build_shrub(seed_value, style, snow, 0)
		"snag":
			return _meshes.build_snag(seed_value)
		"snag_far":
			return _meshes.build_snag(seed_value, 0)
		"boulder":
			return _meshes.build_boulder(seed_value, style, snow, 1, palette)
		"boulder_far":
			return _meshes.build_boulder(seed_value, style, snow, 0, palette)
		"boulder_distant":
			return _meshes.build_boulder(seed_value, style, snow, -1, palette)
		"rock":
			return _meshes.build_rock(seed_value, style, snow, palette)
		"serac":
			return _meshes.build_serac(seed_value, style)
		"log":
			return _meshes.build_log(seed_value, snow)
	return _meshes.build_tuft(seed_value, style, snow)


func _triangles(mesh: ArrayMesh) -> int:
	return (mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3


func _fingerprint(mesh: ArrayMesh) -> int:
	var arrays := mesh.surface_get_arrays(0)
	return hash([arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_NORMAL], arrays[Mesh.ARRAY_COLOR]])


## Mean of the corners' colours, large faces counting for more
func _mean_color(mesh: ArrayMesh) -> Color:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var mean := Color(0.0, 0.0, 0.0, 0.0)
	var total := 0.0
	for i in range(0, vertices.size(), 3):
		var area := (vertices[i + 1] - vertices[i]).cross(vertices[i + 2] - vertices[i]).length()
		mean += (colors[i] + colors[i + 1] + colors[i + 2]) * area / 3.0
		total += area
	return mean / total


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_scatter_meshes] ok: ", what)
	else:
		_failures.append(what)
		print("[test_scatter_meshes] FAIL: ", what)


func _finish() -> void:
	if _failures.is_empty():
		print("[test_scatter_meshes] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_scatter_meshes] FAILED %d of %d checks" % [_failures.size(), _checks])
		quit(1)
