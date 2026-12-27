class_name ScatterRings
extends Node3D
## Draws what TerrainScatter has placed: the full meshes round the camera, cheap
## stand-ins beyond, cheaper ones still in the distance, and the small things not
## at all from further away.
##
## Each mesh variant has a few MultiMeshInstance3D nodes, one per ring round the
## camera (_rings_for). Its instances are sorted by map tile, so what lies in a
## ring is a handful of slices of one buffer, put together afresh when the camera
## has moved a few metres. The rings of a kind share their edges: every object is
## drawn exactly once. What lies far out follows in longer steps, since most of
## the instances are there.
##
## Why rings that follow the camera and not a MultiMeshInstance3D per map tile
## and mesh with a visibility range: tiles small enough to change meshes at the
## right distance make several hundred draw calls in a view down the mountain,
## which is what a browser is slowest at; the rings make the same few dozen
## everywhere, for some triangles behind the camera.
##
## Trees sway with the wind. Any mesh can be swapped for an authored one in the
## override folder (ScatterMeshes.load_override).

# =============================================================================
# CONSTANTS
# =============================================================================

## Map tile the instances are sorted by, and how far the camera moves before the
## rings follow (metres). After a longer jump (a cut to another camera) they
## follow at once, otherwise a few meshes a frame
const TILE := 8.0
const RING_FOLLOW := 5.0
const RING_JUMP := 30.0
const RING_FRAMES := 4

## The edges of the wide rings, and how far the camera moves before those follow
const WIDE := 100.0
const WIDE_FOLLOW := 20.0

## For each PictureQuality.Detail, in metres: out to where the full mesh of a tree
## and a boulder is drawn, from where on the cheapest one will do, how far off the
## other things can be seen, and out to where trees throw shadows, which is a
## little less than the sun's shadow map reaches (EnvironmentVisuals.SHADOWS)
const REACH := {
	PictureQuality.Detail.LOW: {
		"trees": 36.0, "trees_distant": 110.0, "boulders": 32.0, "boulders_distant": 85.0, "small_boulders": 80.0,
		"snags_near": 30.0, "snags": 180.0, "shrubs_near": 20.0, "shrubs": 70.0, "logs": 60.0, "rocks": 32.0, "tufts": 22.0, "shade": 60.0,
	},
	PictureQuality.Detail.MEDIUM: {
		"trees": 52.0, "trees_distant": 150.0, "boulders": 40.0, "boulders_distant": 100.0, "small_boulders": 105.0,
		"snags_near": 42.0, "snags": 240.0, "shrubs_near": 30.0, "shrubs": 92.0, "logs": 90.0, "rocks": 46.0, "tufts": 30.0, "shade": 90.0,
	},
	PictureQuality.Detail.HIGH: {
		"trees": 70.0, "trees_distant": 200.0, "boulders": 50.0, "boulders_distant": 125.0, "small_boulders": 135.0,
		"snags_near": 58.0, "snags": 300.0, "shrubs_near": 42.0, "shrubs": 115.0, "logs": 120.0, "rocks": 62.0, "tufts": 40.0, "shade": 150.0,
	},
}
## With Forward+ the sun's shadow map ends at 420 m, whatever the detail
const SHADE_FORWARD := 260.0
## A boulder smaller than this is a few pixels wide where "small_boulders" ends,
## and not drawn beyond (metres). It is most of them
const SMALL_BOULDER := 1.4

## The tiles of small boulders are counted from here
const SMALL_TILES := 1 << 22

## What a ring draws: the full mesh, the cheap one, the cheap one in the shadow
## map only, or the cheapest
enum Look { NEAR, FAR, SHADOW, DISTANT }
const LOOK_NAMES := { Look.NEAR: "near", Look.FAR: "far", Look.SHADOW: "shadow", Look.DISTANT: "distant" }

## A camera this close to the climber (metres) follows them: trees between the
## two make way (scatter_foliage.gdshader). The line ends at their chest
const FOLLOWS_WITHIN := 14.0
const CHEST := 1.1

## The shadow of a tree is thrown by its cheap mesh, drawn in by this much, so
## that it lies inside the tree and does not darken its sunny side
const SHADOW_SHRINK := Vector3(0.8, 0.96, 0.8)

## ScatterMeshes style of each boulder and stone variant: those for bare ground
## first (TerrainScatter.BARE_VARIANTS), then those for snow, which lie capped
const BOULDER_STYLES: Array[int] = [
	ScatterMeshes.Boulder.BLOCK, ScatterMeshes.Boulder.SLAB, ScatterMeshes.Boulder.ROUNDED, ScatterMeshes.Boulder.FIN,
	ScatterMeshes.Boulder.BLOCK, ScatterMeshes.Boulder.SPLIT, ScatterMeshes.Boulder.STACKED, ScatterMeshes.Boulder.WEDGE, ScatterMeshes.Boulder.OUTCROP,
]


# =============================================================================
# DATA
# =============================================================================

## One ring round the camera in which a mesh is drawn
class Ring:
	var look: int = ScatterRings.Look.NEAR
	var instance: MultiMeshInstance3D = null
	## What brings the mesh to unit size, standing on the ground
	var fit: Transform3D = Transform3D.IDENTITY
	## Placement of every instance of the set, 12 floats each
	var transforms: PackedFloat32Array = PackedFloat32Array()
	var inner: float = 0.0
	var outer: float = INF
	## Which of them it draws now: begin and end of each range
	var cuts: PackedInt32Array = PackedInt32Array()


## Every object of one mesh variant, sorted by map tile, and its rings. Small
## boulders come after all others, their tiles counted from SMALL_TILES
class DrawSet:
	var kind: int = 0
	var variant: int = 0
	## Whether its near mesh comes from the override folder
	var authored: bool = false
	var tiles: PackedInt32Array = PackedInt32Array()
	## Which object each instance is (index into TerrainScatter.objects)
	var members: PackedInt32Array = PackedInt32Array()
	var rings: Array[Ring] = []
	## Whether something in it has come down since its rings were filled
	var lowered: bool = false


# =============================================================================
# STATE
# =============================================================================

## What is drawn: one set per mesh variant
var draw_sets: Array[DrawSet] = []
## By object (index into TerrainScatter.objects): its set, and where in it
var _set_of: PackedInt32Array = PackedInt32Array()
var _place_of: PackedInt32Array = PackedInt32Array()

## Ground covered by the objects (y: from the lowest to the highest)
var _world: AABB = AABB()
var _tiles_wide: int = 1
var _tiles_deep: int = 1

var _palette: MountainPalette = null
var _snow: float = 0.5
var _seed: int = 0
var _override_directory: String = ""
## Vector3i(kind, variant, look) -> Dictionary (see _mesh_for)
var _meshes: Dictionary = {}
## Vector2i(kind, variant) -> AABB (see _box_of)
var _boxes: Dictionary = {}
## Vector2i(kind, variant) -> Array[PackedVector3Array] (see solids_of)
var _solids: Dictionary = {}

var _foliage_material: ShaderMaterial = null
var _rock_material: Material = null
var _ice_material: Material = null

## Out to where what is drawn (one of REACH)
var _reach: Dictionary = REACH[PictureQuality.Detail.HIGH]

## Camera position the rings are drawn round, and the one for the edges beyond
## WIDE; the next set to follow it, and which tiles lie within each radius of it
var _focus: Vector3 = Vector3.INF
var _wide_focus: Vector3 = Vector3.INF
var _next_set: int = 0
## Sets in which something has come down: they are filled again beside those
## that follow the camera
var _lowered: Array[DrawSet] = []
var _ring_rows: Dictionary = {}


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	# After the cameras have moved, also while a paused game's camera moves
	process_priority = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group(PictureQuality.GROUP)


func _process(_delta: float) -> void:
	if draw_sets.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		var eye := camera.global_position
		_make_way(eye)
		var moved := eye.distance_to(_focus) if _focus.is_finite() else INF
		if moved > RING_JUMP:
			focus_on(eye)
			return
		if moved > RING_FOLLOW and _next_set >= draw_sets.size():
			_set_focus(eye, eye if eye.distance_to(_wide_focus) > WIDE_FOLLOW else _wide_focus)
	var share := ceili(float(draw_sets.size()) / float(RING_FRAMES))
	var last := mini(draw_sets.size(), _next_set + share)
	while _next_set < last:
		_fill_rings(draw_sets[_next_set])
		_next_set += 1
	for _s in range(mini(share, _lowered.size())):
		var draw_set: DrawSet = _lowered.pop_front()
		if draw_set.lowered:
			_fill_rings(draw_set)


## How much the picture may cost (PictureQuality.Detail): how far off what is drawn
func set_picture_detail(level: int) -> void:
	_reach = REACH.get(level, REACH[PictureQuality.Detail.HIGH])
	for draw_set in draw_sets:
		var specs := _rings_for(draw_set.kind, draw_set.authored)
		for r in range(draw_set.rings.size()):
			draw_set.rings[r].inner = specs[r][1]
			draw_set.rings[r].outer = specs[r][2]
	if _focus.is_finite():
		focus_on(_focus)


## Tell the trees where the climber is whom a camera at eye follows
func _make_way(eye: Vector3) -> void:
	var climber := ServiceLocator.get_service("PlayerController") as Node3D
	var between := Vector4.ZERO
	if climber != null and climber.is_inside_tree():
		var chest := DrawnMotion.transform_of(climber).origin + Vector3.UP * CHEST
		between = Vector4(chest.x, chest.y, chest.z, 1.0 if eye.distance_to(chest) < FOLLOWS_WITHIN else 0.0)
	_foliage_material.set_shader_parameter("climber", between)


## How hard the trees sway (0-1) and which way (unit, xz)
func set_wind(strength: float, direction: Vector2) -> void:
	_foliage_material.set_shader_parameter("wind_strength", strength)
	_foliage_material.set_shader_parameter("wind_direction", direction)


# =============================================================================
# MESHES
# =============================================================================

## What a mountain's meshes are made of (before anything is asked of them)
func prepare(palette: MountainPalette, snow: float, seed_value: int, override_directory: String) -> void:
	_palette = palette
	_snow = snow
	_seed = seed_value
	_override_directory = override_directory
	_foliage_material = ScatterMeshes.foliage_material()
	_rock_material = ScatterMeshes.rock_material(palette, snow)
	_ice_material = ScatterMeshes.ice_material()
	_reach = REACH.get(PictureQuality.detail, REACH[PictureQuality.Detail.HIGH])


## Half the width of a kind's full mesh, for an object of size 1. (Stones and
## tufts are made about 1 across)
func half_width(kind: int, variant: int) -> float:
	if kind == TerrainScatter.Kind.ROCK or kind == TerrainScatter.Kind.TUFT:
		return 0.5
	var box := _box_of(kind, variant)
	return clampf(0.5 * maxf(box.size.x, box.size.z), 0.05, 1.0)


## How high a kind's full mesh stands above its base, for an object of size 1
func height_of(kind: int, variant: int) -> float:
	return clampf(_box_of(kind, variant).end.y, 0.1, 1.2)


func _box_of(kind: int, variant: int) -> AABB:
	var key := Vector2i(kind, variant)
	if not _boxes.has(key):
		_boxes[key] = _own_mesh(kind, variant, Look.NEAR).get_aabb()
	return _boxes[key]


## The solids a boulder or a sérac is put together from, for an object of size 1:
## the corners of each (ScatterMeshes.solids_of). Those of the cheap mesh will do:
## it lacks the small breaks, a hand deep on most blocks, which would cost the
## physics twice as much
func solids_of(kind: int, variant: int) -> Array[PackedVector3Array]:
	var key := Vector2i(kind, variant)
	if not _solids.has(key):
		_solids[key] = ScatterMeshes.solids_of(_own_mesh(kind, variant, Look.FAR))
	return _solids[key]


## The mesh made here, also where an authored one is drawn: the same things stand
## in the same places whatever they are drawn with
func _own_mesh(kind: int, variant: int, look: Look) -> Mesh:
	var info := _mesh_for(kind, variant, look)
	return _build_mesh(kind, variant, look) if info["authored"] else info["mesh"]


## A kind's mesh for one look: {"mesh", "fit" (into the unit frame), "authored"}.
## An authored mesh from the override folder takes the place of the near one,
## <kind>_far_<variant> that of the far and the distant one; without a far one it
## is drawn at every distance.
func _mesh_for(kind: int, variant: int, look: Look) -> Dictionary:
	var key := Vector3i(kind, variant, look)
	if _meshes.has(key):
		return _meshes[key]
	var kind_name: String = TerrainScatter.KIND_NAMES[kind]
	# What an object's size measures (TerrainScatter.ScatterObject.size)
	var across := kind in [TerrainScatter.Kind.BOULDER, TerrainScatter.Kind.ROCK, TerrainScatter.Kind.LOG, TerrainScatter.Kind.TUFT]
	var found := {}
	if look == Look.FAR or look == Look.DISTANT:
		found = ScatterMeshes.load_override(_override_directory, kind_name + "_far", variant, across)
	if found.is_empty():
		found = ScatterMeshes.load_override(_override_directory, kind_name, variant, across)
	if not found.is_empty():
		found["authored"] = true
	elif look == Look.SHADOW:
		# It is the shadow of the tree made here, whatever stands in for it far off
		found = {"mesh": _drawn_in(_own_mesh(kind, variant, Look.FAR)), "fit": Transform3D.IDENTITY, "authored": false}
	else:
		found = {"mesh": _build_mesh(kind, variant, look), "fit": Transform3D.IDENTITY, "authored": false}
	_meshes[key] = found
	return found


func _build_mesh(kind: int, variant: int, look: Look) -> Mesh:
	var mesh_seed := _seed + kind * 1009 + variant * 97
	var detail: int = {Look.FAR: 0, Look.DISTANT: -1}.get(look, 1)
	# On snow boulders and stones are capped with it
	var capped := variant >= int(TerrainScatter.BARE_VARIANTS.get(kind, 0))
	var stone_snow := maxf(_snow, 0.6) if capped else _snow * 0.2
	match kind:
		TerrainScatter.Kind.CONIFER:
			return ScatterMeshes.build_conifer(mesh_seed, variant, _snow, detail)
		TerrainScatter.Kind.SNAG:
			return ScatterMeshes.build_snag(mesh_seed, detail)
		TerrainScatter.Kind.SHRUB:
			return ScatterMeshes.build_shrub(mesh_seed, variant, _snow, detail)
		TerrainScatter.Kind.BOULDER:
			return ScatterMeshes.build_boulder(mesh_seed, BOULDER_STYLES[variant], stone_snow, detail, _palette)
		TerrainScatter.Kind.ROCK:
			return ScatterMeshes.build_rock(mesh_seed, variant, stone_snow, _palette)
		TerrainScatter.Kind.LOG:
			return ScatterMeshes.build_log(mesh_seed, _snow)
		TerrainScatter.Kind.TUFT:
			return ScatterMeshes.build_tuft(mesh_seed, variant, _snow * 0.3)
	return ScatterMeshes.build_serac(mesh_seed, variant)


## A copy of a mesh drawn in towards its axis (see SHADOW_SHRINK)
func _drawn_in(mesh: Mesh) -> Mesh:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in range(vertices.size()):
		vertices[i] *= SHADOW_SHRINK
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var copy := ArrayMesh.new()
	copy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return copy


func _material_for(kind: int) -> Material:
	match kind:
		TerrainScatter.Kind.BOULDER, TerrainScatter.Kind.ROCK:
			return _rock_material
		TerrainScatter.Kind.SERAC:
			return _ice_material
	return _foliage_material


# =============================================================================
# SETS AND RINGS
# =============================================================================

## Rings of a kind, from the camera outwards: [look, from, to (metres), shadow]
func _rings_for(kind: int, authored: bool) -> Array[Array]:
	var shade: float = _reach["shade"]
	if EnvironmentVisuals.detect_rendering_method() == "forward_plus":
		shade = SHADE_FORWARD
	var off := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var on := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var only := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	match kind:
		TerrainScatter.Kind.CONIFER:
			if authored:
				return [[Look.NEAR, 0.0, _reach["trees"], on], [Look.FAR, _reach["trees"], INF, off]]
			return [[Look.NEAR, 0.0, _reach["trees"], off], [Look.FAR, _reach["trees"], _reach["trees_distant"], off],
				[Look.DISTANT, _reach["trees_distant"], INF, off], [Look.SHADOW, 0.0, shade, only]]
		TerrainScatter.Kind.BOULDER:
			if authored:
				return [[Look.NEAR, 0.0, _reach["boulders"], on], [Look.FAR, _reach["boulders"], INF, off]]
			return [[Look.NEAR, 0.0, _reach["boulders"], on], [Look.FAR, _reach["boulders"], _reach["boulders_distant"], off],
				[Look.DISTANT, _reach["boulders_distant"], INF, off]]
		# Of these there are so few that a second ring costs more than it saves
		TerrainScatter.Kind.SERAC:
			return [[Look.NEAR, 0.0, INF, on]]
		TerrainScatter.Kind.SNAG:
			return [[Look.NEAR, 0.0, _reach["snags_near"], on], [Look.FAR, _reach["snags_near"], _reach["snags"], on]]
		TerrainScatter.Kind.SHRUB:
			return [[Look.NEAR, 0.0, _reach["shrubs_near"], on], [Look.FAR, _reach["shrubs_near"], _reach["shrubs"], on]]
		TerrainScatter.Kind.LOG:
			return [[Look.NEAR, 0.0, _reach["logs"], on]]
		TerrainScatter.Kind.ROCK:
			return [[Look.NEAR, 0.0, _reach["rocks"], off]]
	return [[Look.NEAR, 0.0, _reach["tufts"], off]]


## Take over the objects of a mountain (world: the ground they stand on)
func show_objects(objects: Array[TerrainScatter.ScatterObject], world: AABB) -> void:
	_world = world
	_tiles_wide = maxi(1, ceili(world.size.x / TILE))
	_tiles_deep = maxi(1, ceili(world.size.z / TILE))
	# Sort by kind, variant and map tile: one number each, the index at the end
	var order := PackedInt64Array()
	order.resize(objects.size())
	for index in range(objects.size()):
		var obj := objects[index]
		var tile := int((obj.position.z - world.position.z) / TILE) * _tiles_wide + int((obj.position.x - world.position.x) / TILE)
		if obj.kind == TerrainScatter.Kind.BOULDER and obj.size < SMALL_BOULDER:
			tile += SMALL_TILES
		order[index] = ((obj.kind * 16 + obj.variant) << 48) | (tile << 24) | index
	order.sort()
	_set_of.resize(objects.size())
	_place_of.resize(objects.size())
	var first := 0
	while first < order.size():
		var mesh_key := order[first] >> 48
		var past := order.bsearch((mesh_key + 1) << 48)
		_add_set(int(mesh_key) / 16, int(mesh_key) % 16, objects, order.slice(first, past))
		first = past


## The nodes that draw one mesh variant (members: numbered as in show_objects)
func _add_set(kind: int, variant: int, objects: Array[TerrainScatter.ScatterObject], members: PackedInt64Array) -> void:
	var draw_set := DrawSet.new()
	draw_set.kind = kind
	draw_set.variant = variant
	draw_set.tiles.resize(members.size())
	draw_set.members.resize(members.size())
	for n in range(members.size()):
		draw_set.tiles[n] = (members[n] >> 24) & 0xFFFFFF
		draw_set.members[n] = members[n] & 0xFFFFFF
		_set_of[draw_set.members[n]] = draw_sets.size()
		_place_of[draw_set.members[n]] = n
	# Always in view: a ring lies round the camera, and the far ones go right
	# round the mountain
	var everywhere := _world.grow(20.0)
	var buffers := {}
	draw_set.authored = _mesh_for(kind, variant, Look.NEAR)["authored"]
	for spec in _rings_for(kind, draw_set.authored):
		var info := _mesh_for(kind, variant, spec[0])
		var fit: Transform3D = info["fit"]
		if not buffers.has(fit):
			buffers[fit] = _transform_buffer(objects, members, fit)
		var ring := Ring.new()
		ring.look = spec[0]
		ring.inner = spec[1]
		ring.outer = spec[2]
		ring.fit = fit
		ring.transforms = buffers[fit]
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = info["mesh"]
		ring.instance = MultiMeshInstance3D.new()
		ring.instance.name = "%s_%d_%s" % [TerrainScatter.KIND_NAMES[kind], variant, LOOK_NAMES[ring.look]]
		ring.instance.multimesh = multimesh
		ring.instance.cast_shadow = spec[3]
		ring.instance.custom_aabb = everywhere
		if not bool(info["authored"]):
			ring.instance.material_override = _material_for(kind)
		draw_set.rings.append(ring)
		add_child(ring.instance)
	draw_sets.append(draw_set)


## MultiMesh buffer (12 floats per instance: the rows of its matrix)
func _transform_buffer(objects: Array[TerrainScatter.ScatterObject], members: PackedInt64Array, fit: Transform3D) -> PackedFloat32Array:
	var buffer := PackedFloat32Array()
	buffer.resize(members.size() * 12)
	var plain := fit == Transform3D.IDENTITY
	var o := 0
	for member in members:
		var obj := objects[member & 0xFFFFFF]
		var placed := Transform3D(obj.basis * obj.size, obj.position)
		if not plain:
			placed = placed * fit
		var x := placed.basis.x
		var y := placed.basis.y
		var z := placed.basis.z
		buffer[o] = x.x
		buffer[o + 1] = y.x
		buffer[o + 2] = z.x
		buffer[o + 3] = placed.origin.x
		buffer[o + 4] = x.y
		buffer[o + 5] = y.y
		buffer[o + 6] = z.y
		buffer[o + 7] = placed.origin.y
		buffer[o + 8] = x.z
		buffer[o + 9] = y.z
		buffer[o + 10] = z.z
		buffer[o + 11] = placed.origin.z
		o += 12
	return buffer


## Objects that have come down with the ground under them (index -> metres added
## to their height) are drawn where they are now, over the next few frames
func lower(moved: Dictionary) -> void:
	var places := {}
	for index: int in moved:
		var at := _set_of[index]
		if not places.has(at):
			places[at] = PackedInt32Array()
		places[at].append(_place_of[index])
	for at: int in places:
		var draw_set := draw_sets[at]
		# Rings whose meshes fit alike share one buffer
		var lowered := {}
		for ring in draw_set.rings:
			if not lowered.has(ring.fit):
				for n: int in places[at]:
					ring.transforms[n * 12 + 7] += moved[draw_set.members[n]]
				lowered[ring.fit] = ring.transforms
			ring.transforms = lowered[ring.fit]
		if not draw_set.lowered:
			draw_set.lowered = true
			_lowered.append(draw_set)


# =============================================================================
# FOLLOWING THE CAMERA
# =============================================================================

## Draw the rings round this point (a camera's position) at once
func focus_on(point: Vector3) -> void:
	_set_focus(point, point)
	for draw_set in draw_sets:
		_fill_rings(draw_set)
	_next_set = draw_sets.size()


func _set_focus(point: Vector3, wide_point: Vector3) -> void:
	_focus = point
	_wide_focus = wide_point
	_ring_rows.clear()
	_next_set = 0


## Hand each ring of a set the instances that lie in it now
func _fill_rings(draw_set: DrawSet) -> void:
	var tiles := draw_set.tiles
	var small := tiles.bsearch(SMALL_TILES)
	for ring in draw_set.rings:
		var cuts := _cuts(tiles, 0, small, 0, ring.inner, ring.outer)
		if small < tiles.size():
			cuts.append_array(_cuts(tiles, small, tiles.size(), SMALL_TILES, ring.inner, minf(ring.outer, _reach["small_boulders"])))
		if cuts == ring.cuts and not draw_set.lowered:
			continue
		ring.cuts = cuts
		var drawn := PackedFloat32Array()
		for c in range(0, cuts.size(), 2):
			if cuts[c + 1] > cuts[c]:
				drawn.append_array(ring.transforms.slice(cuts[c] * 12, cuts[c + 1] * 12))
		ring.instance.visible = not drawn.is_empty()
		ring.instance.multimesh.instance_count = drawn.size() / 12
		if not drawn.is_empty():
			ring.instance.multimesh.buffer = drawn
	draw_set.lowered = false


## Which of the instances from first to last, whose tiles are counted from
## count_from, lie between two circles: they are cut where the rows of the inner
## circle begin and end, and, unless the ring goes on for ever, those of the
## outer one
func _cuts(tiles: PackedInt32Array, first: int, last: int, count_from: int, inner: float, outer: float) -> PackedInt32Array:
	if outer <= inner:
		return PackedInt32Array()
	var within := _index_ranges(tiles, inner, count_from)
	if is_inf(outer):
		var cuts := PackedInt32Array([first])
		cuts.append_array(within)
		cuts.append(last)
		return cuts
	if within.is_empty():
		return _index_ranges(tiles, outer, count_from)
	return _between(_index_ranges(tiles, outer, count_from), within)


## The tiles within a radius of the focus (the wide one from WIDE on): first and
## past-the-last tile of each row. From high above (the drone) the circle on the
## ground is smaller
func _rows_within(radius: float) -> PackedInt32Array:
	if _ring_rows.has(radius):
		return _ring_rows[radius]
	var rows := PackedInt32Array()
	var middle := _focus if radius < WIDE else _wide_focus
	var above := maxf(middle.y - _world.end.y, 0.0)
	var service := ServiceLocator.get_service("TerrainService") as TerrainService
	if service != null and service.has_terrain_at(middle):
		above = maxf(middle.y - service.get_height_at(middle), 0.0)
	var across := sqrt(maxf(radius * radius - above * above, 0.0)) / TILE
	var fx := (middle.x - _world.position.x) / TILE - 0.5
	var fz := (middle.z - _world.position.z) / TILE - 0.5
	for z in range(maxi(ceili(fz - across), 0), mini(floori(fz + across), _tiles_deep - 1) + 1):
		var dz := float(z) - fz
		var half := sqrt(maxf(across * across - dz * dz, 0.0))
		var left := clampi(ceili(fx - half), 0, _tiles_wide)
		var right := clampi(floori(fx + half) + 1, left, _tiles_wide)
		rows.append(z * _tiles_wide + left)
		rows.append(z * _tiles_wide + right)
	_ring_rows[radius] = rows
	return rows


## First and past-the-last instance in each row of the circle
func _index_ranges(tiles: PackedInt32Array, radius: float, count_from: int) -> PackedInt32Array:
	var ranges := PackedInt32Array()
	if radius > 0.0:
		for tile in _rows_within(radius):
			ranges.append(tiles.bsearch(tile + count_from))
	return ranges


## Ranges of the outer circle with those of the inner one, which lies inside it,
## taken out
func _between(outer: PackedInt32Array, inner: PackedInt32Array) -> PackedInt32Array:
	var cuts := PackedInt32Array()
	var n := 0
	for r in range(0, outer.size(), 2):
		cuts.append(outer[r])
		while n < inner.size() and inner[n + 1] <= outer[r + 1]:
			if inner[n] >= outer[r]:
				cuts.append(inner[n])
				cuts.append(inner[n + 1])
			n += 2
		cuts.append(outer[r + 1])
	return cuts
