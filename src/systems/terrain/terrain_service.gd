class_name TerrainService
extends Node
## Central service for terrain queries and management
## Provides the main API for other systems to interact with terrain
##
## Owns a TerrainGenerator child, so loading terrain automatically produces
## render meshes and StaticBody3D collision (collision_layer 1).

# =============================================================================
# SIGNALS
# =============================================================================

signal terrain_loaded(mountain_id: String)
signal chunk_loaded(chunk_coords: Vector2i)
signal terrain_updated()
## The ground of a chunk now has all its detail (fine meshes, trees, stones), or
## has lost it again. The mountain itself is the same: terrain_updated is only
## for ground that has changed
signal chunk_ready(chunk_coords: Vector2i)
signal chunk_dropped(chunk_coords: Vector2i)

# =============================================================================
# CONFIGURATION
# =============================================================================

## Size of each chunk in world units
@export var chunk_size: float = 64.0

## Resolution of each chunk (cells per side)
@export var chunk_resolution: int = 32

## How many chunks to keep loaded around player
@export var load_radius: int = 3

## Chunks along x and along z for procedural mountains (chunk_size metres each).
## Zero: as many as the mountain asks for (MountainData.chunks)
@export var world_chunks: Vector2i = Vector2i.ZERO

## Radius of the base camp goal area (metres)
@export var goal_radius: float = 15.0

# =============================================================================
# STATE
# =============================================================================

## Currently loaded mountain ID
var current_mountain: String = ""

## Loaded terrain chunks (chunk_coords -> TerrainChunk)
var chunks: Dictionary = {}

## The whole mountain as plain arrays, and seen from afar (8 m nodes)
var grid: TerrainGrid = null
var overview: TerrainOverview = null

## Chunks along x and along z, and the one in the north-western corner
var chunk_count: Vector2i = Vector2i.ZERO
var first_chunk: Vector2i = Vector2i.ZERO

## Terrain bounds
var terrain_bounds_min: Vector3 = Vector3.ZERO
var terrain_bounds_max: Vector3 = Vector3.ZERO

## Safe spawn point on the summit plateau (y = ground height)
var start_position: Vector3 = Vector3.ZERO

## Base camp centre on the low side (y = ground height)
var goal_position: Vector3 = Vector3.ZERO

## True while load_terrain() is running (chunk_loaded signals are bulk)
var is_loading: bool = false

## Incremented on every load_terrain(); lets the generator skip duplicate rebuilds
var load_serial: int = 0

## The mountain start_loading() was asked for
var _loading_id: String = ""

## Corridor polyline from summit to base camp (world positions, procedural terrain only)
var corridor: PackedVector3Array = PackedVector3Array()

## Analysis tools
var slope_analyzer: SlopeAnalyzer
var surface_classifier: SurfaceClassifier

## DEM data loader
var dem_loader: DEMLoader

## Mesh + collision builder (child node)
var generator: TerrainGenerator

## Trees and boulders (child node, rebuilt after every load)
var scatter: TerrainScatter

## The glacier and its crevasses (procedural terrain only; null when none)
var glacier: GlacierField = null

## Ribs, crags, gullies and knolls on the mountain (procedural terrain only;
## ProceduralMountainGenerator.Landform)
var landforms: Array = []

## The heights were changed after loading (a crevasse opened, an avalanche
## ran): the next run reloads the mountain fresh
var modified: bool = false

## Everything that has changed the ground since the mountain was loaded:
## metres added at each vertex (vertex key -> metres), and what the edits
## flagged on the cells (debris depth; the bed a slab slid off). A run set
## aside saves it (get_changes) and puts it back on the fresh mountain
## (restore_changes), so avalanche debris and opened crevasses are still there.
var _changed_heights: Dictionary = {}
var _changed_debris: Dictionary = {}
var _changed_beds: Dictionary = {}

## Of a deferred edit (apply_height_deltas), what is still to come: the changed
## vertices whose slopes and surfaces are out of date, a square of ground in
## each, and the chunk meshes that are. One a frame is done, nearest the climber
## first, the ground before the meshes
var _pending_edits: Array[Dictionary] = []
var _pending_meshes: Dictionary = {}
const MESH_REBUILDS_PER_FRAME := 1
## What is this close to the climber does not wait (metres)
const UNDERFOOT := 6.0
## Vertices along the side of the squares in which a deferred edit is done
const EDIT_PART := 16

## The number of the shape the generator gives the mountains. It goes up
## whenever the same mountain comes out with its ground in another place, so
## that a run set aside on the old shape is not put back on the new one as it
## stood: its changes of height belong to ground that is not there any more
## (restore_changes), and the climber has to be stood on what is
## (is_same_ground). 1: the bare face. 2: ribs, crags, gullies and knolls.
## 3: outcrops and drifts beside the route as well.
const GROUND_SHAPE := 3
## A climber whose feet are this close to the ground stands on it: on a slope
## the round foot of the body rests a little above the surface (metres)
const FEET_ON_GROUND := 0.6

## Where the ground changed last, seen from above, and which of its vertices
## were moved (vertex_key), for whoever hears terrain_updated and has only
## something to do with one part of the mountain
var changed_area: Rect2 = NOWHERE
var changed_vertices: Array[Vector2i] = []
const NOWHERE := Rect2(1.0e6, 1.0e6, 0.0, 0.0)

## A saved change of height larger than this is not believed (metres)
const MAX_RESTORED_DELTA := 200.0

## How far round an opened crevasse the cliff distances are refreshed (metres)
const CLIFF_UPDATE_RADIUS := 45.0

## In a slot whose bridge has fallen: from this far below the lip (metres) it is
## the bridge's debris, above it the walls. Bridges fall at least 4 m.
const BRIDGE_DEBRIS_DEPTH := 2.5

## Current mountain manifest (loaded from DEM files)
var current_manifest: Dictionary = {}

## Result of the last procedural generation (null for DEM terrain)
var procedural_result: ProceduralMountainGenerator.Result = null

## World xz of chunk (0, 0)'s origin (DEM terrain may be offset)
var _chunk_origin: Vector2 = Vector2.ZERO

## Cached cell for frequent queries
var _cached_cell: TerrainCell = null
var _cached_position: Vector3 = Vector3.INF

# =============================================================================
# LIFECYCLE
# =============================================================================

## Exported chunk layout, remembered so DEM overrides can be undone
var _default_chunk_size: float = 0.0
var _default_chunk_resolution: int = 0


func _ready() -> void:
	_default_chunk_size = chunk_size
	_default_chunk_resolution = chunk_resolution
	slope_analyzer = SlopeAnalyzer.new()
	slope_analyzer.cell_size = chunk_size / chunk_resolution

	surface_classifier = SurfaceClassifier.new()

	dem_loader = DEMLoader.new()

	# Mesh/collision builder must exist before anyone can load terrain
	generator = TerrainGenerator.new()
	generator.name = "TerrainGenerator"
	add_child(generator)

	# Trees and boulders, rebuilt after every load
	scatter = TerrainScatter.new()
	add_child(scatter)

	# Register with service locator
	ServiceLocator.register_service("TerrainService", self)

	print("[TerrainService] Initialized")


# =============================================================================
# TERRAIN LOADING
# =============================================================================

## Load terrain for a mountain
func load_terrain(mountain_id: String) -> bool:
	print("[TerrainService] Loading terrain: %s" % mountain_id)
	var started := Time.get_ticks_msec()

	# A chunked DEM may override the chunk layout; restore the defaults so
	# the next mountain is not built with the previous one's settings
	if _default_chunk_size > 0.0:
		chunk_size = _default_chunk_size
		chunk_resolution = _default_chunk_resolution
		slope_analyzer.cell_size = chunk_size / chunk_resolution

	is_loading = true
	current_mountain = mountain_id
	chunks.clear()
	current_manifest.clear()
	corridor.clear()
	procedural_result = null
	landforms = []
	glacier = null
	modified = false
	changed_area = NOWHERE
	changed_vertices = []
	_changed_heights.clear()
	_changed_debris.clear()
	_changed_beds.clear()
	_pending_edits.clear()
	_pending_meshes.clear()
	_chunk_origin = Vector2.ZERO
	grid = null
	overview = null
	_cached_cell = null
	_cached_position = Vector3.INF

	var loaded_from_dem := false
	if dem_loader.mountain_exists(mountain_id):
		loaded_from_dem = _load_terrain_from_dem(mountain_id)
		if not loaded_from_dem:
			push_warning("[TerrainService] No usable DEM data for %s, using procedural terrain" % mountain_id)
			chunks.clear()
			current_manifest.clear()
			_chunk_origin = Vector2.ZERO

	if not loaded_from_dem:
		_generate_procedural_terrain(mountain_id)

	_finalize_world(mountain_id if loaded_from_dem else "")

	if loaded_from_dem:
		_apply_manifest_positions()

	is_loading = false
	load_serial += 1

	# Meshes + collision (the generator skips the duplicate rebuild on terrain_loaded)
	if generator != null:
		generator.rebuild_all()

	# Trees and boulders, before anyone hears terrain_loaded (maps, anchors)
	if scatter != null:
		scatter.rebuild(self)

	print("[TerrainService] Terrain ready in %d ms" % (Time.get_ticks_msec() - started))
	_print_terrain_stats()

	var emit_started := Time.get_ticks_msec()
	terrain_loaded.emit(mountain_id)
	terrain_updated.emit()
	var listeners_ms := Time.get_ticks_msec() - emit_started
	if listeners_ms > 50:
		print("[TerrainService] terrain_loaded listeners took %d ms" % listeners_ms)
	return true


## Load terrain from DEM data files (chunks only; analysis happens in _finalize_world)
func _load_terrain_from_dem(mountain_id: String) -> bool:
	print("[TerrainService] Loading from DEM files: %s" % mountain_id)

	current_manifest = dem_loader.load_mountain_manifest(mountain_id)
	if current_manifest.is_empty():
		return false

	# Get chunk configuration
	var chunk_config := dem_loader.get_chunk_config(mountain_id)
	var uses_chunks: bool = chunk_config.get("enabled", false)

	if uses_chunks:
		# Load multi-chunk terrain
		return _load_chunked_dem_terrain(mountain_id, chunk_config)
	else:
		# Load single heightmap terrain
		return _load_single_dem_terrain(mountain_id)


## Load terrain from a single DEM heightmap file
func _load_single_dem_terrain(mountain_id: String) -> bool:
	var heightmap_result := dem_loader.load_heightmap(mountain_id)

	if heightmap_result.has("error"):
		push_warning("[TerrainService] %s" % heightmap_result.error)
		return false

	var heightmap_data: PackedFloat32Array = heightmap_result.data
	var heightmap_resolution: int = heightmap_result.resolution
	var manifest: Dictionary = heightmap_result.manifest

	# Get terrain bounds from manifest
	var bounds: Dictionary = manifest.get("bounds", {})
	var min_x: float = bounds.get("min_x", 0.0)
	var min_z: float = bounds.get("min_z", 0.0)
	var world_width: float = bounds.get("max_x", 1000.0) - min_x
	var world_depth: float = bounds.get("max_z", 1000.0) - min_z
	_chunk_origin = Vector2(min_x, min_z)

	# Calculate how many chunks we need
	var chunks_x := maxi(1, int(ceil(world_width / chunk_size)))
	var chunks_z := maxi(1, int(ceil(world_depth / chunk_size)))

	print("[TerrainService] Creating %dx%d chunks from %dx%d heightmap" % [
		chunks_x, chunks_z, heightmap_resolution, heightmap_resolution
	])

	# Create chunks from the heightmap
	for cz in range(chunks_z):
		for cx in range(chunks_x):
			var chunk_coords := Vector2i(cx, cz)
			var chunk := _create_chunk_from_heightmap(
				chunk_coords,
				heightmap_data,
				heightmap_resolution,
				world_width,
				world_depth,
				min_x,
				min_z
			)
			chunks[chunk_coords] = chunk
			chunk_loaded.emit(chunk_coords)

	print("[TerrainService] DEM terrain loaded: %d chunks" % chunks.size())
	return true


## Load multi-chunk DEM terrain
func _load_chunked_dem_terrain(mountain_id: String, chunk_config: Dictionary) -> bool:
	var count_x: int = chunk_config.get("count_x", 1)
	var count_z: int = chunk_config.get("count_z", 1)
	var config_chunk_size: float = chunk_config.get("chunk_size", chunk_size)
	var config_resolution: int = chunk_config.get("chunk_resolution", chunk_resolution)

	# Update service configuration to match DEM data
	chunk_size = config_chunk_size
	chunk_resolution = config_resolution
	slope_analyzer.cell_size = chunk_size / chunk_resolution

	print("[TerrainService] Loading %dx%d chunks" % [count_x, count_z])

	for cz in range(count_z):
		for cx in range(count_x):
			var chunk_coords := Vector2i(cx, cz)
			var heightmap_result := dem_loader.load_heightmap(mountain_id, chunk_coords)

			if heightmap_result.has("error"):
				push_warning("[TerrainService] Failed to load chunk %s: %s" % [
					chunk_coords, heightmap_result.error
				])
				continue

			var chunk := TerrainChunk.new(chunk_coords, chunk_size, chunk_resolution)
			chunk.height_lookup = get_grid_height
			chunk.load_heightmap(heightmap_result.data, heightmap_result.resolution)

			chunks[chunk_coords] = chunk
			chunk_loaded.emit(chunk_coords)

	print("[TerrainService] Chunked DEM terrain loaded: %d chunks" % chunks.size())
	return chunks.size() > 0


## Create a chunk from a portion of the full heightmap
func _create_chunk_from_heightmap(
	chunk_coords: Vector2i,
	full_heightmap: PackedFloat32Array,
	heightmap_resolution: int,
	world_width: float,
	world_depth: float,
	origin_x: float,
	origin_z: float
) -> TerrainChunk:
	var chunk := TerrainChunk.new(chunk_coords, chunk_size, chunk_resolution)
	chunk.height_lookup = get_grid_height

	# Adjust world origin based on terrain origin offset
	chunk.world_origin.x = origin_x + chunk_coords.x * chunk_size
	chunk.world_origin.z = origin_z + chunk_coords.y * chunk_size
	chunk.refresh_cell_positions()

	# Sample from full heightmap into chunk heightmap
	var chunk_heightmap := PackedFloat32Array()
	chunk_heightmap.resize(chunk_resolution * chunk_resolution)

	for z in range(chunk_resolution):
		for x in range(chunk_resolution):
			# Calculate world position for this sample
			var world_x := chunk.world_origin.x + x * chunk.cell_size
			var world_z := chunk.world_origin.z + z * chunk.cell_size

			# Map to heightmap coordinates
			var hm_x := (world_x - origin_x) / world_width * (heightmap_resolution - 1)
			var hm_z := (world_z - origin_z) / world_depth * (heightmap_resolution - 1)

			# Bilinear sample from heightmap
			var height := _sample_heightmap_bilinear(
				full_heightmap,
				heightmap_resolution,
				hm_x,
				hm_z
			)

			chunk_heightmap[z * chunk_resolution + x] = height

	chunk.load_heightmap(chunk_heightmap, chunk_resolution)

	return chunk


## Bilinear sample from heightmap array
func _sample_heightmap_bilinear(
	heightmap: PackedFloat32Array,
	resolution: int,
	x: float,
	z: float
) -> float:
	var x0 := clampi(int(x), 0, resolution - 1)
	var z0 := clampi(int(z), 0, resolution - 1)
	var x1 := mini(x0 + 1, resolution - 1)
	var z1 := mini(z0 + 1, resolution - 1)

	var fx := clampf(x - x0, 0.0, 1.0)
	var fz := clampf(z - z0, 0.0, 1.0)

	var h00 := heightmap[z0 * resolution + x0]
	var h10 := heightmap[z0 * resolution + x1]
	var h01 := heightmap[z1 * resolution + x0]
	var h11 := heightmap[z1 * resolution + x1]

	var h0 := lerpf(h00, h10, fx)
	var h1 := lerpf(h01, h11, fx)

	return lerpf(h0, h1, fz)


## Apply surface type overlay from DEM data
func _apply_surface_overlay(mountain_id: String) -> void:
	var overlay_data := dem_loader.load_surface_overlay(mountain_id)
	if overlay_data.is_empty():
		return

	var image: Image = overlay_data.get("image")
	var color_map: Dictionary = overlay_data.get("color_map", {})

	if image == null or color_map.is_empty():
		return

	print("[TerrainService] Applying surface overlay")

	# Get terrain bounds for coordinate mapping
	var bounds := dem_loader.get_terrain_bounds(mountain_id)
	var world_width: float = bounds.max_x - bounds.min_x
	var world_depth: float = bounds.max_z - bounds.min_z

	for chunk in chunks.values():
		for x in range(chunk.resolution):
			for z in range(chunk.resolution):
				var cell: TerrainCell = chunk.get_cell(Vector2i(x, z))

				# Map cell position to image coordinates
				var world_x: float = cell.position.x
				var world_z: float = cell.position.z
				var img_x := int((world_x - bounds.min_x) / world_width * image.get_width())
				var img_z := int((world_z - bounds.min_z) / world_depth * image.get_height())

				img_x = clampi(img_x, 0, image.get_width() - 1)
				img_z = clampi(img_z, 0, image.get_height() - 1)

				var pixel := image.get_pixel(img_x, img_z)
				var surface_type := _color_to_surface_type(pixel, color_map)

				if surface_type != -1:
					cell.surface_type = surface_type as GameEnums.SurfaceType
					cell.surface_firmness = surface_classifier.get_firmness(cell.surface_type)
					cell.friction = surface_classifier.get_friction(cell.surface_type)


## Convert color to surface type based on color map
func _color_to_surface_type(color: Color, color_map: Dictionary) -> int:
	var best_match := -1
	var best_distance := 1000.0

	for surface_name in color_map:
		var map_color: Dictionary = color_map[surface_name]
		var target := Color(
			map_color.get("r", 0.0),
			map_color.get("g", 0.0),
			map_color.get("b", 0.0)
		)

		# Color distance
		var dist := sqrt(
			pow(color.r - target.r, 2) +
			pow(color.g - target.g, 2) +
			pow(color.b - target.b, 2)
		)

		if dist < best_distance and dist < 0.1:  # Threshold for matching
			best_distance = dist
			var enum_value: Variant = GameEnums.SurfaceType.get(String(surface_name).to_upper(), -1)
			best_match = int(enum_value)

	return best_match


## Start / goal from the DEM manifest (falls back to the procedural-style guess)
func _apply_manifest_positions() -> void:
	var starts: Array = current_manifest.get("start_positions", [])
	if not starts.is_empty():
		var entry: Dictionary = starts[0]
		var x: float = entry.get("x", 0.0)
		var z: float = entry.get("z", 0.0)
		start_position = Vector3(x, get_height_at(Vector3(x, 0.0, z)), z)

	var exits: Array = current_manifest.get("exit_zones", [])
	if not exits.is_empty():
		var entry: Dictionary = exits[0]
		var x: float = entry.get("x", 0.0)
		var z: float = entry.get("z", 0.0)
		goal_position = Vector3(x, get_height_at(Vector3(x, 0.0, z)), z)
		goal_radius = float(entry.get("radius", goal_radius))


## Get list of available mountains
func get_available_mountains() -> Array[String]:
	return dem_loader.get_available_mountains()


# =============================================================================
# PROCEDURAL TERRAIN
# =============================================================================

## Build the procedural mountain used by every mountain without heightmap data
func _generate_procedural_terrain(mountain_id: String) -> void:
	var mountain: MountainDatabase.MountainData = null
	var mountain_db := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	if mountain_db != null:
		mountain = mountain_db.get_mountain(mountain_id)
	if mountain == null:
		print("[TerrainService] No mountain data for '%s', using default parameters" % mountain_id)

	var size := world_chunks
	if size == Vector2i.ZERO:
		size = mountain.chunks if mountain != null else MountainDatabase.DEFAULT_CHUNKS

	var started := Time.get_ticks_msec()
	var proc_gen := ProceduralMountainGenerator.new()
	procedural_result = proc_gen.generate(mountain_id, mountain, size, chunk_size, chunk_resolution)
	print("[TerrainService] Procedural heightfield %dx%d in %d ms (seed %d, %d cliff bands)" % [
		procedural_result.grid_width, procedural_result.grid_depth,
		Time.get_ticks_msec() - started, procedural_result.seed, procedural_result.cliff_band_count
	])

	var half := size / 2
	var res := chunk_resolution
	var grid := procedural_result.grid_width
	var heights := procedural_result.heights
	var bareness := procedural_result.bareness
	var rubble := procedural_result.rubble
	var has_landforms := bareness.size() == heights.size() and rubble.size() == heights.size()
	started = Time.get_ticks_msec()

	for cz in range(-half.y, size.y - half.y):
		for cx in range(-half.x, size.x - half.x):
			var coords := Vector2i(cx, cz)
			var chunk := TerrainChunk.new(coords, chunk_size, res)
			chunk.height_lookup = get_grid_height

			var gx0 := (cx + half.x) * res
			var gz0 := (cz + half.y) * res
			var chunk_heights := PackedFloat32Array()
			chunk_heights.resize(res * res)
			for z in range(res):
				var src_row := (gz0 + z) * grid + gx0
				var dst_row := z * res
				for x in range(res):
					chunk_heights[dst_row + x] = heights[src_row + x]

			chunk.load_heightmap(chunk_heights, res)
			if has_landforms:
				for x in range(res):
					var column: Array = chunk.cells[x]
					var src := gz0 * grid + gx0 + x
					for z in range(res):
						if bareness[src] > 0.0:
							(column[z] as TerrainCell).bareness = bareness[src]
						if rubble[src] > 0.0:
							(column[z] as TerrainCell).rubble = rubble[src]
						src += grid
			chunks[coords] = chunk
			chunk_loaded.emit(coords)
	print("[TerrainService] %d chunks (%d cells) created in %d ms" % [
		chunks.size(), chunks.size() * res * res, Time.get_ticks_msec() - started
	])

	# Corridor polyline in world space (y filled after analysis)
	corridor.clear()
	for point in procedural_result.corridor:
		corridor.append(Vector3(point.x, 0.0, point.y))

	start_position = Vector3(procedural_result.start_xz.x, 0.0, procedural_result.start_xz.y)
	goal_position = Vector3(procedural_result.goal_xz.x, 0.0, procedural_result.goal_xz.y)
	goal_radius = 15.0
	glacier = procedural_result.glacier
	landforms = procedural_result.landforms


# =============================================================================
# WORLD ANALYSIS
# =============================================================================

## Analyse every chunk, classify surfaces, compute world-wide cliff distances.
## dem_mountain_id is non-empty for DEM terrain (enables the surface overlay).
func _finalize_world(dem_mountain_id: String = "") -> void:
	if chunks.is_empty():
		return

	var started := Time.get_ticks_msec()

	# Geometry: slopes, normals, curvature (seam-aware through height_lookup)
	for chunk in chunks.values():
		chunk.analyze(false)
	var analyzed := Time.get_ticks_msec()

	_update_terrain_bounds()

	# Surfaces: snow line relative to this mountain's elevation range
	surface_classifier.configure_for_elevation_range(terrain_bounds_min.y, terrain_bounds_max.y)
	for chunk in chunks.values():
		_classify_chunk_surfaces(chunk)
	if not dem_mountain_id.is_empty():
		_apply_surface_overlay(dem_mountain_id)
	var classified := Time.get_ticks_msec()

	# Hazards: nearest cliff across chunk borders
	_compute_world_cliff_distances()
	var cliffs := Time.get_ticks_msec()

	# Derived properties (zones, exit zones, slide risk) now that surfaces + cliffs are known
	for chunk in chunks.values():
		chunk.finalize_analysis()

	_fill_grid()
	overview = TerrainOverview.new()
	overview.build(grid, glacier)

	# Ground heights for the special positions
	start_position.y = get_height_at(start_position)
	goal_position.y = get_height_at(goal_position)
	for i in range(corridor.size()):
		var point := corridor[i]
		point.y = get_height_at(point)
		corridor[i] = point

	print("[TerrainService] Analysis %d ms (slopes %d, surfaces %d, cliffs %d, derived %d)" % [
		Time.get_ticks_msec() - started,
		analyzed - started, classified - analyzed, cliffs - classified, Time.get_ticks_msec() - cliffs
	])


## Lay the heights and what decides the surface of all chunks out in one grid
func _fill_grid() -> void:
	var last := Vector2i(-(1 << 20), -(1 << 20))
	first_chunk = Vector2i(1 << 20, 1 << 20)
	for coords: Vector2i in chunks:
		first_chunk = Vector2i(mini(first_chunk.x, coords.x), mini(first_chunk.y, coords.y))
		last = Vector2i(maxi(last.x, coords.x), maxi(last.y, coords.y))
	chunk_count = last - first_chunk + Vector2i.ONE
	grid = TerrainGrid.new()
	grid.resize(chunk_count, chunk_resolution, chunk_size, _chunk_origin + Vector2(first_chunk) * chunk_size)
	var res := chunk_resolution
	for coords: Vector2i in chunks:
		var chunk: TerrainChunk = chunks[coords]
		var corner := (coords.y - first_chunk.y) * res * grid.width + (coords.x - first_chunk.x) * res
		for x in range(res):
			var column: Array = chunk.cells[x]
			var index := corner + x
			for z in range(res):
				var cell: TerrainCell = column[z]
				grid.heights[index] = cell.elevation
				grid.bareness[index] = clampi(int(cell.bareness * 100.0), 0, 255)
				grid.rubble[index] = clampi(int(cell.rubble * 100.0), 0, 255)
				grid.surfaces[index] = cell.surface_type
				index += grid.width
	grid.measure_range()


func _classify_chunk_surfaces(chunk: TerrainChunk) -> void:
	for x in range(chunk.resolution):
		var column: Array = chunk.cells[x]
		for z in range(chunk.resolution):
			_classify_cell(column[z])


func _classify_cell(cell: TerrainCell) -> void:
	var classifier := surface_classifier
	cell.surface_type = classifier.classify_surface(cell)
	if glacier != null:
		_apply_glacier_surface(cell)
	# Avalanche debris sets hard and lumpy, on rock as on snow; a slab's bed is
	# the old, firm surface (rock that was blown clear had no slab on it); and
	# what was cut out of snow is snow, whatever its steepness: a crown step or
	# a debris edge is not rock
	if cell.debris_depth >= 0.05:
		cell.surface_type = GameEnums.SurfaceType.SNOW_PACKED
	elif cell.avalanche_bed and not classifier.is_blown_clear(cell):
		cell.surface_type = GameEnums.SurfaceType.SNOW_FIRM
	elif cell.is_cut_snow and not TractionModel.is_snow(cell.surface_type) and cell.surface_type != GameEnums.SurfaceType.ICE:
		cell.surface_type = GameEnums.SurfaceType.SNOW_FIRM
	cell.surface_firmness = classifier.get_firmness(cell.surface_type)
	cell.friction = classifier.get_friction(cell.surface_type)


## Ice where the glacier is bare (below the equilibrium line, in crevasse
## walls, in the icefalls), snow over the ice above it, rubble on the moraines
func _apply_glacier_surface(cell: TerrainCell) -> void:
	var p := Vector2(cell.position.x, cell.position.z)
	cell.is_glacier = glacier.weight_at(p) >= 0.5
	if not cell.is_glacier:
		if glacier.moraine_at(p) > 1.2 and cell.slope_angle < 45.0:
			cell.surface_type = GameEnums.SurfaceType.SCREE
		return
	var crevasse := glacier.crevasse_at(p, 1.2)
	if crevasse != null and not crevasse.is_bridged_at(p):
		# A slot: blue ice walls; a fallen bridge leaves soft debris at the bottom.
		# (By the depth: the slope of a cell down there takes in the walls beside it)
		var debris := crevasse.bridged and crevasse.lip_height_at(p) - cell.elevation > BRIDGE_DEBRIS_DEPTH
		cell.surface_type = GameEnums.SurfaceType.SNOW_SOFT if debris else GameEnums.SurfaceType.ICE
	elif cell.elevation < glacier.ela_elevation or cell.slope_angle > 40.0:
		cell.surface_type = GameEnums.SurfaceType.ICE
	elif not TractionModel.is_snow(cell.surface_type):
		cell.surface_type = GameEnums.SurfaceType.SNOW_FIRM


## Where a snow bridge gives way: carve the fallen section of the crevasse
## down to the debris it leaves (floor_depth below the surface), then redo
## the analysis, surfaces, meshes and colliders of the chunks it touched
func carve_crevasse_section(crevasse: GlacierField.Crevasse, center: Vector2, floor_depth: float) -> void:
	var previous := crevasse.collapsed.duplicate()
	crevasse.collapsed.append(center)
	var half_length := GlacierField.SECTION_HALF_LENGTH
	var half_width := maxf(crevasse.width * 0.5, 1.1)
	var along_dir := crevasse.direction_at(center)
	var radius := half_length + half_width + 4.0
	var cut_at := func(p: Vector2) -> float:
		# Already open from an earlier fall
		for c in previous:
			if c.distance_to(p) < half_length:
				return 0.0
		var across := crevasse.distance_to(p)
		var along := absf((p - center).dot(along_dir))
		var cut := floor_depth * (1.0 - smoothstep(half_width - 0.3, half_width + 1.0, across))
		cut *= 1.0 - smoothstep(half_length - 0.5, half_length + 1.5, along)
		return -cut
	edit_heights(center, radius, cut_at, "Crevasse %d opened" % crevasse.id)


## Change the terrain inside a circle. delta_at(p: Vector2) -> float gives
## the metres added at each vertex (negative cuts). Returns the vertices changed.
func edit_heights(center: Vector2, radius: float, delta_at: Callable, label: String = "Terrain edit", defer_meshes: bool = false) -> int:
	var deltas := {}
	var cell_size := chunk_size / float(chunk_resolution)
	var lo := vertex_key(center - Vector2.ONE * radius)
	var hi := vertex_key(center + Vector2.ONE * radius)
	for kz in range(lo.y, hi.y + 1):
		for kx in range(lo.x, hi.x + 1):
			var key := Vector2i(kx, kz)
			var p := _chunk_origin + Vector2(key) * cell_size
			if p.distance_to(center) > radius:
				continue
			var delta: float = delta_at.call(p)
			if absf(delta) >= 0.01:
				deltas[key] = delta
	return apply_height_deltas(deltas, {}, {}, label, defer_meshes)


## What has changed on the mountain since it was loaded, as plain data for a
## suspended run's save file: the heights and cell flags that edits changed,
## and which crevasse bridges have fallen or been probed
func get_changes() -> Dictionary:
	var crevasses := {}
	if glacier != null:
		for crevasse in glacier.crevasses:
			if not crevasse.collapsed.is_empty() or crevasse.probed:
				crevasses[crevasse.id] = {"collapsed": crevasse.collapsed, "probed": crevasse.probed}
	return {
		"mountain": current_mountain,
		"shape": GROUND_SHAPE,
		"heights": _changed_heights.duplicate(),
		"debris": _changed_debris.duplicate(),
		"beds": _changed_beds.keys(),
		"crevasses": crevasses,
	}


## Metres each vertex has been moved so far (vertex key -> metres), to look at only
func get_changed_heights() -> Dictionary:
	return _changed_heights


## Was get_changes() data taken on the ground that is loaded now? (Data from
## before the ground had a number is of the first shape.) DEM terrain is what
## its files say, whatever the generator does.
func is_same_ground(data: Dictionary) -> bool:
	if str(data.get("mountain", "")) != current_mountain:
		return false
	return procedural_result == null or int(data.get("shape", 1)) == GROUND_SHAPE


## Put get_changes() data back on a freshly loaded mountain. Returns the
## vertices changed (0 when there was nothing to put back, or the data is for
## another mountain, or for ground of another shape).
func restore_changes(data: Dictionary) -> int:
	if not is_same_ground(data):
		if str(data.get("mountain", "")) == current_mountain:
			print("[TerrainService] The changes saved were made on ground of another shape: left out")
		return 0
	# Bridges first: the surface of a crevasse depends on whether it is open
	var crevasses: Variant = data.get("crevasses")
	if glacier != null and crevasses is Dictionary:
		for crevasse in glacier.crevasses:
			var saved: Variant = (crevasses as Dictionary).get(crevasse.id)
			if not (saved is Dictionary):
				continue
			if saved.get("collapsed") is PackedVector2Array:
				crevasse.collapsed = saved["collapsed"]
			crevasse.probed = bool(saved.get("probed", false))

	var deltas := {}
	var heights: Variant = data.get("heights")
	if heights is Dictionary:
		for key in heights:
			var delta: Variant = heights[key]
			if key is Vector2i and (delta is float or delta is int) and absf(float(delta)) < MAX_RESTORED_DELTA:
				deltas[key] = float(delta)
	var debris := {}
	if data.get("debris") is Dictionary:
		for key in data["debris"]:
			var depth: Variant = data["debris"][key]
			if key is Vector2i and (depth is float or depth is int):
				debris[key] = float(depth)
	var beds := {}
	if data.get("beds") is Array:
		for key in data["beds"]:
			beds[key] = true
	return apply_height_deltas(deltas, debris, beds, "Mountain as it was left")


## The world vertex grid key nearest a point (see apply_height_deltas)
func vertex_key(p: Vector2) -> Vector2i:
	var cell_size := chunk_size / float(chunk_resolution)
	return Vector2i(roundi((p.x - _chunk_origin.x) / cell_size), roundi((p.y - _chunk_origin.y) / cell_size))


## World position (xz) of a vertex grid key
func vertex_position(key: Vector2i) -> Vector2:
	return _chunk_origin + Vector2(key) * (chunk_size / float(chunk_resolution))


## Add height to individual vertices: deltas maps world vertex keys
## (vertex_key) to metres; debris (key -> metres of avalanche debris that came to
## lie there) and beds (key -> true: a slab slid off here) say what those
## vertices are made of now. Then redo the slopes, surfaces, cliff distances,
## meshes and colliders around them. defer_meshes: the heights change now, but
## of the rest only what is under the climber; the other squares of ground
## follow over the next frames.
func apply_height_deltas(deltas: Dictionary, debris: Dictionary = {}, beds: Dictionary = {}, label: String = "Terrain edit", defer_meshes: bool = false) -> int:
	var started := Time.get_ticks_msec()
	var res := chunk_resolution
	var changed := 0
	# The vertices of each square, or all of them together
	var parts := {}
	for key: Vector2i in deltas:
		var coords := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
		var chunk: TerrainChunk = chunks.get(coords, null)
		if chunk == null:
			continue
		var x := key.x - coords.x * res
		var z := key.y - coords.y * res
		var delta: float = deltas[key]
		var index := z * res + x
		chunk.heightmap[index] += delta
		grid.heights[(coords.y - first_chunk.y) * res * grid.width + z * grid.width + (coords.x - first_chunk.x) * res + x] += delta
		var cell: TerrainCell = chunk.cells[x][z]
		cell.elevation = chunk.heightmap[index]
		cell.position.y = cell.elevation
		_changed_heights[key] = float(_changed_heights.get(key, 0.0)) + delta
		if debris.has(key):
			cell.debris_depth += float(debris[key])
			_changed_debris[key] = float(_changed_debris.get(key, 0.0)) + float(debris[key])
		elif beds.has(key):
			cell.avalanche_bed = true
			_changed_beds[key] = true
		var part := Vector2i(floori(float(key.x) / EDIT_PART), floori(float(key.y) / EDIT_PART)) if defer_meshes else Vector2i.ZERO
		if not parts.has(part):
			parts[part] = [] as Array[Vector2i]
		parts[part].append(key)
		changed += 1
	if changed == 0:
		return 0
	modified = true
	_cached_cell = null
	_cached_position = Vector3.INF

	var heights_ms := Time.get_ticks_msec() - started
	var side := EDIT_PART * chunk_size / float(res)
	for part: Vector2i in parts:
		var ground := Rect2(vertex_position(part * EDIT_PART), Vector2(side, side))
		if defer_meshes and not _is_underfoot(ground):
			_pending_edits.append({"middle": ground.get_center(), "vertices": parts[part]})
		else:
			_work_out(parts[part], defer_meshes)
	print("[TerrainService] %s: %d vertices in %d ms (heights %d), %d squares of ground and %d chunk meshes queued" % [
		label, changed, Time.get_ticks_msec() - started, heights_ms, _pending_edits.size(), _pending_meshes.size()
	])
	return changed


## Does the climber stand on this ground or right beside it?
func _is_underfoot(ground: Rect2) -> bool:
	return ground.grow(UNDERFOOT).has_point(_climber_place())


func _is_chunk_underfoot(coords: Vector2i) -> bool:
	if not chunks.has(coords):
		return false
	var corner: Vector3 = chunks[coords].world_origin
	return _is_underfoot(Rect2(corner.x, corner.z, chunk_size, chunk_size))


## Where the climber is, seen from above (or far away when there is none)
func _climber_place() -> Vector2:
	var climber := ServiceLocator.get_service("PlayerController") as Node3D
	if climber == null or not climber.is_inside_tree():
		return Vector2(1.0e6, 1.0e6)
	return Vector2(climber.global_position.x, climber.global_position.z)


## Vertices have other heights than before: work out anew what follows from
## that, for them and what lies round them. defer_meshes: queue the meshes that
## are not underfoot
func _work_out(vertices: Array[Vector2i], defer_meshes: bool) -> void:
	var res := chunk_resolution
	var mesh_set := {}
	# By chunk: the part of it in which something was moved
	var analyse_set := {}
	var around := Rect2i(vertices[0], Vector2i.ZERO)
	for key in vertices:
		around = around.expand(key)
		var coords := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
		var x := key.x - coords.x * res
		var z := key.y - coords.y * res
		mesh_set[coords] = true
		_take_in(analyse_set, coords, x, z)
		# Edge vertices: the neighbours' meshes share them, and their slopes
		# sample across the seam
		if x == 0:
			mesh_set[coords + Vector2i(-1, 0)] = true
			_take_in(analyse_set, coords + Vector2i(-1, 0), x + res, z)
		elif x == res - 1:
			_take_in(analyse_set, coords + Vector2i(1, 0), x - res, z)
		if z == 0:
			mesh_set[coords + Vector2i(0, -1)] = true
			_take_in(analyse_set, coords + Vector2i(0, -1), x, z + res)
		elif z == res - 1:
			_take_in(analyse_set, coords + Vector2i(0, 1), x, z - res)
		if x == 0 and z == 0:
			mesh_set[coords + Vector2i(-1, -1)] = true
	changed_vertices = vertices
	changed_area = Rect2(vertex_position(around.position), Vector2(around.size) * chunk_size / float(res))

	# Slopes in the chunks touched, where they can have changed: the changed
	# vertices and those next to them
	for coords: Vector2i in analyse_set:
		var moved: Rect2i = analyse_set[coords]
		analyse_set[coords] = Rect2i(moved.position - Vector2i.ONE, moved.size + Vector2i(3, 3))
		if chunks.has(coords):
			chunks[coords].analyze(false, analyse_set[coords])

	# Surfaces where the slope can have changed: the changed vertices and
	# their neighbours; new cliffs appear only there
	var first := around.position - Vector2i.ONE
	var size := around.size + Vector2i(3, 3)
	var reclassify := PackedByteArray()
	reclassify.resize(size.x * size.y)
	for key in vertices:
		var middle := (key.y - first.y) * size.x + key.x - first.x
		for row in range(middle - size.x, middle + size.x + 1, size.x):
			reclassify[row - 1] = 1
			reclassify[row] = 1
			reclassify[row + 1] = 1
	var new_cliffs: Array[Vector3] = []
	var near := Vector2i(1 << 20, 0)
	var chunk: TerrainChunk = null
	var next := reclassify.find(1)
	while next >= 0:
		var key := first + Vector2i(next % size.x, next / size.x)
		next = reclassify.find(1, next + 1)
		var here := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
		if here != near:
			near = here
			chunk = chunks.get(near, null)
		if chunk == null:
			continue
		var cell: TerrainCell = chunk.cells[key.x - near.x * res][key.y - near.y * res]
		var was_cliff := cell.is_cliff
		# (debris on rock that was blown clear is no snow of its own to cut)
		if TractionModel.is_snow(cell.surface_type) and not surface_classifier.is_blown_clear(cell):
			cell.is_cut_snow = true
		_classify_cell(cell)
		if cell.is_cliff and not was_cliff:
			new_cliffs.append(cell.position)
	if not new_cliffs.is_empty():
		_update_cliff_distances_around(new_cliffs, CLIFF_UPDATE_RADIUS)
	for coords: Vector2i in analyse_set:
		if chunks.has(coords):
			# (A new cliff counts for all that is near it)
			chunks[coords].finalize_analysis(analyse_set[coords] if new_cliffs.is_empty() else TerrainChunk.EVERYWHERE)

	if generator != null:
		for coords: Vector2i in mesh_set:
			if not chunks.has(coords):
				continue
			if defer_meshes and not _is_chunk_underfoot(coords):
				_pending_meshes[coords] = true
			else:
				generator.rebuild_chunk(coords)
				_pending_meshes.erase(coords)
	_cached_cell = null
	_cached_position = Vector3.INF
	terrain_updated.emit()


## Let a chunk's rectangle (in its own cells, seams reckoned on) reach this one
static func _take_in(areas: Dictionary, coords: Vector2i, x: int, z: int) -> void:
	var cell := Vector2i(x, z)
	areas[coords] = (areas[coords] as Rect2i).expand(cell) if areas.has(coords) else Rect2i(cell, Vector2i.ZERO)


## New cliff cells bring the nearest cliff closer for the cells within
## radius of them (each new cliff updates its own neighbourhood)
func _update_cliff_distances_around(new_cliffs: Array[Vector3], radius: float) -> void:
	var res := chunk_resolution
	var cell_size := chunk_size / float(res)
	var reach := int(ceil(radius / cell_size))
	for cliff in new_cliffs:
		var centre := vertex_key(Vector2(cliff.x, cliff.z))
		for dz in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				var d := sqrt(float(dx * dx + dz * dz)) * cell_size
				if d > radius:
					continue
				var key := centre + Vector2i(dx, dz)
				var coords := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
				var chunk: TerrainChunk = chunks.get(coords, null)
				if chunk == null:
					continue
				var cell: TerrainCell = chunk.cells[key.x - coords.x * res][key.y - coords.y * res]
				if d < cell.distance_to_cliff:
					chunk.set_cliff_reference(cell, cliff, true)


## Chunk coordinates under the climber (or far away when there is none)
func _focus_chunk() -> Vector2i:
	var player := ServiceLocator.get_service("PlayerController") as Node3D
	if player == null or not player.is_inside_tree():
		return Vector2i(1 << 20, 1 << 20)
	var chunk := get_chunk_at(player.global_position)
	return chunk.chunk_coords if chunk != null else Vector2i(1 << 20, 1 << 20)


func _process(_delta: float) -> void:
	# Ground the climber has come to in the meantime: on the old collider they
	# would be under the ground as soon as the new one is there
	for coords: Vector2i in _pending_meshes:
		if _is_chunk_underfoot(coords):
			_pending_meshes.erase(coords)
			if generator != null:
				generator.rebuild_chunk(coords)
			return
	if not _pending_edits.is_empty():
		var climber := _climber_place()
		var nearest := 0
		for k in range(1, _pending_edits.size()):
			if climber.distance_to(_pending_edits[k]["middle"]) < climber.distance_to(_pending_edits[nearest]["middle"]):
				nearest = k
		var edit: Dictionary = _pending_edits.pop_at(nearest)
		_work_out(edit["vertices"], true)
		return
	if _pending_meshes.is_empty() or generator == null:
		return
	var focus := _focus_chunk()
	var queue: Array = _pending_meshes.keys()
	queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - focus).length_squared() < (b - focus).length_squared())
	for k in range(mini(MESH_REBUILDS_PER_FRAME, queue.size())):
		var coords: Vector2i = queue[k]
		_pending_meshes.erase(coords)
		if chunks.has(coords):
			generator.rebuild_chunk(coords)


## Do all that is left of a deferred edit now (tests, screenshots)
func flush_pending_meshes() -> void:
	while not _pending_edits.is_empty():
		_work_out(_pending_edits.pop_back()["vertices"], true)
	for coords in _pending_meshes.keys():
		if chunks.has(coords) and generator != null:
			generator.rebuild_chunk(coords)
	_pending_meshes.clear()


func has_pending_meshes() -> bool:
	return not _pending_meshes.is_empty() or not _pending_edits.is_empty()


## Chamfer distance transform over the whole chunk grid so cliff distances and
## directions are correct across chunk borders. O(cells).
func _compute_world_cliff_distances() -> void:
	var min_cx := 1 << 30
	var min_cz := 1 << 30
	var max_cx := -(1 << 30)
	var max_cz := -(1 << 30)
	for key in chunks:
		var coords: Vector2i = key
		min_cx = mini(min_cx, coords.x)
		min_cz = mini(min_cz, coords.y)
		max_cx = maxi(max_cx, coords.x)
		max_cz = maxi(max_cz, coords.y)

	var res := chunk_resolution
	var width := (max_cx - min_cx + 1) * res
	var depth := (max_cz - min_cz + 1) * res

	var mask := PackedByteArray()
	mask.resize(width * depth)
	mask.fill(0)

	var any_cliff := false
	for key in chunks:
		var coords: Vector2i = key
		var chunk: TerrainChunk = chunks[coords]
		if chunk.resolution != res:
			continue
		var gx0 := (coords.x - min_cx) * res
		var gz0 := (coords.y - min_cz) * res
		for cliff in chunk.cliff_cells:
			mask[(gz0 + cliff.y) * width + gx0 + cliff.x] = 1
			any_cliff = true

	var nearest := PackedInt32Array()
	if any_cliff:
		nearest = CliffDistanceField.compute_nearest(width, depth, mask)

	for key in chunks:
		var coords: Vector2i = key
		var chunk: TerrainChunk = chunks[coords]
		if chunk.resolution != res:
			continue
		var gx0 := (coords.x - min_cx) * res
		var gz0 := (coords.y - min_cz) * res
		for x in range(res):
			var column: Array = chunk.cells[x]
			for z in range(res):
				var cell: TerrainCell = column[z]
				if not any_cliff:
					chunk.set_cliff_reference(cell, Vector3.ZERO, false)
					continue
				var index := nearest[(gz0 + z) * width + gx0 + x]
				if index == CliffDistanceField.NO_CLIFF:
					chunk.set_cliff_reference(cell, Vector3.ZERO, false)
					continue
				var nx := index % width
				var nz := index / width
				var cliff_cell := _cell_at_world_grid(nx, nz, min_cx, min_cz)
				if cliff_cell == null:
					chunk.set_cliff_reference(cell, Vector3.ZERO, false)
				else:
					chunk.set_cliff_reference(cell, cliff_cell.position, true)


func _cell_at_world_grid(gx: int, gz: int, min_cx: int, min_cz: int) -> TerrainCell:
	var res := chunk_resolution
	var coords := Vector2i(min_cx + gx / res, min_cz + gz / res)
	var chunk: TerrainChunk = chunks.get(coords, null)
	if chunk == null:
		return null
	return chunk.cells[gx % res][gz % res]


func _update_terrain_bounds() -> void:
	if chunks.is_empty():
		return

	terrain_bounds_min = Vector3(INF, INF, INF)
	terrain_bounds_max = Vector3(-INF, -INF, -INF)

	for chunk in chunks.values():
		terrain_bounds_min.x = minf(terrain_bounds_min.x, chunk.bounds_min.x)
		terrain_bounds_min.y = minf(terrain_bounds_min.y, chunk.bounds_min.y)
		terrain_bounds_min.z = minf(terrain_bounds_min.z, chunk.bounds_min.z)
		terrain_bounds_max.x = maxf(terrain_bounds_max.x, chunk.bounds_max.x)
		terrain_bounds_max.y = maxf(terrain_bounds_max.y, chunk.bounds_max.y)
		terrain_bounds_max.z = maxf(terrain_bounds_max.z, chunk.bounds_max.z)


## Summarise the loaded world: elevation range, zone mix, corridor
func _print_terrain_stats() -> void:
	if chunks.is_empty():
		return

	var counts := PackedInt32Array()
	counts.resize(GameEnums.TerrainZone.size())
	counts.fill(0)
	var total := 0
	for chunk in chunks.values():
		for x in range(chunk.resolution):
			var column: Array = chunk.cells[x]
			for z in range(chunk.resolution):
				var cell: TerrainCell = column[z]
				counts[cell.terrain_zone] += 1
				total += 1
	if total == 0:
		return

	var pct := func(zone: int) -> float: return 100.0 * float(counts[zone]) / float(total)
	print("[TerrainService] World %.0fx%.0f m, elevation %.0f-%.0f m, %d chunks, %d cells" % [
		terrain_bounds_max.x - terrain_bounds_min.x, terrain_bounds_max.z - terrain_bounds_min.z,
		terrain_bounds_min.y, terrain_bounds_max.y, chunks.size(), total
	])
	print("[TerrainService] Zones: walkable %.1f%% | steep %.1f%% | slideable %.1f%% | downclimb %.1f%% | rappel %.1f%% | cliff %.1f%%" % [
		pct.call(GameEnums.TerrainZone.WALKABLE),
		pct.call(GameEnums.TerrainZone.STEEP),
		pct.call(GameEnums.TerrainZone.SLIDEABLE),
		pct.call(GameEnums.TerrainZone.DOWNCLIMB),
		pct.call(GameEnums.TerrainZone.RAPPEL_REQUIRED),
		pct.call(GameEnums.TerrainZone.CLIFF)
	])
	print("[TerrainService] Start %s (ground %.2f) -> goal %s (ground %.2f), drop %.1f m, goal radius %.0f m" % [
		start_position, get_height_at(start_position),
		goal_position, get_height_at(goal_position),
		start_position.y - goal_position.y, goal_radius
	])

	if procedural_result != null:
		var corridor_stats := get_corridor_stats()
		print("[TerrainService] Corridor %.0f m long, max slope %.1f deg, mean %.1f deg, %d/%d samples over 34 deg (requested drop %.0f m)" % [
			procedural_result.corridor_length,
			corridor_stats.max_slope, corridor_stats.mean_slope,
			corridor_stats.over_limit, corridor_stats.samples,
			procedural_result.requested_drop
		])


## Slope statistics along the corridor polyline (procedural terrain)
func get_corridor_stats() -> Dictionary:
	var stats := {"max_slope": 0.0, "mean_slope": 0.0, "over_limit": 0, "samples": 0}
	if corridor.is_empty():
		return stats
	var sum := 0.0
	for point in corridor:
		var cell := get_cell_at(point)
		if cell == null:
			continue
		stats.samples += 1
		sum += cell.slope_angle
		stats.max_slope = maxf(stats.max_slope, cell.slope_angle)
		if cell.slope_angle > 34.0:
			stats.over_limit += 1
	if stats.samples > 0:
		stats.mean_slope = sum / float(stats.samples)
	return stats


# =============================================================================
# THE WHOLE MOUNTAIN, AND DETAIL WHERE IT IS WANTED
# =============================================================================

## Is there a mountain to ask about?
func is_loaded() -> bool:
	return grid != null and not grid.is_empty() and not is_loading


## Begin to load a mountain without holding up the page: step_loading() until it
## says done, a slice at a time. load_terrain() does the same in one piece.
func start_loading(mountain_id: String) -> void:
	_loading_id = mountain_id


## Go on loading for about budget_ms. True when the mountain stands
## (terrain_loaded has been emitted).
func step_loading(_budget_ms: float = 30.0) -> bool:
	if not _loading_id.is_empty():
		var id := _loading_id
		_loading_id = ""
		load_terrain(id)
	return true


## How far the loading has come (0-1)
func get_load_progress() -> float:
	return 0.0 if is_loading or not _loading_id.is_empty() else 1.0


## The mountain seen from above (world xz)
func get_ground_rect() -> Rect2:
	return Rect2() if grid == null else Rect2(grid.origin, grid.extent())


## Chunk coordinates of a point (whether or not there is a mountain there)
func chunk_coords_at(world_pos: Vector3) -> Vector2i:
	return Vector2i(
		floori((world_pos.x - _chunk_origin.x) / chunk_size),
		floori((world_pos.z - _chunk_origin.y) / chunk_size)
	)


## The ground at a point, written into a sample the caller keeps: for loops that
## ask thousands of times, anywhere on the mountain. False off the mountain.
func read_ground(world_pos: Vector3, into: TerrainGrid.Sample) -> bool:
	var index := grid.index_at(world_pos) if grid != null else -1
	into.index = index
	if index < 0:
		return false
	into.height = grid.height_at(world_pos)
	into.gradient = grid.gradient(index)
	into.surface = grid.surfaces[index]
	into.on_glacier = glacier != null and glacier.weight_at(Vector2(world_pos.x, world_pos.z)) >= 0.5
	return true


## Where the climber (or whoever is being watched) is, and how fast they go: the
## detail follows, nearest first and more of it ahead
func set_focus(_position: Vector3, _velocity: Vector3 = Vector3.ZERO) -> void:
	pass


## Have all detail within radius of a point now, before going on (a climber
## put down somewhere, a run picked up again, a jump in a replay)
func ensure_area(_position: Vector3, _radius: float = 40.0) -> void:
	pass


## Have the slopes, surfaces and cliff distances of a chunk exact now
func ensure_analysed(_chunk_coords: Vector2i) -> void:
	pass


## Are they? (Otherwise grid.surfaces holds a first reading there)
func is_analysed(chunk_coords: Vector2i) -> bool:
	return chunks.has(chunk_coords)


## Has the ground there its fine meshes, trees and stones?
func has_detail(chunk_coords: Vector2i) -> bool:
	return chunks.has(chunk_coords)


## Places to come to rest within radius: x, y and z, and how good it is (0-1)
func exit_zones_in_radius(world_pos: Vector3, radius: float) -> Array[Vector4]:
	var zones: Array[Vector4] = []
	for cell in get_cells_in_radius(world_pos, radius):
		if cell.is_exit_zone:
			zones.append(Vector4(cell.position.x, cell.position.y, cell.position.z, cell.exit_zone_quality))
	return zones


## Take back all that has changed since the mountain was loaded (debris, slabs,
## opened crevasses): a new day on it
func undo_changes() -> void:
	if modified:
		load_terrain(current_mountain)


# =============================================================================
# GRID ACCESS (seam-aware)
# =============================================================================

## Resolve grid indices relative to a chunk, spilling into neighbours.
## Returns (chunk_x, chunk_z, local_x, local_z); clamps at the world edge.
func _resolve_grid(chunk_coords: Vector2i, x: int, z: int) -> Vector4i:
	var res := chunk_resolution
	var cx := chunk_coords.x
	var cz := chunk_coords.y
	var lx := x
	var lz := z

	if lx < 0 or lx >= res:
		var shift := int(floor(float(lx) / float(res)))
		if chunks.has(Vector2i(cx + shift, cz)):
			cx += shift
			lx -= shift * res
		else:
			lx = clampi(lx, 0, res - 1)

	if lz < 0 or lz >= res:
		var shift := int(floor(float(lz) / float(res)))
		if chunks.has(Vector2i(cx, cz + shift)):
			cz += shift
			lz -= shift * res
		else:
			lz = clampi(lz, 0, res - 1)

	return Vector4i(cx, cz, lx, lz)


## Height sample at grid indices relative to a chunk; indices may spill into
## neighbouring chunks (e.g. x == resolution is the next chunk's first column)
func get_grid_height(chunk_coords: Vector2i, x: int, z: int) -> float:
	var resolved := _resolve_grid(chunk_coords, x, z)
	var chunk: TerrainChunk = chunks.get(Vector2i(resolved.x, resolved.y), null)
	if chunk == null:
		chunk = chunks.get(chunk_coords, null)
		if chunk == null:
			return 0.0
		resolved.z = clampi(x, 0, chunk.resolution - 1)
		resolved.w = clampi(z, 0, chunk.resolution - 1)
	return chunk.heightmap[resolved.w * chunk.resolution + resolved.z]


## Cell at grid indices relative to a chunk, spilling into neighbours like get_grid_height
func get_grid_cell(chunk_coords: Vector2i, x: int, z: int) -> TerrainCell:
	var resolved := _resolve_grid(chunk_coords, x, z)
	var chunk: TerrainChunk = chunks.get(Vector2i(resolved.x, resolved.y), null)
	if chunk == null:
		chunk = chunks.get(chunk_coords, null)
		if chunk == null:
			return null
		resolved.z = clampi(x, 0, chunk.resolution - 1)
		resolved.w = clampi(z, 0, chunk.resolution - 1)
	return chunk.cells[resolved.z][resolved.w]


# =============================================================================
# POSITION QUERIES
# =============================================================================

## Get all loaded chunks keyed by chunk coordinates (Vector2i -> TerrainChunk)
func get_all_chunks() -> Dictionary:
	return chunks


## Get the chunk containing a world position
func get_chunk_at(world_pos: Vector3) -> TerrainChunk:
	var chunk_x := int(floor((world_pos.x - _chunk_origin.x) / chunk_size))
	var chunk_z := int(floor((world_pos.z - _chunk_origin.y) / chunk_size))
	return chunks.get(Vector2i(chunk_x, chunk_z), null)


## Get terrain cell at world position
func get_cell_at(world_pos: Vector3) -> TerrainCell:
	# Check cache first
	if _cached_cell and _cached_position.distance_to(world_pos) < 0.5:
		return _cached_cell

	var chunk := get_chunk_at(world_pos)
	if chunk == null:
		return null

	var cell := chunk.get_cell_at_world(world_pos)

	# Update cache
	_cached_cell = cell
	_cached_position = world_pos

	return cell


## Get height at world position (interpolated on the render/collision triangles)
func get_height_at(world_pos: Vector3) -> float:
	var chunk := get_chunk_at(world_pos)
	if chunk == null:
		return 0.0
	return chunk.get_height_at_world(world_pos)


## Whether a world position lies over loaded terrain
func has_terrain_at(world_pos: Vector3) -> bool:
	return get_chunk_at(world_pos) != null


## Whether a world position lies inside the base camp goal area
func is_at_goal(world_pos: Vector3) -> bool:
	var flat := Vector2(world_pos.x, world_pos.z)
	return flat.distance_to(Vector2(goal_position.x, goal_position.z)) <= goal_radius


## Get slope angle at world position (degrees)
func get_slope_at(world_pos: Vector3) -> float:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return 0.0
	return cell.slope_angle


## Get slope direction at world position (downhill)
func get_slope_direction_at(world_pos: Vector3) -> Vector3:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return Vector3.ZERO
	return cell.slope_direction


## Get surface type at world position
func get_surface_at(world_pos: Vector3) -> GameEnums.SurfaceType:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return GameEnums.SurfaceType.ROCK_DRY
	return cell.surface_type


## Get terrain zone at world position
func get_terrain_zone_at(world_pos: Vector3) -> GameEnums.TerrainZone:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return GameEnums.TerrainZone.WALKABLE
	return cell.terrain_zone


## Get surface normal at world position
func get_normal_at(world_pos: Vector3) -> Vector3:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return Vector3.UP
	return cell.normal


## Get friction coefficient at world position
func get_friction_at(world_pos: Vector3) -> float:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return 0.5
	return cell.friction


# =============================================================================
# HAZARD QUERIES
# =============================================================================

## Check if position is near a cliff
func is_near_cliff(world_pos: Vector3, threshold: float = 10.0) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.distance_to_cliff < threshold


## Get distance to nearest cliff
func get_cliff_distance(world_pos: Vector3) -> float:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return 1000.0
	return cell.distance_to_cliff


## Get direction to nearest cliff
func get_cliff_direction(world_pos: Vector3) -> Vector3:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return Vector3.ZERO
	return cell.cliff_direction


## Check if rope is required at position
func requires_rope_at(world_pos: Vector3) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.requires_rope


## Check if position is slideable
func is_slideable_at(world_pos: Vector3) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.is_slideable


## Get slide risk at position (0-1)
func get_slide_risk_at(world_pos: Vector3) -> float:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return 0.0
	return cell.slide_risk


## Check if position is an exit zone
func is_exit_zone_at(world_pos: Vector3) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.is_exit_zone


# =============================================================================
# AREA QUERIES
# =============================================================================

## Get all cells in a radius
func get_cells_in_radius(center: Vector3, radius: float) -> Array[TerrainCell]:
	var results: Array[TerrainCell] = []

	# Find all chunks that might contain cells in radius
	var chunk_radius := int(ceil(radius / chunk_size)) + 1
	var center_chunk := Vector2i(
		int(floor((center.x - _chunk_origin.x) / chunk_size)),
		int(floor((center.z - _chunk_origin.y) / chunk_size))
	)

	for dx in range(-chunk_radius, chunk_radius + 1):
		for dz in range(-chunk_radius, chunk_radius + 1):
			var chunk_coords := center_chunk + Vector2i(dx, dz)
			var chunk: TerrainChunk = chunks.get(chunk_coords, null)
			if chunk:
				results.append_array(chunk.get_cells_in_radius(center, radius))

	return results


## Find nearest exit zone to position. A glissade asks this every physics tick,
## so it goes through the chunks' own lists of exit zones, the chunk under the
## position first, and leaves out every chunk that is further off than the best
## one found.
func find_nearest_exit_zone(world_pos: Vector3, max_distance: float = 100.0) -> TerrainCell:
	var nearest: TerrainCell = null
	var nearest_squared := max_distance * max_distance
	var middle := Vector2i(
		floori((world_pos.x - _chunk_origin.x) / chunk_size),
		floori((world_pos.z - _chunk_origin.y) / chunk_size)
	)
	for ring in range(0, ceili(max_distance / chunk_size) + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1, 1 if absi(dx) == ring else 2 * ring):
				var chunk: TerrainChunk = chunks.get(middle + Vector2i(dx, dz), null)
				if chunk == null or chunk.exit_zone_cells.is_empty():
					continue
				var away := chunk.distance_from_above(world_pos)
				if away * away >= nearest_squared:
					continue
				for place in chunk.exit_zone_cells:
					var cell: TerrainCell = chunk.cells[place.x][place.y]
					var squared := cell.position.distance_squared_to(world_pos)
					if squared < nearest_squared:
						nearest_squared = squared
						nearest = cell

	return nearest


## Somewhere to stand at a point, on the ground: there if it is gentle enough
## or the ground is where the climber's feet are, otherwise the nearest gentle
## place within radius metres that is no crevasse, and that point itself when
## there is none. For a climber whose position was taken on ground of another
## shape (is_same_ground).
func find_footing(world_pos: Vector3, radius: float = 40.0) -> Vector3:
	var spot := world_pos
	spot.y = get_height_at(world_pos)
	var here := get_cell_at(spot)
	if here == null or here.slope_angle < GameEnums.SLOPE_THRESHOLDS.slide_min or absf(world_pos.y - spot.y) < FEET_ON_GROUND:
		return spot
	# Ring by ring outwards over the grid, until no nearer one can follow (a
	# cell's own point lies up to a step from the point it is looked up by)
	var step := chunk_size / float(chunk_resolution)
	var nearest := INF
	for ring in range(1, int(radius / step) + 1):
		if float(ring - 1) * step > nearest:
			break
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1, 1 if absi(dz) == ring else 2 * ring):
				var cell := get_cell_at(world_pos + Vector3(float(dx), 0.0, float(dz)) * step)
				if cell == null or cell.slope_angle >= GameEnums.SLOPE_THRESHOLDS.slide_min:
					continue
				var away := Vector2(cell.position.x - world_pos.x, cell.position.z - world_pos.z).length()
				if away < nearest and away <= radius:
					if glacier != null and glacier.crevasse_at(Vector2(cell.position.x, cell.position.z), 1.2) != null:
						continue
					nearest = away
					spot = Vector3(cell.position.x, get_height_at(cell.position), cell.position.z)
	return spot


## Find cells matching a condition
func find_cells(center: Vector3, radius: float, condition: Callable) -> Array[TerrainCell]:
	var results: Array[TerrainCell] = []
	var cells := get_cells_in_radius(center, radius)

	for cell in cells:
		if condition.call(cell):
			results.append(cell)

	return results


# =============================================================================
# SLIDE PATH ANALYSIS
# =============================================================================

## Predict where a slide from this position would end up
func predict_slide_path(start_pos: Vector3, start_velocity: Vector3 = Vector3.ZERO) -> PackedVector3Array:
	var chunk := get_chunk_at(start_pos)
	if chunk == null:
		return PackedVector3Array()

	return slope_analyzer.predict_slide_path(start_pos, start_velocity, chunk)


## Check if a slide from here would be fatal
func would_slide_be_fatal(start_pos: Vector3) -> bool:
	var path := predict_slide_path(start_pos)

	if path.is_empty():
		return false

	# Check if path ends at a cliff or terminal area
	var end_pos := path[-1]
	var end_cell := get_cell_at(end_pos)

	if end_cell == null:
		return true  # Off terrain = fatal

	return end_cell.is_cliff or end_cell.distance_to_cliff < 5.0


# =============================================================================
# RAYCAST QUERIES
# =============================================================================

## Cast a ray along terrain and find intersections
func raycast_terrain(origin: Vector3, direction: Vector3, max_distance: float = 100.0) -> Dictionary:
	var result := {
		"hit": false,
		"position": Vector3.ZERO,
		"normal": Vector3.UP,
		"cell": null,
		"distance": max_distance
	}

	var step_size := chunk_size / chunk_resolution * 0.5
	var steps := int(max_distance / step_size)

	for i in range(steps):
		var pos := origin + direction * (i * step_size)
		var terrain_height := get_height_at(pos)

		if pos.y <= terrain_height:
			result.hit = true
			result.position = Vector3(pos.x, terrain_height, pos.z)
			result.cell = get_cell_at(result.position)
			result.normal = get_normal_at(result.position)
			result.distance = i * step_size
			break

	return result


# =============================================================================
# ENVIRONMENTAL UPDATES
# =============================================================================

## Update surface conditions based on weather/time
func update_surface_conditions(temperature: float, sun_altitude: float, sun_azimuth: float) -> void:
	surface_classifier.update_environment(temperature, sun_altitude, sun_azimuth)

	# Re-classify surfaces and refresh the properties that depend on them
	for chunk in chunks.values():
		_classify_chunk_surfaces(chunk)
		chunk.finalize_analysis()

	changed_area = Rect2(terrain_bounds_min.x, terrain_bounds_min.z, terrain_bounds_max.x - terrain_bounds_min.x, terrain_bounds_max.z - terrain_bounds_min.z)
	terrain_updated.emit()


## Advance time for surface condition changes
func advance_time(hours: float) -> void:
	surface_classifier.advance_time(hours)


# =============================================================================
# DEBUG
# =============================================================================

## Get debug info for position
func get_debug_info_at(world_pos: Vector3) -> Dictionary:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return {"error": "No terrain at position"}

	return {
		"position": world_pos,
		"elevation": cell.elevation,
		"slope_angle": cell.slope_angle,
		"aspect": cell.aspect,
		"terrain_zone": GameEnums.TerrainZone.keys()[cell.terrain_zone],
		"surface_type": GameEnums.SurfaceType.keys()[cell.surface_type],
		"friction": cell.friction,
		"distance_to_cliff": cell.distance_to_cliff,
		"is_slideable": cell.is_slideable,
		"slide_risk": cell.slide_risk,
		"is_exit_zone": cell.is_exit_zone,
		"requires_rope": cell.requires_rope
	}
