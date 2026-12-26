class_name ClimberRope
extends MeshInstance3D
## A rope in the world: a thin tube through the points it is given, drawn anew
## whenever they change. Hangs under the climber's model, but in the world's
## space, so it stays put where nobody holds it.
##
## A sling or a peg is the same thing in another colour, thicker or shorter.


# =============================================================================
# MEASURES
# =============================================================================

## Metres, as seen from where the game's camera usually is. Thicker than life
## (4.7 mm), or it would come and go in the picture.
const RADIUS := 0.0085
const SIDES := 5

## How much of that is drawn right before the camera, where the rope from above
## can pass, and how much is added for every metre from there: 1 at 6 m
const CLOSE := 0.58
const FARTHER := 0.07

## Metres between the coils of a heap, up and out
const COIL_RISE := 0.007
const HEAP_POINTS := 9


# =============================================================================
# STATE
# =============================================================================

var radius := RADIUS

var _mesh := ArrayMesh.new()
var _vertices := PackedVector3Array()
var _normals := PackedVector3Array()
## The way out from the middle to each corner of a ring
var _round := PackedVector2Array()
## Corners of the triangles: the same for as long as the number of points is
var _corners := PackedInt32Array()
var _corners_for := 0


## `slot` is a colour of ClimberPalette
func _init(slot: StringName = &"rope_main", thick := RADIUS) -> void:
	radius = thick
	top_level = true
	mesh = _mesh
	for side in SIDES:
		_round.append(Vector2.from_angle(TAU * side / SIDES))
	var look := StandardMaterial3D.new()
	var values: Array = ClimberPalette.SLOTS.get(slot, [Color("2f9e6b"), 0.92, 0.0])
	look.albedo_color = values[0]
	look.roughness = values[1]
	look.metallic = values[2]
	material_override = look
	add_to_group(BrowserHost.DRAW_AHEAD)
	visible = false


# =============================================================================
# DRAWING
# =============================================================================

## Draw it through these points (world). Fewer than two: no rope.
func through(points: PackedVector3Array) -> void:
	var count := points.size()
	visible = count >= 2
	if not visible:
		return
	_vertices.resize(count * SIDES)
	_normals.resize(count * SIDES)
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var eye := camera.global_position if camera != null else Vector3.INF
	var origin := points[0]
	var across := Vector3.ZERO
	var at := 0
	for i in count:
		var along := points[mini(i + 1, count - 1)] - points[maxi(i - 1, 0)]
		along = along.normalized() if along.length_squared() > 1e-10 else Vector3.DOWN
		# Carry the ring along the rope without twisting it
		across -= along * across.dot(along)
		if across.length_squared() < 1e-6:
			across = along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT)
		across = across.normalized()
		var other := along.cross(across)
		var thick := radius
		if camera != null:
			thick *= CLOSE + FARTHER * points[i].distance_to(eye)
		var middle := points[i] - origin
		for corner in _round:
			var out := across * corner.x + other * corner.y
			_normals[at] = out
			_vertices[at] = middle + out * thick
			at += 1
	if count != _corners_for:
		_join(count)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_INDEX] = _corners
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	global_transform = Transform3D(Basis.IDENTITY, origin)


func hide_rope() -> void:
	visible = false


## Which ring goes to which
func _join(count: int) -> void:
	_corners_for = count
	_corners.resize((count - 1) * SIDES * 6)
	var at := 0
	for i in count - 1:
		for side in SIDES:
			var a := i * SIDES + side
			var b := i * SIDES + (side + 1) % SIDES
			for corner: int in [a, a + SIDES, b, b, a + SIDES, b + SIDES]:
				_corners[at] = corner
				at += 1


# =============================================================================
# SHAPES
# =============================================================================

## Points of a rope hanging between two places with this much slack (m)
static func hanging(from: Vector3, to: Vector3, slack: float, count := 10) -> PackedVector3Array:
	var points := PackedVector3Array()
	var sag := sqrt(maxf(slack, 0.0) * from.distance_to(to) * 0.375)
	for i in count + 1:
		var t := float(i) / count
		points.append(from.lerp(to, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t))
	return points


## Points of a rope lying in a heap: `coils` untidy loops, on ground through `at`
## with this normal. The last point is where it leaves the heap, at the top.
static func heap(at: Vector3, normal: Vector3, coils: float, size := 0.19) -> PackedVector3Array:
	var points := PackedVector3Array()
	var x := Vector3.RIGHT - normal * normal.x
	x = x.normalized() if x.length_squared() > 0.01 else Vector3.BACK
	var z := x.cross(normal)
	# Every loop its own size and place: nobody lays them out neatly
	var loop := _mess(0)
	var next := _mess(1)
	for i in ceili(coils * HEAP_POINTS) + 1:
		var coil := i / HEAP_POINTS
		if i > 0 and i % HEAP_POINTS == 0:
			loop = next
			next = _mess(coil + 1)
		var turns := float(i) / HEAP_POINTS
		var now := loop.lerp(next, turns - coil) * size
		var angle := TAU * turns
		points.append(at + x * (cos(angle) * now.x + now.z) + z * (sin(angle) * now.y + now.w)
				+ normal * (RADIUS + COIL_RISE * turns + 0.008 * sin(angle * 2.0 + coil)))
	return points


## How wide and how long a loop is, and how far off the middle, for a heap of
## size 1. Different for every loop and always the same.
static func _mess(coil: int) -> Vector4:
	var odd := coil * 2.4 + coil * coil * 0.7
	return Vector4(0.85 + 0.25 * sin(odd + 1.9), 0.85 + 0.25 * sin(odd + 3.8), 0.22 * sin(odd + 5.7), 0.22 * sin(odd + 7.6))


## The points of a rope from its start as far as `length` metres along it
static func cut(points: PackedVector3Array, length: float) -> PackedVector3Array:
	var shorter := PackedVector3Array()
	var left := length
	for i in points.size():
		if i > 0:
			var part := points[i].distance_to(points[i - 1])
			if part >= left:
				shorter.append(points[i - 1].lerp(points[i], left / maxf(part, 0.0001)))
				return shorter
			left -= part
		shorter.append(points[i])
	return shorter
