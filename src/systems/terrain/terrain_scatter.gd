class_name TerrainScatter
extends Node3D
## Everything that stands and lies on the mountain: forest with krummholz and
## dead snags at its upper edge and logs on its floor, boulder fields, talus and
## single blocks as big as a hut, stones, tufts of grass and heather, and séracs
## in the icefalls.
##
## What can be seen from afar is known for the whole mountain once it is loaded:
## every tree (ScatterForest) and every big block (ScatterLayout). The rest, and
## all colliders, exist only near the climber, chunk by chunk (ScatterChunk),
## when TerrainDetail asks for them. What stands where depends on the mountain
## alone (ScatterGround):
##   - forest grows below a treeline set by the mountain's climate, in dense
##     stands with clearings between them. Steep snow, where avalanches run,
##     stays open
##   - boulders lie thick on scree and broken rock and as talus under cliffs; on
##     snow they come in groups with open slope between them: a landmark block
##     with its splinters round it, a field, a train running down the fall line
##   - séracs stand on the steep ice of the glacier, clear of every crevasse
##   - blocks as big as a house and clusters of big ones stand where the route
##     passes: the marks one sees from afar
##   - the gates of the route are left open between rows of trees or boulders
##   - the view from the normal route is filled: where a part of it lacks
##     something, clumps of trees or blocks are added, and stones, heather and
##     knee-high blocks lie in loose groups near the line. What has a collider
##     keeps CORRIDOR_CLEARANCE from it, and off the lips and where one lands
##   - two colliders always leave room to walk between them, unless they belong
##     to the same block
##
## ScatterRings draws them, round the camera: full meshes close by, cheap ones
## further off.
##
## Tree trunks, snags, logs, séracs and boulders over ~0.9 m have colliders on
## OBSTACLE_LAYER: the climber walks round them, and hitting one at speed hurts
## (PlayerController). Blocks and séracs stop them where the rock is seen
## (SHAPED_FROM). The owner of each shape is its ScatterObject. Blocks that
## would hide the climber are on the terrain's layer as well: the camera stays on
## this side of them, and the drone flies round them.
##
## Made by TerrainService while a mountain loads (start_mountain, mountain_step),
## before terrain_loaded is emitted, so maps and anchors can use it straight away.
## Where the ground is lowered later (the bed of an avalanche) things come down
## with it, anywhere on the mountain.

# =============================================================================
# CONSTANTS
# =============================================================================

enum Kind { CONIFER, SNAG, SHRUB, BOULDER, ROCK, LOG, TUFT, SERAC }

const KIND_NAMES := {
	Kind.CONIFER: "conifer",
	Kind.SNAG: "snag",
	Kind.SHRUB: "shrub",
	Kind.BOULDER: "boulder",
	Kind.ROCK: "rock",
	Kind.LOG: "log",
	Kind.TUFT: "tuft",
	Kind.SERAC: "serac",
}

## Mesh variants per kind
const VARIANTS := {
	Kind.CONIFER: 6,
	Kind.SNAG: 2,
	Kind.SHRUB: 3,
	Kind.BOULDER: 9,
	Kind.ROCK: 4,
	Kind.LOG: 2,
	Kind.TUFT: 2,
	Kind.SERAC: 3,
}
## So many of the boulders and stones are bare, for scree and rock; the others
## are capped with snow and lie on it
const BARE_VARIANTS := {
	Kind.BOULDER: 4,
	Kind.ROCK: 2,
}

## Which conifers (ScatterMeshes.Conifer, also the variant) stand where: at the
## forest's upper edge and beyond, where young trees grow, and in the forest
const STORM_TREES: Array[int] = [
	ScatterMeshes.Conifer.FLAGGED, ScatterMeshes.Conifer.FLAGGED, ScatterMeshes.Conifer.FLAGGED,
	ScatterMeshes.Conifer.BROKEN, ScatterMeshes.Conifer.SPRUCE,
]
const YOUNG_TREES: Array[int] = [
	ScatterMeshes.Conifer.PINE, ScatterMeshes.Conifer.PINE, ScatterMeshes.Conifer.SPRUCE,
	ScatterMeshes.Conifer.FIR, ScatterMeshes.Conifer.LADEN,
]
const FOREST_TREES: Array[int] = [
	ScatterMeshes.Conifer.SPRUCE, ScatterMeshes.Conifer.SPRUCE, ScatterMeshes.Conifer.SPRUCE,
	ScatterMeshes.Conifer.FIR, ScatterMeshes.Conifer.FIR, ScatterMeshes.Conifer.LADEN, ScatterMeshes.Conifer.LADEN,
	ScatterMeshes.Conifer.PINE, ScatterMeshes.Conifer.BROKEN,
]
## Where the storms blow to (unit, xz): flagged trees and mats of krummholz
## stream that way (they are made to stream towards +X)
const LEE := Vector2(-0.6, 0.8)
const MAT_SHRUB := 1

## Physics layer for obstacles (layer 3; the player's mask includes it, the rays
## of the camera and of the drone's steering do not)
const OBSTACLE_LAYER := 4
## The terrain's layer, where those rays look. A boulder or a sérac whose collider
## is at least so high (metres) is on it too: behind anything lower the climber
## can still be seen, and trunks are too thin to hide them
const TERRAIN_LAYER := 1
const SIGHT_BLOCK_HEIGHT := 1.4

## Metres kept between the normal route's line and the edge of a collider, and
## of a small thing without one (a stone, a tuft). A tree's branches keep
## BRANCH_CLEARANCE too
const CORRIDOR_CLEARANCE := 3.5
const SMALL_CLEARANCE := 1.2
const BRANCH_CLEARANCE := 1.4

## The summit plateau and the middle of base camp stay empty (metres from the
## centre to the edge of an object, with a collider and without); trees keep
## further from the tents
const SUMMIT_CLEARANCE := 12.0
const SUMMIT_SMALL_CLEARANCE := 9.5
const BASE_CAMP_CLEARANCE := 16.5
const BASE_CAMP_SMALL_CLEARANCE := 11.0
const BASE_CAMP_TREE_CLEARANCE := 19.0
## Round the high camp (HighCamp) the snow is free up to where a climber sets out,
## and of small things as far as the tent and its platform reach
const HIGH_CAMP_CLEARANCE := 8.0
const HIGH_CAMP_SMALL_CLEARANCE := 3.5

## Between two colliders there is always room to walk through (metres; the
## climber is 0.6 wide)
const WALK_GAP := 1.3

## (so that the gap holds between two chunks too without a question, what is made
## near the climber keeps half of it from the edge of its own)
const CHUNK_EDGE := 0.65

## Steepest ground each thing rests on (deg)
const MAX_TREE_SLOPE := 38.0
const MAX_BOULDER_SLOPE := 42.0
const MAX_LANDMARK_SLOPE := 33.0
## (stones stick out of bare rock and scree that is steeper still)
const MAX_ROCK_SLOPE := 54.0
const MAX_SERAC_SLOPE := 46.0
## No tree stands on the very edge of a step higher than this (metres)
const MAX_STEP_UNDER_TRUNK := 0.5

## A slab or a wedge of rock is at most so big (metres)
const FLAT_BOULDER := 3.5

## Boulders at least this big (metres) get a collider
const MIN_COLLIDER_BOULDER := 0.9
## From this size on (metres) the colliders of boulders and séracs have the shape
## of their mesh and lean with it: a block as big as a hut on a slope stands
## metres to one side of an upright cylinder round its middle, and the climber
## would walk into the rock there and be stopped in the open here. Smaller ones
## make do with the cylinder, which costs the physics less
const SHAPED_FROM := 1.4

## Séracs stand where the ice is steeper than this (deg), single blocks that came
## down from them lie on gentler ice as well. They keep this far from the edge of
## any crevasse, open or bridged (metres)
const SERAC_MIN_SLOPE := 25.0
const STRAY_SERAC_SLOPE := 12.0
const SERAC_CREVASSE_CLEARANCE := 4.0
## Room between two séracs: the icefall can be threaded (metres)
const SERAC_GAP := 3.0

## How high the last single trees stand (fraction of the elevation range), from
## the coldest climate to the mildest in even steps: 350 to 450 m above base camp
## on all of them, for the colder a mountain is the higher it is. Its upper half
## is open
const TREELINES: Array[float] = [0.33, 0.39, 0.45, 0.51, 0.58]

## What lies broad on the ground comes down with it so far out from its middle
## (share of its footprint)
const REACH_IN_GROUND := 0.7

## No tree's branches reach further out than this (metres)
const MAX_BRANCHES := 5.0

## The squares of the room kept for the trunks and big blocks of the whole
## mountain (metres)
const ROOM_STEP := 8.0

## How hard the trees sway in each strength of wind (0-1)
const WIND_AMPLITUDE := {
	GameEnums.WindStrength.CALM: 0.05,
	GameEnums.WindStrength.LIGHT: 0.2,
	GameEnums.WindStrength.MODERATE: 0.4,
	GameEnums.WindStrength.STRONG: 0.65,
	GameEnums.WindStrength.GALE: 0.9,
	GameEnums.WindStrength.SEVERE: 1.0,
}


# =============================================================================
# DATA
# =============================================================================

## One placed object
class ScatterObject:
	var kind: int = TerrainScatter.Kind.CONIFER
	var variant: int = 0
	## Ground contact point (base of the trunk, centre of the boulder's
	## footprint, middle of the log)
	var position: Vector3 = Vector3.ZERO
	## Height (trees, shrubs, snags, séracs), width (boulders, stones, tufts) or
	## length (logs), metres
	var size: float = 1.0
	var basis: Basis = Basis.IDENTITY
	## Collider radius and height (0 = no collider). A log's collider lies along it.
	## For one shaped like its mesh this is about the room it takes up
	var collider_radius: float = 0.0
	var collider_height: float = 0.0
	## Radius covered on the ground: a tree's lowest branches, a boulder's outline
	var footprint: float = 1.0
	## Height it was placed at, whatever has become of the ground since
	var placed_height: float = 0.0
	## Its shape's owner id in the static body it belongs to (-1 = no collider)
	var shape_owner: int = -1
	## Where ScatterRings keeps it
	var draw_place: Vector2i = Vector2i(-1, -1)

	func is_tree() -> bool:
		return kind == TerrainScatter.Kind.CONIFER or kind == TerrainScatter.Kind.SNAG or kind == TerrainScatter.Kind.SHRUB

	## Has its collider the shape of its mesh?
	func is_shaped() -> bool:
		return (kind == TerrainScatter.Kind.BOULDER or kind == TerrainScatter.Kind.SERAC) and size >= TerrainScatter.SHAPED_FROM

	## Broad and high enough that the climber cannot be seen behind it?
	func hides_climber() -> bool:
		return (kind == TerrainScatter.Kind.BOULDER or kind == TerrainScatter.Kind.SERAC) and collider_height >= TerrainScatter.SIGHT_BLOCK_HEIGHT

	func get_kind_name() -> String:
		return TerrainScatter.KIND_NAMES.get(kind, "object")

	## Metres (XZ) from a point to its middle, for a log to the nearest part of it
	func distance_to(point: Vector2) -> float:
		var centre := Vector2(position.x, position.z)
		if kind != TerrainScatter.Kind.LOG:
			return point.distance_to(centre)
		var half := Vector2(basis.x.x, basis.x.z) * size * 0.5
		return point.distance_to(Geometry2D.get_closest_point_to_segment(point, centre - half, centre + half))


# =============================================================================
# STATE
# =============================================================================

## Build scatter at all (tests and benchmarks may switch it off)
@export var enabled: bool = true

## Where authored replacement meshes live (see ScatterMeshes.load_override)
@export var override_directory: String = "res://assets/scatter"

## Everything that is known to stand on the mountain, gathered anew each time it
## is asked for: every tree and every big block, and near the climber all else.
## For the trees of a whole mountain get_tree_points() is far cheaper
var objects: Array[ScatterObject]:
	get = _gather_objects

## TerrainService.load_serial this scatter was built for (-1 = none)
var built_serial: int = -1

## Snow dusting on the meshes (0-1), the treeline as a fraction of the
## terrain's elevation range, and how mild the climate is (0 cold giant, 1 mild
## peak), for the current mountain
var snow_amount: float = 0.5
var treeline_fraction: float = 0.5
var warmth: float = 0.5

var terrain_service: TerrainService = null

## What is known of the whole mountain: the ground as the scatter sees it, its
## trees, its big blocks with the plan for all other stones, and where there is
## room among the colliders of these
var ground: ScatterGround = null
var forest: ScatterForest = null
var layout: ScatterLayout = null
var room: ScatterRoom = null

## Draws them all (node "ScatterMeshes")
var rings: ScatterRings = null

## The chunks near the climber (Vector2i, counted from the north-western one, ->
## ScatterChunk), some of them still being made
var _chunks: Dictionary = {}
## Shapes for the colliders, by size: most objects share theirs
var _shapes: Dictionary = {}

## Chunks on which the ground is not as it was
var _changed_squares: Dictionary = {}
## The terrain service's key of the north-western vertex
var _corner: Vector2i = Vector2i.ZERO

## What is left to do for a new mountain, and the time it has taken so far
var _steps: Array[Callable] = []
var _next_square: int = 0
var _step_usec: int = 0

var _wind_strength: float = 0.3
var _wind_direction: Vector2 = Vector2.RIGHT
## (Under a clear sky at noon, until EnvironmentVisuals says otherwise)
var _snow_light: Vector3 = Vector3(0.096, 0.154, 0.303)
var _seed: int = 0


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	name = "TerrainScatter"
	add_to_group(BrowserHost.DRAW_AHEAD)
	if not EventBus.wind_changed.is_connected(_on_wind_changed):
		EventBus.wind_changed.connect(_on_wind_changed)


## Heard here, not by the rings: a mountain is often built while it blows already
func _on_wind_changed(strength: GameEnums.WindStrength, direction: Vector3) -> void:
	_wind_strength = float(WIND_AMPLITUDE.get(strength, 0.3))
	var flat := Vector2(direction.x, direction.z)
	if flat.length_squared() > 0.0001:
		_wind_direction = flat.normalized()
	if rings != null:
		rings.set_wind(_wind_strength, _wind_direction)


## Told by EnvironmentVisuals, and kept here for the next mountain
func set_snow_light(light: Vector3) -> void:
	_snow_light = light
	if rings != null:
		rings.set_snow_light(light)


## For BrowserHost.rehearse
func get_drawn_later() -> Array[GeometryInstance3D]:
	return rings.get_drawn_later() if rings != null else [] as Array[GeometryInstance3D]


# =============================================================================
# A NEW MOUNTAIN
# =============================================================================

## All at once for the mountain loaded in the service: what is known of the whole
## of it, and again the detail of the chunks that had theirs
func rebuild(service: TerrainService) -> void:
	terrain_service = service
	var had := _chunks.keys()
	start_mountain()
	while not mountain_step(TerrainDetail.NEVER):
		pass
	for square: Vector2i in had:
		if enabled:
			detail_step(square + service.first_chunk, TerrainDetail.NEVER)


## The ground is there, nothing else has happened on it yet: take it over. The
## work begins with mountain_step()
func start_mountain() -> void:
	clear()
	var service := get_parent() as TerrainService
	if service != null:
		terrain_service = service
	service = terrain_service
	if not enabled or service == null or service.grid == null or service.grid.is_empty():
		built_serial = service.load_serial if service != null else -1
		return
	var started := Time.get_ticks_usec()
	_seed = hash(service.current_mountain + "/scatter")
	_read_climate(service.current_mountain)

	rings = ScatterRings.new()
	rings.name = "ScatterMeshes"
	rings.prepare(MountainPalette.for_mountain(service.current_mountain), snow_amount, _seed, override_directory)
	rings.set_wind(_wind_strength, _wind_direction)
	rings.set_snow_light(_snow_light)
	add_child(rings)

	ground = ScatterGround.new()
	ground.rings = rings
	ground.read(service, _seed, warmth, lerpf(service.grid.lowest, service.grid.highest, treeline_fraction))
	rings.begin(ground)
	_corner = service.vertex_key(ground.origin)
	room = ScatterRoom.new(ground.origin, ground.grid.extent(), ROOM_STEP)
	forest = ScatterForest.new()
	forest.begin(ground, room)
	layout = ScatterLayout.new()
	_next_square = 0
	_steps = [rings.make_meshes, _look_for_the_high_camp, _grow_noise, ground.measure_route, _begin_layout, layout.step, _plant, _show]
	_step_usec = Time.get_ticks_usec() - started

	if not service.terrain_updated.is_connected(_on_terrain_updated):
		service.terrain_updated.connect(_on_terrain_updated)


## Go on with the whole mountain. True when it is done
func mountain_step(budget_us: int) -> bool:
	var started := Time.get_ticks_usec()
	var until := started + budget_us
	while not _steps.is_empty():
		if _steps[0].call(until):
			_steps.pop_front()
		if Time.get_ticks_usec() >= until:
			break
	_step_usec += Time.get_ticks_usec() - started
	if not _steps.is_empty():
		return false
	if forest != null and built_serial != terrain_service.load_serial:
		_finish()
	return true


## Its place is known before anything else has one
func _look_for_the_high_camp(_until: int) -> bool:
	ground.keep_the_high_camp_free(HighCamp.place_on(terrain_service))
	return true


func _grow_noise(_until: int) -> bool:
	if ground.stands.is_empty():
		ground.grow_stands()
		return false
	ground.grow_fields()
	return true


func _begin_layout(_until: int) -> bool:
	var stretches: Array = terrain_service.procedural_result.stretches if terrain_service.procedural_result != null else []
	layout.begin(ground, room, forest, _seed, terrain_service.start_position, terrain_service.goal_position, stretches)
	return true


## The trees, chunk by chunk, and whatever else is known by now for the rings
func _plant(until: int) -> bool:
	var squares := ground.grid.squares
	while _next_square < squares.x * squares.y:
		var square := Vector2i(_next_square % squares.x, _next_square / squares.x)
		forest.plant_chunk(square, hash([_seed, "trees", square.x, square.y]))
		rings.add_known(square, forest, forest.chunk_first[_next_square], forest.chunk_first[_next_square + 1], layout.blocks.get(square, []))
		_next_square += 1
		if Time.get_ticks_usec() >= until:
			return false
	return true


func _show(_until: int) -> bool:
	rings.show_known()
	return true


func _finish() -> void:
	built_serial = terrain_service.load_serial
	rings.focus_on(terrain_service.start_position)
	var counts := count_by_kind()
	var summary := PackedStringArray()
	for kind in [Kind.CONIFER, Kind.SNAG, Kind.SHRUB, Kind.BOULDER, Kind.SERAC]:
		if counts[kind] > 0:
			summary.append("%d %ss" % [counts[kind], KIND_NAMES[kind]])
	print("[TerrainScatter] %s: %s in %d ms (treeline at %.0f%%)" % [
		terrain_service.current_mountain, ", ".join(summary), _step_usec / 1000, treeline_fraction * 100.0
	])


## Remove every object, mesh and collider
func clear() -> void:
	for chunk: ScatterChunk in _chunks.values():
		chunk.drop()
	_chunks.clear()
	_shapes.clear()
	_changed_squares.clear()
	_steps.clear()
	# Detach before freeing: the rebuilt node takes the same name this frame
	if rings != null and is_instance_valid(rings):
		remove_child(rings)
		rings.queue_free()
	rings = null
	ground = null
	forest = null
	layout = null
	room = null
	built_serial = -1


## Whatever is drawn at random here depends on this and the place alone
func get_seed() -> int:
	return _seed


## The climate sets the treeline and the snow on the branches: a mild peak is
## wooded well up its flanks, a cold giant has stunted trees at its foot
func _read_climate(mountain_id: String) -> void:
	var temperature := -12.0
	var db := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	if db != null:
		var mountain := db.get_mountain(mountain_id)
		if mountain != null:
			temperature = mountain.typical_temperature
	warmth = clampf((temperature + 25.0) / 20.0, 0.0, 1.0)
	var step := warmth * float(TREELINES.size() - 1)
	var below := mini(int(step), TREELINES.size() - 2)
	treeline_fraction = lerpf(TREELINES[below], TREELINES[below + 1], step - float(below))
	snow_amount = clampf(0.35 + 0.65 * (1.0 - warmth), 0.3, 1.0)


# =============================================================================
# DETAIL NEAR THE CLIMBER
# =============================================================================

## Go on with what lies and grows on a chunk. True when it is all there
func detail_step(coords: Vector2i, budget_us: int) -> bool:
	var until := Time.get_ticks_usec() + budget_us
	# (The mountain as a whole comes first)
	if not _steps.is_empty() and not mountain_step(budget_us) or has_detail(coords):
		return _steps.is_empty()
	var square := coords - terrain_service.first_chunk
	var chunk: ScatterChunk = _chunks.get(square)
	if chunk == null:
		chunk = ScatterChunk.new(self, square)
		_chunks[square] = chunk
	return chunk.work(until)


func has_detail(coords: Vector2i) -> bool:
	if ground == null:
		return true
	if not _steps.is_empty():
		return false
	var square := coords - terrain_service.first_chunk
	if not ground.grid.has_square(square):
		return true
	var chunk: ScatterChunk = _chunks.get(square)
	return chunk != null and chunk.is_done()


func drop_detail(coords: Vector2i) -> void:
	if terrain_service == null:
		return
	var square := coords - terrain_service.first_chunk
	if _chunks.has(square):
		(_chunks[square] as ScatterChunk).drop()
		_chunks.erase(square)


## What an object's collider is made of: a hull for each solid of a block, a box
## for a log, a cylinder for anything else. Sizes are rounded to a few steps, so
## most objects share their shapes with others of their size
func shapes_of(obj: ScatterObject) -> Array[Shape3D]:
	# All that is round shares its cylinders
	var key := Vector3i(-1, roundi(obj.collider_radius * 100.0), roundi(obj.collider_height * 10.0))
	if obj.is_shaped():
		key = Vector3i(obj.kind, obj.variant, roundi(obj.size * 10.0))
	elif obj.kind == Kind.LOG:
		key = Vector3i(obj.kind, roundi(obj.collider_radius * 100.0), roundi(obj.size * 10.0))
	if _shapes.has(key):
		return _shapes[key]
	var shapes: Array[Shape3D] = []
	if obj.is_shaped():
		var to_size := Transform3D(Basis.from_scale(Vector3.ONE * snappedf(obj.size, 0.1)), Vector3.ZERO)
		for solid in rings.solids_of(obj.kind, obj.variant):
			var hull := ConvexPolygonShape3D.new()
			hull.points = to_size * solid
			shapes.append(hull)
	elif obj.kind == Kind.LOG:
		var box := BoxShape3D.new()
		box.size = Vector3(obj.size, obj.collider_height, obj.collider_radius * 2.0)
		shapes.append(box)
	else:
		var cylinder := CylinderShape3D.new()
		cylinder.radius = obj.collider_radius
		cylinder.height = obj.collider_height
		shapes.append(cylinder)
	_shapes[key] = shapes
	return shapes


# =============================================================================
# WHEN THE GROUND CHANGES
# =============================================================================

## The slab that slides off takes the snow away under everything that stood on
## it: whatever stands there comes down with the ground, near the climber or not.
## Debris rises round the foot of things and lifts none of them. Reckoned from the
## height each was placed at and all that has changed since, so that a mountain
## put back as it was left looks as it did
func _on_terrain_updated() -> void:
	if terrain_service == null or not terrain_service.modified or built_serial != terrain_service.load_serial or forest == null:
		return
	const STEP := TerrainOverview.STEP
	var wide := ground.nodes.x
	var changed := {}
	for key in terrain_service.changed_vertices:
		changed[(key.y - _corner.y) / STEP * wide + (key.x - _corner.x) / STEP] = true
	# What reaches into the ground that changed now stands there or next to it. (A
	# tree has only its foot in it, on a triangle that ends at the next node)
	var round_it := {}
	var under_trees := {}
	for node: int in changed:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				round_it[node + dz * wide + dx] = true
				if dz < 1 and dx < 1:
					under_trees[node + dz * wide + dx] = true
	var area := terrain_service.changed_area.grow(ground.cell)
	var now := terrain_service.grid.heights
	var squares := {}
	var moved := {}
	for node: int in round_it:
		if node < 0 or node >= wide * ground.nodes.y:
			continue
		var middle := ground.origin + (Vector2(node % wide, node / wide) + Vector2(0.5, 0.5)) * ground.node_step
		var square := ground.square_of(middle)
		squares[square] = true
		if under_trees.has(node):
			for tree in forest.at_node(node):
				_lower_tree(tree, square, now, moved)
	for square: Vector2i in squares:
		_changed_squares[square] = true
		var chunk: ScatterChunk = _chunks.get(square)
		for obj: ScatterObject in _lying_on(square, chunk):
			var place := Vector2(obj.position.x, obj.position.z)
			if area.grow(obj.footprint * REACH_IN_GROUND).has_point(place) and round_it.has(ground.node_of(place)):
				_move_object(obj, square, chunk, obj.placed_height + _lowered_under(obj, now), moved)
	rings.touch(moved)


## The big blocks of a chunk, and whatever is made of its detail so far but the
## trees of the forest
func _lying_on(square: Vector2i, chunk: ScatterChunk) -> Array[ScatterObject]:
	var all: Array[ScatterObject] = []
	if chunk != null:
		var number := square.y * ground.grid.squares.x + square.x
		all.append_array(chunk.objects.slice(forest.chunk_first[number + 1] - forest.chunk_first[number]))
	# (one that has only just been begun does not have its blocks yet)
	if chunk == null or chunk.known == 0:
		all.append_array(layout.blocks.get(square, []))
	return all


## The ground is again as it was at first: so is all that stands on it
func undo_changes() -> void:
	if forest == null:
		return
	var moved := {}
	for tree: int in forest.get_lowered():
		var place := forest.places[tree]
		_lower_tree(tree, ground.square_of(Vector2(place.x, place.z)), ground.grid.heights, moved)
	for square: Vector2i in _changed_squares:
		var chunk: ScatterChunk = _chunks.get(square)
		for obj: ScatterObject in _lying_on(square, chunk):
			_move_object(obj, square, chunk, obj.placed_height, moved)
	_changed_squares.clear()
	rings.touch(moved)


func has_ground_changed(square: Vector2i) -> bool:
	return _changed_squares.has(square)


## Bring something new down to where the ground is by now
func settle(obj: ScatterObject) -> void:
	obj.position.y = obj.placed_height + _lowered_under(obj, terrain_service.grid.heights)


## moved: the sets of the rings in which something moves (Vector3i: number of the
## set, chunk)
func _lower_tree(tree: int, square: Vector2i, now: PackedFloat32Array, moved: Dictionary) -> void:
	var place := forest.places[tree]
	var by := ground.lowered_at(Vector2(place.x, place.z), now)
	if not forest.lower(tree, by):
		return
	var number := rings.set_number(forest.kind_of(tree), forest.variant_of(tree))
	rings.move(square, Vector2i(number, forest.draw_places[tree]), true, forest.places[tree].y - place.y)
	moved[Vector3i(number, square.x, square.y)] = true
	# The object that stands for it near the climber (they come first in a chunk,
	# in the forest's order)
	var chunk: ScatterChunk = _chunks.get(square)
	if chunk == null:
		return
	var n := tree - forest.chunk_first[square.y * ground.grid.squares.x + square.x]
	if n < chunk.objects.size():
		chunk.objects[n].position = forest.places[tree]
		chunk.seat_collider(chunk.objects[n])


func _move_object(obj: ScatterObject, square: Vector2i, chunk: ScatterChunk, height: float, moved: Dictionary) -> void:
	var place := Vector3(obj.position.x, height, obj.position.z)
	if place == obj.position:
		return
	var by := place.y - obj.position.y
	obj.position = place
	if chunk != null:
		chunk.seat_collider(obj)
	if obj.draw_place.x >= 0:
		rings.move(square, obj.draw_place, ScatterRings.is_drawn_afar(obj) and layout.is_block(obj, square), by)
		moved[Vector3i(obj.draw_place.x, square.x, square.y)] = true


## How far the ground has gone down under an object (metres, 0 or less): under
## the foot of a trunk, under the lowest edge of anything that lies broad. now:
## the heights of the ground's vertices as they are now
func _lowered_under(obj: ScatterObject, now: PackedFloat32Array) -> float:
	var middle := Vector2(obj.position.x, obj.position.z)
	var lowered := ground.lowered_at(middle, now)
	if obj.is_tree():
		return lowered
	var reach := obj.footprint * REACH_IN_GROUND
	for side: Vector3 in [obj.basis.x, obj.basis.z]:
		var out := Vector2(side.x, side.z) * reach
		lowered = minf(lowered, minf(ground.lowered_at(middle + out, now), ground.lowered_at(middle - out, now)))
		if obj.kind == Kind.LOG:
			break
	return lowered


# =============================================================================
# QUERIES
# =============================================================================

func _gather_objects() -> Array[ScatterObject]:
	var all: Array[ScatterObject] = []
	if ground == null:
		return all
	for z in range(ground.grid.squares.y):
		for x in range(ground.grid.squares.x):
			all.append_array(_objects_on(Vector2i(x, z)))
	return all


## Everything known on a chunk: all there is where it has its detail, elsewhere
## the trees and the big blocks
func _objects_on(square: Vector2i) -> Array[ScatterObject]:
	var chunk: ScatterChunk = _chunks.get(square)
	if chunk != null and chunk.is_done():
		return chunk.objects
	var found: Array[ScatterObject] = []
	found.append_array(layout.blocks.get(square, []))
	var number := square.y * ground.grid.squares.x + square.x
	if number + 1 < forest.chunk_first.size():
		for tree in range(forest.chunk_first[number], forest.chunk_first[number + 1]):
			found.append(forest.object_of(tree))
	return found


## Objects within radius (XZ) of a point, nearest first. Trees and big blocks are
## known anywhere on the mountain, all smaller things where the climber is near
func get_objects_near(center: Vector3, radius: float) -> Array[ScatterObject]:
	var found: Array[ScatterObject] = []
	if ground == null or not _steps.is_empty():
		return found
	var flat := Vector2(center.x, center.z)
	var from := ground.square_of(flat - Vector2(radius, radius)).clamp(Vector2i.ZERO, ground.grid.squares - Vector2i.ONE)
	var to := ground.square_of(flat + Vector2(radius, radius)).clamp(Vector2i.ZERO, ground.grid.squares - Vector2i.ONE)
	var is_there := func(obj: ScatterObject) -> bool:
		return Vector2(obj.position.x - flat.x, obj.position.z - flat.y).length_squared() <= radius * radius
	var trees_from := {}
	for z in range(from.y, to.y + 1):
		for x in range(from.x, to.x + 1):
			var square := Vector2i(x, z)
			var chunk: ScatterChunk = _chunks.get(square)
			if chunk != null and chunk.is_done():
				for obj in chunk.objects:
					if is_there.call(obj):
						found.append(obj)
				continue
			trees_from[square] = true
			for block: ScatterObject in layout.blocks.get(square, []):
				if is_there.call(block):
					found.append(block)
	if not trees_from.is_empty():
		for tree in forest.near(flat, radius):
			if trees_from.has(ground.square_of(Vector2(forest.places[tree].x, forest.places[tree].z))):
				found.append(forest.object_of(tree))
	if found.size() > 1:
		found.sort_custom(func(a: ScatterObject, b: ScatterObject) -> bool:
			return flat.distance_squared_to(Vector2(a.position.x, a.position.z)) < flat.distance_squared_to(Vector2(b.position.x, b.position.z)))
	return found


## Trees at least min_size tall within radius (XZ) of a point, anywhere on the
## mountain
func count_trees_near(center: Vector3, radius: float, min_size: float) -> int:
	if forest == null:
		return 0
	var trees := 0
	for tree in forest.near(Vector2(center.x, center.z), radius):
		if forest.sizes[tree] >= min_size:
			trees += 1
	return trees


## Is a point inside the branches of a tree, reckoned margin metres wider than
## they are? They fill a cone from the ground to the top. Anywhere on the mountain
func is_in_branches(point: Vector3, margin: float) -> bool:
	if forest == null:
		return false
	for tree in forest.near(Vector2(point.x, point.z), MAX_BRANCHES + margin):
		var foot := forest.places[tree]
		var size := forest.sizes[tree]
		var above := point.y - foot.y
		if above < 0.0 or above > size:
			continue
		var reach := clampf(size * rings.half_width(forest.kind_of(tree), forest.variant_of(tree)), 1.0, MAX_BRANCHES)
		if Vector2(point.x - foot.x, point.z - foot.z).length() < reach * (1.0 - above / size) + margin:
			return true
	return false


## Number of objects of each kind that are known now (objects)
func count_by_kind() -> Dictionary:
	var counts := {}
	for kind in Kind.values():
		counts[kind] = 0
	if forest == null:
		return counts
	for tree in range(forest.size()):
		counts[forest.kind_of(tree)] += 1
	for blocks: Array in layout.blocks.values():
		for block: ScatterObject in blocks:
			counts[block.kind] += 1
	for chunk: ScatterChunk in _chunks.values():
		if chunk.is_done():
			for n in range(chunk.known, chunk.objects.size()):
				counts[chunk.objects[n].kind] += 1
	return counts


## Where the trees at least min_size tall stand, on the whole mountain (map
## symbols, and what holds the snow on a slope)
func get_tree_points(min_size: float = 0.0) -> PackedVector2Array:
	var points := PackedVector2Array()
	if forest == null:
		return points
	for tree in range(forest.size()):
		if forest.sizes[tree] >= min_size and forest.kind_of(tree) != Kind.SHRUB:
			points.append(Vector2(forest.places[tree].x, forest.places[tree].z))
	return points


## Positions of the big blocks at least min_size across, on the whole mountain
## (map symbols: what a surveyor would draw, not every stone)
func get_boulder_points(min_size: float = 2.0) -> PackedVector2Array:
	var points := PackedVector2Array()
	if layout == null:
		return points
	for blocks: Array in layout.blocks.values():
		for block: ScatterObject in blocks:
			if block.kind == Kind.BOULDER and block.size >= min_size:
				points.append(Vector2(block.position.x, block.position.z))
	return points


# =============================================================================
# IN WORDS
# =============================================================================

## What the climber calls a thing (by kind name): "You hit a tree"
static func noun_for(kind_name: String) -> String:
	match kind_name:
		"boulder", "rock":
			return "boulder"
		"serac":
			return "block of ice"
		"log":
			return "log"
	return "tree"
