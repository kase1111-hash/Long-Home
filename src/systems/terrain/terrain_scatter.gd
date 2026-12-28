class_name TerrainScatter
extends Node3D
## Everything that stands and lies on the mountain: forest with krummholz and
## dead snags at its upper edge and logs on its floor, boulder fields, talus and
## single blocks as big as a hut, stones, tufts of grass and heather, and séracs
## in the icefalls.
##
## Placement reads the analysed terrain cells (elevation, slope, surface,
## cliffs, glacier) and is deterministic per mountain:
##   - forest grows below a treeline set by the mountain's climate, in dense
##     stands with clearings between them (forest noise), tall low down and
##     stunted at the ragged upper edge; above that edge only krummholz, snags
##     and single storm-beaten trees. Steep snow, where avalanches run, stays open
##   - boulders lie thick on scree and broken rock and as talus under cliffs; on
##     snow they come in groups with open slope between them: a landmark block
##     with its splinters round it, a field, a train running down the fall line
##   - séracs stand on the steep ice of the glacier, clear of every crevasse
##   - a few blocks as big as a house and clusters of big ones stand where the
##     route passes: the marks one sees from afar
##   - the view from the normal route is filled: where a quarter of it lacks
##     something, near by or further off, clumps of trees or blocks are added,
##     and stones, heather and knee-high blocks lie in loose groups near the
##     line. What has a collider keeps CORRIDOR_CLEARANCE from it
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
## Built by TerrainService after each terrain load, before terrain_loaded is
## emitted, so maps and anchors can use it straight away. Where the ground is
## lowered later (the bed of an avalanche) things come down with it.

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

## Between two colliders there is always room to walk through (metres; the
## climber is 0.6 wide)
const WALK_GAP := 1.3

## Steepest ground each thing rests on (deg)
const MAX_TREE_SLOPE := 38.0
const MAX_BOULDER_SLOPE := 42.0
const MAX_LANDMARK_SLOPE := 33.0
## (stones stick out of bare rock and scree that is steeper still)
const MAX_ROCK_SLOPE := 54.0
const MAX_SERAC_SLOPE := 46.0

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

## Séracs stand where the ice is steeper than this (deg), and keep this far from
## the edge of any crevasse, open or bridged (metres)
const SERAC_MIN_SLOPE := 25.0
const SERAC_CREVASSE_CLEARANCE := 4.0
## Room between two séracs: the icefall can be threaded (metres)
const SERAC_GAP := 3.0

## Caps (performance). When there is more ground than they cover, everything
## thins out evenly
const MAX_TREES := 5600
const MAX_BOULDERS := 1300
const MAX_ROCKS := 3600
const MAX_TUFTS := 2200
const MAX_LOGS := 160
const MAX_SERACS := 170

## How high the last single trees stand (fraction of the elevation range), from
## the coldest climate to the mildest in even steps
const TREELINES: Array[float] = [0.5, 0.58, 0.68, 0.75, 0.93]
## Dwarf shrubs and mats of krummholz grow so much higher than the trees
const SHRUB_BELT := 0.05
## The forest's upper edge lies this far under the treeline, give or take the
## raggedness (fractions of the elevation range)
const FOREST_EDGE_DROP := 0.13
const FOREST_EDGE_RAGGED := 0.08
## Below that edge the trees are storm-beaten for this much further
const STORM_BELT := 0.025

## One group of boulders at most per square of this size (metres): between the
## groups the slope stays open for a slide or a ski run
const GROUP_SPACING := 23.0

## Blocks as big as a house and clusters of big blocks on a mountain, and how far
## from the route's line they stand (metres)
const LANDMARKS := 7
const LANDMARK_CLUSTERS := 9
const LANDMARK_NEAREST := 11.0
const LANDMARK_FARTHEST := 40.0

## The view from the route, looked at every VIEW_STEP and each quarter of it
## (ahead, behind, either side) for itself: how far it reaches, and what the
## climber is to see in it from VIEW_NEAREST on. Things: everything placed.
## Standing: trees and what has a collider. Big: at least BIG across or high
const VIEW_STEP := 10.0
## Which way each quarter lies, from the way down (radians)
const QUARTERS: Array[float] = [0.0, PI, PI * 0.5, -PI * 0.5]
const VIEW_NEAREST := 5.0
const VIEW_REACH := 45.0
const VIEW_THINGS := 18
const VIEW_STANDING := 5
const VIEW_BIG := 2
const BIG := 1.8
## Of these so many lie within VIEW_CLOSE
const VIEW_CLOSE := 15.0
const VIEW_CLOSE_THINGS := 9
const VIEW_CLOSE_STANDING := 3
## Spots tried for each quarter that lacks something
const VIEW_ATTEMPTS := 16
## No tree stands on the very edge of a step higher than this
const MAX_STEP_UNDER_TRUNK := 0.5
## Spots tried for each group of small things near the line, and after how many
## metres with none at the climber's feet the next one lies close by
const STREW_ATTEMPTS := 4
const STREW_GAP := 7.0
## Boulders strewn round the edge of the summit plateau and of base camp
const EDGE_BOULDERS := 7

## No tree's branches reach further out than this (metres)
const MAX_BRANCHES := 5.0

## Spatial hash bucket (metres)
const BUCKET := 8.0

## How hard the trees sway in each strength of wind (0-1)
const WIND_AMPLITUDE := {
	GameEnums.WindStrength.CALM: 0.05,
	GameEnums.WindStrength.LIGHT: 0.2,
	GameEnums.WindStrength.MODERATE: 0.4,
	GameEnums.WindStrength.STRONG: 0.65,
	GameEnums.WindStrength.GALE: 0.9,
	GameEnums.WindStrength.SEVERE: 1.0,
}

## End of a chain in the grids below
const EMPTY := -1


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


## What stands in one quarter of the view from a place on the route (see
## VIEW_THINGS)
class Quarter:
	var things: int = 0
	var standing: int = 0
	var big: int = 0
	var close: int = 0
	var close_standing: int = 0

	## away: metres from the place
	func add(obj: ScatterObject, away: float) -> void:
		var stands := obj.collider_radius > 0.0 or obj.is_tree()
		things += 1
		if stands:
			standing += 1
		if obj.size >= TerrainScatter.BIG and obj.kind != TerrainScatter.Kind.LOG:
			big += 1
		if away <= TerrainScatter.VIEW_CLOSE:
			close += 1
			if stands:
				close_standing += 1

	func is_bare() -> bool:
		return things < TerrainScatter.VIEW_THINGS or lacks_standing(false)

	func is_bare_near() -> bool:
		return close < TerrainScatter.VIEW_CLOSE_THINGS or lacks_standing(true)

	func lacks_standing(near: bool) -> bool:
		if near:
			return close_standing < TerrainScatter.VIEW_CLOSE_STANDING
		return standing < TerrainScatter.VIEW_STANDING or big < TerrainScatter.VIEW_BIG


# =============================================================================
# STATE
# =============================================================================

## Build scatter at all (tests and benchmarks may switch it off)
@export var enabled: bool = true

## Where authored replacement meshes live (see ScatterMeshes.load_override)
@export var override_directory: String = "res://assets/scatter"

## Everything placed on the current terrain
var objects: Array[ScatterObject] = []

## TerrainService.load_serial this scatter was built for (-1 = none)
var built_serial: int = -1

## Snow dusting on the meshes (0-1), the treeline as a fraction of the
## terrain's elevation range, and how mild the climate is (0 cold giant, 1 mild
## peak), for the current mountain
var snow_amount: float = 0.5
var treeline_fraction: float = 0.5
var warmth: float = 0.5

var terrain_service: TerrainService = null

## The analysed terrain on one regular grid, copied out of the chunks
## (row-major, one entry per terrain cell)
var _origin: Vector2 = Vector2.ZERO
var _cell: float = 2.0
var _width: int = 0
var _depth: int = 0
var _chunk_cells: int = 32
var _heights: PackedFloat32Array = PackedFloat32Array()
var _slope: PackedFloat32Array = PackedFloat32Array()
var _cliff: PackedFloat32Array = PackedFloat32Array()
var _surface: PackedByteArray = PackedByteArray()
var _glacier: PackedByteArray = PackedByteArray()
var _low: float = 0.0
var _span: float = 1.0

## Noise over the same grid, one byte per cell (128 = 0): where the stands of
## forest are, and where boulders gather and the forest's edge runs
var _stands: PackedByteArray = PackedByteArray()
var _fields: PackedByteArray = PackedByteArray()

## The normal route: its points, how far down it each of them lies (metres), and
## the nearest of them (index + 1) for the cells close to it
var _route: PackedVector2Array = PackedVector2Array()
var _route_metres: PackedFloat32Array = PackedFloat32Array()
var _route_index: PackedInt32Array = PackedInt32Array()

## Colliders by terrain cell: first entry per cell, then chained
var _blocked: PackedInt32Array = PackedInt32Array()
var _entry_object: PackedInt32Array = PackedInt32Array()
var _entry_next: PackedInt32Array = PackedInt32Array()
## Which block an object is a splinter of (0 = none)
var _blocks: PackedInt32Array = PackedInt32Array()

## Spatial hash of all objects: first object per bucket, then chained
var _bucket_first: PackedInt32Array = PackedInt32Array()
var _bucket_next: PackedInt32Array = PackedInt32Array()
var _bucket_width: int = 0
var _bucket_depth: int = 0

## Draws them all (node "ScatterMeshes")
var rings: ScatterRings = null
var _collision_body: StaticBody3D = null
## The colliders of the blocks nobody sees through (SIGHT_BLOCK_HEIGHT)
var _block_body: StaticBody3D = null
var _collider_count: int = 0
var _wind_strength: float = 0.3
var _wind_direction: Vector2 = Vector2.RIGHT
var _seed: int = 0


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	name = "TerrainScatter"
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


# =============================================================================
# BUILD
# =============================================================================

## Rebuild for the terrain now loaded in the service
func rebuild(service: TerrainService) -> void:
	terrain_service = service
	clear()
	if not enabled or service == null or service.chunks.is_empty():
		built_serial = service.load_serial if service != null else -1
		return
	var started := Time.get_ticks_msec()

	_seed = hash(service.current_mountain + "/scatter")
	_read_climate(service.current_mountain)
	rings = ScatterRings.new()
	rings.name = "ScatterMeshes"
	rings.prepare(MountainPalette.for_mountain(service.current_mountain), snow_amount, _seed, override_directory)
	rings.set_wind(_wind_strength, _wind_direction)
	add_child(rings)

	_read_terrain(service)
	_read_route(service.corridor)
	_stands = _noise_grid(_seed, 1.0 / 62.0, 3)
	_fields = _noise_grid(_seed + 31, 1.0 / 45.0, 2)
	_blocked.resize(_width * _depth)
	_blocked.fill(EMPTY)
	_bucket_width = ceili(float(_width) * _cell / BUCKET) + 1
	_bucket_depth = ceili(float(_depth) * _cell / BUCKET) + 1
	_bucket_first.resize(_bucket_width * _bucket_depth)
	_bucket_first.fill(EMPTY)
	var read := Time.get_ticks_msec()

	# Each step has its own random numbers: more of one thing does not move
	# another. The biggest first: they need the most room
	_place_landmarks(_new_rng(7))
	_place_boulder_groups(_new_rng(1))
	_place_scattered(_new_rng(2), _new_rng(3))
	_dress_edge(service.start_position, SUMMIT_CLEARANCE, _new_rng(5))
	_dress_edge(service.goal_position, BASE_CAMP_CLEARANCE, _new_rng(6))
	_fill_view(_new_rng(4))
	_strew_route(_new_rng(8))
	var placed := Time.get_ticks_msec()

	_build_colliders()
	rings.show_objects(objects, AABB(
		Vector3(_origin.x, _low, _origin.y), Vector3(float(_width) * _cell, _span, float(_depth) * _cell)))
	rings.focus_on(service.start_position)
	built_serial = service.load_serial
	if not service.terrain_updated.is_connected(_on_terrain_updated):
		service.terrain_updated.connect(_on_terrain_updated)

	# Only placement needs these
	for grid in [_slope, _cliff, _surface, _glacier, _stands, _fields, _heights, _route_index, _route_metres, _blocked, _entry_object, _entry_next, _blocks]:
		grid.clear()

	var counts := count_by_kind()
	var summary := PackedStringArray()
	for kind in counts:
		if counts[kind] > 0:
			summary.append("%d %ss" % [counts[kind], KIND_NAMES[kind]])
	var done := Time.get_ticks_msec()
	print("[TerrainScatter] %s: %s in %d ms (terrain %d, placing %d, meshes and colliders %d; treeline at %.0f%%)" % [
		service.current_mountain, ", ".join(summary), done - started,
		read - started, placed - read, done - placed, treeline_fraction * 100.0
	])


## Remove every object, mesh and collider
func clear() -> void:
	objects.clear()
	_collider_count = 0
	for list in [_bucket_first, _bucket_next, _entry_object, _entry_next, _blocks]:
		list.clear()
	# Detach before freeing: the rebuilt nodes take the same names this frame
	for node in [rings, _collision_body, _block_body]:
		if node != null and is_instance_valid(node):
			remove_child(node)
			node.queue_free()
	rings = null
	_collision_body = null
	_block_body = null
	built_serial = -1


func _new_rng(step: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([_seed, step])
	return rng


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
# TERRAIN LOOKUPS
# =============================================================================

## Copy what placement asks for out of the cells: reading an array is far
## cheaper than asking the service at every candidate
func _read_terrain(service: TerrainService) -> void:
	var bmin := service.terrain_bounds_min
	var bmax := service.terrain_bounds_max
	var first: TerrainChunk = service.chunks.values()[0]
	_cell = first.cell_size
	_chunk_cells = first.resolution
	_origin = Vector2(bmin.x, bmin.z)
	_low = bmin.y
	_span = maxf(bmax.y - bmin.y, 1.0)
	_width = maxi(1, roundi((bmax.x - bmin.x) / _cell))
	_depth = maxi(1, roundi((bmax.z - bmin.z) / _cell))
	var count := _width * _depth
	_heights.resize(count)
	_slope.resize(count)
	_cliff.resize(count)
	_surface.resize(count)
	_glacier.resize(count)
	_heights.fill(0.0)
	_glacier.fill(0)
	# No terrain: too steep for anything
	_slope.fill(90.0)
	var on_glacier := service.glacier != null
	for chunk in service.chunks.values():
		var ox := roundi((chunk.world_origin.x - _origin.x) / _cell)
		var oz := roundi((chunk.world_origin.z - _origin.y) / _cell)
		var cells: Array[Array] = chunk.cells
		for x in range(chunk.resolution):
			var i := oz * _width + ox + x
			for cell: TerrainCell in cells[x]:
				_heights[i] = cell.elevation
				_slope[i] = cell.slope_angle
				_cliff[i] = cell.distance_to_cliff
				_surface[i] = cell.surface_type
				if on_glacier and cell.is_glacier:
					_glacier[i] = 1
				i += _width


## One byte per cell of smooth noise (128 = 0), worked out by the engine in one go
func _noise_grid(seed_value: int, frequency: float, octaves: int) -> PackedByteArray:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.frequency = frequency * _cell
	return noise.get_image(_width, _depth, false, false, false).get_data()


## The route's points, the way walked to each of them, and which of them is
## nearest to each cell within 12 m of the line
func _read_route(corridor: PackedVector3Array) -> void:
	_route.clear()
	_route_metres.clear()
	var walked := 0.0
	for point in corridor:
		var at := Vector2(point.x, point.z)
		if not _route.is_empty():
			walked += at.distance_to(_route[_route.size() - 1])
		_route.append(at)
		_route_metres.append(walked)
	_route_index.resize(_width * _depth)
	_route_index.fill(0)
	var reach := ceili(12.0 / _cell)
	var nearest := {}
	for k in range(0, _route.size(), 3):
		var at := (_route[k] - _origin) / _cell
		var cx := roundi(at.x)
		var cz := roundi(at.y)
		for z in range(maxi(cz - reach, 0), mini(cz + reach, _depth - 1) + 1):
			var dz := float(z) - at.y
			for x in range(maxi(cx - reach, 0), mini(cx + reach, _width - 1) + 1):
				var dx := float(x) - at.x
				var i := z * _width + x
				var d := dx * dx + dz * dz
				if _route_index[i] == 0 or d < nearest[i]:
					nearest[i] = d
					_route_index[i] = k + 1


## The cell the terrain service answers with for a point (TerrainChunk rounds to
## the nearest vertex of the point's own chunk), or -1 off the terrain
func _cell_index(p: Vector2) -> int:
	var fx := (p.x - _origin.x) / _cell
	var fz := (p.y - _origin.y) / _cell
	if fx < 0.0 or fz < 0.0 or fx >= float(_width) or fz >= float(_depth):
		return -1
	var x := mini(roundi(fx), (int(fx) / _chunk_cells + 1) * _chunk_cells - 1)
	var z := mini(roundi(fz), (int(fz) / _chunk_cells + 1) * _chunk_cells - 1)
	return z * _width + x


## Height and slope of the ground on the triangle under a point: metres up, then
## metres of rise per metre along x and along z
func _ground(p: Vector2) -> Vector3:
	var fx := (p.x - _origin.x) / _cell
	var fz := (p.y - _origin.y) / _cell
	var x := clampi(int(fx), 0, _width - 2)
	var z := clampi(int(fz), 0, _depth - 2)
	fx -= float(x)
	fz -= float(z)
	var i := z * _width + x
	if fx + fz <= 1.0:
		var h := _heights[i]
		var ax := _heights[i + 1] - h
		var az := _heights[i + _width] - h
		return Vector3(h + ax * fx + az * fz, ax / _cell, az / _cell)
	var h11 := _heights[i + _width + 1]
	var bx := h11 - _heights[i + _width]
	var bz := h11 - _heights[i + 1]
	return Vector3(h11 - bx * (1.0 - fx) - bz * (1.0 - fz), bx / _cell, bz / _cell)


## Rise per metre along x and z, taken over four metres
func _gradient(i: int) -> Vector2:
	var x := clampi(i % _width, 1, _width - 2)
	i = clampi(i / _width, 1, _depth - 2) * _width + x
	return Vector2(_heights[i + 1] - _heights[i - 1], _heights[i + _width] - _heights[i - _width]) / (2.0 * _cell)


## Does the ground rise toward the nearest cliff? Then this is where its
## rockfall comes to rest
func _is_talus(i: int) -> bool:
	var x := i % _width
	var z := i / _width
	var key := Vector2i(x / _chunk_cells, z / _chunk_cells)
	var chunk: TerrainChunk = terrain_service.get_chunk_at(Vector3(_origin.x + (float(x) + 0.5) * _cell, 0.0, _origin.y + (float(z) + 0.5) * _cell))
	if chunk == null:
		return false
	var cell := chunk.get_cell(Vector2i(x - key.x * _chunk_cells, z - key.y * _chunk_cells))
	return cell.slope_direction.x * cell.cliff_direction.x + cell.slope_direction.z * cell.cliff_direction.z < -0.3


## Metres from a point to the route's line (INF when it is more than ~12 m away)
func _route_distance(p: Vector2) -> float:
	var i := _cell_index(p)
	if i < 0 or _route_index[i] == 0:
		return INF
	var k := _route_index[i] - 1
	var best := INF
	for j in range(maxi(k - 4, 0), mini(k + 4, _route.size() - 1)):
		best = minf(best, p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, _route[j], _route[j + 1])))
	return sqrt(best)


## How long the route is (metres; 0 = none)
func _route_length() -> float:
	return _route_metres[_route_metres.size() - 1] if _route.size() > 1 else 0.0


## The place so many metres down the route: its x axis points along the way down,
## its y axis across it
func _route_place(metres: float) -> Transform2D:
	var last := _route.size() - 1
	var k := clampi(_route_metres.bsearch(metres), 1, last)
	var share := clampf(inverse_lerp(_route_metres[k - 1], _route_metres[k], metres), 0.0, 1.0)
	# The way it takes over a few metres, not from one point to the next
	var along := (_route[mini(k + 3, last)] - _route[maxi(k - 4, 0)]).normalized()
	return Transform2D(along, along.orthogonal(), _route[k - 1].lerp(_route[k], share))


func _is_snow(surface: int) -> bool:
	return surface <= GameEnums.SurfaceType.SNOW_POWDER


# =============================================================================
# PLACEMENT: WHERE
# =============================================================================

## Chance per 2 x 2 m cell of a surface (index: GameEnums.SurfaceType) to hold a
## boulder, a handful of stones, and a tuft of grass or heather in a mild climate
const BOULDER_CHANCE: Array[float] = [0.0015, 0.0015, 0.0015, 0.0015, 0.0, 0.017, 0.017, 0.017, 0.034, 0.008, 0.006, 0.02]
const ROCK_CHANCE: Array[float] = [0.01, 0.01, 0.01, 0.01, 0.0, 0.05, 0.05, 0.05, 0.1, 0.03, 0.03, 0.06]
const TUFT_CHANCE: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.05, 0.05, 0.05, 0.12, 0.24, 0.12, 0.05]
## How well trees grow on it (rooted in the cracks of rock; not at all on ice)
const TREE_GROUND: Array[float] = [1.0, 1.0, 1.0, 0.8, 0.0, 0.2, 0.2, 0.2, 0.35, 1.0, 1.0, 0.3]
## Under a cliff its rockfall adds up to this
const TALUS_BOULDER := 0.05
const TALUS_ROCK := 0.1
const TALUS_REACH := 30.0
## Trees per cell in the middle of a stand, in a clearing, and above the forest
const STAND_CHANCE := 0.3
const CLEARING_CHANCE := 0.007
const OUTPOST_CHANCE := 0.04
const LOG_CHANCE := 0.006
const WALL_ROCK_CHANCE := 0.05


## Walk over every terrain cell once, note where something is to be put (one
## thing per cell at most), then put it there
func _place_scattered(rng: RandomNumberGenerator, detail: RandomNumberGenerator) -> void:
	var trees := PackedInt32Array()
	var boulders := PackedInt32Array()
	var rocks := PackedInt32Array()
	var tufts := PackedInt32Array()
	var logs := PackedInt32Array()
	var ice := PackedInt32Array()
	# The most a cell of this surface can hold: most candidates end here
	var ceiling := PackedFloat32Array()
	for s in range(BOULDER_CHANCE.size()):
		ceiling.append(STAND_CHANCE * TREE_GROUND[s] + LOG_CHANCE + (BOULDER_CHANCE[s] + ROCK_CHANCE[s]) * 1.6 + TUFT_CHANCE[s] + TALUS_BOULDER + TALUS_ROCK)
	var tuft_climate := smoothstep(0.1, 0.7, warmth)
	var slopes := _slope
	var surfaces := _surface
	var glacier := _glacier
	var heights := _heights
	var cliffs := _cliff
	for z in range(2, _depth - 2):
		var row := z * _width
		for x in range(2, _width - 2):
			var roll := rng.randf()
			var i := row + x
			var steep := slopes[i]
			var surface := surfaces[i]
			if steep > MAX_BOULDER_SLOPE:
				if glacier[i] == 1:
					if steep <= MAX_SERAC_SLOPE:
						ice.append(i)
				elif steep <= MAX_ROCK_SLOPE and surface > GameEnums.SurfaceType.ICE and roll < WALL_ROCK_CHANCE:
					rocks.append(i)
				continue
			if roll >= ceiling[surface]:
				if glacier[i] == 1 and steep >= SERAC_MIN_SLOPE:
					ice.append(i)
				continue
			if glacier[i] == 1:
				if steep >= SERAC_MIN_SLOPE:
					ice.append(i)
				continue
			var fraction := (heights[i] - _low) / _span
			var chance := 0.0
			if fraction < treeline_fraction + SHRUB_BELT and steep <= MAX_TREE_SLOPE and cliffs[i] >= 4.0:
				var stand := _stand_at(i)
				if fraction < _forest_edge_at(i):
					chance = lerpf(CLEARING_CHANCE, STAND_CHANCE, stand)
				else:
					chance = OUTPOST_CHANCE * (0.35 + stand)
				chance *= TREE_GROUND[surface]
				if surface <= GameEnums.SurfaceType.SNOW_POWDER:
					# Avalanches keep the steep snow clear of trees
					chance *= 1.0 - 0.92 * smoothstep(25.5, 31.0, steep)
				if roll < chance:
					trees.append(i)
					continue
				if stand > 0.6 and steep < 28.0 and chance > 0.1:
					chance += LOG_CHANCE
					if roll < chance:
						logs.append(i)
						continue
			var talus := 0.0
			if cliffs[i] < TALUS_REACH and roll < chance + 0.4 and _is_talus(i):
				talus = 1.0 - cliffs[i] / TALUS_REACH
			var field := 0.4 + 1.2 * smoothstep(100.0, 175.0, float(_fields[i]))
			chance += BOULDER_CHANCE[surface] * field + TALUS_BOULDER * talus
			if roll < chance:
				boulders.append(i)
				continue
			chance += ROCK_CHANCE[surface] * field + TALUS_ROCK * talus
			if roll < chance:
				rocks.append(i)
				continue
			chance += TUFT_CHANCE[surface] * tuft_climate
			if roll < chance and fraction < treeline_fraction + 0.12:
				tufts.append(i)

	_place_seracs(ice, detail)
	for i in _thinned(boulders, MAX_BOULDERS):
		var talus := 1.0 - minf(_cliff[i] / TALUS_REACH, 1.0)
		_put(Kind.BOULDER, _somewhere_in(i, detail), 0.6 + 2.4 * pow(detail.randf(), 2.4) + 0.9 * talus * detail.randf(), detail)
	for i in _thinned(logs, MAX_LOGS):
		_put_log(_somewhere_in(i, detail), detail)
	for i in _thinned(trees, MAX_TREES):
		_grow_tree(i, detail)
	for i in _thinned(rocks, MAX_ROCKS):
		_put(Kind.ROCK, _somewhere_in(i, detail), 0.45 + 0.85 * pow(detail.randf(), 1.6), detail)
	for i in _thinned(tufts, MAX_TUFTS):
		_put(Kind.TUFT, _somewhere_in(i, detail), detail.randf_range(0.5, 1.15), detail)


## At most cap of the cells, left out evenly over the whole mountain
func _thinned(cells: PackedInt32Array, cap: int) -> PackedInt32Array:
	if cells.size() <= cap:
		return cells
	var kept := PackedInt32Array()
	kept.resize(cap)
	for n in range(cap):
		kept[n] = cells[n * cells.size() / cap]
	return kept


## A random point of the ground that belongs to a cell
func _somewhere_in(i: int, rng: RandomNumberGenerator) -> Vector2:
	return _origin + Vector2(float(i % _width) + rng.randf_range(-0.48, 0.48), float(i / _width) + rng.randf_range(-0.48, 0.48)) * _cell


## How deep in a stand of forest a cell lies: 0 in a clearing, 1 among trees. A
## mild mountain has bigger stands
func _stand_at(i: int) -> float:
	var edge := lerpf(130.0, 110.0, warmth)
	return smoothstep(edge - 7.0, edge + 9.0, float(_stands[i]))


## The forest's ragged upper edge at a cell (fraction of the elevation range)
func _forest_edge_at(i: int) -> float:
	return treeline_fraction - FOREST_EDGE_DROP + FOREST_EDGE_RAGGED * clampf((float(_fields[i]) - 128.0) / 64.0, -1.0, 1.0)


## Boulders on open ground come in groups: a big block with its splinters, a
## field, or a train down the fall line. They are thickest below rock
func _place_boulder_groups(rng: RandomNumberGenerator) -> void:
	var squares := Vector2i(int(float(_width) * _cell / GROUP_SPACING), int(float(_depth) * _cell / GROUP_SPACING))
	for sz in range(squares.y):
		for sx in range(squares.x):
			var p := _origin + Vector2(float(sx) + rng.randf(), float(sz) + rng.randf()) * GROUP_SPACING
			var roll := rng.randf()
			var pick := rng.randf()
			var i := _cell_index(p)
			if i < 0 or _slope[i] > MAX_BOULDER_SLOPE - 4.0 or _glacier[i] == 1:
				continue
			# Where one group lies there are others: whole slopes stay open
			# between the big fields
			var chance := lerpf(0.22, 0.9, smoothstep(112.0, 156.0, float(_fields[i]))) * lerpf(1.0, 0.75, warmth)
			if _cliff[i] < 70.0 and _is_talus(i):
				chance = maxf(chance, 0.75)
			if _slope[i] > 26.0 and _is_snow(_surface[i]):
				# Steep snow is for sliding, on foot or on skis
				chance *= 0.35
			var fraction := (_heights[i] - _low) / _span
			if fraction < _forest_edge_at(i) and _stand_at(i) > 0.5:
				chance *= 0.4
			if roll >= chance:
				continue
			if pick < 0.42:
				_put_block(p, rng.randf_range(2.6, 5.4), rng)
			elif pick < 0.7 or _slope[i] < 12.0:
				_put_field(p, rng)
			else:
				_put_train(p, rng)


## A landmark: one block a few metres across, its splinters leaning against it
## and lying round it
func _put_block(p: Vector2, size: float, rng: RandomNumberGenerator) -> ScatterObject:
	var block := objects.size() + 1
	var big := _put(Kind.BOULDER, p, size, rng, block)
	if big == null:
		return null
	var downhill := -_gradient(_cell_index(p)).normalized()
	# Close about a very big one: the whole heap is soon walked round
	var strewn := lerpf(1.15, 0.8, smoothstep(5.0, 9.0, size))
	for n in range(rng.randi_range(4, 8)):
		var out := Vector2.from_angle(rng.randf() * TAU)
		# More of them have rolled below it than lie above
		out = (out + downhill * 0.6).normalized() * size * rng.randf_range(0.5, strewn)
		_put(Kind.BOULDER, p + out, size * rng.randf_range(0.14, 0.42), rng, block)
	_put_stones(p + downhill * size * 0.7, size * 1.6, rng.randi_range(3, 6), rng)
	return big


## A boulder field: thick in the middle, thinning outwards
func _put_field(p: Vector2, rng: RandomNumberGenerator) -> void:
	var radius := rng.randf_range(6.0, 12.0)
	for n in range(rng.randi_range(6, 13)):
		var out := Vector2.from_angle(rng.randf() * TAU) * radius * rng.randf()
		_put(Kind.BOULDER, p + out, 0.7 + 1.9 * pow(rng.randf(), 1.8), rng)
	_put_stones(p, radius * 1.15, rng.randi_range(6, 12), rng)


## A train: what came down one line and stopped where it lost its speed, the
## heavy pieces furthest
func _put_train(p: Vector2, rng: RandomNumberGenerator) -> void:
	var pieces := rng.randi_range(6, 12)
	for n in range(pieces):
		var i := _cell_index(p)
		if i < 0:
			return
		var downhill := -_gradient(i)
		if downhill.length() < 0.08:
			return
		var weight := float(n) / float(pieces)
		var aside := downhill.orthogonal().normalized() * rng.randf_range(-3.0, 3.0)
		_put(Kind.BOULDER, p + aside, 0.65 + rng.randf() * lerpf(0.7, 2.4, weight), rng)
		if rng.randf() < 0.75:
			_put(Kind.ROCK, p + aside * -0.8, rng.randf_range(0.45, 1.1), rng)
		p += downhill.normalized() * rng.randf_range(3.2, 6.5)


func _put_stones(p: Vector2, radius: float, count: int, rng: RandomNumberGenerator) -> void:
	for n in range(count):
		_put(Kind.ROCK, p + Vector2.from_angle(rng.randf() * TAU) * radius * sqrt(rng.randf()), rng.randf_range(0.4, 1.2), rng)


## Séracs: towers where the glacier breaks over a step, smaller blocks fallen
## from them where it eases off below
func _place_seracs(ice: PackedInt32Array, rng: RandomNumberGenerator) -> void:
	var glacier := terrain_service.glacier
	if glacier == null:
		return
	var widest := 0.0
	for variant in range(int(VARIANTS[Kind.SERAC])):
		widest = maxf(widest, rings.half_width(Kind.SERAC, variant))
	var placed := 0
	for i in ice:
		var roll := rng.randf()
		var icefall := smoothstep(SERAC_MIN_SLOPE, AvalancheField.ICEFALL_SLOPE + 2.0, _slope[i])
		if roll >= lerpf(0.02, 0.13, icefall) or placed >= MAX_SERACS:
			continue
		var p := _somewhere_in(i, rng)
		var size := lerpf(1.3, 3.0, icefall) + lerpf(1.2, 4.0, icefall) * pow(rng.randf(), 1.7)
		var reach := size * widest + SERAC_CREVASSE_CLEARANCE
		if not glacier.crevasses_near(p, reach).is_empty():
			continue
		if _put(Kind.SERAC, p, size, rng) != null:
			placed += 1


## A tree for a cell: tall in the heart of a low stand, short at its margin and
## towards the forest's upper edge; above that edge krummholz, snags and single
## storm-beaten trees, and above those dwarf shrubs only
func _grow_tree(i: int, rng: RandomNumberGenerator) -> void:
	var p := _somewhere_in(i, rng)
	var fraction := (_heights[i] - _low) / _span
	var below_edge := _forest_edge_at(i) - fraction
	var pick := rng.randf()
	if fraction > treeline_fraction:
		_put(Kind.SHRUB, p, rng.randf_range(0.45, 1.0), rng)
		return
	if below_edge <= 0.0:
		if pick < 0.58:
			_put(Kind.SHRUB, p, rng.randf_range(0.6, 1.6), rng)
		elif pick < 0.74:
			_put(Kind.SNAG, p, rng.randf_range(2.5, 6.0), rng)
		else:
			_put(Kind.CONIFER, p, rng.randf_range(1.8, 4.6), rng)
		return
	if pick < 0.035:
		_put(Kind.SNAG, p, rng.randf_range(4.0, 10.0), rng)
		return
	if pick < 0.1:
		_put(Kind.SHRUB, p, rng.randf_range(0.6, 1.4), rng)
		return
	# A cold mountain's trees stay small
	var tall := lerpf(4.0, 10.5, smoothstep(0.0, 0.26, below_edge)) * lerpf(0.68, 1.0, warmth)
	var size := tall * rng.randf_range(0.6, 1.5) * lerpf(0.55, 1.0, _stand_at(i))
	_put(Kind.CONIFER, p, maxf(size, 1.8), rng)


## Blocks as big as a house and clusters of big ones, at uneven distances down the
## route and on either hand of it: from most places one of them stands in view
func _place_landmarks(rng: RandomNumberGenerator) -> void:
	var total := LANDMARKS + LANDMARK_CLUSTERS
	if _route_length() <= 0.0:
		return
	for n in range(total):
		var metres := (float(n) + rng.randf()) / float(total) * _route_length()
		# Every other one a single block, the rest clusters
		var single := n % 2 == 0 and n / 2 < LANDMARKS
		var size := rng.randf_range(6.0, 9.0) if single else rng.randf_range(3.0, 5.2)
		for attempt in range(16):
			var aside := rng.randf_range(LANDMARK_NEAREST, LANDMARK_FARTHEST) * (1.0 if rng.randf() < 0.5 else -1.0)
			var p := _route_place(metres) * Vector2(rng.randf_range(-12.0, 12.0), aside)
			var big := _put_block(p, size * (1.0 - 0.02 * float(attempt)), rng)
			if big == null:
				continue
			if not single:
				_put_cluster(p, size, rng)
			break


## Big blocks round one that stands already, with room to walk between them
func _put_cluster(p: Vector2, size: float, rng: RandomNumberGenerator) -> void:
	var turn := rng.randf() * TAU
	for n in range(rng.randi_range(2, 4)):
		turn += rng.randf_range(1.1, 2.2)
		var other := size * rng.randf_range(0.5, 1.0)
		_put_block(p + Vector2.from_angle(turn) * ((size + other) * 0.45 + rng.randf_range(1.5, 4.0)), other, rng)


# =============================================================================
# PLACEMENT: THE VIEW FROM THE ROUTE
# =============================================================================

## Look round at every VIEW_STEP of the route, and where a quarter of the view
## holds too little put more there
func _fill_view(rng: RandomNumberGenerator) -> void:
	if _route_length() <= 0.0:
		return
	for step in range(int(_route_length() / VIEW_STEP) + 1):
		var place := _route_place(float(step) * VIEW_STEP)
		var view: Array[Quarter] = [Quarter.new(), Quarter.new(), Quarter.new(), Quarter.new()]
		for obj in _objects_around(place.origin, VIEW_REACH):
			_count_in(view, place, obj)
		for quarter in range(4):
			var there := view[quarter]
			for attempt in range(VIEW_ATTEMPTS):
				if not there.is_bare_near() and not there.is_bare():
					break
				# By turns when it is bare both near and far: next to the summit
				# and base camp nothing may stand close by
				var near := there.is_bare_near() and (attempt % 2 == 0 or not there.is_bare())
				var out := rng.randf_range(5.5, VIEW_CLOSE - 1.0) if near else rng.randf_range(12.0, VIEW_REACH - 5.0)
				var p := place * (Vector2.from_angle(QUARTERS[quarter] + rng.randf_range(-0.7, 0.7)) * out)
				var before := objects.size()
				if there.lacks_standing(near):
					_put_company(p, rng)
				else:
					_put_litter(p, rng)
				for index in range(before, objects.size()):
					_count_in(view, place, objects[index])


## Add an object to the quarter of the view it is in
func _count_in(view: Array[Quarter], place: Transform2D, obj: ScatterObject) -> void:
	var out := place.basis_xform_inv(Vector2(obj.position.x, obj.position.z) - place.origin)
	var away := out.length()
	if away < VIEW_NEAREST or away > VIEW_REACH:
		return
	var quarter := (0 if out.x > 0.0 else 1) if absf(out.x) >= absf(out.y) else (2 if out.y > 0.0 else 3)
	view[quarter].add(obj, away)


## Loose groups of small things near the line on either hand, here a few, there
## many, and stretches with none: the ground's own litter, which marks no way
func _strew_route(rng: RandomNumberGenerator) -> void:
	for hand: float in [-1.0, 1.0]:
		var metres := rng.randf_range(0.0, 8.0)
		var last_close := 0.0
		while metres < _route_length():
			var overdue := metres - last_close > STREW_GAP
			var reach := 2.2 if overdue else 5.2
			# Where a band of ice runs beside the line there is snow on either
			# side of it that holds a stone
			var try_first := rng.randf()
			for attempt in range(STREW_ATTEMPTS):
				var aside := 2.2 + reach * fposmod(try_first + float(attempt) / float(STREW_ATTEMPTS), 1.0)
				if _put_litter(_route_place(metres) * Vector2(0.0, hand * aside), rng):
					if aside < 4.4:
						last_close = metres
					break
			var on := 1.5 + 12.0 * pow(rng.randf(), 1.6)
			# (still nothing: the next try follows soon)
			metres += minf(on, 2.5) if overdue and last_close < metres else on


## A few boulders round the edge of the summit plateau, or of base camp
func _dress_edge(middle: Vector3, clearance: float, rng: RandomNumberGenerator) -> void:
	for n in range(EDGE_BOULDERS):
		var out := Vector2.from_angle((float(n) + rng.randf()) / float(EDGE_BOULDERS) * TAU)
		var size := 0.8 + 1.8 * pow(rng.randf(), 1.6)
		_put(Kind.BOULDER, Vector2(middle.x, middle.z) + out * (clearance + size + rng.randf_range(0.0, 11.0)), size, rng)


## A handful of small things without a collider, strewn along a line of any
## direction: stones and knee-high blocks, or, up to a little above the trees,
## dwarf shrubs, heather and grass with a stone or two between them. False when
## nothing lies on the ground there
func _put_litter(p: Vector2, rng: RandomNumberGenerator) -> bool:
	var i := _cell_index(p)
	if i < 0 or not _ground_suits(i, Kind.ROCK, 0.5):
		return false
	var before := objects.size()
	var grows := (_heights[i] - _low) / _span < treeline_fraction + SHRUB_BELT and rng.randf() < lerpf(0.2, 0.6, warmth)
	var spread := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.8, 2.8)
	var across := spread.orthogonal() * rng.randf_range(0.25, 0.8)
	for n in range(rng.randi_range(3, 9)):
		var at := p + spread * (rng.randf() - rng.randf()) * 1.5 + across * (rng.randf() - rng.randf()) * 1.5
		var pick := rng.randf()
		if grows and pick < 0.42:
			_put(Kind.SHRUB, at, rng.randf_range(0.35, 0.95), rng)
		elif grows and pick < 0.42 + 0.4 * warmth:
			_put(Kind.TUFT, at, rng.randf_range(0.5, 1.1), rng)
		elif pick < 0.72:
			_put(Kind.ROCK, at, 0.45 + 0.9 * pow(rng.randf(), 1.5), rng)
		else:
			_put(Kind.BOULDER, at, rng.randf_range(0.45, MIN_COLLIDER_BOULDER - 0.01), rng)
	return objects.size() > before


## Company for the walker beside the route: in the forest a clump of trees, some
## with a fallen one beside them, up to the treeline krummholz with a bent tree or
## a dead one among it, higher up blocks. False when nothing found room
func _put_company(p: Vector2, rng: RandomNumberGenerator) -> bool:
	var i := _cell_index(p)
	if i < 0:
		return false
	var fraction := (_heights[i] - _low) / _span
	# Steep open snow is for sliding: little there that one could run into
	var steep := _slope[i] > 28.0 and _is_snow(_surface[i])
	var before := objects.size()
	var pick := rng.randf()
	if fraction < _forest_edge_at(i) and pick < 0.78:
		_put(Kind.CONIFER, p, rng.randf_range(4.5, 9.5) * lerpf(0.68, 1.0, warmth), rng)
		for n in range(rng.randi_range(2, 6)):
			var beside := p + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.8, 6.0)
			var other := rng.randf()
			if other < 0.2:
				_put(Kind.SHRUB, beside, rng.randf_range(0.6, 1.4), rng)
			elif other < 0.27:
				_put(Kind.SNAG, beside, rng.randf_range(3.0, 7.0), rng)
			else:
				_put(Kind.CONIFER, beside, rng.randf_range(2.0, 7.5) * lerpf(0.68, 1.0, warmth), rng)
		if rng.randf() < 0.3:
			_put_log(p + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(3.0, 6.0), rng)
	elif fraction < treeline_fraction and pick < 0.7:
		_put(Kind.SNAG if rng.randf() < 0.3 else Kind.CONIFER, p, rng.randf_range(2.2, 4.8), rng)
		for n in range(rng.randi_range(2, 6)):
			var beside := p + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.0, 4.5)
			var other := rng.randf()
			if other < 0.6 or steep:
				_put(Kind.SHRUB, beside, rng.randf_range(0.6, 1.6), rng)
			elif other < 0.8:
				_put(Kind.CONIFER, beside, rng.randf_range(1.8, 3.6), rng)
			else:
				_put(Kind.BOULDER, beside, rng.randf_range(0.6, 1.7), rng)
	else:
		var size := 1.4 + 2.4 * pow(rng.randf(), 1.5)
		if _put_block(p, size, rng) != null and rng.randf() < 0.3 and not steep:
			_put_cluster(p, size, rng)
	if objects.size() == before:
		# Too steep or too tight for any of it: something smaller still fits
		_put(Kind.BOULDER, p, rng.randf_range(0.9, 1.3), rng)
	return objects.size() > before


# =============================================================================
# PLACEMENT: ONE OBJECT
# =============================================================================

## Put one object on the ground if it may stand there: right ground, clear of
## the route, the summit, base camp and the other colliders. block: the group
## whose members may touch one another (0 = none). Returns null when refused.
func _put(kind: int, p: Vector2, size: float, rng: RandomNumberGenerator, block: int = 0) -> ScatterObject:
	var i := _cell_index(p)
	if i < 0 or not _ground_suits(i, kind, size):
		return null
	var on_snow := _is_snow(_surface[i])
	var variant := _pick_variant(i, kind, size, on_snow, rng)
	var footprint := size * rings.half_width(kind, variant)
	var collider_radius := 0.0
	match kind:
		Kind.CONIFER, Kind.SNAG:
			collider_radius = clampf(0.03 * size + 0.12, 0.2, 0.55)
			footprint = minf(footprint, MAX_BRANCHES)
		Kind.BOULDER:
			if size >= MIN_COLLIDER_BOULDER:
				collider_radius = footprint * 0.8
		Kind.SERAC:
			collider_radius = footprint * 0.85
	collider_radius = snappedf(collider_radius, 0.05)
	if not _is_clear(p, kind, collider_radius, footprint):
		return null
	var gap := SERAC_GAP if kind == Kind.SERAC else WALK_GAP
	if collider_radius <= 0.0:
		gap = 0.25 * size
	if not _fits(p, collider_radius, gap, block):
		return null

	var ground := _ground(p)
	var gradient := Vector2(ground.y, ground.z)
	var yaw := rng.randf_range(0.0, TAU)
	if kind == Kind.CONIFER and variant == ScatterMeshes.Conifer.FLAGGED or kind == Kind.SHRUB and variant == MAT_SHRUB:
		yaw = LEE.angle() + rng.randf_range(-0.35, 0.35)
	var height := size * rings.height_of(kind, variant)
	var tilt := 0.0
	var sink := 0.12
	match kind:
		Kind.CONIFER, Kind.SNAG:
			# The trunk's downhill side reaches the ground too
			sink += minf(gradient.length(), 1.0) * (0.05 * size)
		Kind.SHRUB:
			tilt = 0.7
			sink = size * 0.12
		Kind.TUFT:
			tilt = 1.0
			sink = 0.02
		Kind.ROCK:
			tilt = 1.0
			sink = height * (rng.randf_range(0.1, 0.35) if on_snow else 0.1)
		Kind.BOULDER:
			tilt = 0.85
			sink = height * (rng.randf_range(0.1, 0.4) if on_snow else rng.randf_range(0.05, 0.18))
		Kind.SERAC:
			tilt = 0.35
			sink = size * 0.08
	if size > 1.1 and tilt > 0.0:
		gradient = _gradient(i)
	var basis := _settled(gradient, tilt, yaw)
	if kind == Kind.SNAG:
		# Dead trees lean
		basis = basis * Basis(Vector3.RIGHT, rng.randf_range(-0.14, 0.14))
	elif kind == Kind.CONIFER and size < 4.6 and (_heights[i] - _low) / _span > _forest_edge_at(i):
		# Bent by the storms at the treeline, all the same way
		basis = Basis(Vector3(LEE.y, 0.0, -LEE.x), rng.randf_range(0.04, 0.16)) * basis
	elif kind == Kind.BOULDER or kind == Kind.ROCK:
		basis = basis * Basis(Vector3.RIGHT, rng.randf_range(-0.12, 0.12))
	var y := ground.x - sink
	if tilt > 0.0:
		var hollow := _hollow_under(p, basis, ground.x, footprint * 0.8)
		# A big one can bridge a dip its outermost edge does not reach
		if size > 1.1:
			hollow = maxf(hollow, _hollow_under(p, basis, ground.x, footprint * 0.55))
		# A big block stands firm, or it looks about to fall
		if hollow > height * (0.45 if size < 2.6 else 0.22):
			return null
		y -= hollow
	elif kind == Kind.CONIFER or kind == Kind.SNAG:
		# On the edge of a step the foot reaches down over it
		var hollow := _hollow_under(p, basis, ground.x, 0.04 * size)
		if hollow > MAX_STEP_UNDER_TRUNK:
			return null
		y = minf(y, ground.x - hollow - 0.05)

	var obj := ScatterObject.new()
	obj.kind = kind
	obj.variant = variant
	obj.size = size
	obj.footprint = footprint
	obj.basis = basis
	obj.position = Vector3(p.x, y, p.y)
	if collider_radius > 0.0:
		obj.collider_radius = collider_radius
		match kind:
			Kind.BOULDER:
				obj.collider_height = snappedf(height * 0.85, 0.1)
			Kind.SERAC:
				obj.collider_height = snappedf(height * 0.85, 0.1)
			_:
				obj.collider_height = snappedf(minf(size, 6.0), 0.5)
	_add(obj, block)
	return obj


## Which mesh: a boulder or a stone for this ground, a tree for this place
func _pick_variant(i: int, kind: int, size: float, on_snow: bool, rng: RandomNumberGenerator) -> int:
	var count := int(VARIANTS[kind])
	match kind:
		Kind.BOULDER, Kind.ROCK:
			var bare := int(BARE_VARIANTS[kind])
			var picked := rng.randi_range(bare, count - 1) if on_snow else rng.randi_range(0, bare - 1)
			# As big as a house a slab or a wedge is a white board
			if kind == Kind.BOULDER and size >= FLAT_BOULDER and ScatterRings.BOULDER_STYLES[picked] in [ScatterMeshes.Boulder.SLAB, ScatterMeshes.Boulder.WEDGE]:
				return bare if on_snow else 0
			return picked
		Kind.CONIFER:
			var trees: Array[int] = FOREST_TREES
			if (_heights[i] - _low) / _span > _forest_edge_at(i) - STORM_BELT:
				trees = STORM_TREES
			elif size < 3.6:
				trees = YOUNG_TREES
			return trees[rng.randi_range(0, trees.size() - 1)]
	return rng.randi_range(0, count - 1)


## A trunk lying in the forest: both ends on the ground, no hump or hollow under
## its middle
func _put_log(p: Vector2, rng: RandomNumberGenerator) -> void:
	var length := rng.randf_range(3.5, 8.0)
	var i := _cell_index(p)
	if i < 0 or not _ground_suits(i, Kind.LOG, length):
		return
	var half := Vector2.from_angle(rng.randf() * TAU) * length * 0.5
	var radius := snappedf(clampf(0.045 * length, 0.15, 0.35), 0.05)
	if not _is_clear(p, Kind.LOG, length * 0.5 + radius, length * 0.5):
		return
	for part in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		if not _fits(p + half * part, radius, 0.3, 0):
			return
	var from := _ground(p - half).x
	var to := _ground(p + half).x
	var middle := _ground(p).x
	var hump := middle - (from + to) * 0.5
	if hump > radius * 0.8 or hump < -0.3:
		return
	var along := Vector3(half.x * 2.0, to - from, half.y * 2.0).normalized()
	var across := along.cross(Vector3.UP).normalized()
	var obj := ScatterObject.new()
	obj.kind = Kind.LOG
	obj.variant = rng.randi_range(0, int(VARIANTS[Kind.LOG]) - 1)
	obj.size = length
	obj.footprint = length * 0.5
	obj.basis = Basis(along, across.cross(along), across)
	obj.position = Vector3(p.x, minf(middle, (from + to) * 0.5) - 0.06, p.y)
	obj.collider_radius = radius
	obj.collider_height = radius * 2.0
	_add(obj, 0)


## May this kind stand on a cell at all?
func _ground_suits(i: int, kind: int, size: float) -> bool:
	var steep := _slope[i]
	if kind == Kind.SERAC:
		return _glacier[i] == 1 and steep >= SERAC_MIN_SLOPE - 3.0 and steep <= MAX_SERAC_SLOPE
	if _glacier[i] == 1 or _surface[i] == GameEnums.SurfaceType.ICE:
		return false
	match kind:
		Kind.BOULDER:
			return steep <= (MAX_BOULDER_SLOPE if size < 2.6 else MAX_LANDMARK_SLOPE) and _cliff[i] >= maxf(2.0, size * 0.6)
		Kind.ROCK:
			return steep <= (MAX_BOULDER_SLOPE if _is_snow(_surface[i]) else MAX_ROCK_SLOPE)
		Kind.TUFT:
			return steep <= MAX_BOULDER_SLOPE
	if steep > MAX_TREE_SLOPE or _cliff[i] < 4.0:
		return false
	return (_heights[i] - _low) / _span <= treeline_fraction + (SHRUB_BELT if kind == Kind.SHRUB else 0.0)


## Clear of the corridor, the summit, base camp and the world's edge?
func _is_clear(p: Vector2, kind: int, collider_radius: float, footprint: float) -> bool:
	var margin := footprint + 3.0
	var at := p - _origin
	if at.x < margin or at.y < margin or at.x > float(_width) * _cell - margin or at.y > float(_depth) * _cell - margin:
		return false
	var solid := collider_radius > 0.0
	var summit := terrain_service.start_position
	if summit != Vector3.ZERO:
		var keep := SUMMIT_CLEARANCE + collider_radius if solid else SUMMIT_SMALL_CLEARANCE + footprint
		if p.distance_squared_to(Vector2(summit.x, summit.z)) < keep * keep:
			return false
	var base := terrain_service.goal_position
	if base != Vector3.ZERO:
		var keep := BASE_CAMP_CLEARANCE + collider_radius if solid else BASE_CAMP_SMALL_CLEARANCE + footprint
		if kind == Kind.CONIFER or kind == Kind.SNAG or kind == Kind.LOG:
			keep = BASE_CAMP_TREE_CLEARANCE + collider_radius
		if p.distance_squared_to(Vector2(base.x, base.z)) < keep * keep:
			return false
	var keep_route := SMALL_CLEARANCE + footprint
	if solid:
		keep_route = CORRIDOR_CLEARANCE + collider_radius
		if kind == Kind.CONIFER:
			keep_route = maxf(keep_route, BRANCH_CLEARANCE + footprint)
	return _route_distance(p) >= keep_route


## Room among the colliders? Something with a collider keeps gap from the edge
## of every other; something without only keeps out of them. Pieces of the same
## block may touch.
func _fits(p: Vector2, radius: float, gap: float, block: int) -> bool:
	var reach := (radius + gap) / _cell
	var fx := (p.x - _origin.x) / _cell
	var fz := (p.y - _origin.y) / _cell
	for z in range(maxi(int(fz - reach), 0), mini(int(fz + reach), _depth - 1) + 1):
		var row := z * _width
		for x in range(maxi(int(fx - reach), 0), mini(int(fx + reach), _width - 1) + 1):
			var entry := _blocked[row + x]
			while entry != EMPTY:
				var index := _entry_object[entry]
				var other := objects[index]
				var needed := other.collider_radius
				if block != 0 and _blocks[index] == block:
					needed = (needed + radius) * 0.8
				else:
					needed += radius + (maxf(gap, SERAC_GAP) if other.kind == Kind.SERAC and radius > 0.0 else gap)
				if other.distance_to(p) < needed:
					return false
				entry = _entry_next[entry]
	return true


## Upright, or leaning with the ground (tilt 0-1), turned by yaw. gradient: rise
## per metre along x and z
func _settled(gradient: Vector2, tilt: float, yaw: float) -> Basis:
	if tilt <= 0.0:
		return Basis(Vector3.UP, -yaw)
	var up := Vector3(-gradient.x * tilt, 1.0, -gradient.y * tilt).normalized()
	var side := Vector3(cos(yaw), 0.0, sin(yaw))
	var right := (side - up * side.dot(up)).normalized()
	return Basis(right, up, right.cross(up))


## How far the ground falls away under the edge of a footprint that rests at
## height on it (metres; 0 = it touches all round)
func _hollow_under(p: Vector2, basis: Basis, height: float, radius: float) -> float:
	var hollow := 0.0
	for direction: Vector3 in [basis.x, -basis.x, basis.z, -basis.z]:
		var out := direction * radius
		hollow = maxf(hollow, height + out.y - _ground(p + Vector2(out.x, out.z)).x)
	return hollow


func _add(obj: ScatterObject, block: int) -> void:
	var index := objects.size()
	obj.placed_height = obj.position.y
	objects.append(obj)
	_blocks.append(block)
	var at := Vector2(obj.position.x, obj.position.z)
	var bucket := _bucket_of(at)
	_bucket_next.append(_bucket_first[bucket])
	_bucket_first[bucket] = index
	if obj.collider_radius <= 0.0:
		return
	# The cells its collider covers
	var half := Vector2(obj.collider_radius, obj.collider_radius)
	if obj.kind == Kind.LOG:
		half += Vector2(absf(obj.basis.x.x), absf(obj.basis.x.z)) * obj.size * 0.5
	var from := (at - half - _origin) / _cell
	var to := (at + half - _origin) / _cell
	for z in range(maxi(int(from.y), 0), mini(int(to.y), _depth - 1) + 1):
		for x in range(maxi(int(from.x), 0), mini(int(to.x), _width - 1) + 1):
			var cell := z * _width + x
			_entry_object.append(index)
			_entry_next.append(_blocked[cell])
			_blocked[cell] = _entry_object.size() - 1


func _bucket_of(p: Vector2) -> int:
	var x := clampi(int((p.x - _origin.x) / BUCKET), 0, _bucket_width - 1)
	var z := clampi(int((p.y - _origin.y) / BUCKET), 0, _bucket_depth - 1)
	return z * _bucket_width + x


# =============================================================================
# COLLISION
# =============================================================================

## Two static bodies, one of them for the blocks that hide what is behind them,
## each object with a shape or a few in one of them. Sizes are rounded to a few
## steps, so most objects share their shapes with others of their size.
func _build_colliders() -> void:
	_collision_body = _new_body("ScatterColliders", OBSTACLE_LAYER)
	_block_body = _new_body("ScatterBlocks", OBSTACLE_LAYER | TERRAIN_LAYER)
	var known := {}
	for obj in objects:
		if obj.collider_radius <= 0.0:
			continue
		# All that is round shares its cylinders
		var key := Vector3i(EMPTY, roundi(obj.collider_radius * 100.0), roundi(obj.collider_height * 10.0))
		if obj.is_shaped():
			key = Vector3i(obj.kind, obj.variant, roundi(obj.size * 10.0))
		elif obj.kind == Kind.LOG:
			key = Vector3i(obj.kind, roundi(obj.collider_radius * 100.0), roundi(obj.size * 10.0))
		if not known.has(key):
			known[key] = _new_shapes(obj)
		var body := _block_body if obj.hides_climber() else _collision_body
		obj.shape_owner = body.create_shape_owner(obj)
		_seat_collider(obj)
		for shape: Shape3D in known[key]:
			body.shape_owner_add_shape(obj.shape_owner, shape)
		_collider_count += 1
	add_child(_collision_body)
	add_child(_block_body)


## What an object's collider is made of: a hull for each solid of a block, a box
## for a log, a cylinder for anything else
func _new_shapes(obj: ScatterObject) -> Array[Shape3D]:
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
	return shapes


## Put an object's collider where the object is
func _seat_collider(obj: ScatterObject) -> void:
	var body := _block_body if obj.hides_climber() else _collision_body
	var place := Transform3D(obj.basis, obj.position)
	if not obj.is_shaped():
		# Cylinders stand upright, they and boxes have their middle in the middle
		place = Transform3D(obj.basis if obj.kind == Kind.LOG else Basis.IDENTITY, obj.position + Vector3(0.0, obj.collider_height * 0.5, 0.0))
	body.shape_owner_set_transform(obj.shape_owner, place)


func _new_body(body_name: String, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.collision_layer = layer
	body.collision_mask = 0
	body.add_to_group("scatter_obstacle")
	return body


# =============================================================================
# WHEN THE GROUND CHANGES
# =============================================================================

## The slab that slides off takes the snow away under everything that stood on
## it: whatever stands there comes down with the ground. Debris rises round the
## foot of things and lifts none of them. Reckoned from the height each was placed
## at and all that has changed since, so that a mountain put back as it was left
## looks as it did
func _on_terrain_updated() -> void:
	if terrain_service == null or not terrain_service.modified or built_serial != terrain_service.load_serial:
		return
	var changes: Dictionary = terrain_service.get_changed_heights()
	# What reaches into the ground that changed now stands there or next to it
	var changed := {}
	for key in terrain_service.changed_vertices:
		changed[_bucket_of(terrain_service.vertex_position(key))] = true
	var round_it := {}
	for bucket: int in changed:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				round_it[bucket + dz * _bucket_width + dx] = true
	var moved := {}
	for bucket: int in round_it:
		if bucket < 0 or bucket >= _bucket_first.size():
			continue
		var index := _bucket_first[bucket]
		while index != EMPTY:
			var obj := objects[index]
			var height := obj.placed_height + _lowered_under(obj, changes)
			if absf(height - obj.position.y) > 0.01:
				moved[index] = height - obj.position.y
				obj.position.y = height
				if obj.shape_owner >= 0:
					_seat_collider(obj)
			index = _bucket_next[index]
	if not moved.is_empty():
		rings.lower(moved)


## How far the ground has gone down under an object (metres, 0 or less): under
## the foot of a trunk, under the lowest edge of anything that lies broad
func _lowered_under(obj: ScatterObject, changes: Dictionary) -> float:
	var middle := Vector2(obj.position.x, obj.position.z)
	var lowered := _lowered_at(middle, changes)
	if obj.kind == Kind.CONIFER or obj.kind == Kind.SNAG:
		return lowered
	var reach := obj.footprint * 0.7
	for side: Vector3 in [obj.basis.x, obj.basis.z]:
		var out := Vector2(side.x, side.z) * reach
		lowered = minf(lowered, minf(_lowered_at(middle + out, changes), _lowered_at(middle - out, changes)))
		if obj.kind == Kind.LOG:
			break
	return lowered


## The same for a point: on the triangle of the ground it lies on (see _ground).
## changes: metres added by the terrain service's vertex keys
func _lowered_at(p: Vector2, changes: Dictionary) -> float:
	var at := (p - _origin) / _cell
	var corner := Vector2i(at.floor())
	at -= Vector2(corner)
	corner += terrain_service.vertex_key(_origin)
	var along_x: float = changes.get(corner + Vector2i(1, 0), 0.0)
	var along_z: float = changes.get(corner + Vector2i(0, 1), 0.0)
	if at.x + at.y <= 1.0:
		var near: float = changes.get(corner, 0.0)
		return minf(near + (along_x - near) * at.x + (along_z - near) * at.y, 0.0)
	var far: float = changes.get(corner + Vector2i.ONE, 0.0)
	return minf(far + (along_z - far) * (1.0 - at.x) + (along_x - far) * (1.0 - at.y), 0.0)


# =============================================================================
# QUERIES
# =============================================================================

## Objects whose centre lies within radius (XZ) of a point, in no order
func _objects_around(p: Vector2, radius: float) -> Array[ScatterObject]:
	var found: Array[ScatterObject] = []
	if _bucket_first.is_empty():
		return found
	var low := (p - _origin - Vector2(radius, radius)) / BUCKET
	var high := (p - _origin + Vector2(radius, radius)) / BUCKET
	var limit := radius * radius
	for z in range(maxi(floori(low.y), 0), mini(floori(high.y), _bucket_depth - 1) + 1):
		for x in range(maxi(floori(low.x), 0), mini(floori(high.x), _bucket_width - 1) + 1):
			var index := _bucket_first[z * _bucket_width + x]
			while index != EMPTY:
				var obj := objects[index]
				var dx := obj.position.x - p.x
				var dz := obj.position.z - p.y
				if dx * dx + dz * dz <= limit:
					found.append(obj)
				index = _bucket_next[index]
	return found


## Objects within radius (XZ) of a point, nearest first
func get_objects_near(center: Vector3, radius: float) -> Array[ScatterObject]:
	var flat := Vector2(center.x, center.z)
	var found := _objects_around(flat, radius)
	if found.size() > 1:
		found.sort_custom(func(a: ScatterObject, b: ScatterObject) -> bool:
			return flat.distance_squared_to(Vector2(a.position.x, a.position.z)) < flat.distance_squared_to(Vector2(b.position.x, b.position.z)))
	return found


## Trees at least min_size tall within radius (XZ) of a point
func count_trees_near(center: Vector3, radius: float, min_size: float) -> int:
	var trees := 0
	for obj in _objects_around(Vector2(center.x, center.z), radius):
		if obj.size >= min_size and obj.is_tree():
			trees += 1
	return trees


## Is a point inside the branches of a tree, reckoned margin metres wider than
## they are? They fill a cone from the ground to the top
func is_in_branches(point: Vector3, margin: float) -> bool:
	for obj in _objects_around(Vector2(point.x, point.z), MAX_BRANCHES + margin):
		var above := point.y - obj.position.y
		if above < 0.0 or above > obj.size or not obj.is_tree():
			continue
		var branches := maxf(obj.footprint, 1.0) * (1.0 - above / obj.size) + margin
		if Vector2(point.x - obj.position.x, point.z - obj.position.z).length() < branches:
			return true
	return false


## Number of objects of each kind
func count_by_kind() -> Dictionary:
	var counts := {}
	for kind in Kind.values():
		counts[kind] = 0
	for obj in objects:
		counts[obj.kind] += 1
	return counts


## Number of colliders built
func get_collider_count() -> int:
	return _collider_count


## Tree positions (map symbols)
func get_tree_points() -> PackedVector2Array:
	var points := PackedVector2Array()
	for obj in objects:
		if obj.kind == Kind.CONIFER or obj.kind == Kind.SNAG:
			points.append(Vector2(obj.position.x, obj.position.z))
	return points


## Positions of the boulders at least min_size across (map symbols: what a
## surveyor would draw, not every stone)
func get_boulder_points(min_size: float = 2.0) -> PackedVector2Array:
	var points := PackedVector2Array()
	for obj in objects:
		if obj.kind == Kind.BOULDER and obj.size >= min_size:
			points.append(Vector2(obj.position.x, obj.position.z))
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
